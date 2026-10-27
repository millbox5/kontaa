import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/models/sync.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/sync/sync_controller.dart';

export 'package:kontaa/features/sync/sync_controller.dart'
    show
        syncEngineProvider,
        syncHealthDetailProvider,
        openConflictsProvider,
        syncCoordinatorProvider;

class SyncHealthScreen extends ConsumerStatefulWidget {
  const SyncHealthScreen({super.key});

  @override
  ConsumerState<SyncHealthScreen> createState() => _SyncHealthScreenState();
}

class _SyncHealthScreenState extends ConsumerState<SyncHealthScreen> {
  String? _result;

  @override
  Widget build(BuildContext context) {
    final health = ref.watch(syncHealthDetailProvider);
    final conflicts = ref.watch(openConflictsProvider);
    final coordinator = ref.watch(syncCoordinatorProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              if (_result != null)
                Expanded(
                  child: Text(
                    _result!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              else
                const Spacer(),
              OutlinedButton.icon(
                onPressed: () async {
                  final server = await coordinator.checkServer();
                  if (!context.mounted) return;
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: Text(
                        server.reachable
                            ? 'Connected to ${server.version ?? 'the server'}.'
                            : 'Cannot reach the server: ${server.message}',
                      ),
                      backgroundColor: server.reachable
                          ? AppColors.primary
                          : AppColors.danger,
                    ),
                  );
                },
                icon: const Icon(LucideIcons.wifi, size: 16),
                label: const Text('Check connection'),
              ),
              const SizedBox(width: 8),
              BusyButton(
                onPressed: _runNow,
                busyLabel: 'Syncing…',
                icon: const Icon(LucideIcons.refreshCw, size: 18),
                label: const Text('Sync now'),
              ),
            ],
          ),
        ),
        Expanded(
          child: AsyncPanel(
            value: health,
            onRetry: () {
              ref.invalidate(syncHealthDetailProvider);
              ref.invalidate(openConflictsProvider);
            },
            builder: (data) => ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SectionCard(
                  title: 'State',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            _indicatorIcon(data),
                            color: _indicatorColor(data),
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            data.indicator.toUpperCase(),
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(color: _indicatorColor(data)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        data.message.isEmpty
                            ? 'Waiting for the first run.'
                            : data.message,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Server: ${data.serverUrl.isEmpty ? 'not configured' : data.serverUrl}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _redownload,
                          icon: const Icon(LucideIcons.download, size: 16),
                          label: const Text('Download everything again'),
                        ),
                      ),
                    ],
                  ),
                ),

                // Conflicts Section (Human Decision Needed)
                conflicts.when(
                  loading: () => const SizedBox.shrink(),
                  error: (_, _) => const SizedBox.shrink(),
                  data: (conflictList) {
                    if (conflictList.isEmpty) return const SizedBox.shrink();
                    return SectionCard(
                      title:
                          'Conflicts requiring your decision (${conflictList.length})',
                      child: Column(
                        children: [
                          for (final conflict in conflictList)
                            Card(
                              elevation: 0,
                              color: AppColors.warning.withValues(alpha: 0.1),
                              margin: const EdgeInsets.symmetric(vertical: 6),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(
                                          LucideIcons.triangleAlert,
                                          color: AppColors.warning,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            '${conflict.entity.toUpperCase()} · ${conflict.entityId}',
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleSmall
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'Modified locally at ${formatStamp(conflict.localUpdatedAt)} and on server at ${formatStamp(conflict.remoteUpdatedAt)}.',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        BusyButton(
                                          variant: BusyButtonVariant.outlined,
                                          onPressed: () async {
                                            await coordinator.resolveConflict(
                                              conflict,
                                              keepLocal: false,
                                            );
                                            if (context.mounted) {
                                              ScaffoldMessenger.maybeOf(
                                                context,
                                              )?.showSnackBar(
                                                const SnackBar(
                                                  content: Text(
                                                    'Server version kept.',
                                                  ),
                                                ),
                                              );
                                            }
                                          },
                                          label: const Text('Keep Server'),
                                        ),
                                        const SizedBox(width: 8),
                                        BusyButton(
                                          onPressed: () async {
                                            await coordinator.resolveConflict(
                                              conflict,
                                              keepLocal: true,
                                            );
                                            if (context.mounted) {
                                              ScaffoldMessenger.maybeOf(
                                                context,
                                              )?.showSnackBar(
                                                const SnackBar(
                                                  content: Text(
                                                    'Local version kept and queued.',
                                                  ),
                                                ),
                                              );
                                            }
                                          },
                                          label: const Text('Keep My Version'),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),

                SectionCard(
                  title: 'Queue',
                  child: Column(
                    children: [
                      EntryRow(
                        title: 'Waiting to upload',
                        trailing: Text('${data.pendingCount}'),
                      ),
                      EntryRow(
                        title: 'Failed',
                        trailing: Text('${data.failedCount}'),
                      ),
                      EntryRow(
                        title: 'Conflicts',
                        trailing: Text('${data.conflictCount}'),
                      ),
                      EntryRow(
                        title: 'Uploaded',
                        trailing: Text('${data.syncedCount}'),
                      ),
                    ],
                  ),
                ),
                SectionCard(
                  title: 'Last runs',
                  child: Column(
                    children: [
                      EntryRow(
                        title: 'Last success',
                        trailing: Text(formatStamp(data.lastSuccessAt)),
                      ),
                      EntryRow(
                        title: 'Last attempt',
                        trailing: Text(formatStamp(data.lastAttemptAt)),
                      ),
                      EntryRow(
                        title: 'Server version',
                        trailing: Text(data.serverVersion ?? '—'),
                      ),
                    ],
                  ),
                ),
                if (data.failures.isNotEmpty)
                  SectionCard(
                    title: 'Recent failures (${data.failures.length})',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Align(
                          alignment: Alignment.centerRight,
                          child: BusyButton(
                            variant: BusyButtonVariant.text,
                            busyLabel: 'Retrying…',
                            onPressed: () async {
                              final count = await coordinator.retryAllFailed();
                              if (context.mounted) {
                                ScaffoldMessenger.maybeOf(
                                  context,
                                )?.showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Retrying $count item${count == 1 ? '' : 's'}.',
                                    ),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(LucideIcons.refreshCw, size: 16),
                            label: const Text('Retry all failed'),
                          ),
                        ),
                        for (final failure in data.failures)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  child: EntryRow(
                                    title:
                                        '${failure.entity} · ${failure.entityId}',
                                    subtitle:
                                        '${failure.lastError ?? ''} (${failure.attempts} attempts)',
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Discard change',
                                  icon: const Icon(
                                    LucideIcons.trash2,
                                    size: 18,
                                  ),
                                  onPressed: () =>
                                      withBusyOverlay(context, () async {
                                        await coordinator.discardChange(
                                          failure.entity,
                                          failure.entityId,
                                        );
                                        if (context.mounted) {
                                          ScaffoldMessenger.maybeOf(
                                            context,
                                          )?.showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Queued change discarded.',
                                              ),
                                            ),
                                          );
                                        }
                                      }, message: 'Discarding…'),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  IconData _indicatorIcon(SyncHealth data) => switch (data.indicator) {
    'healthy' => LucideIcons.checkCircle,
    'busy' => LucideIcons.cloudUpload,
    'degraded' => LucideIcons.circleAlert,
    _ => LucideIcons.cloudOff,
  };

  Color _indicatorColor(SyncHealth data) => switch (data.indicator) {
    'healthy' => AppColors.success,
    'busy' => AppColors.info,
    'degraded' => AppColors.warning,
    _ => AppColors.danger,
  };

  /// Pushes the queue and pulls changes. Failure is reported, never swallowed.
  /// Fetches every record of the school again, for a device that is missing
  /// data the other computers have.
  Future<void> _redownload() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Download everything again?'),
        content: const Text(
          'Kontaa will fetch all of the school\'s records from the server '
          'again. Changes saved on this device are kept and still upload. '
          'Use this if this device shows less than the other computers.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Download'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _result = 'Downloading everything…');
    final result = await ref
        .read(syncCoordinatorProvider)
        .syncNow(redownload: true);
    if (!mounted) return;
    setState(() {
      _result =
          result.error ??
          'Downloaded ${result.pulled} records from the server.';
    });
  }

  Future<void> _runNow() async {
    setState(() => _result = null);

    try {
      final coordinator = ref.read(syncCoordinatorProvider);
      final result = await coordinator.syncNow();
      if (!mounted) return;
      setState(() {
        _result =
            result.error ??
            'Uploaded ${result.pushed}, downloaded ${result.pulled}'
                '${result.conflicts > 0 ? ', ${result.conflicts} conflicts' : ''}.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _result = 'Sync failed: $error');
    }
  }
}
