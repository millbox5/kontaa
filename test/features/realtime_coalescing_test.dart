import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/data/local/local_database.dart';
import 'package:kontaa/data/local/sync_target.dart';
import 'package:kontaa/data/remote/realtime_transport.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/realtime_controller.dart';
import 'package:kontaa/features/sync/sync_controller.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';
import 'package:kontaa/services/sync/sync_engine.dart';

import '../support/fake_transport.dart';

/// The whole point of the realtime layer is that a burst of notifications costs
/// one download, and that a machine with no cloud session opens no connection.
void main() {
  late AppData data;
  late FakeTransport server;
  late _Scripted stream;
  late ProviderContainer container;

  setUp(() async {
    final db = LocalDatabase.inMemory();
    await db.open();
    data = AppData(db);
    await data.school.putSetting(AuthStorageKeys.token, 'session-token');

    server = FakeTransport();
    stream = _Scripted();
    container = ProviderContainer(
      overrides: [
        appDataProvider.overrideWith((ref) => data),
        syncEngineProvider.overrideWith((ref) => _engine(data, server)),
        realtimeTransportProvider.overrideWith((ref) => stream),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await data.close();
  });

  test('a burst of remote changes becomes one download', () async {
    final coordinator = container.read(realtimeCoordinatorProvider);
    await coordinator.start();

    expect(stream.opened, isTrue);
    expect(stream.topics, containsAll(<String>['items', 'stock_movements']));

    for (var i = 0; i < 20; i++) {
      stream.emit(
        RealtimeEvent(
          collection: 'items',
          recordId: 'itm_$i',
          action: 'update',
        ),
      );
    }
    expect(server.pullRequests, isEmpty, reason: 'the quiet window is open');

    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(server.pullRequests, hasLength(1));

    // A later burst starts a fresh window.
    stream.emit(const RealtimeEvent(collection: 'users', action: 'create'));
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(server.pullRequests, hasLength(2));
  });

  test('status reaches the dashboard chip', () async {
    final coordinator = container.read(realtimeCoordinatorProvider);
    await coordinator.start();
    expect(container.read(realtimeStatusProvider), RealtimeStatus.connected);

    await coordinator.stop();
    expect(container.read(realtimeStatusProvider), RealtimeStatus.idle);
  });

  test('no cloud session means no connection', () async {
    await data.school.removeSetting(AuthStorageKeys.token);

    await container.read(realtimeCoordinatorProvider).start();

    expect(stream.opened, isFalse);
    expect(server.pullRequests, isEmpty);
  });

  test('a school that turns realtime off is respected', () async {
    await data.school.putSetting('sync.realtime', '0');

    await container.read(realtimeCoordinatorProvider).start();

    expect(stream.opened, isFalse);
  });
}

SyncEngine _engine(AppData data, FakeTransport transport) => SyncEngine(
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
  transport: transport,
  clock: () => DateTime.utc(2026, 5, 1),
);

/// A realtime connection the test drives by hand.
class _Scripted implements RealtimeTransport {
  final _events = StreamController<RealtimeEvent>.broadcast();
  final _statusChanges = StreamController<RealtimeStatus>.broadcast();

  RealtimeStatus _state = RealtimeStatus.idle;
  List<String> topics = const [];
  bool opened = false;

  void emit(RealtimeEvent event) => _events.add(event);

  @override
  Stream<RealtimeEvent> get events => _events.stream;

  @override
  RealtimeStatus get status => _state;

  @override
  Stream<RealtimeStatus> get statusChanges => _statusChanges.stream;

  @override
  Future<void> start({required List<String> topics, String? authToken}) async {
    opened = true;
    this.topics = topics;
    _state = RealtimeStatus.connected;
    _statusChanges.add(_state);
  }

  @override
  Future<void> replaceTopics(List<String> topics) async {
    this.topics = topics;
  }

  @override
  Future<void> stop() async {
    opened = false;
    _state = RealtimeStatus.stopped;
    _statusChanges.add(_state);
  }

  @override
  Future<void> dispose() async {
    await _events.close();
    await _statusChanges.close();
  }
}
