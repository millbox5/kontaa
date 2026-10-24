import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http/src/response.dart' show Response;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _LineSplitter extends Converter<List<int>, String> {
  const _LineSplitter();

  @override
  String convert(List<int> input) {
    return String.fromCharCodes(
      input,
    ).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  }
}

void main() {
  test(
    'backend exposes health, sync push/pull, and licence validation',
    // Retired architecture: this drives the Python uvicorn/MySQL backend, whose
    // `/api/v1/licence/validate` route PocketBase never had. The live contract
    // is pb_hooks/sync_api.pb.js, covered by the sync engine tests.
    skip:
        'Targets the retired Python backend; PocketBase serves no licence '
        'validation route.',
    () async {
      // Works from the workspace root (`rssms/` is a child) and from inside
      // the Flutter package (`backend/` is a child).
      final backendRoot =
          [
            p.join(Directory.current.path, 'rssms', 'backend'),
            p.join(Directory.current.path, 'backend'),
          ].firstWhere(
            (path) => Directory(path).existsSync(),
            orElse: () => p.join(Directory.current.path, 'rssms', 'backend'),
          );

      // Prefer an already-running backend on 8080 so this test works even when
      // the machine has no usable python3 / uvicorn.
      String base;
      Process? startedProcess;
      addTearDown(() {
        try {
          startedProcess?.kill();
        } catch (_) {}
      });

      final reused = await _tryReuseBackend();
      base =
          reused ??
          await _startBackend(backendRoot, (process) {
            startedProcess = process;
          });

      // Health.
      final health = await http.get(Uri.parse('$base/api/v1/health'));
      expect(health.statusCode, 200);
      final healthBody = _json(health.body);
      expect(healthBody['reachable'], isTrue);
      expect(healthBody['version'], isNotEmpty);
      expect(healthBody['time'], isNotEmpty);

      // Sync push with one record.
      final pushResp = await http.post(
        Uri.parse('$base/api/v1/sync/push'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'installId': 'smoke-install',
          'protocolVersion': 1,
          'appVersion': '1.0.0',
          'records': [
            {
              'entity': 'categories',
              'id': 'cat-1',
              'operation': 'create',
              'queuedAt': '2026-01-01T00:00:00+00:00',
              'payload': {'name': 'Exercise books'},
            },
          ],
        }),
      );
      expect(pushResp.statusCode, 200);
      final pushBody = _json(pushResp.body);
      expect(pushBody['results'], isA<List>());
      expect(
        pushBody['results'].any(
          (r) =>
              (r['status'] == 'accepted' || r['status'] == 'conflict') &&
              r['entity'] == 'categories' &&
              r['id'] == 'cat-1',
        ),
        isTrue,
      );

      // Sync pull after push.
      final since = '2025-12-31T00:00:00+00:00';
      addTearDown(() => _cleanupSyncRows(backendRoot, 'smoke-install'));
      final pullResp = await http.get(
        Uri.parse('$base/api/v1/sync/pull').replace(
          queryParameters: {
            'installId': 'smoke-install',
            'limit': '500',
            'since': since,
          },
        ),
      );
      expect(pullResp.statusCode, 200);
      final pullBody = _json(pullResp.body);
      expect(pullBody['records']['categories'], isA<List>());
      expect(
        pullBody['records']['categories'].any((r) => r['id'] == 'cat-1'),
        isTrue,
      );

      // The cloud store is shared: a *different* installation (another user)
      // pulls back what the first one pushed.
      final otherPull = await http.get(
        Uri.parse('$base/api/v1/sync/pull').replace(
          queryParameters: {
            'installId': 'other-user-install',
            'limit': '500',
            'since': since,
          },
        ),
      );
      expect(otherPull.statusCode, 200);
      final otherBody = _json(otherPull.body);
      expect(otherBody['records']['categories'], isA<List>());
      expect(
        otherBody['records']['categories'].any((r) => r['id'] == 'cat-1'),
        isTrue,
        reason:
            'another install must be able to sync the pushed data from MySQL',
      );

      // Licence validation.
      //
      // Mint a signed key through the same Python code the kontaa TUI uses (it
      // registers the licence in the JSON registry and mirrors it to MySQL),
      // then activate it here.
      final minted = await _mintLicence(backendRoot);
      final mintedId = minted.$1;
      final licenceKey = minted.$2;
      addTearDown(() async => _cleanupLicence(backendRoot, mintedId));

      // An unsigned / malformed key must still be refused.
      final garbageResp = await http.post(
        Uri.parse('$base/api/v1/licence/validate'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'licenceKey': 'smoke-key',
          'schoolCode': 'SCH-001',
          'installId': 'smoke-install',
          'machineId': 'machine-1',
          'appVersion': '1.0.0',
        }),
      );
      expect(garbageResp.statusCode, 200);
      expect(_json(garbageResp.body)['accepted'], isFalse);

      final licResp = await http.post(
        Uri.parse('$base/api/v1/licence/validate'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'licenceKey': licenceKey,
          'schoolCode': 'SCH-001',
          'installId': 'smoke-install',
          'machineId': 'machine-1',
          'appVersion': '1.0.0',
        }),
      );
      expect(licResp.statusCode, 200);
      final licBody = _json(licResp.body);
      expect(licBody['reachable'], isTrue);
      expect(licBody['accepted'], isTrue);
      expect(licBody['serverVersion'], isNotEmpty);
      expect(licBody['nonce'], isNotEmpty);
      expect(licBody['message'], '');

      // The binding must have reached MySQL, not just memory.
      final bound = await _licenceInstall(backendRoot, mintedId);
      expect(bound, 'smoke-install');

      // Reusing a key from another install should be rejected.
      final licReuse = await http.post(
        Uri.parse('$base/api/v1/licence/validate'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'licenceKey': licenceKey,
          'schoolCode': 'SCH-001',
          'installId': 'other-install',
          'machineId': 'machine-2',
          'appVersion': '1.0.0',
        }),
      );
      expect(licReuse.statusCode, 200);
      final licReuseBody = _json(licReuse.body);
      expect(licReuseBody['accepted'], isFalse);
      expect(
        licReuseBody['message'].toString().contains('another device'),
        isTrue,
      );
    },
  );
}

