import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' show databaseFactorySqflitePlugin;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../core/logging/app_logger.dart';
import '../../domain/enums.dart';
import '../../domain/models/model_utils.dart';
import '../../domain/rbac/permissions.dart';
import 'local_schema.dart';

/// Opens and migrates the on-device SQLite database.
///
/// The app is offline-first: every read and write goes to SQLite, and the sync
/// engine later pushes the same rows to the school server. Desktop builds and
/// tests reach SQLite through `sqflite_common_ffi`; Android and iOS use the
/// `sqflite` plugin, which hands them the platform's own SQLite library.
class LocalDatabase {
  LocalDatabase({required this.path, this.logStatements = false});

  /// Absolute file path, or [inMemoryDatabasePath].
  final String path;
  final bool logStatements;

  static const int schemaVersion = 7;

  Database? _db;
  Future<Database>? _opening;

  /// Resolves the production database location under the app support folder.
  ///
  /// Each school on this computer has its own file (see `WorkspaceRegistry`);
  /// `rssms.db` is the original one.
  static Future<LocalDatabase> forApplication({
    String fileName = 'rssms.db',
  }) async {
    _preparePlatform();
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    final database = LocalDatabase(path: p.join(directory.path, fileName));
    _applyFactory();
    return database;
  }

  /// A database at an explicit location.
  ///
  /// Used by tests (one file per test, so they never share state) and by an
  /// installation that keeps its data on a different drive.
  factory LocalDatabase.atPath(String path) {
    _preparePlatform();
    _applyFactory();
    return LocalDatabase(path: path);
  }

  /// In-memory instance used by tests.
  factory LocalDatabase.inMemory() {
    _preparePlatform();
    _applyFactory();
    return LocalDatabase(path: inMemoryDatabasePath);
  }

  /// Android and iOS get SQLite from the platform, so the FFI layer must not be
  /// initialised there — it would look for a `libsqlite3` that is not bundled.
  static bool get _isMobile => Platform.isAndroid || Platform.isIOS;

  static void _preparePlatform() {
    if (!_isMobile) sqfliteFfiInit();
  }

  static void _applyFactory() {
    // Point the global factory at the platform's implementation once per
    // process.
    final target = _isMobile
        ? databaseFactorySqflitePlugin
        : databaseFactoryFfi;
    if (databaseFactoryOrNull != target) {
      databaseFactory = target;
    }
  }

  bool get isOpen => _db?.isOpen ?? false;

  Future<Database> open() {
    if (_db != null && _db!.isOpen) return Future.value(_db);
    return _opening ??= _open();
  }

  /// Convenience accessor for DAOs.
  Future<Database> get database => open();

  Future<Database> _open() async {
    try {
      final db = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: schemaVersion,
          onConfigure: (db) async {
            // Needed for the ON DELETE CASCADE on requisition/stock-take lines.
            await db.execute('PRAGMA foreign_keys = ON');
          },
          onCreate: (db, version) async {
            await _migrate(db, from: 0, to: version);
            await _seed(db);
          },
          onUpgrade: (db, oldVersion, newVersion) async {
            await _migrate(db, from: oldVersion, to: newVersion);
            if (oldVersion < 5) await _upgradeRolesToV5(db);
          },
          onOpen: (db) async {
            if (logStatements) {
              db.execute('PRAGMA journal_mode = WAL');
            }
          },
        ),
      );
      _db = db;
      return db;
    } finally {
      _opening = null;
    }
  }

  /// Applies every migration step in `(from, to]`.
  static Future<void> _migrate(
    Database db, {
    required int from,
    required int to,
  }) async {
    for (var version = from + 1; version <= to; version++) {
      final statements = LocalSchema.migrations[version];
      if (statements == null) {
        throw StateError('Missing migration for schema version $version');
      }
      AppLogger.info('Applying local migration v$version');
      for (final statement in statements) {
        await db.execute(statement);
      }
    }
  }

  /// Inserts the rows the app cannot run without.
  ///
  /// Roles come straight from [Permissions.defaultMatrix] so the database and
  /// the code can never disagree about what a role may do.
  static Future<void> _seed(Database db) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final batch = db.batch();

    for (final role in UserRoleCode.values) {
      batch.insert('roles', {
        'id': 'role_${role.storageKey}',
        'code': role.storageKey,
        'name': role.label,
        'description': _roleDescription(role),
        'is_system': 1,
        'permissions': _jsonList(
          (Permissions.defaultMatrix[role] ?? const <String>{}).toList(),
        ),
        'created_at': now,
        'updated_at': now,
        // Seeded rows are already consistent with the server catalogue.
        'sync_state': SyncState.synced.storageKey,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }

    batch.insert('onboarding_progress', {
      'id': 1,
      'completed_steps': '[]',
      'current_step': 0,
      'started_at': null,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);

    await batch.commit(noResult: true);
  }

  /// Adds the roles and permission codes introduced in v5.
  ///
  /// Only the new codes are granted: anything an administrator removed from a
  /// built-in role before stays removed.
  static Future<void> _upgradeRolesToV5(Database db) async {
    // Inserts the Normal Staff role; existing roles are left untouched.
    await _seed(db);
    final rows = await db.query('roles', where: 'is_system = 1');
    for (final row in rows) {
      final role = UserRoleCode.tryFromStorage(row['code']?.toString() ?? '');
      if (role == null) continue;
      final defaults = Permissions.defaultMatrix[role] ?? const <String>{};
      final added = defaults.intersection(Permissions.addedInV5);
      if (added.isEmpty) continue;
      final current = <String>{...readStringList(row, 'permissions')};
      // An empty list already falls back to the full built-in matrix.
      if (current.isEmpty || current.containsAll(added)) continue;
      await db.update(
        'roles',
        {
          'permissions': _jsonList({...current, ...added}.toList()),
        },
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
  }

  static String _roleDescription(UserRoleCode role) => switch (role) {
    UserRoleCode.superAdmin =>
      'Full access, including licence and sync administration.',
    UserRoleCode.schoolAdmin =>
      'Head Teacher / Director: full access within the school.',
    UserRoleCode.storekeeper => 'Records receipts, issues and transfers.',
    UserRoleCode.departmentHead => 'Raises requisitions for a department.',
    UserRoleCode.auditor => 'Read-only access with report export.',
    UserRoleCode.viewer => 'Read-only access to stock and reports.',
    UserRoleCode.normalStaff =>
      'Raises requisitions and follows their own requests.',
  };

  static String _jsonList(List<String> values) {
    final sorted = [...values]..sort();
    return '[${sorted.map((v) => '"$v"').join(',')}]';
  }

  /// Closes the connection. Safe to call more than once.
  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) {
      await db.close();
    }
  }

  /// Deletes every row and re-seeds, used by "reset installation" in Settings
  /// and by tests that need a clean slate.
  Future<void> reset() async {
    final db = await open();
    final tables = await db.query(
      'sqlite_master',
      columns: ['name'],
      where: "type = 'table' AND name NOT LIKE 'sqlite_%'",
    );
    await db.transaction((txn) async {
      for (final row in tables) {
        await txn.delete(row['name']! as String);
      }
    });
    await _seed(db);
  }

  /// True when the file lives on disk (i.e. not the test in-memory database).
  bool get isPersistent => path != inMemoryDatabasePath;

  /// Removes the database file. Only meaningful for a persistent database and
  /// mainly used when uninstalling a licence.
  Future<void> deleteFile() async {
    await close();
    if (!isPersistent) return;
    final file = File(path);
    if (file.existsSync()) {
      await file.delete();
    }
  }
}
