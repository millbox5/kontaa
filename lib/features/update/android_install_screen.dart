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
  bool _apkReady = false;
  bool _installSuccess = false;

  @override
  void initState() {
    super.initState();
    final config = ref.read(appConfigProvider);
    final updateConfig = config.updateServerConfig;
    _installer = AndroidDeviceInstaller(
      updates: AppUpdateService(
        client: DioClient(config: updateConfig),
        config: updateConfig,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isSupportedDesktop = Platform.isWindows || Platform.isLinux;
    final canManageSettings = ref.watch(sessionProvider).can('settings.edit');
    return Scaffold(
      appBar: AppBar(title: const Text('Install Kontaa on an Android phone')),
      body: !canManageSettings
          ? const Center(
              child: Text('Only a school administrator can install the app.'),
            )
          : !isSupportedDesktop
          ? const Center(
              child: Text(
                'USB installation is available from the Kontaa Windows or Linux app.',
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                _introCard(context),
                const SizedBox(height: 16),
                _InstallJourney(
                  activeStep: _installSuccess
                      ? 3
                      : _selectedSerial != null && _apkReady
                      ? 2
                      : _adbReady
                      ? 1
                      : 0,
                ),
                const SizedBox(height: 16),
                if (Platform.isLinux)
                  const _StatusCard(
                    message:
                        'Linux requires Android Platform-Tools (adb) installed '
                        'and available on PATH. Install the adb package using '
                        'your distribution package manager. Your user account '
                        'may also need permission to access USB devices.',
                    icon: LucideIcons.monitor,
                  ),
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
                if (_apkReady && _latestVersion != null) ...[
                  const SizedBox(height: 12),
                  _ReleaseReadyCard(version: _latestVersion!),
                ],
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
                            ? (value) => setState(() => _selectedSerial = value)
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
                          _latestVersion == null ||
                          !_apkReady
                      ? null
                      : _install,
                  icon: Icon(
                    _apkReady
                        ? LucideIcons.download
                        : LucideIcons.cloudDownload,
                  ),
                  label: Text(
                    _latestVersion == null || !_apkReady
                        ? 'Prepare latest Android release'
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
                    icon: _installSuccess
                        ? LucideIcons.circleCheck
                        : LucideIcons.info,
                  ),
                ],
                if (_installSuccess) ...[
                  const SizedBox(height: 14),
                  _SecurityWrapUp(
                    onOpenDeveloperOptions: _openDeveloperOptions,
                    enabled: !_busy,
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

  Widget _introCard(BuildContext context) => Container(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          AppColors.primary.withValues(alpha: 0.12),
          AppColors.logoGreen.withValues(alpha: 0.08),
        ],
      ),
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: AppColors.primary.withValues(alpha: 0.12)),
    ),
    child: Padding(
      padding: const EdgeInsets.all(22),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 620;
          final copy = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppColors.surface.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'KONTAA PHONE SETUP',
                  style: TextStyle(
                    color: AppColors.primary,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Your next phone update,\\nstep by step.',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  height: 1.12,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Connect by USB, approve this computer, and install Kontaa '
                'without removing the app or its local data.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Phone screens are illustrated examples; menu names vary by brand.',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
              ),
            ],
          );
          final illustration = const _InstallHeroIllustration();
          return compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [copy, const SizedBox(height: 14), illustration],
                )
              : Row(
                  children: [
                    Expanded(child: copy),
                    const SizedBox(width: 20),
                    illustration,
                  ],
                );
        },
      ),
    ),
  );

  Future<void> _connect() async {
    if (!_adbReady) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Prepare Google Platform-Tools?'),
          content: const Text(
            'Kontaa will use its local copy of Google Platform-Tools if '
            'available; otherwise it will download the official Windows archive '
            'directly from Google. ADB runs locally to list USB devices. '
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
              child: const Text('Accept and continue'),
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
      _apkReady = false;
      _latestVersion = null;
      _selectedSerial = null;
      _devices = const [];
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
      setState(() {
        _progressLabel = 'Preparing the latest Kontaa release…';
        _received = null;
        _total = null;
      });
      final latest = await _installer.prepareLatestApk(
        onStatus: (message) {
          if (mounted) setState(() => _progressLabel = message);
        },
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total > 0 ? total : null;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _progressLabel = 'Checking the connected phone…';
        _received = null;
        _total = null;
      });
      final devices = await _installer.devices();
      if (!mounted) return;
      final authorized = devices.where((device) => device.isAuthorized);
      setState(() {
        _adbReady = true;
        _apkReady = latest != null;
        _latestVersion = latest;
        _devices = devices;
        _selectedSerial = authorized.length == 1
            ? authorized.first.serial
            : null;
        _message = latest == null
            ? 'ADB is ready, but no Android release is currently published.'
            : 'Kontaa v$latest is downloaded, verified, and ready to install.';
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
      _installSuccess = false;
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
        setState(() {
          _installSuccess = true;
          _message = 'Kontaa v$installed was installed on the phone.';
        });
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

  Future<void> _openDeveloperOptions() async {
    final serial = _selectedSerial;
    if (serial == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _installer.openDeveloperOptions(serial);
      if (mounted) {
        setState(
          () => _message =
              'Developer options opened on the phone. Turn off USB debugging '
              'and, if you enabled it only for this install, Developer options.',
        );
      }
    } on AndroidInstallException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not open phone settings: $error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _InstallJourney extends StatelessWidget {
  const _InstallJourney({required this.activeStep});

  final int activeStep;

  static const _labels = ['Setup', 'Authorize', 'Install', 'Secure'];

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AppColors.border.withValues(alpha: 0.45)),
    ),
    child: Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (var index = 0; index < _labels.length; index++)
          Container(
            padding: const EdgeInsets.fromLTRB(7, 6, 12, 6),
            decoration: BoxDecoration(
              color: index == activeStep
                  ? AppColors.primary.withValues(alpha: 0.08)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: index <= activeStep
                        ? AppColors.primary
                        : AppColors.surfaceAlt,
                    shape: BoxShape.circle,
                  ),
                  child: index < activeStep
                      ? const Icon(
                          LucideIcons.check,
                          size: 14,
                          color: Colors.white,
                        )
                      : Text(
                          '${index + 1}',
                          style: TextStyle(
                            color: index <= activeStep
                                ? Colors.white
                                : AppColors.textSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
                const SizedBox(width: 7),
                Text(
                  _labels[index],
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: index == activeStep
                        ? FontWeight.w800
                        : FontWeight.w500,
                    color: index <= activeStep
                        ? AppColors.textPrimary
                        : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

class _InstallHeroIllustration extends StatelessWidget {
  const _InstallHeroIllustration();

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 190,
    height: 150,
    child: Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 142,
          height: 142,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              colors: [
                AppColors.primary.withValues(alpha: 0.13),
                AppColors.logoGreen.withValues(alpha: 0.18),
              ],
            ),
          ),
        ),
        Positioned(
          left: 25,
          bottom: 8,
          child: Transform.rotate(
            angle: -0.10,
            child: Container(
              width: 82,
              height: 130,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: const Color(0xFF20222A),
                borderRadius: BorderRadius.circular(19),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.2),
                    blurRadius: 16,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      LucideIcons.smartphone,
                      size: 27,
                      color: AppColors.primary,
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Kontaa',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 8),
                    Icon(
                      LucideIcons.circleCheck,
                      size: 20,
                      color: AppColors.success,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: 14,
          top: 20,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppColors.surface,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withValues(alpha: 0.15),
                  blurRadius: 16,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: const Icon(
              LucideIcons.arrowDownToLine,
              color: AppColors.primary,
              size: 21,
            ),
          ),
        ),
        Positioned(
          right: 7,
          bottom: 17,
          child: Icon(
            LucideIcons.usb,
            size: 29,
            color: AppColors.primary.withValues(alpha: 0.8),
          ),
        ),
      ],
    ),
  );
}

class _ReleaseReadyCard extends StatelessWidget {
  const _ReleaseReadyCard({required this.version});

  final String version;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.success.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AppColors.success.withValues(alpha: 0.23)),
    ),
    child: Row(
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: AppColors.success.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(13),
          ),
          child: const Icon(LucideIcons.packageCheck, color: AppColors.success),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Kontaa v$version is ready',
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 3),
              Text(
                'Verified and saved on this computer. Reused for installs until a newer release is available.',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        const Icon(LucideIcons.circleCheck, color: AppColors.success, size: 20),
      ],
    ),
  );
}

