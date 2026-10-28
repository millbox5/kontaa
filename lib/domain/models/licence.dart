import 'dart:convert';

import 'model_utils.dart';
import '../enums.dart';

/// Subscription tiers offered to schools.
enum LicencePlan {
  basic('basic', 'Basic', ['core']),
  standard('standard', 'Standard', ['core', 'reports', 'sync']),
  premium('premium', 'Premium', [
    'core',
    'reports',
    'sync',
    'multi_store',
    'audit',
  ]);

  const LicencePlan(this.storageKey, this.label, this.features);

  final String storageKey;
  final String label;
  final List<String> features;

  static LicencePlan fromStorage(String value) =>
      values.firstWhere((e) => e.storageKey == value, orElse: () => basic);
}

/// The signed content of a licence key.
///
/// A key looks like `<base64url(payload)>.<base64url(hmac)>` so the whole
/// licence is a single copy-pasteable string. The HMAC ties the licence to the
/// school code and the machine it was issued for, which is what stops one key
/// being shared across schools.
class LicencePayload {
  const LicencePayload({
    required this.licenceId,
    required this.schoolCode,
    required this.schoolName,
    required this.plan,
    required this.seats,
    required this.issuedAt,
    required this.expiresAt,
    this.durationLabel = '',
    this.machineId,
    this.issuedTo = '',
    this.notes = '',
  });

  final String licenceId;
  final String schoolCode;
  final String schoolName;
  final LicencePlan plan;

  /// Maximum number of active user accounts.
  final int seats;
  final DateTime issuedAt;
  final DateTime expiresAt;

  /// How the vendor labelled the term, e.g. `30 days` or `lifetime`.
  ///
  /// Kept for display only; the authoritative end date is [expiresAt]. Empty
  /// for keys issued before this field existed.
  final String durationLabel;

  /// Hardware/installation fingerprint the licence is bound to. Null means the
  /// licence may be activated on any single machine.
  final String? machineId;
  final String issuedTo;
  final String notes;

  /// True for a key issued without an end date.
  ///
  /// Those are stored against a far-future [expiresAt] so the rest of the
  /// licence code — which has always assumed a real date — keeps working
  /// unchanged.
  bool get isLifetime => durationLabel.toLowerCase() == 'lifetime';

  Duration get validity => expiresAt.difference(issuedAt);

  int get durationDays => validity.inDays;

  /// Canonical JSON. Key order is fixed so the signature is reproducible.
  String canonicalJson() => jsonEncode({
    'licenceId': licenceId,
    'schoolCode': schoolCode,
    'schoolName': schoolName,
    'plan': plan.storageKey,
    'seats': seats,
    'issuedAt': issuedAt.toUtc().toIso8601String(),
    'expiresAt': expiresAt.toUtc().toIso8601String(),
    'machineId': machineId,
    'issuedTo': issuedTo,
    'notes': notes,
  });

  factory LicencePayload.fromJson(Map<String, Object?> json) => LicencePayload(
    licenceId: readString(json, 'licenceId'),
    schoolCode: readString(json, 'schoolCode'),
    schoolName: readString(json, 'schoolName'),
    plan: LicencePlan.fromStorage(readString(json, 'plan')),
    seats: readInt(json, 'seats'),
    issuedAt: readDateTime(json, 'issuedAt'),
    expiresAt: readDateTime(json, 'expiresAt'),
    durationLabel: readString(json, 'durationLabel'),
    machineId: readStringOrNull(json, 'machineId'),
    issuedTo: readString(json, 'issuedTo'),
    notes: readString(json, 'notes'),
  );

  Map<String, Object?> toJson() => {
    'licenceId': licenceId,
    'schoolCode': schoolCode,
    'schoolName': schoolName,
    'plan': plan.storageKey,
    'seats': seats,
    'issuedAt': issuedAt.toUtc().toIso8601String(),
    'expiresAt': expiresAt.toUtc().toIso8601String(),
    'durationLabel': durationLabel,
    'machineId': machineId,
    'issuedTo': issuedTo,
    'notes': notes,
  };
}

/// How urgently a licence needs the administrator's attention.
///
/// Drives the banner colour: quiet when there is time, loud as the clock runs
/// down, and a different message entirely once writes stop.
enum LicenceUrgency {
  /// Plenty of time left, or a lifetime key.
  none,

  /// Expires within three days.
  warning,

  /// Expires within the hour.
  critical,

  /// Past its end date; the app is read-only.
  expired,

  /// No licence has been activated.
  unlicensed,

  /// Installed, but issued elsewhere or moved to another computer.
  invalid,
}

/// The outcome of evaluating an installed licence against the current clock.
///
/// Kept separate from the stored record so status can be recomputed on every
/// app start without touching the database.
class LicenceState {
  const LicenceState({
    required this.status,
    required this.daysRemaining,
    required this.graceDaysUsed,
    required this.graceDaysRemaining,
    this.payload,
    this.message = '',
    this.cachedActivation = false,
  });

  const LicenceState.unlicensed()
    : status = LicenseStatus.unlicensed,
      daysRemaining = 0,
      graceDaysUsed = 0,
      graceDaysRemaining = 0,
      payload = null,
      message = 'No licence has been activated on this computer.',
      cachedActivation = false;

  final LicenseStatus status;

  /// Days until expiry. Negative once expired; 0 when no licence is installed.
  final int daysRemaining;
  final int graceDaysUsed;
  final int graceDaysRemaining;
  final LicencePayload? payload;
  final String message;

  /// True when this state came from the cached 14-day activation window rather
  /// than a freshly confirmed subscription term.
  final bool cachedActivation;

