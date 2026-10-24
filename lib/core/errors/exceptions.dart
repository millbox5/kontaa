/// Low-level exceptions thrown by data sources (Dio, local DB, secure storage).
///
/// These never escape the data layer: repositories catch them and map them to
/// the matching [Failure].
abstract class AppException implements Exception {
  final String message;
  final int? code;

  const AppException(this.message, [this.code]);

  @override
  String toString() => '$runtimeType($code): $message';
}

class ServerException extends AppException {
  const ServerException([super.message = 'Server error', super.code]);
}

class LicenseException extends AppException {
  const LicenseException([super.message = 'License error', super.code]);
}

class DatabaseException extends AppException {
  const DatabaseException([super.message = 'Database error', super.code]);
}

class NetworkException extends AppException {
  const NetworkException([
    super.message = 'No internet connection',
    super.code,
  ]);
}

class CacheException extends AppException {
  const CacheException([super.message = 'Cache error', super.code]);
}

class StorageException extends AppException {
  const StorageException([super.message = 'Secure storage error', super.code]);
}