class _SecurityWrapUp extends StatelessWidget {
  const _SecurityWrapUp({
    required this.onOpenDeveloperOptions,
    required this.enabled,
  });

  final VoidCallback onOpenDeveloperOptions;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: AppColors.success.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: AppColors.success.withValues(alpha: 0.22)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(LucideIcons.shieldCheck, color: AppColors.success),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                'Finish safely',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'For better security, turn off USB debugging on the phone now. '
          'If you enabled Developer options only for this install, turn that '
          'off too. You can also use “Revoke USB debugging authorizations” '
          'before unplugging.',
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: enabled ? onOpenDeveloperOptions : null,
          icon: const Icon(LucideIcons.settings2),
          label: const Text('Open Developer options on phone'),
        ),
        const SizedBox(height: 4),
        Text(
          'Kontaa can open the settings page, but Android requires you to switch these options off yourself.',
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
        ),
      ],
    ),
  );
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
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: BorderSide(color: AppColors.border.withValues(alpha: 0.4)),
    ),
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  number.padLeft(2, '0'),
                  style: const TextStyle(
                    color: AppColors.primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Icon(
                LucideIcons.smartphone,
                size: 18,
                color: AppColors.textSecondary,
              ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth > 720;
              final copy = Text(
                instruction,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  height: 1.5,
                  color: AppColors.textSecondary,
                ),
              );
              return wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(child: copy),
                        const SizedBox(width: 28),
                        preview,
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        copy,
                        const SizedBox(height: 14),
                        Center(child: preview),
                      ],
                    );
            },
          ),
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
    width: 246,
    padding: const EdgeInsets.all(6),
    decoration: BoxDecoration(
      color: const Color(0xFF20222A),
      borderRadius: BorderRadius.circular(30),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.12),
          blurRadius: 18,
          offset: const Offset(0, 8),
        ),
      ],
    ),
    child: Container(
      padding: const EdgeInsets.fromLTRB(13, 9, 13, 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF5F6FA),
        borderRadius: BorderRadius.circular(25),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 44,
              height: 5,
              decoration: BoxDecoration(
                color: const Color(0xFF30323A),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              const Icon(
                LucideIcons.smartphone,
                size: 16,
                color: AppColors.primary,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const Divider(height: 17),
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      row,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  if (toggle && row == 'USB debugging')
                    const Icon(
                      LucideIcons.toggleRight,
                      color: AppColors.primary,
                      size: 19,
                    )
                  else
                    const Icon(
                      LucideIcons.chevronRight,
                      size: 15,
                      color: AppColors.textSecondary,
                    ),
                ],
              ),
            ),
          const SizedBox(height: 3),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: dialog
                  ? AppColors.primary.withValues(alpha: 0.1)
                  : AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppColors.border.withValues(alpha: 0.4),
              ),
            ),
            child: Text(
              highlight,
              textAlign: dialog ? TextAlign.center : TextAlign.start,
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 9),
          Center(
            child: Container(
              width: 58,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFF20222A).withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        ],
      ),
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
