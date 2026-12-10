import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:kontaa/core/config/constants.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/images/image_tools.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/rwanda.dart';
import 'package:kontaa/features/settings/signature_section.dart';
import 'package:kontaa/features/backup/data_backup_screen.dart';
import 'package:kontaa/features/update/android_install_screen.dart';
import 'package:kontaa/services/profile/profile_uploads.dart';
import 'package:kontaa/features/update/update_controller.dart';
import 'package:kontaa/domain/models/school.dart';
import 'package:kontaa/features/auth/sign_in_screen.dart';
import 'package:kontaa/features/common/file_view_pages.dart';
import 'package:kontaa/features/common/loaders.dart';
import 'package:kontaa/features/common/ui.dart';
import 'package:kontaa/features/dashboard/dashboard_screen.dart';
import 'package:kontaa/features/shell/destinations.dart';
import 'package:kontaa/features/content/feedback_prompt.dart';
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
    'district': school?.district ?? '',
    'sector': school?.sector ?? '',
    'cell': school?.cell ?? '',
    'phone': school?.phone ?? '',
    'email': school?.email ?? '',
    'currencyValue': school?.currency ?? AppConstants.defaultCurrency,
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
              onPressed: () => _rename(context, ref, data),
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
                EntryRow(title: 'Letterhead', subtitle: _letterhead(data)),
                EntryRow(
                  title: 'School logo',
                  subtitle: (data['logo'] ?? '').isEmpty
                      ? 'Not set — printed on the right of the letterhead.'
                      : 'Printed on the requisition form and shared with '
                            'every computer of the school.',
                  trailing: const Text('Change'),
                  onTap: () => _pickLogo(context, ref),
                ),
              ],
            ),
          ),
          const SignatureSection(),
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
                  title: 'User manual',
                  subtitle:
                      'A complete guide to inventory, requisitions and reports.',
                  trailing: const Icon(LucideIcons.chevronRight, size: 18),
                  onTap: () => _openManual(context),
                ),
                EntryRow(
                  title: 'Send feedback',
                  subtitle:
                      'Share a suggestion or tell us about a problem.',
                  trailing: const Icon(LucideIcons.chevronRight, size: 18),
                  onTap: () => _sendFeedback(context),
                ),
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
          if (session.can('settings.edit'))
            SectionCard(
              title: 'School data backup',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Create an encrypted backup of school records or restore '
                    'one on this phone or computer. Device credentials and '
                    'licences are never included.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const DataBackupScreen(),
                        ),
                      ),
                      icon: const Icon(LucideIcons.shieldCheck),
                      label: const Text('Back up or restore school data'),
                    ),
                  ),
                ],
              ),
            ),
          if ((Platform.isWindows || Platform.isLinux) &&
              session.can('settings.edit'))
            SectionCard(
              title: 'Install on an Android phone',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Connect a phone by USB, follow the illustrated setup, '
                    'and install the latest Kontaa release without uninstalling '
                    'or clearing its local data.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const AndroidInstallScreen(),
                        ),
                      ),
                      icon: const Icon(LucideIcons.smartphone),
                      label: const Text('Open phone install guide'),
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
                  'Kontaa checks for a new version when it starts and every '
                  'few hours. Updates are verified before they are installed.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const _AutoUpdateSwitch(),
                const SizedBox(height: 4),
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

  Future<void> _sendFeedback(BuildContext context) async {
    final sent = await showDialog<bool>(
      context: context,
      builder: (_) => const _DirectFeedbackDialog(),
    );
    if (sent == true && context.mounted) {
      _showSnack(context, 'Thank you for your feedback.');
    }
  }

  Future<void> _checkForUpdates(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(updateControllerProvider.notifier);
    final status = await withBusyOverlay(
      context,
      controller.checkNow,
      message: 'Checking for updates…',
    );
    if (!context.mounted) return;
    switch (status) {
      case UpdateUpToDate():
        _showSnack(context, "You're on the latest version.");
      case UpdateError(:final message):
        _showSnack(context, message);
      case UpdateNeedsManual(:final reason):
        _showSnack(context, reason);
      case UpdateIsReady(:final version, :final notes):
        final hasNotes = notes != null && notes.isNotEmpty;
        final install = await showConfirmSheet(
          context,
          title: 'Version $version is ready',
          message: Platform.isAndroid
              ? 'The update is downloaded and checked. Install it now?'
                    '${hasNotes ? '\n\n$notes' : ''}'
              : 'The update is downloaded and checked. Kontaa will close and '
                    'reopen on the new version. Your work is saved.'
                    '${hasNotes ? '\n\n$notes' : ''}',
          confirmLabel: Platform.isAndroid ? 'Install' : 'Restart now',
        );
        if (install && context.mounted) await controller.installNow();
      default:
        break;
    }
  }

  Future<void> _openManual(BuildContext context) async {
    try {
      final data = await rootBundle.load(
        'assets/manual/kontaa-user-manual.pdf',
      );
      if (!context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PdfViewPage(
            title: 'Kontaa user manual',
            bytes: data.buffer.asUint8List(),
            fileName: 'kontaa-user-manual.pdf',
          ),
        ),
      );
    } on Object {
      if (context.mounted) {
        _showSnack(context, 'The user manual could not be opened.');
      }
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

  static String _letterhead(Map<String, String> data) {
    final district = data['district'] ?? '';
    final lines = [
      if (district.isNotEmpty) ...[
        switch (RwandaProvinces.forDistrict(district)) {
          null => 'Unknown province',
          'Kigali City' => 'City of Kigali',
          final province => '$province Province',
        },
        '$district District',
      ],
      if ((data['sector'] ?? '').isNotEmpty) '${data['sector']} Sector',
      if ((data['phone'] ?? '').isNotEmpty) 'Tel: ${data['phone']}',
      if ((data['email'] ?? '').isNotEmpty) data['email']!,
    ];
    return lines.isEmpty
        ? 'Add the district, sector, phone and email printed on forms.'
        : lines.join(' · ');
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    Map<String, String> current,
  ) async {
    if (!ensureLicenceWritable(context, ref)) return;
    final values = await showFormDialog(
      context,
      title: 'School details',
      fields: [
        FormFieldSpec('name', 'School name', initial: current['name'] ?? ''),
        FormFieldSpec(
          'district',
          'District',
          initial: current['district'] ?? '',
          hint: 'e.g. Nyanza — the province is filled in for you',
          required: false,
        ),
        FormFieldSpec(
          'sector',
          'Sector',
          initial: current['sector'] ?? '',
          required: false,
        ),
        FormFieldSpec(
          'cell',
          'Cell',
          initial: current['cell'] ?? '',
          required: false,
        ),
        FormFieldSpec(
          'phone',
          'Telephone',
          initial: current['phone'] ?? '',
          required: false,
        ),
        FormFieldSpec(
          'email',
          'School email',
          initial: current['email'] ?? '',
          required: false,
        ),
        FormFieldSpec(
          'currency',
          'Currency',
          initial: current['currencyValue'] ?? 'RWF',
        ),
      ],
      submitLabel: 'Save',
    );
    if (values == null || !context.mounted) return;

    final district = values['district']!.trim();
    if (district.isNotEmpty && RwandaProvinces.forDistrict(district) == null) {
      _showSnack(
        context,
        '"$district" is not one of Rwanda\'s 30 districts. Check the spelling.',
      );
      return;
    }

    String? failure;
    await withBusyOverlay(context, () async {
      final data = await ref.read(appDataProvider.future);
      final School? school = await data.school.current();
      if (school == null) return;

      await data.school.save(
        school.copyWith(
          name: values['name']!.trim(),
          district: RwandaProvinces.canonicalDistrict(district) ?? district,
          sector: values['sector']!.trim(),
          cell: values['cell']!.trim(),
          phone: values['phone']!.trim(),
          email: values['email']!.trim(),
          currency: values['currency']!.isEmpty
              ? school.currency
              : values['currency'],
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      final accounts = await ref.read(cloudAccountRepositoryProvider.future);
      failure = await ProfileUploads.letterheadChanged(data, accounts);

      ref.invalidate(schoolDetailsProvider);
      ref.invalidate(dashboardProvider);
    }, message: 'Saving school details…');
    if (context.mounted) {
      _showSnack(
        context,
        failure == null
            ? 'School details saved.'
            : 'School details saved here. They reach the other computers '
                  'once this one is online.',
      );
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
        _showSnack(context, 'That image is too large. Use one under 10 MB.');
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
      // Stored as a modest PNG: crisp on paper, small enough to share.
      final png = await ImageTools.fitPng(
        await file.readAsBytes(),
        maxSide: 600,
      );
      final target = File(
        '${branding.path}${Platform.pathSeparator}'
        'school_logo_${data.workspaceId}.png',
      );
      await target.writeAsBytes(png, flush: true);

      await data.school.save(
        school.copyWith(
          logoPath: target.path,
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      final accounts = await ref.read(cloudAccountRepositoryProvider.future);
      await ProfileUploads.letterheadChanged(data, accounts);
      ref.invalidate(schoolDetailsProvider);
    }, message: 'Saving school logo…');

    if (context.mounted) {
      _showSnack(context, 'School logo saved.');
    }
  }

  static const int _maxLogoBytes = 10 * 1024 * 1024;

  /// The image extension we are willing to embed, or null when the picked file
  /// is not one. The PDF renderer decodes PNG and JPEG only.
  String? _logoExtension(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0 || dot == path.length - 1) return null;
    final extension = path.substring(dot + 1).toLowerCase();
    return const {'png', 'jpg', 'jpeg'}.contains(extension) ? extension : null;
  }
}

class _DirectFeedbackDialog extends ConsumerStatefulWidget {
  const _DirectFeedbackDialog();

  @override
  ConsumerState<_DirectFeedbackDialog> createState() =>
      _DirectFeedbackDialogState();
}

class _DirectFeedbackDialogState extends ConsumerState<_DirectFeedbackDialog> {
  final _message = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref
          .read(feedbackProvider.notifier)
          .sendDirectMessage(_message.text);
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _error = error is AppException
              ? error.message
              : 'Feedback could not be sent: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Send feedback'),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Your message goes directly to the Kontaa team.'),
          const SizedBox(height: 12),
          TextField(
            controller: _message,
            autofocus: true,
            minLines: 4,
            maxLines: 8,
            maxLength: 4000,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              hintText: 'What would you like us to know?',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: const TextStyle(color: AppColors.danger),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: _sending ? null : () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton.icon(
        onPressed: _sending || _message.text.trim().isEmpty ? null : _submit,
        icon: _sending
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(LucideIcons.send, size: 16),
        label: Text(_sending ? 'Sending…' : 'Send'),
      ),
    ],
  );
}

/// "Update automatically" on/off, stored with the updater itself.
class _AutoUpdateSwitch extends ConsumerWidget {
  const _AutoUpdateSwitch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(autoUpdateEnabledProvider).value ?? true;
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Update automatically'),
      subtitle: const Text(
        'Download new versions in the background and install them the next '
        'time Kontaa starts.',
      ),
      value: enabled,
      onChanged: (value) async {
        await ref.read(updateControllerProvider.notifier).setAutoUpdate(value);
        ref.invalidate(autoUpdateEnabledProvider);
      },
    );
  }
}
