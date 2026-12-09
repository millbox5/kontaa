import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:kontaa/features/content/announcement_banner.dart';
import 'package:kontaa/features/content/feedback_prompt.dart';
import 'package:kontaa/features/access/access_locked_screen.dart';
import 'package:kontaa/features/access/access_providers.dart';
import 'package:kontaa/features/settings/signature_section.dart';
import 'package:kontaa/features/update/update_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:kontaa/core/config/constants.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/core/session/session.dart';
import 'package:kontaa/core/theme/app_colors.dart';
import 'package:kontaa/domain/models/user.dart';
import 'package:kontaa/features/audit/audit_screen.dart';
import 'package:kontaa/features/auth/sign_in_screen.dart';
import 'package:kontaa/features/common/app_background.dart';
import 'package:kontaa/features/common/pattern_top_bar.dart';
import 'package:kontaa/features/dashboard/dashboard_screen.dart';
import 'package:kontaa/features/documents/document_templates_screen.dart';
import 'package:kontaa/features/files/files_screen.dart';
import 'package:kontaa/features/inventory/inventory_screen.dart';
import 'package:kontaa/features/licence/licence_screen.dart';
import 'package:kontaa/features/movements/movements_screen.dart';
import 'package:kontaa/features/reports/reports_screen.dart';
import 'package:kontaa/features/requisitions/requisitions_screen.dart';
import 'package:kontaa/features/settings/settings_screen.dart';
import 'package:kontaa/features/shell/destinations.dart';
import 'package:kontaa/features/suppliers/suppliers_screen.dart';
import 'package:kontaa/features/sync/realtime_controller.dart';
import 'package:kontaa/features/sync/sync_health_screen.dart';
import 'package:kontaa/features/users/users_screen.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';
import 'package:kontaa/services/licence/licence_providers.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';

