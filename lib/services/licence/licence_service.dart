import 'package:uuid/uuid.dart';

import '../../core/config/constants.dart';
import '../../core/logging/app_logger.dart';
import '../../data/local/dao/licence_dao.dart';
import '../../data/local/dao/school_dao.dart';
import '../../domain/enums.dart';
import '../../domain/models/licence.dart';
import 'licence_codec.dart';
import 'licence_evaluator.dart';
import 'offline_licence.dart';
import 'server_licence_api.dart';
import 'server_licence_runtime.dart';

/// Outcome of an activation attempt.
class LicenceActivationResult {
  const LicenceActivationResult.success(this.state)
    : error = null,
      succeeded = true;

  const LicenceActivationResult.failure(LicenceKeyError this.error)
    : state = null,
      succeeded = false;

  final bool succeeded;
  final LicenceState? state;
  final LicenceKeyError? error;

  String get message => state?.message ?? error?.message ?? '';
}

/// Optional online confirmation with the licence server.
///
/// Activation works fully offline; this only refreshes the picture when a
/// connection happens to be available. A failure here must never stop a school
/// from working — see [LicenceService.refreshFromServer].
abstract class LicenceValidationClient {
  /// Returns the nonce the server issued, or null when it could not be reached.
  Future<LicenceValidationResponse> validate({
    required String licenceKey,
    required String schoolCode,
    required String installId,
    required String machineId,
    required String appVersion,
  });
}

/// Response from the licence server.
class LicenceValidationResponse {
  const LicenceValidationResponse({
    required this.reachable,
    this.accepted = false,
    this.nonce,
    this.graceDays,
    this.message = '',
    this.serverVersion,
  });

  const LicenceValidationResponse.unreachable(String reason)
    : reachable = false,
      accepted = false,
      nonce = null,
      graceDays = null,
      message = reason,
      serverVersion = null;

  final bool reachable;
  final bool accepted;
  final String? nonce;
  final int? graceDays;
  final String message;
  final String? serverVersion;
}

/// Activation, storage and evaluation of the school's licence.
///
/// This is the single place that decides whether the app may write. Everything
/// else asks [LicenceState.allowsWrite].
class LicenceService {
  LicenceService({
    required this.licences,
    required this.school,
    required this.codec,
    this.offlineCodec,
    this.hmacEnabled = true,
    this.evaluator = const LicenceEvaluator(),
    this.validationClient,
    this.serverRuntime,
    Uuid? uuid,
    DateTime Function()? clock,
  }) : _uuid = uuid ?? const Uuid(),
       _clock = clock ?? DateTime.now;

  /// Storage for the installed licence.
  final LicenceDao licences;

  /// School details and the installation identity the licence binds to.
  final SchoolDao school;

  /// Reads and verifies licence keys.
  final LicenceCodec codec;

  /// Whether the legacy shared-secret keys are accepted.
  ///
  /// False in a build compiled without `RSSMS_LICENCE_SECRET`: the placeholder
  /// secret would verify nothing real, and refusing it loudly is better than a
  /// start-up crash that keeps a school from opening its own stock records.
  /// Offline Ed25519 keys keep working either way.
  final bool hmacEnabled;

  /// Verifies Ed25519 keys issued by `rssms-license`, entirely offline.
  ///
  /// Null when the public key asset is unavailable, in which case only the
  /// older [codec] keys can be activated.
  final OfflineLicenceCodec? offlineCodec;

  /// Decides what a licence permits right now.
  final LicenceEvaluator evaluator;

  /// Optional online confirmation. Null means activation is purely local.
  final LicenceValidationClient? validationClient;

  /// Server-managed activation and heartbeat. Null in builds/tests that only
  /// exercise offline keys.
  final ServerLicenceRuntime? serverRuntime;

  final Uuid _uuid;
  final DateTime Function() _clock;

  /// The stored licence, if any. Used by the licence screen for details.
  Future<Licence?> installed() => licences.current();

  /// Current state, with the machine and school binding re-checked.
  ///
  /// Called on start-up and before any write that matters, so a licence moved
  /// to another computer stops working immediately rather than at expiry.
  Future<LicenceState> currentState() async {
    final licence = await licences.current();
    if (licence == null) return const LicenceState.unlicensed();

    final identity = await school.installIdentity();
    final currentSchool = await school.current();

    final state = evaluator.validateBinding(
      licence,
      schoolCode: currentSchool?.code ?? licence.payload.schoolCode,
      machineId: identity.machineId,
      now: _clock(),
    );

    if (licence.isServerLicence && serverRuntime != null) {
      return serverRuntime!.guard(licence, state, now: _clock());
    }
    return state;
  }

  /// Evaluates a licence without the binding checks — used by tests and by the
  /// "what happens when this expires" preview on the licence screen.
  LicenceState evaluate(Licence? licence) =>
      evaluator.evaluate(licence, now: _clock());

