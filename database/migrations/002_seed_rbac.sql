-- ---------------------------------------------------------------------------
-- RSSMS server schema — RBAC seed
--
-- The permission catalogue below is the server-side mirror of
-- `lib/domain/rbac/permissions.dart`. Both lists must stay identical: the app
-- decides what to show from its own copy, and the API rejects any write whose
-- permission the server does not recognise. A test in the Flutter project
-- asserts that this file contains exactly the codes the app defines.
-- ---------------------------------------------------------------------------

SET NAMES utf8mb4;

INSERT INTO permissions (code, module, action, description) VALUES
  ('dashboard.view',        'dashboard',    'view',    'Open the dashboard'),

  ('inventory.view',        'inventory',    'view',    'View items, categories and stores'),
  ('inventory.create',      'inventory',    'create',  'Register new items and categories'),
  ('inventory.edit',        'inventory',    'edit',    'Edit item and category details'),
  ('inventory.delete',      'inventory',    'delete',  'Archive items and categories'),

  ('stock.view',            'stock',        'view',    'View stock levels and movements'),
  ('stock.create',          'stock',        'create',  'Record receipts, issues and transfers'),
  ('stock.edit',            'stock',        'edit',    'Correct a recorded movement'),
  ('stock.approve',         'stock',        'approve', 'Approve adjustments and disposals'),

  ('suppliers.view',        'suppliers',    'view',    'View the supplier register'),
  ('suppliers.create',      'suppliers',    'create',  'Add suppliers'),
  ('suppliers.edit',        'suppliers',    'edit',    'Edit supplier details'),
  ('suppliers.delete',      'suppliers',    'delete',  'Archive suppliers'),

  ('requisitions.view',     'requisitions', 'view',    'View requisitions'),
  ('requisitions.create',   'requisitions', 'create',  'Raise a requisition'),
  ('requisitions.edit',     'requisitions', 'edit',    'Edit a draft requisition'),
  ('requisitions.approve',  'requisitions', 'approve', 'Approve or reject requisitions'),
  ('requisitions.fulfil',   'requisitions', 'fulfil',  'Issue stock against a requisition'),
  ('requisitions.override', 'requisitions', 'override','Approve or reject any requisition, whoever its approvers are'),
  ('requisitions.bypass',   'requisitions', 'bypass',  'Issue stock against a requisition that is not yet approved'),

  ('reports.view',          'reports',      'view',    'Run stock and movement reports'),
  ('reports.export',        'reports',      'export',  'Export reports to file'),

  ('users.view',            'users',        'view',    'View user accounts'),
  ('users.manage',          'users',        'manage',  'Create, disable and edit users'),
  ('users.roles',           'users',        'roles',   'Assign roles and edit permissions'),
  ('users.sessions',        'users',        'sessions','See where people are signed in and sign them out'),

  ('settings.view',         'settings',     'view',    'View application settings'),
  ('settings.edit',         'settings',     'edit',    'Change school details and preferences'),

  ('sync.view',             'sync',         'view',    'View synchronisation health'),
  ('sync.run',              'sync',         'run',     'Trigger a synchronisation run'),
  ('sync.resolve',          'sync',         'resolve', 'Resolve conflicting records'),

  ('licence.view',          'licence',      'view',    'View licence details'),
  ('licence.activate',      'licence',      'activate','Activate or renew the licence'),

  ('audit.view',            'audit',        'view',    'Read the audit trail'),

  ('departments.manage',    'departments',  'manage',  'Create departments and assign their approvers')
ON DUPLICATE KEY UPDATE
  module      = VALUES(module),
  action      = VALUES(action),
  description = VALUES(description);

-- ---------------------------------------------------------------------------
-- Built-in roles. These are global (school_id NULL) and cannot be deleted, only
-- have their permission bundle adjusted per school via a custom role.
-- ---------------------------------------------------------------------------

INSERT INTO roles (id, school_id, code, name, description, is_system, created_at, updated_at) VALUES
  ('role_super_admin',      NULL, 'super_admin',      'System Administrator',  'Full access, including licence and sync administration.',   1, UTC_TIMESTAMP(3), UTC_TIMESTAMP(3)),
  ('role_school_admin',     NULL, 'school_admin',     'School Administrator',  'Head Teacher / Director: full access within the school.',   1, UTC_TIMESTAMP(3), UTC_TIMESTAMP(3)),
  ('role_storekeeper',      NULL, 'storekeeper',      'Storekeeper',           'Records receipts, issues and transfers.',                   1, UTC_TIMESTAMP(3), UTC_TIMESTAMP(3)),
  ('role_department_head',  NULL, 'department_head',  'Department Head',       'Raises requisitions for a department.',                     1, UTC_TIMESTAMP(3), UTC_TIMESTAMP(3)),
  ('role_auditor',          NULL, 'auditor',          'Auditor',               'Read-only access with report export.',                      1, UTC_TIMESTAMP(3), UTC_TIMESTAMP(3)),
  ('role_viewer',           NULL, 'viewer',           'Viewer',                'Read-only access to stock and reports.',                    1, UTC_TIMESTAMP(3), UTC_TIMESTAMP(3)),
  ('role_normal_staff',     NULL, 'normal_staff',     'Normal Staff',          'Raises requisitions and follows their own requests.',       1, UTC_TIMESTAMP(3), UTC_TIMESTAMP(3))
