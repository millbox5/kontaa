import 'package:flutter/material.dart';
import 'package:kontaa/features/licence/payment_sheet.dart';
import 'package:kontaa/features/licence/phone_pairing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/licence.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/licence/licence_providers.dart';

/// Shows the installed licence and lets an administrator activate or renew it.
///
/// The licence governs whether the app may write. Reads and navigation keep
/// working when it is missing or expired, so a school can always look at its
/// own records.
class LicenceScreen extends ConsumerStatefulWidget {
  const LicenceScreen({super.key});

  @override
  ConsumerState<LicenceScreen> createState() => _LicenceScreenState();
}

class _LicenceScreenState extends ConsumerState<LicenceScreen> {
  final _key = TextEditingController();
  bool _busy = false;
  bool _legacyKey = false;

  @override
  void initState() {
    super.initState();
    // A payment approved after the app was closed is applied here.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final message = await resumePendingPayment(ref);
      if (message != null && mounted) _snack(message);
    });
  }

  Future<void> _pay({required bool renewal, String? schoolCode}) async {
    final applied = await openPaymentSheet(
      context,
      ref,
      renewal: renewal,
      schoolCode: schoolCode,
    );
    if (applied && mounted) ref.invalidate(licenceStateProvider);
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  void _onCodeChanged(String value) {
    final digits = value.replaceAll(RegExp(r'[^0-9]'), '');
    if (!_legacyKey && digits.length == 6 && !_busy) {
      _activate();
    }
  }

  void _toggleLegacy() {
    setState(() {
      _legacyKey = !_legacyKey;
      _key.clear();
    });
  }

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _activate() async {
    final key = _key.text.trim();
    final digits = key.replaceAll(RegExp(r'[^0-9]'), '');
    if (_legacyKey && key.isEmpty) {
      _snack('Paste the licence key you were given first.');
      return;
    }
    if (!_legacyKey && digits.length != 6) {
      _snack('Enter the six-digit activation code.');
      return;
    }

    setState(() => _busy = true);
    try {
      final service = await ref.read(licenceServiceProvider.future);
      final result = _legacyKey
          ? await service.activate(key)
          : await service.activateWithCode(digits);
      if (!mounted) return;

      if (!result.succeeded) {
        _snack(
          result.message.isEmpty
              ? 'This licence key could not be used.'
              : result.message,
        );
        return;
      }

      ref.invalidate(licenceStateProvider);
      ref.read(sessionProvider.notifier).applyLicence(result.state!);
      _key.clear();
      _snack('Licence activated. Writes are now enabled.');
    } catch (error) {
      if (mounted) _snack('Activation failed. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deactivate() async {
    final confirmed = await showConfirmSheet(
      context,
      title: 'Remove this licence?',
      message:
          'The app will return to read-only until a licence is activated again.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy = true);
    try {
      final service = await ref.read(licenceServiceProvider.future);
      await service.deactivate();
      final state = await service.currentState();
      if (!mounted) return;
      ref.invalidate(licenceStateProvider);
      ref.read(sessionProvider.notifier).applyLicence(state);
      _snack('Licence removed from this installation.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final state = ref.watch(licenceStateProvider);
    final canActivate = session.can('licence.activate');

    return AsyncPanel(
      value: state,
      onRetry: () => ref.invalidate(licenceStateProvider),
      builder: (licence) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _ExpiryBanner(state: licence),
          _StatusCard(licence: licence),
          if (licence.payload case final LicencePayload payload)
            _DetailsCard(payload: payload),
          // A phone takes the licence of a computer by scanning its QR code;
          // a licensed computer shows that code.
          if (isPhone) ScanComputerCard(hasLicence: licence.payload != null),
          if (!isPhone && canActivate && licence.payload != null)
            const AddPhoneCard(),
          if (canActivate)
            _PayCard(
              hasLicence: licence.payload != null,
              onPay: () => _pay(
                renewal: licence.payload != null,
                schoolCode: licence.payload?.schoolCode,
              ),
            ),
          _ActivateCard(
            controller: _key,
            busy: _busy,
            canActivate: canActivate,
            hasLicence: licence.payload != null,
            legacyKey: _legacyKey,
            onToggleLegacy: _toggleLegacy,
            onChanged: _onCodeChanged,
            onActivate: _activate,
            onDeactivate: _deactivate,
          ),
        ],
      ),
    );
  }
}

/// Colour-coded warning about the licence's remaining life.
///
/// Quiet when there is time, and louder as the clock runs down, so a school
/// can see at a glance whether it has to act. Lifetime keys show nothing at
/// all — a permanent licence has nothing to nag about.
class _ExpiryBanner extends StatelessWidget {
  const _ExpiryBanner({required this.state});

  final LicenceState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final (colour, icon, title) = _lookFor(state.urgency);
    if (colour == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: colour.withValues(alpha: 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.zero,
          side: BorderSide(color: colour.withValues(alpha: 0.35)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Icon(icon, color: colour, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: colour,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(state.message, style: theme.textTheme.bodySmall),
                    if (state.remainingLabel.isNotEmpty &&
                        state.urgency != LicenceUrgency.unlicensed) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${state.remainingLabel} remaining',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Colour, icon and heading for each level of urgency.
  (Color?, IconData, String) _lookFor(LicenceUrgency urgency) =>
      switch (urgency) {
        LicenceUrgency.none => (null, LucideIcons.info, ''),
        LicenceUrgency.warning => (
          AppColors.accent,
          LucideIcons.triangleAlert,
          'Renew soon',
        ),
        LicenceUrgency.critical => (
          AppColors.danger,
          LucideIcons.clockAlert,
          'Expiring shortly',
        ),
        LicenceUrgency.expired => (
          AppColors.danger,
          LucideIcons.shieldAlert,
          'Read-only',
        ),
        LicenceUrgency.unlicensed => (
          AppColors.info,
          LucideIcons.keyRound,
          'No licence activated',
        ),
        LicenceUrgency.invalid => (
          AppColors.danger,
          LucideIcons.shieldX,
          'Licence not valid here',
        ),
      };
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.licence});

  final LicenceState licence;

  Color get _colour {
    if (licence.allowsWrite) {
      return licence.status == LicenseStatus.inGrace
          ? AppColors.warning
          : AppColors.success;
    }
    return licence.status == LicenseStatus.unlicensed
        ? AppColors.textSecondary
        : AppColors.danger;
  }

  IconData get _icon {
    if (licence.status == LicenseStatus.unlicensed) {
      return LucideIcons.lockOpen;
    }
    if (licence.allowsWrite) return LucideIcons.shieldCheck;
    return LucideIcons.lock;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SectionCard(
      title: 'Licence status',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(_icon, size: 28, color: _colour),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      licence.status.label,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: _colour,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (licence.allowsWrite && licence.daysRemaining >= 0)
                      Text(
                        licence.daysRemaining == 0
                            ? 'Expires today'
                            : '${licence.daysRemaining} days remaining',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      )
                    else if (licence.status == LicenseStatus.inGrace)
                      Text(
                        '${licence.graceDaysRemaining} grace days remaining',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
              Chip(
                label: Text(licence.allowsWrite ? 'Writes on' : 'Read-only'),
                backgroundColor: _colour.withValues(alpha: 0.14),
                side: BorderSide.none,
                labelStyle: theme.textTheme.labelSmall?.copyWith(
                  color: _colour,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          if (licence.message.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(licence.message, style: theme.textTheme.bodyMedium),
          ],
        ],
      ),
    );
  }
}

class _DetailsCard extends StatelessWidget {
  const _DetailsCard({required this.payload});

  final LicencePayload payload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SectionCard(
      title: 'Licence details',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          EntryRow(title: 'Licence ID', trailing: Text(payload.licenceId)),
          EntryRow(title: 'Plan', trailing: Text(payload.plan.label)),
          EntryRow(title: 'Seats', trailing: Text('${payload.seats}')),
          EntryRow(title: 'School', trailing: Text(payload.schoolName)),
          EntryRow(title: 'School code', trailing: Text(payload.schoolCode)),
          EntryRow(
            title: 'Issued',
            trailing: Text(formatStamp(payload.issuedAt)),
          ),
          EntryRow(
            title: 'Expires',
            trailing: Text(
              payload.isLifetime
                  ? 'Never (lifetime)'
                  : formatStamp(payload.expiresAt),
            ),
          ),
          if (payload.issuedTo.isNotEmpty)
            EntryRow(title: 'Issued to', trailing: Text(payload.issuedTo)),
          EntryRow(
            title: 'Machine bound',
            trailing: Text(
              payload.machineId == null || payload.machineId!.isEmpty
                  ? 'Any machine'
                  : 'This machine only',
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final feature in payload.plan.features)
                Chip(
                  label: Text(feature.replaceAll('_', ' ')),
                  visualDensity: VisualDensity.compact,
                  labelStyle: theme.textTheme.labelSmall,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActivateCard extends StatelessWidget {
  const _ActivateCard({
    required this.controller,
    required this.busy,
    required this.canActivate,
    required this.hasLicence,
    required this.legacyKey,
    required this.onToggleLegacy,
    required this.onChanged,
    required this.onActivate,
    required this.onDeactivate,
  });

  final TextEditingController controller;
  final bool busy;
  final bool canActivate;
  final bool hasLicence;
  final bool legacyKey;
  final VoidCallback onToggleLegacy;
  final ValueChanged<String> onChanged;
  final Future<void> Function() onActivate;
  final Future<void> Function() onDeactivate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SectionCard(
      title: hasLicence ? 'Renew or replace' : 'Activate this installation',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            legacyKey
                ? 'Paste the licence key from your admin. It is one long code '
                      'that looks like a random string with a dot in the middle.'
                : 'Enter the six-digit activation code from your admin. Each '
                      'code works on one computer only.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          if (legacyKey)
            TextField(
              controller: controller,
              enabled: canActivate && !busy,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Licence key',
                hintText: 'Paste the whole key here',
              ),
            )
          else
            TextField(
              controller: controller,
              enabled: canActivate && !busy,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                letterSpacing: 8,
                fontWeight: FontWeight.w700,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              onChanged: onChanged,
              decoration: const InputDecoration(
                labelText: 'Activation code',
                hintText: '000000',
                counterText: '',
              ),
            ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: busy ? null : onToggleLegacy,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 32),
              alignment: Alignment.centerLeft,
            ),
            child: Text(
              legacyKey
                  ? 'Use a six-digit activation code'
                  : 'I have an old licence key',
            ),
          ),
          const SizedBox(height: 8),
          if (!canActivate)
            Row(
              children: [
                const Icon(
                  LucideIcons.info,
                  size: 16,
                  color: AppColors.warning,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Only an administrator can activate the licence. '
                    'Ask your admin to sign in.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: busy ? null : onActivate,
                    icon: busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.surface,
                            ),
                          )
                        : const Icon(LucideIcons.shieldCheck),
                    label: Text(hasLicence ? 'Renew licence' : 'Activate'),
                  ),
                ),
                if (hasLicence) ...[
                  const SizedBox(width: 12),
                  TextButton.icon(
                    onPressed: busy ? null : onDeactivate,
                    icon: const Icon(
                      LucideIcons.trash2,
                      size: 18,
                      color: AppColors.danger,
                    ),
                    label: const Text(
                      'Remove',
                      style: TextStyle(color: AppColors.danger),
                    ),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

/// Buy or renew the licence with mobile money.
class _PayCard extends StatelessWidget {
  const _PayCard({required this.hasLicence, required this.onPay});

  final bool hasLicence;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SectionCard(
      title: hasLicence ? 'Renew with Mobile Money' : 'Buy a licence',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            hasLicence
                ? 'Add months to this licence. Paying early adds to the time '
                      'you have left.'
                : 'Pay monthly with MTN MoMo or Airtel Money and the licence '
                      'turns on by itself. Have a coupon? Add it at checkout.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onPay,
            icon: const Icon(LucideIcons.smartphone, size: 16),
            label: Text(hasLicence ? 'Renew now' : 'Pay with Mobile Money'),
          ),
        ],
      ),
    );
  }
}
