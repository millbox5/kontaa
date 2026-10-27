import 'package:dio/dio.dart';

import '../config/constants.dart';
import '../config/env.dart';
import '../errors/exceptions.dart';
import '../logging/app_logger.dart';
import 'package:kontaa/services/update/auto_updater.dart';

/// Builds a configured [Dio] instance.
///
/// Constructed rather than looked up as a singleton so tests can inject a mock
/// adapter, and so a school can point one installation at a different server
/// via `AppConfig.apiBaseUrlOverride`.
class DioClient {
  DioClient({
    required this.config,
    Dio? dio,
    Duration? timeout,
    Future<String?> Function()? tokenProvider,
    Future<Map<String, String>> Function()? headersProvider,
  }) : _dio = dio ?? Dio() {
    _dio.options = _dio.options.copyWith(
      baseUrl: config.apiBaseUrl,
      connectTimeout: timeout ?? const Duration(seconds: 15),
      receiveTimeout: timeout ?? const Duration(seconds: 30),
      sendTimeout: timeout ?? const Duration(seconds: 30),
      headers: {
        ..._dio.options.headers,
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'X-RSSMS-Client': AppConstants.appVersion,
        'X-RSSMS-Protocol': AppConstants.syncProtocolVersion,
      },
      // Failures are surfaced as exceptions so the repository layer can decide
      // what is retryable; a silent 4xx would be far worse.
      validateStatus: (status) => status != null && status < 500,
    );

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          AppLogger.debug('→ ${options.method} ${options.path}');
          // PocketBase uses a bearer token for every authenticated call. The
          // token is read lazily so a refreshed token is picked up without
          // rebuilding the client.
          final token = await tokenProvider?.call();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          if (headersProvider != null) {
            options.headers.addAll(await headersProvider());
          }
          handler.next(options);
        },
        onResponse: (response, handler) {
          AppLogger.debug(
            '← ${response.statusCode} ${response.requestOptions.path}',
          );
          handler.next(response);
        },
        onError: (error, handler) {
          AppLogger.warning(
            '× ${error.type.name} on ${error.requestOptions.path}: '
            '${error.message}',
          );
          handler.next(error);
        },
      ),
    );
  }

  final Dio _dio;

  /// The underlying client, for the rare caller that needs it directly.
  Dio get dio => _dio;

  /// The base URL currently configured for this client, resolved from the
  /// [AppConfig] that constructed it. Auth helpers derive endpoint paths from
  /// this so they stay in sync with the client that is actually running.
  String get baseUrl => _dio.options.baseUrl.toString();

  Future<Map<String, Object?>> getJson(
    String path, {
    Map<String, dynamic>? query,
    Map<String, String>? headers,
  }) async =>
      _decode(
        await _send(
          () => _dio.get<dynamic>(
            path,
            queryParameters: query,
            options: headers == null ? null : Options(headers: headers),
          ),
        ),
      );

  Future<Map<String, Object?>> postJson(
    String path,
    Object? body, {
    Map<String, String>? headers,
  }) async =>
      _decode(
        await _send(
          () => _dio.post<dynamic>(
            path,
            data: body,
            options: headers == null ? null : Options(headers: headers),
          ),
        ),
      );

  Future<Map<String, Object?>> patchJson(
    String path,
    Object? body, {
    Map<String, String>? headers,
  }) async =>
      _decode(
        await _send(
          () => _dio.patch<dynamic>(
            path,
            data: body,
            options: headers == null ? null : Options(headers: headers),
          ),
        ),
      );

  /// Streams a file to [savePath], reporting progress as it goes.
  ///
  /// Goes through [_send] so a missing file surfaces as a [ServerException]
  /// (with the server's own message) instead of a bare [DioException].
  Future<void> download(
    String path,
    String savePath, {
    Map<String, dynamic>? query,
    void Function(int received, int total)? onProgress,
  }) async {
    await _send(
      () => _dio.download(
        path,
        savePath,
        queryParameters: query,
        onReceiveProgress: onProgress,
      ),
    );
  }

  /// Runs a request and turns every transport problem into a typed exception.
  ///
  /// Callers get [NetworkException] for "try again later" and
  /// [ServerException] for "the server answered and said no", which is what the
  /// sync engine needs to choose between retrying and giving up.
  Future<Response<dynamic>> _send(
    Future<Response<dynamic>> Function() request,
  ) async {
    try {
      final response = await request();
      final status = response.statusCode ?? 0;

      if (status >= 400) {
        throw ServerException(
          _messageFrom(response) ?? 'The server refused the request ($status).',
          status,
        );
      }
      return response;
    } on DioException catch (error) {
      throw _mapDioError(error);
    }
  }

  static AppException _mapDioError(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return const NetworkException('The server took too long to respond.');
      case DioExceptionType.connectionError:
        return const NetworkException('Could not reach the server.');
      case DioExceptionType.cancel:
        return const NetworkException('The request was cancelled.');
      case DioExceptionType.badCertificate:
        return const NetworkException(
          'The server certificate could not be verified.',
        );
      case DioExceptionType.badResponse:
        final status = error.response?.statusCode ?? 0;
        if (status == 404) {
          // The update file or check result was not found on the server. The
          // UI already knows the filename, so surface it directly so the user
          // sees "file not found" instead of a bare server error.
          throw UpdateFileNotFound(
            error.response?.requestOptions.path ?? 'unknown',
          );
        }
        return ServerException(
          _messageFrom(error.response) ?? 'The server returned an error ($status).',
          status,
        );
      case DioExceptionType.unknown:
        return NetworkException(
          error.message ?? 'The connection failed for an unknown reason.',
        );
    }
  }

  /// Pulls a human-readable message out of an error body, when there is one.
  static String? _messageFrom(Response<dynamic>? response) {
    final data = response?.data;
    if (data is Map) {
      for (final key in ['message', 'error', 'detail']) {
        final value = data[key];
        if (value is String && value.isNotEmpty) return value;
      }
    }
    if (data is String && data.isNotEmpty) return data;
    return null;
  }

  static Map<String, Object?> _decode(Response<dynamic> response) {
    final data = response.data;
    if (data == null) return const {};
    if (data is Map) {
      return data.map((key, value) => MapEntry(key.toString(), value));
    }
    throw ServerException(
      'Expected a JSON object but the server sent ${data.runtimeType}.',
      response.statusCode,
    );
  }
}

/// The update file was not found on the server (HTTP 404).
class UpdateFileNotFound implements Exception {
  const UpdateFileNotFound(this.filename);

  final String filename;

  @override
  String toString() => 'Update file not found: $filename';
}
