-- ---------------------------------------------------------------------------
-- Migration 004: drop supplier foreign-key constraints
--
-- items.supplier_id and stock_movements.supplier_id are optional references.
-- The FK constraints caused push failures whenever a supplier_id arrived before
-- its parent suppliers row was synced, or when the client sent a supplier that
-- no longer exists on this server. Removing the constraints lets products and
-- movements be saved regardless of whether their supplier is present.
-- The columns remain nullable so NULL still means "no supplier".
-- ---------------------------------------------------------------------------

SET NAMES utf8mb4;

ALTER TABLE items
  DROP FOREIGN KEY fk_items_supplier;

ALTER TABLE stock_movements
  DROP FOREIGN KEY fk_movements_supplier;

INSERT INTO schema_migrations (version, name)
VALUES (4, '004_drop_supplier_fk')
ON DUPLICATE KEY UPDATE name = VALUES(name);