/// Root widget: splash while the app initializes, then the app shell or an
/// error screen if initialization fails.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, this.bootstrap});

  /// Optional startup probe override. Tests pass a stub so boot is
  /// deterministic; a real run leaves this null and [AppShell] probes the API.
  final Future<String?> Function()? bootstrap;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  bool _booting = true;
  bool _isForeground = true;
  bool _presenceInFlight = false;
  String? _startupError;
  String? _fatalError;
  Timer? _licenceTimer;
  Timer? _presenceTimer;
  UpdateScheduler? _updates;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _isForeground =
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.hidden;
    _boot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isForeground = state == AppLifecycleState.resumed;
    if (_isForeground) unawaited(_presenceHeartbeat());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _licenceTimer?.cancel();
    _presenceTimer?.cancel();
    _updates?.stop();
    super.dispose();
  }

  /// Runs the startup probe, then always leaves the splash screen.
  ///
  /// A school with no connection must still be able to open the app, so a
  /// failed probe degrades to an offline banner instead of blocking boot.
  Future<void> _boot() async {
    String? fatalError;

    // The local database is the one thing the app cannot work without, so a
    // failure here is fatal and surfaced with a retry. The server is optional.
    try {
      final data = await ref
          .read(appDataProvider.future)
          .timeout(
            const Duration(seconds: AppConstants.databaseOpenTimeoutSeconds),
          );
      final school = await data.school.current();
      if (mounted) ref.read(schoolProvider.notifier).state = school;

      // A cloud account that has signed in on this machine before is restored
      // from the local database, so the app opens with no server in sight.
      final accounts = await ref.read(cloudAccountRepositoryProvider.future);
      final restored = await accounts.restore();
      if (restored != null && mounted) {
        ref
            .read(sessionProvider.notifier)
            .signIn(restored.user!, restored.role!);
        // Refresh the PocketBase token in the background. A failure here is
        // harmless: the local account still opens the app offline.
        unawaited(accounts.refreshSession());
      }

      // The licence decides the write gate and the banner, not whether the app
      // opens: it is evaluated in the background and applied when it lands.
      unawaited(_applyLicence());
    } catch (e, stack) {
      AppLogger.error(
        'Local database failed to open',
        error: e,
        stackTrace: stack,
      );
      fatalError = 'The local database could not be opened. $e';
    }

    if (!mounted) return;
    // Paint the shell immediately: the server probe is background work that
    // can only ever add a banner. Nothing network-related gates the app.
    setState(() {
      _booting = false;
      _fatalError = fatalError;
    });

    if (fatalError == null) {
      _licenceTimer = Timer.periodic(
        const Duration(seconds: AppConstants.licenceHeartbeatCheckSeconds),
        (_) => _heartbeat(),
      );
      _presenceTimer = Timer.periodic(
        const Duration(seconds: 20),
        (_) => unawaited(_presenceHeartbeat()),
      );
      unawaited(_presenceHeartbeat());
      ref.read(syncCoordinatorProvider);
      // Realtime only speaks when a cloud session exists; start() checks that
      // itself and stays silent otherwise. The periodic sync is unaffected.
      unawaited(ref.read(realtimeCoordinatorProvider).start());
      // Release builds look for an update in the background; tests and debug
      // runs never replace themselves.
      if (kReleaseMode && widget.bootstrap == null) {
        _updates = UpdateScheduler(ref.read(updateControllerProvider.notifier))
          ..start();
      }
      final probe = widget.bootstrap ?? _probeBackend;
      unawaited(
        probe()
            .then((error) {
              if (!mounted || error == null) return;
              setState(() => _startupError = error);
            })
            .catchError((Object e) {
              if (!mounted) return;
              setState(() => _startupError = e.toString());
            }),
      );
    }
  }

  Future<void> _presenceHeartbeat() async {
    if (!_isForeground ||
        _booting ||
        _fatalError != null ||
        _presenceInFlight) {
      return;
    }
    _presenceInFlight = true;
    try {
      final data = await ref.read(appDataProvider.future);
      final token = await data.school.setting(AuthStorageKeys.token);
      final sessionId = await data.school.setting(AuthStorageKeys.sessionId);
      if (token == null ||
          token.isEmpty ||
          sessionId == null ||
          sessionId.isEmpty) {
        return;
      }
      final client = DioClient(
        config: ref.read(appConfigProvider),
        timeout: const Duration(seconds: 8),
        tokenProvider: () async => token,
        headersProvider: () async => {'X-Kontaa-Session': sessionId},
      );
      await client.postJson('/api/v1/session/presence', const {});
    } on Object catch (error, stack) {
      AppLogger.debug('Presence heartbeat skipped: $error', stackTrace: stack);
    } finally {
      _presenceInFlight = false;
    }
  }

  /// Evaluates the installed licence and hands the result to the session.
  ///
  /// Runs off the boot path: reads never wait for it, and a licence that cannot
  /// be evaluated simply leaves writing gated until the Licence screen
  /// activates one.
  Future<void> _applyLicence() async {
    try {
      final licence = await ref.read(licenceStateProvider.future);
      if (mounted) ref.read(sessionProvider.notifier).applyLicence(licence);
      unawaited(_heartbeat());
    } catch (e, stack) {
      AppLogger.warning(
        'Licence evaluation failed',
        error: e,
        stackTrace: stack,
      );
    }
  }

  /// Checks in with the licensing authority when a heartbeat is due.
  ///
  /// A network failure is silent: the offline grace window keeps the school
  /// working. A positive refusal is applied immediately.
  Future<void> _heartbeat() async {
    try {
      final service = await ref.read(licenceServiceProvider.future);
      final state = await service.heartbeat();
      if (mounted) ref.read(sessionProvider.notifier).applyLicence(state);
    } catch (e, stack) {
      AppLogger.debug('Licence heartbeat skipped: $e', stackTrace: stack);
    }
  }

  /// One bounded health request; never throws, never blocks boot for long.
  Future<String?> _probeBackend() async {
    final config = ref.read(appConfigProvider);
    final client = DioClient(
      config: config,
      timeout: const Duration(seconds: 4),
    );
    final sync = ref.read(syncHealthProvider.notifier);

    try {
      await client
          .getJson(config.environment.healthPath)
          .timeout(const Duration(seconds: 6));
      sync.record(lastRunAt: DateTime.now(), status: SyncHealthStatus.ok);
      return null;
    } on AppException catch (e) {
      sync.record(
        lastRunAt: DateTime.now(),
        status: SyncHealthStatus.failed,
        lastError: e.message,
      );
      return e.message;
    } catch (e) {
      sync.record(
        lastRunAt: DateTime.now(),
        status: SyncHealthStatus.failed,
        lastError: e.toString(),
      );
      return e.toString();
    }
  }

  void _retry() {
    if (_booting) return;
    setState(() {
      _booting = true;
      _startupError = null;
      _fatalError = null;
    });
    _boot();
  }

  @override
  Widget build(BuildContext context) {
    if (_booting) return const SplashScreen();

    final fatal = _fatalError;
    if (fatal != null) {
      return _FatalErrorScreen(message: fatal, onRetry: _retry);
    }

    final session = ref.watch(sessionProvider);
    final sync = ref.watch(syncHealthProvider);
    final school = ref.watch(schoolProvider);
    final config = ref.watch(appConfigProvider);
    // An operator paused the school or deactivated this person: nothing but
    // the lock screen until the server says otherwise.
    final block = session.isSignedIn
        ? ref
              .watch(accessGuardProvider)
              .blockFor(
                email: session.user?.email ?? '',
                userId: session.user?.id ?? '',
              )
        : null;

    // A destination the current role cannot open falls back to the dashboard,
    // so signing out and back in as someone else never strands the sidebar.
    var destination = ref.watch(shellDestinationProvider);
    if (!session.isSignedIn) {
      destination = ShellDestination.dashboard;
    } else if (!destination.allowedFor(session.can)) {
      destination = ShellDestination.firstAllowed(session.can);
    }

    return Scaffold(
      key: _scaffoldKey,
      appBar: AppShellAppBar(
        title: session.isSignedIn ? destination.label : AppConstants.appName,
        schoolName: school?.name ?? AppConstants.appName,
        user: session.user,
        roleName: session.roleName,
        isSignedIn: session.isSignedIn,
        onMenuPressed: () => _scaffoldKey.currentState?.openDrawer(),
      ),
      drawer: const AppShellDrawer(),
      body: Stack(
        children: [
          const Positioned.fill(child: AppBackground()),
          Column(
            children: [
              const PatternTopBar(),
              if (session.isSignedIn &&
                  (session.isLicenceWarning || !session.licenceAllowsWrite))
                _LicenceBanner(session: session),
              if (_startupError != null)
                _StartupBanner(message: _startupError!, onRetry: _retry),
              if (session.isSignedIn && block == null) const UpdateBanner(),
              if (session.isSignedIn && block == null)
                const AnnouncementBanner(),
              if (session.isSignedIn && block == null)
                const FeedbackPromptHost(),
              Expanded(
                child: block != null
                    ? AccessLockedScreen(block: block)
                    : session.isSignedIn
                    ? _destinationBody(destination)
                    : const _AuthGate(),
              ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: BottomStatus(
        sync: sync,
        displayName: session.displayName,
        user: session.user,
        config: config,
      ),
    );
  }

  Widget _destinationBody(ShellDestination destination) =>
      switch (destination) {
        ShellDestination.dashboard => const DashboardScreen(),
        ShellDestination.inventory => const InventoryScreen(),
        ShellDestination.movements => const MovementsScreen(),
        ShellDestination.suppliers => const SuppliersScreen(),
        ShellDestination.requisitions => const RequisitionsScreen(),
        ShellDestination.documentTemplates => const DocumentTemplatesScreen(),
        ShellDestination.reports => const ReportsScreen(),
        ShellDestination.files => const FilesScreen(),
        ShellDestination.users => const UsersScreen(),
        ShellDestination.licence => const LicenceScreen(),
        ShellDestination.settings => const SettingsScreen(),
        ShellDestination.audit => const AuditScreen(),
        ShellDestination.sync => const SyncHealthScreen(),
      };
}

/// Decides between the first-run setup form and the ordinary sign-in form.
class _AuthGate extends ConsumerWidget {
  const _AuthGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasUsers = ref.watch(hasUsersProvider);

    return hasUsers.when(
      // Switching to another school's database reloads this; keep the sign-in
      // form on screen meanwhile so a sign-in in progress is not torn down.
      skipLoadingOnReload: true,
      skipLoadingOnRefresh: true,
      loading: () => const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            SizedBox(height: 18),
            Text('Opening the school database…'),
          ],
        ),
      ),
      error: (error, _) => _FatalErrorScreen(
        message: 'The local database could not be read. $error',
        onRetry: () => ref.invalidate(appDataProvider),
      ),
      data: (exists) => SignInScreen(setupMode: !exists),
    );
  }
}

