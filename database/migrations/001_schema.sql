-- ---------------------------------------------------------------------------
-- RSSMS server schema — initial migration
--
-- Target: MySQL 8.0+ (also runs on MariaDB 10.6+; the collation is deliberately
-- utf8mb4_unicode_ci rather than the MySQL-8-only utf8mb4_0900_ai_ci).
--
-- Design notes
--   * Every synced table has a client-generated UUID `id`. The school desktop
--     generates ids offline, so the server must accept an id it has never seen.
--   * `remote_id` is a server-side BIGINT for cheap joins and ordering; clients
--     store it only as a reference.
--   * Deletes are soft (`deleted_at`). A hard delete could never be replicated
--     to a desktop that was switched off at the time.
--   * `updated_at` is the delta cursor for pulls, so it is indexed everywhere.
--   * Monetary values are DECIMAL, never FLOAT: rounding drift in a stock
--     ledger is an audit finding.
-- ---------------------------------------------------------------------------

SET NAMES utf8mb4;
SET time_zone = '+00:00';

CREATE TABLE IF NOT EXISTS schema_migrations (
  version     INT UNSIGNED NOT NULL,
  name        VARCHAR(191) NOT NULL,
  applied_at  DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (version)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------- schools

CREATE TABLE IF NOT EXISTS schools (
  id                CHAR(36)     NOT NULL,
  remote_id         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  name              VARCHAR(191) NOT NULL,
  code              VARCHAR(64)  NOT NULL,
  type              VARCHAR(32)  NOT NULL DEFAULT 'primary',
  district          VARCHAR(96)  NOT NULL DEFAULT '',
  sector            VARCHAR(96)  NOT NULL DEFAULT '',
  cell              VARCHAR(96)  NOT NULL DEFAULT '',
  village           VARCHAR(96)  NOT NULL DEFAULT '',
  phone             VARCHAR(32)  NOT NULL DEFAULT '',
  email             VARCHAR(191) NOT NULL DEFAULT '',
  head_teacher_name VARCHAR(191) NOT NULL DEFAULT '',
  academic_year     VARCHAR(16)  NOT NULL DEFAULT '',
  currency          CHAR(3)      NOT NULL DEFAULT 'RWF',
  motto             VARCHAR(191) NOT NULL DEFAULT '',
  address           VARCHAR(255) NOT NULL DEFAULT '',
  is_configured     TINYINT(1)   NOT NULL DEFAULT 0,
  created_at        DATETIME(3)  NOT NULL,
  updated_at        DATETIME(3)  NOT NULL,
  deleted_at        DATETIME(3)  NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_schools_remote (remote_id),
  UNIQUE KEY uq_schools_code (code),
  KEY idx_schools_updated (updated_at)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- ------------------------------------------------------------------- rbac/users

CREATE TABLE IF NOT EXISTS roles (
  id           CHAR(36)     NOT NULL,
  remote_id    BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  school_id    CHAR(36)     NULL,
  code         VARCHAR(64)  NOT NULL,
  name         VARCHAR(191) NOT NULL,
  description  VARCHAR(255) NOT NULL DEFAULT '',
  is_system    TINYINT(1)   NOT NULL DEFAULT 0,
  created_at   DATETIME(3)  NOT NULL,
  updated_at   DATETIME(3)  NOT NULL,
  deleted_at   DATETIME(3)  NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_roles_remote (remote_id),
  -- system roles are global (school_id NULL); custom roles belong to one school
  UNIQUE KEY uq_roles_school_code (school_id, code),
  KEY idx_roles_updated (updated_at),
  CONSTRAINT fk_roles_school FOREIGN KEY (school_id) REFERENCES schools (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- Permission catalogue. Seeded from the Flutter app's Permissions.byModule so
-- both sides agree on the vocabulary of `<module>.<action>` codes.
CREATE TABLE IF NOT EXISTS permissions (
  code        VARCHAR(96)  NOT NULL,
  module      VARCHAR(48)  NOT NULL,
  action      VARCHAR(48)  NOT NULL,
  description VARCHAR(255) NOT NULL DEFAULT '',
  PRIMARY KEY (code),
  KEY idx_permissions_module (module)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS role_permissions (
  role_id         CHAR(36)    NOT NULL,
  permission_code VARCHAR(96) NOT NULL,
  granted_at      DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (role_id, permission_code),
  KEY idx_role_permissions_permission (permission_code),
  CONSTRAINT fk_role_permissions_role
    FOREIGN KEY (role_id) REFERENCES roles (id) ON DELETE CASCADE,
  CONSTRAINT fk_role_permissions_permission
    FOREIGN KEY (permission_code) REFERENCES permissions (code) ON DELETE CASCADE
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS users (
  id                   CHAR(36)     NOT NULL,
  remote_id            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  school_id            CHAR(36)     NOT NULL,
  role_id              CHAR(36)     NOT NULL,
  username             VARCHAR(96)  NOT NULL,
  full_name            VARCHAR(191) NOT NULL,
  email                VARCHAR(191) NOT NULL DEFAULT '',
  phone                VARCHAR(32)  NOT NULL DEFAULT '',
  department           VARCHAR(96)  NOT NULL DEFAULT '',
  is_active            TINYINT(1)   NOT NULL DEFAULT 1,
  must_change_password TINYINT(1)   NOT NULL DEFAULT 0,
  -- Password material lives on the server only; it is never sent to a client.
  password_hash        VARCHAR(255) NULL,
  password_salt        VARCHAR(64)  NULL,
  last_login_at        DATETIME(3)  NULL,
  created_at           DATETIME(3)  NOT NULL,
  updated_at           DATETIME(3)  NOT NULL,
  deleted_at           DATETIME(3)  NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_users_remote (remote_id),
  UNIQUE KEY uq_users_school_username (school_id, username),
  KEY idx_users_role (role_id),
  KEY idx_users_updated (updated_at),
  CONSTRAINT fk_users_school FOREIGN KEY (school_id) REFERENCES schools (id),
  CONSTRAINT fk_users_role FOREIGN KEY (role_id) REFERENCES roles (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- ------------------------------------------------------------------ inventory

CREATE TABLE IF NOT EXISTS categories (
  id          CHAR(36)     NOT NULL,
  remote_id   BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  school_id   CHAR(36)     NOT NULL,
  code        VARCHAR(64)  NOT NULL,
  name        VARCHAR(191) NOT NULL,
  description VARCHAR(255) NOT NULL DEFAULT '',
  icon_name   VARCHAR(64)  NULL,
  is_active   TINYINT(1)   NOT NULL DEFAULT 1,
  created_at  DATETIME(3)  NOT NULL,
  updated_at  DATETIME(3)  NOT NULL,
  deleted_at  DATETIME(3)  NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_categories_remote (remote_id),
  UNIQUE KEY uq_categories_school_code (school_id, code),
  KEY idx_categories_updated (updated_at),
  CONSTRAINT fk_categories_school FOREIGN KEY (school_id) REFERENCES schools (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS stores (
  id         CHAR(36)     NOT NULL,
  remote_id  BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  school_id  CHAR(36)     NOT NULL,
  code       VARCHAR(64)  NOT NULL,
  name       VARCHAR(191) NOT NULL,
  location   VARCHAR(191) NOT NULL DEFAULT '',
  custodian  VARCHAR(191) NOT NULL DEFAULT '',
  is_default TINYINT(1)   NOT NULL DEFAULT 0,
  created_at DATETIME(3)  NOT NULL,
  updated_at DATETIME(3)  NOT NULL,
  deleted_at DATETIME(3)  NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_stores_remote (remote_id),
  UNIQUE KEY uq_stores_school_code (school_id, code),
  KEY idx_stores_updated (updated_at),
  CONSTRAINT fk_stores_school FOREIGN KEY (school_id) REFERENCES schools (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS suppliers (
  id             CHAR(36)     NOT NULL,
  remote_id      BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  school_id      CHAR(36)     NOT NULL,
  code           VARCHAR(64)  NOT NULL DEFAULT '',
  name           VARCHAR(191) NOT NULL,
  tin            VARCHAR(64)  NULL,
  contact_person VARCHAR(191) NOT NULL DEFAULT '',
  phone          VARCHAR(32)  NOT NULL DEFAULT '',
  email          VARCHAR(191) NOT NULL DEFAULT '',
  address        VARCHAR(255) NOT NULL DEFAULT '',
  category       VARCHAR(96)  NOT NULL DEFAULT '',
  is_active      TINYINT(1)   NOT NULL DEFAULT 1,
  notes          TEXT         NULL,
  created_at     DATETIME(3)  NOT NULL,
  updated_at     DATETIME(3)  NOT NULL,
  deleted_at     DATETIME(3)  NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_suppliers_remote (remote_id),
  KEY idx_suppliers_school_name (school_id, name),
  KEY idx_suppliers_updated (updated_at),
  CONSTRAINT fk_suppliers_school FOREIGN KEY (school_id) REFERENCES schools (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS items (
  id               CHAR(36)      NOT NULL,
  remote_id        BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  school_id        CHAR(36)      NOT NULL,
  category_id      CHAR(36)      NOT NULL,
  supplier_id      CHAR(36)      NULL,
  code             VARCHAR(64)   NOT NULL,
  name             VARCHAR(191)  NOT NULL,
  description      VARCHAR(255)  NOT NULL DEFAULT '',
  barcode          VARCHAR(64)   NULL,
  unit             VARCHAR(32)   NOT NULL DEFAULT 'piece',
  reorder_level    INT           NOT NULL DEFAULT 0,
  reorder_quantity INT           NOT NULL DEFAULT 0,
  -- DECIMAL, not FLOAT: a ledger must reconcile to the cent.
  unit_cost        DECIMAL(14,2) NOT NULL DEFAULT 0.00,
  is_active        TINYINT(1)    NOT NULL DEFAULT 1,
  created_at       DATETIME(3)   NOT NULL,
  updated_at       DATETIME(3)   NOT NULL,
  deleted_at       DATETIME(3)   NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_items_remote (remote_id),
  UNIQUE KEY uq_items_school_code (school_id, code),
  KEY idx_items_category (category_id),
  KEY idx_items_supplier (supplier_id),
  KEY idx_items_name (name),
  KEY idx_items_updated (updated_at),
  CONSTRAINT fk_items_school FOREIGN KEY (school_id) REFERENCES schools (id),
  CONSTRAINT fk_items_category FOREIGN KEY (category_id) REFERENCES categories (id),
  CONSTRAINT fk_items_supplier FOREIGN KEY (supplier_id) REFERENCES suppliers (id),
  CONSTRAINT ck_items_reorder CHECK (reorder_level >= 0 AND reorder_quantity >= 0),
  CONSTRAINT ck_items_cost CHECK (unit_cost >= 0)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- ---------------------------------------------------------------------- stock

CREATE TABLE IF NOT EXISTS stock_movements (
  id                   CHAR(36)      NOT NULL,
  remote_id            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  school_id            CHAR(36)      NOT NULL,
  item_id              CHAR(36)      NOT NULL,
  store_id             CHAR(36)      NOT NULL,
  type                 VARCHAR(24)   NOT NULL,
  -- Signed: an adjustment row carries the variance, which may be negative.
  quantity             INT           NOT NULL,
  unit_cost            DECIMAL(14,2) NOT NULL DEFAULT 0.00,
  occurred_at          DATETIME(3)   NOT NULL,
  reference            VARCHAR(96)   NOT NULL DEFAULT '',
  lot_number           VARCHAR(96)   NULL,
  supplier_id          CHAR(36)      NULL,
  requisition_id       CHAR(36)      NULL,
  destination_store_id CHAR(36)      NULL,
  note                 VARCHAR(255)  NOT NULL DEFAULT '',
  created_by           CHAR(36)      NULL,
  approved_by          CHAR(36)      NULL,
  approved_at          DATETIME(3)   NULL,
  document_path        VARCHAR(255)  NULL,
  created_at           DATETIME(3)   NOT NULL,
  updated_at           DATETIME(3)   NOT NULL,
  deleted_at           DATETIME(3)   NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_movements_remote (remote_id),
  KEY idx_movements_item_store (item_id, store_id),
  KEY idx_movements_occurred (occurred_at),
  KEY idx_movements_type (type),
  KEY idx_movements_school_updated (school_id, updated_at),
  KEY idx_movements_requisition (requisition_id),
  CONSTRAINT fk_movements_school FOREIGN KEY (school_id) REFERENCES schools (id),
  CONSTRAINT fk_movements_item FOREIGN KEY (item_id) REFERENCES items (id),
  CONSTRAINT fk_movements_store FOREIGN KEY (store_id) REFERENCES stores (id),
  CONSTRAINT fk_movements_dest_store
    FOREIGN KEY (destination_store_id) REFERENCES stores (id),
  CONSTRAINT fk_movements_supplier FOREIGN KEY (supplier_id) REFERENCES suppliers (id),
  CONSTRAINT fk_movements_created_by FOREIGN KEY (created_by) REFERENCES users (id),
  CONSTRAINT ck_movements_type CHECK (
    type IN ('receipt', 'issue', 'transfer', 'adjustment', 'disposal', 'return_in')
  ),
  -- Only an adjustment may be negative; everything else is a positive amount
  -- whose direction is carried by `type`.
  CONSTRAINT ck_movements_quantity CHECK (quantity <> 0),
  CONSTRAINT ck_movements_sign CHECK (type = 'adjustment' OR quantity > 0)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- ---------------------------------------------------------------- requisitions

CREATE TABLE IF NOT EXISTS requisitions (
  id               CHAR(36)     NOT NULL,
  remote_id        BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  school_id        CHAR(36)     NOT NULL,
  store_id         CHAR(36)     NULL,
  code             VARCHAR(48)  NOT NULL,
  department       VARCHAR(96)  NOT NULL,
  requested_by     CHAR(36)     NULL,
  requested_at     DATETIME(3)  NOT NULL,
  status           VARCHAR(16)  NOT NULL DEFAULT 'draft',
  purpose          VARCHAR(255) NOT NULL DEFAULT '',
  approved_by      CHAR(36)     NULL,
  approved_at      DATETIME(3)  NULL,
  rejection_reason VARCHAR(255) NULL,
  fulfilled_at     DATETIME(3)  NULL,
  fulfilled_by     CHAR(36)     NULL,
  created_at       DATETIME(3)  NOT NULL,
  updated_at       DATETIME(3)  NOT NULL,
  deleted_at       DATETIME(3)  NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_requisitions_remote (remote_id),
  UNIQUE KEY uq_requisitions_school_code (school_id, code),
  KEY idx_requisitions_status (school_id, status),
  KEY idx_requisitions_requested_at (requested_at),
  KEY idx_requisitions_updated (updated_at),
  CONSTRAINT fk_requisitions_school FOREIGN KEY (school_id) REFERENCES schools (id),
  CONSTRAINT fk_requisitions_store FOREIGN KEY (store_id) REFERENCES stores (id),
  CONSTRAINT fk_requisitions_requester FOREIGN KEY (requested_by) REFERENCES users (id),
  CONSTRAINT fk_requisitions_approver FOREIGN KEY (approved_by) REFERENCES users (id),
  CONSTRAINT fk_requisitions_fulfiller FOREIGN KEY (fulfilled_by) REFERENCES users (id),
  CONSTRAINT ck_requisitions_status CHECK (
    status IN ('draft', 'submitted', 'approved', 'rejected', 'fulfilled', 'cancelled')
  ),
  -- A rejected requisition must say why.
  CONSTRAINT ck_requisitions_rejection CHECK (
    status <> 'rejected' OR rejection_reason IS NOT NULL
  )
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS requisition_lines (
  id                 CHAR(36)     NOT NULL,
  remote_id          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  requisition_id     CHAR(36)     NOT NULL,
  item_id            CHAR(36)     NOT NULL,
  quantity_requested INT          NOT NULL,
  quantity_approved  INT          NOT NULL DEFAULT 0,
  quantity_issued    INT          NOT NULL DEFAULT 0,
  note               VARCHAR(255) NOT NULL DEFAULT '',
  created_at         DATETIME(3)  NOT NULL,
  updated_at         DATETIME(3)  NOT NULL,
  deleted_at         DATETIME(3)  NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_req_lines_remote (remote_id),
  KEY idx_req_lines_requisition (requisition_id),
  KEY idx_req_lines_item (item_id),
  KEY idx_req_lines_updated (updated_at),
  CONSTRAINT fk_req_lines_requisition
    FOREIGN KEY (requisition_id) REFERENCES requisitions (id) ON DELETE CASCADE,
  CONSTRAINT fk_req_lines_item FOREIGN KEY (item_id) REFERENCES items (id),
  -- Approving more than was asked for, or issuing more than was approved, is
  -- the classic stock-fraud pattern; the database refuses both.
  CONSTRAINT ck_req_lines_requested CHECK (quantity_requested > 0),
  CONSTRAINT ck_req_lines_approved CHECK (
    quantity_approved >= 0 AND quantity_approved <= quantity_requested
  ),
  CONSTRAINT ck_req_lines_issued CHECK (
    quantity_issued >= 0 AND quantity_issued <= quantity_approved
  )
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- ---------------------------------------------------------------- stock takes

CREATE TABLE IF NOT EXISTS stock_takes (
  id           CHAR(36)    NOT NULL,
  remote_id    BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  school_id    CHAR(36)    NOT NULL,
  store_id     CHAR(36)    NOT NULL,
  code         VARCHAR(48) NOT NULL,
  taken_at     DATETIME(3) NOT NULL,
  created_by   CHAR(36)    NULL,
  status       VARCHAR(16) NOT NULL DEFAULT 'draft',
  note         VARCHAR(255) NOT NULL DEFAULT '',
  completed_at DATETIME(3) NULL,
  completed_by CHAR(36)    NULL,
  created_at   DATETIME(3) NOT NULL,
  updated_at   DATETIME(3) NOT NULL,
  deleted_at   DATETIME(3) NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_stock_takes_remote (remote_id),
  UNIQUE KEY uq_stock_takes_school_code (school_id, code),
  KEY idx_stock_takes_store (store_id),
  KEY idx_stock_takes_status (school_id, status),
  KEY idx_stock_takes_updated (updated_at),
  CONSTRAINT fk_stock_takes_school FOREIGN KEY (school_id) REFERENCES schools (id),
  CONSTRAINT fk_stock_takes_store FOREIGN KEY (store_id) REFERENCES stores (id),
  CONSTRAINT fk_stock_takes_user FOREIGN KEY (created_by) REFERENCES users (id),
  CONSTRAINT ck_stock_takes_status CHECK (
    status IN ('draft', 'counting', 'completed', 'cancelled')
  )
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS stock_take_lines (
  id               CHAR(36)    NOT NULL,
  remote_id        BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  stock_take_id    CHAR(36)    NOT NULL,
  item_id          CHAR(36)    NOT NULL,
  system_quantity  INT         NOT NULL DEFAULT 0,
  counted_quantity INT         NOT NULL DEFAULT 0,
  note             VARCHAR(255) NOT NULL DEFAULT '',
  created_at       DATETIME(3) NOT NULL,
  updated_at       DATETIME(3) NOT NULL,
  deleted_at       DATETIME(3) NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_take_lines_remote (remote_id),
  UNIQUE KEY uq_take_lines_take_item (stock_take_id, item_id),
  KEY idx_take_lines_updated (updated_at),
  CONSTRAINT fk_take_lines_take
    FOREIGN KEY (stock_take_id) REFERENCES stock_takes (id) ON DELETE CASCADE,
  CONSTRAINT fk_take_lines_item FOREIGN KEY (item_id) REFERENCES items (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- ------------------------------------------------------------------- licensing

CREATE TABLE IF NOT EXISTS licences (
  id                CHAR(36)     NOT NULL,
  licence_id        VARCHAR(64)  NOT NULL,
  school_id         CHAR(36)     NOT NULL,
  school_code       VARCHAR(64)  NOT NULL,
  plan              VARCHAR(24)  NOT NULL DEFAULT 'basic',
  seats             INT          NOT NULL DEFAULT 1,
  issued_at         DATETIME(3)  NOT NULL,
  expires_at        DATETIME(3)  NOT NULL,
  machine_id        VARCHAR(64)  NULL,
  issued_to         VARCHAR(191) NOT NULL DEFAULT '',
  notes             VARCHAR(255) NOT NULL DEFAULT '',
  -- The signed key handed to the school: base64url(payload).base64url(hmac).
  licence_key       TEXT         NOT NULL,
  signature         VARCHAR(255) NOT NULL,
  status            VARCHAR(24)  NOT NULL DEFAULT 'active',
  revoked_at        DATETIME(3)  NULL,
  revoked_reason    VARCHAR(255) NULL,
  created_at        DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  updated_at        DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  UNIQUE KEY uq_licences_licence_id (licence_id),
  KEY idx_licences_school (school_id),
  KEY idx_licences_expires (expires_at),
  CONSTRAINT fk_licences_school FOREIGN KEY (school_id) REFERENCES schools (id),
  CONSTRAINT ck_licences_plan CHECK (plan IN ('basic', 'standard', 'premium')),
  CONSTRAINT ck_licences_seats CHECK (seats > 0),
  CONSTRAINT ck_licences_window CHECK (expires_at > issued_at),
  CONSTRAINT ck_licences_status CHECK (
    status IN ('active', 'revoked', 'expired', 'suspended')
  )
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- One row per successful activation, so a key that is being passed around
-- between schools is visible in the operations dashboard.
CREATE TABLE IF NOT EXISTS licence_activations (
  id          CHAR(36)     NOT NULL,
  licence_id  VARCHAR(64)  NOT NULL,
  school_code VARCHAR(64)  NOT NULL,
  install_id  CHAR(36)     NOT NULL,
  machine_id  VARCHAR(64)  NOT NULL,
  app_version VARCHAR(32)  NOT NULL DEFAULT '',
  activated_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  last_seen_at DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  UNIQUE KEY uq_activation_install (licence_id, install_id),
  KEY idx_activation_machine (machine_id),
  KEY idx_activation_school (school_code)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- ------------------------------------------------------------ sync + auditing

CREATE TABLE IF NOT EXISTS sync_devices (
  id            CHAR(36)     NOT NULL,
  school_id     CHAR(36)     NOT NULL,
  install_id    CHAR(36)     NOT NULL,
  machine_id    VARCHAR(64)  NOT NULL,
  device_label  VARCHAR(191) NOT NULL DEFAULT '',
  app_version   VARCHAR(32)  NOT NULL DEFAULT '',
  last_seen_at  DATETIME(3)  NULL,
  last_pull_at  DATETIME(3)  NULL,
  created_at    DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  UNIQUE KEY uq_sync_devices_install (install_id),
  KEY idx_sync_devices_school (school_id),
  CONSTRAINT fk_sync_devices_school FOREIGN KEY (school_id) REFERENCES schools (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- Append-only record of every push batch, for support ("did the movement ever
-- reach us?") and for replaying a batch that was mis-processed.
CREATE TABLE IF NOT EXISTS sync_requests (
  id             BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  install_id     CHAR(36)     NOT NULL,
  direction      VARCHAR(8)   NOT NULL,
  entity         VARCHAR(64)  NOT NULL DEFAULT '',
  record_count   INT          NOT NULL DEFAULT 0,
  accepted_count INT          NOT NULL DEFAULT 0,
  rejected_count INT          NOT NULL DEFAULT 0,
  conflict_count INT          NOT NULL DEFAULT 0,
  status         VARCHAR(16)  NOT NULL DEFAULT 'ok',
  error_message  VARCHAR(512) NULL,
  started_at     DATETIME(3)  NOT NULL,
  finished_at    DATETIME(3)  NULL,
  PRIMARY KEY (id),
  KEY idx_sync_requests_install (install_id, started_at),
  KEY idx_sync_requests_status (status),
  CONSTRAINT ck_sync_requests_direction CHECK (direction IN ('push', 'pull'))
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- Rejected records, so a client can be told exactly which of its 200 queued
-- rows was refused and why.
CREATE TABLE IF NOT EXISTS sync_rejections (
  id           BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  install_id   CHAR(36)     NOT NULL,
  entity       VARCHAR(64)  NOT NULL,
  entity_id    CHAR(36)     NOT NULL,
  reason       VARCHAR(512) NOT NULL,
  payload      JSON         NULL,
  rejected_at  DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  KEY idx_sync_rejections_lookup (install_id, entity, entity_id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

-- Mirror of the desktop audit trail. Rows are written once and never updated.
CREATE TABLE IF NOT EXISTS audit_logs (
  id           CHAR(36)     NOT NULL,
  remote_id    BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  school_id    CHAR(36)     NOT NULL,
  action       VARCHAR(48)  NOT NULL,
  entity       VARCHAR(64)  NOT NULL,
  entity_id    CHAR(36)     NOT NULL,
  performed_by CHAR(36)     NULL,
  performed_at DATETIME(3)  NOT NULL,
  summary      VARCHAR(512) NOT NULL DEFAULT '',
  before_state JSON         NULL,
  after_state  JSON         NULL,
  machine_id   VARCHAR(64)  NOT NULL DEFAULT '',
  created_at   DATETIME(3)  NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (id),
  UNIQUE KEY uq_audit_remote (remote_id),
  KEY idx_audit_school_time (school_id, performed_at),
  KEY idx_audit_entity (entity, entity_id),
  KEY idx_audit_actor (performed_by),
  CONSTRAINT fk_audit_school FOREIGN KEY (school_id) REFERENCES schools (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4 COLLATE = utf8mb4_unicode_ci;

INSERT INTO schema_migrations (version, name)
VALUES (1, '001_schema')
ON DUPLICATE KEY UPDATE name = VALUES(name);
