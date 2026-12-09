import 'package:flutter/material.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Which sidebar entry is open.
///
/// Lives here rather than in the shell so a screen (the dashboard, say) can
/// send the user somewhere else without importing the shell back.
final shellDestinationProvider = StateProvider<ShellDestination>(
  (ref) => ShellDestination.dashboard,
);

/// Every screen the shell can show, in sidebar order.
///
/// [permission] is the code the signed-in role must hold; a destination the
/// user cannot reach is left out of the drawer rather than shown disabled, so
/// the sidebar never advertises something the account cannot do.
enum ShellDestination {
  dashboard('Dashboard', LucideIcons.layoutDashboard, 'dashboard.view'),
  inventory('Inventory', LucideIcons.box, 'inventory.view'),
  movements('Stock movements', LucideIcons.arrowLeftRight, 'stock.view'),
  suppliers('Suppliers', LucideIcons.store, 'suppliers.view'),
  requisitions('Requisitions', LucideIcons.fileText, 'requisitions.view', [
    'requisitions.create',
    'requisitions.approve',
    'requisitions.fulfil',
  ]),
  documentTemplates(
    'Document templates',
    LucideIcons.files,
    'requisitions.view',
    ['reports.view'],
  ),
  reports('Reports', LucideIcons.chartBar, 'reports.view'),
  files('Files', LucideIcons.folderOpen, 'dashboard.view'),
  users('Users & roles', LucideIcons.users, 'users.view'),
  licence('Licence', LucideIcons.shieldCheck, 'licence.view'),
  settings('Settings', LucideIcons.slidersHorizontal, 'settings.view'),
  audit('Audit trail', LucideIcons.shield, 'audit.view'),
  sync('Sync health', LucideIcons.cloud, 'sync.view');

  const ShellDestination(
    this.label,
    this.icon,
    this.permission, [
    this.alsoAllowedBy = const [],
  ]);

  final String label;
  final IconData icon;
  final String permission;

  /// Other permissions that also open this screen. Normal Staff cannot view
  /// every requisition, but must reach the screen to raise their own.
  final List<String> alsoAllowedBy;

  /// Whether a user with [can] may open this destination.
  bool allowedFor(bool Function(String code) can) =>
      can(permission) || alsoAllowedBy.any(can);

  /// The first destination the user may open, for people (such as Normal
  /// Staff) who cannot see the dashboard.
  static ShellDestination firstAllowed(bool Function(String code) can) =>
      values.firstWhere(
        (d) => d.allowedFor(can),
        orElse: () => ShellDestination.dashboard,
      );

  /// Destinations that read and write stock, as opposed to administration.
  bool get isOperations => switch (this) {
    ShellDestination.inventory ||
    ShellDestination.movements ||
    ShellDestination.suppliers ||
    ShellDestination.requisitions ||
    ShellDestination.reports => true,
    _ => false,
  };
}
