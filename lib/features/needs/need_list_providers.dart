import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';
import 'package:kontaa/services/documents/need_list_document.dart';

/// One item the storekeeper could put on a need list.
///
/// A flat snapshot rather than an [Item]: the printed list must keep saying
/// what was true on the day it was printed.
class NeedListCandidate {
  const NeedListCandidate({
    required this.itemId,
    required this.itemCode,
    required this.itemName,
    required this.category,
    required this.unit,
    required this.onHand,
    required this.reorderLevel,
    required this.suggestedQuantity,
  });

  final String itemId;
  final String itemCode;
  final String itemName;
  final String category;
  final String unit;
  final int onHand;
  final int reorderLevel;

  /// The quantity offered when the item lands on the list: the order quantity
  /// the item is normally bought in, or the gap to the reorder level.
  final int suggestedQuantity;

  bool get isShort => reorderLevel > 0 && onHand <= reorderLevel;

  NeedListLine line(int quantity) => NeedListLine(
    itemCode: itemCode,
    itemName: itemName,
    category: category,
    unit: unit,
    onHand: onHand,
    reorderLevel: reorderLevel,
    quantityRequested: quantity,
  );
}

/// Every pickable item, with the short ones first.
class NeedListOptions {
  const NeedListOptions({required this.all});

  final List<NeedListCandidate> all;

  List<NeedListCandidate> get short => all.where((c) => c.isShort).toList();

  List<NeedListCandidate> get others => all.where((c) => !c.isShort).toList();

  NeedListCandidate? byId(String id) {
    for (final candidate in all) {
      if (candidate.itemId == id) return candidate;
    }
    return null;
  }
}

/// The items a need list can be built from, straight from the local database.
///
/// Stock is summed across stores because a school asks for one list, not one
/// list per room.
final needListOptionsProvider = FutureProvider<NeedListOptions>((ref) async {
  ref.watch(dataVersionProvider);
  final data = await ref.watch(appDataProvider.future);
  final items = await data.items.active();
  final levels = await data.items.stockLevels();

  final onHand = <String, int>{};
  final categories = <String, String>{};
  for (final level in levels) {
    onHand[level.itemId] = (onHand[level.itemId] ?? 0) + level.quantity;
    categories.putIfAbsent(level.itemId, () => level.categoryName);
  }

  final candidates =
      [
        for (final item in items)
          NeedListCandidate(
            itemId: item.id,
            itemCode: item.code,
            itemName: item.name,
            category: categories[item.id] ?? '',
            unit: item.unit.label,
            onHand: onHand[item.id] ?? 0,
            reorderLevel: item.reorderLevel,
            suggestedQuantity: _suggest(item, onHand[item.id] ?? 0),
          ),
      ]..sort((a, b) {
        if (a.isShort != b.isShort) return a.isShort ? -1 : 1;
        if (a.isShort) {
          return (a.onHand - a.reorderLevel).compareTo(
            b.onHand - b.reorderLevel,
          );
        }
        return a.itemName.toLowerCase().compareTo(b.itemName.toLowerCase());
      });

  return NeedListOptions(all: candidates);
});

/// The order quantity if the item has one, otherwise the gap to the reorder
/// level — never zero, because a list item nobody can order is useless.
int _suggest(Item item, int onHand) {
  if (item.reorderQuantity > 0) return item.reorderQuantity;
  final gap = item.reorderLevel - onHand;
  return gap < 1 ? 1 : gap;
}
