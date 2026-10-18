import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../../domain/models/licence.dart';
import 'licence_codec.dart';

/// Reads licence keys signed with Ed25519 and verified offline.
///
/// These keys are issued by `tools/rssms-license` and look like one long
/// base64url token whose payload contains its own `signature` field — a
/// different shape from the older `payload.signature` HMAC keys, so the two
/// schemes never collide and both keep working.
///
/// Verification needs only [publicKeyPem], which ships inside the app. No
/// server, no network, no secret: the private key stays with the vendor.
class OfflineLicenceCodec {
  const OfflineLicenceCodec({required this.publicKeyPem});

  /// The Ed25519 public key in PEM form, bundled as `assets/keys/public.pem`.
  final String publicKeyPem;

  /// Version of the offline key format this class understands.
  static const int supportedVersion = 1;

  /// A lifetime key has no end date; the model needs a real [DateTime], so it
  /// is represented by this instant. It is far enough out that no dated key
  /// will ever be mistaken for it.
  static final DateTime lifetimeSentinel = DateTime.utc(9999, 12, 31);

  /// True when [key] has the shape of an offline key rather than an HMAC one.
  ///
  /// Offline keys are a single token with no `.` separator; the older HMAC
  /// format is exactly two dot-separated parts.
  static bool looksLikeOfflineKey(String key) {
    final trimmed = key.trim().replaceAll(RegExp(r'\s+'), '');
    if (trimmed.isEmpty || trimmed.contains(LicenceCodec.separator)) {
      return false;
    }
    final payload = tryDecode(trimmed);
    return payload != null &&
        payload.containsKey('signature') &&
        payload['v'] is int;
  }

