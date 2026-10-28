import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/features/common/skeleton.dart';
import 'package:kontaa/features/shell/destinations.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';
import 'package:kontaa/features/sync/realtime_controller.dart';
import 'package:kontaa/features/sync/sync_controller.dart';
import 'package:kontaa/data/remote/realtime_transport.dart';
import 'package:kontaa/services/licence/licence_providers.dart';

/// Everything the dashboard shows, read in one pass from the local database.
class DashboardSnapshot {
  const DashboardSnapshot({
    required this.schoolName,
    required this.items,
    required this.categories,
    required this.lowStock,
    required this.stockValue,
    required this.users,
    required this.pendingSync,
  });

  final String schoolName;
  final int items;
  final int categories;
  final int lowStock;
  final double stockValue;
  final int users;
  final int pendingSync;
}

final dashboardProvider = FutureProvider<DashboardSnapshot>((ref) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);

  final school = await data.school.current();
  final levels = await data.items.stockLevels();
  final lowStock = levels.where((l) => l.isBelowReorder).length;
  final value = levels.fold<double>(0, (sum, level) => sum + level.value);
  final counts = await data.outbox.counts();

  return DashboardSnapshot(
    schoolName: school?.name ?? '',
    items: levels.length,
    categories: (await data.categories.active()).length,
    lowStock: lowStock,
    stockValue: value,
    users: await data.users.activeCount(),
    pendingSync: counts.unsynced,
  );
});

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  /// Small indicator of how remote changes reach this screen: subscribed to
  /// the server's change stream, or falling back to the periodic sync.
  Widget _liveUpdateBadge(BuildContext context, WidgetRef ref) {
    final status = ref.watch(realtimeStatusProvider);
    final live = status == RealtimeStatus.connected;
    final label = switch (status) {
      RealtimeStatus.connected => 'Live updates',
      RealtimeStatus.connecting || RealtimeStatus.retrying => 'Reconnecting…',
      _ => 'Updates every 90s',
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          live ? LucideIcons.wifi : LucideIcons.wifiOff,
          size: 14,
          color: AppColors.textSecondary,
        ),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(dashboardProvider);

    return snapshot.when(
      loading: () => const DashboardSkeleton(),
      error: (error, _) => _DashboardError(
        message: error.toString(),
        onRetry: () => ref.invalidate(dashboardProvider),
      ),
      data: (data) => RefreshIndicator(
        onRefresh: () async => ref.refresh(dashboardProvider.future),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (data.schoolName.isNotEmpty) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      data.schoolName,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  _liveUpdateBadge(context, ref),
                ],
              ),
              const SizedBox(height: 12),
            ],

            const _DashboardActivationBanner(),

            // Quick Actions Bar for Storekeeper
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  FilledButton.icon(
                    onPressed: () => _open(ref, ShellDestination.movements),
                    icon: const Icon(LucideIcons.arrowDownLeft, size: 16),
                    label: const Text('Receive Goods'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: () => _open(ref, ShellDestination.movements),
                    icon: const Icon(LucideIcons.arrowUpRight, size: 16),
                    label: const Text('Issue Stock'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => _open(ref, ShellDestination.inventory),
                    icon: const Icon(LucideIcons.plus, size: 16),
                    label: const Text('New Item'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => _open(ref, ShellDestination.requisitions),
                    icon: const Icon(LucideIcons.clipboardList, size: 16),
                    label: const Text('Requisitions'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Low Stock Alert Banner
            if (data.lowStock > 0) ...[
              Card(
                elevation: 0,
                color: AppColors.warning.withValues(alpha: 0.12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.zero,
                  side: BorderSide(
                    color: AppColors.warning.withValues(alpha: 0.35),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        LucideIcons.triangleAlert,
                        color: AppColors.warning,
                        size: 24,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${data.lowStock} item${data.lowStock == 1 ? '' : 's'} at or below reorder level',
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Supplies are running low. Review stock to reorder in time.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () => _open(ref, ShellDestination.reports),
                        child: const Text('View Report'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],

            // Pending Sync Banner
            if (data.pendingSync > 0) ...[
              Card(
                elevation: 0,
                color: AppColors.info.withValues(alpha: 0.10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.zero,
                  side: BorderSide(
                    color: AppColors.info.withValues(alpha: 0.3),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        LucideIcons.cloudUpload,
                        color: AppColors.info,
                        size: 22,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '${data.pendingSync} offline change${data.pendingSync == 1 ? '' : 's'} waiting to sync to the server.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      TextButton(
                        onPressed: () async {
                          final coordinator = ref.read(syncCoordinatorProvider);
                          final result = await coordinator.syncNow();
                          if (context.mounted) {
                            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                              SnackBar(
                                content: Text(
                                  result.error != null
                                      ? 'Sync error: ${result.error}'
                                      : 'Synced ${result.pushed} changes.',
                                ),
                              ),
                            );
                          }
                        },
                        child: const Text('Sync Now'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],

            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _MetricCard(
                  label: 'Items',
                  value: '${data.items}',
                  icon: LucideIcons.box,
                  onTap: () => _open(ref, ShellDestination.inventory),
                ),
                _MetricCard(
                  label: 'Categories',
                  value: '${data.categories}',
                  icon: LucideIcons.layers,
                ),
                _MetricCard(
                  label: 'Low stock',
                  value: '${data.lowStock}',
                  icon: LucideIcons.trendingDown,
                  emphasis: data.lowStock > 0,
                  onTap: () => _open(ref, ShellDestination.reports),
                ),
                _MetricCard(
                  label: 'Stock value (RWF)',
                  value: _formatValue(data.stockValue),
                  icon: LucideIcons.wallet,
                ),
                _MetricCard(
                  label: 'Users',
                  value: '${data.users}',
                  icon: LucideIcons.users,
                ),
                _MetricCard(
                  label: 'Waiting to sync',
                  value: '${data.pendingSync}',
                  icon: LucideIcons.cloudUpload,
                  emphasis: data.pendingSync > 0,
                  onTap: () => _open(ref, ShellDestination.sync),
                ),
              ],
            ),
            // Only for a school that has not added anything yet.
            if (data.items == 0) ...[
              const SizedBox(height: 24),
              Card(
                elevation: 0,
                color: AppColors.surface,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Getting started',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Set up your stores, categories and items, then record '
                        'receipts and issues. Everything is written to this '
                        'computer first and uploaded when the school server is '
                        'reachable.',
                        style: TextStyle(color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Next: add your first item under Inventory.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Groups thousands so a six-figure stock value stays readable.
  static String _formatValue(double value) {
    final rounded = value.round().toString();
    final buffer = StringBuffer();
    for (var i = 0; i < rounded.length; i++) {
      if (i > 0 && (rounded.length - i) % 3 == 0) buffer.write(',');
      buffer.write(rounded[i]);
    }
    return buffer.toString();
  }
}

/// One-tap activation on the dashboard, where an administrator already is.
///
/// The licence screen has the details; this banner is the shortest path from
/// "the app is read-only" to "this computer is activated".
class _DashboardActivationBanner extends ConsumerStatefulWidget {
  const _DashboardActivationBanner();

  @override
  ConsumerState<_DashboardActivationBanner> createState() =>
      _DashboardActivationBannerState();
}

class _DashboardActivationBannerState
    extends ConsumerState<_DashboardActivationBanner> {
  bool _busy = false;

  Future<void> _activate() async {
    setState(() => _busy = true);
    try {
      final service = await ref.read(licenceServiceProvider.future);
      final result = await service.checkIn();
      ref.invalidate(licenceStateProvider);
      ref.invalidate(activationStatusProvider);
      ref.read(sessionProvider.notifier).applyLicence(result.state);
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            result.state.allowsWrite
                ? 'This computer is activated. You can write again.'
                : result.message.isNotEmpty
                ? result.message
                : result.state.message,
          ),
        ),
      );
    } on Object {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text(
              'Could not check activation. Check the connection and try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final licence = ref.watch(licenceStateProvider).valueOrNull;
    if (licence == null || licence.allowsWrite) {
      return const SizedBox.shrink();
    }
    final session = ref.watch(sessionProvider);
    final canActivate = session.can('licence.activate');
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        elevation: 0,
        color: AppColors.warning.withValues(alpha: 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.zero,
          side: BorderSide(color: AppColors.warning.withValues(alpha: 0.35)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                LucideIcons.shieldAlert,
                color: AppColors.warning,
                size: 26,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'This computer is read-only',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(licence.message, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: canActivate
                          ? FilledButton.icon(
                              onPressed: _busy ? null : _activate,
                              icon: _busy
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      LucideIcons.shieldCheck,
                                      size: 16,
                                    ),
                              label: const Text('Activate now'),
                            )
                          : TextButton(
                              onPressed: () =>
                                  _open(ref, ShellDestination.licence),
                              child: const Text('View licence'),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.icon,
    this.emphasis = false,
    this.onTap,
  });

  final String label;
  final String value;
  final IconData icon;
  final bool emphasis;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SizedBox(
      width: 168,
      child: Card(
        elevation: 0,
        color: AppColors.surface,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: emphasis ? AppColors.warning : AppColors.primary,
                ),
                const SizedBox(height: 12),
                Text(
                  value,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: emphasis ? AppColors.warning : AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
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

/// Sends the user to another sidebar destination.
void _open(WidgetRef ref, ShellDestination destination) {
  ref.read(shellDestinationProvider.notifier).state = destination;
}

class _DashboardError extends StatelessWidget {
  const _DashboardError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              LucideIcons.circleAlert,
              size: 48,
              color: AppColors.danger,
            ),
            const SizedBox(height: 12),
            Text(
              'Could not read local data',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(LucideIcons.refreshCw),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
