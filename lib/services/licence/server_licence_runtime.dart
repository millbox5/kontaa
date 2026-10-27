import 'dart:io';

import 'package:uuid/uuid.dart';

import '../../core/config/constants.dart';
import '../../core/logging/app_logger.dart';
import '../../core/storage/secure_storage.dart';
import '../../data/local/dao/licence_dao.dart';
import '../../data/local/dao/school_dao.dart';
import '../../domain/enums.dart';
import '../../domain/models/licence.dart';
import 'licence_codec.dart';
import 'phone_pairing_code.dart';
import 'server_licence_api.dart';
import 'server_licence_token.dart';

/// Small interface so tests can keep secrets in memory instead of asking the
/// operating system keychain.
abstract class LicenceSecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Keeps one school's secrets apart from another's on the same computer.
///
/// Secure storage is shared by the whole app, so each school database's keys
/// get its workspace id as a prefix. The original database keeps the bare keys
/// it always used, so existing installations lose nothing.
class NamespacedSecretStore implements LicenceSecretStore {
  NamespacedSecretStore(this.inner, String workspaceId)
    : _prefix = workspaceId.isEmpty || workspaceId == 'default'
          ? ''
          : '$workspaceId/';

  final LicenceSecretStore inner;
  final String _prefix;

  @override
  Future<String?> read(String key) => inner.read('$_prefix$key');

  @override
  Future<void> write(String key, String value) =>
      inner.write('$_prefix$key', value);

  @override
  Future<void> delete(String key) => inner.delete('$_prefix$key');
}

class SecureStorageSecretStore implements LicenceSecretStore {
  SecureStorageSecretStore({SecureStorage? storage})
    : _storage = storage ?? SecureStorage();

  final SecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Owns the server-managed side of licensing: activation, heartbeat rotation,
/// and the offline guard that stops a clock or an old token extending a term.
///
/// Offline Ed25519 keys bypass this class entirely. A licence is marked
/// [LicenceSource.server] only after the server's token verified, so the two
/// schemes cannot be confused.
class ServerLicenceRuntime {
  ServerLicenceRuntime({
    required this.licences,
    required this.school,
    required this.api,
    required this.codec,
    required this.secrets,
    DateTime Function()? clock,
    Uuid? uuid,
  }) : _clock = clock ?? DateTime.now,
       _uuid = uuid ?? const Uuid();

  final LicenceDao licences;
  final SchoolDao school;
  final ServerLicenceApi api;
  final ServerLicenceTokenCodec codec;
  final LicenceSecretStore secrets;
  final DateTime Function() _clock;
  final Uuid _uuid;

  static const _prefix = 'kontaa.licence.';
  static const _tokenKey = '${_prefix}token';
  static const _refreshKey = '${_prefix}refresh';
  static const _tokenExpiryKey = '${_prefix}token_expires_at';
  static const _serverTimeKey = '${_prefix}server_time';
  static const _lastLocalKey = '${_prefix}last_local_time';
  static const _lastHeartbeatKey = '${_prefix}last_heartbeat_local';
  static const _intervalKey = '${_prefix}heartbeat_interval';
  static const _graceKey = '${_prefix}heartbeat_grace';
  static const _sequenceKey = '${_prefix}sequence';
  static const _licenceIdKey = '${_prefix}licence_id';
  static const _seatIdKey = '${_prefix}seat_id';
  static const _fingerprintKey = '${_prefix}fingerprint';
  static const _lockKey = '${_prefix}lock';

  static const List<String> _allKeys = [
    _tokenKey,
    _refreshKey,
    _tokenExpiryKey,
    _serverTimeKey,
    _lastLocalKey,
    _lastHeartbeatKey,
    _intervalKey,
    _graceKey,
    _sequenceKey,
    _licenceIdKey,
    _seatIdKey,
    _fingerprintKey,
    _lockKey,
  ];

  DateTime get _now => _clock().toUtc();

