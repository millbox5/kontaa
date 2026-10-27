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
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/data/local/local_database.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/licence.dart';
import 'package:kontaa/features/shell/app_shell.dart';
import 'package:kontaa/features/shell/destinations.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';
import 'package:kontaa/main.dart';
import 'package:kontaa/services/licence/licence_providers.dart';
import 'package:path/path.dart' as p;
import 'package:shimmer/shimmer.dart';

import '../support/demo_school.dart';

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
      await seedDemoSchool(data);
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
