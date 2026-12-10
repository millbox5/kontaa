/// DDL for the on-device SQLite database.
///
/// Migration steps are append-only: [migrations] is indexed by target version,
/// so adding `v2` below and bumping [LocalDatabase.schemaVersion] upgrades an
/// existing installation without losing data.
library;

class LocalSchema {
  LocalSchema._();

  /// One entry per schema version, applied in order.
  static const Map<int, List<String>> migrations = {
    1: _v1,
    2: _v2,
    3: _v3,
    4: _v4,
    5: _v5,
    6: _v6,
    7: _v7,
    8: _v8,
    9: _v9,
  };

  static const List<String> _v1 = [
    // ---------------------------------------------------------------- school
    '''
    CREATE TABLE school (
      id                TEXT PRIMARY KEY,
      name              TEXT NOT NULL,
      code              TEXT NOT NULL,
      type              TEXT NOT NULL,
      district          TEXT NOT NULL DEFAULT '',
      sector            TEXT NOT NULL DEFAULT '',
      cell              TEXT NOT NULL DEFAULT '',
      village           TEXT NOT NULL DEFAULT '',
      phone             TEXT NOT NULL DEFAULT '',
      email             TEXT NOT NULL DEFAULT '',
      head_teacher_name TEXT NOT NULL DEFAULT '',
      academic_year     TEXT NOT NULL DEFAULT '',
      currency          TEXT NOT NULL DEFAULT 'RWF',
      motto             TEXT NOT NULL DEFAULT '',
      address           TEXT NOT NULL DEFAULT '',
      logo_path         TEXT,
      is_configured     INTEGER NOT NULL DEFAULT 0,
      created_at        TEXT NOT NULL,
      updated_at        TEXT NOT NULL
    )
    ''',
    '''
    CREATE TABLE onboarding_progress (
      id              INTEGER PRIMARY KEY CHECK (id = 1),
      completed_steps TEXT NOT NULL DEFAULT '[]',
      current_step    INTEGER NOT NULL DEFAULT 0,
      started_at      TEXT
    )
    ''',
    '''
    CREATE TABLE install (
      id         INTEGER PRIMARY KEY CHECK (id = 1),
      install_id TEXT NOT NULL,
      machine_id TEXT NOT NULL,
      created_at TEXT NOT NULL
    )
    ''',
    '''
    CREATE TABLE app_settings (
      key        TEXT PRIMARY KEY,
      value      TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
    ''',

    // ------------------------------------------------------------ rbac/users
    '''
    CREATE TABLE roles (
      id          TEXT PRIMARY KEY,
      code        TEXT NOT NULL UNIQUE,
      name        TEXT NOT NULL,
      description TEXT NOT NULL DEFAULT '',
      is_system   INTEGER NOT NULL DEFAULT 0,
      permissions TEXT NOT NULL DEFAULT '[]',
      created_at  TEXT NOT NULL,
      updated_at  TEXT NOT NULL,
      deleted_at  TEXT,
      sync_state  TEXT NOT NULL DEFAULT 'pending',
      remote_id   INTEGER
    )
    ''',
    '''
    CREATE TABLE users (
      id                   TEXT PRIMARY KEY,
      username             TEXT NOT NULL UNIQUE,
      full_name            TEXT NOT NULL,
      role_id              TEXT NOT NULL REFERENCES roles (id),
      email                TEXT NOT NULL DEFAULT '',
      phone                TEXT NOT NULL DEFAULT '',
      department           TEXT NOT NULL DEFAULT '',
      is_active            INTEGER NOT NULL DEFAULT 1,
      must_change_password INTEGER NOT NULL DEFAULT 0,
      last_login_at        TEXT,
      password_hash        TEXT,
      password_salt        TEXT,
      created_at           TEXT NOT NULL,
      updated_at           TEXT NOT NULL,
      deleted_at           TEXT,
      sync_state           TEXT NOT NULL DEFAULT 'pending',
      remote_id            INTEGER
    )
    ''',
    'CREATE INDEX idx_users_role ON users (role_id)',
    'CREATE INDEX idx_users_active ON users (is_active)',

    '''
    CREATE TABLE audit_logs (
      id           TEXT PRIMARY KEY,
      action       TEXT NOT NULL,
      entity       TEXT NOT NULL,
      entity_id    TEXT NOT NULL,
      performed_by TEXT NOT NULL,
      performed_at TEXT NOT NULL,
      summary      TEXT NOT NULL DEFAULT '',
      before       TEXT,
      after        TEXT,
      machine_id   TEXT NOT NULL DEFAULT ''
    )
    ''',
    'CREATE INDEX idx_audit_performed_at ON audit_logs (performed_at DESC)',
    'CREATE INDEX idx_audit_entity ON audit_logs (entity, entity_id)',

    // ------------------------------------------------------------- inventory
    '''
    CREATE TABLE categories (
      id          TEXT PRIMARY KEY,
      code        TEXT NOT NULL UNIQUE,
      name        TEXT NOT NULL,
      description TEXT NOT NULL DEFAULT '',
      icon_name   TEXT,
      is_active   INTEGER NOT NULL DEFAULT 1,
      created_at  TEXT NOT NULL,
      updated_at  TEXT NOT NULL,
      deleted_at  TEXT,
      sync_state  TEXT NOT NULL DEFAULT 'pending',
      remote_id   INTEGER
    )
    ''',
    '''
    CREATE TABLE stores (
      id         TEXT PRIMARY KEY,
      code       TEXT NOT NULL UNIQUE,
      name       TEXT NOT NULL,
      location   TEXT NOT NULL DEFAULT '',
      custodian  TEXT NOT NULL DEFAULT '',
      is_default INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      deleted_at TEXT,
      sync_state TEXT NOT NULL DEFAULT 'pending',
      remote_id  INTEGER
    )
    ''',
    '''
    CREATE TABLE items (
      id               TEXT PRIMARY KEY,
      code             TEXT NOT NULL UNIQUE,
      name             TEXT NOT NULL,
      category_id      TEXT NOT NULL REFERENCES categories (id),
      description      TEXT NOT NULL DEFAULT '',
      barcode          TEXT,
      unit             TEXT NOT NULL DEFAULT 'piece',
      reorder_level    INTEGER NOT NULL DEFAULT 0,
      reorder_quantity INTEGER NOT NULL DEFAULT 0,
      unit_cost        REAL NOT NULL DEFAULT 0,
      is_active        INTEGER NOT NULL DEFAULT 1,
      created_at       TEXT NOT NULL,
      updated_at       TEXT NOT NULL,
      deleted_at       TEXT,
      sync_state       TEXT NOT NULL DEFAULT 'pending',
      remote_id        INTEGER
    )
    ''',
    'CREATE INDEX idx_items_category ON items (category_id)',
    'CREATE INDEX idx_items_name ON items (name)',
    'CREATE INDEX idx_items_active ON items (is_active)',

    '''
    CREATE TABLE suppliers (
      id             TEXT PRIMARY KEY,
      code           TEXT NOT NULL DEFAULT '',
      name           TEXT NOT NULL,
      tin            TEXT,
      contact_person TEXT NOT NULL DEFAULT '',
      phone          TEXT NOT NULL DEFAULT '',
      email          TEXT NOT NULL DEFAULT '',
      address        TEXT NOT NULL DEFAULT '',
      category       TEXT NOT NULL DEFAULT '',
      is_active      INTEGER NOT NULL DEFAULT 1,
      notes          TEXT NOT NULL DEFAULT '',
      created_at     TEXT NOT NULL,
      updated_at     TEXT NOT NULL,
      deleted_at     TEXT,
      sync_state     TEXT NOT NULL DEFAULT 'pending',
      remote_id      INTEGER
    )
    ''',
    'CREATE INDEX idx_suppliers_name ON suppliers (name)',

    // ----------------------------------------------------------------- stock
    '''
    CREATE TABLE stock_movements (
      id                   TEXT PRIMARY KEY,
      type                 TEXT NOT NULL,
      item_id              TEXT NOT NULL REFERENCES items (id),
      store_id             TEXT NOT NULL REFERENCES stores (id),
      quantity             INTEGER NOT NULL,
      unit_cost            REAL NOT NULL DEFAULT 0,
      occurred_at          TEXT NOT NULL,
      reference            TEXT NOT NULL DEFAULT '',
      lot_number           TEXT,
      supplier_id          TEXT REFERENCES suppliers (id),
      requisition_id       TEXT,
      destination_store_id TEXT REFERENCES stores (id),
      note                 TEXT NOT NULL DEFAULT '',
      created_by           TEXT NOT NULL,
      approved_by          TEXT,
      approved_at          TEXT,
      document_path        TEXT,
      created_at           TEXT NOT NULL,
      updated_at           TEXT NOT NULL,
      deleted_at           TEXT,
      sync_state           TEXT NOT NULL DEFAULT 'pending',
      remote_id            INTEGER
    )
    ''',
    'CREATE INDEX idx_movements_item_store ON stock_movements (item_id, store_id)',
    'CREATE INDEX idx_movements_occurred_at ON stock_movements (occurred_at DESC)',
    'CREATE INDEX idx_movements_type ON stock_movements (type)',
    'CREATE INDEX idx_movements_sync ON stock_movements (sync_state)',
    'CREATE INDEX idx_movements_requisition ON stock_movements (requisition_id)',

    '''
    CREATE TABLE requisitions (
      id               TEXT PRIMARY KEY,
      code             TEXT NOT NULL UNIQUE,
      department       TEXT NOT NULL,
      requested_by     TEXT NOT NULL,
      requested_at     TEXT NOT NULL,
      status           TEXT NOT NULL DEFAULT 'draft',
      purpose          TEXT NOT NULL DEFAULT '',
      store_id         TEXT NOT NULL DEFAULT '',
      approved_by      TEXT,
      approved_at      TEXT,
      rejection_reason TEXT,
      fulfilled_at     TEXT,
      fulfilled_by     TEXT,
      created_at       TEXT NOT NULL,
      updated_at       TEXT NOT NULL,
      deleted_at       TEXT,
      sync_state       TEXT NOT NULL DEFAULT 'pending',
      remote_id        INTEGER
    )
    ''',
    'CREATE INDEX idx_requisitions_status ON requisitions (status)',
    'CREATE INDEX idx_requisitions_requested_by ON requisitions (requested_by)',
    'CREATE INDEX idx_requisitions_requested_at ON requisitions (requested_at DESC)',

    '''
    CREATE TABLE requisition_lines (
      id                 TEXT PRIMARY KEY,
      requisition_id     TEXT NOT NULL REFERENCES requisitions (id) ON DELETE CASCADE,
      item_id            TEXT NOT NULL REFERENCES items (id),
      quantity_requested INTEGER NOT NULL,
      quantity_approved  INTEGER NOT NULL DEFAULT 0,
      quantity_issued    INTEGER NOT NULL DEFAULT 0,
      note               TEXT NOT NULL DEFAULT '',
      created_at         TEXT NOT NULL,
      updated_at         TEXT NOT NULL,
      deleted_at         TEXT,
      sync_state         TEXT NOT NULL DEFAULT 'pending',
      remote_id          INTEGER
    )
    ''',
    'CREATE INDEX idx_req_lines_requisition ON requisition_lines (requisition_id)',
    'CREATE INDEX idx_req_lines_item ON requisition_lines (item_id)',

    '''
    CREATE TABLE stock_takes (
      id           TEXT PRIMARY KEY,
      code         TEXT NOT NULL UNIQUE,
      store_id     TEXT NOT NULL REFERENCES stores (id),
      taken_at     TEXT NOT NULL,
      created_by   TEXT NOT NULL,
      status       TEXT NOT NULL DEFAULT 'draft',
      note         TEXT NOT NULL DEFAULT '',
      completed_at TEXT,
      completed_by TEXT,
      created_at   TEXT NOT NULL,
      updated_at   TEXT NOT NULL,
      deleted_at   TEXT,
      sync_state   TEXT NOT NULL DEFAULT 'pending',
      remote_id    INTEGER
    )
    ''',
    'CREATE INDEX idx_stock_takes_store ON stock_takes (store_id)',
    'CREATE INDEX idx_stock_takes_status ON stock_takes (status)',

    '''
    CREATE TABLE stock_take_lines (
      id               TEXT PRIMARY KEY,
      stock_take_id    TEXT NOT NULL REFERENCES stock_takes (id) ON DELETE CASCADE,
      item_id          TEXT NOT NULL REFERENCES items (id),
      system_quantity  INTEGER NOT NULL DEFAULT 0,
      counted_quantity INTEGER NOT NULL DEFAULT 0,
      note             TEXT NOT NULL DEFAULT '',
      created_at       TEXT NOT NULL,
      updated_at       TEXT NOT NULL,
      deleted_at       TEXT,
      sync_state       TEXT NOT NULL DEFAULT 'pending',
      remote_id        INTEGER
    )
    ''',
    'CREATE INDEX idx_take_lines_take ON stock_take_lines (stock_take_id)',

    // --------------------------------------------------------------- licence
    '''
    CREATE TABLE licences (
      id                TEXT PRIMARY KEY,
      key               TEXT NOT NULL,
      payload           TEXT NOT NULL,
      signature         TEXT NOT NULL,
      activated_at      TEXT NOT NULL,
      install_id        TEXT NOT NULL,
      machine_id        TEXT NOT NULL,
      last_validated_at TEXT,
      server_nonce      TEXT
    )
    ''',

    // ------------------------------------------------------------------ sync
    '''
    CREATE TABLE sync_queue (
      id              TEXT PRIMARY KEY,
      entity          TEXT NOT NULL,
      entity_id       TEXT NOT NULL,
      operation       TEXT NOT NULL,
      payload         TEXT NOT NULL,
      queued_at       TEXT NOT NULL,
      state           TEXT NOT NULL DEFAULT 'pending',
      attempts        INTEGER NOT NULL DEFAULT 0,
      last_attempt_at TEXT,
      last_error      TEXT,
      priority        INTEGER NOT NULL DEFAULT 5
    )
    ''',
    'CREATE INDEX idx_sync_queue_state ON sync_queue (state, priority)',
    'CREATE UNIQUE INDEX idx_sync_queue_record ON sync_queue (entity, entity_id)',

    '''
    CREATE TABLE sync_conflicts (
      id                TEXT PRIMARY KEY,
      entity            TEXT NOT NULL,
      entity_id         TEXT NOT NULL,
      local_updated_at  TEXT NOT NULL,
      remote_updated_at TEXT NOT NULL,
      local_payload     TEXT NOT NULL,
      remote_payload    TEXT NOT NULL,
      resolved_at       TEXT,
      resolution        TEXT
    )
    ''',
    'CREATE INDEX idx_sync_conflicts_resolved ON sync_conflicts (resolved_at)',

    '''
    CREATE TABLE sync_meta (
      key        TEXT PRIMARY KEY,
      value      TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
    ''',
  ];

