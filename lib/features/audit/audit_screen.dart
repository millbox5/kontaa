import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/features/common/illustration.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';

final auditProvider = FutureProvider<List<Map<String, Object?>>>((ref) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  return data.audit.listDetailed(limit: 200);
});

class AuditScreen extends ConsumerWidget {
  const AuditScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(auditProvider);
    final session = ref.watch(sessionProvider);

    if (!session.can('audit.view')) {
      return const EmptyState(
        icon: LucideIcons.lock,
        title: 'No access',
        message: 'Auditors and administrators can read the audit trail.',
      );
    }

    return AsyncPanel(
      value: entries,
      onRetry: () => ref.invalidate(auditProvider),
      builder: (rows) => rows.isEmpty
          ? const EmptyState(
              illustration: Illustrations.organising,
              title: 'Nothing recorded yet',
              message: 'Sign-ins, edits and approvals are written here.',
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SectionCard(
                  title: '${rows.length} recent entries',
                  child: Column(
                    children: [
                      for (final row in rows)
                        EntryRow(
                          title:
                              '${row['action']} · ${row['entity']}'
                              '${(row['entity_id'] ?? '').toString().isEmpty ? '' : ' (${row['entity_id']})'}',
                          subtitle: [
                            if ((row['performed_by_name'] ?? '')
                                .toString()
                                .isNotEmpty)
                              row['performed_by_name'].toString(),
                            if ((row['summary'] ?? '').toString().isNotEmpty)
                              row['summary'].toString(),
                          ].join(' · '),
                          trailing: Text(
                            formatStamp(_date(row['performed_at'])),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  static DateTime? _date(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;
}
