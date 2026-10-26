import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/services/licence/payment_api.dart';

void main() {
  test('a checkout reply carries the quote and the poll token', () {
    final status = PaymentStatus.fromJson({
      'paymentId': 'p1',
      'status': 'pending',
      'kind': 'new',
      'amount': 144000,
      'pollToken': 'secret',
      'quote': {
        'months': 3,
        'unitPrice': 60000,
        'subtotal': 180000,
        'discountPercent': 20.0,
        'discount': 36000,
        'amount': 144000,
        'couponCode': 'TERM1-20',
      },
    });
    expect(status.isPending, isTrue);
    expect(status.pollToken, 'secret');
    expect(status.quote!.discount, 36000);
    expect(status.quote!.couponCode, 'TERM1-20');
    expect(status.activationCode, isNull);
  });

  test('a paid new licence hands over its activation code', () {
    final status = PaymentStatus.fromJson({
      'paymentId': 'p1',
      'status': 'paid',
      'kind': 'new',
      'amount': 60000,
      'activationCode': '977869',
      'expiresAt': '2027-01-26T00:05:21Z',
    });
    expect(status.isPaid, isTrue);
    expect(status.isRenewal, isFalse);
    expect(status.activationCode, '977869');
    expect(status.expiresAt, DateTime.utc(2027, 1, 26, 0, 5, 21));
  });

  test('the plan defaults to 60,000 RWF a month', () {
    final plan = PaymentPlan.fromJson({'mode': 'mock'});
    expect(plan.monthlyPrice, 60000);
    expect(plan.isMock, isTrue);
  });

  test('every plan the school may choose is read from the server', () {
    final plans = PaymentPlans.fromJson({
      'plan': 'standard',
      'planName': 'Standard',
      'monthlyPrice': 60000,
      'maxMonths': 12,
      'mode': 'live',
      'ready': true,
      'plans': [
        {
          'code': 'basic',
          'name': 'Basic',
          'tier': 'basic',
          'monthlyPrice': 25000,
          'maxMonths': 6,
          'seats': 1,
          'description': 'One computer',
          'features': ['core'],
        },
        {
          'code': 'standard',
          'name': 'Standard',
          'tier': 'standard',
          'monthlyPrice': 60000,
          'maxMonths': 12,
          'seats': 5,
          'description': 'Whole lab',
          'features': ['core', 'reports'],
        },
      ],
    });

    expect(plans.options, hasLength(2));
    expect(plans.selected.code, 'standard');
    expect(plans.selected.seats, 5);
    expect(plans.choices.first.code, 'standard');
    expect(plans.choices.last.code, 'basic');
    expect(plans.choices.last.features, ['core']);
  });
}
