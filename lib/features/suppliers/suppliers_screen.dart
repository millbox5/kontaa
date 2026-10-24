import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/models/supplier.dart';
import 'package:kontaa/features/common/illustration.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';

/// Suppliers with how much the school has bought from each.
final suppliersProvider = FutureProvider<List<Map<String, Object?>>>((
  ref,
) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  return data.suppliers.withPurchaseTotals();
});

class SuppliersScreen extends ConsumerWidget {
  const SuppliersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final suppliers = ref.watch(suppliersProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              const Spacer(),
              FilledButton.icon(
                onPressed: () => _add(context, ref),
                icon: const Icon(LucideIcons.plus),
                label: const Text('Supplier'),
              ),
            ],
          ),
        ),
        Expanded(
          child: AsyncPanel(
            value: suppliers,
            onRetry: () => ref.invalidate(suppliersProvider),
            builder: (rows) => rows.isEmpty
                ? EmptyState(
                    illustration: Illustrations.suppliers,
                    title: 'No suppliers yet',
                    message:
                        'Record who the school buys from, so receipts can name them.',
                    action: FilledButton.icon(
                      onPressed: () => _add(context, ref),
                      icon: const Icon(LucideIcons.plus),
                      label: const Text('Add a supplier'),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      SectionCard(
                        title:
                            '${rows.length} supplier'
                            '${rows.length == 1 ? '' : 's'}',
                        child: Column(
                          children: [
                            for (final row in rows)
                              EntryRow(
                                title: row['name']?.toString() ?? 'Supplier',
                                subtitle: [
                                  if ((row['contact_person'] ?? '')
                                      .toString()
                                      .isNotEmpty)
                                    row['contact_person'].toString(),
                                  if ((row['phone'] ?? '')
                                      .toString()
                                      .isNotEmpty)
                                    row['phone'].toString(),
                                ].join(' · '),
                                trailing: Text(
                                  formatAmount(
                                    (row['purchase_total'] as num?) ?? 0,
                                  ),
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: AppColors.textSecondary,
                                      ),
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

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    if (!ensureLicenceWritable(context, ref)) return;
    final values = await showFormDialog(
      context,
      title: 'New supplier',
      fields: const [
        FormFieldSpec('name', 'Supplier name'),
        FormFieldSpec('contact', 'Contact person', required: false),
        FormFieldSpec('phone', 'Phone', required: false),
        FormFieldSpec('tin', 'TIN', required: false, hint: 'Optional'),
      ],
      submitLabel: 'Add supplier',
    );
    if (values == null || !context.mounted) return;

    await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      final now = DateTime.now().toUtc();
      await data.suppliers.save(
        Supplier(
          id: data.newId(),
          code: await data.suppliers.nextCode(),
          name: values['name']!,
          contactPerson: values['contact'] ?? '',
          phone: values['phone'] ?? '',
          tin: (values['tin'] ?? '').isEmpty ? null : values['tin'],
          createdAt: now,
          updatedAt: now,
        ),
      );

      ref.invalidate(suppliersProvider);
    }, message: 'Adding supplier…');
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('${values['name']} added.')));
    }
  }
}
