import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';

import '../../core/logging/app_logger.dart';
import '../../domain/models/licence.dart';
import 'licence_codec.dart';
import 'licence_evaluator.dart';
import 'licence_service.dart';
import 'offline_licence.dart';

/// Path of the bundled Ed25519 public key, inside the app's asset bundle.
const String licencePublicKeyAsset = 'assets/keys/public.pem';

/// Verifies licence keys with the build-time secret.
final licenceCodecProvider = Provider<LicenceCodec>((ref) {
  final config = ref.watch(appConfigProvider);
  return LicenceCodec(secret: config.licenceSecret);
});

/// Verifies offline Ed25519 keys issued by `tools/rssms-license`.
///
/// Reads the public key once at start-up. A failure here only disables offline
/// keys — the older HMAC keys keep working — so it is reported rather than
/// thrown, and never blocks the app from opening.
final offlineLicenceCodecProvider = FutureProvider<OfflineLicenceCodec?>((
  ref,
) async {
  try {
    final pem = await rootBundle.loadString(licencePublicKeyAsset);
    if (pem.trim().isEmpty) return null;
    return OfflineLicenceCodec(publicKeyPem: pem);
  } on Object catch (error) {
    // Most likely a build that forgot the asset; activating an offline key
    // will explain itself when someone tries.
    AppLogger.error('Offline licence public key unavailable: $error');
    return null;
  }
});

/// Activation, storage and evaluation of the installed licence.
final licenceServiceProvider = FutureProvider<LicenceService>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  return LicenceService(
    licences: data.licences,
    school: data.school,
    codec: ref.watch(licenceCodecProvider),
    offlineCodec: await ref.watch(offlineLicenceCodecProvider.future),
    hmacEnabled: ref.watch(_hmacEnabledProvider),
    evaluator: const LicenceEvaluator(),
  );
});

/// The current licence state, re-evaluated whenever it is invalidated.
///
/// Screens call `ref.invalidate(licenceStateProvider)` after an activation so
/// the banner and the write gate pick up the change immediately.
final licenceStateProvider = FutureProvider<LicenceState>((ref) async {
  final service = await ref.watch(licenceServiceProvider.future);
  return service.currentState();
});

/// Whether this build carries a real signing secret.
///
/// A placeholder secret verifies nothing, so the shared-secret scheme is simply
/// unavailable: the build loses a capability instead of refusing to start.
final _hmacEnabledProvider = Provider<bool>((ref) {
  return !ref.watch(appConfigProvider).usesPlaceholderLicenceSecret;
});
