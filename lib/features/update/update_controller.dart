import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/data/remote/update_api.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/update/auto_updater.dart';

/// Where the app's own update stands.
sealed class UpdateStatus {
  const UpdateStatus();
}

class UpdateIdle extends UpdateStatus {
  const UpdateIdle();
}

class UpdateChecking extends UpdateStatus {
  const UpdateChecking();
}

class UpdateDownloading extends UpdateStatus {
  const UpdateDownloading(this.fraction);

  /// 0–1, or null while the size is unknown.
  final double? fraction;
}

class UpdateIsReady extends UpdateStatus {
  const UpdateIsReady(this.version, {this.notes});
  final String version;
  final String? notes;
}

class UpdateNeedsManual extends UpdateStatus {
  const UpdateNeedsManual(this.version, this.reason);
  final String version;
  final String reason;
}

/// Shown once after the app restarts on a new version.
class UpdateJustApplied extends UpdateStatus {
  const UpdateJustApplied(this.version);
  final String version;
}

class UpdateUpToDate extends UpdateStatus {
  const UpdateUpToDate();
}

class UpdateError extends UpdateStatus {
  const UpdateError(this.message);
  final String message;
}

final autoUpdaterProvider = Provider<AutoUpdater>((ref) {
  final config = ref.watch(appConfigProvider);
  return AutoUpdater(
    service: AppUpdateService(
      // Generous: the receive timeout is the longest pause between bytes, and
      // school connections can stall while a large update downloads.
      client: DioClient(config: config, timeout: const Duration(seconds: 60)),
      config: config,
    ),
  );
});

/// Whether updates install by themselves, mirrored from the updater's file.
final autoUpdateEnabledProvider = FutureProvider<bool>((ref) async {
  return (await ref.watch(autoUpdaterProvider).readState()).autoUpdate;
});

final updateControllerProvider =
    StateNotifierProvider<UpdateController, UpdateStatus>(
      (ref) => UpdateController(ref.watch(autoUpdaterProvider)),
    );

/// Runs the update checks and installs, and tells the UI what is happening.
class UpdateController extends StateNotifier<UpdateStatus> {
  UpdateController(this.updater) : super(const UpdateIdle());

  final AutoUpdater updater;
  bool _running = false;

  /// At start-up and every few hours: download an update in the background
  /// when automatic updates are on. Silent when offline or up to date.
  Future<void> backgroundCheck() async {
    if (!AutoUpdater.isSupported) return;
    try {
      final saved = await updater.readState();
      if (saved.appliedVersion != null) {
        state = UpdateJustApplied(saved.appliedVersion!);
        await updater.writeState(saved.copyWith(clearApplied: true));
      }
      if (!saved.autoUpdate) return;
    } on Object catch (error) {
      AppLogger.debug('Update state unavailable: $error');
      return;
    }
    await _check(quiet: true);
  }

  /// The "Check for updates" button: works even with automatic updates off.
  Future<UpdateStatus> checkNow() => _check(quiet: false);

  Future<UpdateStatus> _check({required bool quiet}) async {
    if (_running) return state;
    _running = true;
    final previous = state;
    if (!quiet) state = const UpdateChecking();
    try {
      final result = await updater.checkAndStage(
        onProgress: (received, total) {
          state = UpdateDownloading(total > 0 ? received / total : null);
        },
      );
      state = switch (result) {
        UpToDate() => quiet ? previous : const UpdateUpToDate(),
        UpdateReady(:final version, :final notes) => UpdateIsReady(
          version,
          notes: notes,
        ),
        UpdateManual(:final version, :final reason) => UpdateNeedsManual(
          version,
          reason,
        ),
      };
    } on UpdateFailure catch (error) {
      state = quiet ? previous : UpdateError(AutoUpdater.friendlyMessage(error));
      AppLogger.warning('Update failed: ${error.message}');
    } on UpdateFileNotFound catch (error) {
      state = quiet ? previous : UpdateError(AutoUpdater.friendlyMessage(error));
    } on AppException catch (error) {
      // Offline or server trouble: nothing to tell a user who did not ask.
      state = quiet ? previous : UpdateError(error.message);
    } on Object catch (error) {
      state = quiet ? previous : UpdateError('Could not check for updates.');
      AppLogger.warning('Update check failed: $error');
    } finally {
      _running = false;
    }
    return state;
  }

  /// Installs the ready update. On desktop the app closes and reopens on the
  /// new version; on Android the system installer opens.
  Future<void> installNow() async {
    try {
      final restart = await updater.installStaged();
      if (restart) exit(0);
    } on UpdateFailure catch (error) {
      state = UpdateError(AutoUpdater.friendlyMessage(error));
    } on UpdateFileNotFound catch (error) {
      state = UpdateError(AutoUpdater.friendlyMessage(error));
    }
  }

  Future<void> setAutoUpdate(bool enabled) => updater.setAutoUpdate(enabled);

  void dismiss() => state = const UpdateIdle();
}

/// The strip under the top bar that offers a ready update.
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(updateControllerProvider);
    final controller = ref.read(updateControllerProvider.notifier);
    final theme = Theme.of(context);

    final (IconData icon, String message, String? action) = switch (status) {
      UpdateIsReady(:final version) => (
        LucideIcons.download,
        Platform.isAndroid
            ? 'Kontaa $version is downloaded and ready to install.'
            : 'Kontaa $version is ready. Restart to update; your work is saved.',
        Platform.isAndroid ? 'Install' : 'Restart now',
      ),
      UpdateDownloading(:final fraction) => (
        LucideIcons.cloudDownload,
        fraction == null
            ? 'Downloading an update…'
            : 'Downloading an update… ${(fraction * 100).round()}%',
        null,
      ),
      UpdateJustApplied(:final version) => (
        LucideIcons.circleCheck,
        'Kontaa was updated to $version.',
        null,
      ),
      UpdateNeedsManual(:final version, :final reason) => (
        LucideIcons.info,
        'Kontaa $version is available. $reason',
        null,
      ),
      _ => (LucideIcons.info, '', null),
    };
    if (message.isEmpty) return const SizedBox.shrink();

    return Container(
      color: AppColors.primary.withValues(alpha: 0.08),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(message, style: theme.textTheme.bodyMedium)),
          if (action != null)
            TextButton(onPressed: controller.installNow, child: Text(action)),
          IconButton(
            tooltip: status is UpdateIsReady ? 'Later' : 'Dismiss',
            icon: const Icon(LucideIcons.x, size: 16),
            onPressed: controller.dismiss,
          ),
        ],
      ),
    );
  }
}

/// Runs the start-up check, then repeats every few hours while the app is
/// open, so a school that never restarts still gets updates.
class UpdateScheduler {
  UpdateScheduler(this._controller);

  final UpdateController _controller;
  Timer? _timer;

  static const _every = Duration(hours: 6);

  void start() {
    unawaited(_controller.backgroundCheck());
    _timer?.cancel();
    _timer = Timer.periodic(_every, (_) => _controller.backgroundCheck());
  }

  void stop() => _timer?.cancel();
}
