import 'package:uuid/uuid.dart';

import '../../../domain/enums.dart';
import '../../../domain/models/movement.dart';
import 'base_dao.dart';
import 'movement_dao.dart';

/// Physical stock counts.
///
/// A count starts by snapshotting the ledger for one store, then records what
/// was actually found. Completing it writes a signed adjustment movement for
/// every line that differs, so the ledger and the shelf agree again.
class StockTakeDao extends BaseDao<StockTake> {
  StockTakeDao(
    super.db,
    super.outbox, {
    StockTakeLineDao? lineDao,
    MovementDao? movementDao,
    Uuid? uuid,
  })  : lines = lineDao ?? StockTakeLineDao(db, outbox),
        movements = movementDao ?? MovementDao(db, outbox),
        _uuid = uuid ?? const Uuid(),
        super(table: 'stock_takes', syncPriority: 4);

  final StockTakeLineDao lines;
  final MovementDao movements;
  final Uuid _uuid;

  @override
  StockTake fromMap(Map<String, Object?> map) => StockTake.fromMap(map);

  @override
  Map<String, Object?> toMap(StockTake entity) => entity.toMap();

  Future<void> saveWithLines(StockTake stockTake) async {
    final handle = await db.database;
    await handle.transaction((txn) async {
      await save(stockTake, executor: txn);
      for (final line in stockTake.lines) {
        await lines.save(line, executor: txn);
      }
    });
  }

  Future<StockTake?> withLines(String id) async {
    final header = await findById(id);
    if (header == null) return null;
    return header.copyWith(lines: await lines.forStockTake(id));
  }

  Future<List<Map<String, Object?>>> listDetailed({
    String? storeId,
    StockTakeStatus? status,
    int limit = 100,
  }) {
    final clauses = <String>['t.deleted_at IS NULL'];
    final args = <Object?>[];
    if (storeId != null) {
      clauses.add('t.store_id = ?');
      args.add(storeId);
    }
    if (status != null) {
      clauses.add('t.status = ?');
      args.add(status.storageKey);
    }
    args.add(limit);

    return raw(
      '''
      SELECT
        t.*,
        s.name AS store_name,
        u.full_name AS user_name,
        (SELECT COUNT(*) FROM stock_take_lines l
           WHERE l.stock_take_id = t.id AND l.deleted_at IS NULL) AS line_count,
        (SELECT IFNULL(SUM(l.counted_quantity - l.system_quantity), 0)
           FROM stock_take_lines l
           WHERE l.stock_take_id = t.id AND l.deleted_at IS NULL) AS variance
      FROM stock_takes t
      LEFT JOIN stores s ON s.id = t.store_id
      LEFT JOIN users u ON u.id = t.created_by
      WHERE ${clauses.join(' AND ')}
      ORDER BY t.taken_at DESC
      LIMIT ?
      ''',
      args,
    );
  }

  /// Opens a new count sheet for [storeId], pre-filled with the ledger values.
  Future<StockTake> start({
    required String storeId,
    required String createdBy,
    String note = '',
  }) async {
    final now = DateTime.now().toUtc();
    final id = _uuid.v4();
    final code = await nextCode();

    final snapshots = await raw(
      '''
      SELECT
        i.id AS item_id,
        IFNULL(SUM(m.quantity * (
          CASE
            WHEN m.type IN ('receipt', 'return_in') THEN 1
            WHEN m.type IN ('issue', 'disposal', 'transfer') THEN -1
            WHEN m.type = 'adjustment' THEN 1
            ELSE 0
          END
        )), 0) AS quantity
      FROM items i
      LEFT JOIN stock_movements m
        ON m.item_id = i.id AND m.store_id = ? AND m.deleted_at IS NULL
      WHERE i.deleted_at IS NULL AND i.is_active = 1
      GROUP BY i.id
      ORDER BY i.name ASC
      ''',
      [storeId],
    );

    final stockTake = StockTake(
      id: id,
      code: code,
      storeId: storeId,
      takenAt: now,
      createdBy: createdBy,
      status: StockTakeStatus.counting,
      note: note,
      createdAt: now,
      updatedAt: now,
      lines: [
        for (final row in snapshots)
          StockTakeLine(
            id: _uuid.v4(),
            stockTakeId: id,
            itemId: row['item_id']! as String,
            systemQuantity: (row['quantity'] as num?)?.toInt() ?? 0,
            // Seeded equal to the ledger so an untouched line means "no
            // variance" rather than "everything missing".
            countedQuantity: (row['quantity'] as num?)?.toInt() ?? 0,
            createdAt: now,
            updatedAt: now,
          ),
      ],
    );

    await saveWithLines(stockTake);
    return stockTake;
  }

