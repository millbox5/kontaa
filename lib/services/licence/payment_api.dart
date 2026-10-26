import '../../core/errors/exceptions.dart';
import '../../core/network/dio_client.dart';

/// Price of the licence, as the server sets it.
class PaymentPlan {
  const PaymentPlan({
    required this.monthlyPrice,
    required this.maxMonths,
    this.currency = 'RWF',
    this.seats = 1,
    this.mode = 'live',
    this.ready = true,
  });

  final int monthlyPrice;
  final int maxMonths;
  final String currency;
  final int seats;

  /// `mock` on test servers, where a button stands in for the phone prompt.
  final String mode;

  bool get isMock => mode == 'mock';

  /// False when the server cannot send real mobile money requests yet (test
  /// mode, or gateway settings missing).
  final bool ready;

  factory PaymentPlan.fromJson(Map<String, Object?> json) => PaymentPlan(
    monthlyPrice: _int(json['monthlyPrice']) ?? 60000,
    maxMonths: _int(json['maxMonths']) ?? 12,
    currency: json['currency']?.toString() ?? 'RWF',
    seats: _int(json['seats']) ?? 1,
    mode: json['mode']?.toString() ?? 'live',
    // Older servers do not say; treat anything but test mode as ready.
    ready: json['ready'] is bool
        ? json['ready'] as bool
        : json['mode'] != 'mock',
  );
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
  });

  final int months;
  final int unitPrice;
  final int subtotal;
  final double discountPercent;
  final int discount;
  final int amount;
  final String currency;
  final String? couponCode;

  factory PaymentQuote.fromJson(Map<String, Object?> json) => PaymentQuote(
    months: _int(json['months']) ?? 1,
    unitPrice: _int(json['unitPrice']) ?? 0,
    subtotal: _int(json['subtotal']) ?? 0,
    discountPercent: (json['discountPercent'] as num?)?.toDouble() ?? 0,
    discount: _int(json['discount']) ?? 0,
    amount: _int(json['amount']) ?? 0,
    currency: json['currency']?.toString() ?? 'RWF',
    couponCode: json['couponCode']?.toString(),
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

  Future<PaymentPlan> plan() async =>
      PaymentPlan.fromJson(await _call(() => client.getJson(_plan)));

  Future<PaymentQuote> quote({required int months, String? couponCode}) async =>
      PaymentQuote.fromJson(
        await _call(
          () => client.postJson('/api/v1/payments/quote', {
            'months': months,
            if (couponCode != null && couponCode.trim().isNotEmpty)
              'couponCode': couponCode.trim(),
          }),
        ),
      );

  Future<PaymentStatus> checkout({
    required String schoolCode,
    required String schoolName,
    required String phone,
    required int months,
    String? couponCode,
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
        'months': months,
        if (couponCode != null && couponCode.trim().isNotEmpty)
          'couponCode': couponCode.trim(),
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

  Future<PaymentStatus> status(String paymentId, String pollToken) async =>
      PaymentStatus.fromJson(
        await _call(
          () => client.postJson('/api/v1/payments/$paymentId/status', {
            'pollToken': pollToken,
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
