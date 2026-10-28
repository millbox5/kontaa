import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/licence.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/licence/payment_sheet.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/licence/activation_licence_service.dart';
import 'package:kontaa/services/licence/licence_providers.dart';

/// Shows activation and lets an administrator buy or renew the licence.
///
/// There is no code to type: the school account activates each computer, and
/// the last answer is cached so a normal internet outage does not stop work.
class LicenceScreen extends ConsumerStatefulWidget {
  const LicenceScreen({super.key});

  @override
  ConsumerState<LicenceScreen> createState() => _LicenceScreenState();
}

class _LicenceScreenState extends ConsumerState<LicenceScreen> {
  bool _busy = false;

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
    if (applied && mounted) {
      ref.invalidate(licenceStateProvider);
      ref.invalidate(activationStatusProvider);
    }
  }

  Future<void> _checkAgain() async {
    setState(() => _busy = true);
    try {
      final service = await ref.read(licenceServiceProvider.future);
      final result = await service.checkIn();
      ref.invalidate(licenceStateProvider);
      ref.invalidate(activationStatusProvider);
      ref.read(sessionProvider.notifier).applyLicence(result.state);
      if (!mounted) return;
      if (result.state.allowsWrite) {
        _snack('Activation confirmed. Writes are enabled.');
      } else {
        _snack(
          result.message.isNotEmpty ? result.message : result.state.message,
        );
      }
    } on Object {
      if (mounted) {
        _snack(
          'Could not check activation. Check the connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final state = ref.watch(licenceStateProvider);
    final activation = ref.watch(activationStatusProvider).valueOrNull;
    final canPay = session.can('licence.activate');

    return AsyncPanel(
      value: state,
      onRetry: () => ref.invalidate(licenceStateProvider),
      builder: (licence) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _ExpiryBanner(state: licence),
          _StatusCard(licence: licence),
          _ActivationCard(
            status: activation,
            busy: _busy,
            onCheck: _checkAgain,
          ),
          if (licence.payload case final LicencePayload payload)
            _DetailsCard(payload: payload, cached: licence.cachedActivation),
          if (canPay)
            _PayCard(
              hasLicence: licence.payload != null,
              onPay: () => _pay(
                renewal: licence.payload != null,
                schoolCode: licence.payload?.schoolCode,
              ),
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
          'Reconnect soon',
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
          LucideIcons.shieldOff,
          'No licence activated',
        ),
        LicenceUrgency.invalid => (
          AppColors.danger,
          LucideIcons.shieldX,
          'Licence not active',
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
                        licence.cachedActivation
                            ? licence.daysRemaining == 0
                                  ? 'Reconnect today'
                                  : '${licence.daysRemaining} offline days '
                                        'remaining'
                            : licence.daysRemaining == 0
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

/// What the school's licence server last said about this computer.
class _ActivationCard extends StatelessWidget {
  const _ActivationCard({
    required this.status,
    required this.busy,
    required this.onCheck,
  });

  final ActivationStatus? status;
  final bool busy;
  final Future<void> Function() onCheck;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = this.status;
    final active = status?.active == true && status?.expired == false;

    return SectionCard(
      title: 'Activation',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            active
                ? 'This computer is activated by your school. No code is '
                      'needed.'
                : status?.expired == true
                ? 'The offline confirmation has ended. Reconnect to confirm '
                      'this computer is still activated.'
                : 'Ask your school administrator to activate this computer. '
                      'It happens automatically once the school licence is '
                      'active and a seat is free.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          if (status != null) ...[
            EntryRow(
              title: 'Seats',
              trailing: Text(
                status.seats == 0
                    ? 'None allocated'
                    : '${status.used} of ${status.seats} used',
              ),
            ),
            EntryRow(
              title: 'Last checked',
              trailing: Text(
                status.checkedAt == null
                    ? 'Never'
                    : formatStamp(status.checkedAt!),
              ),
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: busy ? null : onCheck,
                  icon: busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.surface,
                          ),
                        )
                      : const Icon(LucideIcons.refreshCw, size: 18),
                  label: const Text('Check again'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Activation is confirmed with the school account. After a '
            'successful check this computer keeps writing offline for '
            '${activationOfflineGrace.inDays} days.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailsCard extends StatelessWidget {
  const _DetailsCard({required this.payload, required this.cached});

  final LicencePayload payload;
  final bool cached;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SectionCard(
      title: cached ? 'Activation details' : 'Licence details',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          EntryRow(title: 'Licence ID', trailing: Text(payload.licenceId)),
          EntryRow(title: 'Plan', trailing: Text(payload.plan.label)),
          EntryRow(title: 'Seats', trailing: Text('${payload.seats}')),
          EntryRow(title: 'School', trailing: Text(payload.schoolName)),
          EntryRow(title: 'School code', trailing: Text(payload.schoolCode)),
          EntryRow(
            title: cached ? 'Last confirmed' : 'Issued',
            trailing: Text(formatStamp(payload.issuedAt)),
          ),
          EntryRow(
            title: cached ? 'Offline until' : 'Expires',
            trailing: Text(
              payload.isLifetime
                  ? 'Never (lifetime)'
                  : formatStamp(payload.expiresAt),
            ),
          ),
          if (payload.issuedTo.isNotEmpty)
            EntryRow(title: 'Issued to', trailing: Text(payload.issuedTo)),
          if (!cached)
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
