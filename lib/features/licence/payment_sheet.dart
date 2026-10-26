import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/config/constants.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/licence/licence_providers.dart';
import 'package:kontaa/services/licence/payment_api.dart';

/// Key under which an unfinished payment is remembered, so closing the app
/// while the phone prompt is open does not lose a paid licence.
const _pendingKey = 'kontaa.payment.pending';

/// Set once this computer has started a payment, so only computers that paid
/// ask the server for an unclaimed licence.
const _paidBeforeKey = 'kontaa.payment.started';

/// Opens the mobile money checkout. Returns true once a licence was applied.
///
/// A [renewal] extends the licence a school already has, so it keeps that
/// licence's plan and the plan chooser is hidden.
Future<bool> openPaymentSheet(
  BuildContext context,
  WidgetRef ref, {
  bool renewal = false,
  String? schoolCode,
}) async {
  final applied = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    isDismissible: false,
    builder: (_) => _PaymentSheet(renewal: renewal, schoolCode: schoolCode),
  );
  return applied ?? false;
}

/// Finishes a payment left open by a previous session, if it has been paid.
///
/// Called when the licence screen opens. Quiet when there is nothing to do or
/// the server cannot be reached.
Future<String?> resumePendingPayment(WidgetRef ref) async {
  final secrets = (await ref.read(workspaceSecretsProvider.future));
  try {
    final raw = await secrets.read(_pendingKey);
    if (raw != null && raw.isNotEmpty) {
      final saved = jsonDecode(raw) as Map<String, Object?>;
      final id = saved['id']?.toString() ?? '';
      final token = saved['pollToken']?.toString() ?? '';
      if (id.isNotEmpty && token.isNotEmpty) {
        final data = await ref.read(appDataProvider.future);
        final identity = await data.school.installIdentity();
        final status = await ref
            .read(paymentApiProvider)
            .status(
              id,
              token,
              installId: identity.installId,
              deviceFingerprint: identity.machineId,
            );
        if (status.isPaid) return await _applyPaid(ref, status);
      }
    }
  } on Object {
    // Fall through to the claim below.
  }
  return _claimUnactivated(ref);
}

/// Picks up a licence this computer paid for but never activated: the server
/// confirms payments with InTouchPay on its own, so one the app gave up on
/// (or saw as failed) may have gone through since.
Future<String?> _claimUnactivated(WidgetRef ref) async {
  try {
    final secrets = await ref.read(workspaceSecretsProvider.future);
    if (await secrets.read(_paidBeforeKey) == null) return null;
    final data = await ref.read(appDataProvider.future);
    final identity = await data.school.installIdentity();
    final code = await ref
        .read(paymentApiProvider)
        .claim(
          installId: identity.installId,
          deviceFingerprint: identity.machineId,
        );
    if (code == null) return null;
    final service = await ref.read(licenceServiceProvider.future);
    final result = await service.activateWithCode(code);
    if (!result.succeeded) return null;
    await (await ref.read(workspaceSecretsProvider.future)).delete(_pendingKey);
    ref.invalidate(licenceStateProvider);
    ref.read(sessionProvider.notifier).applyLicence(result.state!);
    return 'Your payment was confirmed. Your licence is active.';
  } on Object {
    return null;
  }
}

