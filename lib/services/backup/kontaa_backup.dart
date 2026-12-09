import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/config/constants.dart';
import '../../data/local/app_data.dart';
import '../../data/local/local_database.dart';
import '../auth/auth_tokens.dart';

class KontaaBackupException implements Exception {
  const KontaaBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

class KontaaBackupSummary {
  const KontaaBackupSummary({
    required this.schoolName,
    required this.recordCount,
    required this.exportedAt,
  });

  final String schoolName;
  final int recordCount;
  final DateTime exportedAt;
}

/// Portable encrypted backup of school records. Device identity, licences,
/// app settings, and local password hashes are intentionally never exported.
class KontaaBackup {
  KontaaBackup._();

  static const int formatVersion = 1;
  static const int _pbkdf2Iterations = 120000;
  static const int _maxBackupBytes = 200 * 1024 * 1024;
  static const String _aad = 'Kontaa business backup v1';

  static const List<String> _tables = [
    'school',
    'onboarding_progress',
    'roles',
    'users',
    'audit_logs',
    'categories',
    'stores',
    'suppliers',
    'departments',
    'department_approvers',
    'items',
    'requisitions',
    'requisition_lines',
    'requisition_approvals',
    'stock_movements',
    'stock_takes',
    'stock_take_lines',
    'sync_queue',
  ];

  static const Set<String> _sensitiveKeys = {
    'password',
    'passwordhash',
    'passwordsalt',
    'token',
    'accesstoken',
    'authtoken',
    'refreshtoken',
    'session',
    'sessionid',
    'sessiontoken',
    'secret',
    'apikey',
    'licencekey',
    'licensekey',
  };

  static final _cipher = AesGcm.with256bits();
  static final _keyDerivation = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: _pbkdf2Iterations,
    bits: 256,
  );

  static Future<Uint8List> create(AppData data, String passphrase) async {
    _validatePassphrase(passphrase);
    final db = await data.db.database;
    final records = <String, List<Map<String, Object?>>>{};

    for (final table in _tables) {
      final rows = await db.query(table);
      records[table] = [
        for (final row in rows)
          if (_sanitizeRow(table, Map<String, Object?>.from(row))
              case final sanitized when sanitized.isNotEmpty)
            sanitized,
      ];
    }

    final schoolRows = records['school']!;
    final payload = jsonEncode({
      'schemaVersion': LocalDatabase.schemaVersion,
      'appVersion': AppConstants.appVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'schoolName': schoolRows.isEmpty
          ? ''
          : schoolRows.first['name']?.toString() ?? '',
      'tables': records,
    });

    final random = Random.secure();
    final salt = _randomBytes(random, 16);
    final nonce = _randomBytes(random, 12);
    final key = await _deriveKey(passphrase, salt);
    final secretBox = await _cipher.encrypt(
      utf8.encode(payload),
      secretKey: key,
      nonce: nonce,
      aad: utf8.encode(_aad),
    );
    final envelope = jsonEncode({
      'format': 'kontaa-business-backup',
      'version': formatVersion,
      'salt': base64Encode(salt),
      'nonce': base64Encode(nonce),
      'mac': base64Encode(secretBox.mac.bytes),
      'ciphertext': base64Encode(secretBox.cipherText),
    });
    final bytes = Uint8List.fromList(utf8.encode(envelope));
    if (bytes.length > _maxBackupBytes) {
      throw const KontaaBackupException(
        'The encrypted backup exceeds the 200 MB limit.',
      );
    }
    return bytes;
  }

