import '../../../domain/models/inventory.dart';
import 'base_dao.dart';

/// Item categories.
class CategoryDao extends BaseDao<Category> {
  CategoryDao(super.db, super.outbox) : super(table: 'categories', syncPriority: 0);

  @override
  Category fromMap(Map<String, Object?> map) => Category.fromMap(map);

  @override
  Map<String, Object?> toMap(Category entity) => entity.toMap();

  Future<Category?> findByCode(String code) => findOneBy('code', code);

  Future<List<Category>> active() =>
      findAll(where: 'is_active = 1', orderBy: 'name ASC');

  /// Categories with how many live items each holds, for the category list.
  Future<List<Map<String, Object?>>> withItemCounts() => raw('''
        SELECT c.*, COUNT(i.id) AS item_count
        FROM categories c
        LEFT JOIN items i ON i.category_id = c.id AND i.deleted_at IS NULL
        WHERE c.deleted_at IS NULL
        GROUP BY c.id
        ORDER BY c.name ASC
      ''');

  /// Next free category code, e.g. `CAT-004`.
  Future<String> nextCode() async {
    final result = await raw(
      "SELECT code FROM categories WHERE code LIKE 'CAT-%' ORDER BY code DESC LIMIT 1",
    );
    return _nextSequentialCode(
      result.isEmpty ? null : result.single['code'] as String?,
      'CAT',
    );
  }
}

/// Stock items.
class ItemDao extends BaseDao<Item> {
  ItemDao(super.db, super.outbox) : super(table: 'items', syncPriority: 0);

  @override
  Item fromMap(Map<String, Object?> map) => Item.fromMap(map);

  @override
  Map<String, Object?> toMap(Item entity) => entity.toMap();

  Future<Item?> findByCode(String code) => findOneBy('code', code);

  Future<Item?> findByBarcode(String barcode) => findOneBy('barcode', barcode);

  Future<List<Item>> active() =>
      findAll(where: 'is_active = 1', orderBy: 'name ASC');

  Future<List<Item>> byCategory(String categoryId) => findAll(
        where: 'category_id = ?',
        whereArgs: [categoryId],
        orderBy: 'name ASC',
      );

  /// Free-text search over name, code and barcode.
  Future<List<Item>> search(String term, {int limit = 50}) {
    final pattern = '%${term.trim()}%';
    return findAll(
      where: 'name LIKE ? OR code LIKE ? OR IFNULL(barcode, \'\') LIKE ?',
      whereArgs: [pattern, pattern, pattern],
      orderBy: 'name ASC',
      limit: limit,
    );
  }

  /// Items joined with their category and current quantity in one store.
  ///
  /// This is the query behind the stock register, so it also returns items with
  /// no movements yet (quantity 0) rather than hiding them. The store filter is
  /// part of the *join* rather than the `WHERE`: filtering a LEFT JOINed column
  /// in the `WHERE` clause would silently discard every item with no movements.
  Future<List<StockLevel>> stockLevels({
    String? storeId,
    String? search,
    bool lowStockOnly = false,
    bool includeInactive = false,
  }) async {
    final joinClauses = <String>['m.item_id = i.id', 'm.deleted_at IS NULL'];
    final whereClauses = <String>['i.deleted_at IS NULL'];
    final args = <Object?>[];

    if (!includeInactive) whereClauses.add('i.is_active = 1');
    if (storeId != null) {
      joinClauses.add('m.store_id = ?');
      args.add(storeId);
    }
    if (search != null && search.trim().isNotEmpty) {
      whereClauses.add('(i.name LIKE ? OR i.code LIKE ?)');
      final pattern = '%${search.trim()}%';
      args
        ..add(pattern)
        ..add(pattern);
    }

    // An aggregate cannot appear in WHERE, so the low-stock test is a HAVING.
    // A reorder level of zero means "not tracked", so it is never flagged.
    final havingClause = lowStockOnly
        ? 'HAVING i.reorder_level > 0 '
            'AND IFNULL(SUM(m.quantity * $stockEffectSql), 0) <= i.reorder_level'
        : '';

    final rows = await raw('''
      SELECT
        i.id                AS item_id,
        IFNULL(m.store_id, '') AS store_id,
        i.code              AS item_code,
        i.name              AS item_name,
        i.category_id       AS category_id,
        IFNULL(c.name, '')  AS category_name,
        IFNULL(i.supplier_id, '') AS supplier_id,
        IFNULL(sp.name, '') AS supplier_name,
        i.unit              AS unit,
        i.reorder_level     AS reorder_level,
        IFNULL(s.name, '')  AS store_name,
        IFNULL(SUM(m.quantity * $stockEffectSql), 0) AS quantity,
        IFNULL(SUM(m.quantity * $stockEffectSql * m.unit_cost), 0) AS value,
        MAX(m.occurred_at)  AS last_movement_at
      FROM items i
      LEFT JOIN categories c ON c.id = i.category_id
      LEFT JOIN suppliers sp ON sp.id = i.supplier_id
      LEFT JOIN stock_movements m ON ${joinClauses.join(' AND ')}
      LEFT JOIN stores s ON s.id = m.store_id
      WHERE ${whereClauses.join(' AND ')}
      GROUP BY i.id, m.store_id
      $havingClause
      ORDER BY i.name ASC
    ''', args);

    return rows.map(StockLevel.fromMap).toList();
  }

  /// SQL fragment translating a movement type into its effect on stock.
  static const String stockEffectSql = '''
    CASE
      WHEN type IN ('receipt', 'return_in') THEN 1
      WHEN type IN ('issue', 'disposal', 'transfer') THEN -1
      WHEN type = 'adjustment' THEN 1
      ELSE 0
    END
  ''';

  /// Next free item code, e.g. `ITM-0042`.
  Future<String> nextCode() async {
    final result = await raw(
      "SELECT code FROM items WHERE code LIKE 'ITM-%' ORDER BY code DESC LIMIT 1",
    );
    return _nextSequentialCode(
      result.isEmpty ? null : result.single['code'] as String?,
      'ITM',
      pad: 4,
    );
  }
}

/// Stores (physical stock locations).
class StoreDao extends BaseDao<Store> {
  StoreDao(super.db, super.outbox) : super(table: 'stores', syncPriority: 0);

  @override
  Store fromMap(Map<String, Object?> map) => Store.fromMap(map);

  @override
  Map<String, Object?> toMap(Store entity) => entity.toMap();

  Future<Store?> findByCode(String code) => findOneBy('code', code);

  Future<List<Store>> ordered() => findAll(orderBy: 'is_default DESC, name ASC');

  /// The store new movements default to.
  Future<Store?> defaultStore() async {
    final preferred = await findOneBy('is_default', 1);
    if (preferred != null) return preferred;
    final all = await ordered();
    return all.isEmpty ? null : all.first;
  }

  /// Makes [storeId] the default and clears the flag everywhere else.
  Future<void> setDefault(String storeId) async {
    final handle = await db.database;
    await handle.transaction((txn) async {
      await txn.update('stores', {'is_default': 0});
      await txn.update(
        'stores',
        {'is_default': 1},
        where: 'id = ?',
        whereArgs: [storeId],
      );
    });
  }
}

/// Shared `PREFIX-nnn` generator.
String _nextSequentialCode(String? lastCode, String prefix, {int pad = 3}) {
  var next = 1;
  if (lastCode != null) {
    final digits = lastCode.split('-').last;
    next = (int.tryParse(digits) ?? 0) + 1;
  }
  return '$prefix-${next.toString().padLeft(pad, '0')}';
}
