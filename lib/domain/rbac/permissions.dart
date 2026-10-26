import '../enums.dart';

/// A single, atomic capability in the system.
///
/// Permission codes are `<module>.<action>` and are the *only* thing the UI and
/// services should branch on — never a role name.
class Permission {
  const Permission(this.module, this.action, this.description);

  final String module;
  final String action;
  final String description;

  String get code => '$module.$action';

  @override
  String toString() => code;
}

/// Modules that group permissions, used to build the role editor UI.
class PermissionModule {
  const PermissionModule(this.key, this.label);

  final String key;
  final String label;

  static const dashboard = PermissionModule('dashboard', 'Dashboard');
  static const inventory = PermissionModule('inventory', 'Items & Categories');
  static const stock = PermissionModule('stock', 'Stock Movements');
  static const suppliers = PermissionModule('suppliers', 'Suppliers');
  static const requisitions = PermissionModule('requisitions', 'Requisitions');
  static const reports = PermissionModule('reports', 'Reports');
  static const users = PermissionModule('users', 'Users & Roles');
  static const settings = PermissionModule('settings', 'Settings');
  static const sync = PermissionModule('sync', 'Synchronisation');
  static const licence = PermissionModule('licence', 'Licence');
  static const audit = PermissionModule('audit', 'Audit Trail');
  static const departments = PermissionModule('departments', 'Departments');

  static const List<PermissionModule> all = [
    dashboard,
    inventory,
    stock,
    suppliers,
    requisitions,
    reports,
    users,
    settings,
    sync,
    licence,
    audit,
    departments,
  ];
}

/// The complete permission catalogue for the application.
///
/// This is the single source of truth: migrations seed the database from it and
/// tests assert against it, so the UI can never drift from the schema.
class Permissions {
  Permissions._();

  static const Permission viewDashboard = Permission(
    'dashboard',
    'view',
    'Open the dashboard',
  );

  static const Permission viewInventory = Permission(
    'inventory',
    'view',
    'View items, categories and stores',
  );
  static const Permission createInventory = Permission(
    'inventory',
    'create',
    'Register new items and categories',
  );
  static const Permission editInventory = Permission(
    'inventory',
    'edit',
    'Edit item and category details',
  );
  static const Permission deleteInventory = Permission(
    'inventory',
    'delete',
    'Archive items and categories',
  );

  static const Permission viewStock = Permission(
    'stock',
    'view',
    'View stock levels and movements',
  );
  static const Permission createStock = Permission(
    'stock',
    'create',
    'Record receipts, issues and transfers',
  );
  static const Permission editStock = Permission(
    'stock',
    'edit',
    'Correct a recorded movement',
  );
  static const Permission approveStock = Permission(
    'stock',
    'approve',
    'Approve adjustments and disposals',
  );

  static const Permission viewSuppliers = Permission(
    'suppliers',
    'view',
    'View the supplier register',
  );
  static const Permission createSuppliers = Permission(
    'suppliers',
    'create',
    'Add suppliers',
  );
  static const Permission editSuppliers = Permission(
    'suppliers',
    'edit',
    'Edit supplier details',
  );
  static const Permission deleteSuppliers = Permission(
    'suppliers',
    'delete',
    'Archive suppliers',
  );

  static const Permission viewRequisitions = Permission(
    'requisitions',
    'view',
    'View requisitions',
  );
  static const Permission createRequisitions = Permission(
    'requisitions',
    'create',
    'Raise a requisition',
  );
  static const Permission editRequisitions = Permission(
    'requisitions',
    'edit',
    'Edit a draft requisition',
  );
  static const Permission approveRequisitions = Permission(
    'requisitions',
    'approve',
    'Approve or reject requisitions',
  );
  static const Permission fulfilRequisitions = Permission(
    'requisitions',
    'fulfil',
    'Issue stock against a requisition',
  );

  static const Permission overrideRequisitions = Permission(
    'requisitions',
    'override',
    'Approve or reject any requisition, whoever its approvers are',
  );
  static const Permission bypassRequisitions = Permission(
    'requisitions',
    'bypass',
    'Issue stock against a requisition that is not yet approved',
  );

  static const Permission manageDepartments = Permission(
    'departments',
    'manage',
    'Create departments and assign their approvers',
  );

  static const Permission viewReports = Permission(
    'reports',
    'view',
    'Run stock and movement reports',
  );
  static const Permission exportReports = Permission(
    'reports',
    'export',
    'Export reports to file',
  );

  static const Permission viewUsers = Permission(
    'users',
    'view',
    'View user accounts',
  );
  static const Permission manageUsers = Permission(
    'users',
    'manage',
    'Create, disable and edit users',
  );
  static const Permission manageRoles = Permission(
    'users',
    'roles',
    'Assign roles and edit permissions',
  );
  static const Permission manageSessions = Permission(
    'users',
    'sessions',
    'See where people are signed in and sign them out',
  );

  static const Permission viewSettings = Permission(
    'settings',
    'view',
    'View application settings',
  );
  static const Permission editSettings = Permission(
    'settings',
    'edit',
    'Change school details and preferences',
  );

  static const Permission viewSync = Permission(
    'sync',
    'view',
    'View synchronisation health',
  );
  static const Permission runSync = Permission(
    'sync',
    'run',
    'Trigger a synchronisation run',
  );
  static const Permission resolveSyncConflicts = Permission(
    'sync',
    'resolve',
    'Resolve conflicting records',
  );

  static const Permission viewLicence = Permission(
    'licence',
    'view',
    'View licence details',
  );
  static const Permission activateLicence = Permission(
    'licence',
    'activate',
    'Activate or renew the licence',
  );

  static const Permission viewAudit = Permission(
    'audit',
    'view',
    'Read the audit trail',
  );

