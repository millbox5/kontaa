import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/data/remote/update_api.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/update/android_device_installer.dart';
import 'package:url_launcher/url_launcher.dart';

const _adbGuideUrl =
    'https://forensics.socialtic.org/en/how-tos/03-how-to-enable-adb/'
    'index.html#samsung-one-ui';
const _devOptionsGuideUrl =
    'https://forensics.socialtic.org/en/how-tos/'
    '02-how-to-enable-developer-options/index.html#samsung-one-ui';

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
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                _introCard(context),
                if (!isSupportedDesktop) ...[
                  const SizedBox(height: 16),
                  const _PlatformNotice(),
                ],
                const SizedBox(height: 16),
                if (isSupportedDesktop) ...[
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
                  _HostSetupSection(isWindows: Platform.isWindows),
                  const SizedBox(height: 4),
                ],
                _SamsungAdbGuide(
                  onOpenAdbGuide: () => _openUrl(context, _adbGuideUrl),
                  onOpenDevOptionsGuide: () =>
                      _openUrl(context, _devOptionsGuideUrl),
                ),
                const SizedBox(height: 4),
                if (isSupportedDesktop) ...[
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
                'A safer, simpler\nAndroid rollout.',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  height: 1.12,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Follow these steps to install the latest Kontaa release over '
                'USB. The installer verifies the release and updates the app '
                'in place, preserving local data.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              const Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _FeaturePill(
                    icon: LucideIcons.shieldCheck,
                    label: 'Checksum verified',
                  ),
                  _FeaturePill(
                    icon: LucideIcons.databaseZap,
                    label: 'Existing data preserved',
                  ),
                  _FeaturePill(
                    icon: LucideIcons.usb,
                    label: 'USB installation',
                  ),
                ],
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

  Future<void> _openUrl(BuildContext context, String url) async {
    try {
      final opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!opened && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open the guide in a browser.'),
          ),
        );
      }
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open the guide: $error')),
        );
      }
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