  /// Activates [key] on this installation.
  ///
  /// Replaces any previous licence: a school renewing early should not have to
  /// deactivate first.
  Future<LicenceActivationResult> activate(String key) async {
    final identity = await school.installIdentity();
    final currentSchool = await school.current();

    // Offline keys are self-verifying and never call home; anything else goes
    // through the older codec, which may then confirm online as before.
    final offline = offlineCodec;
    final isOfflineKey =
        offline != null && OfflineLicenceCodec.looksLikeOfflineKey(key);

    final LicenceKeyResult result;
    if (isOfflineKey) {
      result = await offline.read(
        key,
        // Only enforce the school once onboarding has recorded one.
        expectedSchoolCode: currentSchool?.code,
        machineId: identity.machineId,
      );
    } else if (!hmacEnabled) {
      AppLogger.warning(
        'Licence activation refused: HMAC keys are disabled in this build',
      );
      return const LicenceActivationResult.failure(LicenceKeyError.offlineOnly);
    } else {
      result = codec.read(
        key,
        expectedSchoolCode: currentSchool?.code,
        machineId: identity.machineId,
      );
    }

    if (!result.isValid) {
      AppLogger.warning('Licence activation refused: ${result.error?.name}');
      return LicenceActivationResult.failure(result.error!);
    }

    final now = _clock().toUtc();
    final payload = result.payload!;
    final licence = Licence(
      id: _uuid.v4(),
      key: key.trim(),
      payload: payload,
      signature: result.signature!,
      activatedAt: now,
      installId: identity.installId,
      machineId: identity.machineId,
    );

    await licences.install(licence);
    if (serverRuntime != null) await serverRuntime!.clear();
    AppLogger.success(
      payload.isLifetime
          ? 'Licence ${payload.licenceId} activated (lifetime)'
          : 'Licence ${payload.licenceId} activated until '
                '${payload.expiresAt.toIso8601String()}',
    );

    // An offline key has no server to confirm against, and asking would only
    // produce a pointless network error in the log.
    if (!isOfflineKey) {
      // Online confirmation is best-effort and awaited on purpose: a detached
      // future here would keep writing to the database after the caller has
      // moved on (and after a test's teardown), which is a race the app does
      // not need.
      await _confirmOnline();
    }

    return LicenceActivationResult.success(await currentState());
  }

  /// Activates a six-digit code issued by the server.
  ///
  /// Unlike [activate], this is not offline: the server claims a seat, binds it
  /// to this machine, and returns a short-lived Ed25519 token. The token is
  /// verified locally before anything is stored.
  Future<LicenceActivationResult> activateWithCode(String code) async {
    final runtime = serverRuntime;
    if (runtime == null) {
      return const LicenceActivationResult.failure(
        LicenceKeyError.serverUnavailable,
      );
    }
    final error = await runtime.activate(code);
    if (error != null) return LicenceActivationResult.failure(error);
    return LicenceActivationResult.success(await currentState());
  }

  /// Activates this phone from the QR code shown on an activated computer.
  Future<LicenceActivationResult> activateFromPairing(String scanned) async {
    final runtime = serverRuntime;
    if (runtime == null) {
      return const LicenceActivationResult.failure(
        LicenceKeyError.serverUnavailable,
      );
    }
    final error = await runtime.activateFromPairing(scanned);
    if (error != null) return LicenceActivationResult.failure(error);
    return LicenceActivationResult.success(await currentState());
  }

  /// A one-time QR code this computer shows to activate a phone.
  Future<({PhonePairingTicket? ticket, LicenceKeyError? error})>
  startPhonePairing() async {
    final runtime = serverRuntime;
    if (runtime == null) {
      return (ticket: null, error: LicenceKeyError.serverUnavailable);
    }
    return runtime.startPhonePairing();
  }

  /// Checks in with the licence server when the heartbeat is due.
  ///
  /// Returns the current state. A positive refusal (revoked, suspended, moved
  /// to another machine) is reflected immediately; a network failure leaves the
  /// locally stored licence untouched.
  Future<LicenceState> heartbeat() async {
    final runtime = serverRuntime;
    if (runtime == null) return currentState();
    final locked = await runtime.heartbeatIfDue();
    if (locked != null) return locked;
    return currentState();
  }

  /// The server licence's refresh token, used to renew it by payment.
  Future<String?> serverRefreshToken() async =>
      serverRuntime?.refreshToken() ?? Future.value(null);

  /// Checks in at once, so a renewal paid a moment ago shows its new expiry.
  Future<LicenceState> refreshAfterPayment() async {
    final runtime = serverRuntime;
    if (runtime == null) return currentState();
    final locked = await runtime.heartbeatIfDue(force: true);
    return locked ?? currentState();
  }

  /// Removes the licence from this computer.
  Future<void> deactivate() async {
    await licences.clear();
    if (serverRuntime != null) await serverRuntime!.clear();
    AppLogger.info('Licence removed from this installation');
  }

  /// Asks the server whether this key is still good.
  ///
  /// Returns the current state unchanged when there is no client, no licence or
  /// no connection — a school must never lose access to its own data because a
  /// server was down.
  Future<LicenceState> refreshFromServer() async {
    final client = validationClient;
    final licence = await licences.current();
    if (client == null || licence == null) return currentState();

    final identity = await school.installIdentity();
    final response = await client.validate(
      licenceKey: licence.key,
      schoolCode: licence.payload.schoolCode,
      installId: identity.installId,
      machineId: identity.machineId,
      appVersion: AppConstants.appVersion,
    );

    if (!response.reachable) {
      AppLogger.info(
        'Licence server unreachable (${response.message}); '
        'keeping the locally stored licence.',
      );
      return currentState();
    }

    if (!response.accepted) {
      // The server positively refused the key: it was revoked or moved on.
      AppLogger.warning('Licence refused by server: ${response.message}');
      return LicenceState(
        status: LicenseStatus.invalid,
        daysRemaining: 0,
        graceDaysUsed: 0,
        graceDaysRemaining: 0,
        payload: licence.payload,
        message: response.message.isEmpty
            ? 'The licence server rejected this licence.'
            : response.message,
      );
    }

    await licences.recordValidation(
      validatedAt: _clock(),
      serverNonce: response.nonce,
    );
    return currentState();
  }

  Future<void> _confirmOnline() async {
    try {
      await refreshFromServer();
    } on Object catch (error) {
      // Activation already succeeded locally; a network error changes nothing.
      AppLogger.debug('Post-activation licence refresh failed: $error');
    }
  }
}
