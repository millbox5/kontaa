import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/data/remote/update_api.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/update/android_device_installer.dart';
import 'package:url_launcher/url_launcher.dart';

class AndroidInstallScreen extends ConsumerStatefulWidget {
  const AndroidInstallScreen({super.key});

  @override
  ConsumerState<AndroidInstallScreen> createState() =>
      _AndroidInstallScreenState();
}

class _AndroidInstallScreenState extends ConsumerState<AndroidInstallScreen> {
  late final AndroidDeviceInstaller _installer;
  List<AndroidUsbDevice> _devices = const [];
  String? _selectedSerial;
  String? _latestVersion;
  String? _progressLabel;
  String? _message;
  String? _error;
  int? _received;
  int? _total;
  bool _busy = false;
  bool _adbReady = false;

  @override
  void initState() {
    super.initState();
    final config = ref.read(appConfigProvider);
    _installer = AndroidDeviceInstaller(
      updates: AppUpdateService(
        client: DioClient(config: config),
        config: config,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWindows = Platform.isWindows;
    final canManageSettings = ref.watch(sessionProvider).can('settings.edit');
    return Scaffold(
      appBar: AppBar(title: const Text('Install Kontaa on an Android phone')),
      body: !canManageSettings
          ? const Center(
              child: Text('Only a school administrator can install the app.'),
            )
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                _introCard(context),
                const SizedBox(height: 16),
                if (!isWindows)
                  const _StatusCard(
                    message:
                        'Connect the Android phone to a Windows computer running '
                        'Kontaa to use this installation tool.',
                    icon: LucideIcons.monitor,
                  )
                else ...[
                  _GuideStep(
                    number: '1',
                    title: 'Turn on Developer options',
                    instruction:
                        'On the phone, open Settings → About phone → Software '
                        'information, then tap Build number seven times. Enter the '
                        'phone PIN if asked. Some brands show Build number directly '
                        'under About phone.',
                    preview: const _PhonePreview(
                      title: 'About phone',
                      rows: ['Device name', 'Android version', 'Build number'],
                      highlight: 'Build number  ·  tap 7 times',
                    ),
                  ),
                  _GuideStep(
                    number: '2',
                    title: 'Allow USB debugging',
                    instruction:
                        'Open Settings → System → Developer options (the location '
                        'varies by brand), turn on USB debugging, and confirm the '
                        'phone warning.',
                    preview: const _PhonePreview(
                      title: 'Developer options',
                      rows: [
                        'Stay awake',
                        'USB debugging',
                        'Revoke USB debugging',
                      ],
                      highlight: 'USB debugging  ·  On',
                      toggle: true,
                    ),
                  ),
                  _GuideStep(
                    number: '3',
                    title: 'Connect and authorize this computer',
                    instruction:
                        'Use a data-capable USB cable and unlock the phone. On the '
                        '“Allow USB debugging?” prompt, check the computer name and '
                        'tap Allow. Only select “Always allow” on a computer you '
                        'trust. The phone must be authorized before install.',
                    preview: const _PhonePreview(
                      title: 'Allow USB debugging?',
                      rows: [
                        'RSA key fingerprint',
                        'Allow access from this computer?',
                      ],
                      highlight: 'Cancel                         Allow',
                      dialog: true,
                    ),
                  ),
                  const SizedBox(height: 4),
                  FilledButton.icon(
                    onPressed: _busy ? null : _connect,
                    icon: const Icon(LucideIcons.usb),
                    label: Text(
                      _adbReady
                          ? 'Refresh phone connection'
                          : 'Set up ADB and find phone',
                    ),
                  ),
                  if (_busy) ...[
                    const SizedBox(height: 14),
                    LinearProgressIndicator(
                      value: _total != null && _total! > 0
                          ? (_received ?? 0) / _total!
                          : null,
                    ),
                    const SizedBox(height: 8),
                    Text(_progressLabel ?? 'Working…'),
                  ],
                  if (_devices.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Text(
                      'USB devices',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    for (final device in _devices)
                      Card(
                        elevation: 0,
                        color: AppColors.surface,
                        child: RadioListTile<String>(
                          value: device.serial,
                          groupValue: _selectedSerial,
                          onChanged: device.isAuthorized
                              ? (value) =>
                                    setState(() => _selectedSerial = value)
                              : null,
                          title: Text(device.serial),
                          subtitle: Text(
                            device.isAuthorized
                                ? 'Authorized and ready'
                                : device.state == 'unauthorized'
                                ? 'Unlock the phone and allow USB debugging'
                                : 'Device state: ${device.state}',
                          ),
                          secondary: Icon(
                            device.isAuthorized
                                ? LucideIcons.circleCheck
                                : LucideIcons.circleAlert,
                            color: device.isAuthorized
                                ? AppColors.success
                                : AppColors.warning,
                          ),
                        ),
                      ),
                  ] else if (_adbReady) ...[
                    const SizedBox(height: 14),
                    const _StatusCard(
                      message:
                          'No phone detected yet. Unlock it, check the USB cable '
                          'supports data, and refresh. If a phone prompt appears, '
                          'allow USB debugging.',
                      icon: LucideIcons.smartphone,
                    ),
                  ],
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed:
                        _busy ||
                            _selectedSerial == null ||
                            _latestVersion == null
                        ? null
                        : _install,
                    icon: const Icon(LucideIcons.download),
                    label: Text(
                      _latestVersion == null
                          ? 'Check for latest Android release'
                          : 'Install latest Kontaa v$_latestVersion',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'The APK is downloaded from Kontaa’s release server and checked '
                    'against its SHA-256 checksum before ADB installs it. For an '
                    'existing install, Android also requires the same signing key; '
                    'if it differs, the update is refused without uninstalling or '
                    'clearing local data.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  _StatusCard(
                    message: _error!,
                    icon: LucideIcons.circleAlert,
                    error: true,
                  ),
                ],
                if (_message != null) ...[
                  const SizedBox(height: 16),
                  _StatusCard(
                    message: _message!,
                    icon: LucideIcons.circleCheck,
                  ),
                ],
                const SizedBox(height: 18),
                const _StatusCard(
                  message:
                      'Kontaa uses `adb install -r`; it does not uninstall the '
                      'existing app or clear its local data. Android will reject an '
                      'incompatible signing key or a downgrade rather than erase '
                      'the existing installation. Keep the phone connected until '
                      'the install reports success.',
                  icon: LucideIcons.shieldCheck,
                ),
                const SizedBox(height: 12),
                const _StatusCard(
                  message:
                      'For a portable backup before moving to another phone, open '
                      'Kontaa on the phone and choose Settings → School data backup. '
                      'The backup is encrypted and can be restored from that same '
                      'screen later. A normal in-place update keeps data on this phone.',
                  icon: LucideIcons.archive,
                ),
              ],
            ),
    );
  }

  Widget _introCard(BuildContext context) => Card(
    elevation: 0,
    color: AppColors.primary.withValues(alpha: 0.06),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'A guided USB install, right from this computer',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          const Text(
            'Follow the illustrated phone steps, connect and approve the '
            'computer, then install the latest Android release. Google '
            'Platform-Tools are downloaded from Google on first use and cached '
            'on this Windows computer.',
          ),
          const SizedBox(height: 8),
          Text(
            'Illustrations are examples; menu names vary by phone maker.',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
    ),
  );

  Future<void> _connect() async {
    if (!_adbReady) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Download Google Platform-Tools?'),
          content: const Text(
            'Kontaa will download the official Windows Platform-Tools archive '
            'directly from Google and run ADB locally to list USB devices. '
            'Platform-Tools are part of the Android SDK and are subject to '
            'Google’s SDK License. By continuing, you confirm that you accept '
            'the license. Only continue on a computer you trust.',
          ),
          actions: [
            TextButton(
              onPressed: () => _openSdkLicense(context),
              child: const Text('Review Google license'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Accept and download'),
            ),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
    }

    setState(() {
      _busy = true;
      _progressLabel = _adbReady
          ? 'Checking USB devices…'
          : 'Downloading Google Platform-Tools…';
      _received = null;
      _total = null;
      _error = null;
      _message = null;
    });
    try {
      await _installer.provisionAdb(
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total > 0 ? total : null;
          });
        },
      );
      if (!mounted) return;
      setState(() => _progressLabel = 'Finding the latest Android release…');
      final latest = await _installer.latestAndroidVersion();
      final devices = await _installer.devices();
      if (!mounted) return;
      final authorized = devices.where((device) => device.isAuthorized);
      setState(() {
        _adbReady = true;
        _latestVersion = latest;
        _devices = devices;
        _selectedSerial = authorized.length == 1
            ? authorized.first.serial
            : null;
        _message = latest == null
            ? 'ADB is ready, but no Android release is currently published.'
            : 'Latest Android release: v$latest.';
      });
    } on AndroidInstallException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object catch (error) {
      if (mounted)
        setState(() => _error = 'Could not prepare phone install: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSdkLicense(BuildContext context) async {
    try {
      final opened = await launchUrl(
        Uri.parse('https://developer.android.com/studio/terms'),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open the Google SDK license.'),
          ),
        );
      }
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open the license: $error')),
        );
      }
    }
  }

  Future<void> _install() async {
    final serial = _selectedSerial;
    final version = _latestVersion;
    if (serial == null || version == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Install Kontaa v$version?'),
        content: Text(
          'Install the latest release on device $serial? This uses Android’s '
          'in-place update command. Android preserves local data when the '
          'release has the same signing key as the installed app; if the keys '
          'differ, Android refuses the update. This tool will not uninstall '
          'Kontaa or clear its data. Keep the phone unlocked and connected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Install update'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _progressLabel = 'Downloading and verifying v$version…';
      _received = null;
      _total = null;
      _error = null;
      _message = null;
    });
    try {
      final installed = await _installer.installLatest(
        serial: serial,
        expectedVersion: version,
        onStatus: (message) {
          if (mounted) {
            setState(() {
              _progressLabel = message;
              if (!message.startsWith('Downloading')) {
                _received = null;
                _total = null;
              }
            });
          }
        },
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total > 0 ? total : null;
          });
        },
      );
      if (mounted) {
        setState(
          () => _message = 'Kontaa v$installed was installed on the phone.',
        );
      }
      try {
        final data = await ref.read(appDataProvider.future);
        final actor = ref.read(sessionProvider).user;
        if (actor != null) {
          final identity = await data.school.installIdentity();
          await data.audit.record(
            action: 'install_android_app',
            entity: 'android_app',
            entityId: AndroidDeviceInstaller.packageName,
            performedBy: actor.id,
            summary: 'Installed Kontaa v$installed using the Windows USB tool.',
            machineId: identity.machineId,
          );
        }
      } on Object catch (error, stack) {
        AppLogger.error(
          'Android install succeeded but its audit record could not be saved',
          error: error,
          stackTrace: stack,
        );
        if (mounted) {
          setState(
            () => _error =
                'The install succeeded, but its audit entry could not be saved: $error',
          );
        }
      }
    } on AndroidInstallException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object catch (error) {
      if (mounted) setState(() => _error = 'Install failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _GuideStep extends StatelessWidget {
  const _GuideStep({
    required this.number,
    required this.title,
    required this.instruction,
    required this.preview,
  });

  final String number;
  final String title;
  final String instruction;
  final Widget preview;

  @override
  Widget build(BuildContext context) => Card(
    elevation: 0,
    color: AppColors.surface,
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: AppColors.primary,
                child: Text(
                  number,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(instruction),
          const SizedBox(height: 14),
          preview,
        ],
      ),
    ),
  );
}

