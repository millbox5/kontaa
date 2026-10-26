// Renders every screen of the real app, with a realistic school's data, to
// PNG files for marketing (the promo video, the website, the store listing).
//
//   CAPTURE_SCREENSHOTS=1 flutter test test/screenshots --update-goldens
//
// The PNGs land in test/screenshots/goldens/. Skipped unless asked, so CI
// never compares against them.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/security/password_hasher.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/data/local/local_database.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/department.dart';
import 'package:kontaa/domain/models/inventory.dart';
import 'package:kontaa/domain/models/licence.dart';
import 'package:kontaa/domain/models/movement.dart';
import 'package:kontaa/domain/models/supplier.dart';
import 'package:kontaa/features/inventory/default_categories.dart';
import 'package:kontaa/features/shell/app_shell.dart';
import 'package:kontaa/features/shell/destinations.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';
import 'package:kontaa/main.dart';
import 'package:kontaa/services/licence/licence_providers.dart';
import 'package:kontaa/services/requisitions/requisition_service.dart';
import 'package:path/path.dart' as p;
import 'package:shimmer/shimmer.dart';

const _size = Size(1600, 1000);

final _activeLicence = LicenceState(
  status: LicenseStatus.active,
  daysRemaining: 312,
  graceDaysUsed: 0,
  graceDaysRemaining: 14,
  payload: LicencePayload(
    licenceId: 'KON-7A21C0D9E4',
    schoolCode: 'GSK',
    schoolName: 'Groupe Scolaire Kigali',
    plan: LicencePlan.standard,
    seats: 3,
    issuedAt: DateTime.utc(2026, 9, 1),
    expiresAt: DateTime.utc(2027, 9, 1),
    durationLabel: '12 months',
    issuedTo: 'Alice Mukamana',
  ),
);
final _boundary = GlobalKey();
final _enabled = Platform.environment['CAPTURE_SCREENSHOTS'] == '1';

Future<void> _loadFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final file in files) {
    loader.addFont(
      File(file).readAsBytes().then((b) => ByteData.sublistView(b)),
    );
  }
  await loader.load();
}

Future<void> _loadFonts() async {
  await _loadFont('Gilroy', [
    'fonts/Gilroy-Light.otf',
    'fonts/Gilroy-ExtraBold.otf',
  ]);
  final lucide =
      Directory(
        p.join(Platform.environment['HOME']!, '.pub-cache/hosted/pub.dev'),
      ).listSync().whereType<Directory>().where(
        (d) => p.basename(d.path).startsWith('lucide_flutter-'),
      );
  await _loadFont('packages/lucide_flutter/LucideIcons', [
    p.join(lucide.last.path, 'assets/lucide.ttf'),
  ]);
  final flutterRoot = File(
    Platform.resolvedExecutable,
  ).parent.parent.parent.parent.parent.parent.path;
  final material = File(
    p.join(
      flutterRoot,
      'bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ),
  );
  if (material.existsSync()) {
    await _loadFont('MaterialIcons', [material.path]);
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 160; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump(const Duration(milliseconds: 40));
    final busy =
        find.byType(SplashScreen).evaluate().isNotEmpty ||
        find.byType(CircularProgressIndicator).evaluate().isNotEmpty ||
        find.byType(LinearProgressIndicator).evaluate().isNotEmpty ||
        find.byType(Shimmer).evaluate().isNotEmpty;
    if (!busy && i >= 10) break;
  }
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> _shot(WidgetTester tester, String name) async {
  await _settle(tester);
  await expectLater(
    find.byKey(_boundary),
    matchesGoldenFile('goldens/$name.png'),
  );
}

/// A believable Rwandan school: staff, departments with approvers, stocked
/// items, a month of movements and requests at every stage.
Future<void> _seed(AppData data) async {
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

void main() {
  testWidgets('capture marketing screenshots', (tester) async {
    tester.view.physicalSize = _size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(_loadFonts);

    late AppData data;
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('kontaa-shots');
      data = AppData(LocalDatabase.atPath(p.join(dir.path, 'rssms.db')));
      await data.db.open();
    });

    await tester.pumpWidget(
      RepaintBoundary(
        key: _boundary,
        child: RssmsApp(
          config: const AppConfig(environment: Environment.production),
          bootstrap: () async => null,
          overrides: [
            appDataProvider.overrideWith((ref) async => data),
            // A school with an active licence, as customers see it.
            licenceStateProvider.overrideWith((ref) async => _activeLicence),
          ],
        ),
      ),
    );
    await _shot(tester, '01-setup');

    // Create the school's administrator, as on a real first run.
    await tester.tap(find.text('Use a local username and password instead'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'School name'),
      'Groupe Scolaire Kigali',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Administrator full name'),
      'Alice Mukamana',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Choose a username'),
      'alice',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Password'),
      'correct horse battery',
    );
    await tester.ensureVisible(find.text('Create account'));
    await tester.tap(find.text('Create account'));
    await _settle(tester);

    await tester.runAsync(() async {
      await _seed(data);
      // A school that syncs: nothing waiting in the outbox.
      final db = await data.db.database;
      await db.delete('sync_queue');
    });
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppShell)),
    );

    final order = [
      (ShellDestination.dashboard, '02-dashboard'),
      (ShellDestination.inventory, '03-inventory'),
      (ShellDestination.movements, '04-stock-movements'),
      (ShellDestination.requisitions, '05-requisitions'),
      (ShellDestination.reports, '06-reports'),
      (ShellDestination.suppliers, '07-suppliers'),
      (ShellDestination.users, '08-users'),
      (ShellDestination.licence, '09-licence'),
      (ShellDestination.settings, '10-settings'),
    ];
    for (final (destination, name) in order) {
      container.read(shellDestinationProvider.notifier).state = destination;
      container.read(dataVersionProvider.notifier).state++;
      await _shot(tester, name);
    }

    // The requisitions board on "All", then one request's approval chain.
    container.read(shellDestinationProvider.notifier).state =
        ShellDestination.requisitions;
    await _settle(tester);
    final all = find.textContaining('All');
    if (all.evaluate().isNotEmpty) {
      await tester.tap(all.first);
      await _shot(tester, '11-requisitions-all');
    }
    final card = find.textContaining('S4 chemistry practical');
    if (card.evaluate().isEmpty) {
      final chip = find.textContaining('REQ-');
      if (chip.evaluate().isNotEmpty) await tester.tap(chip.first);
    } else {
      await tester.tap(card.first);
    }
    await _shot(tester, '12-requisition-approvals');
  }, skip: !_enabled);
}