/// Installs what a paid payment bought. Returns a message for the user.
Future<String> _applyPaid(WidgetRef ref, PaymentStatus status) async {
  final service = await ref.read(licenceServiceProvider.future);
  final secrets = (await ref.read(workspaceSecretsProvider.future));
  if (status.isRenewal) {
    // The school's licence was extended. A computer that had no seat on it
    // (reinstalled, or never activated) also receives a free seat's code.
    final seatCode = status.activationCode;
    if (seatCode != null && seatCode.isNotEmpty) {
      final result = await service.activateWithCode(seatCode);
      if (!result.succeeded) {
        throw PaymentException(
          'Payment received and the licence was extended, but this computer '
          'could not be activated: ${result.message}. Your activation code is '
          '$seatCode. Enter it under "Activate".',
        );
      }
      await secrets.delete(_pendingKey);
      ref.invalidate(licenceStateProvider);
      ref.read(sessionProvider.notifier).applyLicence(result.state!);
      return 'Payment received. Your licence has been extended and this '
          'computer is activated.';
    }
    final state = await service.refreshAfterPayment();
    await secrets.delete(_pendingKey);
    ref.invalidate(licenceStateProvider);
    ref.read(sessionProvider.notifier).applyLicence(state);
    return 'Payment received. Your licence has been extended.';
  }
  final code = status.activationCode;
  if (code == null || code.isEmpty) {
    // Paid, but the server is still issuing the licence: try again shortly.
    throw const PaymentException(
      'Payment received. Your licence is being prepared, please wait…',
    );
  }
  final result = await service.activateWithCode(code);
  if (!result.succeeded) {
    throw PaymentException(
      'Payment received, but activation failed: ${result.message}. '
      'Your activation code is $code. Enter it under "Activate".',
    );
  }
  await secrets.delete(_pendingKey);
  ref.invalidate(licenceStateProvider);
  ref.read(sessionProvider.notifier).applyLicence(result.state!);
  return 'Payment received. Your licence is active.';
}

enum _Step { form, waiting, done }

class _PaymentSheet extends ConsumerStatefulWidget {
  const _PaymentSheet({this.renewal = false, this.schoolCode});

  final bool renewal;

  /// The school whose current plan a renewal should be priced at.
  final String? schoolCode;

  @override
  ConsumerState<_PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends ConsumerState<_PaymentSheet> {
  final _phone = TextEditingController();
  final _coupon = TextEditingController();

  PaymentPlans? _plans;
  PaymentPlan? _plan;
  PaymentQuote? _quote;
  int _months = 1;
  String? _appliedCoupon;
  String? _error;
  String? _info;
  bool _busy = false;
  _Step _step = _Step.form;

  PaymentStatus? _payment;
  Timer? _poll;
  DateTime? _startedAt;
  String _installId = '';
  String _fingerprint = '';

  static const _pollEvery = Duration(seconds: 4);
  static const _giveUpAfter = Duration(minutes: 10);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _phone.dispose();
    _coupon.dispose();
    super.dispose();
  }

