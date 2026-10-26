import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/features/licence/payment_sheet.dart';
import 'package:kontaa/services/licence/licence_providers.dart';
import 'package:kontaa/services/licence/payment_api.dart';

const _plans = [
  {
    'code': 'standard',
    'name': 'Standard',
    'tier': 'standard',
    'monthlyPrice': 70000,
    'maxMonths': 12,
    'seats': 50,
    'description': '',
    'features': ['core'],
  },
  {
    'code': 'poor',
    'name': 'POOR',
    'tier': 'premium',
    'monthlyPrice': 100,
    'maxMonths': 12,
    'seats': 100,
    'description': '',
    'features': ['core'],
  },
  {
    'code': 'combo',
    'name': 'COMBO',
    'tier': 'basic',
    'monthlyPrice': 1000,
    'maxMonths': 3,
    'seats': 2,
    'description': 'temporary',
    'features': ['core'],
  },
];

ResponseBody _json(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

/// Answers the plan and quote endpoints with plan-specific prices.
class _PaymentAdapter implements HttpClientAdapter {
  final quotes = <Map<String, Object?>>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path.endsWith('/payments/plan')) {
      return _json({
        'plan': 'standard',
        'planName': 'Standard',
        'monthlyPrice': 70000,
        'maxMonths': 12,
        'seats': 50,
        'plans': _plans,
        'mode': 'live',
        'ready': true,
      });
    }
    final data = options.data is Map ? options.data as Map : const {};
    final code = data['planCode']?.toString() ?? 'standard';
    final months = (data['months'] as num?)?.toInt() ?? 1;
    final plan = _plans.firstWhere((item) => item['code'] == code);
    final unit = plan['monthlyPrice']! as int;
    quotes.add({'planCode': code, 'months': months});
    return _json({
      'months': months,
      'unitPrice': unit,
      'subtotal': unit * months,
      'discountPercent': 0,
      'discount': 0,
      'amount': unit * months,
      'currency': 'RWF',
      'plan': code,
      'planName': plan['name'],
      'seats': plan['seats'],
    });
  }
}

class _Launcher extends ConsumerWidget {
  const _Launcher();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: Center(
      child: TextButton(
        onPressed: () => openPaymentSheet(context, ref),
        child: const Text('Open payment'),
      ),
    ),
  );
}

void main() {
  testWidgets('the amount on the pay button follows the chosen plan', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final adapter = _PaymentAdapter();
    final api = PaymentApi(
      client: DioClient(
        config: const AppConfig(environment: Environment.development),
        dio: Dio()..httpClientAdapter = adapter,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [paymentApiProvider.overrideWithValue(api)],
        child: const MaterialApp(home: _Launcher()),
      ),
    );
    await tester.tap(find.text('Open payment'));
    await tester.pumpAndSettle();

    expect(find.text('Choose a plan'), findsOneWidget);
    expect(find.text('Pay 70,000 RWF'), findsOneWidget);

    await tester.tap(find.text('POOR'));
    await tester.pumpAndSettle();
    expect(find.text('Pay 100 RWF'), findsOneWidget);

    await tester.tap(find.text('3 months'));
    await tester.pumpAndSettle();
    expect(find.text('Pay 300 RWF'), findsOneWidget);
    expect(adapter.quotes.last, {'planCode': 'poor', 'months': 3});
  });
}
