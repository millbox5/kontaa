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

    return evaluator.validateBinding(
      licence,
      schoolCode: currentSchool?.code ?? licence.payload.schoolCode,
      machineId: identity.machineId,
      now: _clock(),
    );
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

  /// Removes the licence from this computer.
  Future<void> deactivate() async {
    await licences.clear();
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
