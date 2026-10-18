import '../../../domain/enums.dart';
import '../../../domain/models/movement.dart';
import 'base_dao.dart';
import 'inventory_dao.dart';

/// Stock movements.
///
/// There is no stored balance anywhere: on-hand quantity is always the sum of
/// the movements, which is why every method here is a query over one table.
class MovementDao extends BaseDao<StockMovement> {
  MovementDao(super.db, super.outbox)
      : super(table: 'stock_movements', syncPriority: 2);

  @override
  StockMovement fromMap(Map<String, Object?> map) => StockMovement.fromMap(map);

  @override
  Map<String, Object?> toMap(StockMovement entity) => entity.toMap();

  /// A movement with the item, store and user names resolved for display.
  static const String _joined = '''
    SELECT
      m.*,
      i.code AS item_code,
      i.name AS item_name,
      i.unit AS unit,
      s.name AS store_name,
      ds.name AS destination_store_name,
      sp.name AS supplier_name,
      u.full_name AS user_name
    FROM stock_movements m
    LEFT JOIN items i ON i.id = m.item_id
    LEFT JOIN stores s ON s.id = m.store_id
    LEFT JOIN stores ds ON ds.id = m.destination_store_id
    LEFT JOIN suppliers sp ON sp.id = m.supplier_id
    LEFT JOIN users u ON u.id = m.created_by
  ''';

  Future<List<Map<String, Object?>>> listDetailed({
    String? storeId,
    String? itemId,
    MovementType? type,
    DateTime? from,
    DateTime? to,
    String? search,
    int limit = 200,
    int offset = 0,
  }) {
    final clauses = <String>['m.deleted_at IS NULL'];
    final args = <Object?>[];

    if (storeId != null) {
      clauses.add('m.store_id = ?');
      args.add(storeId);
    }
    if (itemId != null) {
      clauses.add('m.item_id = ?');
      args.add(itemId);
    }
    if (type != null) {
      clauses.add('m.type = ?');
      args.add(type.storageKey);
    }
    if (from != null) {
      clauses.add('m.occurred_at >= ?');
      args.add(from.toUtc().toIso8601String());
    }
    if (to != null) {
      clauses.add('m.occurred_at <= ?');
      args.add(to.toUtc().toIso8601String());
    }
    if (search != null && search.trim().isNotEmpty) {
      clauses.add('(i.name LIKE ? OR i.code LIKE ? OR m.reference LIKE ?)');
      final pattern = '%${search.trim()}%';
      args
        ..add(pattern)
        ..add(pattern)
        ..add(pattern);
    }

    return raw(
      '$_joined WHERE ${clauses.join(' AND ')} '
      'ORDER BY m.occurred_at DESC, m.created_at DESC LIMIT ? OFFSET ?',
      [...args, limit, offset],
    );
  }

  Future<StockMovement?> detailed(String id) async {
    final rows = await raw('$_joined WHERE m.id = ?', [id]);
    return rows.isEmpty ? null : StockMovement.fromMap(rows.single);
  }

  /// Movements awaiting approval, so they can be excluded from on-hand figures
  /// until someone signs them off.
  Future<List<StockMovement>> pendingApproval() => findAll(
        where: "type IN ('disposal', 'adjustment') AND approved_at IS NULL",
        orderBy: 'occurred_at DESC',
      );

  /// Movements recorded against one requisition, used when issuing partial
  /// quantities against approved lines.
  Future<List<StockMovement>> forRequisition(String requisitionId) => findAll(
        where: 'requisition_id = ?',
        whereArgs: [requisitionId],
        orderBy: 'occurred_at ASC',
      );

  /// Total already issued for a requisition line.
  Future<int> issuedQuantity(String requisitionId, String itemId) async {
    final rows = await raw(
      '''
      SELECT IFNULL(SUM(quantity), 0) AS total
      FROM stock_movements
      WHERE requisition_id = ? AND item_id = ? AND deleted_at IS NULL
        AND type IN ('issue', 'transfer')
      ''',
      [requisitionId, itemId],
    );
    return (rows.single['total'] as num?)?.toInt() ?? 0;
  }

  Future<void> approve(String movementId, {required String approvedBy}) async {
    final movement = await findById(movementId);
    if (movement == null || movement.isApproved) return;
    await save(movement.copyWith(
      approvedBy: approvedBy,
      approvedAt: DateTime.now().toUtc(),
      updatedAt: DateTime.now().toUtc(),
    ));
  }

  /// Current on-hand quantity for one item in one store.
  Future<int> quantityOnHand(String itemId, String storeId) async {
    final rows = await raw(
      '''
      SELECT IFNULL(SUM(quantity * ${ItemDao.stockEffectSql}), 0) AS quantity
      FROM stock_movements
      WHERE item_id = ? AND store_id = ? AND deleted_at IS NULL
      ''',
      [itemId, storeId],
    );
    return (rows.single['quantity'] as num?)?.toInt() ?? 0;
  }

  /// Value of everything held in a store, or the whole school when null.
  Future<double> stockValue({String? storeId}) async {
    final rows = await raw(
      '''
      SELECT IFNULL(SUM(quantity * ${ItemDao.stockEffectSql} * unit_cost), 0) AS value
      FROM stock_movements
      WHERE deleted_at IS NULL ${storeId == null ? '' : 'AND store_id = ?'}
      ''',
      storeId == null ? null : [storeId],
    );
    return (rows.single['value'] as num?)?.toDouble() ?? 0;
  }