  /// v2: an item may name a preferred supplier, used to pre-fill receipts.
  static const List<String> _v2 = [
    'ALTER TABLE items ADD COLUMN supplier_id TEXT REFERENCES suppliers (id)',
    'CREATE INDEX idx_items_supplier ON items (supplier_id)',
  ];

  /// v3: honour the retry backoff in the queue itself, so a failed item is
  /// not re-selected until its window has elapsed.
  static const List<String> _v3 = [
    'ALTER TABLE sync_queue ADD COLUMN next_retry_at TEXT',
    'CREATE INDEX idx_sync_queue_due ON sync_queue (state, next_retry_at)',
  ];

  /// v4: distinguish server-managed licences from offline Ed25519 keys.
  static const List<String> _v4 = [
    "ALTER TABLE licences ADD COLUMN source TEXT NOT NULL DEFAULT 'offline'",
  ];

  /// v5: departments, multi-approver requisitions and in-app notifications.
  ///
  /// Approvals live in their own table, one row per approver, because several
  /// people approve the same requisition on different machines while offline.
  /// A single `approved_by` column would let each push overwrite the last.
  static const List<String> _v5 = [
    '''
    CREATE TABLE departments (
      id                 TEXT PRIMARY KEY,
      code               TEXT NOT NULL UNIQUE,
      name               TEXT NOT NULL,
      description        TEXT NOT NULL DEFAULT '',
      approvals_required INTEGER NOT NULL DEFAULT 0,
      max_approvers      INTEGER NOT NULL DEFAULT 5,
      is_active          INTEGER NOT NULL DEFAULT 1,
      created_at         TEXT NOT NULL,
      updated_at         TEXT NOT NULL,
      deleted_at         TEXT,
      sync_state         TEXT NOT NULL DEFAULT 'pending',
      remote_id          INTEGER
    )
    ''',
    '''
    CREATE TABLE department_approvers (
      id            TEXT PRIMARY KEY,
      department_id TEXT NOT NULL REFERENCES departments (id),
      user_id       TEXT NOT NULL,
      position      INTEGER NOT NULL DEFAULT 0,
      assigned_by   TEXT NOT NULL DEFAULT '',
      created_at    TEXT NOT NULL,
      updated_at    TEXT NOT NULL,
      deleted_at    TEXT,
      sync_state    TEXT NOT NULL DEFAULT 'pending',
      remote_id     INTEGER
    )
    ''',
    'CREATE INDEX idx_dept_approvers_department ON department_approvers (department_id)',
    'CREATE INDEX idx_dept_approvers_user ON department_approvers (user_id)',

    'ALTER TABLE items ADD COLUMN department_id TEXT REFERENCES departments (id)',
    'CREATE INDEX idx_items_department ON items (department_id)',

    'ALTER TABLE requisitions ADD COLUMN department_id TEXT',
    "ALTER TABLE requisitions ADD COLUMN approver_ids TEXT NOT NULL DEFAULT '[]'",
    'ALTER TABLE requisitions ADD COLUMN approvals_required INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE requisitions ADD COLUMN ready_at TEXT',
    'ALTER TABLE requisitions ADD COLUMN override_by TEXT',
    "ALTER TABLE requisitions ADD COLUMN override_reason TEXT NOT NULL DEFAULT ''",
    'ALTER TABLE requisitions ADD COLUMN issued_without_approval INTEGER NOT NULL DEFAULT 0',
    "ALTER TABLE requisitions ADD COLUMN stock_flag TEXT NOT NULL DEFAULT ''",
    'CREATE INDEX idx_requisitions_department ON requisitions (department_id)',

    '''
    CREATE TABLE requisition_approvals (
      id             TEXT PRIMARY KEY,
      requisition_id TEXT NOT NULL REFERENCES requisitions (id) ON DELETE CASCADE,
      approver_id    TEXT NOT NULL,
      decision       TEXT NOT NULL,
      comment        TEXT NOT NULL DEFAULT '',
      line_quantities TEXT NOT NULL DEFAULT '{}',
      decided_at     TEXT NOT NULL,
      superseded     INTEGER NOT NULL DEFAULT 0,
      created_at     TEXT NOT NULL,
      updated_at     TEXT NOT NULL,
      deleted_at     TEXT,
      sync_state     TEXT NOT NULL DEFAULT 'pending',
      remote_id      INTEGER
    )
    ''',
    'CREATE INDEX idx_req_approvals_requisition ON requisition_approvals (requisition_id)',
    'CREATE INDEX idx_req_approvals_approver ON requisition_approvals (approver_id)',

    // Device-local: each machine works out its own notifications from the data
    // it has, so these rows are never synced.
    '''
    CREATE TABLE notifications (
      id         TEXT PRIMARY KEY,
      user_id    TEXT NOT NULL DEFAULT '',
      permission TEXT NOT NULL DEFAULT '',
      kind       TEXT NOT NULL,
      title      TEXT NOT NULL,
      body       TEXT NOT NULL DEFAULT '',
      entity     TEXT NOT NULL DEFAULT '',
      entity_id  TEXT NOT NULL DEFAULT '',
      created_at TEXT NOT NULL,
      read_at    TEXT
    )
    ''',
    'CREATE INDEX idx_notifications_created ON notifications (created_at DESC)',
  ];

