import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/domain/enums.dart';
import 'package:kontaa/domain/models/licence.dart';
import 'package:kontaa/services/auth/auth_tokens.dart';
import 'package:kontaa/services/licence/activation_api.dart';
import 'package:kontaa/services/licence/activation_licence_service.dart';

import '../../support/test_context.dart';

class _FakeChecker implements ActivationChecker {
  final responses = <ActivationCheckIn>[];
  Object? failure;
  int calls = 0;
  Map<String, String>? last;

  @override
  Future<ActivationCheckIn> checkIn({
    required String token,
    required String userId,
    required String schoolCode,
    required String installId,
    required String machineId,
    required String deviceLabel,
    required String appVersion,
    required String kind,
  }) async {
    calls++;
    last = {
      'token': token,
      'userId': userId,
      'schoolCode': schoolCode,
      'installId': installId,
      'machineId': machineId,
      'deviceLabel': deviceLabel,
      'appVersion': appVersion,
      'kind': kind,
    };
    final error = failure;
    if (error != null) throw error;
    return responses.removeAt(0);
  }
}

void main() {
  late TestContext ctx;
  late _FakeChecker checker;
  late DateTime now;

  ActivationLicenceService service() => ActivationLicenceService(
    school: ctx.school,
    api: checker,
    clock: () => now,
    wait: (_) async {},
  );

  setUp(() async {
    ctx = await TestContext.create();
    checker = _FakeChecker();
    now = DateTime.utc(2026, 10, 1, 8);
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
    await ctx.school.putSetting(AuthStorageKeys.token, 'token-1');
    await ctx.school.putSetting(AuthStorageKeys.userId, 'user-1');
  });

  tearDown(() => ctx.dispose());

  test(
    'an active check-in is cached and survives the network going away',
    () async {
      checker.responses.add(
        const ActivationCheckIn(
          active: true,
          seats: 3,
          used: 1,
          schoolCode: 'RW-001',
        ),
      );

      final first = await service().currentState();

      expect(first.allowsWrite, isTrue);
      expect(first.cachedActivation, isTrue);
      expect(first.daysRemaining, 14);
      expect(checker.calls, 1);
      expect(checker.last!['token'], 'token-1');
      expect(checker.last!['userId'], 'user-1');

      checker.failure = StateError('offline');
      final cached = await service().currentState();

      expect(cached.allowsWrite, isTrue);
      expect(cached.daysRemaining, 14);
      expect(checker.calls, 1);
    },
  );

  test(
    'the cached activation stays active without an offline countdown',
    () async {
      checker.responses.add(const ActivationCheckIn(active: true, seats: 1));
      await service().currentState();

      now = now.add(const Duration(days: 8));
      final state = await service().currentState();

      expect(state.allowsWrite, isTrue);
      expect(state.isExpiringSoon, isFalse);
      expect(state.urgencyAt(now), LicenceUrgency.none);
      expect(state.message, 'Activated.');
    },
  );

  test('the cache expires after fourteen days and goes read-only', () async {
    checker.responses.add(const ActivationCheckIn(active: true, seats: 1));
    await service().currentState();

    now = now.add(const Duration(days: 15));
    checker.failure = StateError('offline');
    final state = await service().currentState();

    expect(state.allowsWrite, isFalse);
    expect(state.status, LicenseStatus.invalid);
    expect(state.message, contains('Reconnect'));
  });

  test('a seat limit is explained to the user', () async {
    checker.responses.add(
      const ActivationCheckIn(
        active: false,
        seats: 1,
        used: 1,
        reason: 'seat_limit',
      ),
    );

    final state = await service().currentState();

    expect(state.allowsWrite, isFalse);
    expect(state.status, LicenseStatus.invalid);
    expect(state.message, contains('seat'));
  });

  test('an inactive school is read-only', () async {
    checker.responses.add(
      const ActivationCheckIn(active: false, reason: 'inactive'),
    );

    final state = await service().currentState();

    expect(state.allowsWrite, isFalse);
    expect(state.status, LicenseStatus.invalid);
    expect(state.message, contains('not active'));
  });

  test('heartbeat checks at most once an hour', () async {
    checker.responses.add(const ActivationCheckIn(active: true, seats: 1));
    await service().currentState();

    now = now.add(const Duration(minutes: 30));
    await service().heartbeat();
    expect(checker.calls, 1);

    checker.responses.add(const ActivationCheckIn(active: true, seats: 1));
    now = now.add(const Duration(hours: 2));
    await service().heartbeat();
    expect(checker.calls, 2);
  });

  test('a paid school is polled until the activation lands', () async {
    checker.responses.addAll([
      const ActivationCheckIn(active: false, reason: 'inactive'),
      const ActivationCheckIn(active: true, seats: 2, used: 1),
    ]);

    final state = await service().refreshAfterPayment();

    expect(state.allowsWrite, isTrue);
    expect(checker.calls, 2);
  });

  test('without a school-account token the app is read-only', () async {
    await ctx.school.removeSetting(AuthStorageKeys.token);

    final state = await service().currentState();

    expect(state.allowsWrite, isFalse);
    expect(state.status, LicenseStatus.unlicensed);
    expect(state.message, contains('Sign in'));
    expect(checker.calls, 0);
  });

  test('a failed first check stays read-only and says why', () async {
    checker.failure = StateError('offline');

    final result = await service().checkIn();

    expect(result.reachable, isFalse);
    expect(result.state.allowsWrite, isFalse);
    expect(result.state.message, contains('Could not confirm'));
  });
}
