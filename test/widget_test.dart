import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:kontaa/core/config/constants.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/data/local/local_database.dart';
import 'package:kontaa/core/theme/app_theme.dart';
import 'package:kontaa/data/local/sync_target.dart';
import 'package:kontaa/data/remote/sync_api.dart';
import 'package:kontaa/domain/models/sync.dart';
import 'package:kontaa/services/sync/sync_engine.dart';
import 'package:kontaa/features/audit/audit_screen.dart';
import 'package:kontaa/features/dashboard/dashboard_screen.dart';
import 'package:kontaa/features/documents/document_templates_screen.dart';
import 'package:kontaa/features/files/files_screen.dart';
import 'package:kontaa/features/inventory/inventory_screen.dart';
import 'package:kontaa/features/licence/licence_screen.dart';
import 'package:kontaa/features/movements/movements_screen.dart';
import 'package:kontaa/features/reports/reports_screen.dart';
import 'package:kontaa/features/requisitions/requisitions_screen.dart';
import 'package:kontaa/features/settings/settings_screen.dart';
import 'package:kontaa/features/shell/app_shell.dart';
import 'package:kontaa/features/shell/destinations.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/suppliers/suppliers_screen.dart';
import 'package:kontaa/features/sync/sync_health_screen.dart';
import 'package:kontaa/features/users/users_screen.dart';
import 'package:kontaa/main.dart';
import 'package:shimmer/shimmer.dart';

/// Configure the test screen size to be large enough for the sign-in form.
void _configureTestScreen() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  binding.window.physicalSizeTestValue = const Size(1000, 800);
  binding.window.devicePixelRatioTestValue = 1.0;
}

/// A fresh installation: a database file of its own, so tests never touch the
/// real one and never share state with each other.
///
/// Opening the database is real I/O, so it has to happen inside [runAsync] —
/// otherwise the fake-async zone never lets the future complete.
Future<AppData> _freshInstallation(WidgetTester tester) async {
  late AppData data;
  await tester.runAsync(() async {
    final directory = await Directory.systemTemp.createTemp('rssms-test');
    addTearDown(() {
      try {
        directory.deleteSync(recursive: true);
      } catch (_) {
        // A leftover temp directory must never fail a test.
      }
    });
    data = AppData(LocalDatabase.atPath(p.join(directory.path, 'rssms.db')));
    await data.db.open();
  });
  return data;
}

/// A transport that never touches the network, so the Sync health screen can
/// be built in a widget test without leaving timers behind.
class _OfflineTransport implements SyncTransport {
  @override
  Future<ServerHealth> health() async =>
      const ServerHealth.unreachable('No connection in this test.');

  @override
  Future<List<PushResult>> push({
    required String installId,
    String machineId = '',
    String deviceLabel = '',
    String schoolCode = '',
    required List<SyncQueueItem> items,
  }) async => const [];

  @override
  Future<PullPage> pull({
    required String installId,
    String machineId = '',
    String deviceLabel = '',
    String schoolCode = '',
    String? since,
    List<String>? entities,
    int limit = 500,
  }) async => const PullPage.empty();

  @override
  String describeServer() => 'offline-test';
}

/// The screen each sidebar entry opens.
Widget _screenFor(ShellDestination destination) => switch (destination) {
  ShellDestination.dashboard => const DashboardScreen(),
  ShellDestination.inventory => const InventoryScreen(),
  ShellDestination.movements => const MovementsScreen(),
  ShellDestination.suppliers => const SuppliersScreen(),
  ShellDestination.requisitions => const RequisitionsScreen(),
  ShellDestination.documentTemplates => const DocumentTemplatesScreen(),
  ShellDestination.reports => const ReportsScreen(),
  ShellDestination.files => const FilesScreen(),
  ShellDestination.users => const UsersScreen(),
  ShellDestination.licence => const LicenceScreen(),
  ShellDestination.settings => const SettingsScreen(),
  ShellDestination.audit => const AuditScreen(),
  ShellDestination.sync => const SyncHealthScreen(),
};

/// Fills the first-run form and signs in with a local password.
///
/// Shared by the flow tests so they cannot drift apart.
Future<void> _signUpLocally(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 100));
  await tester.ensureVisible(
    find.text('Use a local username and password instead'),
  );
  await tester.tap(find.text('Use a local username and password instead'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));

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
  await tester.pump();
  await tester.tap(find.text('Create account'));
  await _settle(tester);
}

/// Lets real (non-fake) work finish and then renders it.
///
/// Widget tests run inside a fake-async zone, so the database's own futures
/// only complete inside [WidgetTester.runAsync]; pumping afterwards is what
/// puts the result on screen.
Future<void> _settle(WidgetTester tester) async {
  // Real work (sqlite, and a 20k-iteration password hash on sign-up) runs on
  // the real event loop, so give it room: keep pumping until the app is past
  // the splash and no spinner is left, with a generous cap for slow machines.
  for (var i = 0; i < 120; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();

    final settled =
        find.byType(SplashScreen).evaluate().isEmpty &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        find.byType(Shimmer).evaluate().isEmpty;
    if (settled && i >= 6) break;
  }
  await tester.pump();
}

