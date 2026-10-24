import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/domain/models/movement.dart';
import 'package:kontaa/domain/models/supplier.dart';
import 'package:kontaa/features/common/illustration.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/dashboard/dashboard_screen.dart';
import 'package:kontaa/features/inventory/inventory_screen.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';
import 'package:kontaa/features/sync/sync_controller.dart';

/// Movement types a storekeeper can record by hand.
const _recordableTypes = [
  MovementType.receipt,
  MovementType.issue,
  MovementType.returnIn,
  MovementType.disposal,
  MovementType.adjustment,
];

final movementFilterProvider = StateProvider<MovementType?>((ref) => null);

final movementSearchProvider = StateProvider<String>((ref) => '');

final movementsProvider = FutureProvider<List<Map<String, Object?>>>((
  ref,
) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  final type = ref.watch(movementFilterProvider);
  final search = ref.watch(movementSearchProvider).trim();
  return data.movements.listDetailed(
    type: type,
    search: search.isEmpty ? null : search,
    limit: 300,
  );
});

final itemsForMovementProvider = FutureProvider<List<Item>>((ref) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  return data.items.active();
});

final suppliersForMovementProvider = FutureProvider<List<Supplier>>((
  ref,
) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  return data.suppliers.active();
});

class MovementsScreen extends ConsumerWidget {
  const MovementsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final movements = ref.watch(movementsProvider);
    final filter = ref.watch(movementFilterProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  onChanged: (val) =>
                      ref.read(movementSearchProvider.notifier).state = val,
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(LucideIcons.search, size: 18),
                    hintText: 'Search movements…',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<MovementType?>(
                  initialValue: filter,
                  isDense: true,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Filter'),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('All movements'),
                    ),
                    for (final type in MovementType.values)
                      DropdownMenuItem(value: type, child: Text(type.label)),
                  ],
                  onChanged: (value) =>
                      ref.read(movementFilterProvider.notifier).state = value,
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: () => _record(context, ref),
                icon: const Icon(LucideIcons.plus),
                label: const Text('Record'),
              ),
            ],
          ),
        ),
        Expanded(
          child: AsyncPanel(
            value: movements,
            onRetry: () => ref.invalidate(movementsProvider),
            builder: (rows) => rows.isEmpty
                ? const EmptyState(
                    illustration: Illustrations.movements,
                    title: 'No movements yet',
                    message:
                        'Record a receipt when goods arrive, and an issue when '
                        'they leave the store.',
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      SectionCard(
                        title:
                            '${rows.length} movement'
                            '${rows.length == 1 ? '' : 's'}',
                        child: Column(
                          children: [
                            for (final row in rows)
                              EntryRow(
                                onTap: () => _openFlow(context, row),
                                title:
                                    '${_row(row, 'item_name') ?? 'Item'} '
                                    '${_row(row, 'quantity') ?? ''} '
                                    '${_unitLabel(row)}',
                                subtitle:
                                    '${MovementType.fromStorage(_row(row, 'type') ?? '').label} · '
                                    '${formatStamp(_date(row['occurred_at']))}'
                                    '${_row(row, 'user_name') != null ? ' · ${_row(row, 'user_name')}' : ''}',
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _row(row, 'reference') ?? '',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: AppColors.textSecondary,
                                          ),
                                    ),
                                    const SizedBox(width: 4),
                                    const Icon(
                                      LucideIcons.chevronRight,
                                      size: 16,
                                      color: AppColors.textDisabled,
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

  Future<void> _record(BuildContext context, WidgetRef ref) async {
    if (!ensureLicenceWritable(context, ref)) return;
    final data = await ref.read(appDataProvider.future);

    // Read straight from the database: a cached FutureProvider would happily
    // hand back the empty list from before the item was registered.
    final items = await data.items.active();
    if (items.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text(
              'Add an item under Inventory before recording a movement.',
            ),
          ),
        );
      }
      return;
    }
    if (!context.mounted) return;

    final levels = await data.items.stockLevels();
    final stockMap = {for (final l in levels) l.itemId: l.quantity};
    final suppliers = await data.suppliers.active();
    if (!context.mounted) return;

    final draft = await showModalBottomSheet<_MovementDraft>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => _MovementSheet(
        items: items,
        suppliers: suppliers,
        stockMap: stockMap,
      ),
    );
    if (draft == null || !context.mounted) return;

    await withBusyOverlay(context, () async {
      final store = await data.ensureDefaultStore();
      final user = ref.read(sessionProvider).user;
      final now = DateTime.now().toUtc();

      await data.movements.save(
        StockMovement(
          id: data.newId(),
          type: draft.type,
          itemId: draft.itemId,
          storeId: store.id,
          quantity: draft.quantity,
          unitCost: draft.unitCost,
          occurredAt: now,
          createdBy: user?.id ?? '',
          reference: 'MV-${now.millisecondsSinceEpoch % 1000000}',
          // An empty string is not a supplier id; storing it would trip the
          // foreign key on stock_movements.supplier_id.
          supplierId: (draft.supplierId?.isEmpty ?? true)
              ? null
              : draft.supplierId,
          note: draft.note,
          createdAt: now,
          updatedAt: now,
        ),
      );

      // Refresh UI and auto-sync in background
      ref.invalidate(movementsProvider);
      ref.invalidate(dashboardProvider);
      ref.invalidate(inventoryProvider);
    }, message: 'Recording ${draft.type.label.toLowerCase()}…');

    if (context.mounted) {
      ref.read(syncCoordinatorProvider).triggerAutoSync();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('${draft.type.label} recorded & queued for sync.'),
        ),
      );
    }
  }

  static String? _row(Map<String, Object?> row, String key) =>
      row[key]?.toString();

  static String _unitLabel(Map<String, Object?> row) {
    final unit = ItemUnit.fromStorage(_row(row, 'unit') ?? '');
    return unit.label;
  }

  static DateTime? _date(Object? value) =>
      value is String ? DateTime.tryParse(value) : null;
}

