import 'dart:io' show Platform;

import '../../core/config/constants.dart';
import '../../core/logging/app_logger.dart';
import '../../data/local/dao/school_dao.dart';
import '../../domain/enums.dart';
import '../../domain/models/licence.dart';
import '../../domain/models/school.dart';
import '../auth/auth_tokens.dart';
import 'activation_api.dart';

/// How long a confirmed activation keeps the app writable without a network.
const Duration activationOfflineGrace = Duration(days: 14);

/// Warn from this point so a school reconnects before the grace ends.
const Duration activationOfflineWarning = Duration(days: 7);

/// Minimum gap between background check-ins.
const Duration activationHeartbeatInterval = Duration(hours: 1);

const String _activeKey = 'licence.activation.active';
const String _seatsKey = 'licence.activation.seats';
const String _usedKey = 'licence.activation.used';
const String _schoolCodeKey = 'licence.activation.school_code';
const String _checkedAtKey = 'licence.activation.checked_at';
const String _reasonKey = 'licence.activation.reason';
const String _planKey = 'licence.activation.plan';

/// The last activation answer this computer received.
class ActivationStatus {
  const ActivationStatus({
    required this.active,
    required this.seats,
    required this.used,
    required this.schoolCode,
    required this.reason,
    required this.checkedAt,
    required this.expired,
  });

  final bool active;
  final int seats;
  final int used;
  final String schoolCode;
  final String reason;
  final DateTime? checkedAt;

  /// True when the cached confirmation is older than [activationOfflineGrace].
  final bool expired;

  Duration get sinceCheck => checkedAt == null
      ? Duration.zero
      : DateTime.now().toUtc().difference(checkedAt!);

  int get offlineDaysRemaining {
    final left = activationOfflineGrace - sinceCheck;
    return left.isNegative ? 0 : left.inDays;
  }
}

/// The result of one check-in attempt.
class ActivationCheckInResult {
  const ActivationCheckInResult({
    required this.state,
    required this.reachable,
    this.message = '',
  });

  final LicenceState state;
  final bool reachable;
  final String message;
}

/// Activation by school account, with a cached 14-day offline window.
///
/// There is no code to type: the app asks the licensing service whether this
/// school is active and whether this computer holds a seat. The answer is
/// cached so a school keeps writing through a normal internet outage.
class ActivationLicenceService {
  ActivationLicenceService({
    required this.school,
    required this.api,
    DateTime Function()? clock,
    Future<void> Function(Duration)? wait,
  }) : _clock = clock ?? DateTime.now,
       _wait = wait ?? Future<void>.delayed;

  final SchoolDao school;
  final ActivationChecker api;
  final DateTime Function() _clock;
  final Future<void> Function(Duration) _wait;

  /// The freshest state, preferring a valid offline cache.
  Future<LicenceState> currentState() async {
    final cache = await _readCache();
    if (cache != null && cache.active && !_expired(cache)) {
      return _stateFromCache(cache);
    }
    final result = await checkIn();
    return result.state;
  }

  /// What is installed, without contacting the network.
  Future<LicenceState> installed() async {
    final cache = await _readCache();
    return cache == null
        ? const LicenceState.unlicensed()
        : _stateFromCache(cache);
  }

  /// The last answer, for the licence screen.
  Future<ActivationStatus?> activationStatus() async {
    final cache = await _readCache();
    if (cache == null) return null;
    return ActivationStatus(
      active: cache.active,
      seats: cache.seats,
      used: cache.used,
      schoolCode: cache.schoolCode,
      reason: cache.reason,
      checkedAt: cache.checkedAt,
      expired: cache.active && _expired(cache),
    );
  }

  /// Force a check-in and cache the answer.
  Future<ActivationCheckInResult> checkIn() async {
    final current = await school.current();
    final token = (await school.setting(AuthStorageKeys.token))?.trim() ?? '';
    if (token.isEmpty) {
      const message =
          'Sign in with the school account so this computer can be activated.';
      return ActivationCheckInResult(
        state: _unlicensedState(message),
        reachable: false,
        message: message,
      );
    }
    if (current == null || current.code.trim().isEmpty) {
      const message =
          'Finish setting up the school before activating this computer.';
      return ActivationCheckInResult(
        state: _unlicensedState(message),
        reachable: false,
        message: message,
      );
    }

    final identity = await school.installIdentity();
    final cached = await _readCache();
    final userId = (await school.setting(AuthStorageKeys.userId)) ?? '';
    try {
      final response = await api.checkIn(
        token: token,
        userId: userId,
        schoolCode: current.code,
        installId: identity.installId,
        machineId: identity.machineId,
        deviceLabel: _deviceLabel(),
        appVersion: AppConstants.appVersion,
        kind: _deviceKind(),
      );
      await _writeCache(response, schoolCode: current.code);
      return ActivationCheckInResult(
        state: _stateFromResponse(response, school: current),
        reachable: true,
        message: response.message,
      );
    } on Object catch (error) {
      AppLogger.warning('Licence check-in failed: $error');
      const message =
          'Could not confirm the school licence. Check the connection and try again.';
      final state = cached == null
          ? _unlicensedState(message)
          : await _stateFromCache(cached);
      return ActivationCheckInResult(
        state: state,
        reachable: false,
        message: message,
      );
    }
  }