Future<String?> _tryReuseBackend() async {
  const defaultPort = 8000;
  for (var i = 0; i < 8; i++) {
    try {
      final Response resp = await http
          .get(Uri.parse('http://127.0.0.1:$defaultPort/api/v1/health'))
          .timeout(const Duration(milliseconds: 200));
      if (resp.statusCode == 200) {
        return 'http://127.0.0.1:$defaultPort';
      }
    } catch (_) {
      // Try again.
    }
    // Best effort pause between checks.
    try {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    } catch (_) {}
  }
  return null;
}

Future<String> _startBackend(
  String backendRoot,
  void Function(Process) registerTearDown,
) async {
  final venvPython = p.join(backendRoot, '.venv', 'bin', 'python3');
  final altPython = Platform.environment['UVICORN_PYTHON'];
  final python = await File(venvPython).exists()
      ? venvPython
      : (altPython ?? 'python3');

  final args = <String>[
    '-m',
    'uvicorn',
    'app.main:app',
    '--host',
    '127.0.0.1',
    '--port',
    '0',
    '--log-level',
    'info',
  ];

  Process proc;
  try {
    proc = await Process.start(
      python,
      args,
      workingDirectory: backendRoot,
      runInShell: false,
    );
  } catch (_) {
    // Fall back to the system uvicorn binary when the chosen python cannot
    // start uvicorn (for example because uvicorn is only on PATH as a binary).
    if (!await File(p.join(backendRoot, '.venv', 'bin', 'uvicorn')).exists() &&
        !Platform.environment['PATH']!.contains('uvicorn')) {
      rethrow;
    }
    proc = await Process.start(
      'uvicorn',
      args.map((a) => a == '-m' || a == 'uvicorn' ? a : a).toList(),
      workingDirectory: backendRoot,
      runInShell: false,
    );
  }

  int port = 0;
  final portCompleter = Completer<int>();
  proc.stderr.cast<List<int>>().transform(const _LineSplitter()).listen((line) {
    final candidate = _extractPort(line);
    if (candidate != null && port == 0) {
      port = candidate;
      portCompleter.complete(port);
    }
  });

  await Future.any([
    portCompleter.future,
    Future<void>.delayed(const Duration(seconds: 20)),
  ]);

  expect(port, isNonZero);

  registerTearDown(proc);

  return 'http://127.0.0.1:$port';
}

int? _extractPort(String line) {
  final trimmed = line.trim();
  final start = trimmed.indexOf(':');
  if (start < 0) return null;
  final after = trimmed.substring(start + 1);
  final port = int.tryParse(after);
  return port;
}

// --------------------------------------------------------------------------- #
// Licence signing helpers: drive the same Python modules the TUI drives.
// --------------------------------------------------------------------------- #

