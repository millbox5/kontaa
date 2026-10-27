import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/licence.dart';
import 'package:kontaa/services/licence/licence_codec.dart';
import 'package:kontaa/services/licence/licence_evaluator.dart';
import 'package:kontaa/services/licence/phone_pairing_code.dart';
import 'package:kontaa/services/licence/server_licence_api.dart';
import 'package:kontaa/services/licence/server_licence_runtime.dart';
import 'package:kontaa/services/licence/server_licence_token.dart';

import '../support/test_context.dart';

class _MemorySecrets implements LicenceSecretStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// A fake that returns a token built after it sees the fingerprint.
class _SigningApi implements ServerLicenceApi {
  _SigningApi(this.signer);

  final Future<String> Function(String fingerprint) signer;

  /// When set, heartbeats are refused with this server error code.
  String? heartbeatRefusal;

  @override
  DioClient get client => throw UnimplementedError();

  @override
  Future<ServerLicenceSession> activate({
    required String code,
    required String deviceFingerprint,
    required String machineId,
    required String deviceName,
    required String installId,
    required String appVersion,
  }) async => _session(deviceFingerprint);

  @override
  Future<ServerLicenceSession> heartbeat({
    required String refreshToken,
    required String deviceFingerprint,
    required String machineId,
    required String appVersion,
  }) async {
    final refusal = heartbeatRefusal;
    if (refusal != null) {
      return ServerLicenceSession(accepted: false, error: refusal);
    }
    return _session(deviceFingerprint);
  }

  /// Pair tokens the fake server has handed out, and the ones already used.
  final Set<String> issuedPairTokens = {};
  final Set<String> usedPairTokens = {};
  String? lastPairingRefresh;

  @override
  Future<PhonePairingTicket> startPairing({
    required String refreshToken,
    required String deviceFingerprint,
    required String machineId,
  }) async {
    lastPairingRefresh = refreshToken;
    final token = 'pair-token-${issuedPairTokens.length}-abcdefghijklmnop';
    issuedPairTokens.add(token);
    return PhonePairingTicket(
      accepted: true,
      token: token,
      expiresAt: DateTime.utc(2026, 3, 1, 0, 10),
      schoolCode: 'RW-001',
      schoolName: 'Test School',
      phonesUsed: 0,
      phonesAllowed: 6,
    );
  }

  @override
  Future<ServerLicenceSession> redeemPairing({
    required String pairToken,
    required String deviceFingerprint,
    required String machineId,
    required String deviceName,
    required String installId,
    required String appVersion,
  }) async {
    if (!issuedPairTokens.contains(pairToken) ||
        !usedPairTokens.add(pairToken)) {
      return const ServerLicenceSession(
        accepted: false,
        error: 'pairing_invalid',
      );
    }
    return _session(deviceFingerprint);
  }

  Future<ServerLicenceSession> _session(String fingerprint) async {
    final token = await signer(fingerprint);
    return ServerLicenceSession(
      accepted: true,
      token: token,
      refreshToken: 'refresh-token',
      tokenExpiresAt: DateTime.utc(2026, 3, 3),
      serverTime: DateTime.utc(2026, 3, 1),
      heartbeatIntervalSeconds: 3600,
      heartbeatGraceSeconds: 7200,
    );
  }
}

Future<SimpleKeyPair> _keyPair() => Ed25519().newKeyPair();

Future<String> _publicPem(SimpleKeyPair pair) async {
  final publicKey = await pair.extractPublicKey();
  final header = [
    0x30,
    0x2a,
    0x30,
    0x05,
    0x06,
    0x03,
    0x2b,
    0x65,
    0x70,
    0x03,
    0x21,
    0x00,
  ];
  final der = [...header, ...publicKey.bytes];
  final body = base64Encode(der);
  return '-----BEGIN PUBLIC KEY-----\n$body\n-----END PUBLIC KEY-----\n';
}

