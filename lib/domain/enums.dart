/// Domain enumerations shared across every layer.
///
/// Each enum stores a short, stable string in the database (see [storageKey])
/// so schema values never change when Dart identifiers are renamed.
library;

/// How stock entered or left a store.
enum MovementType {
  receipt('receipt', 'Receipt', 'Goods received into the store'),
  issue('issue', 'Issue', 'Goods issued out of the store'),
  transfer('transfer', 'Transfer', 'Moved between stores'),
  adjustment('adjustment', 'Adjustment', 'Correction after a stock take'),
  disposal('disposal', 'Disposal', 'Written off / damaged goods'),
  returnIn('return_in', 'Return in', 'Goods returned to the store');

  const MovementType(this.storageKey, this.label, this.description);

  final String storageKey;
  final String label;
  final String description;

  /// Sign with which a *positive* quantity of this type affects the store.
  ///
  /// A transfer is recorded against the *source* store as an outflow; a paired
  /// receipt is written at the destination, so the sum of movements for a store
  /// always equals its stock on hand.
  int get stockEffect => switch (this) {
    MovementType.receipt || MovementType.returnIn => 1,
    MovementType.issue || MovementType.disposal || MovementType.transfer => -1,
    // Signed quantity: a stock take may find more or less than the ledger.
    MovementType.adjustment => 1,
  };

  /// Whether a positive quantity of this type increases stock on hand.
  bool get increasesStock => stockEffect > 0;

  /// Adjustments carry the variance itself and may be negative; every other
  /// type is recorded as a positive quantity.
  bool get allowsNegativeQuantity => this == MovementType.adjustment;

  static MovementType fromStorage(String value) =>
      values.firstWhere((e) => e.storageKey == value, orElse: () => receipt);
}

/// Lifecycle of a department requisition.
enum RequisitionStatus {
  draft('draft', 'Draft'),
  submitted('submitted', 'Pending approval'),
  approved('approved', 'Ready to issue'),
  rejected('rejected', 'Rejected'),
  fulfilled('fulfilled', 'Issued'),
  cancelled('cancelled', 'Cancelled');

  const RequisitionStatus(this.storageKey, this.label);

  final String storageKey;
  final String label;

  bool get isOpen => this == draft || this == submitted || this == approved;

  bool get isFinal =>
      this == fulfilled || this == rejected || this == cancelled;

  static RequisitionStatus fromStorage(String value) =>
      values.firstWhere((e) => e.storageKey == value, orElse: () => draft);
}

/// One approver's answer on a requisition.
enum ApprovalDecision {
  approved('approved', 'Approved'),
  rejected('rejected', 'Rejected'),

  /// An administrator approving on behalf of every approver.
  override('override', 'Approved by admin override');

  const ApprovalDecision(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static ApprovalDecision fromStorage(String value) =>
      values.firstWhere((e) => e.storageKey == value, orElse: () => approved);
}

/// Lifecycle of a physical stock count.
enum StockTakeStatus {
  draft('draft', 'Draft'),
  counting('counting', 'Counting'),
  completed('completed', 'Completed'),
  cancelled('cancelled', 'Cancelled');

  const StockTakeStatus(this.storageKey, this.label);

  final String storageKey;
  final String label;

  /// A completed or cancelled count can no longer be edited.
  bool get isFinal =>
      this == StockTakeStatus.completed || this == StockTakeStatus.cancelled;

  static StockTakeStatus fromStorage(String value) =>
      values.firstWhere((e) => e.storageKey == value, orElse: () => draft);
}

/// Whether a local record has reached the server.
enum SyncState {
  pending('pending', 'Pending'),
  syncing('syncing', 'Syncing'),
  synced('synced', 'Synced'),
  failed('failed', 'Failed'),
  conflict('conflict', 'Conflict');

  const SyncState(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static SyncState fromStorage(String value) =>
      values.firstWhere((e) => e.storageKey == value, orElse: () => pending);
}

/// Result of evaluating the installed licence.
enum LicenseStatus {
  unlicensed('unlicensed', 'Not activated'),
  active('active', 'Active'),
  inGrace('in_grace', 'Grace period'),
  expired('expired', 'Expired'),
  invalid('invalid', 'Invalid');

  const LicenseStatus(this.storageKey, this.label);

  final String storageKey;
  final String label;

  /// Whether the app should let the user work (read and write).
  bool get allowsWrite => this == active || this == inGrace;

  static LicenseStatus fromStorage(String value) =>
      values.firstWhere((e) => e.storageKey == value, orElse: () => unlicensed);
}

/// Rwandan basic-education institution types.
enum SchoolType {
  nursery('nursery', 'Nursery'),
  primary('primary', 'Primary'),
  secondary('secondary', 'Secondary (O-Level)'),
  advancedSecondary('advanced_secondary', 'Advanced (A-Level)'),
  tvet('tvet', 'TVET / Vocational'),
  combined('combined', 'Combined');

  const SchoolType(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static SchoolType fromStorage(String value) =>
      values.firstWhere((e) => e.storageKey == value, orElse: () => primary);
}

/// Unit of measure for a stock item.
enum ItemUnit {
  piece('piece', 'Piece'),
  box('box', 'Box'),
  ream('ream', 'Ream'),
  litre('litre', 'Litre'),
  kilogram('kilogram', 'Kilogram'),
  metre('metre', 'Metre'),
  pack('pack', 'Pack'),
  pair('pair', 'Pair'),
  set('set', 'Set'),
  roll('roll', 'Roll');

  const ItemUnit(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static ItemUnit fromStorage(String value) =>
      values.firstWhere((e) => e.storageKey == value, orElse: () => piece);
}

/// Well-known role codes. Custom roles may exist, but these drive defaults.
enum UserRoleCode {
  superAdmin('super_admin', 'System Administrator'),
  schoolAdmin('school_admin', 'School Administrator'),
  storekeeper('storekeeper', 'Storekeeper'),
  departmentHead('department_head', 'Department Head'),
  auditor('auditor', 'Auditor'),
  viewer('viewer', 'Viewer'),
  normalStaff('normal_staff', 'Normal Staff');

  const UserRoleCode(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static UserRoleCode? tryFromStorage(String value) {
    for (final code in values) {
      if (code.storageKey == value) return code;
    }
    return null;
  }
}
