import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/session/session.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/domain/models/movement.dart';
import 'package:kontaa/domain/models/supplier.dart';
import 'package:kontaa/features/common/illustration.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/common/skeleton.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/domain/models/department.dart';
import 'package:kontaa/features/departments/department_manager.dart';
import 'package:kontaa/features/inventory/default_categories.dart';
import 'package:kontaa/features/inventory/import/import_page.dart';
import 'package:kontaa/features/dashboard/dashboard_screen.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';
import 'package:kontaa/features/sync/sync_controller.dart';

/// What the screen needs: the items, current stock levels and school context.
class InventorySnapshot {
  const InventorySnapshot({
    required this.categories,
    required this.suppliers,
    required this.levels,
    required this.currency,
  });

  final List<Category> categories;
  final List<Supplier> suppliers;
  final List<StockLevel> levels;
  final String currency;
}

final inventorySearchProvider = StateProvider<String>((ref) => '');
final inventoryCategoryProvider = StateProvider<String?>((ref) => null);
final inventoryLowOnlyProvider = StateProvider<bool>((ref) => false);

final inventoryProvider = FutureProvider<InventorySnapshot>((ref) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  final search = ref.watch(inventorySearchProvider).trim();
  final school = await data.school.current();
  return InventorySnapshot(
    categories: await data.categories.active(),
    suppliers: await data.suppliers.active(),
    levels: await data.items.stockLevels(
      search: search.isEmpty ? null : search,
    ),
    currency: school?.currency ?? 'RWF',
  );
});

/// Categories with how many live items each holds, for the manager sheet.
final categoriesWithCountsProvider = FutureProvider<List<Map<String, Object?>>>(
  (ref) async {
    ref.watch(dataVersionProvider);
    final data = await ref.watch(appDataProvider.future);
    return data.categories.withItemCounts();
  },
);

/// How an item stands against its reorder level.
enum StockStatus { inStock, low, out }

StockStatus _statusOf(StockLevel level) {
  if (level.quantity <= 0) return StockStatus.out;
  if (level.isBelowReorder) return StockStatus.low;
  return StockStatus.inStock;
}

class InventoryScreen extends ConsumerWidget {
  const InventoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(inventoryProvider);
    final session = ref.watch(sessionProvider);
    final canAdd =
        session.can('inventory.create') ||
        session.can('inventory.edit') ||
        session.can('departments.manage');

    return Column(
      children: [
        _Toolbar(
          canCreate: session.can('inventory.create'),
          canManageDepartments: session.can('departments.manage'),
          onAdd: canAdd
              ? (choice) => switch (choice) {
                  _AddChoice.item => _addItem(
                    context,
                    ref,
                    snapshot.valueOrNull,
                  ),
                  _AddChoice.importItems => _importItems(context, ref),
                  _AddChoice.category => _manageCategories(context, ref),
                  _AddChoice.department => openDepartmentManager(context),
                }
              : null,
        ),
        Expanded(
          child: AsyncPanel(
            value: snapshot,
            onRetry: () => ref.invalidate(inventoryProvider),
            skeleton: const _InventorySkeleton(),
            builder: (data) => _RegisterBody(data: data, session: session),
          ),
        ),
      ],
    );
  }
}

class _Toolbar extends ConsumerStatefulWidget {
  const _Toolbar({
    required this.canCreate,
    required this.onAdd,
    this.canManageDepartments = false,
  });

  final bool canCreate;
  final bool canManageDepartments;
  final ValueChanged<_AddChoice>? onAdd;

  @override
  ConsumerState<_Toolbar> createState() => _ToolbarState();
}