class _MovementDraft {
  const _MovementDraft({
    required this.type,
    required this.itemId,
    required this.quantity,
    required this.unitCost,
    required this.note,
    required this.supplierId,
  });

  final MovementType type;
  final String itemId;
  final int quantity;
  final double unitCost;
  final String note;
  final String? supplierId;
}

class _MovementSheet extends StatefulWidget {
  const _MovementSheet({
    required this.items,
    required this.suppliers,
    required this.stockMap,
  });

  final List<Item> items;
  final List<Supplier> suppliers;
  final Map<String, int> stockMap;

  @override
  State<_MovementSheet> createState() => _MovementSheetState();
}

class _MovementSheetState extends State<_MovementSheet> {
  final _quantity = TextEditingController(text: '1');
  final _cost = TextEditingController(text: '0');
  final _note = TextEditingController();
  MovementType _type = MovementType.receipt;
  late String _itemId = widget.items.first.id;
  late String? _supplierId = widget.items.first.supplierId;
  String? _error;

  /// Whether a supplier is relevant for the movement being recorded: goods
  /// coming in are usually bought from someone.
  bool get _showsSupplier =>
      _type == MovementType.receipt || _type == MovementType.returnIn;

  @override
  void dispose() {
    _quantity.dispose();
    _cost.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currentStock = widget.stockMap[_itemId] ?? 0;
    final selectedItem = widget.items.firstWhere(
      (i) => i.id == _itemId,
      orElse: () => widget.items.first,
    );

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
          Text('Record a movement', style: theme.textTheme.titleLarge),
          const SizedBox(height: 16),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<MovementType>(
                    initialValue: _type,
                    decoration: const InputDecoration(labelText: 'Type'),
                    items: [
                      for (final type in _recordableTypes)
                        DropdownMenuItem(value: type, child: Text(type.label)),
                    ],
                    onChanged: (value) =>
                        setState(() => _type = value ?? _type),
                  ),
                  const SizedBox(height: 12),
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
                    onChanged: (value) => setState(() {
                      _itemId = value ?? _itemId;
                      // Pre-fill the supplier from whichever item is chosen.
                      _supplierId = widget.items
                          .firstWhere(
                            (i) => i.id == _itemId,
                            orElse: () => widget.items.first,
                          )
                          .supplierId;
                    }),
                  ),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      'Available in store: $currentStock ${selectedItem.unit.label}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: currentStock <= 0
                            ? AppColors.danger
                            : (currentStock <= selectedItem.reorderLevel
                                  ? AppColors.warning
                                  : AppColors.textSecondary),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (_showsSupplier && widget.suppliers.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      initialValue: _supplierId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Supplier',
                        prefixIcon: Icon(LucideIcons.truck, size: 18),
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('No supplier'),
                        ),
                        for (final supplier in widget.suppliers)
                          DropdownMenuItem<String?>(
                            value: supplier.id,
                            child: Text(supplier.name),
                          ),
                      ],
                      onChanged: (value) => setState(() => _supplierId = value),
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: _quantity,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Quantity'),
                  ),
                  const SizedBox(height: 12),
                  if (_type == MovementType.receipt)
                    TextField(
                      controller: _cost,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Unit cost (RWF)',
                      ),
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _note,
                    decoration: const InputDecoration(
                      labelText: 'Note',
                      helperText:
                          'Who delivered it, who took it, or class/department',
                    ),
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
                    if (_type == MovementType.issue &&
                        quantity > currentStock) {
                      setState(
                        () => _error =
                            'Cannot issue $quantity units; only $currentStock available in store.',
                      );
                      return;
                    }
                    Navigator.of(context).pop(
                      _MovementDraft(
                        type: _type,
                        itemId: _itemId,
                        quantity: quantity,
                        unitCost: double.tryParse(_cost.text.trim()) ?? 0,
                        note: _note.text.trim(),
                        supplierId: _showsSupplier ? _supplierId : null,
                      ),
                    );
                  },
                  child: const Text('Record'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Movement flow (tap a movement to see where the goods went)
// ---------------------------------------------------------------------------

Future<void> _openFlow(BuildContext context, Map<String, Object?> row) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _MovementFlowSheet(row: row),
  );
}

