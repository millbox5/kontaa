import '../../core/errors/exceptions.dart';
import '../../core/network/dio_client.dart';

/// The server's answer to an activation or heartbeat.
class ServerLicenceSession {
  const ServerLicenceSession({
    required this.accepted,
    this.error,
    this.message = '',
    this.token,
    this.refreshToken,
    this.tokenExpiresAt,
    this.serverTime,
    this.heartbeatIntervalSeconds,
    this.heartbeatGraceSeconds,
    this.licence,
  });

  final bool accepted;
  final String? error;
  final String message;
  final String? token;
  final String? refreshToken;
  final DateTime? tokenExpiresAt;
  final DateTime? serverTime;
  final int? heartbeatIntervalSeconds;
  final int? heartbeatGraceSeconds;
  final Map<String, Object?>? licence;

  factory ServerLicenceSession.fromJson(Map<String, Object?> json) {
    return ServerLicenceSession(
      accepted: json['accepted'] == true,
      error: _string(json['error']),
      message: _string(json['message']) ?? '',
      token: _string(json['token']),
      refreshToken: _string(json['refreshToken']),
      tokenExpiresAt: _date(json['tokenExpiresAt']),
      serverTime: _date(json['serverTime']),
      heartbeatIntervalSeconds: _int(json['heartbeatIntervalSeconds']),
      heartbeatGraceSeconds: _int(json['heartbeatGraceSeconds']),
      licence: json['licence'] is Map
          ? (json['licence'] as Map).map(
              (key, value) => MapEntry(key.toString(), value),
            )
          : null,
    );
  }

  static String? _string(Object? value) {
    if (value == null) return null;
    final text = value.toString();
    return text.isEmpty ? null : text;
  }

  static int? _int(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  static DateTime? _date(Object? value) {
    final text = _string(value);
    return text == null ? null : DateTime.tryParse(text)?.toUtc();
  }
}

/// A one-time QR code an activated computer shows to a phone.
class PhonePairingTicket {
  const PhonePairingTicket({
    required this.accepted,
    this.error,
    this.message = '',
    this.token = '',
    this.expiresAt,
    this.schoolCode = '',
    this.schoolName = '',
    this.phonesUsed = 0,
    this.phonesAllowed = 0,
  });

  final bool accepted;
  final String? error;
  final String message;
  final String token;
  final DateTime? expiresAt;
  final String schoolCode;
  final String schoolName;
  final int phonesUsed;
  final int phonesAllowed;

  factory PhonePairingTicket.fromJson(Map<String, Object?> json) {
    String text(String key) => json[key]?.toString() ?? '';
    int number(String key) => int.tryParse(text(key)) ?? 0;
    return PhonePairingTicket(
      accepted: json['accepted'] == true,
      error: text('error').isEmpty ? null : text('error'),
      message: text('message'),
      token: text('pairToken'),
      expiresAt: DateTime.tryParse(text('expiresAt'))?.toUtc(),
      schoolCode: text('schoolCode'),
      schoolName: text('schoolName'),
      phonesUsed: number('phonesUsed'),
      phonesAllowed: number('phonesAllowed'),
    );
  }
}

/// Raised when the licensing server cannot be reached at all.
class ServerLicenceUnreachable implements Exception {
  const ServerLicenceUnreachable(this.message);

  final String message;

  @override
  String toString() => message;
}

/// HTTP client for the licensing authority.
///
/// Uses its own [DioClient] pointed at [AppConfig.licenceApiBaseUrl], because
/// production keeps sync on PocketBase while licensing runs on the Python
/// service.
class ServerLicenceApi {
  const ServerLicenceApi({required this.client});

  final DioClient client;

  Future<ServerLicenceSession> activate({
    required String code,
    required String deviceFingerprint,
    required String machineId,
    required String deviceName,
    required String installId,
    required String appVersion,
  }) async {
    return _post('/api/v1/licence/activate', {
      'code': code,
      'deviceFingerprint': deviceFingerprint,
      'machineId': machineId,
      'deviceName': deviceName,
      'installId': installId,
      'appVersion': appVersion,
    });
  }

  Future<ServerLicenceSession> heartbeat({
    required String refreshToken,
    required String deviceFingerprint,
    required String machineId,
    required String appVersion,
  }) async {
    return _post('/api/v1/licence/heartbeat', {
      'refreshToken': refreshToken,
      'deviceFingerprint': deviceFingerprint,
      'machineId': machineId,
      'appVersion': appVersion,
    });
  }

  /// Asks for a one-time QR code to activate a phone on this licence.
  Future<PhonePairingTicket> startPairing({
    required String refreshToken,
    required String deviceFingerprint,
    required String machineId,
  }) async {
    try {
      final json = await client.postJson('/api/v1/licence/pair', {
        'refreshToken': refreshToken,
        'deviceFingerprint': deviceFingerprint,
        'machineId': machineId,
      });
      return PhonePairingTicket.fromJson(json);
    } on AppException catch (error) {
      throw ServerLicenceUnreachable('${error.message} (${client.baseUrl})');
    } on Object catch (error) {
      throw ServerLicenceUnreachable(error.toString());
    }
  }

  /// Activates this phone from a QR code scanned on a computer.
  Future<ServerLicenceSession> redeemPairing({
    required String pairToken,
    required String deviceFingerprint,
    required String machineId,
    required String deviceName,
    required String installId,
    required String appVersion,
  }) async {
    return _post('/api/v1/licence/pair/redeem', {
      'pairToken': pairToken,
      'deviceFingerprint': deviceFingerprint,
      'machineId': machineId,
      'deviceName': deviceName,
      'installId': installId,
      'appVersion': appVersion,
    });
  }

  Future<ServerLicenceSession> _post(
    String path,
    Map<String, Object?> body,
  ) async {
    try {
      final json = await client.postJson(path, body);
      return ServerLicenceSession.fromJson(json);
    } on AppException catch (error) {
      // Name the host: a licence call that lands on the sync server answers
      // 404, and "not found" alone gives no clue which server was asked.
      throw ServerLicenceUnreachable('${error.message} (${client.baseUrl})');
    } on Object catch (error) {
      throw ServerLicenceUnreachable(error.toString());
    }
  }
}
