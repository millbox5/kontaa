import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:intl/intl.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/core/utils/date_utils.dart';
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

/// Colour and icon for each movement type, used everywhere on this screen.
class _TypeStyle {
  const _TypeStyle(this.icon, this.colour, this.action);

  final IconData icon;
  final Color colour;

  /// Verb shown on the quick action buttons.
  final String action;
}

_TypeStyle _styleFor(MovementType type) => switch (type) {
  MovementType.receipt => const _TypeStyle(
    LucideIcons.packagePlus,
    AppColors.success,
    'Receive',
  ),
  MovementType.issue => const _TypeStyle(
    LucideIcons.packageMinus,
    AppColors.warning,
    'Issue',
  ),
  MovementType.returnIn => const _TypeStyle(
    LucideIcons.undo2,
    AppColors.info,
    'Return',
  ),
  MovementType.transfer => const _TypeStyle(
    LucideIcons.arrowLeftRight,
    AppColors.primary,
    'Transfer',
  ),
  MovementType.disposal => const _TypeStyle(
    LucideIcons.trash2,
    AppColors.danger,
    'Dispose',
  ),
  MovementType.adjustment => const _TypeStyle(
    LucideIcons.scale,
    AppColors.textSecondary,
    'Adjust',
  ),
};

/// Quantity with the sign it has on stock: `+12` in, `-5` out.
int _signedQuantity(Map<String, Object?> row) {
  final type = MovementType.fromStorage(row['type']?.toString() ?? '');
  final raw = row['quantity'] is num
      ? (row['quantity'] as num).toInt()
      : int.tryParse(row['quantity']?.toString() ?? '') ?? 0;
  if (type.allowsNegativeQuantity) return raw;
  return raw.abs() * type.stockEffect;
}

class MovementsScreen extends ConsumerWidget {
  const MovementsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final movements = ref.watch(movementsProvider);
    final canRecord = ref.watch(sessionProvider).can('stock.create');