class _MovementFlowSheet extends StatelessWidget {
  const _MovementFlowSheet({required this.row});

  final Map<String, Object?> row;

  String? _text(String key) => row[key]?.toString();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final type = MovementType.fromStorage(_text('type') ?? '');
    final endpoints = _endpointsFor(row);
    final quantity = (row['quantity'] is num)
        ? (row['quantity'] as num).abs().toInt()
        : int.tryParse(_text('quantity') ?? '')?.abs() ?? 0;
    final unit = ItemUnit.fromStorage(_text('unit') ?? '').label;
    final user = _text('user_name');
    final note = _text('note') ?? '';
    final reference = _text('reference') ?? '';
    final cost = row['unit_cost'] is num
        ? (row['unit_cost'] as num).toDouble()
        : double.tryParse(_text('unit_cost') ?? '') ?? 0;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        MediaQuery.of(context).viewPadding.bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _text('item_name') ?? 'Movement',
                  style: theme.textTheme.titleLarge,
                ),
              ),
              _TypePill(type: type, incoming: endpoints.incoming),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${formatStamp(MovementsScreen._date(row['occurred_at']))}'
            '${user != null && user.isNotEmpty ? ' · $user' : ''}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 20),
          _MovementFlow(
            endpoints: endpoints,
            quantity: quantity,
            unit: unit,
            colour: endpoints.incoming ? AppColors.success : AppColors.warning,
          ),
          const SizedBox(height: 20),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _FlowDetail(
                    label: 'Reference',
                    value: reference.isEmpty ? '—' : reference,
                  ),
                  _FlowDetail(
                    label: 'Unit cost',
                    value: cost > 0 ? formatAmount(cost) : '—',
                  ),
                  if (note.isNotEmpty) _FlowDetail(label: 'Note', value: note),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

class _TypePill extends StatelessWidget {
  const _TypePill({required this.type, required this.incoming});

  final MovementType type;
  final bool incoming;