/// Picks an interpreter that can import the backend's modules. The checked-in
/// `.venv` may be incomplete on a fresh machine, so each candidate is probed.
Future<String> _pythonFor(String backendRoot) async {
  final candidates = <String>[
    p.join(backendRoot, '.venv', 'bin', 'python3'),
    Platform.environment['UVICORN_PYTHON'] ?? '',
    'python3',
  ].where((path) => path.isNotEmpty);

  for (final candidate in candidates) {
    try {
      final probe = await Process.run(candidate, [
        '-c',
        'import sys; sys.path.insert(0, "."); import app.settings',
      ], workingDirectory: backendRoot);
      if (probe.exitCode == 0) return candidate;
    } catch (_) {
      // Not runnable here; try the next candidate.
    }
  }
  // No candidate worked; the caller surfaces the resulting error clearly.
  return 'python3';
}

/// Mints a licence exactly like `kontaa_cli.py` does — signed with the
/// backend's secret, stored in the JSON registry and mirrored to MySQL.
/// Returns `(licenceId, licenceKey)`.
Future<(String, String)> _mintLicence(String backendRoot) async {
  const script = '''
import sys
sys.path.insert(0, ".")
from datetime import datetime, timedelta, timezone
from app import licence_registry as lr
from app.settings import settings
reg = lr.LicenceRegistry(lr.resolve_path(settings.licence_registry))
rec = lr.issue(
    reg, secret=settings.licence_secret,
    school_code="SCH-001", school_name="Smoke Test School",
    plan="standard", seats=5,
    expires_at=datetime.now(timezone.utc) + timedelta(days=90),
)
try:
    from app import db
    if db.enabled():
        db.upsert_licence(rec.to_dict())
except Exception:
    pass
print(rec.licenceId + "|" + rec.key)
''';

  final result = await Process.run(await _pythonFor(backendRoot), [
    '-c',
    script,
  ], workingDirectory: backendRoot);
  if (result.exitCode != 0) {
    fail('could not mint a licence key: ${result.stderr}');
  }
  final line = (result.stdout as String).trim().split('\n').last.trim();
  final parts = line.split('|');
  if (parts.length != 2 || parts[1].isEmpty) {
    fail('unexpected mint output: $line');
  }
  return (parts[0], parts[1]);
}

/// Reads back the install binding MySQL holds for [licenceId].
Future<String?> _licenceInstall(String backendRoot, String licenceId) async {
  const script = '''
import sys
sys.path.insert(0, ".")
from app import db
row = db.find_licence(sys.argv[1])
print(row.get("bound_install_id") or "") if row else print("")
''';
  final result = await Process.run(await _pythonFor(backendRoot), [
    '-c',
    script,
    licenceId,
  ], workingDirectory: backendRoot);
  if (result.exitCode != 0) return null;
  final value = (result.stdout as String).trim();
  return value.isEmpty ? null : value;
}

/// Best-effort removal of every sync row an installation pushed during the
/// test, so runs leave MySQL exactly as they found it.
Future<void> _cleanupSyncRows(String backendRoot, String installId) async {
  const script = '''
import sys
sys.path.insert(0, ".")
try:
    from app import db
    if db.enabled():
        with db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "DELETE FROM sync_records WHERE install_id=%s",
                    (sys.argv[1],),
                )
except Exception:
    pass
''';
  try {
    await Process.run(await _pythonFor(backendRoot), [
      '-c',
      script,
      installId,
    ], workingDirectory: backendRoot);
  } catch (_) {
    // Teardown must never mask the test result.
  }
}

/// Best-effort removal of the test licence from the JSON registry and MySQL
/// so repeated runs do not accumulate rows.
Future<void> _cleanupLicence(String backendRoot, String licenceId) async {
  const script = '''
import sys
sys.path.insert(0, ".")
from app import licence_registry as lr
from app.settings import settings
lid = sys.argv[1]
reg = lr.LicenceRegistry(lr.resolve_path(settings.licence_registry))
reg._records = [r for r in reg._records if r.licenceId != lid]
reg.save()
try:
    from app import db
    if db.enabled():
        with db.connection() as conn:
            with conn.cursor() as cur:
                cur.execute("DELETE FROM licences WHERE licence_id=%s", (lid,))
except Exception:
    pass
''';
  try {
    await Process.run(await _pythonFor(backendRoot), [
      '-c',
      script,
      licenceId,
    ], workingDirectory: backendRoot);
  } catch (_) {
    // Teardown must never mask the test result.
  }
}

bool isNonZero(int value) => value != 0;

Map<String, dynamic> _json(String body) {
  if (body.trim().isEmpty) return <String, dynamic>{};
  return (jsonDecode(body) as Map<String, dynamic>);
}