class _ToolbarState extends ConsumerState<_Toolbar> {
  late final TextEditingController _controller = TextEditingController(
    text: ref.read(inventorySearchProvider),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              onChanged: (value) {
                ref.read(inventorySearchProvider.notifier).state = value;
                setState(() {});
              },
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(LucideIcons.search, size: 18),
                hintText: 'Search by name, code or barcode',
                suffixIcon: _controller.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(LucideIcons.x, size: 18),
                        onPressed: () {
                          _controller.clear();
                          ref.read(inventorySearchProvider.notifier).state = '';
                          setState(() {});
                        },
                      ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          PopupMenuButton<_AddChoice>(
            enabled: widget.onAdd != null,
            tooltip: widget.onAdd == null
                ? 'You cannot change items or categories'
                : 'Add or manage',
            icon: const Icon(LucideIcons.plus),
            onSelected: (choice) => widget.onAdd?.call(choice),
            itemBuilder: (context) => [
              if (widget.canCreate)
                const PopupMenuItem(
                  value: _AddChoice.item,
                  child: Row(
                    children: [
                      Icon(LucideIcons.packagePlus, size: 18),
                      SizedBox(width: 12),
                      Text('New item'),
                    ],
                  ),
                ),
              if (widget.canCreate)
                const PopupMenuItem(
                  value: _AddChoice.importItems,
                  child: Row(
                    children: [
                      Icon(LucideIcons.upload, size: 18),
                      SizedBox(width: 12),
                      Text('Import from CSV / Excel'),
                    ],
                  ),
                ),
              const PopupMenuItem(
                value: _AddChoice.category,
                child: Row(
                  children: [
                    Icon(LucideIcons.layers, size: 18),
                    SizedBox(width: 12),
                    Text('Categories'),
                  ],
                ),
              ),
              if (widget.canManageDepartments)
                const PopupMenuItem(
                  value: _AddChoice.department,
                  child: Row(
                    children: [
                      Icon(LucideIcons.building2, size: 18),
                      SizedBox(width: 12),
                      Text('Departments & approvers'),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _AddChoice { item, importItems, category, department }

class _RegisterBody extends ConsumerWidget {
  const _RegisterBody({required this.data, required this.session});

  final InventorySnapshot data;
  final Session session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final search = ref.watch(inventorySearchProvider).trim();
    final selectedCategory = ref.watch(inventoryCategoryProvider);
    final lowOnly = ref.watch(inventoryLowOnlyProvider);

    var levels = data.levels;
    if (selectedCategory != null) {
      levels = levels.where((l) => l.categoryId == selectedCategory).toList();
    }
    if (lowOnly) {
      levels = levels
          .where((l) => l.quantity <= 0 || l.isBelowReorder)
          .toList(growable: false);
    }

    if (data.levels.isEmpty) {
      if (search.isNotEmpty) {
        return EmptyState(
          illustration: Illustrations.search,
          title: 'Nothing matches',
          message: 'No item matches “$search”.',
        );
      }
      return EmptyState(
        illustration: Illustrations.inventory,
        title: 'No items yet',
        message: 'Add a category, then add the items your school stocks.',
        action: session.can('inventory.create')
            ? Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () => _addItem(context, ref, data),
                    icon: const Icon(LucideIcons.plus),
                    label: const Text('Add an item'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _importItems(context, ref),
                    icon: const Icon(LucideIcons.upload),
                    label: const Text('Import items'),
                  ),
                ],
              )
            : null,
      );
    }

    final metrics = _Metrics.from(data.levels);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _SummaryStrip(metrics: metrics, currency: data.currency),
        const SizedBox(height: 16),
        _FilterBar(categories: data.categories),
        const SizedBox(height: 8),
        if (levels.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: EmptyState(
              illustration: Illustrations.search,
              title: 'Nothing matches',
              message: lowOnly
                  ? 'No items are low on stock right now.'
                  : 'Try a different search or category.',
            ),
          )
        else
          for (final level in levels)
            _StockItemCard(
              level: level,
              currency: data.currency,
              onTap: () => _openItem(context, ref, level),
            ),
      ],
    );
  }
}

/// Totals shown above the register.
class _Metrics {
  const _Metrics({
    required this.items,
    required this.units,
    required this.value,
    required this.low,
    required this.out,
  });

  final int items;
  final int units;
  final double value;
  final int low;
  final int out;

  factory _Metrics.from(List<StockLevel> levels) {
    final itemIds = <String>{};
    var units = 0;
    var value = 0.0;
    final lowIds = <String>{};
    final outIds = <String>{};

    for (final level in levels) {
      itemIds.add(level.itemId);
      units += level.quantity;
      value += level.value;
      if (level.quantity <= 0) {
        outIds.add(level.itemId);
      } else if (level.isBelowReorder) {
        lowIds.add(level.itemId);
      }
    }
    lowIds.removeAll(outIds);
    return _Metrics(
      items: itemIds.length,
      units: units,
      value: value,
      low: lowIds.length,
      out: outIds.length,
    );
  }
}

class _SummaryStrip extends StatelessWidget {
  const _SummaryStrip({required this.metrics, required this.currency});

  final _Metrics metrics;
  final String currency;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _MetricChip(
            icon: LucideIcons.boxes,
            label: 'Items',
            value: '${metrics.items}',
          ),
          _MetricChip(
            icon: LucideIcons.hash,
            label: 'Units on hand',
            value: '${metrics.units}',
          ),
          _MetricChip(
            icon: LucideIcons.wallet,
            label: 'Stock value ($currency)',
            value: formatAmount(metrics.value),
          ),
          _MetricChip(
            icon: LucideIcons.trendingDown,
            label: 'Low stock',
            value: '${metrics.low}',
            tone: metrics.low > 0 ? AppColors.warning : null,
          ),
          _MetricChip(
            icon: LucideIcons.packageX,
            label: 'Out of stock',
            value: '${metrics.out}',
            tone: metrics.out > 0 ? AppColors.danger : null,
          ),
        ],
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({
    required this.icon,
    required this.label,
    required this.value,
    this.tone,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = tone ?? AppColors.primary;

    return Container(
      width: 150,
      margin: const EdgeInsets.only(right: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.zero,
        border: Border.all(
          color: tone == null
              ? AppColors.border.withValues(alpha: 0.4)
              : tone!.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(height: 10),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: tone ?? AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterBar extends ConsumerWidget {
  const _FilterBar({required this.categories});

  final List<Category> categories;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(inventoryCategoryProvider);
    final lowOnly = ref.watch(inventoryLowOnlyProvider);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          ChoiceChip(
            label: const Text('All'),
            selected: selected == null,
            onSelected: (_) =>
                ref.read(inventoryCategoryProvider.notifier).state = null,
          ),
          for (final category in categories) ...[
            const SizedBox(width: 8),
            ChoiceChip(
              label: Text(category.name),
              selected: selected == category.id,
              onSelected: (_) =>
                  ref.read(inventoryCategoryProvider.notifier).state =
                      selected == category.id ? null : category.id,
            ),
          ],
          const SizedBox(width: 8),
          FilterChip(
            avatar: Icon(
              LucideIcons.triangleAlert,
              size: 16,
              color: lowOnly ? AppColors.warning : AppColors.textSecondary,
            ),
            label: const Text('Low & out'),
            selected: lowOnly,
            onSelected: (value) =>
                ref.read(inventoryLowOnlyProvider.notifier).state = value,
          ),
        ],
      ),
    );
  }
}

class _StockItemCard extends StatelessWidget {
  const _StockItemCard({
    required this.level,
    required this.currency,
    required this.onTap,
  });

  final StockLevel level;
  final String currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _statusOf(level);
    final color = switch (status) {
      StockStatus.out => AppColors.danger,
      StockStatus.low => AppColors.warning,
      StockStatus.inStock => AppColors.success,
    };

    return Card(
      elevation: 0,
      color: AppColors.surface,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: AppColors.border.withValues(alpha: 0.35)),
      ),

      child: InkWell(
        borderRadius: BorderRadius.zero,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.zero,
                ),
                alignment: Alignment.center,
                child: Icon(_statusIcon(status), color: color, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      level.itemName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        level.itemCode,
                        if (level.categoryName.isNotEmpty) level.categoryName,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    _StatusBadge(status: status),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${level.quantity} ${level.unit.label}',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$currency ${formatAmount(level.value)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 4),
              const Icon(
                LucideIcons.chevronRight,
                size: 18,
                color: AppColors.textDisabled,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static IconData _statusIcon(StockStatus status) => switch (status) {
    StockStatus.out => LucideIcons.packageX,
    StockStatus.low => LucideIcons.triangleAlert,
    StockStatus.inStock => LucideIcons.packageCheck,
  };
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final StockStatus status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      StockStatus.out => ('Out of stock', AppColors.danger),
      StockStatus.low => ('Low stock', AppColors.warning),
      StockStatus.inStock => ('In stock', AppColors.success),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.zero,
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Actions
// ---------------------------------------------------------------------------

Future<void> _openItem(
  BuildContext context,
  WidgetRef ref,
  StockLevel level,
) async {
  final data = await ref.read(appDataProvider.future);
  final item = await data.items.findById(level.itemId);
  final school = await data.school.current();
  if (!context.mounted) return;
  if (item == null) {
    _say(context, 'That item no longer exists.');
    return;
  }

  final session = ref.read(sessionProvider);
  final action = await showModalBottomSheet<_ItemAction>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _ItemDetailSheet(
      level: level,
      item: item,
      currency: school?.currency ?? 'RWF',
      canUpdateStock: session.can('stock.create'),
      canEdit: session.can('inventory.edit'),
      canDelete: session.can('inventory.delete'),
    ),
  );
  if (action == null || !context.mounted) return;

  switch (action) {
    case _ItemAction.updateStock:
      await _updateStock(context, ref, item, level);
    case _ItemAction.edit:
      await _editItem(context, ref, item);
    case _ItemAction.archive:
      await _archiveItem(context, ref, item);
  }
}

Future<void> _addItem(
  BuildContext context,
  WidgetRef ref,
  InventorySnapshot? snapshot,
) async {
  if (!ensureLicenceWritable(context, ref)) return;
  List<Category> categories = const [];
  // Always fetch fresh from provider to avoid stale snapshot
  try {
    final latest = await ref.read(inventoryProvider.future);
    categories = latest.categories;
  } catch (_) {
    categories = snapshot?.categories ?? const <Category>[];
  }
  if (categories.isEmpty) {
    // Prompt user to add category - open category manager for convenience
    if (context.mounted) {
      final ctx = context;
      final r = ref;
      final choice = await showConfirmSheet(
        ctx,
        title: 'No categories yet',
        message:
            'Pick from common school categories or add your own, '
            'then add the item.',
        confirmLabel: 'Add category',
      );
      if (!ctx.mounted) return;
      if (choice == true) {
        // ignore: use_build_context_synchronously
        await _manageCategories(ctx, r);
      }
    }
    return;
  }
  final suppliers = snapshot?.suppliers ?? const <Supplier>[];
  final departments = await (await ref.read(
    appDataProvider.future,
  )).departments.active();
  if (!context.mounted) return;

  final ctx = context;
  final draft = await showModalBottomSheet<_ItemDraft>(
    context: ctx,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _ItemFormSheet(
      categories: categories,
      suppliers: suppliers,
      departments: departments,
    ),
  );
  if (draft == null || !ctx.mounted) return;

  await withBusyOverlay(context, () async {
    final data = await ref.read(appDataProvider.future);
    final now = DateTime.now().toUtc();
    await data.items.save(
      Item(
        id: data.newId(),
        code: await data.items.nextCode(),
        name: draft.name,
        categoryId: draft.categoryId,
        departmentId: draft.departmentId,
        unit: draft.unit,
        barcode: draft.barcode.isEmpty ? null : draft.barcode,
        supplierId: draft.supplierId,
        reorderLevel: draft.reorderLevel,
        reorderQuantity: draft.reorderQuantity,
        unitCost: draft.unitCost,
        description: draft.description,
        createdAt: now,
        updatedAt: now,
      ),
    );
    ref.invalidate(inventoryProvider);
    ref.invalidate(dashboardProvider);
  }, message: 'Adding item…');
  if (context.mounted) {
    ref.read(syncCoordinatorProvider).triggerAutoSync();
    _say(context, '${draft.name} added.');
  }
}

Future<void> _editItem(BuildContext context, WidgetRef ref, Item item) async {
  if (!ensureLicenceWritable(context, ref)) return;
  final data = await ref.read(appDataProvider.future);
  final categories = await data.categories.active();
  final suppliers = await data.suppliers.active();
  final departments = await data.departments.active();
  if (!context.mounted) return;

  final draft = await showModalBottomSheet<_ItemDraft>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _ItemFormSheet(
      categories: categories,
      suppliers: suppliers,
      departments: departments,
      item: item,
    ),
  );
  if (draft == null || !context.mounted) return;

  await withBusyOverlay(context, () async {
    await data.items.save(
      Item(
        id: item.id,
        code: item.code,
        name: draft.name,
        categoryId: draft.categoryId,
        departmentId: draft.departmentId,
        unit: draft.unit,
        barcode: draft.barcode.isEmpty ? null : draft.barcode,
        supplierId: draft.supplierId,
        reorderLevel: draft.reorderLevel,
        reorderQuantity: draft.reorderQuantity,
        unitCost: draft.unitCost,
        description: draft.description,
        isActive: item.isActive,
        createdAt: item.createdAt,
        updatedAt: DateTime.now().toUtc(),
        syncState: item.syncState,
        remoteId: item.remoteId,
      ),
    );
    ref.invalidate(inventoryProvider);
    ref.invalidate(dashboardProvider);
  }, message: 'Saving item…');
  if (context.mounted) {
    ref.read(syncCoordinatorProvider).triggerAutoSync();
    _say(context, '${draft.name} updated.');
  }
}

Future<void> _archiveItem(
  BuildContext context,
  WidgetRef ref,
  Item item,
) async {
  if (!ensureLicenceWritable(context, ref)) return;
  final confirmed = await showConfirmSheet(
    context,
    title: 'Archive item?',
    message:
        '${item.name} will be hidden from the list but its history will be kept. '
        'The amount in stock stays as is.',
    confirmLabel: 'Archive',
    destructive: true,
  );
  if (!confirmed || !context.mounted) return;

  await withBusyOverlay(context, () async {
    final data = await ref.read(appDataProvider.future);
    await data.items.softDelete(item.id);
    ref.invalidate(inventoryProvider);
    ref.invalidate(dashboardProvider);
  }, message: 'Archiving item…');
  if (context.mounted) {
    ref.read(syncCoordinatorProvider).triggerAutoSync();
    _say(context, '${item.name} archived.');
  }
}

Future<void> _updateStock(
  BuildContext context,
  WidgetRef ref,
  Item item,
  StockLevel level,
) async {
  if (!ensureLicenceWritable(context, ref)) return;
  final draft = await showModalBottomSheet<_StockAdjustment>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => _StockAdjustSheet(item: item, level: level),
  );
  if (draft == null || !context.mounted) return;

  await withBusyOverlay(context, () async {
    final data = await ref.read(appDataProvider.future);
    final store = level.storeId.isNotEmpty
        ? await data.stores.findById(level.storeId) ??
              await data.ensureDefaultStore()
        : await data.ensureDefaultStore();
    final user = ref.read(sessionProvider).user;
    final now = DateTime.now().toUtc();

    await data.movements.save(
      StockMovement(
        id: data.newId(),
        type: MovementType.adjustment,
        itemId: item.id,
        storeId: store.id,
        quantity: draft.variance,
        unitCost: level.unitCost > 0 ? level.unitCost : item.unitCost,
        occurredAt: now,
        createdBy: user?.id ?? '',
        reference: 'ADJ-${now.millisecondsSinceEpoch % 1000000}',
        note: draft.note.isEmpty
            ? 'Stock adjusted from ${level.quantity} to ${draft.newQuantity}'
            : draft.note,
        createdAt: now,
        updatedAt: now,
      ),
    );
    ref.invalidate(inventoryProvider);
    ref.invalidate(dashboardProvider);
  }, message: 'Updating stock…');
  if (context.mounted) {
    ref.read(syncCoordinatorProvider).triggerAutoSync();
    _say(context, 'Stock updated for ${item.name}.');
  }
}

Future<void> _importItems(BuildContext context, WidgetRef ref) async {
  if (!ensureLicenceWritable(context, ref)) return;
  await Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const ItemImportPage()));
  if (!context.mounted) return;
  ref.invalidate(inventoryProvider);
  ref.invalidate(dashboardProvider);
}

