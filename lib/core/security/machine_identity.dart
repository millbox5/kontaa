import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Builds the fingerprint a licence is activated against.
///
/// The value must be *stable* for one installation and *different* between
/// installations, so it combines the per-install UUID with host details. It is
/// hashed rather than stored raw so the licence file never leaks the hostname.
class MachineIdentity {
  const MachineIdentity._();

  /// Derives the fingerprint from a per-install UUID and the host.
  ///
  /// Pass [installId] from the `install` table; [hostName] and [platform] are
  /// injectable so the derivation can be unit tested deterministically.
  static String fingerprint({
    required String installId,
    String? hostName,
    String? platform,
    String? platformVersion,
  }) {
    final parts = [
      installId,
      hostName ?? _hostName(),
      platform ?? Platform.operatingSystem,
      platformVersion ?? Platform.operatingSystemVersion,
    ];
    final digest = sha256.convert(utf8.encode(parts.join('|')));
    return digest.toString().substring(0, 32);
  }

  /// Human-readable label shown on the licence screen so a user can confirm
  /// they are activating the right computer.
  static String describe({
    String? hostName,
    String? platform,
  }) {
    final os = platform ?? Platform.operatingSystem;
    final host = hostName ?? _hostName();
    return '$host ($os)';
  }

  static String _hostName() {
    try {
      // The server package is only imported lazily: reading the hostname is
      // not worth an extra dependency, so fall back to the platform name.
      return Platform.localHostname.isEmpty
          ? 'unknown-host'
          : Platform.localHostname;
    } on Object {
      return 'unknown-host';
    }
  }
}
