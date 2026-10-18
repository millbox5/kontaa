-- ---------------------------------------------------------------------------
-- RSSMS server schema — reporting views
--
-- These views exist so the reporting endpoints stay short SQL instead of
-- re-deriving the same stock arithmetic in every controller. The CASE
-- expression that turns a movement type into its effect on stock is repeated
-- here once, and must match `MovementType.stockEffect` in the Flutter app.
-- ---------------------------------------------------------------------------

SET NAMES utf8mb4;

-- ---------------------------------------------------------------------------
-- Current quantity and value on hand, per item per store.
--
-- Items that have never moved appear with quantity 0 (the LEFT JOIN), which is
-- what the low-stock report needs. COALESCE is essential: SUM() over an item
-- with no matching movements returns NULL, and `NULL <= reorder_level` is NULL
-- rather than true, so v_low_stock would silently drop every never-moved item.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_stock_levels AS
SELECT
  i.school_id                                        AS school_id,
  i.id                                               AS item_id,
  m.store_id                                         AS store_id,
  i.code                                             AS item_code,
  i.name                                             AS item_name,
  c.name                                             AS category_name,
  i.unit                                             AS unit,
  i.reorder_level                                    AS reorder_level,
  i.reorder_quantity                                 AS reorder_quantity,
  i.unit_cost                                        AS unit_cost,
  COALESCE(SUM(m.quantity * CASE
        WHEN m.type IN ('receipt', 'return_in')          THEN 1
        WHEN m.type IN ('issue', 'disposal', 'transfer') THEN -1
        WHEN m.type = 'adjustment'                       THEN 1
        ELSE 0
      END), 0)                                       AS quantity,
  COALESCE(SUM(m.quantity * CASE
        WHEN m.type IN ('receipt', 'return_in')          THEN 1
        WHEN m.type IN ('issue', 'disposal', 'transfer') THEN -1
        WHEN m.type = 'adjustment'                       THEN 1
        ELSE 0
      END * m.unit_cost), 0)                         AS value,
  MAX(m.occurred_at)                                 AS last_movement_at
FROM items i
LEFT JOIN categories c
  ON c.id = i.category_id
LEFT JOIN stock_movements m
  ON m.item_id = i.id AND m.deleted_at IS NULL
WHERE i.deleted_at IS NULL
GROUP BY i.school_id, i.id, m.store_id, i.code, i.name, c.name, i.unit,
         i.reorder_level, i.reorder_quantity, i.unit_cost;


-- ---------------------------------------------------------------------------
-- The effective permission set of every active user, flattened so the API can
-- authorise a request with a single indexed lookup.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_user_permissions AS
SELECT
  u.id            AS user_id,
  u.school_id     AS school_id,
  u.role_id       AS role_id,
  r.code          AS role_code,
  rp.permission_code AS permission_code
FROM users u
JOIN roles r
  ON r.id = u.role_id AND r.deleted_at IS NULL
JOIN role_permissions rp
  ON rp.role_id = r.id
WHERE u.deleted_at IS NULL
  AND u.is_active = 1;

-- ---------------------------------------------------------------------------
-- Requisitions with their progress, so the approval screen does not need three
-- extra round trips per row.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_requisition_progress AS
SELECT
  r.id                            AS requisition_id,
  r.school_id                     AS school_id,
  r.code                          AS code,
  r.department                    AS department,
  r.status                        AS status,
  r.requested_at                  AS requested_at,
  u.full_name                     AS requester_name,
  COUNT(l.id)                     AS line_count,
  COALESCE(SUM(l.quantity_requested), 0) AS total_requested,
  COALESCE(SUM(l.quantity_approved), 0)  AS total_approved,
  COALESCE(SUM(l.quantity_issued), 0)    AS total_issued,
  COALESCE(SUM(l.quantity_approved - l.quantity_issued), 0) AS total_outstanding
FROM requisitions r
LEFT JOIN requisition_lines l
  ON l.requisition_id = r.id AND l.deleted_at IS NULL
LEFT JOIN users u
  ON u.id = r.requested_by
WHERE r.deleted_at IS NULL
GROUP BY r.id, r.school_id, r.code, r.department, r.status, r.requested_at,
         u.full_name;

-- ---------------------------------------------------------------------------
-- Licence state per school, including how many days are left. Rendering the
-- renewal warnings server-side keeps them consistent with the API's own
-- write-blocking rules.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_licence_state AS
SELECT
  l.school_id                              AS school_id,
  s.name                                   AS school_name,
  l.licence_id                             AS licence_id,
  l.plan                                   AS plan,
  l.seats                                  AS seats,
  l.issued_at                              AS issued_at,
  l.expires_at                             AS expires_at,
  l.status                                 AS status,
  DATEDIFF(l.expires_at, UTC_TIMESTAMP())  AS days_remaining,
  CASE
    WHEN l.status <> 'active'                        THEN l.status
    WHEN UTC_TIMESTAMP() > l.expires_at              THEN 'expired'
    WHEN DATEDIFF(l.expires_at, UTC_TIMESTAMP()) <= 30 THEN 'expiring_soon'
    ELSE 'active'
  END                                      AS derived_state
FROM licences l
JOIN schools s
  ON s.id = l.school_id
WHERE l.revoked_at IS NULL;

-- ---------------------------------------------------------------------------
-- Items below their reorder level, ready for the procurement screen.
--
-- `quantity <= reorder_level` is safe here because v_stock_levels already
-- coalesces the sum to 0.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_low_stock AS
SELECT *
FROM v_stock_levels
WHERE quantity <= reorder_level;

INSERT INTO schema_migrations (version, name)
VALUES (3, '003_views')
ON DUPLICATE KEY UPDATE name = VALUES(name);
