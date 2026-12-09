import 'dart:convert';

import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/data/local/dao/school_dao.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';

/// Whether an operator blocked a whole school or one person.
enum AccessScope { school, account }

/// A block the Kontaa server reported, remembered on this computer.
///
/// It is stored locally so the app stays locked after a restart and while
/// offline: switching the network off must not be a way around a pause.
class AccessBlock {
  const AccessBlock({
    required this.scope,
    required this.reason,
    this.email = '',
    this.userId = '',
    this.schoolCode = '',
    this.since,
  });

  final AccessScope scope;
  final String reason;
  final String email;
  final String userId;
  final String schoolCode;
  final DateTime? since;

  factory AccessBlock.fromJson(Map<String, Object?> json) => AccessBlock(
    scope: json['scope'] == 'account'
        ? AccessScope.account
        : AccessScope.school,
    reason: json['reason']?.toString() ?? '',
    email: json['email']?.toString() ?? '',
    userId: json['userId']?.toString() ?? '',
    schoolCode: json['schoolCode']?.toString() ?? '',
    since: DateTime.tryParse(json['since']?.toString() ?? ''),
  );

  Map<String, Object?> toJson() => {
    'scope': scope.name,
    'reason': reason,
    'email': email,
    'userId': userId,
    'schoolCode': schoolCode,
    if (since != null) 'since': since!.toUtc().toIso8601String(),
  };

  String get title => scope == AccessScope.school
      ? "Your school's access is paused"
      : 'Your account has been deactivated';

  String get message {
    if (reason.trim().isNotEmpty) return reason.trim();
    return scope == AccessScope.school
        ? "Your school's access has been paused. Please contact your supplier "
              'to restore it.'
        : 'Your account has been deactivated. Please contact your school '
              'administrator.';
  }
}

/// Every block known on this computer: at most one for the school, and one per
/// deactivated person (so locking one person never locks a colleague).
class AccessBlocks {
  const AccessBlocks({this.school, this.accounts = const {}});

  static const AccessBlocks none = AccessBlocks();

  final AccessBlock? school;

  /// Keyed by lower-case email, or by user id when there is no email.
  final Map<String, AccessBlock> accounts;

  bool get isEmpty => school == null && accounts.isEmpty;

  /// The block that applies to the person signed in, or null.
  AccessBlock? blockFor({String email = '', String userId = ''}) {
    if (school != null) return school;
    final key = email.trim().toLowerCase();
    if (key.isNotEmpty && accounts[key] != null) return accounts[key];
    if (userId.isEmpty) return null;
    for (final block in accounts.values) {
      if (block.userId == userId) return block;
    }
    return null;
  }

  factory AccessBlocks.decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return none;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return none;
      final school = json['school'];
      final accounts = json['accounts'];
      return AccessBlocks(
        school: school is Map
            ? AccessBlock.fromJson(school.cast<String, Object?>())
            : null,
        accounts: {
          if (accounts is Map)
            for (final entry in accounts.entries)
              if (entry.value is Map)
                entry.key.toString(): AccessBlock.fromJson(
                  (entry.value as Map).cast<String, Object?>(),
                ),
        },
      );
    } on FormatException {
      return none;
    }
  }

  String encode() => jsonEncode({
    'school': school?.toJson(),
    'accounts': {
      for (final entry in accounts.entries) entry.key: entry.value.toJson(),
    },
  });
}

/// Where the blocks are kept: the school's own settings table.
abstract class AccessStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> remove(String key);
}

class SchoolSettingsAccessStore implements AccessStore {
  SchoolSettingsAccessStore(this.school);

  final SchoolDao school;

  @override
  Future<String?> read(String key) => school.setting(key);

  @override
  Future<void> write(String key, String value) => school.putSetting(key, value);

  @override
  Future<void> remove(String key) => school.removeSetting(key);
}

/// What one check against the server concluded.
enum AccessCheck {
  /// The server says the signed-in account and its school may work.
  allowed,

  /// The server says access is blocked.
  blocked,