  @override
  Widget build(BuildContext context) {
    final colour = incoming ? AppColors.success : AppColors.warning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: colour.withValues(alpha: 0.12),
        borderRadius: BorderRadius.zero,
      ),
      child: Text(
        type.label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: colour,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Where a movement came from and where it went, so anyone can read it.
class _FlowEndpoints {
  const _FlowEndpoints({
    required this.fromIcon,
    required this.fromLabel,
    required this.toIcon,
    required this.toLabel,
    required this.incoming,
  });

  final IconData fromIcon;
  final String fromLabel;
  final IconData toIcon;
  final String toLabel;

  /// True when stock is arriving (green), false when leaving (amber).
  final bool incoming;
}

_FlowEndpoints _endpointsFor(Map<String, Object?> row) {
  String? text(String key) => row[key]?.toString();
  final type = MovementType.fromStorage(text('type') ?? '');
  final store = (text('store_name')?.isNotEmpty ?? false)
      ? text('store_name')!
      : 'Store';
  final destination = text('destination_store_name');
  final supplier = text('supplier_name');

  return switch (type) {
    MovementType.receipt => _FlowEndpoints(
      fromIcon: LucideIcons.truck,
      fromLabel: (supplier?.isNotEmpty ?? false) ? supplier! : 'Supplier',
      toIcon: LucideIcons.warehouse,
      toLabel: store,
      incoming: true,
    ),
    MovementType.returnIn => _FlowEndpoints(
      fromIcon: LucideIcons.undo2,
      fromLabel: 'Returned goods',
      toIcon: LucideIcons.warehouse,
      toLabel: store,
      incoming: true,
    ),
    MovementType.issue => _FlowEndpoints(
      fromIcon: LucideIcons.warehouse,
      fromLabel: store,
      toIcon: LucideIcons.packageOpen,
      toLabel: 'Issued out',
      incoming: false,
    ),
    MovementType.transfer => _FlowEndpoints(
      fromIcon: LucideIcons.warehouse,
      fromLabel: store,
      toIcon: LucideIcons.store,
      toLabel: (destination?.isNotEmpty ?? false)
          ? destination!
          : 'Another store',
      incoming: false,
    ),
    MovementType.disposal => _FlowEndpoints(
      fromIcon: LucideIcons.warehouse,
      fromLabel: store,
      toIcon: LucideIcons.trash2,
      toLabel: 'Written off',
      incoming: false,
    ),
    MovementType.adjustment => _FlowEndpoints(
      fromIcon: LucideIcons.scale,
      fromLabel: 'Stock take',
      toIcon: LucideIcons.warehouse,
      toLabel: store,
      incoming:
          (row['quantity'] is num ? (row['quantity'] as num).isNegative : false)
          ? false
          : true,
    ),
  };
}

/// An animated "from → to" diagram: a marker travels along the track from the
/// origin to the destination, so the direction is obvious at a glance.
class _MovementFlow extends StatefulWidget {
  const _MovementFlow({
    required this.endpoints,
    required this.quantity,
    required this.unit,
    required this.colour,
  });

  final _FlowEndpoints endpoints;
  final int quantity;
  final String unit;
  final Color colour;

  @override
  State<_MovementFlow> createState() => _MovementFlowState();
}

class _MovementFlowState extends State<_MovementFlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final endpoints = widget.endpoints;
    final colour = widget.colour;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
      decoration: BoxDecoration(
        color: colour.withValues(alpha: 0.06),
        borderRadius: BorderRadius.zero,
        border: Border.all(color: colour.withValues(alpha: 0.25)),
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _FlowNode(
                  icon: endpoints.fromIcon,
                  label: endpoints.fromLabel,
                  caption: 'From',
                  colour: colour,
                ),
              ),
              SizedBox(
                width: 96,
                child: Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: _FlowTrack(
                    animation: _controller,
                    colour: colour,
                    incoming: endpoints.incoming,
                  ),
                ),
              ),
              Expanded(
                child: _FlowNode(
                  icon: endpoints.toIcon,
                  label: endpoints.toLabel,
                  caption: 'To',
                  colour: colour,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            '${widget.quantity} ${widget.unit}',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: colour,
            ),
          ),
          Text(
            endpoints.incoming ? 'added to stock' : 'taken out of stock',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _FlowNode extends StatelessWidget {
  const _FlowNode({
    required this.icon,
    required this.label,
    required this.caption,
    required this.colour,
  });

  final IconData icon;
  final String label;
  final String caption;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colour.withValues(alpha: 0.14),
            borderRadius: BorderRadius.zero,
          ),
          child: Icon(icon, size: 24, color: colour),
        ),
        const SizedBox(height: 8),
        Text(
          caption.toUpperCase(),
          style: theme.textTheme.labelSmall?.copyWith(
            color: AppColors.textDisabled,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _FlowTrack extends StatelessWidget {
  const _FlowTrack({
    required this.animation,
    required this.colour,
    required this.incoming,
  });

  final Animation<double> animation;
  final Color colour;
  final bool incoming;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 24,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(height: 2, color: colour.withValues(alpha: 0.25)),
          Align(
            alignment: Alignment.centerRight,
            child: Icon(Icons.arrow_forward, size: 16, color: colour),
          ),
          AnimatedBuilder(
            animation: animation,
            builder: (context, _) => Align(
              alignment: Alignment(-1 + 2 * animation.value, 0),
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: colour,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  incoming
                      ? LucideIcons.arrowDownToLine
                      : LucideIcons.arrowUpFromLine,
                  size: 12,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FlowDetail extends StatelessWidget {
  const _FlowDetail({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}