  /// Total receipts / issues per day over a window, for the dashboard sparkline.
  Future<List<Map<String, Object?>>> dailyTotals({
    required DateTime from,
    required DateTime to,
    String? storeId,
  }) {
    final args = <Object?>[from.toUtc().toIso8601String(), to.toUtc().toIso8601String()];
    if (storeId != null) args.add(storeId);
    return raw(
      '''
      SELECT
        substr(occurred_at, 1, 10) AS day,
        IFNULL(SUM(CASE WHEN type IN ('receipt', 'return_in') THEN quantity ELSE 0 END), 0) AS received,
        IFNULL(SUM(CASE WHEN type IN ('issue', 'transfer') THEN quantity ELSE 0 END), 0) AS issued,
        COUNT(*) AS movements
      FROM stock_movements
      WHERE deleted_at IS NULL AND occurred_at >= ? AND occurred_at <= ?
        ${storeId == null ? '' : 'AND store_id = ?'}
      GROUP BY day
      ORDER BY day ASC
      ''',
      args,
    );
  }

  /// Items issued most often, used by the consumption report.
  Future<List<Map<String, Object?>>> topIssuedItems({
    required DateTime from,
    required DateTime to,
    int limit = 10,
  }) => raw(
        '''
        SELECT
          i.id   AS item_id,
          i.code AS item_code,
          i.name AS item_name,
          IFNULL(SUM(m.quantity), 0) AS quantity,
          IFNULL(SUM(m.quantity * m.unit_cost), 0) AS value
        FROM stock_movements m
        JOIN items i ON i.id = m.item_id
        WHERE m.deleted_at IS NULL
          AND m.type IN ('issue', 'transfer', 'disposal')
          AND m.occurred_at >= ? AND m.occurred_at <= ?
        GROUP BY i.id
        ORDER BY quantity DESC
        LIMIT ?
        ''',
        [
          from.toUtc().toIso8601String(),
          to.toUtc().toIso8601String(),
          limit,
        ],
      );

  /// Spend by supplier over a period.
  Future<List<Map<String, Object?>>> purchasesBySupplier({
    required DateTime from,
    required DateTime to,
  }) => raw(
        '''
        SELECT
          s.id   AS supplier_id,
          s.name AS supplier_name,
          COUNT(m.id) AS receipts,
          IFNULL(SUM(m.quantity * m.unit_cost), 0) AS value
        FROM stock_movements m
        JOIN suppliers s ON s.id = m.supplier_id
        WHERE m.deleted_at IS NULL
          AND m.type IN ('receipt', 'return_in')
          AND m.occurred_at >= ? AND m.occurred_at <= ?
        GROUP BY s.id
        ORDER BY value DESC
        ''',
        [from.toUtc().toIso8601String(), to.toUtc().toIso8601String()],
      );

  /// Items at or below their reorder level, for the low-stock report and the
  /// dashboard warning card.
  Future<List<Map<String, Object?>>> lowStock({String? storeId, int limit = 100}) {
    final args = <Object?>[];
    if (storeId != null) args.add(storeId);
    args.add(limit);
    return raw(
      '''
      SELECT
        i.id AS item_id,
        i.code AS item_code,
        i.name AS item_name,
        i.unit AS unit,
        i.reorder_level AS reorder_level,
        i.reorder_quantity AS reorder_quantity,
        c.name AS category_name,
        IFNULL(SUM(m.quantity * ${ItemDao.stockEffectSql}), 0) AS quantity
      FROM items i
      LEFT JOIN categories c ON c.id = i.category_id
      LEFT JOIN stock_movements m
        ON m.item_id = i.id AND m.deleted_at IS NULL
        ${storeId == null ? '' : 'AND m.store_id = ?'}
      WHERE i.deleted_at IS NULL AND i.is_active = 1 AND i.reorder_level > 0
      GROUP BY i.id
      HAVING quantity <= i.reorder_level
      ORDER BY (quantity - i.reorder_level) ASC
      LIMIT ?
      ''',
      args,
    );
  }

  /// Stock per category, for the stock distribution chart.
  Future<List<Map<String, Object?>>> valueByCategory() => raw(
        '''
        SELECT
          c.id   AS category_id,
          c.name AS category_name,
          COUNT(DISTINCT i.id) AS items,
          IFNULL(SUM(m.quantity * ${ItemDao.stockEffectSql} * m.unit_cost), 0) AS value
        FROM categories c
        LEFT JOIN items i ON i.category_id = c.id AND i.deleted_at IS NULL
        LEFT JOIN stock_movements m ON m.item_id = i.id AND m.deleted_at IS NULL
        WHERE c.deleted_at IS NULL
        GROUP BY c.id
        ORDER BY value DESC
        ''',
      );

  Future<int> countInPeriod({
    required DateTime from,
    required DateTime to,
    String? storeId,
  }) async {
    final rows = await raw(
      '''
      SELECT COUNT(*) AS total FROM stock_movements
      WHERE deleted_at IS NULL AND occurred_at >= ? AND occurred_at <= ?
        ${storeId == null ? '' : 'AND store_id = ?'}
      ''',
      [
        from.toUtc().toIso8601String(),
        to.toUtc().toIso8601String(),
        ?storeId,
      ],
    );
    return (rows.single['total'] as num?)?.toInt() ?? 0;
  }
}