  /// No answer (offline, signed in locally only, expired token): keep
  /// whatever was known before.
  unknown,
}

/// Asks the Kontaa server whether the signed-in account may use the app.
///
/// `GET /api/v1/auth/me` reports a pause without refusing the request, so the
/// same sign-in that is blocked can later see that it has been restored.
class AccessRepository {
  AccessRepository({required this.client, required this.store});

  static const String storageKey = 'access.blocks';
  static const String mePath = '/api/v1/auth/me';
  static const String accessPath = '/api/v1/app/access';

  final DioClient client;
  final AccessStore store;

  Future<AccessBlocks> stored() async {
    try {
      return AccessBlocks.decode(await store.read(storageKey));
    } on Object {
      return AccessBlocks.none;
    }
  }

  /// Checks with the server and saves the outcome. Returns the result and the
  /// blocks now known on this computer.
  Future<(AccessCheck, AccessBlocks)> check() async {
    final current = await stored();
    final token = (await store.read(AuthStorageKeys.token))?.trim() ?? '';
    if (token.isEmpty) return _checkSchoolOnly(current);

    final Map<String, Object?> body;
    try {
      body = await client.getJson(
        mePath,
        headers: {'Authorization': 'Bearer $token'},
      );
    } on Object {
      return (AccessCheck.unknown, current);
    }
    if (body['authenticated'] != true) return _checkSchoolOnly(current);

    final account = body['account'] is Map
        ? (body['account'] as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final email = account['email']?.toString().trim().toLowerCase() ?? '';
    final userId = account['id']?.toString() ?? '';
    final key = email.isNotEmpty ? email : userId;
    final accounts = Map<String, AccessBlock>.of(current.accounts);

    if (body['deactivated'] == true) {
      final reason = body['deactivatedReason']?.toString() ?? '';
      final rawScope = body['deactivatedScope']?.toString() ?? '';
      // Servers before the scope field only sent the sentence.
      final scope = rawScope == 'account'
          ? AccessScope.account
          : rawScope == 'school' || reason.toLowerCase().contains('school')
          ? AccessScope.school
          : AccessScope.account;
      final block = AccessBlock(
        scope: scope,
        reason: reason,
        email: email,
        userId: userId,
        schoolCode: account['school']?.toString() ?? '',
        since: DateTime.now(),
      );
      final next = scope == AccessScope.school
          ? AccessBlocks(school: block, accounts: accounts)
          : AccessBlocks(
              school: null,
              accounts: {...accounts, if (key.isNotEmpty) key: block},
            );
      await _save(next);
      return (AccessCheck.blocked, next);
    }

    // This person and their school are fine. Blocks on other people at the
    // same school stay until they sign in and are checked themselves.
    accounts.remove(key);
    accounts.removeWhere((_, block) => block.userId == userId);
    final next = AccessBlocks(accounts: accounts);
    await _save(next);
    return (AccessCheck.allowed, next);
  }

  /// Without a live sign-in, a paused school can still learn it was resumed
  /// (`GET /api/v1/app/access`), so "Check again" unlocks it at once. An
  /// account block needs the person to sign in again to be checked.
  Future<(AccessCheck, AccessBlocks)> _checkSchoolOnly(
    AccessBlocks current,
  ) async {
    final code = current.school?.schoolCode.trim() ?? '';
    if (code.isEmpty) return (AccessCheck.unknown, current);
    final Map<String, Object?> body;
    try {
      body = await client.getJson(accessPath, query: {'school': code});
    } on Object {
      return (AccessCheck.unknown, current);
    }
    if (body['paused'] == true) return (AccessCheck.blocked, current);
    if (body['paused'] != false) return (AccessCheck.unknown, current);
    final next = AccessBlocks(accounts: current.accounts);
    await _save(next);
    return (
      next.accounts.isEmpty ? AccessCheck.allowed : AccessCheck.unknown,
      next,
    );
  }

  Future<void> _save(AccessBlocks blocks) async {
    if (blocks.isEmpty) {
      await store.remove(storageKey);
    } else {
      await store.write(storageKey, blocks.encode());
    }
  }
}