class _PlatformNotice extends StatelessWidget {
  const _PlatformNotice();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.primary.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: AppColors.primary.withValues(alpha: 0.16)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(LucideIcons.laptop, color: AppColors.primary, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Finish the install on a computer',
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 3),
              Text(
                'USB installation runs from the Kontaa Windows or Linux app. '
                'Use the steps below to get this phone ready, then open Kontaa '
                'on your computer to connect it and install.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: AppColors.textSecondary,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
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

class _GuidePhoto {
  const _GuidePhoto({
    required this.asset,
    required this.title,
    required this.caption,
  });

  final String asset;
  final String title;
  final String caption;
}

class _SamsungAdbGuide extends StatelessWidget {
  const _SamsungAdbGuide({
    required this.onOpenAdbGuide,
    required this.onOpenDevOptionsGuide,
  });

  final VoidCallback onOpenAdbGuide;
  final VoidCallback onOpenDevOptionsGuide;

  static const List<_GuidePhoto> _adbSteps = [
    _GuidePhoto(
      asset: 'assets/images/adb/samsung/samsung_step_1_settings.png',
      title: 'Open Settings',
      caption: 'From the home screen, tap the Settings app.',
    ),
    _GuidePhoto(
      asset: 'assets/images/adb/samsung/samsung_step_2_developer_options.png',
      title: 'Open Developer options',
      caption: 'In Settings, scroll down and tap Developer options.',
    ),
    _GuidePhoto(
      asset: 'assets/images/adb/samsung/samsung_step_3_usb_debugging.png',
      title: 'Turn on USB debugging',
      caption: 'Under Debugging, switch USB debugging on.',
    ),
    _GuidePhoto(
      asset: 'assets/images/adb/samsung/samsung_step_4_allow.png',
      title: 'Confirm the prompt',
      caption: 'Tap OK on “Allow USB debugging?”.',
    ),
  ];

  static const List<_GuidePhoto> _devSteps = [
    _GuidePhoto(
      asset: 'assets/images/adb/samsung/samsung_dev_step_1_about_phone.png',
      title: 'Open About phone',
      caption: 'Then tap Software information.',
    ),
    _GuidePhoto(
      asset: 'assets/images/adb/samsung/samsung_dev_step_2_build_number.png',
      title: 'Tap Build number 7×',
      caption: 'Developer options then appears in Settings.',
    ),
  ];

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
              _BrandBadge(
                asset: 'assets/brands/samsung.svg',
                width: 44,
                height: 14,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
              const SizedBox(width: 8),
              _BrandBadge(
                asset: 'assets/brands/android.svg',
                width: 18,
                height: 18,
                padding: const EdgeInsets.all(7),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Samsung phone · One UI',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Galaxy A54 5G · One UI 5.1 · Android 13',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'STEP BY STEP',
                  style: TextStyle(
                    color: AppColors.primary,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Follow these real screenshots to get the phone ready, then use the '
            'button below to find it. The screenshots come from the SocialTIC '
            'Forensics guide, which is linked at the bottom of this card.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              height: 1.5,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          _PrerequisiteTile(
            photos: _devSteps,
            onOpenGuide: onOpenDevOptionsGuide,
          ),
          const SizedBox(height: 16),
          Text(
            'On the phone',
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final columns = (width / 210).floor().clamp(1, 4).toInt();
              final cardWidth = ((width - (columns - 1) * 12) / columns)
                  .clamp(140.0, 200.0)
                  .toDouble();
              return Wrap(
                spacing: 12,
                runSpacing: 16,
                children: [
                  for (var index = 0; index < _adbSteps.length; index++)
                    _PhotoStep(
                      photo: _adbSteps[index],
                      number: index + 1,
                      width: cardWidth,
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 6),
          const Divider(height: 26),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                LucideIcons.info,
                size: 16,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Screenshots: SocialTIC Forensics, “How to enable ADB on an '
                  'Android device?”. Menu names may vary with the One UI version.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: onOpenAdbGuide,
                icon: const Icon(LucideIcons.externalLink, size: 16),
                label: const Text('Open full ADB guide'),
              ),
              TextButton.icon(
                onPressed: onOpenDevOptionsGuide,
                icon: const Icon(LucideIcons.externalLink, size: 16),
                label: const Text('Developer options guide'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _PrerequisiteTile extends StatelessWidget {
  const _PrerequisiteTile({required this.photos, required this.onOpenGuide});

  final List<_GuidePhoto> photos;
  final VoidCallback onOpenGuide;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: AppColors.surfaceAlt,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AppColors.border.withValues(alpha: 0.4)),
    ),
    child: Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        leading: const Icon(
          LucideIcons.settings2,
          size: 20,
          color: AppColors.primary,
        ),
        title: Text(
          'Developer options not showing?',
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        subtitle: const Text('Enable it first with these two steps.'),
        children: [
          Text(
            'Settings → About phone → Software information → tap Build number '
            'seven times. Enter the phone PIN if asked.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              height: 1.45,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 360 ? 2 : 1;
              final cardWidth =
                  ((constraints.maxWidth - (columns - 1) * 12) / columns)
                      .clamp(140.0, 200.0)
                      .toDouble();
              return Wrap(
                spacing: 12,
                runSpacing: 14,
                children: [
                  for (var index = 0; index < photos.length; index++)
                    _PhotoStep(
                      photo: photos[index],
                      number: index + 1,
                      width: cardWidth,
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: onOpenGuide,
            icon: const Icon(LucideIcons.externalLink, size: 15),
            label: const Text('Open developer options guide'),
          ),
        ],
      ),
    ),
  );
}

class _PhotoStep extends StatelessWidget {
  const _PhotoStep({
    required this.photo,
    required this.number,
    required this.width,
  });

  final _GuidePhoto photo;
  final int number;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: const Color(0xFF20222A),
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: AspectRatio(
              aspectRatio: 0.462,
              child: Image.asset(
                photo.asset,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
                errorBuilder: (context, error, stackTrace) => Container(
                  color: AppColors.surfaceAlt,
                  alignment: Alignment.center,
                  child: const Icon(
                    LucideIcons.imageOff,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 20,
              height: 20,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: AppColors.primary,
                shape: BoxShape.circle,
              ),
              child: Text(
                '$number',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                photo.title,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Padding(
          padding: const EdgeInsets.only(left: 28),
          child: Text(
            photo.caption,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
              height: 1.35,
            ),
          ),
        ),
      ],
    ),
  );
}

class _FeaturePill extends StatelessWidget {
  const _FeaturePill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: AppColors.surface.withValues(alpha: 0.85),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: AppColors.border.withValues(alpha: 0.35)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: AppColors.primary),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    ),
  );
}

class _BrandBadge extends StatelessWidget {
  const _BrandBadge({
    required this.asset,
    this.width = 24,
    this.height = 24,
    this.padding = const EdgeInsets.all(8),
  });

  final String asset;
  final double width;
  final double height;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.border.withValues(alpha: 0.35)),
    ),
    child: SvgPicture.asset(
      asset,
      width: width,
      height: height,
      fit: BoxFit.contain,
    ),
  );
}

class _HostStepData {
  const _HostStepData(this.text, {this.commands = const []});

  final String text;
  final List<String> commands;
}

class _HostSetupSection extends StatefulWidget {
  const _HostSetupSection({required this.isWindows});

  final bool isWindows;

  @override
  State<_HostSetupSection> createState() => _HostSetupSectionState();
}

class _HostSetupSectionState extends State<_HostSetupSection> {
  late int _selected = widget.isWindows ? 0 : 1;

  static const List<_HostStepData> _windowsSteps = [
    _HostStepData(
      'On first use, accept the prompt to download Google Platform-Tools. '
      'Kontaa fetches the official Windows build and verifies it.',
    ),
    _HostStepData(
      'Connect the phone with a data-capable USB cable and unlock it. Windows '
      'normally installs the ADB driver automatically.',
    ),
    _HostStepData(
      'Choose “Set up ADB and find phone” below, then approve the “Allow USB '
      'debugging?” prompt on the phone.',
    ),
  ];

  static const List<_HostStepData> _linuxSteps = [
    _HostStepData(
      'Install Android Platform-Tools with your distribution’s package '
      'manager.',
      commands: ['sudo apt install adb', 'sudo dnf install android-tools'],
    ),
    _HostStepData(
      'If adb cannot see the phone, allow USB access for your account with '
      'udev rules, then reconnect the cable.',
    ),
    _HostStepData(
      'Unlock the phone, choose “Set up ADB and find phone” below, and approve '
      'the prompt on the phone.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final windowsSelected = _selected == 0;
    final steps = windowsSelected ? _windowsSteps : _linuxSteps;
    return Card(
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
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.09),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    LucideIcons.monitorCog,
                    size: 19,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Set up this computer',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Windows and Linux need different preparation.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _OsTab(
                    asset: 'assets/brands/windows.svg',
                    label: 'Windows',
                    selected: windowsSelected,
                    current: widget.isWindows,
                    onTap: () => setState(() => _selected = 0),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _OsTab(
                    asset: 'assets/brands/linux.svg',
                    label: 'Linux',
                    selected: !windowsSelected,
                    current: !widget.isWindows,
                    onTap: () => setState(() => _selected = 1),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            for (var index = 0; index < steps.length; index++)
              _HostStep(number: index + 1, data: steps[index]),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  LucideIcons.info,
                  size: 16,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    windowsSelected
                        ? 'No manual download: Kontaa provisions Platform-Tools '
                              'itself on Windows.'
                        : 'Linux uses the adb already installed on your PATH; '
                              'Kontaa will report clearly if it is missing.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _OsTab extends StatelessWidget {
  const _OsTab({
    required this.asset,
    required this.label,
    required this.selected,
    required this.current,
    required this.onTap,
  });

  final String asset;
  final String label;
  final bool selected;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(16),
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: selected
            ? AppColors.primary.withValues(alpha: 0.08)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: selected
              ? AppColors.primary.withValues(alpha: 0.35)
              : AppColors.border.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        children: [
          _BrandBadge(asset: asset, width: 24, height: 24),
          const SizedBox(height: 8),
          Text(
            label,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              color: selected ? AppColors.textPrimary : AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            current ? 'This computer' : 'Reference',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: current ? AppColors.primary : AppColors.textSecondary,
              fontWeight: current ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ],
      ),
    ),
  );
}

class _HostStep extends StatelessWidget {
  const _HostStep({required this.number, required this.data});

  final int number;
  final _HostStepData data;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '$number',
            style: const TextStyle(
              color: AppColors.primary,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                data.text,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  height: 1.45,
                  color: AppColors.textSecondary,
                ),
              ),
              for (final command in data.commands)
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF20222A),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    command,
                    style: const TextStyle(
                      color: Color(0xFF7CE38B),
                      fontSize: 12,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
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
