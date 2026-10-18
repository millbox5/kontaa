import '../../core/config/env.dart';
import '../../core/network/dio_client.dart';

/// What the server did with a code request.
class CloudOtpTicket {
  const CloudOtpTicket({
    required this.delivery,
    required this.expiresInSeconds,
    required this.message,
    this.devCode,
  });

  /// `email` when a real message went out, `console` when the server has no
  /// mail relay configured and the code was written to the server log.
  final String delivery;
  final int expiresInSeconds;
  final String message;

  /// Only present in the `console` case, so a developer can finish the flow.
  final String? devCode;

  bool get wasEmailed => delivery == 'email';

  factory CloudOtpTicket.fromJson(Map<String, Object?> json) => CloudOtpTicket(
        delivery: json['delivery']?.toString() ?? 'console',
        expiresInSeconds:
            (json['expiresInSeconds'] as num?)?.toInt() ?? 300,
        message: json['message']?.toString() ?? '',
        devCode: json['devCode']?.toString(),
      );
}

/// A signed-in cloud account.
class CloudAccount {
  const CloudAccount({
    required this.email,
    required this.displayName,
    required this.role,
    required this.token,
    this.installId = '',
  });

  final String email;
  final String displayName;

  /// The server's role code, e.g. `school_admin`.
  final String role;
  final String token;
  final String installId;

  factory CloudAccount.fromJson(Map<String, Object?> json, String token) {
    final account = json['account'] is Map
        ? Map<String, Object?>.from(json['account']! as Map)
        : <String, Object?>{};
    return CloudAccount(
      email: account['email']?.toString() ?? '',
      displayName: account['displayName']?.toString() ?? '',
      role: account['role']?.toString() ?? 'viewer',
      token: token,
      installId: account['installId']?.toString() ?? '',
    );
  }
}

/// Talks to the school server about cloud sign-in.
///
/// Nothing here is required to use the app: a user who signed in once stays
/// signed in offline. These calls only happen while the server is reachable.
class CloudAuthService {
  CloudAuthService({required this.client, required this.config});

  final DioClient client;
  final AppConfig config;

  /// Asks the server to email a sign-in code.
  Future<CloudOtpTicket> requestCode({
    required String email,
    String installId = '',
    String deviceName = '',
  }) async {
    final body = await client.postJson(
      config.environment.authRequestOtpPath,
      {
        'email': email.trim().toLowerCase(),
        'installId': installId,
        'deviceName': deviceName,
      },
    );
    return CloudOtpTicket.fromJson(body);
  }

  /// Exchanges a code for a session token. Returns null when the server says
  /// the code was wrong; the [lastMessage] explains why.
  Future<CloudAccount?> verifyCode({
    required String email,
    required String code,
    String installId = '',
    String deviceName = '',
  }) async {
    final body = await client.postJson(
      config.environment.authVerifyOtpPath,
      {
        'email': email.trim().toLowerCase(),
        'code': code.trim(),
        'installId': installId,
        'deviceName': deviceName,
      },
    );

    if (body['accepted'] != true) {
      lastMessage = body['message']?.toString() ?? 'That code was not accepted.';
      return null;
    }

    final token = body['token']?.toString() ?? '';
    if (token.isEmpty) {
      lastMessage = 'The server did not return a session.';
      return null;
    }
    lastMessage = '';
    return CloudAccount.fromJson(body, token);
  }

  /// Why the last [verifyCode] failed, for the sign-in screen to show.
  String lastMessage = '';

  /// Checks whether a cached token is still good. Best effort: any problem
  /// (including being offline) returns false and the caller keeps the account.
  Future<bool> isTokenValid(String token) async {
    if (token.isEmpty) return false;
    try {
      final body = await client.getJson(
        config.environment.authMePath,
        headers: {'Authorization': 'Bearer $token'},
      );
      return body['authenticated'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Tells the server to drop the session. Failure is ignored on purpose:
  /// signing out must work with no connection.
  Future<void> signOut(String token) async {
    try {
      await client.postJson(
        config.environment.authSignOutPath,
        const <String, Object?>{},
        headers: {'Authorization': 'Bearer $token'},
      );
    } catch (_) {
      // Offline sign-out still clears the local account.
    }
  }
}