  bool get allowsWrite => status.allowsWrite;
  bool get isActive => status == LicenseStatus.active;
  bool get isUsable => allowsWrite;

  /// True for a key issued without an end date; those never nag.
  bool get isLifetime => payload?.isLifetime ?? false;

  /// How the licence should be banner-ed at [now].
  ///
  /// Takes the clock as an argument so the whole matrix stays testable, the
  /// same way [LicenceEvaluator] does.
  LicenceUrgency urgencyAt(DateTime now) {
    switch (status) {
      case LicenseStatus.unlicensed:
        return LicenceUrgency.unlicensed;
      case LicenseStatus.invalid:
        return LicenceUrgency.invalid;
      case LicenseStatus.expired:
        return LicenceUrgency.expired;
      case LicenseStatus.inGrace:
        return LicenceUrgency.warning;
      case LicenseStatus.active:
        if (isLifetime) return LicenceUrgency.none;
        final remaining = payload!.expiresAt.toUtc().difference(now.toUtc());
        if (remaining <= const Duration(hours: 1)) {
          return LicenceUrgency.critical;
        }
        final warning = cachedActivation
            ? const Duration(days: 7)
            : const Duration(days: 3);
        if (remaining <= warning) return LicenceUrgency.warning;
        return LicenceUrgency.none;
    }
  }

  /// [urgencyAt] against the wall clock, for display code that has no injected
  /// time of its own.
  LicenceUrgency get urgency => urgencyAt(DateTime.now());

  /// Human wording for how long is left, e.g. `45 minutes` or `Lifetime`.
  String get remainingLabel {
    if (isLifetime) return 'Lifetime';
    final expiresAt = payload?.expiresAt;
    if (expiresAt == null) return '';
    final remaining = expiresAt.toUtc().difference(DateTime.now().toUtc());
    if (remaining.isNegative) return 'Expired';
    final totalMinutes = remaining.inMinutes;
    if (totalMinutes < 60) {
      return '$totalMinutes minute${totalMinutes == 1 ? '' : 's'}';
    }
    final totalHours = remaining.inHours;
    if (totalHours < 48) {
      return '$totalHours hour${totalHours == 1 ? '' : 's'}';
    }
    final days = remaining.inDays;
    return '$days day${days == 1 ? '' : 's'}';
  }

  /// Show a renewal banner in the last 30 days.
  ///
  /// A cached activation is a 14-day offline window, so warning from day one
  /// would leave a permanent banner on screen. It warns from the last seven
  /// days instead.
  bool get isExpiringSoon {
    if (status != LicenseStatus.active) return false;
    return daysRemaining <= (cachedActivation ? 7 : 30);
  }
}

/// Where a licence came from.
///
/// Offline keys are self-verifying and never expire locally; server licences
/// carry a short-lived token and must heartbeat inside the grace window.
enum LicenceSource {
  offline('offline'),
  server('server');

  const LicenceSource(this.storageKey);

  final String storageKey;

  static LicenceSource fromStorage(String value) =>
      values.firstWhere((e) => e.storageKey == value, orElse: () => offline);
}

/// A licence as stored on this machine.
class Licence {
  const Licence({
    required this.id,
    required this.key,
    required this.payload,
    required this.signature,
    required this.activatedAt,
    required this.installId,
    required this.machineId,
    this.lastValidatedAt,
    this.serverNonce,
    this.source = LicenceSource.offline,
  });

  final String id;

  /// The full `payload.signature` string the school was given.
  final String key;
  final LicencePayload payload;
  final String signature;
  final DateTime activatedAt;

  /// Stable per-installation identifier generated on first run.
  final String installId;
  final String machineId;
  final DateTime? lastValidatedAt;

  /// Optional token returned by the licence server on the last successful
  /// online validation, used to detect keys that were revoked.
  final String? serverNonce;

  /// Whether this record came from an offline key or the licence server.
  final LicenceSource source;

  bool get isServerLicence => source == LicenceSource.server;

  factory Licence.fromMap(Map<String, Object?> map) => Licence(
    id: readString(map, 'id'),
    key: readString(map, 'key'),
    payload: LicencePayload.fromJson(readMap(map, 'payload')),
    signature: readString(map, 'signature'),
    activatedAt: readDateTime(map, 'activated_at'),
    installId: readString(map, 'install_id'),
    machineId: readString(map, 'machine_id'),
    lastValidatedAt: readDateTimeOrNull(map, 'last_validated_at'),
    serverNonce: readStringOrNull(map, 'server_nonce'),
    source: LicenceSource.fromStorage(readString(map, 'source')),
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'key': key,
    'payload': encodeJson(payload.toJson()),
    'signature': signature,
    'activated_at': encodeDateTime(activatedAt),
    'install_id': installId,
    'machine_id': machineId,
    'last_validated_at': encodeDateTimeOrNull(lastValidatedAt),
    'server_nonce': serverNonce,
    'source': source.storageKey,
  };

  Licence copyWith({
    String? key,
    LicencePayload? payload,
    String? signature,
    DateTime? lastValidatedAt,
    String? serverNonce,
    String? machineId,
    LicenceSource? source,
  }) => Licence(
    id: id,
    key: key ?? this.key,
    payload: payload ?? this.payload,
    signature: signature ?? this.signature,
    activatedAt: activatedAt,
    installId: installId,
    machineId: machineId ?? this.machineId,
    lastValidatedAt: lastValidatedAt ?? this.lastValidatedAt,
    serverNonce: serverNonce ?? this.serverNonce,
    source: source ?? this.source,
  );
}
