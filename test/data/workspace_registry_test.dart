import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/data/local/workspace_registry.dart';
import 'package:kontaa/services/licence/server_licence_runtime.dart';
import 'package:path/path.dart' as p;

class _MemorySecrets implements LicenceSecretStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

void main() {
  late Directory dir;
  WorkspaceRegistry registry() =>
      WorkspaceRegistry(File(p.join(dir.path, 'workspaces.json')));

  setUp(() async => dir = await Directory.systemTemp.createTemp('kontaa_ws'));
  tearDown(() => dir.delete(recursive: true));

  test('starts on the original database', () async {
    final active = await registry().active();
    expect(active.id, WorkspaceRegistry.defaultId);
    expect(active.fileName, 'rssms.db');
  });

  test('each school gets its own file, remembered across restarts', () async {
    final r = registry();
    final a = await r.ensureForSchool('pbA', 'School A');
    final b = await r.ensureForSchool('pbB', 'School B');
    expect(a.fileName, isNot(b.fileName));
    expect((await r.ensureForSchool('pbA', 'School A')).id, a.id);
    await r.setActive(b.id);

    final reopened = registry();
    expect((await reopened.active()).id, b.id);
    expect((await reopened.forSchool('pbA'))!.fileName, a.fileName);
  });

  test(
    'an account belongs to one database, found for offline sign-in',
    () async {
      final r = registry();
      final b = await r.ensureForSchool('pbB', 'School B');
      await r.recordAccount(WorkspaceRegistry.defaultId, handles: ['jane']);
      expect((await r.forAccount('JANE'))!.id, WorkspaceRegistry.defaultId);
      await r.recordAccount(b.id, handles: ['jane', 'jane@b.rw']);
      expect((await r.forAccount('jane'))!.id, b.id);
      expect((await r.byId(WorkspaceRegistry.defaultId))!.accounts, isEmpty);
    },
  );

  test('an abandoned empty school database is removed', () async {
    final r = registry();
    final b = await r.ensureForSchool('pbB', 'School B');
    final file = File(p.join(dir.path, b.fileName))..writeAsStringSync('x');
    await r.setActive(b.id);
    await r.discardIfUnused(b.id, dir);
    expect(await r.byId(b.id), isNull);
    expect(file.existsSync(), isFalse);
    expect((await r.active()).id, WorkspaceRegistry.defaultId);
    // The original database is never removed.
    await r.discardIfUnused(WorkspaceRegistry.defaultId, dir);
    expect(await r.byId(WorkspaceRegistry.defaultId), isNotNull);
  });

  test('licence secrets of different schools never meet', () async {
    final shared = _MemorySecrets();
    final original = NamespacedSecretStore(shared, 'default');
    final other = NamespacedSecretStore(shared, 'school-pbB');
    await original.write('kontaa.licence.token', 'A');
    await other.write('kontaa.licence.token', 'B');
    expect(await original.read('kontaa.licence.token'), 'A');
    expect(await other.read('kontaa.licence.token'), 'B');
    // Existing installs keep their bare keys.
    expect(shared.values['kontaa.licence.token'], 'A');
  });
}