  /// v6: rows pulled from the server stored a blank `deleted_at` (the server
  /// sent "" for "not deleted"), which every list read as deleted, so synced
  /// departments, requisitions and others disappeared. Blank timestamps are
  /// cleared here; the sync layer no longer stores them.
  static const List<String> _v6 = [
    "UPDATE categories SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE stores SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE items SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE suppliers SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE roles SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE users SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE requisitions SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE requisition_lines SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE stock_takes SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE stock_take_lines SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE stock_movements SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE departments SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE department_approvers SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE requisition_approvals SET deleted_at = NULL WHERE deleted_at = ''",
    "UPDATE requisitions SET approved_at = NULL WHERE approved_at = ''",
    "UPDATE requisitions SET fulfilled_at = NULL WHERE fulfilled_at = ''",
    "UPDATE requisitions SET ready_at = NULL WHERE ready_at = ''",
    "UPDATE stock_movements SET approved_at = NULL WHERE approved_at = ''",
    "UPDATE stock_takes SET completed_at = NULL WHERE completed_at = ''",
    "UPDATE users SET last_login_at = NULL WHERE last_login_at = ''",
  ];

  /// v7: the printed requisition form. Each department signer has a place on
  /// the paper ("Verified by" + "Head of Department/Sector"), and each person
  /// has a job title and a signature image (PNG, base64) printed above their
  /// name.
  static const List<String> _v7 = [
    "ALTER TABLE department_approvers ADD COLUMN sign_label TEXT NOT NULL DEFAULT ''",
    "ALTER TABLE department_approvers ADD COLUMN title TEXT NOT NULL DEFAULT ''",
    "ALTER TABLE users ADD COLUMN job_title TEXT NOT NULL DEFAULT ''",
    'ALTER TABLE users ADD COLUMN signature TEXT',
  ];

  /// v8: an approver id is `dap_<department>_<user>` (77 characters) but the
  /// server's client id column holds 64, so pulled copies came back under a
  /// truncated id and every approver was stored twice — the count went up and
  /// a removal left the extra copy behind. The full-id row is the one the
  /// editor writes and the approval chain reads, so drop the truncated copies
  /// beside it. This deletes locally only; both copies name the same server
  /// record, so nothing needs syncing.
  static const List<String> _v8 = [
    '''
    DELETE FROM department_approvers
    WHERE id <> 'dap_' || department_id || '_' || user_id
      AND EXISTS (
        SELECT 1 FROM department_approvers AS kept
        WHERE kept.department_id = department_approvers.department_id
          AND kept.user_id = department_approvers.user_id
          AND kept.id = 'dap_' || kept.department_id || '_' || kept.user_id
      )
    ''',
  ];

  static const List<String> _v9 = [
    '''
    UPDATE sync_queue
    SET priority = 5
    WHERE entity = 'stock_movements'
    ''',
    '''
    UPDATE sync_queue
    SET priority = 6
    WHERE entity = 'requisition_lines'
      AND entity_id IN (
        SELECT id FROM requisition_lines WHERE quantity_issued > 0
      )
    ''',
  ];
}