Future<String> _signedToken(
  SimpleKeyPair pair, {
  required String fingerprint,
  String state = 'active',
  String licenceId = 'KON-TEST',
}) async {
  final payload = <String, Object?>{
    'v': 1,
    'typ': 'licence',
    'kid': 'test',
    'licence_id': licenceId,
    'school_id': 'RW-001',
    'school_name': 'Test School',
    'plan': 'standard',
    'seats': 2,
    'issued_at': '2026-01-01T00:00:00Z',
    'expires_at': '2027-01-01T00:00:00Z',
    'duration_label': '365 days',
    'machine_id': fingerprint,
    'issued_to': '',
    'notes': '',
    'features': ['core'],
    'device_fingerprint': fingerprint,
    'device_id': 'device-1',
    'seat_id': 'seat-1',
    'state': state,
    'jti': 'jti-1',
    'iat': 1772323200,
    'nbf': 1772322900,
    'exp': 1772496000,
    'server_time': '2026-03-01T00:00:00Z',
  };
  final entries = payload.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final ordered = <String, Object?>{
    for (final entry in entries) entry.key: entry.value,
  };
  final signature = await Ed25519().sign(
    utf8.encode(jsonEncode(ordered)),
    keyPair: pair,
  );
  final full = {
    ...ordered,
    'signature': base64UrlEncode(signature.bytes).replaceAll('=', ''),
  };
  return base64UrlEncode(utf8.encode(jsonEncode(full))).replaceAll('=', '');
}

