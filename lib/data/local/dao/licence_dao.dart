import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../domain/models/licence.dart';
import '../local_database.dart';

/// Storage for the installed licence.
///
/// The licence is deliberately *not* in the sync queue: it belongs to this
/// installation, and the activation server is the authority for it. Keeping it
/// out of the outbox also means wiping and re-activating never pushes a stale
/// key to the school server.
class LicenceDao {
  LicenceDao(this.db);

  final LocalDatabase db;

  Future<Database> get _handle => db.database;

  /// The installed licence, or null when the app has never been activated.
  Future<Licence?> current() async {
    final handle = await _handle;
    final rows = await handle.query('licences', limit: 1);
    return rows.isEmpty ? null : Licence.fromMap(rows.single);
  }

  /// Installs (or replaces) the licence. Only one can exist at a time.
  Future<void> install(Licence licence) async {
    final handle = await _handle;
    await handle.transaction((txn) async {
      await txn.delete('licences');
      await txn.insert('licences', licence.toMap());
    });
  }

  Future<void> recordValidation({
    required DateTime validatedAt,
    String? serverNonce,
  }) async {
    final handle = await _handle;
    await handle.update(
      'licences',
      {
        'last_validated_at': validatedAt.toUtc().toIso8601String(),
        'server_nonce': serverNonce,
      },
      where: 'id IS NOT NULL',
    );
  }

  Future<void> clear() async {
    final handle = await _handle;
    await handle.delete('licences');
  }

  /// The full licence key as the school was given it, for support requests.
  Future<String?> rawKey() async {
    final handle = await _handle;
    final rows = await handle.query(
      'licences',
      columns: ['key'],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single['key'] as String?;
  }
}