  /// Called on the background heartbeat; at most once an hour.
  Future<LicenceState> heartbeat() async {
    final cache = await _readCache();
    if (cache != null && cache.checkedAt != null) {
      final age = _clock().toUtc().difference(cache.checkedAt!);
      if (age >= Duration.zero && age < activationHeartbeatInterval) {
        return _stateFromCache(cache);
      }
    }
    final result = await checkIn();
    return result.state;
  }

  /// Waits for the payment webhook to activate the school, then re-checks.
  ///
  /// The callback usually lands within a few seconds. Polling stops as soon as
  /// the computer is active, or after [timeout], so a slow gateway does not
  /// leave the sheet spinning forever.
  Future<LicenceState> refreshAfterPayment({
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final deadline = _clock().toUtc().add(timeout);
    ActivationCheckInResult? last;
    while (true) {
      last = await checkIn();
      if (last.state.allowsWrite || !last.reachable) return last.state;
      if (!_clock().toUtc().isBefore(deadline)) return last.state;
      await _wait(const Duration(seconds: 3));
    }
  }

  bool _expired(_ActivationCache cache) {
    final checkedAt = cache.checkedAt;
    if (checkedAt == null) return true;
    final age = _clock().toUtc().difference(checkedAt);
    return age.isNegative || age >= activationOfflineGrace;
  }

  Future<LicenceState> _stateFromCache(_ActivationCache cache) async {
    final current = await school.current();
    if (!cache.active || cache.checkedAt == null) {
      return _inactiveState(cache);
    }
    final now = _clock().toUtc();
    final age = now.difference(cache.checkedAt!);
    final expired = age.isNegative || age >= activationOfflineGrace;
    final remaining = activationOfflineGrace - age;
    final expiresAt = cache.checkedAt!.add(activationOfflineGrace);
    final schoolCode = cache.schoolCode.isEmpty
        ? current?.code ?? ''
        : cache.schoolCode;
    final payload = LicencePayload(
      licenceId: 'activation-$schoolCode',
      schoolCode: schoolCode,
      schoolName: current?.name ?? 'Your school',
      plan: LicencePlan.fromStorage(cache.plan),
      seats: cache.seats,
      issuedAt: cache.checkedAt!,
      expiresAt: expiresAt,
      durationLabel: 'offline activation',
      issuedTo: current?.headTeacherName ?? '',
    );
    final days = remaining.isNegative ? 0 : remaining.inDays;
    final message = expired
        ? 'Reconnect to confirm this computer is still activated.'
        : days <= activationOfflineWarning.inDays
        ? 'Activated. Reconnect within $days day${days == 1 ? '' : 's'} '
              'to keep writing.'
        : 'Activated. This computer works offline for $days more days.';
    return LicenceState(
      status: expired ? LicenseStatus.invalid : LicenseStatus.active,
      daysRemaining: days,
      graceDaysUsed: 0,
      graceDaysRemaining: days,
      payload: payload,
      message: message,
      cachedActivation: !expired,
    );
  }

  LicenceState _stateFromResponse(
    ActivationCheckIn response, {
    required School school,
  }) {
    if (!response.active) {
      return _inactiveState(
        _ActivationCache(
          active: false,
          seats: response.seats,
          used: response.used,
          schoolCode: response.schoolCode.isEmpty
              ? school.code
              : response.schoolCode,
          checkedAt: _clock().toUtc(),
          reason: response.reason,
          plan: response.plan,
        ),
        message: response.message,
      );
    }
    final now = _clock().toUtc();
    final expiresAt = now.add(activationOfflineGrace);
    final payload = LicencePayload(
      licenceId:
          'activation-${response.schoolCode.isEmpty ? school.code : response.schoolCode}',
      schoolCode: response.schoolCode.isEmpty
          ? school.code
          : response.schoolCode,
      schoolName: school.name,
      plan: LicencePlan.fromStorage(response.plan),
      seats: response.seats,
      issuedAt: now,
      expiresAt: expiresAt,
      durationLabel: 'offline activation',
      issuedTo: school.headTeacherName,
    );
    return LicenceState(
      status: LicenseStatus.active,
      daysRemaining: activationOfflineGrace.inDays,
      graceDaysUsed: 0,
      graceDaysRemaining: activationOfflineGrace.inDays,
      payload: payload,
      message: response.message.isEmpty
          ? 'Activated. This computer works offline for '
                '${activationOfflineGrace.inDays} days.'
          : response.message,
      cachedActivation: true,
    );
  }

  LicenceState _unlicensedState(String message) => LicenceState(
    status: LicenseStatus.unlicensed,
    daysRemaining: 0,
    graceDaysUsed: 0,
    graceDaysRemaining: 0,
    message: message,
  );

  LicenceState _inactiveState(_ActivationCache cache, {String message = ''}) {
    final seats = cache.seats;
    final used = cache.used;
    final text = message.isNotEmpty
        ? message
        : switch (cache.reason) {
            'seat_limit' =>
              seats > 0
                  ? 'All $seats seat${seats == 1 ? '' : 's'} are in use '
                        '($used active). Ask your school administrator to free '
                        'a seat.'
                  : 'All seats are in use. Ask your school administrator to '
                        'free a seat.',
            'inactive' =>
              'This school licence is not active. Ask your administrator to '
                  'complete payment.',
            'revoked' =>
              'This computer was removed from the school licence. Ask your '
                  'administrator to activate it again.',
            'school_not_found' =>
              'The school account is not linked to a licence. Ask your '
                  'administrator to finish setup.',
            _ =>
              'This computer is not activated. Ask your school administrator '
                  'to activate it.',
          };
    return LicenceState(
      status:
          cache.reason == 'seat_limit' ||
              cache.reason == 'revoked' ||
              cache.reason == 'school_not_found' ||
              cache.reason == 'inactive' ||
              cache.reason == 'unlicensed'
          ? LicenseStatus.invalid
          : LicenseStatus.unlicensed,
      daysRemaining: 0,
      graceDaysUsed: 0,
      graceDaysRemaining: 0,
      message: text,
    );
  }

  Future<_ActivationCache?> _readCache() async {
    final settings = await school.allSettings();
    final rawActive = settings[_activeKey];
    final checkedAt = DateTime.tryParse(settings[_checkedAtKey] ?? '');
    if (rawActive == null || checkedAt == null) return null;
    return _ActivationCache(
      active: rawActive == '1',
      seats: int.tryParse(settings[_seatsKey] ?? '') ?? 0,
      used: int.tryParse(settings[_usedKey] ?? '') ?? 0,
      schoolCode: settings[_schoolCodeKey] ?? '',
      checkedAt: checkedAt.toUtc(),
      reason: settings[_reasonKey] ?? '',
      plan: settings[_planKey] ?? '',
    );
  }

  Future<void> _writeCache(
    ActivationCheckIn response, {
    required String schoolCode,
  }) async {
    final checkedAt = _clock().toUtc();
    final code = response.schoolCode.isEmpty ? schoolCode : response.schoolCode;
    await school.putSetting(_activeKey, response.active ? '1' : '0');
    await school.putSetting(_seatsKey, '${response.seats}');
    await school.putSetting(_usedKey, '${response.used}');
    await school.putSetting(_schoolCodeKey, code);
    await school.putSetting(_checkedAtKey, checkedAt.toIso8601String());
    await school.putSetting(_reasonKey, response.active ? '' : response.reason);
  }

  static String _deviceLabel() {
    try {
      final host = Platform.localHostname.trim();
      return host.isEmpty ? 'This computer' : host;
    } on Object {
      return 'This computer';
    }
  }

  static String _deviceKind() {
    try {
      if (Platform.isAndroid || Platform.isIOS) return 'phone';
    } on Object {
      // A platform without `dart:io` details is treated as a computer.
    }
    return 'computer';
  }
}

class _ActivationCache {
  const _ActivationCache({
    required this.active,
    required this.seats,
    required this.used,
    required this.schoolCode,
    required this.checkedAt,
    required this.reason,
    required this.plan,
  });

  final bool active;
  final int seats;
  final int used;
  final String schoolCode;
  final DateTime? checkedAt;
  final String reason;
  final String plan;
}
