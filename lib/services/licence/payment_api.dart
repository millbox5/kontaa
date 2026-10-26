import '../../core/errors/exceptions.dart';
import '../../core/network/dio_client.dart';

/// Price of the licence, as the server sets it.
class PaymentPlan {
  const PaymentPlan({
    required this.monthlyPrice,
    required this.maxMonths,
    this.code = '',
    this.name = '',
    this.tier = '',
    this.description = '',
    this.features = const <String>[],
    this.currency = 'RWF',
    this.seats = 1,
    this.mode = 'live',
    this.ready = true,
  });

  final int monthlyPrice;
  final int maxMonths;
  final String code;
  final String name;
  final String tier;
  final String description;
  final List<String> features;
  final String currency;
  final int seats;

  /// `mock` on test servers, where a button stands in for the phone prompt.
  final String mode;

  bool get isMock => mode == 'mock';

  /// False when the server cannot send real mobile money requests yet (test
  /// mode, or gateway settings missing).
  final bool ready;

  factory PaymentPlan.fromJson(Map<String, Object?> json) {
    final features = json['features'];
    return PaymentPlan(
      monthlyPrice: _int(json['monthlyPrice']) ?? 60000,
      maxMonths: _int(json['maxMonths']) ?? 12,
      code: json['code']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      tier: json['tier']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      features: features is List
          ? features.map((item) => item.toString()).toList(growable: false)
          : const [],
      currency: json['currency']?.toString() ?? 'RWF',
      seats: _int(json['seats']) ?? 1,
      mode: json['mode']?.toString() ?? 'live',
      // Older servers do not say; treat anything but test mode as ready.
      ready: json['ready'] is bool
          ? json['ready'] as bool
          : json['mode'] != 'mock',
    );
  }
}

/// Every plan a school may choose, plus the one selected by default.
class PaymentPlans {
  const PaymentPlans({required this.selected, required this.options});

  final PaymentPlan selected;
  final List<PaymentPlan> options;

  /// The default first, then the rest in the order the server returned them.
  List<PaymentPlan> get choices {
    if (options.isEmpty) return [selected];
    final ordered = <PaymentPlan>[
      selected,
      ...options.where((plan) => plan.code != selected.code),
    ];
    return ordered;
  }

  factory PaymentPlans.fromJson(Map<String, Object?> json) {
    final mode = json['mode']?.toString() ?? 'live';
    final ready = json['ready'] is bool
        ? json['ready'] as bool
        : mode != 'mock';
    final raw = json['plans'];
    final options = <PaymentPlan>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          options.add(
            PaymentPlan.fromJson({
              ...item.map((key, value) => MapEntry(key.toString(), value)),
              'mode': mode,
              'ready': ready,
            }),
          );
        }
      }
    }
    final wanted = json['plan']?.toString() ?? json['code']?.toString() ?? '';
    PaymentPlan? selected;
    for (final plan in options) {
      if (plan.code == wanted) {
        selected = plan;
        break;
      }
    }
    selected ??= options.isNotEmpty
        ? options.first
        : PaymentPlan.fromJson({...json, 'mode': mode, 'ready': ready});
    return PaymentPlans(selected: selected, options: options);
  }
}

/// A priced order, before or after a coupon.
class PaymentQuote {
  const PaymentQuote({
    required this.months,
    required this.unitPrice,
    required this.subtotal,
    required this.discountPercent,
    required this.discount,
    required this.amount,
    this.currency = 'RWF',
    this.couponCode,
    this.plan = '',
    this.planName = '',
    this.seats = 1,
  });

  final int months;
  final int unitPrice;
  final int subtotal;
  final double discountPercent;
  final int discount;
  final int amount;
  final String currency;
  final String? couponCode;

  /// The plan this quote priced. The server echoes it so the app can check the
  /// amount shown is still for the plan the school chose.
  final String plan;
  final String planName;
  final int seats;

  /// Whether this quote is for [planCode] over [months] months.
  bool matches({required String planCode, required int months}) =>
      (plan.isEmpty || plan == planCode) && this.months == months;

  factory PaymentQuote.fromJson(Map<String, Object?> json) => PaymentQuote(
    months: _int(json['months']) ?? 1,
    unitPrice: _int(json['unitPrice']) ?? 0,
    subtotal: _int(json['subtotal']) ?? 0,
    discountPercent: (json['discountPercent'] as num?)?.toDouble() ?? 0,
    discount: _int(json['discount']) ?? 0,
    amount: _int(json['amount']) ?? 0,
    currency: json['currency']?.toString() ?? 'RWF',
    couponCode: json['couponCode']?.toString(),
    plan: json['plan']?.toString() ?? '',
    planName: json['planName']?.toString() ?? '',
    seats: _int(json['seats']) ?? 1,
  );
}

/// Where a payment stands.
class PaymentStatus {
  const PaymentStatus({
    required this.paymentId,
    required this.status,
    required this.kind,
    required this.amount,
    this.message = '',
    this.pollToken,
    this.activationCode,
    this.expiresAt,
    this.quote,
  });

  final String paymentId;

  /// pending, paid, failed, expired or cancelled.
  final String status;