  /// Activates [code] and installs the resulting server licence.
  ///
  /// Returns null on success, or the reason the operator needs to see.
  Future<LicenceKeyError?> activate(String code) async {
    final normalized = code.replaceAll(RegExp(r'[^0-9]'), '');
    if (normalized.length != 6) return LicenceKeyError.invalidCode;

    final identity = await school.installIdentity();

    final ServerLicenceSession session;
    try {
      session = await api.activate(
        code: normalized,
        deviceFingerprint: identity.machineId,
        machineId: identity.machineId,
        deviceName: _deviceName(),
        installId: identity.installId,
        appVersion: AppConstants.appVersion,
      );
    } on ServerLicenceUnreachable catch (error) {
      AppLogger.warning('Licence activation server unreachable: $error');
      return LicenceKeyError.serverUnavailable;
    }

    return _install(session, identity.installId, identity.machineId);
  }

  /// Activates this phone from the QR code an activated computer shows.
  ///
  /// The phone joins the computer's licence without taking a seat; the admin
  /// panel lists it under that licence with the computer that paired it.
  Future<LicenceKeyError?> activateFromPairing(String scanned) async {
    final token = PhonePairingCode.tokenFrom(scanned);
    if (token == null) return LicenceKeyError.pairingInvalid;

    final identity = await school.installIdentity();
    final ServerLicenceSession session;
    try {
      session = await api.redeemPairing(
        pairToken: token,
        deviceFingerprint: identity.machineId,
        machineId: identity.machineId,
        deviceName: _deviceName(),
        installId: identity.installId,
        appVersion: AppConstants.appVersion,
      );
    } on ServerLicenceUnreachable catch (error) {
      AppLogger.warning('Phone pairing server unreachable: $error');
      return LicenceKeyError.serverUnavailable;
    }
    return _install(session, identity.installId, identity.machineId);
  }

  /// A QR code this computer can show to activate a phone.
  Future<({PhonePairingTicket? ticket, LicenceKeyError? error})>
  startPhonePairing() async {
    final refresh = await refreshToken();
    if (refresh == null) {
      return (ticket: null, error: LicenceKeyError.reactivationRequired);
    }
    final identity = await school.installIdentity();
    try {
      final ticket = await api.startPairing(
        refreshToken: refresh,
        deviceFingerprint: identity.machineId,
        machineId: identity.machineId,
      );
      if (!ticket.accepted || ticket.token.isEmpty) {
        return (ticket: null, error: _mapError(ticket.error));
      }
      return (ticket: ticket, error: null);
    } on ServerLicenceUnreachable catch (error) {
      AppLogger.warning('Phone pairing server unreachable: $error');
      return (ticket: null, error: LicenceKeyError.serverUnavailable);
    }
  }

  /// Verifies the server's token and stores the licence on this device.
  Future<LicenceKeyError?> _install(
    ServerLicenceSession session,
    String installId,
    String machineId,
  ) async {
    final currentSchool = await school.current();
    if (!session.accepted) {
      return _mapError(session.error);
    }
    final rawToken = session.token;
    if (rawToken == null || rawToken.isEmpty) {
      return LicenceKeyError.serverError;
    }

    final result = await codec.read(
      rawToken,
      expectedSchoolCode: currentSchool?.code,
      machineId: machineId,
    );
    if (!result.isValid) {
      AppLogger.warning('Licence token refused: ${result.message}');
      return result.error ?? LicenceKeyError.badSignature;
    }

    final token = result.token!;
    final now = _now;
    final existing = await licences.current();
    final licence = Licence(
      id: existing?.id ?? _uuid.v4(),
      key: '',
      payload: token.payload,
      signature: token.signature,
      activatedAt: existing?.activatedAt ?? now,
      installId: installId,
      machineId: machineId,
      lastValidatedAt: now,
      source: LicenceSource.server,
    );
    await licences.install(licence);
    await _writeSession(session: session, token: token, now: now, sequence: 1);
    AppLogger.success(
      'Server licence ${token.payload.licenceId} activated until '
      '${token.payload.expiresAt.toIso8601String()}',
    );
    return null;
  }

