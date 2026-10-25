import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:kontaa/core/config/constants.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/core/utils/saved_files.dart';
import 'package:kontaa/data/remote/update_api.dart';
import 'package:kontaa/domain/models/school.dart';
import 'package:kontaa/features/auth/sign_in_screen.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/dashboard/dashboard_screen.dart';
import 'package:kontaa/features/shell/destinations.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/features/sync/data_changes.dart';

final schoolDetailsProvider = FutureProvider<Map<String, String>>((ref) async {
  ref.watch(dataVersionProvider);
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
    'logo': school?.logoPath ?? '',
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
                EntryRow(
                  title: 'School logo',
                  subtitle: (data['logo'] ?? '').isEmpty
                      ? 'Not set — printed documents show the name only.'
                      : data['logo']!,
                  trailing: const Text('Change'),
                  onTap: () => _pickLogo(context, ref),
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
                EntryRow(
                  title: 'Machine ID',
                  trailing: Text(data['machineId']!),
                ),
                EntryRow(
                  title: 'Install ID',
                  trailing: Text(data['installId']!),
                ),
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
            title: 'Support',
            child: Column(
              children: [
                EntryRow(
                  title: 'Log files',
                  subtitle:
                      AppLogger.logDirectory?.path ??
                      'Logs go to the console only on this platform.',
                  onTap: AppLogger.logDirectory == null
                      ? null
                      : () => _openLogFolder(context, AppLogger.logDirectory!),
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
              onTap: () => ref.read(shellDestinationProvider.notifier).state =
                  ShellDestination.licence,
            ),
          ),
          SectionCard(
            title: 'Updates',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Keep the app up to date by checking for a new build on the school server.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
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
                    ? () => withBusyOverlay(context, () async {
                        final accounts = await ref.read(
                          cloudAccountRepositoryProvider.future,
                        );
                        await accounts.signOut();
                        ref.read(sessionProvider.notifier).signOut();
                      }, message: 'Signing out…')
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

  Future<void> _checkForUpdates(BuildContext context, WidgetRef ref) async {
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
      final directory = await savedFilesDirectory();
      if (!context.mounted) return;
      final path = await withBusyOverlay(
        context,
        () => service.download(info, directory: directory.path),
        message: 'Downloading update…',
      );
      await revealSavedFile(path);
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

  Future<void> _openLogFolder(BuildContext context, Directory folder) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final path = folder.path;
    void report() =>
        messenger?.showSnackBar(SnackBar(content: Text('Log folder: $path')));
    try {
      if (!await launchUrl(Uri.directory(path))) report();
    } on Object {
      // No file manager on this platform: the path is already on screen.
      report();
    }
  }

  void _showSnack(BuildContext context, String message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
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
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('School details saved.')));
    }
  }

  Future<void> _pickLogo(BuildContext context, WidgetRef ref) async {
    if (!ensureLicenceWritable(context, ref)) return;

    final picked = await FilePicker.platform.pickFiles(type: FileType.image);
    final files = picked?.files ?? const [];
    if (files.isEmpty) return;
    final source = files.first.path;
    if (source == null) {
      if (context.mounted) {
        _showSnack(context, 'That file could not be read. Pick it again.');
      }
      return;
    }

    final file = File(source);
    final extension = _logoExtension(source);
    if (extension == null) {
      if (context.mounted) {
        _showSnack(context, 'Use a PNG or JPEG image for the school logo.');
      }
      return;
    }
    if (await file.length() > _maxLogoBytes) {
      if (context.mounted) {
        _showSnack(context, 'That image is too large. Use one under 2 MB.');
      }
      return;
    }
    if (!context.mounted) return;

    await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      final School? school = await data.school.current();
      if (school == null) return;

      // The logo is copied next to the database: a path into a school photo
      // folder would break the moment someone tidies up.
      final support = await getApplicationSupportDirectory();
      final branding = await Directory(
        '${support.path}${Platform.pathSeparator}branding',
      ).create(recursive: true);
      final target = await file.copy(
        '${branding.path}${Platform.pathSeparator}school_logo.$extension',
      );

      await data.school.save(
        school.copyWith(
          logoPath: target.path,
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      ref.invalidate(schoolDetailsProvider);
    }, message: 'Saving school logo…');

    if (context.mounted) {
      _showSnack(context, 'School logo saved.');
    }
  }

  static const int _maxLogoBytes = 2 * 1024 * 1024;

  /// The image extension we are willing to embed, or null when the picked file
  /// is not one. The PDF renderer decodes PNG and JPEG only.
  String? _logoExtension(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0 || dot == path.length - 1) return null;
    final extension = path.substring(dot + 1).toLowerCase();
    return const {'png', 'jpg', 'jpeg'}.contains(extension) ? extension : null;
  }
}
