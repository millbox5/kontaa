import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/licence.dart';
import 'package:kontaa/services/licence/licence_codec.dart';
import 'package:kontaa/services/licence/licence_service.dart';
import 'package:kontaa/services/licence/offline_licence.dart';

import '../support/test_context.dart';

/// A build compiled without `RSSMS_LICENCE_SECRET` used to refuse to start.
///
/// It now starts and simply loses the ability to read the legacy shared-secret
/// keys, so these tests pin down exactly which capability is lost — and prove
/// the Ed25519 keys the vendor actually issues keep working.
void main() {
  final placeholderCodec = LicenceCodec(
    secret: AppConfig.placeholderLicenceSecret,
  );

  late TestContext ctx;

  setUp(() async {
    ctx = await TestContext.create();
  });

  tearDown(() async {
    await ctx.dispose();
  });

  LicenceService service({
    required bool hmacEnabled,
    OfflineLicenceCodec? offline,
  }) {
    return LicenceService(
      licences: ctx.licences,
      school: ctx.school,
      codec: placeholderCodec,
      offlineCodec: offline,
      hmacEnabled: hmacEnabled,
      clock: () => DateTime.utc(2026, 3, 1),
    );
  }

  group('AppConfig', () {
    test('the default build carries the placeholder secret', () {
      expect(AppConfig().licenceSecret, AppConfig.placeholderLicenceSecret);
      expect(AppConfig().usesPlaceholderLicenceSecret, isTrue);
    });

    test('an unset dart-define counts as no secret', () {
      expect(
        const AppConfig(licenceSecret: '').usesPlaceholderLicenceSecret,
        isTrue,
      );
    });

    test('a real secret re-enables the shared-secret scheme', () {
      expect(
        const AppConfig(
          environment: Environment.production,
          licenceSecret: 'a-vendor-secret',
        ).usesPlaceholderLicenceSecret,
        isFalse,
      );
    });

    test('a debug build sends licence calls to the local backend', () {
      const config = AppConfig(allowLocalVerificationFallback: true);

      expect(config.licenceApiBaseUrl, 'http://localhost:8000');
    });

    test('a production build uses the deployed licence service', () {
      const config = AppConfig(environment: Environment.production);

      expect(config.licenceApiBaseUrl, 'https://api.kontaa.kaascan.com');
      // Auth, sync, the activation check and email codes are all one Python
      // backend now, reached at the same unified host.
      expect(
        config.verificationApiBaseUrl,
        'https://api.kontaa.kaascan.com',
      );
    });

    test('an explicit licence URL wins and is normalised', () {
      const config = AppConfig(
        licenceApiBaseUrlOverride: 'https://licences.example.com/',
      );

      expect(config.licenceApiBaseUrl, 'https://licences.example.com');
    });

    test('an explicit localhost override is not rewritten in production', () {
      // A debug build keeps Environment.production for auth and sync; the
      // localhost guard used to rewrite the licensing client back to
      // PocketBase, which has no licence routes.
      const config = AppConfig(
        environment: Environment.production,
        licenceApiBaseUrlOverride: 'http://localhost:8000',
      );

      expect(config.licenceApiBaseUrl, 'http://localhost:8000');
      expect(
        config
            .copyWith(apiBaseUrlOverride: config.licenceApiBaseUrl)
            .apiBaseUrl,
        'http://localhost:8000',
      );
    });
  });

  group('a placeholder build', () {
    test(
      'refuses an HMAC key with a message that names the real cause',
      () async {
        final key = placeholderCodec.createKey(_hmacPayload());
        // The same key is genuine as far as the codec is concerned: the refusal
        // comes from the build, not from a bad signature.
        expect(placeholderCodec.read(key).isValid, isTrue);

        final result = await service(hmacEnabled: false).activate(key);

        expect(result.succeeded, isFalse);
        expect(result.error, LicenceKeyError.offlineOnly);
        expect(result.message, contains('offline licence keys only'));
        expect(
          await ctx.licences.current(),
          isNull,
          reason: 'a refused activation must store nothing',
        );
      },
    );

    test('activates an Ed25519 key minted offline', () async {
      final vendor = await _Vendor.create();
      final key = await vendor.mint(_offlinePayload());
      final codec = OfflineLicenceCodec(publicKeyPem: vendor.publicKeyPem);

      // Self-check: the key really is valid before the service sees it.
      expect((await codec.read(key)).isValid, isTrue);

      final result = await service(
        hmacEnabled: false,
        offline: codec,
      ).activate(key);

      expect(result.succeeded, isTrue, reason: result.message);
      expect(result.state!.status, LicenseStatus.active);
      expect(result.state!.allowsWrite, isTrue);
      expect(
        (await service(hmacEnabled: false).installed())!.payload.licenceId,
        'LIC-OFFLINE-1',
      );
    });

    test('a key signed with the placeholder secret forges nothing', () {
      final shipped = LicenceCodec(secret: 'the-secret-ci-does-not-have');
      final forged = placeholderCodec.createKey(_hmacPayload());

      final result = shipped.read(forged);

      expect(result.isValid, isFalse);
      expect(result.error, LicenceKeyError.badSignature);
    });
  });

  group('a build with a real secret', () {
    test('still accepts the legacy keys', () async {
      final result = await service(
        hmacEnabled: true,
      ).activate(placeholderCodec.createKey(_hmacPayload()));

      expect(result.succeeded, isTrue, reason: result.message);
      expect(result.state!.allowsWrite, isTrue);
    });

    test('keeps the flag as the only gate', () async {
      expect(service(hmacEnabled: true).hmacEnabled, isTrue);
      expect(service(hmacEnabled: false).hmacEnabled, isFalse);
    });
  });
}