  PaymentApi get _api => ref.read(paymentApiProvider);

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final plans = await _api.plan(schoolCode: widget.schoolCode);
      final plan = plans.selected;
      final quote = await _api.quote(months: 1, planCode: plan.code);
      if (!mounted) return;
      setState(() {
        _plans = plans;
        _plan = plan;
        _quote = quote;
      });
    } on PaymentException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requote({String? coupon, bool applying = false}) async {
    setState(() {
      _busy = true;
      _error = null;
      // Never keep showing the old plan's total while a new one is priced.
      _quote = null;
    });
    try {
      final quote = await _api.quote(
        months: _months,
        couponCode: coupon,
        planCode: _plan?.code,
      );
      if (!mounted) return;
      setState(() {
        _quote = quote;
        _appliedCoupon = quote.couponCode;
        if (applying) {
          _info =
              'Coupon applied: ${_percent(quote.discountPercent)} off '
              '(−${formatAmount(quote.discount)} ${quote.currency}).';
        }
      });
    } on PaymentException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        if (applying) _appliedCoupon = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _pickPlan(PaymentPlan plan) {
    if (_busy || plan.code == _plan?.code) return;
    final options = [1, 3, 6, 12].where((m) => m <= plan.maxMonths).toList();
    final months = options.contains(_months)
        ? _months
        : (options.isNotEmpty ? options.last : 1);
    setState(() {
      _plan = plan;
      _months = months;
    });
    _requote(coupon: _appliedCoupon);
  }

  void _pickMonths(int months) {
    setState(() => _months = months);
    _requote(coupon: _appliedCoupon);
  }

  void _applyCoupon() {
    final code = _coupon.text.trim();
    if (code.isEmpty) {
      setState(() {
        _appliedCoupon = null;
        _info = null;
      });
      _requote();
      return;
    }
    _requote(coupon: code, applying: true);
  }

  Future<void> _pay() async {
    if (_phone.text.trim().isEmpty) {
      setState(() => _error = 'Enter the mobile money number that will pay.');
      return;
    }
    final plan = _plan;
    final quote = _quote;
    if (plan == null || quote == null) {
      setState(() => _error = 'Choose a plan and wait for its price.');
      return;
    }
    if (!quote.matches(planCode: plan.code, months: _months)) {
      setState(
        () => _error = 'The price is for another plan. Choose the plan again.',
      );
      await _requote(coupon: _appliedCoupon);
      return;
    }
    // No licence-writable check here: paying is how an expired school gets
    // back in.
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await ref.read(appDataProvider.future);
      final school = await data.school.current();
      final identity = await data.school.installIdentity();
      _installId = identity.installId;
      _fingerprint = identity.machineId;
      final service = await ref.read(licenceServiceProvider.future);
      if (school == null || school.code.isEmpty) {
        throw const PaymentException(
          'Finish the school details in Settings before paying.',
        );
      }
      final started = await _api.checkout(
        schoolCode: school.code,
        schoolName: school.name,
        phone: _phone.text.trim(),
        email: school.email,
        months: _months,
        couponCode: _appliedCoupon,
        planCode: plan.code,
        refreshToken: await service.serverRefreshToken(),
        installId: identity.installId,
        deviceFingerprint: identity.machineId,
        machineId: identity.machineId,
        deviceName: _deviceName(),
        appVersion: AppConstants.appVersion,
      );
      await (await ref.read(workspaceSecretsProvider.future)).write(
        _pendingKey,
        jsonEncode({'id': started.paymentId, 'pollToken': started.pollToken}),
      );
      await (await ref.read(
        workspaceSecretsProvider.future,
      )).write(_paidBeforeKey, '1');
      if (!mounted) return;
      setState(() {
        _payment = started;
        _step = _Step.waiting;
        _startedAt = DateTime.now();
        _info = started.message;
      });
      await _handle(started);
    } on PaymentException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _schedulePoll() {
    _poll?.cancel();
    _poll = Timer(_pollEvery, _checkNow);
  }

  Future<void> _checkNow() async {
    final payment = _payment;
    final token = payment?.pollToken;
    if (payment == null || token == null || !mounted) return;
    try {
      final status = await _api.status(
        payment.paymentId,
        token,
        installId: _installId,
        deviceFingerprint: _fingerprint,
      );
      if (!mounted) return;
      await _handle(
        PaymentStatus.fromJson({
          'paymentId': status.paymentId,
          'status': status.status,
          'kind': status.kind,
          'amount': status.amount,
          'message': status.message,
          'pollToken': token,
          'activationCode': status.activationCode,
        }),
      );
    } on PaymentException {
      // A dropped connection while waiting: keep trying.
      if (mounted) _schedulePoll();
    }
  }

  Future<void> _handle(PaymentStatus status) async {
    _payment = status;
    if (status.isPending) {
      final started = _startedAt ?? DateTime.now();
      if (DateTime.now().difference(started) > _giveUpAfter) {
        setState(() {
          _step = _Step.form;
          _error =
              'No answer from the phone yet. If you approved it, your licence '
              'will be applied next time you open this screen.';
        });
        return;
      }
      _schedulePoll();
      return;
    }
    if (!status.isPaid) {
      // Kept on purpose: the server keeps confirming with InTouchPay, and a
      // payment that went through after all is picked up next time.
      if (!mounted) return;
      setState(() {
        _step = _Step.form;
        _error =
            '${status.message.isEmpty ? 'The payment did not go through.' : status.message} '
            'If money left your account, it is confirmed automatically '
            'within a few minutes and your licence turns on.';
      });
      return;
    }
    try {
      final message = await _applyPaid(ref, status);
      if (!mounted) return;
      setState(() {
        _step = _Step.done;
        _info = message;
      });
    } on PaymentException catch (error) {
      if (!mounted) return;
      if (status.activationCode == null && !status.isRenewal) {
        // Still being issued: poll again.
        setState(() => _info = error.message);
        _schedulePoll();
      } else {
        setState(() {
          _step = _Step.done;
          _error = error.message;
        });
      }
    }
  }

  Future<void> _mockApprove() async {
    final payment = _payment;
    final token = payment?.pollToken;
    if (payment == null || token == null) return;
    setState(() => _busy = true);
    try {
      await _api.mockApprove(payment.paymentId, token);
      _poll?.cancel();
      await _checkNow();
    } on PaymentException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _deviceName() {
    try {
      return Platform.localHostname;
    } on Object {
      return 'Kontaa device';
    }
  }

  static String _percent(double value) => value == value.roundToDouble()
      ? '${value.toInt()}%'
      : '${value.toStringAsFixed(1)}%';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.of(context).viewPadding.bottom +
            16 +
            MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(LucideIcons.smartphone, color: AppColors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Pay with Mobile Money',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'MTN MoMo or Airtel Money. The licence turns on by itself once '
              'the payment is approved.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            ...switch (_step) {
              _Step.form => _form(theme),
              _Step.waiting => _waiting(theme),
              _Step.done => _done(theme),
            },
          ],
        ),
      ),
    );
  }

  List<Widget> _form(ThemeData theme) {
    final plan = _plan;
    final quote = _quote;
    final choices = widget.renewal
        ? const <PaymentPlan>[]
        : (_plans?.choices ?? const <PaymentPlan>[]);
    final options = [
      1,
      3,
      6,
      12,
    ].where((m) => m <= (plan?.maxMonths ?? 12)).toList();
    return [
      if (plan != null && !plan.ready) ...[
        _TestModeNotice(isMock: plan.isMock),
        const SizedBox(height: 12),
      ],
      if (choices.length > 1) ...[
        Text('Choose a plan', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        for (final option in choices)
          _PlanChoice(
            plan: option,
            selected: option.code == plan?.code,
            onTap: _busy ? null : () => _pickPlan(option),
          ),
        const SizedBox(height: 8),
      ] else if (!widget.renewal && plan != null && plan.name.isNotEmpty) ...[
        Text(plan.name, style: theme.textTheme.titleSmall),
        const SizedBox(height: 2),
        Text(
          '${formatAmount(plan.monthlyPrice)} ${plan.currency} / month · '
          '${plan.seats} computer${plan.seats == 1 ? '' : 's'}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 16),
      ],
      Text('How long?', style: theme.textTheme.labelLarge),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final months in options)
            ChoiceChip(
              label: Text(months == 1 ? '1 month' : '$months months'),
              selected: _months == months,
              onSelected: _busy ? null : (_) => _pickMonths(months),
            ),
        ],
      ),
      const SizedBox(height: 16),
      TextField(
        controller: _phone,
        keyboardType: TextInputType.phone,
        decoration: const InputDecoration(
          labelText: 'Mobile money number',
          hintText: '078 123 4567',
          prefixIcon: Icon(LucideIcons.phone, size: 18),
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: _coupon,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Coupon code (optional)',
                prefixIcon: Icon(LucideIcons.ticketPercent, size: 18),
              ),
              onSubmitted: (_) => _applyCoupon(),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: _busy ? null : _applyCoupon,
            child: const Text('Apply'),
          ),
        ],
      ),
      const SizedBox(height: 16),
      if (quote != null) _Breakdown(quote: quote),
      if (_info != null) ...[
        const SizedBox(height: 8),
        Text(
          _info!,
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.success),
        ),
      ],
      if (_error != null) ...[
        const SizedBox(height: 8),
        Text(
          _error!,
          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.danger),
        ),
      ],
      const SizedBox(height: 16),
      Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _busy ? null : () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: FilledButton.icon(
              onPressed: _busy || quote == null ? null : _pay,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.lockKeyhole, size: 16),
              label: Text(
                quote == null
                    ? 'Pay'
                    : quote.amount == 0
                    ? 'Activate for free'
                    : 'Pay ${formatAmount(quote.amount)} ${quote.currency}',
              ),
            ),
          ),
        ],
      ),
    ];
  }

  List<Widget> _waiting(ThemeData theme) => [
    if (_plan != null && !_plan!.ready) ...[
      _TestModeNotice(isMock: _plan!.isMock),
      const SizedBox(height: 12),
    ],
    const SizedBox(height: 8),
    const Center(child: CircularProgressIndicator()),
    const SizedBox(height: 16),
    Text(
      'Check your phone',
      textAlign: TextAlign.center,
      style: theme.textTheme.titleMedium,
    ),
    const SizedBox(height: 6),
    Text(
      _info ??
          'Approve the payment of '
              '${formatAmount(_payment?.amount ?? 0)} RWF with your PIN.',
      textAlign: TextAlign.center,
      style: theme.textTheme.bodyMedium,
    ),
    const SizedBox(height: 6),
    Text(
      'No prompt? MTN: dial *182*7*1# and approve the pending payment.',
      textAlign: TextAlign.center,
      style: theme.textTheme.bodySmall?.copyWith(
        color: AppColors.textSecondary,
      ),
    ),
    const SizedBox(height: 20),
    if (_plan?.isMock ?? false)
      OutlinedButton.icon(
        onPressed: _busy ? null : _mockApprove,
        icon: const Icon(LucideIcons.flaskConical, size: 16),
        label: const Text('Test server: approve as if on the phone'),
      ),
    TextButton(
      onPressed: () {
        _poll?.cancel();
        Navigator.of(context).pop(false);
      },
      child: const Text('Close. I will finish later'),
    ),
  ];

  List<Widget> _done(ThemeData theme) {
    final failed = _error != null;
    return [
      Icon(
        failed ? LucideIcons.triangleAlert : LucideIcons.circleCheck,
        size: 48,
        color: failed ? AppColors.warning : AppColors.success,
      ),
      const SizedBox(height: 12),
      Text(
        failed ? _error! : (_info ?? 'Done.'),
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyLarge,
      ),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(!failed),
        child: const Text('Done'),
      ),
    ];
  }
}