/// Shown when the app cannot start at all (the database would not open).
class _FatalErrorScreen extends StatelessWidget {
  const _FatalErrorScreen({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  LucideIcons.circleAlert,
                  size: 64,
                  color: AppColors.danger,
                ),
                const SizedBox(height: 16),
                Text(
                  'Could not start RSSMS',
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(LucideIcons.refreshCw),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown when the startup health probe failed; the app keeps working offline.
class _StartupBanner extends StatelessWidget {
  const _StartupBanner({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.warning.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            const Icon(
              LucideIcons.cloudOff,
              size: 18,
              color: AppColors.warning,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Working offline — $message',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: AppColors.textPrimary),
              ),
            ),
            TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: AppColors.primary,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              AppConstants.logoAsset,
              height: 96,
              fit: BoxFit.contain,
            ),
            const SizedBox(height: 24),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'kont',
                    style: const TextStyle(color: AppColors.logoGreen),
                  ),
                  TextSpan(
                    text: 'aa',
                    style: const TextStyle(color: AppColors.surface),
                  ),
                ],
              ),
              style: theme.textTheme.headlineLarge?.copyWith(
                fontSize: 56,
                fontWeight: FontWeight.w700,
                letterSpacing: -1,
                height: 1,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              AppConstants.appNameLong,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: AppColors.surface.withValues(alpha: 0.85),
              ),
            ),
            const SizedBox(height: 32),
            SizedBox(
              width: 200,
              child: LinearProgressIndicator(
                backgroundColor: AppColors.surface.withValues(alpha: 0.2),
                valueColor: const AlwaysStoppedAnimation<Color>(
                  AppColors.accent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LicenceBanner extends ConsumerWidget {
  const _LicenceBanner({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final licence = session.licence;
    final blocked = !session.licenceAllowsWrite;

    final String message;
    final String action;
    if (licence == null || licence.status == LicenseStatus.unlicensed) {
      message =
          'This installation is not activated. '
          'Activate the licence or contact your admin.';
      action = 'Activate';
    } else if (licence.status == LicenseStatus.invalid) {
      message = licence.message.isEmpty
          ? 'This licence is not valid for this installation. '
                'Contact your admin.'
          : licence.message;
      action = 'Activate';
    } else if (blocked) {
      message = licence.message.isEmpty
          ? 'The licence has expired. Activate a new licence or contact '
                'your admin.'
          : licence.message;
      action = 'Renew';
    } else if (licence.status == LicenseStatus.inGrace) {
      message =
          'Licence expired — using grace period '
          '(${licence.graceDaysRemaining} days left).';
      action = 'Renew';
    } else {
      message =
          'Licence expires in ${licence.daysRemaining} '
          'day${licence.daysRemaining == 1 ? '' : 's'}.';
      action = 'Renew';
    }

    final textStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: blocked
          ? Theme.of(context).colorScheme.onError
          : AppColors.textPrimary,
    );

    return Container(
      color: blocked
          ? AppColors.danger.withValues(alpha: 0.92)
          : AppColors.warning.withValues(alpha: 0.18),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Icon(
            blocked ? LucideIcons.lock : LucideIcons.triangleAlert,
            size: 18,
            color: blocked ? AppColors.surface : AppColors.warning,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(message, style: textStyle)),
          TextButton(
            onPressed: () {
              ref.read(shellDestinationProvider.notifier).state =
                  ShellDestination.licence;
            },
            style: TextButton.styleFrom(
              foregroundColor: blocked ? AppColors.surface : AppColors.primary,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child: Text(action),
          ),
        ],
      ),
    );
  }
}

class BottomStatus extends ConsumerWidget {
  final SyncHealth sync;
  final String displayName;
  final AppUser? user;
  final AppConfig config;

  const BottomStatus({
    super.key,
    required this.sync,
    required this.displayName,
    required this.user,
    required this.config,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme.bodySmall;

    return Container(
      color: scheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Flexible(
            child: Text(
              'v${AppConstants.appVersion} · ${config.environment.label}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text?.copyWith(color: AppColors.textDisabled),
            ),
          ),
          const SizedBox(width: 16),
          if (sync.hasEverRun)
            InkWell(
              borderRadius: BorderRadius.zero,
              onTap: () {
                ref.read(shellDestinationProvider.notifier).state =
                    ShellDestination.sync;
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _syncIconData,
                      size: 16,
                      color: sync.isHealthy
                          ? AppColors.success
                          : (sync.lastError != null
                                ? AppColors.danger
                                : AppColors.warning),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _syncLabel,
                      style: text?.copyWith(
                        color: sync.isHealthy
                            ? AppColors.textSecondary
                            : AppColors.danger,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            const SizedBox(width: 16),
          const Spacer(),
          if (user != null) ...[
            CircleAvatar(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.surface,
              child: Text(
                user!.initials,
                style: text?.copyWith(
                  color: AppColors.surface,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text?.copyWith(color: AppColors.textPrimary),
              ),
            ),
          ],
        ],
      ),
    );
  }

  IconData get _syncIconData {
    return switch (sync.lastStatus) {
      SyncHealthStatus.ok => LucideIcons.checkCircle,
      SyncHealthStatus.inFlight => LucideIcons.refreshCw,
      SyncHealthStatus.failed => LucideIcons.circleAlert,
      SyncHealthStatus.unknown => LucideIcons.helpCircle,
    };
  }

  String get _syncLabel {
    final base = switch (sync.lastStatus) {
      SyncHealthStatus.ok => 'Synced',
      SyncHealthStatus.inFlight => 'Syncing',
      SyncHealthStatus.failed => 'Sync failed',
      SyncHealthStatus.unknown => 'Not synced',
    };
    if (sync.pendingCount > 0) {
      return '$base · ${sync.pendingCount} pending';
    }
    return base;
  }
}

class AppShellAppBar extends ConsumerWidget implements PreferredSizeWidget {
  final String title;
  final String schoolName;
  final AppUser? user;
  final String roleName;
  final bool isSignedIn;
  final VoidCallback? onMenuPressed;

  const AppShellAppBar({
    super.key,
    required this.title,
    required this.schoolName,
    required this.user,
    required this.roleName,
    required this.isSignedIn,
    this.onMenuPressed,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncHealthProvider);
    final isSyncing = sync.lastStatus == SyncHealthStatus.inFlight;

    return AppBar(
      backgroundColor: AppColors.primary,
      foregroundColor: AppColors.surface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      leading: IconButton(
        icon: const Icon(LucideIcons.menu),
        onPressed: onMenuPressed,
        color: AppColors.surface,
      ),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: AppColors.surface,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            isSignedIn && roleName.isNotEmpty
                ? '$schoolName · $roleName'
                : schoolName,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: AppColors.surface.withValues(alpha: 0.85),
            ),
          ),
        ],
      ),
      actions: [
        if (isSignedIn) ...[
          const NotificationBell(),
          const SizedBox(width: 8),
          _UserPill(
            displayName: user?.fullName ?? 'Not signed in',
            initials: user?.initials ?? '?',
          ),
          const SizedBox(width: 8),
        ],
        IconButton(
          icon: Badge(
            isLabelVisible: sync.pendingCount > 0,
            label: Text('${sync.pendingCount}'),
            backgroundColor: sync.lastStatus == SyncHealthStatus.failed
                ? AppColors.danger
                : AppColors.accent,
            child: isSyncing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.surface,
                    ),
                  )
                : const Icon(LucideIcons.refreshCw),
          ),
          tooltip: isSyncing
              ? 'Sync in progress…'
              : (sync.pendingCount > 0
                    ? 'Sync now (${sync.pendingCount} pending)'
                    : 'Sync now'),
          onPressed: () async {
            final coordinator = ref.read(syncCoordinatorProvider);
            if (coordinator.isSyncing) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                const SnackBar(
                  content: Text('A sync is already running…'),
                  duration: Duration(seconds: 1),
                ),
              );
              return;
            }
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              const SnackBar(
                content: Text('Starting synchronisation…'),
                duration: Duration(seconds: 1),
              ),
            );
            final result = await coordinator.syncNow();
            if (!context.mounted) return;
            final String msg;
            if (result.error != null) {
              msg = 'Sync error: ${result.error}';
            } else if (result.pushed > 0 || result.pulled > 0) {
              msg =
                  'Synced ${result.pushed} uploaded, ${result.pulled} downloaded.';
            } else {
              msg = 'Everything is up to date.';
            }
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                content: Text(msg),
                backgroundColor: result.error != null
                    ? AppColors.danger
                    : AppColors.primary,
              ),
            );
          },
          color: AppColors.surface,
        ),
        const SizedBox(width: 8),
      ],
    );
  }

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);
}