  /// Decodes the payload without checking the signature, or null.
  static Map<String, Object?>? tryDecode(String key) {
    try {
      final padding = '=' * ((4 - key.length % 4) % 4);
      final bytes = base64Url.decode('$key$padding');
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) return null;
      return decoded.map((k, v) => MapEntry(k.toString(), v));
    } on Object {
      return null;
    }
  }

  /// Verifies [key] and returns the payload, or an error the operator can fix.
  Future<LicenceKeyResult> read(
    String key, {
    String? expectedSchoolCode,
    String? machineId,
  }) async {
    final trimmed = key.trim().replaceAll(RegExp(r'\s+'), '');
    if (trimmed.isEmpty) {
      return const LicenceKeyResult.invalid(LicenceKeyError.empty);
    }

    final payload = tryDecode(trimmed);
    if (payload == null) {
      return const LicenceKeyResult.invalid(LicenceKeyError.malformed);
    }

    final signatureB64 = payload['signature'];
    if (signatureB64 is! String || signatureB64.isEmpty) {
      return const LicenceKeyResult.invalid(LicenceKeyError.badSignature);
    }

    final version = payload['v'];
    if (version is! int || version != supportedVersion) {
      return const LicenceKeyResult.invalid(LicenceKeyError.badPayload);
    }

    if (!await _verifySignature(payload, signatureB64)) {
      return const LicenceKeyResult.invalid(LicenceKeyError.badSignature);
    }

    final LicencePayload parsed;
    try {
      parsed = _toPayload(payload);
    } on FormatException {
      return const LicenceKeyResult.invalid(LicenceKeyError.badPayload);
    }

    if (parsed.licenceId.isEmpty || parsed.schoolCode.isEmpty) {
      return const LicenceKeyResult.invalid(LicenceKeyError.badPayload);
    }

    if (!parsed.isLifetime && !parsed.expiresAt.isAfter(parsed.issuedAt)) {
      return const LicenceKeyResult.invalid(LicenceKeyError.badWindow);
    }

    if (expectedSchoolCode != null &&
        expectedSchoolCode.isNotEmpty &&
        parsed.schoolCode != expectedSchoolCode) {
      return const LicenceKeyResult.invalid(LicenceKeyError.wrongSchool);
    }

    if (machineId != null &&
        parsed.machineId != null &&
        parsed.machineId!.isNotEmpty &&
        parsed.machineId != machineId) {
      return const LicenceKeyResult.invalid(LicenceKeyError.wrongMachine);
    }

    return LicenceKeyResult.valid(parsed, signatureB64);
  }

  Future<bool> _verifySignature(
    Map<String, Object?> payload,
    String signatureB64,
  ) async {
    try {
      final publicKeyBytes = _pemToRaw(publicKeyPem);
      final signatureBytes = _decodeBase64(signatureB64);
      if (publicKeyBytes.length != 32 || signatureBytes.length != 64) {
        return false;
      }

      final algorithm = Ed25519();
      return await algorithm.verify(
        _canonicalBytes(payload),
        signature: Signature(
          signatureBytes,
          publicKey: SimplePublicKey(publicKeyBytes, type: KeyPairType.ed25519),
        ),
      );
    } on Object {
      // A malformed key or an unreadable public key is a failed verification,
      // not a crash: the caller turns this into a message for the operator.
      return false;
    }
  }

  /// Rebuilds the exact bytes the vendor signed.
  ///
  /// Keys are sorted and separators are compact so the string is reproducible
  /// regardless of map order, and non-ASCII is left raw to match the CLI's
  /// `ensure_ascii=False` — which is what lets "École" verify.
  static List<int> _canonicalBytes(Map<String, Object?> payload) {
    final entries = payload.entries
        .where((entry) => entry.key != 'signature')
        .toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final ordered = <String, Object?>{
      for (final entry in entries) entry.key: entry.value,
    };
    return utf8.encode(jsonEncode(ordered));
  }

  static LicencePayload _toPayload(Map<String, Object?> json) {
    final expiresRaw = json['expires_at'];
    final isLifetime = expiresRaw == null;

    return LicencePayload(
      licenceId: _readString(json, 'licence_id'),
      schoolCode: _readString(json, 'school_id'),
      schoolName: _readString(json, 'school_name'),
      plan: LicencePlan.fromStorage(_readString(json, 'plan')),
      seats: _readInt(json, 'seats'),
      issuedAt: _readDateTime(json, 'issued_at'),
      expiresAt: isLifetime
          ? lifetimeSentinel
          : _readDateTime(json, 'expires_at'),
      durationLabel: _readString(json, 'duration_label'),
      machineId: _readStringOrNull(json, 'machine_id'),
      issuedTo: _readString(json, 'issued_to'),
      notes: _readString(json, 'notes'),
    );
  }

  /// Extracts the raw 32-byte Ed25519 key from a PEM file.
  ///
  /// The PEM body is a DER SubjectPublicKeyInfo structure — a 12-byte header
  /// followed by the 32-byte key — so it has to be unwrapped before Ed25519
  /// will accept it. Feeding the whole 44-byte blob in fails the length check.
  static List<int> _pemToRaw(String pem) {
    final body = pem
        .replaceAll(RegExp(r'-----BEGIN [^-]+-----'), '')
        .replaceAll(RegExp(r'-----END [^-]+-----'), '')
        .replaceAll(RegExp(r'\s'), '');
    final der = _decodeBase64(body);

    // `03 21 00` marks a 33-byte BIT STRING: one unused-bits byte plus the
    // 32-byte key. An Ed25519 SPKI always contains exactly one.
    for (var i = 0; i + 35 <= der.length; i++) {
      if (der[i] == 0x03 && der[i + 1] == 0x21 && der[i + 2] == 0x00) {
        return der.sublist(i + 3, i + 35);
      }
    }
    // Not a structure we recognise; the caller's length check reports it.
    return der;
  }

  static List<int> _decodeBase64(String value) {
    final padding = '=' * ((4 - value.length % 4) % 4);
    return base64Url.decode('$value$padding');
  }

  static String _readString(Map<String, Object?> json, String key) {
    final value = json[key];
    return value == null ? '' : value.toString();
  }

  static String? _readStringOrNull(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value == null || value.toString().isEmpty) return null;
    return value.toString();
  }

  static int _readInt(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  static DateTime _readDateTime(Map<String, Object?> json, String key) {
    final value = _readString(json, key);
    if (value.isEmpty) {
      throw const FormatException('missing timestamp');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null) throw const FormatException('unparseable timestamp');
    return parsed.toUtc();
  }
}