  /// `new` for a first licence, `renewal` when extending this one.
  final String kind;
  final int amount;
  final String message;

  /// Secret returned once by checkout; needed to ask about this payment.
  final String? pollToken;

  /// For a new licence, the code this machine activates once paid.
  final String? activationCode;
  final DateTime? expiresAt;
  final PaymentQuote? quote;

  bool get isPending => status == 'pending';
  bool get isPaid => status == 'paid';
  bool get isFinished => !isPending;
  bool get isRenewal => kind == 'renewal';

  factory PaymentStatus.fromJson(Map<String, Object?> json) => PaymentStatus(
    paymentId: json['paymentId']?.toString() ?? '',
    status: json['status']?.toString() ?? 'failed',
    kind: json['kind']?.toString() ?? 'new',
    amount: _int(json['amount']) ?? 0,
    message: json['message']?.toString() ?? '',
    pollToken: json['pollToken']?.toString(),
    activationCode: json['activationCode']?.toString(),
    expiresAt: DateTime.tryParse(json['expiresAt']?.toString() ?? ''),
    quote: json['quote'] is Map
        ? PaymentQuote.fromJson(
            (json['quote'] as Map).map((k, v) => MapEntry(k.toString(), v)),
          )
        : null,
  );
}

/// A refusal from the payment server, with a message to show.
class PaymentException implements Exception {
  const PaymentException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Licence payments through the licence server (InTouchPay mobile money).
///
/// The app never talks to InTouchPay itself: the gateway credentials live on
/// the server only.
class PaymentApi {
  const PaymentApi({required this.client});

  final DioClient client;

  Future<PaymentPlans> plan({String? schoolCode}) async =>
      PaymentPlans.fromJson(
        await _call(
          () => client.getJson(
            _plan,
            query: schoolCode == null || schoolCode.isEmpty
                ? null
                : {'schoolCode': schoolCode},
          ),
        ),
      );

  Future<PaymentQuote> quote({
    required int months,
    String? couponCode,
    String? planCode,
  }) async => PaymentQuote.fromJson(
    await _call(
      () => client.postJson('/api/v1/payments/quote', {
        'months': months,
        if (couponCode != null && couponCode.trim().isNotEmpty)
          'couponCode': couponCode.trim(),
        if (planCode != null && planCode.isNotEmpty) 'planCode': planCode,
      }),
    ),
  );

  Future<PaymentStatus> checkout({
    required String schoolCode,
    required String schoolName,
    required String phone,
    String email = '',
    required int months,
    String? couponCode,
    String? planCode,
    String? refreshToken,
    required String installId,
    required String deviceFingerprint,
    required String machineId,
    required String deviceName,
    required String appVersion,
  }) async => PaymentStatus.fromJson(
    await _call(
      () => client.postJson('/api/v1/payments/checkout', {
        'schoolCode': schoolCode,
        'schoolName': schoolName,
        'phone': phone,
        if (email.trim().isNotEmpty) 'email': email.trim(),
        'months': months,
        if (couponCode != null && couponCode.trim().isNotEmpty)
          'couponCode': couponCode.trim(),
        if (planCode != null && planCode.isNotEmpty) 'planCode': planCode,
        if (refreshToken != null && refreshToken.isNotEmpty)
          'refreshToken': refreshToken,
        'installId': installId,
        'deviceFingerprint': deviceFingerprint,
        'machineId': machineId,
        'deviceName': deviceName,
        'appVersion': appVersion,
      }),
    ),
  );

  Future<PaymentStatus> status(
    String paymentId,
    String pollToken, {
    String installId = '',
    String deviceFingerprint = '',
  }) async => PaymentStatus.fromJson(
    await _call(
      () => client.postJson('/api/v1/payments/$paymentId/status', {
        'pollToken': pollToken,
        if (installId.isNotEmpty) 'installId': installId,
        if (deviceFingerprint.isNotEmpty)
          'deviceFingerprint': deviceFingerprint,
      }),
    ),
  );

  /// The activation code of a licence this computer paid for but has not
  /// activated yet (for example when the app stopped waiting before the
  /// payment was confirmed), or null.
  Future<String?> claim({
    required String installId,
    required String deviceFingerprint,
  }) async {
    final body = await _call(
      () => client.postJson('/api/v1/payments/claim', {
        'installId': installId,
        'deviceFingerprint': deviceFingerprint,
      }),
    );
    final code = body['activationCode']?.toString() ?? '';
    return code.isEmpty ? null : code;
  }

  /// Test servers only: stands in for approving on the phone.
  Future<PaymentStatus> mockApprove(String paymentId, String pollToken) async =>
      PaymentStatus.fromJson(
        await _call(
          () => client.postJson('/api/v1/payments/$paymentId/mock-approve', {
            'pollToken': pollToken,
          }),
        ),
      );

  static const _plan = '/api/v1/payments/plan';

  Future<Map<String, Object?>> _call(
    Future<Map<String, Object?>> Function() request,
  ) async {
    try {
      return await request();
    } on AppException catch (error) {
      throw PaymentException(error.message);
    } on Object catch (error) {
      throw PaymentException('Could not reach the payment server: $error');
    }
  }
}

int? _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}
