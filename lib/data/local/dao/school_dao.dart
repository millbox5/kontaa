import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../../../core/security/machine_identity.dart';
import '../../../domain/enums.dart';
import '../../../domain/models/school.dart';
import '../local_database.dart';

/// The single installation record: which school, which computer, which settings.
///
/// The school is *not* part of the sync queue in the usual sense — it is
/// uploaded once during onboarding, and the server rejects a second school from
/// the same installation.
class SchoolDao {
  SchoolDao(this.db, {Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final LocalDatabase db;
  final Uuid _uuid;

  Future<Database> get _handle => db.database;

  /// The configured school, or null before onboarding has created one.
  Future<School?> current() async {
    final handle = await _handle;
    final rows = await handle.query('school', limit: 1);
    return rows.isEmpty ? null : School.fromMap(rows.single);
  }

  /// Whether the installation has finished onboarding.
  Future<bool> isConfigured() async {
    final handle = await _handle;
    final rows = await handle.query(
      'school',
      columns: ['is_configured'],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    return (rows.single['is_configured'] as int? ?? 0) == 1;
  }

  Future<void> save(School school) async {
    final handle = await _handle;
    await handle.insert(
      'school',
      school.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Creates the school row during onboarding.
  Future<School> create({
    required String name,
    required String code,
    required SchoolType type,
    required String district,
    required String sector,
    required String cell,
    required String village,
    required String phone,
    required String email,
    required String headTeacherName,
    required String academicYear,
    String currency = 'RWF',
    String motto = '',
    String address = '',
    bool isConfigured = false,
  }) async {
    final now = DateTime.now().toUtc();
    final school = School(
      id: _uuid.v4(),
      name: name,
      code: code,
      type: type,
      district: district,
      sector: sector,
      cell: cell,
      village: village,
      phone: phone,
      email: email,
      headTeacherName: headTeacherName,
      academicYear: academicYear,
      currency: currency,
      motto: motto,
      address: address,
      isConfigured: isConfigured,
      createdAt: now,
      updatedAt: now,
    );
    await save(school);
    return school;
  }

  // ------------------------------------------------------------- onboarding

  Future<OnboardingProgress> onboardingProgress() async {
    final handle = await _handle;
    final rows = await handle.query('onboarding_progress', limit: 1);
    if (rows.isEmpty) return const OnboardingProgress.empty();
    return OnboardingProgress.fromMap(rows.single);
  }

  Future<OnboardingProgress> markStepComplete(String step) async {
    final progress = (await onboardingProgress()).complete(step);
    final handle = await _handle;
    await handle.insert(
      'onboarding_progress',
      {'id': 1, ...progress.toMap()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return progress;
  }

  Future<void> resetOnboarding() async {
    final handle = await _handle;
    await handle.update(
      'onboarding_progress',
      {'completed_steps': '[]', 'current_step': 0, 'started_at': null},
      where: 'id = ?',
      whereArgs: [1],
    );
  }

  // ---------------------------------------------------------------- install

  /// The stable identity of this installation, created on first access.
  ///
  /// [installId] is a random UUID; [machineId] is the derived fingerprint that
  /// a licence is bound to.
  Future<InstallIdentity> installIdentity() async {
    final handle = await _handle;
    final rows = await handle.query('install', limit: 1);
    if (rows.isNotEmpty) {
      return InstallIdentity(
        installId: rows.single['install_id']! as String,
        machineId: rows.single['machine_id']! as String,
        createdAt: DateTime.parse(rows.single['created_at']! as String),
      );
    }

    final installId = _uuid.v4();
    final machineId = MachineIdentity.fingerprint(installId: installId);
    final createdAt = DateTime.now().toUtc();
    await handle.insert('install', {
      'id': 1,
      'install_id': installId,
      'machine_id': machineId,
      'created_at': createdAt.toIso8601String(),
    });
    return InstallIdentity(
      installId: installId,
      machineId: machineId,
      createdAt: createdAt,
    );
  }

  // --------------------------------------------------------------- settings

  Future<String?> setting(String key) async {
    final handle = await _handle;
    final rows = await handle.query(
      'app_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.single['value'] as String?;
  }

  Future<void> putSetting(String key, String value) async {
    final handle = await _handle;
    await handle.insert(
      'app_settings',
      {
        'key': key,
        'value': value,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, String>> allSettings() async {
    final handle = await _handle;
    final rows = await handle.query('app_settings');
    return {
      for (final row in rows) row['key']! as String: row['value']! as String,
    };
  }

  Future<void> removeSetting(String key) async {
    final handle = await _handle;
    await handle.delete('app_settings', where: 'key = ?', whereArgs: [key]);
  }
}

/// Identity of this installation.
class InstallIdentity {
  const InstallIdentity({
    required this.installId,
    required this.machineId,
    required this.createdAt,
  });

  final String installId;
  final String machineId;
  final DateTime createdAt;
}