  /// Refreshes the token when the interval has elapsed.
  ///
  /// Returns null when there is nothing to apply (no server licence, not due,
  /// or the server was unreachable). A positive refusal returns a locked
  /// [LicenceState] the caller should apply immediately.
  Future<LicenceState?> heartbeatIfDue({bool force = false}) async {
    final licence = await licences.current();
    if (licence == null || !licence.isServerLicence) return null;

    final refresh = await secrets.read(_refreshKey);
    if (refresh == null || refresh.isEmpty) return null;

    final interval = await _readInt(
      _intervalKey,
      AppConstants.licenceHeartbeatIntervalSeconds,
    );
    final lastHeartbeat = await _readDate(_lastHeartbeatKey);
    final now = _now;
    final identity = await school.installIdentity();
    final storedFingerprint = await secrets.read(_fingerprintKey);
    final hardwareChanged =
        storedFingerprint != null &&
        storedFingerprint.isNotEmpty &&
        storedFingerprint != identity.machineId;
    final dueAt = lastHeartbeat?.add(Duration(seconds: interval));
    if (!force &&
        !hardwareChanged &&
        dueAt != null &&
        now.isBefore(
          dueAt.subtract(
            const Duration(seconds: AppConstants.licenceClockSkewSeconds),
          ),
        )) {
      return null;
    }

    final ServerLicenceSession session;
    try {
      session = await api.heartbeat(
        refreshToken: refresh,
        deviceFingerprint: identity.machineId,
        machineId: identity.machineId,
        appVersion: AppConstants.appVersion,
      );
    } on ServerLicenceUnreachable catch (error) {
      AppLogger.info('Licence heartbeat skipped (server unreachable): $error');
      return null;
    }

    if (!session.accepted) {
      final code = session.error?.trim() ?? '';
      if (!_lockingRefusals.contains(code)) {
        // A refusal this build cannot interpret (or the server reporting its
        // own fault as `server_error`) says nothing about whether the licence
        // is still valid, so it must not lock it. Retry at the next interval;
        // the offline guard still applies in the meantime.
        AppLogger.warning(
          'Licence heartbeat refused with "$code"; keeping the current '
          'licence and retrying at the next interval.',
        );
        return null;
      }
      final error = _mapError(code);
      await _writeLock(error);
      return _lockedState(licence, error);
    }

    final rawToken = session.token;
    if (rawToken == null || rawToken.isEmpty) {
      await _writeLock(LicenceKeyError.serverError);
      return _lockedState(licence, LicenceKeyError.serverError);
    }
    final result = await codec.read(
      rawToken,
      expectedSchoolCode: licence.payload.schoolCode,
      machineId: identity.machineId,
    );
    if (!result.isValid) {
      final error = result.error ?? LicenceKeyError.badSignature;
      await _writeLock(error);
      return _lockedState(licence, error);
    }

    final token = result.token!;
    final updated = licence.copyWith(
      payload: token.payload,
      signature: token.signature,
      lastValidatedAt: now,
      source: LicenceSource.server,
    );
    await licences.install(updated);

    final previous = await _readInt(_sequenceKey, 0);
    await _writeSession(
      session: session,
      token: token,
      now: now,
      sequence: previous + 1,
    );
    AppLogger.info('Licence heartbeat accepted (sequence ${previous + 1})');
    return null;
  }

