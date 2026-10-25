import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/errors/exceptions.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/data/local/app_data.dart';
import 'package:kontaa/features/auth/cloud_account_repository.dart';
import 'package:kontaa/features/auth/email_verification_dialog.dart';
import 'package:kontaa/services/auth/cloud_auth_service.dart';

/// Answers the two verification endpoints without touching a network.
class _VerificationAdapter implements HttpClientAdapter {
  _VerificationAdapter({this.verified = true});

  final bool verified;
  final List<RequestOptions> requests = [];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);

    final Object body;
    if (options.path.endsWith('/request-verification')) {
      body = {
        'sent': true,
        'delivery': 'email',
        'expiresInSeconds': 300,
        'message': 'We emailed a code.',
        'devCode': null,
      };
    } else if (options.path.endsWith('/verify-email')) {
      body = {
        'verified': verified,
        'message': verified ? '' : 'That code is not correct.',
      };
    } else {
      body = <String, Object?>{};
    }

    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

Future<CloudAccountRepository> _repository(
  AppData data,
  _VerificationAdapter adapter, {
  AppConfig config = const AppConfig(environment: Environment.development),
}) async {
  final dio = Dio()..httpClientAdapter = adapter;
  final client = DioClient(config: config, dio: dio);
  return CloudAccountRepository(
    data: data,
    dio: client,
    auth: CloudAuthService(client: client, config: config),
    config: config,
  );
}

/// Stands in for the repository so the dialog can run without a database.
class _FakeVerifier implements EmailVerifier {
  _FakeVerifier({this.sendError});

  final Object? sendError;
  final Set<String> verifiedEmails = {};
  final List<Map<String, String>> requests = [];

  @override
  Future<VerificationCodeTicket> requestVerificationCode({
    required String email,
    String purpose = 'verify_email',
    String name = '',
  }) async {
    requests.add({'email': email, 'purpose': purpose, 'name': name});
    if (sendError != null) throw sendError!;
    return const VerificationCodeTicket(
      delivery: 'email',
      expiresInSeconds: 300,
    );
  }

  @override
  Future<String?> verifyEmailCode({
    required String email,
    required String code,
  }) async => code == '123456' ? null : 'That code is not correct.';

  @override
  Future<bool> isEmailVerifiedLocally(String email) async =>
      verifiedEmails.contains(email);

  @override
  Future<void> markEmailVerifiedLocally(String email) async {
    verifiedEmails.add(email);
  }
}

/// Keeps the code request in flight until the test says otherwise.
class _PendingVerifier implements EmailVerifier {
  final Completer<VerificationCodeTicket> pending = Completer();

  @override
  Future<VerificationCodeTicket> requestVerificationCode({
    required String email,
    String purpose = 'verify_email',
    String name = '',
  }) => pending.future;

  @override
  Future<String?> verifyEmailCode({
    required String email,
    required String code,
  }) async => null;

  @override
  Future<bool> isEmailVerifiedLocally(String email) async => false;

  @override
  Future<void> markEmailVerifiedLocally(String email) async {}
}

