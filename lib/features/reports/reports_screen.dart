import 'package:flutter/material.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/needs/need_list_sheet.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';

/// How far back the period reports look.
final reportWindowProvider = StateProvider<int>((ref) => 30);

class ReportsSnapshot {
  const ReportsSnapshot({
    required this.stockValue,
    required this.lowStock,
    required this.byCategory,
    required this.topIssued,
    required this.daily,
    required this.days,
  });

  final double stockValue;
  final List<Map<String, Object?>> lowStock;
  final List<Map<String, Object?>> byCategory;
  final List<Map<String, Object?>> topIssued;
  final List<Map<String, Object?>> daily;
  final int days;
}

final reportsProvider = FutureProvider<ReportsSnapshot>((ref) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  final days = ref.watch(reportWindowProvider);
  final now = DateTime.now().toUtc();
  final from = now.subtract(Duration(days: days));

  return ReportsSnapshot(
    stockValue: await data.movements.stockValue(),
    lowStock: await data.movements.lowStock(),
    byCategory: await data.movements.valueByCategory(),
    topIssued: await data.movements.topIssuedItems(from: from, to: now),
    daily: await data.movements.dailyTotals(from: from, to: now),
    days: days,
  );
});

class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(reportsProvider);
    final days = ref.watch(reportWindowProvider);
    final canExport = ref.watch(sessionProvider).can('reports.export');

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              const Text('Period'),
              const SizedBox(width: 12),
              DropdownButton<int>(
                value: days,
                items: const [
                  DropdownMenuItem(value: 7, child: Text('Last 7 days')),
                  DropdownMenuItem(value: 30, child: Text('Last 30 days')),
                  DropdownMenuItem(value: 90, child: Text('Last 90 days')),
                ],
                onChanged: (value) =>
                    ref.read(reportWindowProvider.notifier).state =
                        value ?? days,
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Refresh',
                onPressed: () => ref.invalidate(reportsProvider),
                icon: const Icon(LucideIcons.refreshCw),
              ),
            ],
          ),
        ),
        Expanded(
          child: AsyncPanel(
            value: snapshot,
            onRetry: () => ref.invalidate(reportsProvider),
            builder: (data) => ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SectionCard(
                  title: 'Stock on hand',
                  child: Text(
                    '${formatAmount(data.stockValue)} RWF',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                SectionCard(
                  title: 'Value by category',
                  child: data.byCategory.isEmpty
                      ? const Text('No categories yet.')
                      : Column(
                          children: [
                            for (final row in data.byCategory)
                              EntryRow(
                                title: row['category_name']?.toString() ?? '',
                                subtitle:
                                    '${row['items']} item${(row['items'] as num?) == 1 ? '' : 's'}',
                                trailing: Text(
                                  formatAmount((row['value'] as num?) ?? 0),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                          ],
                        ),
                ),
                SectionCard(
                  title: 'Low stock (${data.lowStock.length})',
                  trailing: canExport
                      ? TextButton(
                          onPressed: () => openNeedListSheet(
                            context,
                            ref,
                            purpose: 'Reorder — low stock',
                          ),
                          child: const Text('Export need list'),
                        )
                      : null,
                  child: data.lowStock.isEmpty
                      ? const Text('Nothing is below its reorder level.')
                      : Column(
                          children: [
                            for (final row in data.lowStock)
                              EntryRow(
                                title: row['item_name']?.toString() ?? '',
                                subtitle:
                                    '${row['category_name'] ?? ''} · reorder at ${row['reorder_level']}',
                                trailing: Text(
                                  '${row['quantity']}',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: AppColors.warning),
                                ),
                              ),
                          ],
                        ),
                ),
                SectionCard(
                  title: 'Most issued · last ${data.days} days',
                  child: data.topIssued.isEmpty
                      ? const Text('Nothing has been issued in this period.')
                      : Column(
                          children: [
                            for (final row in data.topIssued)
                              EntryRow(
                                title: row['item_name']?.toString() ?? '',
                                subtitle:
                                    '${formatAmount((row['value'] as num?) ?? 0)} RWF',
                                trailing: Text(
                                  '${row['quantity']}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                          ],
                        ),
                ),
                SectionCard(
                  title: 'Daily movements',
                  child: data.daily.isEmpty
                      ? const Text('No movements in this period.')
                      : Column(
                          children: [
                            for (final row in data.daily)
                              EntryRow(
                                title: row['day']?.toString() ?? '',
                                subtitle:
                                    'in ${row['received']} · out ${row['issued']}',
                                trailing: Text(
                                  '${row['movements']} movements',
                                  style: Theme.of(context).textTheme.bodySmall,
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
}

/// Kept next to the report so the dashboard can reuse the same query shape.
Future<List<StockLevel>> levelsForReport(WidgetRef ref) async {
  final data = await ref.read(appDataProvider.future);
  return data.items.stockLevels();
}
