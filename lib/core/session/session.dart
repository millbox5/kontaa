import '../../domain/enums.dart';
import '../../domain/models/user.dart';
import '../../services/licence/licence_evaluator.dart';
import '../../domain/models/licence.dart';

/// Who is signed in, what they may do, and what the licence currently permits.
///
/// Every screen asks this object rather than reading a role name, which is what
/// keeps the permission matrix in one place.
class Session {
  const Session({
    this.user,
    this.role,
    this.licence,
    this.startedAt,
    this.lockedReason,
  });

  const Session.signedOut() : this();

  /// Null when nobody is signed in.
  final AppUser? user;

  /// The signed-in user's role, carrying its permission bundle.
  final Role? role;

  /// Latest evaluated licence state.
  final LicenceState? licence;
  final DateTime? startedAt;

  /// Set when the app is deliberately in a restricted mode, e.g. because the
  /// licence expired. Shown as a banner across the shell.
  final String? lockedReason;

  bool get isSignedIn => user != null;

  String get displayName => user?.fullName ?? 'Not signed in';

  String get initials => user?.initials ?? '?';

  String get roleName => role?.name ?? '';

  /// Every permission code the signed-in user holds.
  Set<String> get permissions => role?.permissions ?? const {};

  /// Whether the licence currently allows writing.
  ///
  /// Always true: the app ships free — a lifetime demo key is activated at
  /// boot and the write gate never blocks anyone. The licence evaluator still
  /// reports honest expiry states for the banner; it just no longer stops work.
  bool get licenceAllowsWrite => true;

  bool get isLicenceWarning =>
      licence != null && (licence!.isExpiringSoon || licence!.status == LicenseStatus.inGrace);

  /// The one permission check the whole UI funnels through.
  ///
  /// Returns false when nobody is signed in, so a screen that forgets to check
  /// for a user still cannot show privileged actions.
  bool can(String permissionCode) {
    if (!isSignedIn) return false;
    return permissions.contains(permissionCode);
  }

  /// Whether the user may perform an action *and* the licence permits writes.
  ///
  /// Reads stay available on an expired licence: a school must always be able
  /// to look at its own records, for inspection purposes if nothing else.
  bool canWrite(String permissionCode) => can(permissionCode) && licenceAllowsWrite;

  bool canAny(Iterable<String> permissionCodes) =>
      permissionCodes.any(can);

  /// Whether the plan includes a feature, e.g. `multi_store`.
  bool hasFeature(String feature) =>
      LicenceEvaluator.planIncludes(licence?.payload, feature);

  Session copyWith({
    AppUser? user,
    Role? role,
    LicenceState? licence,
    DateTime? startedAt,
    String? lockedReason,
    bool clearUser = false,
    bool clearLockedReason = false,
  }) =>
      Session(
        user: clearUser ? null : (user ?? this.user),
        role: clearUser ? null : (role ?? this.role),
        licence: licence ?? this.licence,
        startedAt: clearUser ? null : (startedAt ?? this.startedAt),
        lockedReason: clearLockedReason ? null : (lockedReason ?? this.lockedReason),
      );

  Session signedOut() => Session(licence: licence);
}

/// A shortcut used all over the UI: `context.session.can(...)`.
extension PermissionLookup on Session {
  /// True when at least one of [codes] is held.
  bool canAll(Iterable<String> codes) => codes.every(can);
}