/// Opens the dialog and returns a getter for its result, which is only set
/// once the dialog closes.
Future<EmailVerificationResult? Function()> _openDialog(
  WidgetTester tester,
  EmailVerifier accounts, {
  required String email,
  required EmailVerificationPurpose purpose,
  String name = '',
}) async {
  EmailVerificationResult? result;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showEmailVerificationDialog(
                context,
                accounts: accounts,
                email: email,
                purpose: purpose,
                name: name,
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return () => result;
}

void main() {
  test('a debug build falls back to the local verification service', () {
    const config = AppConfig(allowLocalVerificationFallback: true);

    expect(config.verificationApiBaseUrl, 'http://localhost:8000');
  });

  test('a staging build without a URL has no verification service', () {
    expect(
      const AppConfig(environment: Environment.staging).verificationApiBaseUrl,
      isNull,
    );
  });

  test('asks the verification service and checks the code', () async {
    final data = await AppData.inMemory();
    addTearDown(data.close);

    final adapter = _VerificationAdapter();
    final repository = await _repository(data, adapter);

    final ticket = await repository.requestVerificationCode(
      email: 'Head@Example.com',
      purpose: 'staff_invite',
      name: 'Jane Teacher',
    );

    expect(ticket.delivery, 'email');
    expect(ticket.emailed, isTrue);
    expect(ticket.expiresInSeconds, 300);

    final request = adapter.requests.single;
    expect(
      request.uri.toString(),
      'http://localhost:8000/api/v1/auth/request-verification',
    );
    final body = request.data! as Map<String, Object?>;
    expect(body['email'], 'head@example.com');
    expect(body['purpose'], 'staff_invite');
    expect(body['name'], 'Jane Teacher');

    expect(
      await repository.verifyEmailCode(
        email: 'head@example.com',
        code: '123456',
      ),
      isNull,
    );

    // Checking a code never marks the address by itself; only the caller does.
    expect(
      await repository.isEmailVerifiedLocally('head@example.com'),
      isFalse,
    );
    await repository.markEmailVerifiedLocally('head@example.com');
    expect(await repository.isEmailVerifiedLocally('head@example.com'), isTrue);
  });

  test('returns the server reason for a wrong code', () async {
    final data = await AppData.inMemory();
    addTearDown(data.close);

    final repository = await _repository(
      data,
      _VerificationAdapter(verified: false),
    );

    expect(
      await repository.verifyEmailCode(
        email: 'head@example.com',
        code: '000000',
      ),
      'That code is not correct.',
    );
  });

  test('a build with no verification service sends nothing', () async {
    final data = await AppData.inMemory();
    addTearDown(data.close);

    final adapter = _VerificationAdapter();
    final repository = await _repository(
      data,
      adapter,
      config: const AppConfig(environment: Environment.staging),
    );

    await expectLater(
      repository.requestVerificationCode(email: 'head@example.com'),
      throwsA(
        isA<ServerException>().having(
          (error) => error.message,
          'message',
          contains('no email verification service'),
        ),
      ),
    );
    expect(
      await repository.verifyEmailCode(
        email: 'head@example.com',
        code: '123456',
      ),
      contains('no email verification service'),
    );
    expect(adapter.requests, isEmpty);
  });

  test('a configured verification host is used and normalised', () async {
    final data = await AppData.inMemory();
    addTearDown(data.close);

    final adapter = _VerificationAdapter();
    final repository = await _repository(
      data,
      adapter,
      config: const AppConfig(
        licenceApiBaseUrlOverride: 'https://auth.example.com/',
      ),
    );

    await repository.requestVerificationCode(email: 'head@example.com');

    expect(
      adapter.requests.single.uri.toString(),
      'https://auth.example.com/api/v1/auth/request-verification',
    );
  });

  testWidgets('confirms a staff email with the code sent to the address', (
    tester,
  ) async {
    final verifier = _FakeVerifier();

    await _openDialog(
      tester,
      verifier,
      email: 'jane@example.com',
      purpose: EmailVerificationPurpose.staffInvite,
      name: 'Jane Teacher',
    );

    expect(find.text('Confirm the staff email'), findsOneWidget);
    expect(find.textContaining('Jane Teacher'), findsOneWidget);
    expect(find.textContaining('jane@example.com'), findsOneWidget);
    expect(verifier.requests.single, {
      'email': 'jane@example.com',
      'purpose': 'staff_invite',
      'name': 'Jane Teacher',
    });

    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();

    expect(find.byType(EmailVerificationDialog), findsNothing);
    expect(verifier.verifiedEmails, contains('jane@example.com'));
  });

  testWidgets('a code that was emailed cannot be skipped', (tester) async {
    final verifier = _FakeVerifier();

    final result = await _openDialog(
      tester,
      verifier,
      email: 'head@example.com',
      purpose: EmailVerificationPurpose.verifyEmail,
    );

    // Skip buttons used to be offered here, letting an unconfirmed address
    // through. Once a code is sent, the only ways out are verifying or
    // cancelling the whole action.
    expect(find.text('Verify your email'), findsOneWidget);
    expect(find.text('Not now'), findsNothing);
    expect(find.text('Continue without code'), findsNothing);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(result(), EmailVerificationResult.cancelled);
    expect(verifier.verifiedEmails, isEmpty);
  });

  testWidgets('no skip is offered while the code is being sent', (
    tester,
  ) async {
    final verifier = _PendingVerifier();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showEmailVerificationDialog(
                context,
                accounts: verifier,
                email: 'head@example.com',
                purpose: EmailVerificationPurpose.verifyEmail,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Verify your email'), findsOneWidget);
    expect(find.text('Continue without code'), findsNothing);
    expect(find.text('Not now'), findsNothing);

    verifier.pending.complete(
      const VerificationCodeTicket(delivery: 'email', expiresInSeconds: 300),
    );
    await tester.pump();
  });

  testWidgets('a sign-in server with no mail relay can still be skipped', (
    tester,
  ) async {
    final verifier = _FakeVerifier(
      sendError: const ServerException(
        'This server cannot send verification emails yet. Ask your '
        'administrator to update it.',
        404,
      ),
    );

    final result = await _openDialog(
      tester,
      verifier,
      email: 'head@example.com',
      purpose: EmailVerificationPurpose.verifyEmail,
    );

    await tester.tap(find.text('Continue without code'));
    await tester.pumpAndSettle();

    expect(result(), EmailVerificationResult.skipped);
  });

  testWidgets('a server with no mail relay does not block staff creation', (
    tester,
  ) async {
    final verifier = _FakeVerifier(
      sendError: const ServerException(
        'This server cannot send verification emails yet. Ask your '
        'administrator to update it.',
        404,
      ),
    );

    final result = await _openDialog(
      tester,
      verifier,
      email: 'jane@example.com',
      purpose: EmailVerificationPurpose.staffInvite,
      name: 'Jane Teacher',
    );

    expect(
      find.textContaining('cannot send verification emails'),
      findsOneWidget,
    );

    await tester.tap(find.text('Continue without code'));
    await tester.pumpAndSettle();

    expect(result(), EmailVerificationResult.skipped);
  });
}
