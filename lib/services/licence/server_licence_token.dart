import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../../domain/models/licence.dart';
import 'licence_codec.dart';

/// A verified server-issued licence token.
///
/// The token is the same Ed25519 envelope used by offline keys, but its payload
/// is snake_case and carries heartbeat metadata (`exp`, `jti`, `server_time`).
/// Verification needs only the public key bundled in the app.
class ServerLicenceToken {
  const ServerLicenceToken({
    required this.payload,
    required this.signature,
    required this.expiresAt,
    required this.issuedAt,
    required this.serverTime,
    required this.jti,
    required this.deviceFingerprint,
    required this.seatId,
    required this.state,
  });

  final LicencePayload payload;
  final String signature;

  /// When the heartbeat token itself expires. This is shorter than the licence
  /// term; the app may keep working offline only inside the grace window.
  final DateTime expiresAt;
  final DateTime issuedAt;

  /// The server's clock when the token was minted.
  final DateTime serverTime;
  final String jti;
  final String deviceFingerprint;
  final String seatId;

  /// `active`, `in_grace` or `expired` according to the server.
  final String state;
}

/// The outcome of reading a server token.
class ServerTokenResult {
  const ServerTokenResult._({this.token, this.error});

  const ServerTokenResult.valid(ServerLicenceToken token)
    : this._(token: token);

  const ServerTokenResult.invalid(LicenceKeyError error) : this._(error: error);

  final ServerLicenceToken? token;
  final LicenceKeyError? error;

  bool get isValid => token != null && error == null;

  String get message => error?.message ?? '';
}

/// Verifies tokens signed by the licensing authority.
class ServerLicenceTokenCodec {
  const ServerLicenceTokenCodec({required this.publicKeyPem});

  final String publicKeyPem;

  static const int supportedVersion = 1;

  Future<ServerTokenResult> read(
    String token, {
    String? expectedSchoolCode,
    String? machineId,
  }) async {
    final trimmed = token.trim().replaceAll(RegExp(r'\s+'), '');
    if (trimmed.isEmpty) {
      return const ServerTokenResult.invalid(LicenceKeyError.empty);
    }

    final payload = _decode(trimmed);
    if (payload == null) {
      return const ServerTokenResult.invalid(LicenceKeyError.malformed);
    }

    final version = payload['v'];
    if (version is! int || version != supportedVersion) {
      return const ServerTokenResult.invalid(LicenceKeyError.badPayload);
    }
    if (payload['typ'] != 'licence') {
      return const ServerTokenResult.invalid(LicenceKeyError.badPayload);
    }

    final signature = payload['signature'];
    if (signature is! String || signature.isEmpty) {
      return const ServerTokenResult.invalid(LicenceKeyError.badSignature);
    }
    if (!await _verifySignature(payload, signature)) {
      return const ServerTokenResult.invalid(LicenceKeyError.badSignature);
    }

    final LicencePayload parsed;
    final DateTime tokenExpiry;
    final DateTime issuedAt;
    final DateTime serverTime;
    try {
      parsed = _toPayload(payload);
      tokenExpiry = _readEpoch(payload, 'exp');
      issuedAt = _readDateTime(payload, 'issued_at');
      serverTime = _readDateTime(payload, 'server_time');
    } on FormatException {
      return const ServerTokenResult.invalid(LicenceKeyError.badPayload);
    }

    if (parsed.licenceId.isEmpty || parsed.schoolCode.isEmpty) {
      return const ServerTokenResult.invalid(LicenceKeyError.badPayload);
    }
    if (!parsed.isLifetime && !parsed.expiresAt.isAfter(parsed.issuedAt)) {
      return const ServerTokenResult.invalid(LicenceKeyError.badWindow);
    }

    if (expectedSchoolCode != null &&
        expectedSchoolCode.isNotEmpty &&
        parsed.schoolCode != expectedSchoolCode) {
      return const ServerTokenResult.invalid(LicenceKeyError.wrongSchool);
    }

    final bound = _readStringOrNull(payload, 'machine_id');
    if (machineId != null &&
        machineId.isNotEmpty &&
        bound != null &&
        bound.isNotEmpty &&
        bound != machineId) {
      return const ServerTokenResult.invalid(LicenceKeyError.wrongMachine);
    }

    return ServerTokenResult.valid(
      ServerLicenceToken(
        payload: parsed,
        signature: signature,
        expiresAt: tokenExpiry,
        issuedAt: issuedAt,
        serverTime: serverTime,
        jti: _readString(payload, 'jti'),
        deviceFingerprint: _readString(payload, 'device_fingerprint'),
        seatId: _readString(payload, 'seat_id'),
        state: _readString(payload, 'state'),
      ),
    );
  }

  static Map<String, Object?>? _decode(String token) {
    try {
      final padding = '=' * ((4 - token.length % 4) % 4);
      final bytes = base64Url.decode('$token$padding');
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) return null;
      return decoded.map((k, v) => MapEntry(k.toString(), v));
    } on Object {
      return null;
    }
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
      return await Ed25519().verify(
        _canonicalBytes(payload),
        signature: Signature(
          signatureBytes,
          publicKey: SimplePublicKey(publicKeyBytes, type: KeyPairType.ed25519),
        ),
      );
    } on Object {
      return false;
    }
  }

  static List<int> _canonicalBytes(Map<String, Object?> payload) {
    final entries =
        payload.entries.where((entry) => entry.key != 'signature').toList()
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
          ? DateTime.utc(9999, 12, 31)
          : _readDateTime(json, 'expires_at'),
      durationLabel: _readString(json, 'duration_label'),
      machineId: _readStringOrNull(json, 'machine_id'),
      issuedTo: _readString(json, 'issued_to'),
      notes: _readString(json, 'notes'),
    );
  }

  static List<int> _pemToRaw(String pem) {
    final body = pem
        .replaceAll(RegExp(r'-----BEGIN [^-]+-----'), '')
        .replaceAll(RegExp(r'-----END [^-]+-----'), '')
        .replaceAll(RegExp(r'\s'), '');
    final der = _decodeBase64(body);
    for (var i = 0; i + 35 <= der.length; i++) {
      if (der[i] == 0x03 && der[i + 1] == 0x21 && der[i + 2] == 0x00) {
        return der.sublist(i + 3, i + 35);
      }
    }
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

  static DateTime _readEpoch(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is! num) throw const FormatException('missing epoch');
    return DateTime.fromMillisecondsSinceEpoch(
      value.toInt() * 1000,
      isUtc: true,
    );
  }
}