  /// Applies the offline rules on top of the normal evaluator.
  ///
  /// The evaluator owns the licence term. This guard owns the *token* term:
  /// a stolen database cannot run forever, a clock wound back is noticed, and
  /// a server refusal sticks until a successful check-in.
  Future<LicenceState> guard(
    Licence licence,
    LicenceState base, {
    DateTime? now,
  }) async {
    final current = now?.toUtc() ?? _now;
    final locked = await _readLock();
    if (locked != null) return _lockedState(licence, locked);

    final rawToken = await secrets.read(_tokenKey);
    if (rawToken == null || rawToken.isEmpty) {
      return _invalid(licence, LicenceKeyError.reactivationRequired);
    }

    final identity = await school.installIdentity();
    final result = await codec.read(
      rawToken,
      expectedSchoolCode: licence.payload.schoolCode,
      machineId: identity.machineId,
    );
    if (!result.isValid) {
      return _invalid(licence, result.error ?? LicenceKeyError.badSignature);
    }
    final token = result.token!;

    final tolerance = const Duration(
      seconds: AppConstants.licenceClockSkewSeconds,
    );
    final lastLocal = await _readDate(_lastLocalKey);
    if (lastLocal != null && current.isBefore(lastLocal.subtract(tolerance))) {
      return _invalid(licence, LicenceKeyError.clockChanged);
    }
    final lastServer = await _readDate(_serverTimeKey);
    if (lastServer != null &&
        current.isBefore(lastServer.subtract(tolerance))) {
      return _invalid(licence, LicenceKeyError.clockChanged);
    }

    final tokenExpiry =
        await _readDate(_tokenExpiryKey) ?? token.expiresAt.toUtc();
    if (current.isAfter(tokenExpiry.add(tolerance))) {
      return _invalid(licence, LicenceKeyError.offlineTooLong);
    }

    final interval = await _readInt(
      _intervalKey,
      AppConstants.licenceHeartbeatIntervalSeconds,
    );
    final grace = await _readInt(
      _graceKey,
      AppConstants.licenceHeartbeatGraceSeconds,
    );
    final lastHeartbeat = await _readDate(_lastHeartbeatKey);
    if (lastHeartbeat != null &&
        current.isAfter(
          lastHeartbeat.add(Duration(seconds: interval + grace)).add(tolerance),
        )) {
      return _invalid(licence, LicenceKeyError.offlineTooLong);
    }

    return base;
  }

  /// The refresh token of the active server licence, if any. Sent with a
  /// renewal payment so the server extends this licence instead of issuing a
  /// new one.
  Future<String?> refreshToken() async {
    final licence = await licences.current();
    if (licence == null || !licence.isServerLicence) return null;
    final value = await secrets.read(_refreshKey);
    return (value == null || value.isEmpty) ? null : value;
  }

  /// Removes token and heartbeat state. Called when the licence is removed.
  Future<void> clear() async {
    for (final key in _allKeys) {
      await secrets.delete(key);
    }
  }

  Future<void> _writeSession({
    required ServerLicenceSession session,
    required ServerLicenceToken token,
    required DateTime now,
    required int sequence,
  }) async {
    final interval =
        session.heartbeatIntervalSeconds ??
        AppConstants.licenceHeartbeatIntervalSeconds;
    final grace =
        session.heartbeatGraceSeconds ??
        AppConstants.licenceHeartbeatGraceSeconds;
    final serverTime = session.serverTime ?? token.serverTime;
    final tokenExpiry = session.tokenExpiresAt ?? token.expiresAt;

    await Future.wait([
      secrets.write(_tokenKey, session.token ?? ''),
      secrets.write(_refreshKey, session.refreshToken ?? ''),
      secrets.write(_tokenExpiryKey, tokenExpiry.toUtc().toIso8601String()),
      secrets.write(_serverTimeKey, serverTime.toUtc().toIso8601String()),
      secrets.write(_lastLocalKey, now.toUtc().toIso8601String()),
      secrets.write(_lastHeartbeatKey, now.toUtc().toIso8601String()),
      secrets.write(_intervalKey, '$interval'),
      secrets.write(_graceKey, '$grace'),
      secrets.write(_sequenceKey, '$sequence'),
      secrets.write(_licenceIdKey, token.payload.licenceId),
      secrets.write(_seatIdKey, token.seatId),
      secrets.write(_fingerprintKey, token.deviceFingerprint),
      secrets.delete(_lockKey),
    ]);
  }

  Future<LicenceKeyError?> _readLock() async {
    final name = await secrets.read(_lockKey);
    if (name == null || name.isEmpty) return null;
    for (final value in LicenceKeyError.values) {
      if (value.name == name) return value;
    }
    return LicenceKeyError.reactivationRequired;
  }

