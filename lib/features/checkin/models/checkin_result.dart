part of 'models.dart';

/// Basic checkin result.
@MappableClass()
sealed class CheckinResult with CheckinResultMappable {
  /// Constructor.
  const CheckinResult();

  /// Parse to text message.
  static String message(BuildContext context, CheckinResult result) {
    final tr = context.t.profilePage.checkin;
    return switch (result) {
      CheckinResultSuccess() => tr.success(msg: result.message),
      CheckinResultNotAuthorized() => tr.failedNotAuthorized,
      CheckinResultWebRequestFailed(statusCode: 429) => tr.failedRateLimited,
      CheckinResultWebRequestFailed(:final statusCode) => tr.failedRequest(err: '${statusCode ?? '-'}'),
      CheckinResultFormHashNotFound() => tr.failedFormHashNotFound,
      CheckinResultAlreadyChecked() => tr.failedAlreadyCheckedIn,
      CheckinResultEarlyInTime() => tr.failedEarlyInTime,
      CheckinResultLateInTime() => tr.failedLateInTime,
      CheckinResultOtherError() => tr.failedOtherError(err: result.message),
      CheckinResultAppError() => tr.checkinFailed,
    };
  }
}

/// Succeed.
@MappableClass()
final class CheckinResultSuccess extends CheckinResult with CheckinResultSuccessMappable {
  /// Constructor.
  const CheckinResultSuccess(this.message) : super();

  /// Message carried.
  final String message;
}

/// User is not authorized.
@MappableClass()
final class CheckinResultNotAuthorized extends CheckinResult with CheckinResultNotAuthorizedMappable {
  /// Constructor.
  const CheckinResultNotAuthorized() : super();
}

/// Failed to make the checkin web request.
@MappableClass()
final class CheckinResultWebRequestFailed extends CheckinResult with CheckinResultWebRequestFailedMappable {
  /// Constructor.
  const CheckinResultWebRequestFailed(this.statusCode, {this.retryAfterSeconds}) : super();

  /// Response status code.
  final int? statusCode;

  /// Seconds the server asked to wait before trying again (`Retry-After` header of a 429 answer), if it said so.
  final int? retryAfterSeconds;
}

/// Form hash used in checkin request is not found.
@MappableClass()
final class CheckinResultFormHashNotFound extends CheckinResult with CheckinResultFormHashNotFoundMappable {
  /// Constructor.
  const CheckinResultFormHashNotFound() : super();
}

/// Already checked today.
@MappableClass()
final class CheckinResultAlreadyChecked extends CheckinResult with CheckinResultAlreadyCheckedMappable {
  /// Constructor.
  const CheckinResultAlreadyChecked() : super();
}

/// Not in the allowed checkin time: too early
@MappableClass()
final class CheckinResultEarlyInTime extends CheckinResult with CheckinResultEarlyInTimeMappable {
  /// Constructor.
  const CheckinResultEarlyInTime() : super();
}

/// Not in the allowed checkin time: too late
@MappableClass()
final class CheckinResultLateInTime extends CheckinResult with CheckinResultLateInTimeMappable {
  /// Constructor.
  const CheckinResultLateInTime() : super();
}

/// Some other error that not specialized.
@MappableClass()
final class CheckinResultOtherError extends CheckinResult with CheckinResultOtherErrorMappable {
  /// Constructor.
  const CheckinResultOtherError(this.message) : super();

  /// Error message.
  final String message;
}

/// The check-in could not be done on this device: an error of the app (its database, the client of the account), no
/// answer of the forum.
///
/// It reads as a plain "failed to check in": the error itself tells the member nothing, and its text may hold details
/// of the device.
@MappableClass()
final class CheckinResultAppError extends CheckinResult with CheckinResultAppErrorMappable {
  /// Constructor.
  const CheckinResultAppError() : super();
}