  /// Records what was physically counted on one line.
  Future<void> setCounted(String lineId, int counted) async {
    final line = await lines.findById(lineId);
    if (line == null) return;
    await lines.save(StockTakeLine(
      id: line.id,
      stockTakeId: line.stockTakeId,
      itemId: line.itemId,
      systemQuantity: line.systemQuantity,
      countedQuantity: counted,
      note: line.note,
      createdAt: line.createdAt,
      updatedAt: DateTime.now().toUtc(),
      syncState: line.syncState,
      remoteId: line.remoteId,
    ));
  }

  /// Closes the count, writing one adjustment movement per non-zero variance.
  ///
  /// Returns the movements created so the caller can report them.
  Future<List<StockMovement>> complete(
    String id, {
    required String completedBy,
  }) async {
    final stockTake = await withLines(id);
    if (stockTake == null) {
      throw StateError('Stock take $id does not exist');
    }
    if (stockTake.status.isFinal) {
      throw StateError(
        'Stock take ${stockTake.code} is already ${stockTake.status.label}',
      );
    }

    final now = DateTime.now().toUtc();
    final created = <StockMovement>[];

    final handle = await db.database;
    await handle.transaction((txn) async {
      for (final line in stockTake.lines) {
        if (line.variance == 0) continue;
        final movement = StockMovement(
          id: _uuid.v4(),
          type: MovementType.adjustment,
          itemId: line.itemId,
          storeId: stockTake.storeId,
          quantity: line.variance,
          occurredAt: now,
          reference: stockTake.code,
          note: 'Stock take variance',
          createdBy: completedBy,
          // The counter and the approver are the same person here; a separate
          // approval step is only required for disposals.
          approvedBy: completedBy,
          approvedAt: now,
          createdAt: now,
          updatedAt: now,
        );
        await movements.save(movement, executor: txn);
        created.add(movement);
      }

      await save(
        stockTake.copyWith(
          status: StockTakeStatus.completed,
          completedAt: now,
          completedBy: completedBy,
          updatedAt: now,
        ),
        executor: txn,
      );
    });

    return created;
  }

  /// `STK-<year>-<nnn>`, restarting each January.
  Future<String> nextCode() async {
    final prefix = 'STK-${DateTime.now().year}-';
    final result = await raw(
      'SELECT code FROM stock_takes WHERE code LIKE ? ORDER BY code DESC LIMIT 1',
      ['$prefix%'],
    );
    var next = 1;
    if (result.isNotEmpty) {
      final digits = (result.single['code'] as String).split('-').last;
      next = (int.tryParse(digits) ?? 0) + 1;
    }
    return '$prefix${next.toString().padLeft(3, '0')}';
  }
}

/// Individual counted lines.
class StockTakeLineDao extends BaseDao<StockTakeLine> {
  StockTakeLineDao(super.db, super.outbox)
      : super(table: 'stock_take_lines', syncPriority: 4);

  @override
  StockTakeLine fromMap(Map<String, Object?> map) => StockTakeLine.fromMap(map);

  @override
  Map<String, Object?> toMap(StockTakeLine entity) => entity.toMap();

  Future<List<StockTakeLine>> forStockTake(String stockTakeId) => findAll(
        where: 'stock_take_id = ?',
        whereArgs: [stockTakeId],
        orderBy: 'created_at ASC',
      );

  /// Lines whose counted quantity differs from the ledger, largest first.
  Future<List<Map<String, Object?>>> variances(String stockTakeId) => raw(
        '''
        SELECT l.*, i.name AS item_name, i.code AS item_code,
               (l.counted_quantity - l.system_quantity) AS variance
        FROM stock_take_lines l
        LEFT JOIN items i ON i.id = l.item_id
        WHERE l.stock_take_id = ? AND l.deleted_at IS NULL
          AND l.counted_quantity <> l.system_quantity
        ORDER BY ABS(l.counted_quantity - l.system_quantity) DESC
        ''',
        [stockTakeId],
      );
}