  static Future<KontaaBackupSummary> restore(
    AppData data,
    List<int> bytes,
    String passphrase,
  ) async {
    _validatePassphrase(passphrase);
    if (bytes.isEmpty || bytes.length > _maxBackupBytes) {
      throw const KontaaBackupException(
        'The backup file is empty or larger than the 200 MB limit.',
      );
    }

    final payload = await _decrypt(bytes, passphrase);
    final schemaVersion = payload['schemaVersion'];
    if (schemaVersion is! num ||
        schemaVersion > LocalDatabase.schemaVersion ||
        schemaVersion < 1) {
      throw const KontaaBackupException(
        'This backup was made by an unsupported Kontaa database version.',
      );
    }

    final rawTables = payload['tables'];
    if (rawTables is! Map) {
      throw const KontaaBackupException('The backup has no records table.');
    }
    final tables = <String, List<Map<String, Object?>>>{};
    for (final entry in rawTables.entries) {
      final table = entry.key.toString();
      if (!_tables.contains(table) || tables.containsKey(table)) {
        throw const KontaaBackupException(
          'The backup contains an unsupported or duplicate data table.',
        );
      }
      if (entry.value is! List) {
        throw const KontaaBackupException('A backup data table is invalid.');
      }
      final rows = <Map<String, Object?>>[];
      for (final rawRow in entry.value as List) {
        if (rawRow is! Map ||
            rawRow.keys.any((key) => key is! String)) {
          throw const KontaaBackupException('A backup record is invalid.');
        }
        rows.add(Map<String, Object?>.from(rawRow));
      }
      tables[table] = rows;
    }
    final missingTables = _tables.where((table) => !tables.containsKey(table));
    if (missingTables.isNotEmpty &&
        schemaVersion == LocalDatabase.schemaVersion) {
      throw const KontaaBackupException(
        'The backup is incomplete or was created by an incompatible version.',
      );
    }
    for (final table in missingTables) {
      tables[table] = [];
    }

    final db = await data.db.database;
    final currentSchool = await db.query(
      'school',
      columns: ['code'],
      limit: 1,
    );
    final restoredSchools = tables['school']!;
    if (currentSchool.isNotEmpty &&
        (restoredSchools.isEmpty ||
            currentSchool.single['code']
                    ?.toString()
                    .trim()
                    .toLowerCase() !=
                restoredSchools.first['code']
                    ?.toString()
                    .trim()
                    .toLowerCase())) {
      throw const KontaaBackupException(
        'This backup belongs to a different school. Restore it only on a new '
        'installation or one already set up for the same school.',
      );
    }

    final columns = <String, Set<String>>{};
    for (final table in _tables) {
      final info = await db.rawQuery('PRAGMA table_info($table)');
      columns[table] = {
        for (final column in info) column['name']! as String,
      };
    }

    await db.transaction((txn) async {
      for (final table in _tables.reversed) {
        if (tables.containsKey(table)) await txn.delete(table);
      }
      // Pull again from the beginning after restore; retaining this device's
      // old cursor could skip server changes made since the backup was created.
      await txn.delete('sync_meta');
      await txn.delete('sync_conflicts');
      await txn.delete('notifications');
      await txn.delete(
        'app_settings',
        where: 'key IN (?, ?, ?, ?, ?)',
        whereArgs: [
          AuthStorageKeys.token,
          AuthStorageKeys.email,
          AuthStorageKeys.userId,
          AuthStorageKeys.schoolId,
          AuthStorageKeys.sessionId,
        ],
      );

      for (final table in _tables) {
        for (final row in tables[table] ?? const []) {
          final compatible = <String, Object?>{
            for (final entry in row.entries)
              if (columns[table]!.contains(entry.key))
                entry.key: _sanitizeValue(entry.key, entry.value),
          };
          await txn.insert(table, compatible);
        }
      }
    });

    return KontaaBackupSummary(
      schoolName: payload['schoolName']?.toString() ?? '',
      recordCount: tables.values.fold(0, (total, rows) => total + rows.length),
      exportedAt:
          DateTime.tryParse(payload['exportedAt']?.toString() ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  /// Stores a pre-restore recovery copy inside the app's private data folder.
  static Future<File> saveSafetyCopy(
    AppData data,
    String passphrase,
  ) async {
    final bytes = await create(data, passphrase);
    final directory = await getApplicationSupportDirectory();
    final backups = Directory(p.join(directory.path, 'backups'));
    await backups.create(recursive: true);
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
    final file = File(p.join(backups.path, 'before-restore-$stamp.kontaa'));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  static Map<String, Object?> _sanitizeRow(
    String table,
    Map<String, Object?> row,
  ) {
    final result = <String, Object?>{};
    for (final entry in row.entries) {
      if (_isSensitiveKey(entry.key)) continue;
      if (table == 'sync_queue' &&
          entry.key == 'entity' &&
          entry.value == 'users') {
        // User-account changes can contain credentials. User profiles remain
        // in the backup, but must be fetched from the school server on restore.
        return const {};
      }
      result[entry.key] = _sanitizeValue(entry.key, entry.value);
    }
    return result;
  }

  static Object? _sanitizeValue(String key, Object? value) {
    if (_isSensitiveKey(key)) return null;
    if (value is Map) {
      return {
        for (final entry in value.entries)
          if (!_isSensitiveKey(entry.key.toString()))
            entry.key.toString(): _sanitizeValue(
              entry.key.toString(),
              entry.value,
            ),
      };
    }
    if (value is List) {
      return value.map((item) => _sanitizeValue('', item)).toList();
    }
    if (value is String &&
        const {'payload', 'local_payload', 'remote_payload'}.contains(
          key.toLowerCase(),
        )) {
      try {
        final decoded = jsonDecode(value);
        return jsonEncode(_sanitizeValue('', decoded));
      } on FormatException {
        return value;
      }
    }
    return value;
  }

  static bool _isSensitiveKey(String key) {
    final normalized = key.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]'),
      '',
    );
    return _sensitiveKeys.contains(normalized);
  }

  static Future<Map<String, Object?>> _decrypt(
    List<int> bytes,
    String passphrase,
  ) async {
    try {
      final envelope = jsonDecode(utf8.decode(bytes));
      if (envelope is! Map ||
          envelope['format'] != 'kontaa-business-backup' ||
          envelope['version'] != formatVersion) {
        throw const KontaaBackupException(
          'This is not a supported Kontaa business backup.',
        );
      }
      final salt = base64Decode(envelope['salt'] as String);
      final nonce = base64Decode(envelope['nonce'] as String);
      final mac = base64Decode(envelope['mac'] as String);
      final ciphertext = base64Decode(envelope['ciphertext'] as String);
      if (salt.length != 16 || nonce.length != 12 || mac.length != 16) {
        throw const KontaaBackupException('The backup file is damaged.');
      }
      final key = await _deriveKey(passphrase, salt);
      final cleartext = await _cipher.decrypt(
        SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
        secretKey: key,
        aad: utf8.encode(_aad),
      );
      final payload = jsonDecode(utf8.decode(cleartext));
      if (payload is! Map || payload.keys.any((key) => key is! String)) {
        throw const KontaaBackupException('The backup contents are invalid.');
      }
      return Map<String, Object?>.from(payload);
    } on KontaaBackupException {
      rethrow;
    } on Object {
      throw const KontaaBackupException(
        'The backup could not be opened. Check the passphrase and file.',
      );
    }
  }

  static Future<SecretKey> _deriveKey(String passphrase, List<int> salt) =>
      _keyDerivation.deriveKey(
        secretKey: SecretKey(utf8.encode(passphrase)),
        nonce: salt,
      );

  static List<int> _randomBytes(Random random, int length) => [
    for (var index = 0; index < length; index++) random.nextInt(256),
  ];

  static void _validatePassphrase(String passphrase) {
    if (passphrase.trim().length < 10) {
      throw const KontaaBackupException(
        'Use a backup passphrase with at least 10 characters.',
      );
    }
  }
}
