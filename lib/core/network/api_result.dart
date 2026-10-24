import 'package:kontaa/core/errors/failures.dart';

sealed class ApiResult<T> {
  const ApiResult();
}

class ApiSuccess<T> extends ApiResult<T> {
  final T data;
  final String? message;

  const ApiSuccess(this.data, [this.message]);
}

class ApiError<T> extends ApiResult<T> {
  final Failure failure;

  const ApiError(this.failure);
}

class ApiLoading<T> extends ApiResult<T> {
  const ApiLoading();
}