    return Column(
      children: [
        if (canRecord)
          _QuickActions(onPick: (type) => _record(context, ref, type: type)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: TextField(
            onChanged: (val) =>
                ref.read(movementSearchProvider.notifier).state = val,
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(LucideIcons.search, size: 18),
              hintText: 'Search by item, code or reference…',
            ),
          ),
        ),
        const _TypeFilterBar(),
        Expanded(
          child: AsyncPanel(
            value: movements,
            onRetry: () => ref.invalidate(movementsProvider),
            builder: (rows) {
              if (rows.isEmpty) {
                final filtered =
                    ref.read(movementFilterProvider) != null ||
                    ref.read(movementSearchProvider).trim().isNotEmpty;
                return EmptyState(
                  illustration: Illustrations.movements,
                  title: filtered
                      ? 'No matching movements'
                      : 'No movements yet',
                  message: filtered
                      ? 'Try a different search or type.'
                      : 'Record a receipt when goods arrive, and an issue '
                            'when they leave the store.',
                );
              }
              return _MovementList(
                rows: rows,
                onOpen: (row) => _open(context, ref, row, canRecord),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    Map<String, Object?> row,
    bool canRecord,
  ) async {
    final again = await _openFlow(context, row, canRecord: canRecord);
    if (again == null || !context.mounted) return;
    await _record(
      context,
      ref,
      type: again,
      itemId: row['item_id']?.toString(),
    );
  }

  Future<void> _record(
    BuildContext context,
    WidgetRef ref, {
    MovementType type = MovementType.receipt,
    String? itemId,
  }) async {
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
        initialType: type,
        initialItemId: itemId,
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

/// One big button per movement type, so recording takes a single tap.
class _QuickActions extends StatelessWidget {
  const _QuickActions({required this.onPick});

  final ValueChanged<MovementType> onPick;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const gap = 8.0;
          final count = _recordableTypes.length;
          // Fit all buttons on one row when there is room, else scroll.
          final width = ((constraints.maxWidth - gap * (count - 1)) / count)
              .clamp(84.0, 160.0);
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (index, type) in _recordableTypes.indexed) ...[
                  if (index > 0) const SizedBox(width: gap),
                  SizedBox(
                    width: width,
                    child: _QuickActionButton(
                      type: type,
                      onTap: () => onPick(type),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _QuickActionButton extends StatelessWidget {
  const _QuickActionButton({required this.type, required this.onTap});

  final MovementType type;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final style = _styleFor(type);
    final theme = Theme.of(context);
    return Tooltip(
      message: type.description,
      child: Material(
        color: style.colour.withValues(alpha: 0.08),
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: style.colour, width: 3)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(style.icon, size: 22, color: style.colour),
                const SizedBox(height: 6),
                Text(
                  style.action,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: style.colour,
                    fontWeight: FontWeight.w700,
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

/// Type filter as coloured chips instead of a dropdown.
class _TypeFilterBar extends ConsumerWidget {
  const _TypeFilterBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(movementFilterProvider);
    void pick(MovementType? type) =>
        ref.read(movementFilterProvider.notifier).state = type;

    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        children: [
          FilterChip(
            label: const Text('All'),
            selected: selected == null,
            onSelected: (_) => pick(null),
          ),
          for (final type in MovementType.values) ...[
            const SizedBox(width: 8),
            FilterChip(
              avatar: Icon(
                _styleFor(type).icon,
                size: 16,
                color: _styleFor(type).colour,
              ),
              label: Text(type.label),
              selected: selected == type,
              showCheckmark: false,
              selectedColor: _styleFor(type).colour.withValues(alpha: 0.16),
              onSelected: (_) => pick(selected == type ? null : type),
            ),
          ],
        ],
      ),
    );
  }
}

/// Summary tiles plus the movements grouped by day.
class _MovementList extends StatelessWidget {
  const _MovementList({required this.rows, required this.onOpen});

  final List<Map<String, Object?>> rows;
  final ValueChanged<Map<String, Object?>> onOpen;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    var incoming = 0;
    var outgoing = 0;
    var today = 0;
    final groups = <DateTime, List<Map<String, Object?>>>{};
    for (final row in rows) {
      final signed = _signedQuantity(row);
      if (signed >= 0) {
        incoming++;
      } else {
        outgoing++;
      }
      final at = MovementsScreen._date(row['occurred_at'])?.toLocal();
      final day = at == null ? DateTime(0) : startOfDay(at);
      if (isSameDay(day, now)) today++;
      groups.putIfAbsent(day, () => []).add(row);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: _SummaryTile(
                label: 'Today',
                value: today,
                icon: LucideIcons.calendarClock,
                colour: AppColors.primary,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SummaryTile(
                label: 'In',
                value: incoming,
                icon: LucideIcons.arrowDownToLine,
                colour: AppColors.success,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SummaryTile(
                label: 'Out',
                value: outgoing,
                icon: LucideIcons.arrowUpFromLine,
                colour: AppColors.warning,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        for (final entry in groups.entries) ...[
          _DayHeader(day: entry.key, count: entry.value.length),
          for (final row in entry.value)
            _MovementCard(row: row, onTap: () => onOpen(row)),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _SummaryTile extends StatelessWidget {
  const _SummaryTile({
    required this.label,
    required this.value,
    required this.icon,
    required this.colour,
  });

  final String label;
  final int value;
  final IconData icon;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(left: BorderSide(color: colour, width: 3)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: colour),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$value',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.day, required this.count});

  final DateTime day;
  final int count;

  String _label() {
    if (day.year == 0) return 'Unknown date';
    final now = DateTime.now();
    if (isSameDay(day, now)) return 'Today';
    if (isSameDay(day, now.subtract(const Duration(days: 1)))) {
      return 'Yesterday';
    }
    return DateFormat(
      isSameYear(day, now) ? 'EEEE d MMMM' : 'EEEE d MMMM y',
    ).format(day);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: Row(
        children: [
          Text(
            _label().toUpperCase(),
            style: theme.textTheme.labelMedium?.copyWith(
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Divider(color: AppColors.border.withValues(alpha: 0.5)),
          ),
          const SizedBox(width: 8),
          Text(
            '$count',
            style: theme.textTheme.labelMedium?.copyWith(
              color: AppColors.textDisabled,
            ),
          ),
        ],
      ),
    );
  }
}

class _MovementCard extends StatelessWidget {
  const _MovementCard({required this.row, required this.onTap});

  final Map<String, Object?> row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final type = MovementType.fromStorage(row['type']?.toString() ?? '');
    final style = _styleFor(type);
    final signed = _signedQuantity(row);
    final quantityColour = signed >= 0 ? AppColors.success : AppColors.danger;
    final at = MovementsScreen._date(row['occurred_at'])?.toLocal();
    final time = at == null ? '' : DateFormat('HH:mm').format(at);
    final user = MovementsScreen._row(row, 'user_name');
    final reference = MovementsScreen._row(row, 'reference') ?? '';

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: AppColors.surface,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  color: style.colour.withValues(alpha: 0.12),
                  child: Icon(style.icon, size: 20, color: style.colour),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        MovementsScreen._row(row, 'item_name') ?? 'Item',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          type.label,
                          if (time.isNotEmpty) time,
                          if (user != null && user.isNotEmpty) user,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${signed >= 0 ? '+' : '−'}${signed.abs()} '
                      '${MovementsScreen._unitLabel(row)}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: quantityColour,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (reference.isNotEmpty)
                      Text(
                        reference,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: AppColors.textDisabled,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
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
    this.initialType = MovementType.receipt,
    this.initialItemId,
  });

  final List<Item> items;
  final List<Supplier> suppliers;
  final Map<String, int> stockMap;
  final MovementType initialType;

  /// Item to preselect, e.g. when recording again from a movement.
  final String? initialItemId;

  @override
  State<_MovementSheet> createState() => _MovementSheetState();
}

class _MovementSheetState extends State<_MovementSheet> {
  final _quantity = TextEditingController(text: '1');
  final _cost = TextEditingController(text: '0');
  final _note = TextEditingController();
  late MovementType _type = widget.initialType;
  late String _itemId = widget.items
      .firstWhere(
        (i) => i.id == widget.initialItemId,
        orElse: () => widget.items.first,
      )
      .id;
  late String? _supplierId = widget.items
      .firstWhere((i) => i.id == _itemId)
      .supplierId;
  String? _error;

  /// Whether a supplier is relevant for the movement being recorded: goods
  /// coming in are usually bought from someone.
  bool get _showsSupplier =>
      _type == MovementType.receipt || _type == MovementType.returnIn;

  void _step(int delta) {
    final current = int.tryParse(_quantity.text.trim()) ?? 0;
    final next = (current + delta).clamp(1, 1 << 31);
    setState(() {
      _quantity.text = '$next';
      _error = null;
    });
  }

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
          Row(
            children: [
              Icon(_styleFor(_type).icon, color: _styleFor(_type).colour),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Record ${_type.label.toLowerCase()}',
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            _type.description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final type in _recordableTypes)
                        ChoiceChip(
                          avatar: Icon(
                            _styleFor(type).icon,
                            size: 16,
                            color: _styleFor(type).colour,
                          ),
                          label: Text(type.label),
                          selected: _type == type,
                          showCheckmark: false,
                          selectedColor: _styleFor(
                            type,
                          ).colour.withValues(alpha: 0.16),
                          onSelected: (_) => setState(() {
                            _type = type;
                            _error = null;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _itemId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Item',
                      prefixIcon: Icon(LucideIcons.package, size: 18),
                    ),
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
                  Row(
                    children: [
                      IconButton.outlined(
                        tooltip: 'Less',
                        onPressed: () => _step(-1),
                        icon: const Icon(LucideIcons.minus, size: 18),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _quantity,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          decoration: InputDecoration(
                            labelText: 'Quantity',
                            suffixText: selectedItem.unit.label,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.outlined(
                        tooltip: 'More',
                        onPressed: () => _step(1),
                        icon: const Icon(LucideIcons.plus, size: 18),
                      ),
                    ],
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
                  style: FilledButton.styleFrom(
                    backgroundColor: _styleFor(_type).colour,
                  ),
                  child: Text('Record ${_type.label.toLowerCase()}'),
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

/// Shows a movement; resolves to a type when the user asks to record the
/// same item again.
Future<MovementType?> _openFlow(
  BuildContext context,
  Map<String, Object?> row, {
  required bool canRecord,
}) {
  return showModalBottomSheet<MovementType>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _MovementFlowSheet(row: row, canRecord: canRecord),
  );
}

class _MovementFlowSheet extends StatelessWidget {
  const _MovementFlowSheet({required this.row, required this.canRecord});

  final Map<String, Object?> row;
  final bool canRecord;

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
          if (canRecord && (row['item_id']?.toString().isNotEmpty ?? false))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  for (final (index, next) in const [
                    MovementType.receipt,
                    MovementType.issue,
                    MovementType.returnIn,
                  ].indexed) ...[
                    if (index > 0) const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _styleFor(next).colour,
                          side: BorderSide(
                            color: _styleFor(
                              next,
                            ).colour.withValues(alpha: 0.5),
                          ),
                        ),
                        onPressed: () => Navigator.of(context).pop(next),
                        icon: Icon(_styleFor(next).icon, size: 16),
                        label: Text(
                          _styleFor(next).action,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          Row(
            children: [
              if (reference.isNotEmpty) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: reference));
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        SnackBar(content: Text('Copied $reference')),
                      );
                    },
                    icon: const Icon(LucideIcons.copy, size: 16),
                    label: const Text('Copy ref'),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ),
            ],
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
    final colour = _styleFor(type).colour;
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