class _UserPill extends StatelessWidget {
  final String displayName;
  final String initials;

  const _UserPill({required this.displayName, required this.initials});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'My account and signature',
      child: InkWell(
        onTap: () => openMyAccountSheet(context),
        child: _pill(context),
      ),
    );
  }

  Widget _pill(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.16),
        borderRadius: BorderRadius.zero,
        border: Border.all(color: AppColors.surface.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: AppColors.surface,
            foregroundColor: AppColors.primary,
            child: Text(
              initials,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: AppColors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            displayName,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: AppColors.surface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class AppShellDrawer extends ConsumerWidget {
  const AppShellDrawer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final config = ref.watch(appConfigProvider);
    final session = ref.watch(sessionProvider);
    final selected = ref.watch(shellDestinationProvider);

    final items = [
      for (final destination in ShellDestination.values)
        if (destination.allowedFor(session.can)) destination,
    ];

    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              color: AppColors.primary,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Image.asset(
                    AppConstants.logoAsset,
                    height: 44,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    AppConstants.appName,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: AppColors.surface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    AppConstants.appNameLong,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.surface.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  for (final destination in items)
                    DrawerListItem(
                      icon: destination.icon,
                      label: destination.label,
                      selected: destination == selected,
                      onTap: () {
                        ref.read(shellDestinationProvider.notifier).state =
                            destination;
                        Navigator.of(context).maybePop();
                      },
                    ),
                ],
              ),
            ),
            if (ref.watch(sessionProvider).isSignedIn)
              DrawerListItem(
                icon: LucideIcons.penLine,
                label: 'My signature',
                selected: false,
                // Opened over the drawer: closing the drawer first would
                // leave this context unmounted.
                onTap: () => openMyAccountSheet(context),
              ),
            if (ref.watch(sessionProvider).isSignedIn)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: TextButton.icon(
                  onPressed: () async {
                    // Clearing the cached cloud account is what makes the next
                    // launch ask for the school account again.
                    final accounts = await ref.read(
                      cloudAccountRepositoryProvider.future,
                    );
                    await accounts.signOut();
                    ref.read(sessionProvider.notifier).signOut();
                    if (context.mounted) Navigator.of(context).maybePop();
                  },
                  icon: const Icon(LucideIcons.logOut, size: 20),
                  label: const Text('Sign out'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    alignment: Alignment.centerLeft,
                  ),
                ),
              ),
            Container(
              padding: const EdgeInsets.all(12),
              color: theme.colorScheme.surface,
              child: Text(
                'v${AppConstants.appVersion} · '
                '${config.environment.label}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DrawerListItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const DrawerListItem({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colour = selected ? AppColors.primary : theme.colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 1),
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          foregroundColor: colour,
          backgroundColor: selected
              ? AppColors.primary.withValues(alpha: 0.10)
              : null,
        ),
        child: Row(
          children: [
            Icon(icon, size: 22, color: colour),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colour,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
