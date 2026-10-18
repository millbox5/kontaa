import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:rssms/core/config/constants.dart';
import 'package:rssms/core/errors/exceptions.dart';
import 'package:rssms/core/network/dio_client.dart';
import 'package:rssms/core/theme/app_colors.dart';
import 'package:rssms/data/remote/update_api.dart';
import 'package:rssms/domain/models/school.dart';
import 'package:rssms/features/auth/sign_in_screen.dart';
import 'package:rssms/features/common/loaders.dart';
import 'package:rssms/features/common/ui.dart';
import 'package:rssms/features/dashboard/dashboard_screen.dart';
import 'package:rssms/features/shell/destinations.dart';
import 'package:rssms/features/shell/providers/shell_providers.dart';

final schoolDetailsProvider =
    FutureProvider<Map<String, String>>((ref) async {
  final data = await ref.watch(appDataProvider.future);
  final school = await data.school.current();
  final install = await data.school.installIdentity();
  return {
    'name': school?.name ?? 'Not set',
    'code': school?.code ?? '—',
    'type': school?.type.label ?? '—',
    'academicYear': school?.academicYear ?? '—',
    'currency': school?.currency ?? AppConstants.defaultCurrency,
    'machineId': install.machineId,
    'installId': install.installId,
  };
});

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final details = ref.watch(schoolDetailsProvider);
    final session = ref.watch(sessionProvider);

    return AsyncPanel(
      value: details,
      onRetry: () => ref.invalidate(schoolDetailsProvider),
      builder: (data) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SectionCard(
            title: 'School',
            trailing: TextButton(
              onPressed: () => _rename(context, ref, data['name'] ?? ''),
              child: const Text('Edit'),
            ),
            child: Column(
              children: [
                EntryRow(title: 'Name', trailing: Text(data['name']!)),
                EntryRow(title: 'Code', trailing: Text(data['code']!)),
                EntryRow(title: 'Type', trailing: Text(data['type']!)),
                EntryRow(
                  title: 'Academic year',
                  trailing: Text(data['academicYear']!),
                ),
              ],
            ),
          ),
          SectionCard(
            title: 'This installation',
            child: Column(
              children: [
                EntryRow(
                  title: 'App version',
                  trailing: Text(AppConstants.appVersion),
                ),
                EntryRow(title: 'Machine ID', trailing: Text(data['machineId']!)),
                EntryRow(title: 'Install ID', trailing: Text(data['installId']!)),
                EntryRow(
                  title: 'Signed in as',
                  trailing: Text(
                    session.isSignedIn ? session.displayName : 'Not signed in',
                  ),
                ),
              ],
            ),
          ),
          SectionCard(
            title: 'Licence',
              child: EntryRow(
                title: session.licence?.status.label ?? 'Not activated',
                subtitle: session.licence == null
                    ? 'The app keeps working: reads stay open and sync waits.'
                    : 'Writes allowed: ${session.licenceAllowsWrite ? 'yes' : 'no'}',
                trailing: const Icon(LucideIcons.chevronRight, size: 18),
                onTap: () => ref
                    .read(shellDestinationProvider.notifier)
                    .state = ShellDestination.licence,
              ),
            ),
            SectionCard(
              title: 'Updates',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Keep the app up to date by checking for a new build on the school server.',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      onPressed: () => _checkForUpdates(context, ref),
                      icon: const Icon(LucideIcons.download),
                      label: const Text('Check for updates'),
                    ),
                  ),
                ],
              ),
            ),
            SectionCard(
              title: 'Session',
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: session.isSignedIn
                      ? () => withBusyOverlay(
                            context,
                            () async {
                              final accounts = await ref
                                  .read(cloudAccountRepositoryProvider.future);
                              await accounts.signOut();
                              ref.read(sessionProvider.notifier).signOut();
                            },
                            message: 'Signing out…',
                          )
                      : null,
                  icon: const Icon(LucideIcons.logOut, color: AppColors.danger),
                  label: const Text(
                    'Sign out',
                    style: TextStyle(color: AppColors.danger),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
  }

  Future<void> _checkForUpdates(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final config = ref.read(appConfigProvider);
    final service = AppUpdateService(
      client: DioClient(config: config, timeout: const Duration(seconds: 20)),
      config: config,
    );

    final AppUpdateInfo info;
    try {
      info = await withBusyOverlay(
        context,
        () => service.check(),
        message: 'Checking for updates…',
      );
    } on AppException catch (error) {
      if (!context.mounted) return;
      _showSnack(context, error.message);
      return;
    } catch (_) {
      if (!context.mounted) return;
      _showSnack(context, 'Could not check for updates. Please try again.');
      return;
    }

    if (!context.mounted) return;
    if (info.upToDate) {
      final message = info.message.isNotEmpty
          ? info.message
          : "You're on the latest update.";
      _showSnack(context, message);
      return;
    }

    final hasNotes = info.notes != null && info.notes!.isNotEmpty;
    final wants = await showConfirmSheet(
      context,
      title: 'Update available',
      message: hasNotes
          ? 'Version ${info.latestVersion ?? 'new'} is ready to download.\n\n${info.notes}'
          : 'Version ${info.latestVersion ?? 'new'} is ready to download.',
      confirmLabel: 'Download',
    );
    if (!wants || !context.mounted) return;

    try {
      final directory = await service.resolveDownloadDirectory();
      if (!context.mounted) return;
      final path = await withBusyOverlay(
        context,
        () => service.download(info, directory: directory.path),
        message: 'Downloading update…',
      );
      await service.openDownloadedFile(path);
      if (!context.mounted) return;
      _showSnack(
        context,
        'Update downloaded to $path. Run the installer to finish updating.',
      );
    } on AppException catch (error) {
      if (!context.mounted) return;
      _showSnack(context, error.message);
    } catch (_) {
      if (!context.mounted) return;
      _showSnack(context, 'The download failed. Please try again.');
    }
  }

  void _showSnack(BuildContext context, String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    String current,
  ) async {
    if (!ensureLicenceWritable(context, ref)) return;
    final values = await showFormDialog(
      context,
      title: 'School details',
      fields: [
        FormFieldSpec('name', 'School name', initial: current),
        FormFieldSpec('currency', 'Currency', initial: 'RWF'),
      ],
      submitLabel: 'Save',
    );
    if (values == null || !context.mounted) return;

    await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      final School? school = await data.school.current();
      if (school == null) return;

      await data.school.save(
        school.copyWith(
          name: values['name']!,
          currency: values['currency']!.isEmpty
              ? school.currency
              : values['currency'],
          updatedAt: DateTime.now().toUtc(),
        ),
      );

      ref.invalidate(schoolDetailsProvider);
      ref.invalidate(dashboardProvider);
    }, message: 'Saving school details…');
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('School details saved.')),
      );
    }
  }
}
