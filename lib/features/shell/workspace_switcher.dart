import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/data/local/workspace_registry.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/realtime_controller.dart';
import 'package:kontaa/services/licence/licence_providers.dart';
import 'package:path_provider/path_provider.dart';

/// Opens another school's database on this computer.
///
/// Signs the current person out, stops realtime for the old school and points
/// every screen at the other school's file. Nothing is copied between files.
Future<void> switchWorkspace(WidgetRef ref, String workspaceId) async {
  final data = await ref.read(appDataProvider.future);
  if (data.workspaceId == workspaceId) return;
  try {
    await ref.read(realtimeCoordinatorProvider).stop();
  } on Object catch (error) {
    AppLogger.debug('Realtime stop before switching school: $error');
  }
  ref.read(sessionProvider.notifier).signOut();
  final registry = await WorkspaceRegistry.forApplication();
  await registry.setActive(workspaceId);
  ref.read(workspaceEpochProvider.notifier).state++;
  final next = await ref.read(appDataProvider.future);
  ref.read(schoolProvider.notifier).state = await next.school.current();
  // The licence belongs to the school: never carry one school's licence
  // state over to another.
  try {
    final licence = await ref.read(licenceStateProvider.future);
    ref.read(sessionProvider.notifier).applyLicence(licence);
  } on Object catch (error) {
    AppLogger.warning('Licence for the opened school not read: $error');
  }
  AppLogger.info('Opened school database ${next.workspaceId}');
}

/// Goes back to [workspaceId] after a sign-in that switched schools did not
/// finish, and removes the empty database it left behind.
Future<void> abandonWorkspaceSwitch(
  WidgetRef ref, {
  required String backTo,
  required String abandoned,
}) async {
  await switchWorkspace(ref, backTo);
  try {
    final registry = await WorkspaceRegistry.forApplication();
    await registry.discardIfUnused(
      abandoned,
      await getApplicationSupportDirectory(),
    );
  } on Object catch (error) {
    AppLogger.debug('Could not tidy an unused school database: $error');
  }
}
