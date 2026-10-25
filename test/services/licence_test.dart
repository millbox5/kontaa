import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/licence.dart';
import 'package:kontaa/services/licence/licence_codec.dart';
import 'package:kontaa/services/licence/licence_evaluator.dart';
import 'package:kontaa/services/licence/licence_service.dart';

import '../support/test_context.dart';

/// 64 hex characters, standing in for the vendor's signing secret.
const String secret = 'rssms-test-secret-not-used-in-production';

LicencePayload payload({
  String licenceId = 'LIC-2026-0001',
  String schoolCode = 'RW-001',
  String schoolName = 'GS Kigali',
  LicencePlan plan = LicencePlan.standard,
  int seats = 25,
  DateTime? issuedAt,
  DateTime? expiresAt,
  String? machineId,
  String issuedTo = 'GS Kigali',
}) => LicencePayload(
  licenceId: licenceId,
  schoolCode: schoolCode,
  schoolName: schoolName,
  plan: plan,
  seats: seats,
  issuedAt: issuedAt ?? DateTime.utc(2026, 1, 1),
  expiresAt: expiresAt ?? DateTime.utc(2027, 1, 1),
  machineId: machineId,
  issuedTo: issuedTo,
);

void main() {
  const codec = LicenceCodec(secret: secret);

  group('codec', () {
    test('a generated key round-trips every field', () {
      final original = payload(plan: LicencePlan.premium, seats: 40);

      final result = codec.read(codec.createKey(original));

      expect(result.isValid, isTrue, reason: result.message);
      final decoded = result.payload!;
      expect(decoded.licenceId, original.licenceId);
      expect(decoded.schoolCode, original.schoolCode);
      expect(decoded.schoolName, original.schoolName);
      expect(decoded.plan, LicencePlan.premium);
      expect(decoded.seats, 40);
      expect(decoded.issuedAt, original.issuedAt);
      expect(decoded.expiresAt, original.expiresAt);
    });

    test('a key is one copy-pasteable token, not a JSON blob', () {
      final key = codec.createKey(payload());

      expect(key, contains('.'));
      expect(key.split('.'), hasLength(2));
      expect(key, isNot(contains('{')));
      expect(key, isNot(contains(' ')));
    });

    test('whitespace from a copied email is tolerated', () {
      final key = codec.createKey(payload());
      final wrapped = '  ${key.substring(0, 40)}\n${key.substring(40)}  ';

      expect(codec.read(wrapped).isValid, isTrue);
    });

    test('a tampered payload is refused', () {
      final key = codec.createKey(payload(seats: 5));
      // Re-encode a payload claiming 500 seats, keeping the original signature.
      final forged =
          '${codec.createKey(payload(seats: 500)).split('.').first}'
          '.${key.split('.')[1]}';

      final result = codec.read(forged);

      expect(result.isValid, isFalse);
      expect(result.error, LicenceKeyError.badSignature);
    });

    test('a key signed with a different secret is refused', () {
      final other = Codec(secret: 'a-different-secret');

      final result = codec.read(other.createKey(payload()));

      expect(result.isValid, isFalse);
      expect(result.error, LicenceKeyError.badSignature);
    });

    test('an empty or malformed key is refused with a helpful message', () {
      expect(codec.read('').error, LicenceKeyError.empty);
      expect(codec.read('   ').error, LicenceKeyError.empty);
      expect(codec.read('not-a-key').error, LicenceKeyError.malformed);
      expect(codec.read('a.').error, LicenceKeyError.malformed);
      expect(codec.read('.b').error, LicenceKeyError.malformed);
      expect(codec.read('a.b.c').error, LicenceKeyError.malformed);
    });

    test('a genuine key issued to another school is refused', () {
      final key = codec.createKey(payload(schoolCode: 'RW-999'));

      final result = codec.read(key, expectedSchoolCode: 'RW-001');

      expect(result.isValid, isFalse);
      expect(result.error, LicenceKeyError.wrongSchool);
    });

    test(
      'a school-code mismatch is ignored when the school is not yet set',
      () {
        final key = codec.createKey(payload(schoolCode: 'RW-999'));

        expect(codec.read(key, expectedSchoolCode: '').isValid, isTrue);
        expect(codec.read(key).isValid, isTrue);
      },
    );

    test('a key bound to another machine is refused', () {
      final key = codec.createKey(payload(machineId: 'machine-a'));

      final result = codec.read(key, machineId: 'machine-b');

      expect(result.isValid, isFalse);
      expect(result.error, LicenceKeyError.wrongMachine);
    });

    test('a machine-bound key is accepted on its own machine', () {
      final key = codec.createKey(payload(machineId: 'machine-a'));

      expect(codec.read(key, machineId: 'machine-a').isValid, isTrue);
    });

    test('an unbound key can activate any machine', () {
      final key = codec.createKey(payload(machineId: null));

      expect(codec.read(key, machineId: 'whatever').isValid, isTrue);
    });

    test('a key whose expiry precedes its issue date is refused', () {
      final key = codec.createKey(
        payload(
          issuedAt: DateTime.utc(2027, 1, 1),
          expiresAt: DateTime.utc(2026, 1, 1),
        ),
      );

      expect(codec.read(key).error, LicenceKeyError.badWindow);
    });

    test('machineIdOf reads the binding without needing the secret', () {
      final key = codec.createKey(payload(machineId: 'machine-a'));

      expect(LicenceCodec.machineIdOf(key), 'machine-a');
      expect(LicenceCodec.machineIdOf('garbage'), isNull);
    });
  });

  group('evaluator: status over time', () {
    const evaluator = LicenceEvaluator(graceDays: 14);
    final licence = Licence(
      id: 'l1',
      key: 'k',
      payload: payload(
        issuedAt: DateTime.utc(2026, 1, 1),
        expiresAt: DateTime.utc(2026, 6, 30),
      ),
      signature: 's',
      activatedAt: DateTime.utc(2026, 1, 1),
      installId: 'i',
      machineId: 'm',
    );

    LicenceState at(DateTime when) => evaluator.evaluate(licence, now: when);

    test('no licence means unlicensed and read-only', () {
      final state = evaluator.evaluate(null, now: DateTime.utc(2026, 3, 1));

      expect(state.status, LicenseStatus.unlicensed);
      expect(state.allowsWrite, isFalse);
    });

    test('well before expiry the licence is active', () {
      final state = at(DateTime.utc(2026, 3, 1));

      expect(state.status, LicenseStatus.active);
      expect(state.allowsWrite, isTrue);
      expect(state.isExpiringSoon, isFalse);
      expect(state.daysRemaining, 121);
    });

    test('inside the last 30 days it is still active but flagged', () {
      final state = at(DateTime.utc(2026, 6, 15));

      expect(state.status, LicenseStatus.active);
      expect(state.allowsWrite, isTrue);
      expect(state.isExpiringSoon, isTrue);
      expect(state.daysRemaining, 15);
      expect(state.message, contains('15 days'));
    });

    test('on the expiry day it is still active, with zero days left', () {
      // The whole expiry day counts, so it never dies mid-morning.
      expect(at(DateTime.utc(2026, 6, 30)).status, LicenseStatus.active);
      expect(at(DateTime.utc(2026, 6, 30)).daysRemaining, 0);
      expect(at(DateTime.utc(2026, 6, 30, 17)).status, LicenseStatus.active);
    });

    test('the day after expiry the grace period starts', () {
      final state = at(DateTime.utc(2026, 7, 1, 12));

      expect(state.status, LicenseStatus.inGrace);
      expect(state.allowsWrite, isTrue, reason: 'a school must keep working');
      // 1-14 July are grace days, so 14 remain counting today.
      expect(state.graceDaysRemaining, 14);
      expect(state.graceDaysUsed, 0);
      expect(state.message.toLowerCase(), contains('renew'));
    });

    test('grace counts down to its last day', () {
      final middle = at(DateTime.utc(2026, 7, 8, 9));
      expect(middle.status, LicenseStatus.inGrace);
      expect(middle.graceDaysRemaining, 7);
      expect(middle.graceDaysUsed, 7);

      final lastDay = at(DateTime.utc(2026, 7, 14, 6));
      expect(lastDay.status, LicenseStatus.inGrace);
      expect(
        lastDay.allowsWrite,
        isTrue,
        reason: 'the last grace day is still a working day',
      );
      expect(lastDay.graceDaysRemaining, 1);
    });

    test('grace ends at midnight after the last grace day', () {
      final state = at(DateTime.utc(2026, 7, 15));

      expect(state.status, LicenseStatus.expired);
      expect(state.allowsWrite, isFalse);
      expect(state.graceDaysUsed, 14);
      expect(state.graceDaysRemaining, 0);
      expect(state.message, contains('read-only'));
    });

    test('long after expiry it stays expired', () {
      final state = at(DateTime.utc(2027, 5, 1));

      expect(state.status, LicenseStatus.expired);
      expect(state.allowsWrite, isFalse);
      expect(state.daysRemaining, isNegative);
    });

    test('a custom grace period is honoured', () {
      const strict = LicenceEvaluator(graceDays: 0);
      final state = strict.evaluate(licence, now: DateTime.utc(2026, 7, 1));

      expect(state.status, LicenseStatus.expired);
      expect(state.allowsWrite, isFalse);
    });

    test('warning threshold is 30 days', () {
      expect(LicenceEvaluator.warningThresholdDays, 30);
      expect(at(DateTime.utc(2026, 5, 31)).isExpiringSoon, isTrue);
      expect(at(DateTime.utc(2026, 5, 30)).isExpiringSoon, isFalse);
    });

    test('a clock behind the issue date cannot restart the countdown', () {
      final state = at(DateTime.utc(2025, 12, 25));

      expect(state.status, LicenseStatus.active);
      expect(state.allowsWrite, isTrue);
      expect(
        state.daysRemaining,
        180,
        reason: 'counted from the issue date, not from a rewound clock',
      );
      expect(state.message, contains('clock'));
    });
  });

  group('evaluator: minute and second demo terms', () {
    const evaluator = LicenceEvaluator();
    final issued = DateTime.utc(2026, 7, 1, 9);

    Licence demo(Duration term) => Licence(
      id: 'demo',
      key: 'k',
      payload: payload(issuedAt: issued, expiresAt: issued.add(term)),
      signature: 's',
      activatedAt: issued,
      installId: 'i',
      machineId: 'm',
    );

    test('a five-minute key is active until its exact expiry', () {
      final active = evaluator.evaluate(
        demo(const Duration(minutes: 5)),
        now: issued.add(const Duration(minutes: 1)),
      );

      expect(active.status, LicenseStatus.active);
      expect(active.allowsWrite, isTrue);
      expect(active.message, contains('4 minutes'));
    });

    test('a minute past the term it is expired, with no grace', () {
      final state = evaluator.evaluate(
        demo(const Duration(minutes: 5)),
        now: issued.add(const Duration(minutes: 5, seconds: 1)),
      );

      expect(state.status, LicenseStatus.expired);
      expect(state.allowsWrite, isFalse);
      expect(state.graceDaysRemaining, 0);
      expect(state.message, contains('read-only'));
    });

    test('a thirty-second key reports seconds and expires on time', () {
      final licence = demo(const Duration(seconds: 30));

      final active = evaluator.evaluate(
        licence,
        now: issued.add(const Duration(seconds: 10)),
      );
      expect(active.status, LicenseStatus.active);
      expect(active.message, contains('20 seconds'));

      final after = evaluator.evaluate(
        licence,
        now: issued.add(const Duration(seconds: 31)),
      );
      expect(after.status, LicenseStatus.expired);
      expect(after.allowsWrite, isFalse);
    });
  });

  group('evaluator: installation binding', () {
    const evaluator = LicenceEvaluator();
    final now = DateTime.utc(2026, 3, 1);

    test('a licence activated on this machine is valid', () {
      final licence = _stored(
        payload(machineId: 'machine-a'),
        machineId: 'machine-a',
      );

      final state = evaluator.validateBinding(
        licence,
        schoolCode: 'RW-001',
        machineId: 'machine-a',
        now: now,
      );

      expect(state.status, LicenseStatus.active);
    });

    test('a database copied to another computer stops working', () {
      final licence = _stored(
        payload(machineId: 'machine-a'),
        machineId: 'machine-a',
      );

      final state = evaluator.validateBinding(
        licence,
        schoolCode: 'RW-001',
        machineId: 'machine-b',
        now: now,
      );

      expect(state.status, LicenseStatus.invalid);
      expect(state.allowsWrite, isFalse);
      expect(state.message, contains('different computer'));
    });

    test('a licence for another school stops working', () {
      final licence = _stored(
        payload(schoolCode: 'RW-999'),
        machineId: 'machine-a',
      );

      final state = evaluator.validateBinding(
        licence,
        schoolCode: 'RW-001',
        machineId: 'machine-a',
        now: now,
      );

      expect(state.status, LicenseStatus.invalid);
      expect(state.message, contains('RW-999'));
    });

    test('an unbound licence follows the normal expiry path', () {
      final licence = _stored(
        payload(machineId: null, expiresAt: DateTime.utc(2026, 1, 1)),
        machineId: 'machine-a',
      );

      final state = evaluator.validateBinding(
        licence,
        schoolCode: 'RW-001',
        machineId: 'machine-a',
        now: now,
      );

      expect(state.status, LicenseStatus.expired);
    });
  });

  group('plan features', () {
    test('basic excludes reports and sync helpers', () {
      expect(
        LicenceEvaluator.planIncludes(payload(plan: LicencePlan.basic), 'core'),
        isTrue,
      );
      expect(
        LicenceEvaluator.planIncludes(
          payload(plan: LicencePlan.basic),
          'reports',
        ),
        isFalse,
      );
    });

    test('premium includes multi-store and audit', () {
      final p = payload(plan: LicencePlan.premium);
      expect(LicenceEvaluator.planIncludes(p, 'multi_store'), isTrue);
      expect(LicenceEvaluator.planIncludes(p, 'audit'), isTrue);
    });

    test('a null payload includes nothing', () {
      expect(LicenceEvaluator.planIncludes(null, 'core'), isFalse);
    });
  });

  group('service', () {
    late TestContext ctx;
    late LicenceService service;

    setUp(() async {
      ctx = await TestContext.create();
      service = LicenceService(
        licences: ctx.licences,
        school: ctx.school,
        codec: codec,
        clock: () => DateTime.utc(2026, 3, 1),
      );
    });

    tearDown(() async {
      await ctx.dispose();
    });

    test('an unconfigured installation reports unlicensed', () async {
      final state = await service.currentState();

      expect(state.status, LicenseStatus.unlicensed);
      expect(state.allowsWrite, isFalse);
    });

    test('activating a valid key stores it and reports active', () async {
      final key = codec.createKey(payload());

      final result = await service.activate(key);

      expect(result.succeeded, isTrue, reason: result.message);
      expect(result.state!.status, LicenseStatus.active);
      expect(result.state!.allowsWrite, isTrue);

      final stored = await service.installed();
      expect(stored, isNotNull);
      expect(stored!.payload.licenceId, 'LIC-2026-0001');
      expect((await ctx.licences.rawKey()), key);
    });

    test('activation refuses a key for a different school', () async {
      await ctx.school.create(
        name: 'GS Kigali',
        code: 'RW-001',
        type: SchoolType.secondary,
        district: 'Gasabo',
        sector: 'Remera',
        cell: 'Nyabisindu',
        village: 'Amahoro',
        phone: '0788000000',
        email: 'info@gs.rw',
        headTeacherName: 'J. Mutabazi',
        academicYear: '2026',
      );

      final result = await service.activate(
        codec.createKey(payload(schoolCode: 'RW-999')),
      );

      expect(result.succeeded, isFalse);
      expect(result.error, LicenceKeyError.wrongSchool);
      expect(await service.installed(), isNull);
    });

    test(
      'renewing replaces the previous licence without deactivating',
      () async {
        await service.activate(codec.createKey(payload(licenceId: 'LIC-OLD')));
        final renewed = await service.activate(
          codec.createKey(
            payload(licenceId: 'LIC-NEW', expiresAt: DateTime.utc(2027, 6, 30)),
          ),
        );

        expect(renewed.succeeded, isTrue);
        expect((await service.installed())!.payload.licenceId, 'LIC-NEW');
        // Only ever one licence row.
        final rows = await (await ctx.db.database).query('licences');
        expect(rows, hasLength(1));
      },
    );

    test('an expired licence keeps working during grace, then stops', () async {
      await service.activate(
        codec.createKey(
          payload(
            issuedAt: DateTime.utc(2025, 1, 1),
            expiresAt: DateTime.utc(2026, 1, 1),
          ),
        ),
      );

      // The injected clock reads 2026-03-01, which is past grace.
      final state = await service.currentState();

      expect(state.status, LicenseStatus.expired);
      expect(state.allowsWrite, isFalse);
    });

    test('a licence inside its grace window still allows writing', () async {
      final inGrace = LicenceService(
        licences: ctx.licences,
        school: ctx.school,
        codec: codec,
        clock: () => DateTime.utc(2026, 2, 10),
      );
      await inGrace.activate(
        codec.createKey(
          payload(
            issuedAt: DateTime.utc(2025, 1, 1),
            expiresAt: DateTime.utc(2026, 2, 1),
          ),
        ),
      );

      final state = await inGrace.currentState();

      expect(state.status, LicenseStatus.inGrace);
      expect(state.allowsWrite, isTrue);
      // 2-15 February are grace days; the 10th leaves 6 counting today.
      expect(state.graceDaysRemaining, 6);
    });

    test('deactivating returns the installation to unlicensed', () async {
      await service.activate(codec.createKey(payload()));
      await service.deactivate();

      expect(await service.installed(), isNull);
      expect((await service.currentState()).status, LicenseStatus.unlicensed);
    });

    test('a server refusal invalidates the stored licence', () async {
      final withServer = LicenceService(
        licences: ctx.licences,
        school: ctx.school,
        codec: codec,
        clock: () => DateTime.utc(2026, 3, 1),
        validationClient: _FakeClient(
          const LicenceValidationResponse(
            reachable: true,
            accepted: false,
            message: 'This licence has been revoked.',
          ),
        ),
      );
      await withServer.activate(codec.createKey(payload()));

      final state = await withServer.refreshFromServer();

      expect(state.status, LicenseStatus.invalid);
      expect(state.message, contains('revoked'));
    });

    test('an unreachable server leaves the licence usable', () async {
      final offline = LicenceService(
        licences: ctx.licences,
        school: ctx.school,
        codec: codec,
        clock: () => DateTime.utc(2026, 3, 1),
        validationClient: _FakeClient(
          const LicenceValidationResponse.unreachable('no route to host'),
        ),
      );
      await offline.activate(codec.createKey(payload()));

      final state = await offline.refreshFromServer();

      expect(state.status, LicenseStatus.active);
      expect(
        state.allowsWrite,
        isTrue,
        reason: 'a school must never be locked out by a downed server',
      );
    });

    test('a successful validation records the nonce and timestamp', () async {
      final online = LicenceService(
        licences: ctx.licences,
        school: ctx.school,
        codec: codec,
        clock: () => DateTime.utc(2026, 3, 1),
        validationClient: _FakeClient(
          const LicenceValidationResponse(
            reachable: true,
            accepted: true,
            nonce: 'nonce-abc',
          ),
        ),
      );
      await online.activate(codec.createKey(payload()));
      await online.refreshFromServer();

      final stored = (await online.installed())!;
      expect(stored.serverNonce, 'nonce-abc');
      expect(stored.lastValidatedAt, isNotNull);
    });
  });
}

Licence _stored(LicencePayload p, {required String machineId}) => Licence(
  id: 'l1',
  key: 'k',
  payload: p,
  signature: 's',
  activatedAt: DateTime.utc(2026, 1, 1),
  installId: 'i',
  machineId: machineId,
);

/// Local alias so the test can build keys with a different secret without
/// importing the codec under a second name.
class Codec extends LicenceCodec {
  const Codec({required super.secret});
}

class _FakeClient implements LicenceValidationClient {
  _FakeClient(this.response);

  final LicenceValidationResponse response;

  @override
  Future<LicenceValidationResponse> validate({
    required String licenceKey,
    required String schoolCode,
    required String installId,
    required String machineId,
    required String appVersion,
  }) async => response;
}