LicencePayload _hmacPayload() => LicencePayload(
  licenceId: 'LIC-HMAC-1',
  schoolCode: 'RW-001',
  schoolName: 'GS Kigali',
  plan: LicencePlan.standard,
  seats: 25,
  issuedAt: DateTime.utc(2026, 1, 1),
  expiresAt: DateTime.utc(2027, 1, 1),
  issuedTo: 'GS Kigali',
);

/// The payload shape `tools/rssms-license` writes, field for field.
Map<String, Object?> _offlinePayload() => {
  'v': 1,
  'licence_id': 'LIC-OFFLINE-1',
  'school_id': 'RW-001',
  'school_name': 'GS Kigali',
  'plan': 'standard',
  'seats': 25,
  'issued_at': '2026-01-01T00:00:00Z',
  'expires_at': '2027-01-01T00:00:00Z',
  'duration_label': '1 year',
  'machine_id': null,
  'issued_to': 'GS Kigali',
  'notes': '',
};

/// Throwaway vendor keypair, standing in for `keys/private.pem`.
///
/// Generated per run rather than read from disk: the real private key is
/// gitignored, and a test that needs it would break on a fresh checkout.
class _Vendor {
  _Vendor._(this.publicKeyPem, this._keyPair);

  final String publicKeyPem;
  final SimpleKeyPair _keyPair;

  static Future<_Vendor> create() async {
    final keyPair = await Ed25519().newKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    return _Vendor._(_spkiPem(publicKey.bytes), keyPair);
  }

  Future<String> mint(Map<String, Object?> payload) async {
    final signature = await Ed25519().sign(
      _canonical(payload),
      keyPair: _keyPair,
    );
    final token = _canonical({
      ...payload,
      'signature': base64Url.encode(signature.bytes).replaceAll('=', ''),
    });
    return base64Url.encode(token).replaceAll('=', '');
  }

  /// Sorted keys and no whitespace, matching the CLI's canonical JSON.
  static List<int> _canonical(Map<String, Object?> payload) {
    final keys = payload.keys.toList()..sort();
    return utf8.encode(jsonEncode({for (final key in keys) key: payload[key]}));
  }

  /// DER SubjectPublicKeyInfo: the 12-byte Ed25519 header plus the raw key, so
  /// [OfflineLicenceCodec] can unwrap it exactly like a real PEM.
  static String _spkiPem(List<int> raw) {
    final der = base64.encode(<int>[
      48,
      42,
      48,
      5,
      6,
      3,
      43,
      101,
      112,
      3,
      33,
      0,
      ...raw,
    ]);
    final wrapped = der.replaceAllMapped(
      RegExp(r'.{1,64}'),
      (match) => '${match[0]}\n',
    );
    return '-----BEGIN PUBLIC KEY-----\n$wrapped-----END PUBLIC KEY-----\n';
  }
}
