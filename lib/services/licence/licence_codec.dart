import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../domain/models/licence.dart';

/// Why a licence key could not be read.
enum LicenceKeyError {
  empty('No licence key was entered.'),
  malformed(
    'This does not look like a licence key. '
    'Copy the whole key, including the dot.',
  ),
  badPayload('The licence key is damaged. Ask for a new one.'),
  badSignature('This licence key is not valid for this product.'),
  wrongSchool('This licence was issued to a different school.'),
  wrongMachine('This licence was issued for a different computer.'),
  badWindow('The licence dates are impossible. Ask for a new one.'),
  offlineOnly(
    'This build accepts offline licence keys only. Ask the vendor for a key '
    'issued by the Kontaa licence tool.',
  ),
  invalidCode('That code was not recognised. Check it and try again.'),
  codeUsed('That code has already been used on another computer.'),
  seatLimitReached(
    'All seats on this licence are in use. Ask your supplier to revoke an old '
    'device or add a seat.',
  ),
  deviceAlreadyActivated(
    'This computer already has an active seat. Use its existing code, or ask '
    'the supplier to reissue one.',
  ),
  notYetValid(
    'This licence is not valid yet. Check the dates with your supplier.',
  ),
  expired('This licence has expired. Ask your supplier for a renewal.'),
  revoked('This licence has been revoked. Contact your supplier.'),
  suspended('This licence is suspended. Contact your supplier.'),
  deviceMismatch(
    'This computer\'s hardware has changed. Ask your supplier to approve it.',
  ),
  devicePending(
    'This computer is waiting for the supplier to approve a hardware change.',
  ),
  rateLimited('Too many attempts. Wait a few minutes and try again.'),
  serverUnavailable(
    'The licence server could not be reached. Check the connection and try '
    'again.',
  ),
  offlineTooLong(
    'This installation has been offline for too long. Reconnect to the '
    'licence server to continue writing.',
  ),
  clockChanged(
    'This computer\'s clock was changed. Reconnect to the licence server to '
    'confirm the date.',
  ),
  reactivationRequired(
    'This activation is no longer valid. Enter your activation code again.',
  ),
  pairingInvalid(
    'That QR code was not recognised or was already used. Show a new one on '
    'the computer and scan it again.',
  ),
  pairingExpired(
    'That QR code has expired. Show a new one on the computer and scan it '
    'again.',
  ),
  phoneLimitReached(
    'This licence already has as many phones as it allows. Ask the '
    'administrator to remove one.',
  ),
  notAComputer(
    'Only an activated computer can add a phone. Scan the code shown on the '
    'school\'s computer instead.',
  ),
  serverError('The licence server could not complete the request.');

  const LicenceKeyError(this.message);

  final String message;
}

/// The result of reading a key: either a verified payload or an error.
class LicenceKeyResult {
  const LicenceKeyResult._({this.payload, this.signature, this.error});

  const LicenceKeyResult.valid(LicencePayload payload, String signature)
    : this._(payload: payload, signature: signature);

  const LicenceKeyResult.invalid(LicenceKeyError error) : this._(error: error);

  final LicencePayload? payload;
  final String? signature;
  final LicenceKeyError? error;

  bool get isValid => payload != null && error == null;

  String get message => error?.message ?? '';
}

/// Reads and verifies licence keys.
///
/// A key is `<base64url(payload JSON)>.<base64url(HMAC-SHA256)>`, which makes it
/// a single copy-pasteable string.
///
/// ## On the signature algorithm
///
/// The current implementation uses a shared-secret HMAC. That is honest about
/// what it is: whoever holds [secret] can mint keys, and the secret necessarily
/// ships inside the desktop binary, so a determined attacker can extract it and
/// generate their own licences. It stops casual sharing of a key between
/// schools, which is the realistic threat for a school stock system, and it
/// needs no extra dependencies.
///
/// For a licence that must resist a motivated attacker, swap in an asymmetric
/// scheme (Ed25519 or RSA-PSS): the vendor keeps the private key and the app
/// only ever holds the public one. [LicenceCodec] takes the verification step as
/// a constructor argument so that change is confined to one class.
class LicenceCodec {
  const LicenceCodec({required this.secret, LicenceSignatureVerifier? verifier})
    : _override = verifier;

  /// Shared secret used to produce and verify the signature.
  final String secret;

  /// Explicitly supplied scheme, or null to use the default HMAC one.
  final LicenceSignatureVerifier? _override;

