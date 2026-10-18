import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Password hashing for locally stored accounts.
///
/// Passwords are never stored or synchronised in clear text: only a PBKDF2
/// digest and its salt reach the database, and the hash is used for local
/// verification when the school server is unreachable.
///
/// Storage format: `pbkdf2_sha256$<iterations>$<saltB64>$<hashB64>`.
class PasswordHasher {
  const PasswordHasher._();

  static const String _algorithm = 'pbkdf2_sha256';

  /// Deliberately modest: this runs on a school desktop CPU on every login.
  static const int defaultIterations = 20000;
  static const int _saltBytes = 16;
  static const int _keyBytes = 32;

  static final Random _random = Random.secure();

  /// Returns the stored representation for [password].
  static String hash(String password, {int iterations = defaultIterations}) {
    final salt = _randomBytes(_saltBytes);
    final derived = _pbkdf2(
      password: utf8.encode(password),
      salt: salt,
      iterations: iterations,
      keyLength: _keyBytes,
    );
    return '$_algorithm\$$iterations\$${base64.encode(salt)}\$${base64.encode(derived)}';
  }

  /// Constant-time comparison of [password] against a stored hash.
  ///
  /// Returns false for malformed input rather than throwing, so a corrupted row
  /// fails a login instead of crashing the app.
  static bool verify(String password, String stored) {
    final parts = stored.split(r'$');
    if (parts.length != 4 || parts[0] != _algorithm) return false;

    final iterations = int.tryParse(parts[1]);
    if (iterations == null || iterations <= 0) return false;

    final Uint8List salt;
    final Uint8List expected;
    try {
      salt = base64.decode(parts[2]);
      expected = base64.decode(parts[3]);
    } on FormatException {
      return false;
    }

    final actual = _pbkdf2(
      password: utf8.encode(password),
      salt: salt,
      iterations: iterations,
      keyLength: expected.length,
    );
    return _constantTimeEquals(actual, expected);
  }

  /// Whether a stored value is something this class produced.
  static bool isSupportedHash(String stored) =>
      stored.startsWith('$_algorithm\$');

  /// Iterations recorded inside a stored hash, or null when malformed.
  static int? iterationsOf(String stored) {
    final parts = stored.split(r'$');
    if (parts.length != 4) return null;
    return int.tryParse(parts[1]);
  }

  /// PBKDF2 with HMAC-SHA256 as the pseudo-random function (RFC 8018 §5.2).
  static Uint8List _pbkdf2({
    required List<int> password,
    required List<int> salt,
    required int iterations,
    required int keyLength,
  }) {
    final hmac = Hmac(sha256, password);
    const blockSize = 32; // SHA-256 output length.
    final blockCount = (keyLength / blockSize).ceil();
    final output = Uint8List(blockCount * blockSize);

    for (var block = 1; block <= blockCount; block++) {
      // U1 = PRF(password, salt || INT_BE32(block))
      var u = Uint8List.fromList(
        hmac.convert([...salt, ..._int32BigEndian(block)]).bytes,
      );
      final accumulator = Uint8List.fromList(u);

      // Remaining PRF applications, chained through U1..Un.
      for (var iteration = 1; iteration < iterations; iteration++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (var i = 0; i < accumulator.length; i++) {
          accumulator[i] ^= u[i];
        }
      }

      output.setRange((block - 1) * blockSize, block * blockSize, accumulator);
    }

    return Uint8List.sublistView(output, 0, keyLength);
  }

  static List<int> _int32BigEndian(int value) => [
        (value >> 24) & 0xff,
        (value >> 16) & 0xff,
        (value >> 8) & 0xff,
        value & 0xff,
      ];

  static Uint8List _randomBytes(int length) {
    final bytes = Uint8List(length);
    for (var i = 0; i < length; i++) {
      bytes[i] = _random.nextInt(256);
    }
    return bytes;
  }

  /// XOR-accumulated comparison; the loop always runs the full length.
  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