void main() {
  test('a server token verifies and carries its heartbeat metadata', () async {
    final pair = await _keyPair();
    final codec = ServerLicenceTokenCodec(publicKeyPem: await _publicPem(pair));
    final token = await _signedToken(pair, fingerprint: 'machine-a');

    final result = await codec.read(token, machineId: 'machine-a');

    expect(result.isValid, isTrue, reason: result.message);
    expect(result.token!.payload.licenceId, 'KON-TEST');
    expect(result.token!.payload.machineId, 'machine-a');
    expect(result.token!.expiresAt, DateTime.utc(2026, 3, 3));
    expect(result.token!.jti, 'jti-1');
    expect(result.token!.state, 'active');
  });

  test('a token bound to another machine is refused', () async {
    final pair = await _keyPair();
    final codec = ServerLicenceTokenCodec(publicKeyPem: await _publicPem(pair));
    final token = await _signedToken(pair, fingerprint: 'machine-a');

    final result = await codec.read(token, machineId: 'machine-b');

    expect(result.error, LicenceKeyError.wrongMachine);
  });

  test('tampering with the payload breaks the signature', () async {
    final pair = await _keyPair();
    final codec = ServerLicenceTokenCodec(publicKeyPem: await _publicPem(pair));
    final token = await _signedToken(pair, fingerprint: 'machine-a');
    final decoded = utf8.decode(
      base64Url.decode(token.padRight((token.length + 3) & ~3, '=')),
    );
    final tampered = base64UrlEncode(
      utf8.encode(decoded.replaceFirst('KON-TEST', 'KON-EVIL')),
    ).replaceAll('=', '');

    final result = await codec.read(tampered, machineId: 'machine-a');

    expect(result.error, LicenceKeyError.badSignature);
  });

  test('runtime activates, heartbeats and applies the offline guard', () async {
    final ctx = await TestContext.create();
    addTearDown(ctx.dispose);
    await ctx.school.create(
      name: 'Test School',
      code: 'RW-001',
      type: SchoolType.secondary,
      district: 'Gasabo',
      sector: 'Remera',
      cell: 'Nyabisindu',
      village: 'Amahoro',
      phone: '0788000000',
      email: 'info@test.rw',
      headTeacherName: 'J. Mutabazi',
      academicYear: '2026',
    );

    final pair = await _keyPair();
    final codec = ServerLicenceTokenCodec(publicKeyPem: await _publicPem(pair));
    final secrets = _MemorySecrets();
    var now = DateTime.utc(2026, 3, 1);
    final runtime = ServerLicenceRuntime(
      licences: ctx.licences,
      school: ctx.school,
      api: _SigningApi(
        (fingerprint) => _signedToken(pair, fingerprint: fingerprint),
      ),
      codec: codec,
      secrets: secrets,
      clock: () => now,
    );

    expect(await runtime.activate('123 456'), isNull);

    final licence = (await ctx.licences.current())!;
    expect(licence.source, LicenceSource.server);
    expect(licence.payload.licenceId, 'KON-TEST');
    expect(licence.key, isEmpty);

    var state = const LicenceEvaluator().evaluate(licence, now: now);
    state = await runtime.guard(licence, state, now: now);
    expect(state.allowsWrite, isTrue, reason: state.message);

    // A heartbeat is due after the server interval and rotates the refresh.
    now = now.add(const Duration(hours: 2));
    expect(await runtime.heartbeatIfDue(), isNull);
    expect(secrets.values['kontaa.licence.sequence'], '2');

    // Winding the clock back is a tamper signal.
    now = now.subtract(const Duration(days: 1));
    state = const LicenceEvaluator().evaluate(licence, now: now);
    state = await runtime.guard(licence, state, now: now);
    expect(state.status, LicenseStatus.invalid);
    expect(state.message, contains('clock'));
  });

  test('an unknown heartbeat refusal does not lock a valid licence', () async {
    final ctx = await TestContext.create();
    addTearDown(ctx.dispose);
    await ctx.school.create(
      name: 'Test School',
      code: 'RW-001',
      type: SchoolType.secondary,
      district: 'Gasabo',
      sector: 'Remera',
      cell: 'Nyabisindu',
      village: 'Amahoro',
      phone: '0788000000',
      email: 'info@test.rw',
      headTeacherName: 'J. Mutabazi',
      academicYear: '2026',
    );

    final pair = await _keyPair();
    final api = _SigningApi(
      (fingerprint) => _signedToken(pair, fingerprint: fingerprint),
    );
    final secrets = _MemorySecrets();
    var now = DateTime.utc(2026, 3, 1);
    final runtime = ServerLicenceRuntime(
      licences: ctx.licences,
      school: ctx.school,
      api: api,
      codec: ServerLicenceTokenCodec(publicKeyPem: await _publicPem(pair)),
      secrets: secrets,
      clock: () => now,
    );
    expect(await runtime.activate('123456'), isNull);
    final licence = (await ctx.licences.current())!;

    // The server answers, but with a fault this build cannot interpret: the
    // licence stays usable and is retried instead of being locked.
    api.heartbeatRefusal = 'server_error';
    now = now.add(const Duration(hours: 2));
    expect(await runtime.heartbeatIfDue(), isNull);
    expect(secrets.values.containsKey('kontaa.licence.lock'), isFalse);

    var state = const LicenceEvaluator().evaluate(licence, now: now);
    state = await runtime.guard(licence, state, now: now);
    expect(state.allowsWrite, isTrue, reason: state.message);

    // A refusal that names a real problem still locks.
    api.heartbeatRefusal = 'licence_suspended';
    final locked = await runtime.heartbeatIfDue(force: true);
    expect(locked, isNotNull);
    expect(locked!.status, LicenseStatus.invalid);
    expect(secrets.values['kontaa.licence.lock'], 'suspended');
  });

  test('runtime locks after the offline grace window', () async {
    final ctx = await TestContext.create();
    addTearDown(ctx.dispose);
    await ctx.school.create(
      name: 'Test School',
      code: 'RW-001',
      type: SchoolType.secondary,
      district: 'Gasabo',
      sector: 'Remera',
      cell: 'Nyabisindu',
      village: 'Amahoro',
      phone: '0788000000',
      email: 'info@test.rw',
      headTeacherName: 'J. Mutabazi',
      academicYear: '2026',
    );
    final pair = await _keyPair();
    final runtime = ServerLicenceRuntime(
      licences: ctx.licences,
      school: ctx.school,
      api: _SigningApi(
        (fingerprint) => _signedToken(pair, fingerprint: fingerprint),
      ),
      codec: ServerLicenceTokenCodec(publicKeyPem: await _publicPem(pair)),
      secrets: _MemorySecrets(),
      clock: () => DateTime.utc(2026, 3, 1),
    );
    await runtime.activate('123456');
    final licence = (await ctx.licences.current())!;

    final later = DateTime.utc(2026, 3, 10);
    var state = const LicenceEvaluator().evaluate(licence, now: later);
    state = await runtime.guard(licence, state, now: later);

    expect(state.status, LicenseStatus.invalid);
    expect(state.message, contains('offline'));
  });

  test('a computer\'s QR code activates a phone, once', () async {
    final ctx = await TestContext.create();
    addTearDown(ctx.dispose);
    await ctx.school.create(
      name: 'Test School',
      code: 'RW-001',
      type: SchoolType.secondary,
      district: 'Gasabo',
      sector: 'Remera',
      cell: 'Nyabisindu',
      village: 'Amahoro',
      phone: '0788000000',
      email: 'info@test.rw',
      headTeacherName: 'J. Mutabazi',
      academicYear: '2026',
    );

    final pair = await _keyPair();
    final codec = ServerLicenceTokenCodec(publicKeyPem: await _publicPem(pair));
    final api = _SigningApi(
      (fingerprint) => _signedToken(pair, fingerprint: fingerprint),
    );
    ServerLicenceRuntime runtimeWith(_MemorySecrets secrets) =>
        ServerLicenceRuntime(
          licences: ctx.licences,
          school: ctx.school,
          api: api,
          codec: codec,
          secrets: secrets,
          clock: () => DateTime.utc(2026, 3, 1),
        );

    // The computer is activated, so it can ask for a QR code.
    final computer = runtimeWith(_MemorySecrets());
    expect(await computer.activate('123456'), isNull);
    final started = await computer.startPhonePairing();
    expect(started.error, isNull);
    expect(api.lastPairingRefresh, 'refresh-token');
    final qr = PhonePairingCode.encode(
      token: started.ticket!.token,
      schoolCode: started.ticket!.schoolCode,
      schoolName: started.ticket!.schoolName,
    );
    expect(PhonePairingCode.schoolNameFrom(qr), 'Test School');

    // The phone (a fresh install) scans it and is licensed.
    await ctx.licences.clear();
    final phone = runtimeWith(_MemorySecrets());
    expect(await phone.activateFromPairing(qr), isNull);
    final licence = (await ctx.licences.current())!;
    expect(licence.source, LicenceSource.server);
    expect(licence.payload.licenceId, 'KON-TEST');

    // A second scan of the same code is refused by the server.
    expect(await phone.activateFromPairing(qr), LicenceKeyError.pairingInvalid);
    // Anything that is not a Kontaa code never reaches the server.
    expect(
      await phone.activateFromPairing('https://example.com/?t=abc'),
      LicenceKeyError.pairingInvalid,
    );
  });

  test('a device without a server session cannot show a QR code', () async {
    final ctx = await TestContext.create();
    addTearDown(ctx.dispose);
    final pair = await _keyPair();
    final runtime = ServerLicenceRuntime(
      licences: ctx.licences,
      school: ctx.school,
      api: _SigningApi((fp) => _signedToken(pair, fingerprint: fp)),
      codec: ServerLicenceTokenCodec(publicKeyPem: await _publicPem(pair)),
      secrets: _MemorySecrets(),
    );

    final started = await runtime.startPhonePairing();
    expect(started.ticket, isNull);
    expect(started.error, LicenceKeyError.reactivationRequired);
  });
}
