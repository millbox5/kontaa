import '../../../domain/models/supplier.dart';
import 'base_dao.dart';

/// Suppliers the school buys from.
class SupplierDao extends BaseDao<Supplier> {
  SupplierDao(super.db, super.outbox)
    : super(table: 'suppliers', syncPriority: 1);

  @override
  Supplier fromMap(Map<String, Object?> map) => Supplier.fromMap(map);

  @override
  Map<String, Object?> toMap(Supplier entity) => entity.toMap();

  Future<List<Supplier>> active() =>
      findAll(where: 'is_active = 1', orderBy: 'name ASC');

  Future<Supplier?> findByTin(String tin) => findOneBy('tin', tin);

  Future<List<Supplier>> search(String term, {int limit = 50}) {
    final pattern = '%${term.trim()}%';
    return findAll(
      where:
          'name LIKE ? OR code LIKE ? OR IFNULL(tin, \'\') LIKE ? '
          'OR contact_person LIKE ?',
      whereArgs: [pattern, pattern, pattern, pattern],
      orderBy: 'name ASC',
      limit: limit,
    );
  }

  /// Suppliers ranked by how much the school has bought from them.
  Future<List<Map<String, Object?>>> withPurchaseTotals() => raw('''
        SELECT
          s.*,
          COUNT(m.id) AS receipt_count,
          IFNULL(SUM(m.quantity * m.unit_cost), 0) AS total_value,
          MAX(m.occurred_at) AS last_receipt_at
        FROM suppliers s
        LEFT JOIN stock_movements m
          ON m.supplier_id = s.id AND m.deleted_at IS NULL
        WHERE s.deleted_at IS NULL
        GROUP BY s.id
        ORDER BY total_value DESC, s.name ASC
      ''');

  /// Next free supplier code, e.g. `SUP-007`.
  Future<String> nextCode() async {
    final result = await raw(
      "SELECT code FROM suppliers WHERE code LIKE 'SUP-%' ORDER BY code DESC LIMIT 1",
    );
    var next = 1;
    if (result.isNotEmpty) {
      final digits = (result.single['code'] as String).split('-').last;
      next = (int.tryParse(digits) ?? 0) + 1;
    }
    return 'SUP-${next.toString().padLeft(3, '0')}';
  }
}
