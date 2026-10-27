/// The demo school used for screenshots and the tutorial video.
///
/// Expects the first administrator ("alice") to exist already, as after the
/// first-run screen.
library;

import 'package:kontaa/core/security/password_hasher.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/department.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/domain/models/movement.dart';
import 'package:kontaa/domain/models/supplier.dart';
import 'package:kontaa/features/inventory/default_categories.dart';
import 'package:kontaa/services/requisitions/requisition_service.dart';

/// A believable Rwandan school: staff, departments with approvers, stocked
/// items, a month of movements and requests at every stage.
Future<void> seedDemoSchool(AppData data) async {
  final now = DateTime.now().toUtc();
  final hash = PasswordHasher.hash('demo-password-1');
  final admin = (await data.users.findByUsername('alice'))!;
  Future<String> staff(
    String user,
    String name,
    UserRoleCode role,
    String dept,
  ) async => (await data.users.createUser(
    username: user,
    fullName: name,
    roleId: 'role_${role.storageKey}',
    passwordHash: hash,
    passwordSalt: '',
    department: dept,
    email: '$user@gskigali.rw',
  )).id;
  final jean = await staff(
    'jean',
    'Jean Habimana',
    UserRoleCode.departmentHead,
    'Science',
  );
  final grace = await staff(
    'grace',
    'Grace Uwase',
    UserRoleCode.departmentHead,
    'Science',
  );
  final eric = await staff(
    'eric',
    'Eric Niyonzima',
    UserRoleCode.storekeeper,
    'Store',
  );
  final diane = await staff(
    'diane',
    'Diane Ingabire',
    UserRoleCode.normalStaff,
    'Languages',
  );
  final cook = await staff(
    'claude',
    'Claude Mugisha',
    UserRoleCode.departmentHead,
    'Kitchen',
  );

  final categories = <String, String>{};
  for (final (i, c) in defaultCategories.take(8).indexed) {
    final id = 'cat_$i';
    categories[c.name] = id;
    await data.categories.save(
      Category(
        id: id,
        code: 'CAT-${(i + 1).toString().padLeft(3, '0')}',
        name: c.name,
        description: c.description,
        iconName: c.iconName,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  for (final (id, code, name, approvers) in [
    ('dep_sci', 'DEP-001', 'Science', [jean, grace]),
    ('dep_kit', 'DEP-002', 'Kitchen', [cook]),
    ('dep_lang', 'DEP-003', 'Languages', [admin.id]),
  ]) {
    await data.departments.save(
      Department(
        id: id,
        code: code,
        name: name,
        createdAt: now,
        updatedAt: now,
      ),
    );
    await data.departments.setApprovers(id, approvers, assignedBy: admin.id);
  }

  for (final (id, name) in [
    ('sup_1', 'Kigali Office Supplies Ltd'),
    ('sup_2', 'Rwanda Lab Equipment'),
    ('sup_3', 'Isoko Foods'),
  ]) {
    await data.suppliers.save(
      Supplier(
        id: id,
        name: name,
        code: id.toUpperCase(),
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  final store = await data.ensureDefaultStore();
  final items = [
    (
      'Exercise books (96 pages)',
      'Stationery',
      'dep_lang',
      'sup_1',
      ItemUnit.piece,
      450.0,
      200,
      1800,
      1310,
    ),
    (
      'Blue ballpoint pens',
      'Stationery',
      'dep_lang',
      'sup_1',
      ItemUnit.box,
      3500.0,
      20,
      60,
      41,
    ),
    (
      'Whiteboard markers',
      'Teaching Aids',
      'dep_lang',
      'sup_1',
      ItemUnit.box,
      6000.0,
      10,
      30,
      26,
    ),
    (
      'Glass beakers 250 ml',
      'Science Lab',
      'dep_sci',
      'sup_2',
      ItemUnit.piece,
      2500.0,
      30,
      120,
      96,
    ),
    (
      'Hydrochloric acid 1 L',
      'Science Lab',
      'dep_sci',
      'sup_2',
      ItemUnit.litre,
      9000.0,
      5,
      12,
      9,
    ),
    (
      'Microscope slides',
      'Science Lab',
      'dep_sci',
      'sup_2',
      ItemUnit.box,
      4000.0,
      8,
      20,
      14,
    ),
    (
      'Rice',
      'Food & Kitchen',
      'dep_kit',
      'sup_3',
      ItemUnit.kilogram,
      1200.0,
      300,
      2500,
      2120,
    ),
    (
      'Beans',
      'Food & Kitchen',
      'dep_kit',
      'sup_3',
      ItemUnit.kilogram,
      900.0,
      250,
      1500,
      1390,
    ),
    (
      'Cooking oil 20 L',
      'Food & Kitchen',
      'dep_kit',
      'sup_3',
      ItemUnit.piece,
      42000.0,
      4,
      10,
      8,
    ),
    (
      'Bar soap',
      'Cleaning & Hygiene',
      null,
      'sup_1',
      ItemUnit.piece,
      600.0,
      100,
      400,
      330,
    ),
    (
      'Footballs',
      'Sports & Games',
      null,
      'sup_1',
      ItemUnit.piece,
      15000.0,
      3,
      8,
      3,
    ),
    (
      'Chalk (white)',
      'Stationery',
      'dep_lang',
      'sup_1',
      ItemUnit.box,
      2000.0,
      15,
      40,
      31,
    ),
  ];
  for (final (i, it) in items.indexed) {
    final (name, cat, dept, supplier, unit, cost, reorder, received, issued) =
        it;
    final id = 'item_$i';
    await data.items.save(
      Item(
        id: id,
        code: 'ITM-${(i + 1).toString().padLeft(4, '0')}',
        name: name,
        categoryId: categories[cat] ?? categories.values.first,
        departmentId: dept,
        supplierId: supplier,
        unit: unit,
        unitCost: cost,
        reorderLevel: reorder,
        reorderQuantity: reorder * 2,
        createdAt: now,
        updatedAt: now,
      ),
    );
    Future<void> move(
      MovementType type,
      int qty,
      int daysAgo,
      String by,
    ) async {
      final at = now.subtract(Duration(days: daysAgo, hours: i));
      await data.movements.save(
        StockMovement(
          id: data.newId(),
          type: type,
          itemId: id,
          storeId: store.id,
          quantity: qty,
          unitCost: cost,
          occurredAt: at,
          createdBy: by,
          reference: 'MV-${100200 + i * 7 + daysAgo}',
          supplierId: type == MovementType.receipt ? supplier : null,
          createdAt: at,
          updatedAt: at,
        ),
      );
    }

    await move(MovementType.receipt, (received * 0.7).round(), 28, eric);
    await move(
      MovementType.receipt,
      received - (received * 0.7).round(),
      12,
      eric,
    );
    var left = issued;
    for (final day in [24, 19, 15, 9, 5, 2, 1, 0]) {
      final take = (issued / 8).ceil().clamp(0, left);
      if (take > 0) await move(MovementType.issue, take, day, eric);
      left -= take;
    }
  }

  final service = RequisitionService(data);
  Future<void> raise(
    String who,
    String itemId,
    int qty,
    String purpose,
  ) async => service.raise(
    requesterId: who,
    lines: [RequestedLine(itemId: itemId, quantity: qty)],
    purpose: purpose,
  );
  await raise(diane, 'item_0', 120, 'S2 English classes, term 1');
  await raise(diane, 'item_3', 24, 'S4 chemistry practical');
  await raise(diane, 'item_6', 300, 'Week 7 lunches');
  await raise(diane, 'item_4', 2, 'S6 titration lab');
  final reqs = await data.requisitions.board();
  String idOf(String purpose) =>
      reqs.firstWhere((r) => r['purpose'] == purpose)['id'].toString();
  await service.decide(
    requisitionId: idOf('S4 chemistry practical'),
    userId: jean,
    decision: ApprovalDecision.approved,
    canOverride: false,
    canApproveLegacy: false,
  );
  final lunch = idOf('Week 7 lunches');
  await service.decide(
    requisitionId: lunch,
    userId: cook,
    decision: ApprovalDecision.approved,
    canOverride: false,
    canApproveLegacy: false,
  );
  final english = idOf('S2 English classes, term 1');
  await service.decide(
    requisitionId: english,
    userId: admin.id,
    decision: ApprovalDecision.approved,
    canOverride: true,
    canApproveLegacy: true,
  );
  final ready = (await data.requisitions.withLines(english))!;
  await service.issue(
    requisitionId: english,
    quantities: {ready.lines.single.id: 120},
    userId: eric,
  );
  await service.scanNotifications(admin.id, {'requisitions.fulfil'});
}
