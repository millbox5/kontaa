import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/domain/models/requisition.dart';
import 'package:kontaa/features/common/illustration.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/needs/need_list_sheet.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';

class RequisitionBoard {
  const RequisitionBoard({required this.rows, required this.counts});

  final List<Map<String, Object?>> rows;
  final Map<RequisitionStatus, int> counts;
}

final requisitionBoardProvider = FutureProvider<RequisitionBoard>((ref) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  return RequisitionBoard(
    rows: await data.requisitions.listDetailed(),
    counts: await data.requisitions.countsByStatus(),
  );
});

final requisitionItemsProvider = FutureProvider<List<Item>>((ref) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  return data.items.active();
});

class RequisitionsScreen extends ConsumerWidget {
  const RequisitionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final board = ref.watch(requisitionBoardProvider);
    final session = ref.watch(sessionProvider);
    final canApprove = session.can('requisitions.approve');
    final canExport = session.can('reports.export');

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              const Spacer(),
              if (canExport) ...[
                OutlinedButton.icon(
                  onPressed: session.isSignedIn
                      ? () => openNeedListSheet(context, ref)
                      : null,
                  icon: const Icon(LucideIcons.clipboardList),
                  label: const Text('Need list'),
                ),
                const SizedBox(width: 12),
              ],
              FilledButton.icon(
                onPressed: session.isSignedIn
                    ? () => _raise(context, ref)
                    : null,
                icon: const Icon(LucideIcons.plus),
                label: const Text('Requisition'),
              ),
            ],
          ),
        ),
        Expanded(
          child: AsyncPanel(
            value: board,
            onRetry: () => ref.invalidate(requisitionBoardProvider),
            builder: (data) => ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SectionCard(
                  title: 'Board',
                  child: Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    children: [
                      for (final status in RequisitionStatus.values)
                        Chip(
                          label: Text(
                            '${status.label}: ${data.counts[status] ?? 0}',
                          ),
                        ),
                    ],
                  ),
                ),
                if (data.rows.isEmpty)
                  const EmptyState(
                    illustration: Illustrations.requisitions,
                    title: 'No requisitions yet',
                    message:
                        'A department head raises one here; a storekeeper '
                        'issues against it once it is approved.',
                  )
                else
                  SectionCard(
                    title: 'Requisitions',
                    child: Column(
                      children: [
                        for (final row in data.rows)
                          EntryRow(
                            title:
                                '${row['code']} · '
                                '${row['requester_name'] ?? 'Unknown'}',
                            subtitle:
                                '${row['status']} · '
                                '${row['line_count']} line'
                                '${(row['line_count'] as num?) == 1 ? '' : 's'} · '
                                '${formatStamp(_date(row['requested_at']))}',
                            trailing:
                                canApprove &&
                                    row['status'] ==
                                        RequisitionStatus.submitted.storageKey
                                ? BusyButton(
                                    variant: BusyButtonVariant.text,
                                    onPressed: () => _approve(
                                      context,
                                      ref,
                                      row['id']!.toString(),
                                      session.user?.id ?? '',
                                    ),
                                    label: const Text('Approve'),
                                  )
                                : null,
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

  Future<void> _raise(BuildContext context, WidgetRef ref) async {
    if (!ensureLicenceWritable(context, ref)) return;
    final items = await ref.read(requisitionItemsProvider.future);
    if (items.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text(
              'Add items under Inventory before raising a request.',
            ),
          ),
        );
      }
      return;
    }
    if (!context.mounted) return;

    final session = ref.read(sessionProvider);
    final draft = await showModalBottomSheet<_RequisitionDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => _RequisitionSheet(
        items: items,
        department: session.user?.department ?? '',
      ),
    );
    if (draft == null || !context.mounted) return;

    final requisition = await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      final store = await data.ensureDefaultStore();
      final now = DateTime.now().toUtc();
      final id = data.newId();

      final requisition = Requisition(
        id: id,
        code: await data.requisitions.nextCode(),
        department: draft.department,
        requestedBy: session.user?.id ?? '',
        requestedAt: now,
        status: RequisitionStatus.draft,
        purpose: draft.purpose,
        storeId: store.id,
        lines: [
          RequisitionLine(
            id: data.newId(),
            requisitionId: id,
            itemId: draft.itemId,
            quantityRequested: draft.quantity,
            createdAt: now,
            updatedAt: now,
          ),
        ],
        createdAt: now,
        updatedAt: now,
      );

      await data.requisitions.saveWithLines(requisition);
      // Submitted straight away: a draft nobody submits helps nobody.
      await data.requisitions.submit(id);
      return requisition;
    }, message: 'Submitting request…');

    ref.invalidate(requisitionBoardProvider);
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('${requisition.code} submitted.')),
      );
    }
  }

  Future<void> _approve(
    BuildContext context,
    WidgetRef ref,
    String id,
    String approverId,
  ) async {
    if (!ensureLicenceWritable(context, ref)) return;
    final data = await ref.read(appDataProvider.future);
    await data.requisitions.approve(id, approvedBy: approverId);
    ref.invalidate(requisitionBoardProvider);
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('Requisition approved.')));
    }
  }

  static DateTime? _date(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;
}

class _RequisitionDraft {
  const _RequisitionDraft({
    required this.itemId,
    required this.quantity,
    required this.department,
    required this.purpose,
  });

  final String itemId;
  final int quantity;
  final String department;
  final String purpose;
}

class _RequisitionSheet extends StatefulWidget {
  const _RequisitionSheet({required this.items, required this.department});

  final List<Item> items;
  final String department;

  @override
  State<_RequisitionSheet> createState() => _RequisitionSheetState();
}

class _RequisitionSheetState extends State<_RequisitionSheet> {
  final _quantity = TextEditingController(text: '1');
  final _purpose = TextEditingController();
  late final _department = TextEditingController(text: widget.department);
  late String _itemId = widget.items.first.id;
  String? _error;

  @override
  void dispose() {
    _quantity.dispose();
    _purpose.dispose();
    _department.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        MediaQuery.of(context).viewPadding.bottom +
            16 +
            MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('New requisition', style: theme.textTheme.titleLarge),
          const SizedBox(height: 16),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: _itemId,
                    decoration: const InputDecoration(labelText: 'Item'),
                    items: [
                      for (final item in widget.items)
                        DropdownMenuItem(
                          value: item.id,
                          child: Text(item.name),
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _itemId = value ?? _itemId),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _quantity,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Quantity'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _department,
                    decoration: const InputDecoration(labelText: 'Department'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _purpose,
                    decoration: const InputDecoration(labelText: 'Purpose'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.danger,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () {
                    final quantity = int.tryParse(_quantity.text.trim()) ?? 0;
                    if (quantity <= 0) {
                      setState(
                        () => _error = 'Quantity must be more than zero.',
                      );
                      return;
                    }
                    Navigator.of(context).pop(
                      _RequisitionDraft(
                        itemId: _itemId,
                        quantity: quantity,
                        department: _department.text.trim(),
                        purpose: _purpose.text.trim(),
                      ),
                    );
                  },
                  child: const Text('Submit request'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
