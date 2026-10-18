import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rssms/features/shell/providers/shell_providers.dart';

import '../../domain/models/licence.dart';
import 'licence_codec.dart';
import 'licence_evaluator.dart';
import 'licence_service.dart';

/// Verifies licence keys with the build-time secret.
final licenceCodecProvider = Provider<LicenceCodec>((ref) {
  final config = ref.watch(appConfigProvider);
  return LicenceCodec(secret: config.licenceSecret);
});

/// Activation, storage and evaluation of the installed licence.
final licenceServiceProvider = FutureProvider<LicenceService>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  return LicenceService(
    licences: data.licences,
    school: data.school,
    codec: ref.watch(licenceCodecProvider),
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