  /// Every permission in the system, grouped by module.
  static const Map<PermissionModule, List<Permission>> byModule = {
    PermissionModule.dashboard: [viewDashboard],
    PermissionModule.inventory: [
      viewInventory,
      createInventory,
      editInventory,
      deleteInventory,
    ],
    PermissionModule.stock: [viewStock, createStock, editStock, approveStock],
    PermissionModule.suppliers: [
      viewSuppliers,
      createSuppliers,
      editSuppliers,
      deleteSuppliers,
    ],
    PermissionModule.requisitions: [
      viewRequisitions,
      createRequisitions,
      editRequisitions,
      approveRequisitions,
      fulfilRequisitions,
      overrideRequisitions,
      bypassRequisitions,
    ],
    PermissionModule.reports: [viewReports, exportReports],
    PermissionModule.users: [
      viewUsers,
      manageUsers,
      manageRoles,
      manageSessions,
    ],
    PermissionModule.settings: [viewSettings, editSettings],
    PermissionModule.sync: [viewSync, runSync, resolveSyncConflicts],
    PermissionModule.licence: [viewLicence, activateLicence],
    PermissionModule.audit: [viewAudit],
    PermissionModule.departments: [manageDepartments],
  };

  /// Codes added in local schema v5. Existing installations grant these to
  /// the built-in roles on upgrade, without restoring anything an
  /// administrator deliberately removed from a role before.
  static const Set<String> addedInV5 = {
    'requisitions.override',
    'requisitions.bypass',
    'departments.manage',
    'users.sessions',
  };

  /// Flat list of every permission code.
  static final Set<String> allCodes = {
    for (final entry in byModule.values)
      for (final p in entry) p.code,
  };

  /// Look up a permission by its code, or null when unknown.
  static Permission? byCode(String code) {
    for (final entry in byModule.values) {
      for (final p in entry) {
        if (p.code == code) return p;
      }
    }
    return null;
  }

  /// The permissions granted to each built-in role.
  ///
  /// This matrix is the authoritative default. It is seeded into the database
  /// on first run and can then be customised by an administrator.
  static const Map<UserRoleCode, Set<String>> defaultMatrix = {
    // The vendor-side account: unrestricted.
    UserRoleCode.superAdmin: {
      'dashboard.view',
      'inventory.view',
      'inventory.create',
      'inventory.edit',
      'inventory.delete',
      'stock.view',
      'stock.create',
      'stock.edit',
      'stock.approve',
      'suppliers.view',
      'suppliers.create',
      'suppliers.edit',
      'suppliers.delete',
      'requisitions.view',
      'requisitions.create',
      'requisitions.edit',
      'requisitions.approve',
      'requisitions.fulfil',
      'requisitions.override',
      'requisitions.bypass',
      'reports.view',
      'reports.export',
      'users.view',
      'users.manage',
      'users.roles',
      'users.sessions',
      'departments.manage',
      'settings.view',
      'settings.edit',
      'sync.view',
      'sync.run',
      'sync.resolve',
      'licence.view',
      'licence.activate',
      'audit.view',
    },

    // The Director / Head Teacher: everything inside their own school, but no
    // cross-school or vendor-level powers.
    UserRoleCode.schoolAdmin: {
      'dashboard.view',
      'inventory.view',
      'inventory.create',
      'inventory.edit',
      'inventory.delete',
      'stock.view',
      'stock.create',
      'stock.edit',
      'stock.approve',
      'suppliers.view',
      'suppliers.create',
      'suppliers.edit',
      'suppliers.delete',
      'requisitions.view',
      'requisitions.create',
      'requisitions.edit',
      'requisitions.approve',
      'requisitions.fulfil',
      'requisitions.override',
      'requisitions.bypass',
      'reports.view',
      'reports.export',
      'users.view',
      'users.manage',
      'users.roles',
      'users.sessions',
      'departments.manage',
      'settings.view',
      'settings.edit',
      'sync.view',
      'sync.run',
      'sync.resolve',
      'licence.view',
      'licence.activate',
      'audit.view',
    },

    // Runs the store day to day: records movements, issues against approved
    // requisitions, but cannot approve its own adjustments or manage users.
    UserRoleCode.storekeeper: {
      'dashboard.view',
      'inventory.view',
      'inventory.create',
      'inventory.edit',
      'stock.view',
      'stock.create',
      'stock.edit',
      'suppliers.view',
      'suppliers.create',
      'suppliers.edit',
      'requisitions.view',
      'requisitions.fulfil',
      'reports.view',
      'sync.view',
      'sync.run',
      'licence.view',
    },

    // Requests stock for a department.
    UserRoleCode.departmentHead: {
      'dashboard.view',
      'inventory.view',
      'stock.view',
      'requisitions.view',
      'requisitions.create',
      'requisitions.edit',
      'reports.view',
    },

    // Read-only plus export on everything, for internal inspection.
    UserRoleCode.auditor: {
      'dashboard.view',
      'inventory.view',
      'stock.view',
      'suppliers.view',
      'requisitions.view',
      'reports.view',
      'reports.export',
      'users.view',
      'settings.view',
      'sync.view',
      'licence.view',
      'audit.view',
    },

    UserRoleCode.viewer: {
      'dashboard.view',
      'inventory.view',
      'stock.view',
      'reports.view',
    },

    // Teachers and other staff: they ask for items and follow their own
    // requests, nothing more. No stock levels, costs, or approvals.
    UserRoleCode.normalStaff: {'requisitions.create', 'requisitions.edit'},
  };

  /// Whether the built-in role grants [code].
  static bool roleHas(UserRoleCode role, String code) =>
      defaultMatrix[role]?.contains(code) ?? false;
}