Future<void> _manageCategories(BuildContext context, WidgetRef ref) async {
  if (!ensureLicenceWritable(context, ref)) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => const _CategoryManagerSheet(),
  );
}

void _say(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(message)));
}

// ---------------------------------------------------------------------------
// Item detail sheet
// ---------------------------------------------------------------------------

enum _ItemAction { updateStock, edit, archive }

class _ItemDetailSheet extends StatelessWidget {
  const _ItemDetailSheet({
    required this.level,
    required this.item,
    required this.currency,
    required this.canUpdateStock,
    required this.canEdit,
    required this.canDelete,
  });

  final StockLevel level;
  final Item item;
  final String currency;
  final bool canUpdateStock;
  final bool canEdit;
  final bool canDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = _statusOf(level);
    final color = switch (status) {
      StockStatus.out => AppColors.danger,
      StockStatus.low => AppColors.warning,
      StockStatus.inStock => AppColors.success,
    };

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
          Text(item.name, style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            [
              item.code,
              if (level.categoryName.isNotEmpty) level.categoryName,
              if (level.storeName.isNotEmpty) level.storeName,
            ].join(' · '),

            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.zero,
                      border: Border.all(color: color.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'On hand',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${level.quantity} ${item.unit.label}',
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: color,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _StatusBadge(status: status),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (level.supplierName.isNotEmpty)
                    _DetailRow(label: 'Supplier', value: level.supplierName),
                  _DetailRow(
                    label: 'Unit cost',
                    value: '$currency ${_formatNumber(item.unitCost)}',
                  ),
                  _DetailRow(
                    label: 'Stock value',
                    value: '$currency ${_formatNumber(level.value)}',
                  ),
                  _DetailRow(
                    label: 'Reorder level',
                    value: item.reorderLevel > 0
                        ? '${item.reorderLevel}'
                        : 'Not set',
                  ),
                  _DetailRow(
                    label: 'Reorder quantity',
                    value: item.reorderQuantity > 0
                        ? '${item.reorderQuantity}'
                        : '—',
                  ),
                  if (item.barcode != null && item.barcode!.isNotEmpty)
                    _DetailRow(label: 'Barcode', value: item.barcode!),
                  if (item.description.isNotEmpty)
                    _DetailRow(label: 'Description', value: item.description),
                  _DetailRow(
                    label: 'Last movement',
                    value: formatStamp(level.lastMovementAt),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: canUpdateStock
                ? () => Navigator.of(context).pop(_ItemAction.updateStock)
                : null,
            icon: const Icon(LucideIcons.slidersHorizontal, size: 18),
            label: const Text('Update stock'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: canEdit
                ? () => Navigator.of(context).pop(_ItemAction.edit)
                : null,
            icon: const Icon(LucideIcons.pencil, size: 18),
            label: const Text('Edit details'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: canDelete
                ? () => Navigator.of(context).pop(_ItemAction.archive)
                : null,
            icon: const Icon(LucideIcons.archive, size: 18),
            label: const Text('Archive item'),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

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
            width: 140,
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

// ---------------------------------------------------------------------------
// Item form (add and edit)
// ---------------------------------------------------------------------------

class _ItemDraft {
  const _ItemDraft({
    required this.name,
    required this.categoryId,
    required this.unit,
    required this.barcode,
    required this.supplierId,
    required this.reorderLevel,
    required this.reorderQuantity,
    required this.unitCost,
    required this.description,
    this.departmentId,
  });

  final String name;
  final String categoryId;

  /// The department whose approvers sign requests for this item.
  final String? departmentId;
  final ItemUnit unit;
  final String? supplierId;
  final String barcode;
  final int reorderLevel;
  final int reorderQuantity;
  final double unitCost;
  final String description;
}

class _ItemFormSheet extends StatefulWidget {
  const _ItemFormSheet({
    required this.categories,
    this.suppliers = const [],
    this.departments = const [],
    this.item,
  });

  final List<Category> categories;
  final List<Supplier> suppliers;
  final List<Department> departments;
  final Item? item;

  @override
  State<_ItemFormSheet> createState() => _ItemFormSheetState();
}

class _ItemFormSheetState extends State<_ItemFormSheet> {
  late final _name = TextEditingController(text: widget.item?.name ?? '');
  late final _barcode = TextEditingController(text: widget.item?.barcode ?? '');
  late final _reorder = TextEditingController(
    text: '${widget.item?.reorderLevel ?? 0}',
  );
  late final _reorderQty = TextEditingController(
    text: '${widget.item?.reorderQuantity ?? 0}',
  );
  late final _cost = TextEditingController(
    text: widget.item == null ? '0' : _trimZero(widget.item!.unitCost),
  );
  late final _description = TextEditingController(
    text: widget.item?.description ?? '',
  );
  late String _categoryId = _initialCategory();
  late ItemUnit _unit = widget.item?.unit ?? ItemUnit.piece;
  late String? _supplierId = _initialSupplier();
  late String? _departmentId = _initialDepartment();
  String? _error;

  /// Drops a department that no longer exists, so the dropdown stays valid.
  String? _initialDepartment() {
    final preferred = widget.item?.departmentId;
    if (preferred == null) return null;
    return widget.departments.any((d) => d.id == preferred) ? preferred : null;
  }

  bool get _isEdit => widget.item != null;

  /// Keeps the dropdown valid even if the item's category was archived.
  String _initialCategory() {
    final preferred = widget.item?.categoryId;
    if (preferred != null &&
        widget.categories.any((category) => category.id == preferred)) {
      return preferred;
    }
    return widget.categories.first.id;
  }

  /// Drops a preferred supplier that no longer exists, so the dropdown stays
  /// valid.
  String? _initialSupplier() {
    final preferred = widget.item?.supplierId;
    if (preferred == null) return null;
    return widget.suppliers.any((supplier) => supplier.id == preferred)
        ? preferred
        : null;
  }

  static String _trimZero(double value) =>
      value == value.roundToDouble() ? value.toInt().toString() : '$value';

  @override
  void dispose() {
    _name.dispose();
    _barcode.dispose();
    _reorder.dispose();
    _reorderQty.dispose();
    _cost.dispose();
    _description.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give the item a name.');
      return;
    }
    Navigator.of(context).pop(
      _ItemDraft(
        name: name,
        categoryId: _categoryId,
        departmentId: _departmentId,
        unit: _unit,
        barcode: _barcode.text.trim(),
        supplierId: _supplierId,
        reorderLevel: int.tryParse(_reorder.text.trim()) ?? 0,
        reorderQuantity: int.tryParse(_reorderQty.text.trim()) ?? 0,
        unitCost: double.tryParse(_cost.text.trim()) ?? 0,
        description: _description.text.trim(),
      ),
    );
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
          Text(
            _isEdit ? 'Edit item' : 'New item',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 16),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _name,
                    autofocus: !_isEdit,
                    decoration: const InputDecoration(
                      labelText: 'Item name',
                      prefixIcon: Icon(LucideIcons.package, size: 18),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _categoryId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: [
                      for (final category in widget.categories)
                        DropdownMenuItem(
                          value: category.id,
                          child: Text(category.name),
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _categoryId = value ?? _categoryId),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    initialValue: _departmentId,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: 'Department',
                      helperText: widget.departments.isEmpty
                          ? 'Add departments under + → Departments & approvers'
                          : 'Its approvers sign requests for this item',
                      prefixIcon: const Icon(LucideIcons.building2, size: 18),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('No department'),
                      ),
                      for (final department in widget.departments)
                        DropdownMenuItem<String?>(
                          value: department.id,
                          child: Text(department.name),
                        ),
                    ],
                    onChanged: (value) => setState(() => _departmentId = value),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    initialValue: _supplierId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Preferred supplier',
                      helperText: 'Used to fill in the supplier on receipts',
                      prefixIcon: Icon(LucideIcons.truck, size: 18),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('No preferred supplier'),
                      ),
                      for (final supplier in widget.suppliers)
                        DropdownMenuItem<String?>(
                          value: supplier.id,
                          child: Text(supplier.name),
                        ),
                    ],
                    onChanged: (value) => setState(() => _supplierId = value),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<ItemUnit>(
                    initialValue: _unit,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Unit of measure',
                    ),
                    items: [
                      for (final unit in ItemUnit.values)
                        DropdownMenuItem(value: unit, child: Text(unit.label)),
                    ],
                    onChanged: (value) =>
                        setState(() => _unit = value ?? _unit),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _reorder,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Reorder level',
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _reorderQty,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Reorder quantity',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Flag the item when stock reaches the reorder level, and '
                    'suggest this quantity when ordering.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _cost,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(labelText: 'Unit cost'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _barcode,
                    decoration: const InputDecoration(
                      labelText: 'Barcode',
                      hintText: 'Optional',
                      prefixIcon: Icon(LucideIcons.scanBarcode, size: 18),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _description,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Description',
                      hintText: 'Optional',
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
                  onPressed: _submit,
                  child: Text(_isEdit ? 'Save changes' : 'Add item'),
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
// Stock adjustment sheet
// ---------------------------------------------------------------------------

class _StockAdjustment {
  const _StockAdjustment({
    required this.newQuantity,
    required this.variance,
    required this.note,
  });

  final int newQuantity;

  /// The signed change to record as an adjustment movement.
  final int variance;
  final String note;
}

class _StockAdjustSheet extends StatefulWidget {
  const _StockAdjustSheet({required this.item, required this.level});

  final Item item;
  final StockLevel level;

  @override
  State<_StockAdjustSheet> createState() => _StockAdjustSheetState();
}

class _StockAdjustSheetState extends State<_StockAdjustSheet> {
  late final _quantity = TextEditingController(
    text: '${widget.level.quantity}',
  );
  final _note = TextEditingController();
  String? _error;

  int get _current => widget.level.quantity;
  int get _entered => int.tryParse(_quantity.text.trim()) ?? _current;
  int get _variance => _entered - _current;

  @override
  void dispose() {
    _quantity.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = int.tryParse(_quantity.text.trim());
    if (parsed == null || parsed < 0) {
      setState(() => _error = 'Enter a quantity of zero or more.');
      return;
    }
    if (parsed == _current) {
      setState(() => _error = 'That is already the stock on hand.');
      return;
    }
    Navigator.of(context).pop(
      _StockAdjustment(
        newQuantity: parsed,
        variance: parsed - _current,
        note: _note.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final variance = _variance;
    final varianceColor = variance == 0
        ? AppColors.textSecondary
        : (variance > 0 ? AppColors.success : AppColors.danger);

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
          Text('Update stock', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            '${widget.item.name} · ${widget.item.code}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surfaceAlt.withValues(alpha: 0.5),
              borderRadius: BorderRadius.zero,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'On hand now',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
                Text(
                  '$_current ${widget.item.unit.label}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _quantity,
            autofocus: true,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() => _error = null),
            decoration: InputDecoration(
              labelText: 'Counted quantity on hand',
              helperText: 'The figure from a physical count',
              suffixText: widget.item.unit.label,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(LucideIcons.arrowRightLeft, size: 16, color: varianceColor),
              const SizedBox(width: 8),
              Text(
                variance == 0
                    ? 'No change'
                    : 'Variance: ${variance > 0 ? '+' : ''}$variance '
                          '${widget.item.unit.label}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: varianceColor,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _note,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Reason',
              hintText: 'e.g. damaged, found during stock take',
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
                  onPressed: _submit,
                  child: const Text('Save stock'),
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
// Category manager
// ---------------------------------------------------------------------------

class _CategoryManagerSheet extends ConsumerStatefulWidget {
  const _CategoryManagerSheet();

  @override
  ConsumerState<_CategoryManagerSheet> createState() =>
      _CategoryManagerSheetState();
}

class _CategoryManagerSheetState extends ConsumerState<_CategoryManagerSheet> {
  late Future<List<Map<String, Object?>>> _future = _load();

  Future<List<Map<String, Object?>>> _load() async {
    final data = await ref.read(appDataProvider.future);
    return data.categories.withItemCounts();
  }

  void _refresh() {
    setState(() {
      _future = _load();
    });
    ref.invalidate(inventoryProvider);
  }

  Future<void> _add() async {
    final values = await showFormDialog(
      context,
      title: 'New category',
      fields: const [FormFieldSpec('name', 'Category name')],
      submitLabel: 'Add category',
    );
    if (values == null || !mounted) return;

    await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      final now = DateTime.now().toUtc();
      await data.categories.save(
        Category(
          id: data.newId(),
          code: await data.categories.nextCode(),
          name: values['name']!,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }, message: 'Adding category…');
    if (mounted) {
      ref.read(syncCoordinatorProvider).triggerAutoSync();
      _refresh();
    }
  }

  /// Adds ready-made school categories in one go.
  Future<void> _addDefaults(List<DefaultCategory> picks) async {
    if (picks.isEmpty) return;
    if (!ensureLicenceWritable(context, ref)) return;
    await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      for (final pick in picks) {
        final now = DateTime.now().toUtc();
        await data.categories.save(
          Category(
            id: data.newId(),
            code: await data.categories.nextCode(),
            name: pick.name,
            description: pick.description,
            iconName: pick.iconName,
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
    }, message: picks.length == 1 ? 'Adding category…' : 'Adding categories…');
    if (mounted) {
      ref.read(syncCoordinatorProvider).triggerAutoSync();
      _refresh();
    }
  }

  Widget _suggestions(ThemeData theme, List<DefaultCategory> missing) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Common school categories',
                  style: theme.textTheme.labelLarge,
                ),
              ),
              TextButton(
                onPressed: () => _addDefaults(missing),
                child: Text(
                  missing.length == defaultCategories.length
                      ? 'Add all'
                      : 'Add remaining',
                ),
              ),
            ],
          ),
          Text(
            'Tap one to add it.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final pick in missing)
                ActionChip(
                  avatar: Icon(categoryIcon(pick.iconName), size: 16),
                  label: Text(pick.name),
                  tooltip: pick.description,
                  onPressed: () => _addDefaults([pick]),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _rename(String id, String current) async {
    final values = await showFormDialog(
      context,
      title: 'Rename category',
      fields: [FormFieldSpec('name', 'Category name', initial: current)],
      submitLabel: 'Save',
    );
    if (values == null || !mounted) return;

    await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      final category = await data.categories.findById(id);
      if (category == null) return;
      await data.categories.save(
        category.copyWith(
          name: values['name']!,
          updatedAt: DateTime.now().toUtc(),
        ),
      );
    }, message: 'Renaming category…');
    if (mounted) {
      ref.read(syncCoordinatorProvider).triggerAutoSync();
      _refresh();
    }
  }

  Future<void> _delete(String id, String name, int itemCount) async {
    if (itemCount > 0) {
      _say(
        context,
        'Move its $itemCount item${itemCount == 1 ? '' : 's'} to another '
        'category before deleting $name.',
      );
      return;
    }

    final confirmed = await showConfirmSheet(
      context,
      title: 'Delete category?',
      message: '$name will be removed from the list.',
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      await data.categories.softDelete(id);
    }, message: 'Deleting category…');
    if (mounted) {
      ref.read(syncCoordinatorProvider).triggerAutoSync();
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = ref.watch(sessionProvider);
    final canEdit = session.can('inventory.edit');
    final canDelete = session.can('inventory.delete');
    final canCreate = session.can('inventory.create');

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
                child: Text('Categories', style: theme.textTheme.titleLarge),
              ),
              if (canCreate)
                FilledButton.tonalIcon(
                  onPressed: _add,
                  icon: const Icon(LucideIcons.plus, size: 16),
                  label: const Text('New'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Flexible(
            child: FutureBuilder<List<Map<String, Object?>>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                final rows = snapshot.data ?? const [];
                final taken = {
                  for (final row in rows)
                    (row['name']?.toString() ?? '').trim().toLowerCase(),
                };
                final missing = canCreate
                    ? [
                        for (final pick in defaultCategories)
                          if (!taken.contains(pick.name.toLowerCase())) pick,
                      ]
                    : const <DefaultCategory>[];
                final suggestions = missing.isEmpty
                    ? null
                    : _suggestions(theme, missing);
                if (rows.isEmpty && suggestions != null) {
                  return SingleChildScrollView(child: suggestions);
                }
                if (rows.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: EmptyState(
                      icon: LucideIcons.layers,
                      title: 'No categories yet',
                      message: 'Add one to start grouping items.',
                    ),
                  );
                }

                return ListView(
                  shrinkWrap: true,
                  children: [
                    ?suggestions,
                    for (final row in rows)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          categoryIcon(row['icon_name']?.toString()),
                          size: 20,
                        ),
                        title: Text(row['name']?.toString() ?? ''),
                        subtitle: Text(
                          '${row['code']} · '
                          '${(row['item_count'] as num?)?.toInt() ?? 0} item(s)',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (canEdit)
                              IconButton(
                                tooltip: 'Rename',
                                icon: const Icon(LucideIcons.pencil, size: 18),
                                onPressed: () => _rename(
                                  row['id']!.toString(),
                                  row['name']?.toString() ?? '',
                                ),
                              ),
                            if (canDelete)
                              IconButton(
                                tooltip: 'Delete',
                                icon: const Icon(LucideIcons.trash2, size: 18),
                                onPressed: () => _delete(
                                  row['id']!.toString(),
                                  row['name']?.toString() ?? '',
                                  (row['item_count'] as num?)?.toInt() ?? 0,
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Formats a number for display next to money, trimming a pointless `.0`.
String _formatNumber(num value) {
  if (value == value.roundToDouble()) {
    return formatAmount(value);
  }
  return value.toStringAsFixed(2);
}

/// Placeholder for the register: metric chips plus a stack of item cards.
class _InventorySkeleton extends StatelessWidget {
  const _InventorySkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      physics: const NeverScrollableScrollPhysics(),
      children: [
        const SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: NeverScrollableScrollPhysics(),
          child: Row(
            children: [
              SkeletonBox(width: 150, height: 84, radius: 14),
              SizedBox(width: 12),
              SkeletonBox(width: 150, height: 84, radius: 14),
              SizedBox(width: 12),
              SkeletonBox(width: 150, height: 84, radius: 14),
            ],
          ),
        ),
        const SizedBox(height: 20),
        for (var i = 0; i < 6; i++) const _SkeletonItemCard(),
      ],
    );
  }
}

class _SkeletonItemCard extends StatelessWidget {
  const _SkeletonItemCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.zero,
        border: Border.all(color: AppColors.border.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const SkeletonBox(width: 44, height: 44, radius: 12),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 160, height: 14),
                SizedBox(height: 8),
                SkeletonBox(width: 100, height: 12),
              ],
            ),
          ),
          const SizedBox(width: 12),
          const SkeletonBox(width: 56, height: 18),
        ],
      ),
    );
  }
}
