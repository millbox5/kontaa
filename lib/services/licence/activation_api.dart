import '../../core/errors/exceptions.dart';
import '../../core/network/dio_client.dart';

/// What the licensing service says about one installation.
class ActivationCheckIn {
  const ActivationCheckIn({
    required this.active,
    this.seats = 0,
    this.used = 0,
    this.schoolCode = '',
    this.plan = '',
    this.reason = '',
    this.message = '',
    this.serverTime,
  });

  final bool active;
  final int seats;
  final int used;
  final String schoolCode;

  /// Subscription tier, when the server includes it.
  final String plan;

  /// Machine-readable refusal, e.g. `inactive` or `seat_limit`.
  final String reason;
  final String message;
  final DateTime? serverTime;

  factory ActivationCheckIn.fromJson(Map<String, Object?> json) {
    return ActivationCheckIn(
      active: json['active'] == true,
      seats: _int(json['seats']) ?? 0,
      used: _int(json['used']) ?? 0,
      schoolCode: json['schoolCode']?.toString() ?? '',
      plan: json['plan']?.toString() ?? '',
      reason: json['reason']?.toString() ?? '',
      message: json['message']?.toString() ?? '',
      serverTime: _date(json['serverTime']),
    );
  }
}

/// The check-in contract shared by the service and the tests.
abstract interface class ActivationChecker {
  Future<ActivationCheckIn> checkIn({
    required String token,
    required String userId,
    required String schoolCode,
    required String installId,
    required String machineId,
    required String deviceLabel,
    required String appVersion,
    required String kind,
  });
}

/// Talks to `POST /api/v1/licence/checkin`.
///
/// The endpoint is deliberately idempotent: a computer may check in as often
/// as it likes and the server records it as the same device.
class ActivationApi implements ActivationChecker {
  ActivationApi({required this.client});

  final DioClient client;

  static const String path = '/api/v1/licence/checkin';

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
    try {
      final body = await client.postJson(
        path,
        {
          'schoolCode': schoolCode,
          'installId': installId,
          'machineId': machineId,
          'deviceLabel': deviceLabel,
          'appVersion': appVersion,
          'kind': kind,
          if (userId.isNotEmpty) 'userId': userId,
        },
        headers: {'Authorization': 'Bearer $token'},
      );
      return ActivationCheckIn.fromJson(body);
    } on AppException catch (error) {
      throw ActivationUnavailable(error.message);
    } on Object catch (error) {
      throw ActivationUnavailable(error.toString());
    }
  }
}

/// Raised when the licensing service cannot be reached or refused the call.
class ActivationUnavailable implements Exception {
  const ActivationUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}

int? _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

DateTime? _date(Object? value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString())?.toUtc();
}
