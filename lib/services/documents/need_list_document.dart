import '../../domain/models/school.dart';

/// One requested item on a printed need list.
///
/// Deliberately a flat row of strings and numbers rather than an [Item]: the
/// document is a snapshot of what was true when the list was printed, and it
/// must not change afterwards because someone renamed an item or moved stock.
class NeedListLine {
  const NeedListLine({
    required this.itemCode,
    required this.itemName,
    required this.unit,
    required this.quantityRequested,
    this.category = '',
    this.onHand = 0,
    this.reorderLevel = 0,
    this.note = '',
  });

  final String itemCode;
  final String itemName;
  final String category;
  final String unit;
  final num onHand;
  final num reorderLevel;
  final int quantityRequested;
  final String note;

  /// True when the stock on hand has reached the reorder level, which is what
  /// puts the item on the list in the first place. Printed in the warning
  /// colour so a storekeeper can see at a glance what is genuinely short.
  bool get isShort => reorderLevel > 0 && onHand <= reorderLevel;
}

/// Everything the printed need list needs to say.
///
/// Built by the caller from the school row, the current user and the selected
/// lines; rendered by [NeedListPdfBuilder].
class NeedListDocument {
  const NeedListDocument({
    required this.school,
    required this.documentNo,
    required this.preparedAt,
    required this.lines,
    this.department = '',
    this.purpose = '',
    this.preparedBy = '',
    this.checkedBy = '',
    this.approvedBy = '',
    this.storeName = '',
    this.machineLabel = '',
  });

  final School school;

  /// Reference printed in the header, e.g. `REQ-2026-0007`.
  final String documentNo;
  final DateTime preparedAt;
  final List<NeedListLine> lines;
  final String department;
  final String purpose;

  /// The three signature lines, school style: whoever made the list, whoever
  /// checked it against the store, and whoever approves the purchase.
  final String preparedBy;
  final String checkedBy;
  final String approvedBy;
  final String storeName;

  /// Installation note in the footer, so a printed page can be traced back to
  /// the computer that produced it.
  final String machineLabel;

  int get totalLines => lines.length;

  int get totalQuantity =>
      lines.fold(0, (sum, line) => sum + line.quantityRequested);

  int get shortLines => lines.where((line) => line.isShort).length;
}