ON DUPLICATE KEY UPDATE
  name        = VALUES(name),
  description = VALUES(description),
  is_system   = VALUES(is_system);

-- ---------------------------------------------------------------------------
-- Role → permission grants. Mirrors Permissions.defaultMatrix.
-- ---------------------------------------------------------------------------

-- super_admin: everything.
INSERT INTO role_permissions (role_id, permission_code)
SELECT 'role_super_admin', code FROM permissions
ON DUPLICATE KEY UPDATE role_id = role_id;

-- school_admin: everything except nothing within its own school.
INSERT INTO role_permissions (role_id, permission_code)
SELECT 'role_school_admin', code FROM permissions
ON DUPLICATE KEY UPDATE role_id = role_id;

-- storekeeper: runs the store, but cannot approve its own adjustments, cannot
-- manage users, and cannot delete master data.
INSERT INTO role_permissions (role_id, permission_code) VALUES
  ('role_storekeeper', 'dashboard.view'),
  ('role_storekeeper', 'inventory.view'),
  ('role_storekeeper', 'inventory.create'),
  ('role_storekeeper', 'inventory.edit'),
  ('role_storekeeper', 'stock.view'),
  ('role_storekeeper', 'stock.create'),
  ('role_storekeeper', 'stock.edit'),
  ('role_storekeeper', 'suppliers.view'),
  ('role_storekeeper', 'suppliers.create'),
  ('role_storekeeper', 'suppliers.edit'),
  ('role_storekeeper', 'requisitions.view'),
  ('role_storekeeper', 'requisitions.fulfil'),
  ('role_storekeeper', 'reports.view'),
  ('role_storekeeper', 'sync.view'),
  ('role_storekeeper', 'sync.run'),
  ('role_storekeeper', 'licence.view')
ON DUPLICATE KEY UPDATE role_id = role_id;

-- department_head: requests stock for a department.
INSERT INTO role_permissions (role_id, permission_code) VALUES
  ('role_department_head', 'dashboard.view'),
  ('role_department_head', 'inventory.view'),
  ('role_department_head', 'stock.view'),
  ('role_department_head', 'requisitions.view'),
  ('role_department_head', 'requisitions.create'),
  ('role_department_head', 'requisitions.edit'),
  ('role_department_head', 'reports.view')
ON DUPLICATE KEY UPDATE role_id = role_id;

-- auditor: read-only plus export.
INSERT INTO role_permissions (role_id, permission_code) VALUES
  ('role_auditor', 'dashboard.view'),
  ('role_auditor', 'inventory.view'),
  ('role_auditor', 'stock.view'),
  ('role_auditor', 'suppliers.view'),
  ('role_auditor', 'requisitions.view'),
  ('role_auditor', 'reports.view'),
  ('role_auditor', 'reports.export'),
  ('role_auditor', 'users.view'),
  ('role_auditor', 'settings.view'),
  ('role_auditor', 'sync.view'),
  ('role_auditor', 'licence.view'),
  ('role_auditor', 'audit.view')
ON DUPLICATE KEY UPDATE role_id = role_id;

-- viewer: read-only on stock and reports.
INSERT INTO role_permissions (role_id, permission_code) VALUES
  ('role_viewer', 'dashboard.view'),
  ('role_viewer', 'inventory.view'),
  ('role_viewer', 'stock.view'),
  ('role_viewer', 'reports.view')
ON DUPLICATE KEY UPDATE role_id = role_id;

-- normal_staff: raises requisitions and follows its own, nothing else.
INSERT INTO role_permissions (role_id, permission_code) VALUES
  ('role_normal_staff', 'requisitions.create'),
  ('role_normal_staff', 'requisitions.edit')
ON DUPLICATE KEY UPDATE role_id = role_id;

INSERT INTO schema_migrations (version, name)
VALUES (2, '002_seed_rbac')
ON DUPLICATE KEY UPDATE name = VALUES(name);