  Future<void> _writeLock(LicenceKeyError error) async {
    await secrets.write(_lockKey, error.name);
  }

  Future<DateTime?> _readDate(String key) async {
    final value = await secrets.read(key);
    if (value == null || value.isEmpty) return null;
    return DateTime.tryParse(value)?.toUtc();
  }

  Future<int> _readInt(String key, int fallback) async {
    final value = await secrets.read(key);
    return int.tryParse(value ?? '') ?? fallback;
  }

  LicenceState _lockedState(Licence licence, LicenceKeyError error) {
    final status = switch (error) {
      LicenceKeyError.expired => LicenseStatus.expired,
      LicenceKeyError.offlineTooLong ||
      LicenceKeyError.reactivationRequired => LicenseStatus.invalid,
      _ => LicenseStatus.invalid,
    };
    return LicenceState(
      status: status,
      daysRemaining: 0,
      graceDaysUsed: 0,
      graceDaysRemaining: 0,
      payload: licence.payload,
      message: error.message,
    );
  }

  LicenceState _invalid(Licence licence, LicenceKeyError error) =>
      _lockedState(licence, error);

  /// Refusals that say the licence or this device is no longer usable, so a
  /// heartbeat that receives one locks the app until reactivation. Anything
  /// else (including `server_error` and codes added after this build) is a
  /// server-side fault and must not lock a licence that is still valid.
  static const Set<String> _lockingRefusals = {
    'invalid_refresh',
    'not_found',
    'licence_expired',
    'licence_revoked',
    'licence_suspended',
    'licence_not_yet_valid',
    'device_revoked',
    'device_mismatch',
    'device_pending_approval',
  };

  static LicenceKeyError _mapError(String? code) => switch (code) {
    'invalid_code' || 'malformed_code' => LicenceKeyError.invalidCode,
    'code_used' => LicenceKeyError.codeUsed,
    'code_revoked' => LicenceKeyError.revoked,
    'seat_limit_reached' => LicenceKeyError.seatLimitReached,
    'device_already_activated' => LicenceKeyError.deviceAlreadyActivated,
    'licence_expired' => LicenceKeyError.expired,
    'licence_revoked' => LicenceKeyError.revoked,
    'licence_suspended' => LicenceKeyError.suspended,
    'licence_not_yet_valid' => LicenceKeyError.notYetValid,
    'device_revoked' => LicenceKeyError.revoked,
    'device_mismatch' => LicenceKeyError.deviceMismatch,
    'device_pending_approval' => LicenceKeyError.devicePending,
    'invalid_refresh' => LicenceKeyError.reactivationRequired,
    'rate_limited' => LicenceKeyError.rateLimited,
    'not_found' => LicenceKeyError.serverError,
    'pairing_invalid' => LicenceKeyError.pairingInvalid,
    'pairing_expired' => LicenceKeyError.pairingExpired,
    'phone_limit_reached' => LicenceKeyError.phoneLimitReached,
    'not_a_computer' => LicenceKeyError.notAComputer,
    _ => LicenceKeyError.serverError,
  };

  /// How the admin panel names this device: its platform, and the computer's
  /// own name where the platform has a meaningful one.
  String _deviceName() {
    final String platform;
    if (Platform.isAndroid) {
      platform = 'Android phone';
    } else if (Platform.isIOS) {
      platform = 'iPhone';
    } else if (Platform.isWindows) {
      platform = 'Windows';
    } else if (Platform.isMacOS) {
      platform = 'Mac';
    } else if (Platform.isLinux) {
      platform = 'Linux';
    } else {
      platform = 'Kontaa device';
    }
    if (Platform.isAndroid || Platform.isIOS) return platform;
    try {
      final host = Platform.localHostname.trim();
      return host.isEmpty || host == 'localhost'
          ? platform
          : '$platform · $host';
    } on Object {
      return platform;
    }
  }
}
