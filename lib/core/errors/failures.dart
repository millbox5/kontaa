/// Domain-level failures surfaced to the presentation layer.
///
/// Repositories translate [AppException]s thrown by data sources into the
/// matching [Failure] so the UI never depends on network/DB specifics.
abstract class Failure {
  final String message;
  final int? code;

  const Failure(this.message, [this.code]);

  @override
  String toString() => '$runtimeType($code): $message';
}

class ServerFailure extends Failure {
  const ServerFailure([super.message = 'Server error', super.code]);
}

class CacheFailure extends Failure {
  const CacheFailure([super.message = 'Cache error', super.code]);
}

class NetworkFailure extends Failure {
  const NetworkFailure([super.message = 'No internet connection', super.code]);
}

class LicenseFailure extends Failure {
  const LicenseFailure([super.message = 'License error', super.code]);
}

class ValidationFailure extends Failure {
  const ValidationFailure([super.message = 'Validation error', super.code]);
}

class PermissionFailure extends Failure {
  const PermissionFailure([super.message = 'Permission denied', super.code]);
}