  /// Separates the payload from the signature.
  static const String separator = '.';

  LicenceSignatureVerifier get verifier =>
      _override ?? const HmacLicenceVerifier();

  /// Builds a signed key. Vendor-side tooling uses this; the app only reads.
  String createKey(LicencePayload payload) {
    final encodedPayload = _encodePayload(payload);
    final signature = verifier.sign(encodedPayload, secret);
    return '$encodedPayload$separator$signature';
  }

  /// Parses a key and checks its signature.
  ///
  /// [expectedSchoolCode] and [machineId] are optional cross-checks: when given,
  /// a key issued to another school or computer is refused even though its
  /// signature is genuine.
  LicenceKeyResult read(
    String key, {
    String? expectedSchoolCode,
    String? machineId,
  }) {
    final trimmed = key.trim().replaceAll(RegExp(r'\s+'), '');
    if (trimmed.isEmpty) {
      return const LicenceKeyResult.invalid(LicenceKeyError.empty);
    }

    final parts = trimmed.split(separator);
    if (parts.length != 2 || parts[0].isEmpty || parts[1].isEmpty) {
      return const LicenceKeyResult.invalid(LicenceKeyError.malformed);
    }

    final payloadPart = parts[0];
    final signaturePart = parts[1];

    if (!verifier.verify(payloadPart, signaturePart, secret)) {
      return const LicenceKeyResult.invalid(LicenceKeyError.badSignature);
    }

    final LicencePayload payload;
    try {
      final decoded = jsonDecode(_decodeBase64(payloadPart));
      if (decoded is! Map) {
        return const LicenceKeyResult.invalid(LicenceKeyError.badPayload);
      }
      payload = LicencePayload.fromJson(
        decoded.map((k, v) => MapEntry(k.toString(), v)),
      );
    } on FormatException {
      return const LicenceKeyResult.invalid(LicenceKeyError.badPayload);
    }

    if (payload.licenceId.isEmpty ||
        payload.schoolCode.isEmpty ||
        !payload.expiresAt.isAfter(payload.issuedAt)) {
      return const LicenceKeyResult.invalid(LicenceKeyError.badWindow);
    }

    if (expectedSchoolCode != null &&
        expectedSchoolCode.isNotEmpty &&
        payload.schoolCode != expectedSchoolCode) {
      return const LicenceKeyResult.invalid(LicenceKeyError.wrongSchool);
    }

    // A key issued without a machine id is valid on whichever single machine
    // activates it first; the activation server records that binding.
    if (machineId != null &&
        payload.machineId != null &&
        payload.machineId!.isNotEmpty &&
        payload.machineId != machineId) {
      return const LicenceKeyResult.invalid(LicenceKeyError.wrongMachine);
    }

    return LicenceKeyResult.valid(payload, signaturePart);
  }

  /// The machine binding recorded inside a key, if any.
  static String? machineIdOf(String key) {
    try {
      final part = key.trim().split(separator).first;
      final decoded = jsonDecode(_decodeBase64(part));
      if (decoded is Map) return decoded['machineId'] as String?;
    } on Object {
      return null;
    }
    return null;
  }

  static String _encodePayload(LicencePayload payload) =>
      _encodeBase64(utf8.encode(payload.canonicalJson()));

  static String _encodeBase64(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static String _decodeBase64(String value) {
    // base64url without padding, as produced above.
    final padded = value.padRight((value.length + 3) & ~3, '=');
    return utf8.decode(base64Url.decode(padded));
  }
}

/// Swappable signature scheme, so an asymmetric implementation can replace the
/// shared-secret one without touching the rest of the licence code.
abstract class LicenceSignatureVerifier {
  const LicenceSignatureVerifier();

  String sign(String encodedPayload, String secret);

  bool verify(String encodedPayload, String signature, String secret);
}

/// HMAC-SHA256, compared in constant time.
class HmacLicenceVerifier extends LicenceSignatureVerifier {
  const HmacLicenceVerifier();

  @override
  String sign(String encodedPayload, String secret) {
    final mac = Hmac(
      sha256,
      utf8.encode(secret),
    ).convert(utf8.encode(encodedPayload));
    return base64Url.encode(mac.bytes).replaceAll('=', '');
  }

  @override
  bool verify(String encodedPayload, String signature, String secret) {
    final expected = sign(encodedPayload, secret);
    return _constantTimeEquals(expected, signature);
  }

  /// Length-independent, branch-free comparison of two strings.
  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
