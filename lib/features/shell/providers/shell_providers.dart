import 'package:flutter/foundation.dart' show setEquals;
import 'package:kontaa/data/local/workspace_registry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/session/session.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/domain/models/licence.dart';
import 'package:kontaa/domain/models/school.dart';
import 'package:kontaa/domain/models/user.dart';

/// The runtime app configuration, resolved once at start-up.
///
/// `main()` overrides this with the config it parsed from the environment, so
/// the shell, the API client and the drawer all agree on one base URL.
final appConfigProvider = Provider<AppConfig>((ref) {
  return AppConfig.fromEnvironment(defaultEnvironment: Environment.production);
});

/// The local database, sync queue and DAOs, opened once per app run.
///
/// Every screen reads data through this provider, so opening the database is a
/// single promise the shell waits on before it leaves the splash screen.
final appDataProvider = FutureProvider<AppData>((ref) async {
  // Switching school re-opens the database: everything that reads
  // appDataProvider then sees the other school's file.
  ref.watch(workspaceEpochProvider);
  final registry = await WorkspaceRegistry.forApplication();
  final workspace = await registry.active();
  final data = await AppData.open(
    fileName: workspace.fileName,
    workspaceId: workspace.id,
  );
  ref.onDispose(data.close);
  return data;
});

/// Bumped when the active school database changes.
final workspaceEpochProvider = StateProvider<int>((ref) => 0);

/// Whether the app is currently in onboarding.
final onboardingCompletedProvider = StateProvider<bool>((ref) => false);

/// The school this installation belongs to, once onboarding has run.
final schoolProvider = StateProvider<School?>((ref) => null);

/// The current login session.
final sessionProvider = StateNotifierProvider<SessionNotifier, Session>((ref) {
  return SessionNotifier();
});

/// The most recently observed sync health state.
final syncHealthProvider =
    StateNotifierProvider<SyncHealthNotifier, SyncHealth>((ref) {
      return SyncHealthNotifier();
    });

/// A small holder for the last sync health observation.
class SyncHealth {
  const SyncHealth({
    this.lastRunAt,
    this.lastStatus = SyncHealthStatus.unknown,
    this.pendingCount = 0,
    this.lastError,
  });

  final DateTime? lastRunAt;
  final SyncHealthStatus lastStatus;
  final int pendingCount;
  final String? lastError;

  bool get isHealthy =>
      lastStatus == SyncHealthStatus.ok &&
      pendingCount == 0 &&
      lastError == null;

  bool get hasEverRun => lastRunAt != null;
}

enum SyncHealthStatus { unknown, ok, inFlight, failed }

class SyncHealthNotifier extends StateNotifier<SyncHealth> {
  SyncHealthNotifier() : super(const SyncHealth());

  void record({
    DateTime? lastRunAt,
    SyncHealthStatus status = SyncHealthStatus.ok,
    int pendingCount = 0,
    String? lastError,
  }) {
    state = SyncHealth(
      lastRunAt: lastRunAt ?? state.lastRunAt,
      lastStatus: status,
      pendingCount: pendingCount,
      lastError: lastError,
    );
  }

  void refresh(SyncHealth health) {
    state = health;
  }
}

/// Why the user was signed out, shown once on the sign-in screen (for
/// example: the account was signed in on another computer).
final signedOutNoticeProvider = StateProvider<String?>((ref) => null);

class SessionNotifier extends StateNotifier<Session> {
  SessionNotifier() : super(const Session.signedOut());

  void signIn(AppUser user, Role role, {LicenceState? licence}) {
    state = Session(
      user: user,
      role: role,
      // Keep whatever licence state was already loaded (from boot) unless the
      // caller supplies a fresher one.
      licence: licence ?? state.licence,
      startedAt: DateTime.now(),
    );
  }

  /// Re-reads the signed-in person after a pull.
  ///
  /// The server may have adopted this account onto its canonical id, or
  /// changed their role. Screens that ask the session who is signed in must
  /// see that new identity, or "Waiting on me" and notifications keep using
  /// the retired id.
  void refreshIdentity(AppUser user, {Role? role}) {
    final current = state;
    if (current.user == null) return;
    final nextRole = role ?? current.role;
    if (current.user!.id == user.id &&
        current.user!.username == user.username &&
        current.user!.fullName == user.fullName &&
        current.user!.roleId == user.roleId &&
        current.role?.id == nextRole?.id &&
        setEquals(
          current.role?.permissions ?? const <String>{},
          nextRole?.permissions ?? const <String>{},
        )) {
      return;
    }
    state = current.copyWith(user: user, role: nextRole);
  }

  void applyLicence(LicenceState licence) {
    state = state.copyWith(licence: licence);
  }

  void signOut() {
    state = state.signedOut();
  }

  void setLocked(String reason) {
    state = state.copyWith(lockedReason: reason);
  }

  void clearLocked() {
    state = state.copyWith(clearLockedReason: true);
  }

  /// Replaces the whole session. Useful when a sign-in flow completes.
  void replace(Session session) {
    state = session;
  }
}
