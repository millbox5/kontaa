import 'dart:convert';

import 'model_utils.dart';
import '../enums.dart';

/// Subscription tiers offered to schools.
enum LicencePlan {
  basic('basic', 'Basic', ['core']),
  standard('standard', 'Standard', ['core', 'reports', 'sync']),
  premium('premium', 'Premium', ['core', 'reports', 'sync', 'multi_store', 'audit']);

  const LicencePlan(this.storageKey, this.label, this.features);

  final String storageKey;
  final String label;
  final List<String> features;

  static LicencePlan fromStorage(String value) => values.firstWhere(
        (e) => e.storageKey == value,
        orElse: () => basic,
      );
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

  /// Hardware/installation fingerprint the licence is bound to. Null means the
  /// licence may be activated on any single machine.
  final String? machineId;
  final String issuedTo;
  final String notes;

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
        'machineId': machineId,
        'issuedTo': issuedTo,
        'notes': notes,
      };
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
  });

  const LicenceState.unlicensed()
      : status = LicenseStatus.unlicensed,
        daysRemaining = 0,
        graceDaysUsed = 0,
        graceDaysRemaining = 0,
        payload = null,
        message = 'No licence has been activated on this computer.';

  final LicenseStatus status;

  /// Days until expiry. Negative once expired; 0 when no licence is installed.
  final int daysRemaining;
  final int graceDaysUsed;
  final int graceDaysRemaining;
  final LicencePayload? payload;
  final String message;

  bool get allowsWrite => status.allowsWrite;
  bool get isActive => status == LicenseStatus.active;
  bool get isUsable => allowsWrite;

  /// Show a renewal banner in the last 30 days.
  bool get isExpiringSoon =>
      status == LicenseStatus.active && daysRemaining <= 30;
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
      };

  Licence copyWith({
    String? key,
    LicencePayload? payload,
    String? signature,
    DateTime? lastValidatedAt,
    String? serverNonce,
    String? machineId,
  }) =>
      Licence(
        id: id,
        key: key ?? this.key,
        payload: payload ?? this.payload,
        signature: signature ?? this.signature,
        activatedAt: activatedAt,
        installId: installId,
        machineId: machineId ?? this.machineId,
        lastValidatedAt: lastValidatedAt ?? this.lastValidatedAt,
        serverNonce: serverNonce ?? this.serverNonce,
      );
}