/// The real sync engine, wired to an offline transport.
SyncEngine _testEngine(AppData data) => SyncEngine(
  outbox: data.outbox,
  syncDao: data.sync,
  school: data.school,
  targets: SyncTargetRegistry.fromDaos(
    categories: data.categories,
    stores: data.stores,
    items: data.items,
    suppliers: data.suppliers,
    movements: data.movements,
    requisitions: data.requisitions,
    stockTakes: data.stockTakes,
    roles: data.roles,
    users: data.users,
    departments: data.departments,
  ),
  transport: _OfflineTransport(),
);

void main() {
  _configureTestScreen();

  // `rootBundle` caches load futures process-wide, and a future started inside
  // one test's fake-async zone never resumes in the next one's. Dropping the
  // cache keeps the licence public key loading fresh per test.
  setUp(() => rootBundle.clear());

  testWidgets('a fresh installation asks for the first administrator', (
    tester,
  ) async {
    final data = await _freshInstallation(tester);

    await tester.pumpWidget(
      RssmsApp(
        config: const AppConfig(environment: Environment.production),
        bootstrap: () async => null,
        overrides: [appDataProvider.overrideWith((ref) async => data)],
      ),
    );

    await _settle(tester);

    expect(find.byType(SplashScreen), findsNothing);
    expect(find.text('Set up this installation'), findsOneWidget);
    // Email code is the everyday path, and it is what the screen leads with.
    expect(find.text('Create school account'), findsOneWidget);
    expect(
      find.text('Use a local username and password instead'),
      findsOneWidget,
    );
  });

  testWidgets('a returning user can leave first-run setup for sign-in', (
    tester,
  ) async {
    final data = await _freshInstallation(tester);

    await tester.pumpWidget(
      RssmsApp(
        config: const AppConfig(environment: Environment.production),
        bootstrap: () async => null,
        overrides: [appDataProvider.overrideWith((ref) async => data)],
      ),
    );
    await _settle(tester);

    expect(find.text('Set up this installation'), findsOneWidget);
    await tester.ensureVisible(find.text('Already have an account? Sign in'));
    await tester.tap(find.text('Already have an account? Sign in'));
    await tester.pump();

    expect(find.text('Set up this installation'), findsNothing);
    expect(find.text('Create school account'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
    expect(find.text('Email address'), findsOneWidget);
  });

  testWidgets('creating the administrator signs in and opens the dashboard', (
    tester,
  ) async {
    final data = await _freshInstallation(tester);

    await tester.pumpWidget(
      RssmsApp(
        config: const AppConfig(environment: Environment.production),
        bootstrap: () async => null,
        overrides: [appDataProvider.overrideWith((ref) async => data)],
      ),
    );
    await _settle(tester);

    // A local password account still exists for installations that never sign
    // in to the cloud.
    expect(find.text('Set up this installation'), findsOneWidget);
    await _signUpLocally(tester);

    // Signed in: the dashboard replaces the sign-in form.
    expect(find.text('Create account'), findsNothing);
    expect(find.text('Groupe Scolaire Kigali'), findsOneWidget);
    expect(find.text('Items'), findsOneWidget);
    expect(find.text('Waiting to sync'), findsOneWidget);

    late int users;
    late String? schoolName;
    await tester.runAsync(() async {
      users = await data.users.activeCount();
      schoolName = (await data.school.current())?.name;
    });
    expect(users, 1);
    expect(schoolName, 'Groupe Scolaire Kigali');
  });

  testWidgets('every sidebar screen opens without throwing', (tester) async {
    final data = await _freshInstallation(tester);

    await tester.pumpWidget(
      RssmsApp(
        config: const AppConfig(environment: Environment.production),
        bootstrap: () async => null,
        overrides: [appDataProvider.overrideWith((ref) async => data)],
      ),
    );
    await _settle(tester);

    // Sign in locally so the shell renders. An administrator holds every
    // permission, so the whole sidebar is available.
    expect(find.text('Set up this installation'), findsOneWidget);
    await _signUpLocally(tester);

    for (final destination in ShellDestination.values) {
      // Every entry the sidebar offers, mounted on its own with the same
      // in-memory database the app just signed in to.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDataProvider.overrideWith((ref) async => data),
            syncEngineProvider.overrideWith((ref) async => _testEngine(data)),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(body: _screenFor(destination)),
          ),
        ),
      );
      await _settle(tester);

      expect(
        tester.takeException(),
        isNull,
        reason: '${destination.label} threw while building',
      );
    }
  });

  testWidgets('an unreachable backend degrades to an offline banner', (
    tester,
  ) async {
    final data = await _freshInstallation(tester);
    final probe = Completer<String?>();

    await tester.pumpWidget(
      RssmsApp(
        config: const AppConfig(environment: Environment.development),
        bootstrap: () => probe.future,
        overrides: [
          appDataProvider.overrideWith((ref) async => data),
          syncEngineProvider.overrideWith((ref) async => _testEngine(data)),
        ],
      ),
    );

    // The shell paints immediately — the probe is background work.
    await tester.pump();

    // ...and when it fails, the banner appears without blocking anything.
    probe.complete('Could not reach the server.');
    await _settle(tester);

    expect(find.byType(SplashScreen), findsNothing);
    expect(
      find.text('Working offline — Could not reach the server.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'v${AppConstants.appVersion} · ${Environment.development.label}',
      ),
      findsOneWidget,
    );
  });
}