class _PhonePreview extends StatelessWidget {
  const _PhonePreview({
    required this.title,
    required this.rows,
    required this.highlight,
    this.toggle = false,
    this.dialog = false,
  });

  final String title;
  final List<String> rows;
  final String highlight;
  final bool toggle;
  final bool dialog;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 430),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFF1F3F4),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(LucideIcons.smartphone, size: 16),
            const SizedBox(width: 8),
            Text(title, style: Theme.of(context).textTheme.titleSmall),
          ],
        ),
        const Divider(height: 16),
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Expanded(
                  child: Text(row, style: const TextStyle(fontSize: 13)),
                ),
                if (toggle && row == 'USB debugging')
                  const Icon(LucideIcons.toggleRight, color: AppColors.primary)
                else
                  const Icon(LucideIcons.chevronRight, size: 16),
              ],
            ),
          ),
        const SizedBox(height: 4),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: dialog
                ? AppColors.primary.withValues(alpha: 0.1)
                : Colors.white,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            highlight,
            textAlign: dialog ? TextAlign.center : TextAlign.start,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.message,
    required this.icon,
    this.error = false,
  });

  final String message;
  final IconData icon;
  final bool error;

  @override
  Widget build(BuildContext context) => Card(
    elevation: 0,
    color: error ? AppColors.danger.withValues(alpha: 0.08) : AppColors.surface,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 20,
            color: error ? AppColors.danger : AppColors.primary,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ],
      ),
    ),
  );
}