/// One plan a school can buy, with the details that tell them apart.
class _PlanChoice extends StatelessWidget {
  const _PlanChoice({
    required this.plan,
    required this.selected,
    required this.onTap,
  });

  final PaymentPlan plan;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected
            ? AppColors.primary.withValues(alpha: 0.08)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? AppColors.primary : AppColors.border,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  selected ? LucideIcons.circleCheck : LucideIcons.circle,
                  size: 18,
                  color: selected ? AppColors.primary : AppColors.textSecondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        plan.name.isEmpty ? plan.code : plan.name,
                        style: theme.textTheme.titleSmall,
                      ),
                      if (plan.description.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          plan.description,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 2),
                      Text(
                        '${formatAmount(plan.monthlyPrice)} ${plan.currency} '
                        '/ month · ${plan.seats} '
                        'computer${plan.seats == 1 ? '' : 's'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Breakdown extends StatelessWidget {
  const _Breakdown({required this.quote});

  final PaymentQuote quote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget row(String label, String value, {bool bold = false, Color? color}) {
      final style =
          (bold ? theme.textTheme.titleMedium : theme.textTheme.bodyMedium)
              ?.copyWith(
                color: color,
                fontWeight: bold ? FontWeight.w700 : null,
              );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(child: Text(label, style: style)),
            Text(value, style: style),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      color: AppColors.primary.withValues(alpha: 0.05),
      child: Column(
        children: [
          row(
            '${formatAmount(quote.unitPrice)} ${quote.currency} × '
                '${quote.months} month${quote.months == 1 ? '' : 's'}',
            '${formatAmount(quote.subtotal)} ${quote.currency}',
          ),
          if (quote.discount > 0)
            row(
              'Coupon ${quote.couponCode ?? ''}',
              '−${formatAmount(quote.discount)} ${quote.currency}',
              color: AppColors.success,
            ),
          const Divider(height: 16),
          row(
            'Total',
            '${formatAmount(quote.amount)} ${quote.currency}',
            bold: true,
          ),
        ],
      ),
    );
  }
}

/// Says plainly that no real payment request will reach a phone.
class _TestModeNotice extends StatelessWidget {
  const _TestModeNotice({required this.isMock});

  final bool isMock;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      color: AppColors.warning.withValues(alpha: 0.12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            LucideIcons.flaskConical,
            color: AppColors.warning,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              isMock
                  ? 'The payment server is in test mode: no prompt is sent to '
                        'your phone and no money moves. Use the test button '
                        'to finish, or ask your supplier to switch payments '
                        'on.'
                  : 'Mobile money is not fully set up on the payment server '
                        'yet, so no prompt can reach your phone. Ask your '
                        'supplier to finish the setup.',
            ),
          ),
        ],
      ),
    );
  }
}
