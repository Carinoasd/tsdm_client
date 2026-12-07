// Not works in this page.
// ignore_for_file: prefer_const_constructor_declarations
import 'dart:async';
import 'dart:io' if (dart.library.js) 'package:web/web.dart';

import 'package:dart_mappable/dart_mappable.dart';
import 'package:dio/dio.dart';
import 'package:fpdart/fpdart.dart';
import 'package:tsdm_client/shared/models/models.dart';

part 'exceptions.mapper.dart';

/// App wide wrapped exception
typedef SyncEither<T> = Either<AppException, T>;

/// App wide wrapped exception for future.
typedef AsyncEither<T> = TaskEither<AppException, T>;

/// App wide wrapped exception with void as value.
typedef SyncVoidEither = Either<AppException, void>;

/// App wide wrapped exception for future with void as value.
typedef AsyncVoidEither = TaskEither<AppException, void>;

/// App wide wrapped async result that never fails.
typedef VoidTask = Task<void>;

/// App wide wrapped left builder for [TaskEither].
TaskEither<L, R> taskLeft<L, R>(L l) => TaskEither<L, R>.left(l);

/// App wide wrapped right builder for [TaskEither].
TaskEither<L, R> taskRight<L, R>(R r) => TaskEither<L, R>.right(r);

/// Convenient `right(null)`
Either<L, void> rightVoid<L>() => Right<L, void>(null);

/// Functional programming operators on [AsyncEither] with generic type [T].
extension FPFutureExt<T> on AsyncEither<T> {
  /// Await and handle result.
  Future<void> handle(FutureOr<void> Function(AppException e) onLeft, FutureOr<void> Function(T v) onRight) async {
    switch (await run()) {
      case Left(:final value):
        onLeft(value);
      case Right(:final value):
        onRight(value);
    }
  }
}

/// Map http request result.
extension FPHttpExt on AsyncEither<Response<dynamic>> {
  /// * Return error if any.
  /// * Return `HttpRequestFailedException` when status code is not 200.
  /// * Return result called on [onOk] when ok.
  AsyncEither<T> mapHttp<T>(T Function(Response<dynamic> resp) onOk) => AsyncEither(
    () async => switch (await run()) {
      Left(:final value) => left(value),
      Right(:final value) when value.statusCode != HttpStatus.ok => left(HttpRequestFailedException(value.statusCode)),
      Right(:final value) => right(onOk(value)),
    },
  );

  /// * Return error if any.
  /// * Return `HttpRequestFailedException` when status code is not 200.
  /// * Return result called on [onOk] when ok.
  AsyncEither<T> andThenHttp<T>(AsyncEither<T> Function(Response<dynamic> resp) onOk) => AsyncEither(
    () async => switch (await run()) {
      Left(:final value) => left(value),
      Right(:final value) when value.statusCode != HttpStatus.ok => left(HttpRequestFailedException(value.statusCode)),
      Right(:final value) => await onOk(value).run(),
    },
  );
}

/// Base class for all exceptions.
@MappableClass()
sealed class AppException with AppExceptionMappable implements Exception {
  AppException({this.message}) : stackTrace = StackTrace.current;

  /// Message to print
  final String? message;

  /// Collected stack trace.
  late final StackTrace stackTrace;
}

/// Exception represents an error occurred in http request.
///
/// Usually the response status code is not 200.
@MappableClass()
final class HttpRequestFailedException extends AppException with HttpRequestFailedExceptionMappable {
  /// Constructor.
  HttpRequestFailedException(this.statusCode);

  /// Returned status code.
  final int? statusCode;
}

/// Server answered an image request with an HTML page (Discuz! 提示信息) instead of image bytes.
///
/// Discuz! X5 does this with HTTP 200 for permission failures on attachments, e.g.
/// `附件所在主题需要付费，请您付费后下载` for attachments inside priced threads.
@MappableClass()
final class ImageResponseNotImageException extends AppException with ImageResponseNotImageExceptionMappable {
  /// Constructor, [message] is the text of `div#messagetext > p` when found.
  ImageResponseNotImageException(String? message, {this.contentType}) : super(message: message);

  /// Content-Type header of the offending response.
  final String? contentType;
}

/// An answer larger than the app takes for it (an image over its limit, `responseMaxBytesKey`): given up before it was
/// read whole.
@MappableClass()
final class ResponseTooLargeException extends AppException with ResponseTooLargeExceptionMappable {
  /// Constructor.
  ResponseTooLargeException(this.maxBytes) : super(message: 'answer larger than $maxBytes bytes');

  /// The most bytes the answer could have.
  final int maxBytes;
}

/// Exception represents that the SSL handshake process is terminated
/// abnormally.
///
/// This may happen in some bad network environment.
///
/// Till now we manually set the status code to 999 to indicate this error, but
/// it should be refactored to a more proper way.
@MappableClass()
final class HttpHandshakeFailedException extends AppException with HttpHandshakeFailedExceptionMappable {
  /// Constructor.
  HttpHandshakeFailedException(
    String message, {
    this.statusCode,
    this.headers,
    this.connectionFailed = false,
    this.timedOut = false,
    this.connectionLost = false,
  }) : super(message: message);

  /// Optional status code.
  final int? statusCode;

  /// Optional response headers.
  final Headers? headers;

  /// The forum was never reached: no network, the connection refused, or it timed out while connecting (dio's
  /// connection error and connection timeout, the Android channel's `HostUnreachableException`). Not set for an answer
  /// with an error status, a timeout while the answer was coming, a socket failing after the connect, or a failed TLS
  /// handshake.
  final bool connectionFailed;

  /// The forum was reached but its answer did not come in time: dio's send and receive timeouts, the Android channel's
  /// read or write timeout (`RequestTimedOutException`). A connect that timed out is a [connectionFailed] instead.
  final bool timedOut;

  /// The connection to the forum failed after it was made, with no answer: reset, closed, a failed TLS handshake
  /// (an `IOException` of the socket, the Android channel's `RequestDroppedException`).
  final bool connectionLost;
}

/// Whether [e] means the forum could not be reached at all ([HttpHandshakeFailedException.connectionFailed]): not an
/// HTTP error, not an answer of the forum (a permission message, a login page), not a dropped request.
bool isNoNetworkFailure(AppException e) => e is HttpHandshakeFailedException && e.connectionFailed;

/// Whether the failure [e] of a request that writes (a post sent once, `singleAttempt`) may hide a write the forum
/// made: the request left and nothing came back (a timeout, a dropped connection), or a server error or a redirect
/// came back. A forum that could not be reached at all ([isNoNetworkFailure]) or answered another status wrote
/// nothing.
bool writeMayHaveLanded(AppException e) => switch (e) {
  HttpHandshakeFailedException(statusCode: null) || HttpRequestFailedException(statusCode: null) => !isNoNetworkFailure(
    e,
  ),
  HttpHandshakeFailedException(:final statusCode?) ||
  HttpRequestFailedException(:final statusCode?) => statusCode >= 500 || (statusCode >= 300 && statusCode < 400),
  _ => false,
};

/// Server responded an error.
///
/// Not like 5xx status code, the message carried in `Div#messagetext`.
@MappableClass()
final class ServerRespondedErrorException extends AppException with ServerRespondedErrorExceptionMappable {
  /// Constructor.
  ServerRespondedErrorException(String message) : super(message: message);
}

/// The form hash used in login progress is not found.
@MappableClass()
final class LoginFormHashNotFoundException extends AppException with LoginFormHashNotFoundExceptionMappable {}

/// Found form hash, but it's not in the expect format.
@MappableClass()
final class LoginInvalidFormHashException extends AppException with LoginInvalidFormHashExceptionMappable {}

/// The login result message of login progress is not found.
///
/// Indicating that we do not know whether we logged in successful or not.
@MappableClass()
final class LoginMessageNotFoundException extends AppException with LoginMessageNotFoundExceptionMappable {}

/// The captcha user texted is incorrect.
@MappableClass()
final class LoginIncorrectCaptchaException extends AppException with LoginIncorrectCaptchaExceptionMappable {}

/// Incorrect password or account.
@MappableClass()
final class LoginInvalidCredentialException extends AppException with LoginInvalidCredentialExceptionMappable {}

/// Security question or its answer is incorrect.
@MappableClass()
final class LoginIncorrectSecurityQuestionException extends AppException
    with LoginIncorrectSecurityQuestionExceptionMappable {}

/// Reached the limit of login attempt.
///
/// Maybe locked in 20 minutes.
@MappableClass()
final class LoginAttemptLimitException extends AppException with LoginAttemptLimitExceptionMappable {}

/// User info not found when try to login after login seems success.
///
/// Now we should update the logged user info but this exception means we can
/// not found the logged user info.
@MappableClass()
final class LoginUserInfoNotFoundException extends AppException with LoginUserInfoNotFoundExceptionMappable {}

/// Some other exception that not recognized.
@MappableClass()
final class LoginOtherErrorException extends AppException with LoginOtherErrorExceptionMappable {
  /// Constructor.
  LoginOtherErrorException(String message) : super(message: message);
}

/// The sign up page has no form and says nothing the app can show: not the page expected.
@MappableClass()
final class RegisterFormNotFoundException extends AppException with RegisterFormNotFoundExceptionMappable {}

/// The forum shows a message instead of the sign up form: closed, an invite is needed, this address may not sign up.
@MappableClass()
final class RegisterUnavailableException extends AppException with RegisterUnavailableExceptionMappable {
  /// Constructor.
  RegisterUnavailableException(String message) : super(message: message);
}

/// The forum refused the sign up; [message] is what it says (name taken, wrong captcha, password too weak…).
@MappableClass()
final class RegisterRejectedException extends AppException with RegisterRejectedExceptionMappable {
  /// Constructor.
  RegisterRejectedException(String message) : super(message: message);
}

/// The answer to a sign up is neither an acceptance nor a refusal: unknown whether the account was made.
@MappableClass()
final class RegisterMessageNotFoundException extends AppException with RegisterMessageNotFoundExceptionMappable {}

/// The page asks for something the app cannot draw (see `RegisterForm.unsupported`) or a captcha that is not an image.
@MappableClass()
final class RegisterUnsupportedException extends AppException with RegisterUnsupportedExceptionMappable {}

/// Incomplete user info parsed from html document in login progress.
///
/// This means either an unexpected html doc change, or not authorized.
@MappableClass()
final class LoginUserInfoIncompleteException extends AppException with LoginUserInfoIncompleteExceptionMappable {}

/// Failed to switch to user.
@MappableClass()
final class SwitchUserNotAuthedException extends AppException with SwitchUserNotAuthedExceptionMappable {}

/// The logged in account changed while a request bound to the previous account was pending.
///
/// The request is dropped (not sent, or its answer discarded) so that data of one account never reaches the screen or
/// the server as another account.
@MappableClass()
final class IdentityChangedException extends AppException with IdentityChangedExceptionMappable {
  /// Constructor.
  IdentityChangedException() : super(message: 'account changed, request dropped');
}

/// The forum's app API answered that this device was logged out of the account from another device
/// (`error: device_revoked`, plugin 3.6.0): the request was not handled, and the login of [uid] on this device is
/// dropped (`LoginDeviceCoordinator`).
@MappableClass()
final class LoginDeviceRevokedException extends AppException with LoginDeviceRevokedExceptionMappable {
  /// Constructor.
  LoginDeviceRevokedException(this.uid) : super(message: 'this device was logged out of the account');

  /// The account the answer was for.
  final int uid;
}

/// The form hash used to logout is not found.
@MappableClass()
final class LogoutFormHashNotFoundException extends AppException with LogoutFormHashNotFoundExceptionMappable {}

/// Failed to logout.
///
/// Nearly impossible to happen.
@MappableClass()
final class LogoutFailedException extends AppException with LogoutFailedExceptionMappable {}

/// Document contains chat data not found.
@MappableClass()
final class ChatDataDocumentNotFoundException extends AppException with ChatDataDocumentNotFoundExceptionMappable {}

/// Failed to load emoji
@MappableClass()
final class EmojiLoadFailedException extends AppException with EmojiLoadFailedExceptionMappable {}

/// Failed to upload edit result.
@MappableClass()
final class PostEditFailedToUploadResult extends AppException with PostEditFailedToUploadResultMappable {
  /// Constructor.
  PostEditFailedToUploadResult(this.errorText);

  /// Html element contains the error message.
  final String errorText;
}

/// The forum took the new thread but a plugin then showed a notice instead of going to it: the red packet of a red
/// packet thread was not made (`hongbao`'s `newthread_submit_end`, a message with no language key the forum's app
/// API reports as `ok`). The thread is published; its id is unknown.
@MappableClass()
final class ThreadPostedWithNoticeException extends AppException with ThreadPostedWithNoticeExceptionMappable {
  /// Constructor.
  ThreadPostedWithNoticeException(this.notice) : super(message: 'thread posted, then the forum said: $notice');

  /// What the forum said, plain text.
  final String notice;
}

/// The forum refused a post form because it asks for a captcha or a security question (`submit_seccode_invalid`,
/// `submit_secqaa_invalid`: none was sent, or the answer was wrong): nothing was posted. [check] is what to answer
/// before posting again, null when the app cannot tell (continue on the website).
@MappableClass()
final class PostVerificationRequiredException extends AppException with PostVerificationRequiredExceptionMappable {
  /// Constructor.
  PostVerificationRequiredException({this.check, this.wrongAnswer = false})
    : super(message: 'post needs a captcha or a security question');

  /// What to answer, with the ids the answers go with.
  final SecCheck? check;

  /// An answer was posted and the forum did not take it.
  final bool wrongAnswer;
}

/// The forum asks for a check the app cannot show (a captcha of a plugin, a sound or Flash captcha): continue on the
/// website.
@MappableClass()
final class SecCheckUnsupportedException extends AppException with SecCheckUnsupportedExceptionMappable {
  /// Constructor.
  SecCheckUnsupportedException() : super(message: 'unsupported captcha');
}

/// Failed to parse purchase info because the parameter in
/// confirm info is incorrect.
@MappableClass()
final class PurchaseInfoInvalidParameterCountException extends AppException
    with PurchaseInfoInvalidParameterCountExceptionMappable {}

/// Confirm info is incomplete.
@MappableClass()
final class PurchaseInfoIncompleteException extends AppException with PurchaseInfoIncompleteExceptionMappable {}

/// Some info that need to display in the confirm process is invalid.
///
/// Maybe invalid username or uid.
@MappableClass()
final class PurchaseInfoInvalidNoticeException extends AppException with PurchaseInfoInvalidNoticeExceptionMappable {}

/// Failed to do the purchase action.
@MappableClass()
final class PurchaseActionFailedException extends AppException with PurchaseActionFailedExceptionMappable {
  /// Constructor.
  PurchaseActionFailedException({this.reason});

  /// The forum's message of the refusal (not enough credits, bought already…), null when it gave none.
  final String? reason;
}

/// The forum refused the purchase, or showed its message instead of the purchase window: bought already, not enough
/// credits, not logged in… [reason] is the forum's own text, shown as it is.
@MappableClass()
final class PurchaseRefusedException extends AppException with PurchaseRefusedExceptionMappable {
  /// Constructor.
  PurchaseRefusedException(this.reason) : super(message: reason);

  /// The forum's message, plain text.
  final String reason;
}

/// Basic exception class of rate.
@MappableClass()
class RateFailedException extends AppException with RateFailedExceptionMappable {
  /// Constructor.
  RateFailedException(this.reason);

  /// Failed reason string.
  final String reason;
}

/// Result of fetching rate window info.
@MappableClass()
sealed class RateInfoException extends AppException with RateInfoExceptionMappable {
  RateInfoException();
}

/// Html info content not found in response.
/// This is not the "404 NOT FOUND".
@MappableClass()
final class RateInfoNotFound extends AppException with RateInfoNotFoundMappable {
  /// Constructor.
  RateInfoNotFound();
}

/// The html body should contains the rate info is missing
/// in the response.
@MappableClass()
final class RateInfoHtmlBodyNotFound extends AppException with RateInfoHtmlBodyNotFoundMappable {
  /// Constructor.
  RateInfoHtmlBodyNotFound();
}

/// Rate info html body is missing.
@MappableClass()
final class RateInfoDivCNodeNotFound extends AppException with RateInfoDivCNodeNotFoundMappable {
  /// Constructor.
  RateInfoDivCNodeNotFound();
}

/// Rate window info body not found and error text not found.
///
/// This is a fallback exception after [RateInfoWithErrorException].
/// Because we encountered an error and no error text found.
@MappableClass()
final class RateInfoInvalidDivCNode extends AppException with RateInfoInvalidDivCNodeMappable {
  /// Constructor.
  RateInfoInvalidDivCNode();
}

/// Rate failed but luckily we found the error text in response.
@MappableClass()
final class RateInfoWithErrorException extends AppException with RateInfoWithErrorExceptionMappable {
  /// Constructor.
  RateInfoWithErrorException(String message) : super(message: message);
}

/// Need to login when trying to fetch profile page.
///
/// Used in profile feature.
@MappableClass()
final class ProfileNeedLoginException extends AppException with ProfileNeedLoginExceptionMappable {
  /// Constructor.
  ProfileNeedLoginException();
}

/// Status field not found in profile response.
@MappableClass()
final class ProfileStatusNotFoundException extends AppException with ProfileStatusNotFoundExceptionMappable {
  /// Constructor.
  ProfileStatusNotFoundException();
}

/// Failed to fetch parameters used in replying to a post.
@MappableClass()
class ReplyToPostFetchParameterFailedException extends AppException
    with ReplyToPostFetchParameterFailedExceptionMappable {
  /// Constructor, [message] is the forum's message shown instead of the reply window, if any.
  ReplyToPostFetchParameterFailedException([String? message]) : super(message: message);
}

/// The reply window (or its form) a reply to a floor is posted with could not be fetched: only that GET went out,
/// the reply was never posted. [noNetwork] when nothing came back (the forum may not have been reached, or the answer
/// timed out), else the HTTP [statusCode] of the answer.
@MappableClass()
final class ReplyWindowFetchFailedException extends AppException with ReplyWindowFetchFailedExceptionMappable {
  /// Constructor.
  ReplyWindowFetchFailedException({required this.noNetwork, this.statusCode, super.message});

  /// The window of [e], the failure of its GET.
  factory ReplyWindowFetchFailedException.of(AppException e) => switch (e) {
    HttpHandshakeFailedException(:final statusCode) || HttpRequestFailedException(:final statusCode) =>
      ReplyWindowFetchFailedException(noNetwork: statusCode == null, statusCode: statusCode, message: e.message),
    _ => ReplyWindowFetchFailedException(noNetwork: false, message: e.message),
  };

  /// Nothing came back.
  final bool noNetwork;

  /// The HTTP status of the answer, null when none came back.
  final int? statusCode;
}

/// Replying here needs the website, nothing was sent: the forum asks for a captcha or a security question
/// ([verification]), or the reply window has fields the app cannot fill (another plugin's, another editor). [url] is
/// the page to reply on.
@MappableClass()
final class ReplyNeedsBrowserException extends AppException with ReplyNeedsBrowserExceptionMappable {
  /// Constructor.
  ReplyNeedsBrowserException({required this.url, required this.verification})
    : super(message: verification ? 'reply needs a captcha or a security question' : 'reply needs the website');

  /// The page to reply on in the browser.
  final String url;

  /// The forum asks for a captcha or a security question.
  final bool verification;
}

/// The forum asks for a captcha or a security question to take the reply ([check], with the ids the answers go with):
/// the reply window or the thread page said so, or the forum refused the reply for it ([wrongAnswer]: an answer was
/// sent and not taken). Nothing was posted; the reply goes again with the answers.
@MappableClass()
final class ReplyNeedsVerificationException extends AppException with ReplyNeedsVerificationExceptionMappable {
  /// Constructor.
  ReplyNeedsVerificationException({required this.check, required this.url, this.wrongAnswer = false})
    : super(message: 'reply needs a captcha or a security question');

  /// What to answer.
  final SecCheck check;

  /// The page to reply on in the browser, for a check the app cannot show.
  final String url;

  /// An answer was sent and the forum did not take it.
  final bool wrongAnswer;
}

/// Reply to a post, but no successful result found in response.
@MappableClass()
class ReplyToPostResultFailedException extends AppException with ReplyToPostResultFailedExceptionMappable {
  /// Constructor, [message] is the reason told by the server if any.
  ReplyToPostResultFailedException([String? message]) : super(message: message);
}

/// Reply to thread, but no successful result found in response.
@MappableClass()
class ReplyToThreadResultFailedException extends AppException with ReplyToThreadResultFailedExceptionMappable {
  /// Constructor, [message] is the reason told by the server if any.
  ReplyToThreadResultFailedException([String? message]) : super(message: message);
}

/// Reply personal message, but failed in response.
@MappableClass()
class ReplyPersonalMessageFailedException extends AppException with ReplyPersonalMessageFailedExceptionMappable {
  /// Constructor.
  ReplyPersonalMessageFailedException(String message) : super(message: message);
}

/// Failed to publish a thread.
///
/// Server returned unexpected status code.
@MappableClass()
final class ThreadPublishFailedException extends AppException with ThreadPublishFailedExceptionMappable {
  /// Constructor.
  ThreadPublishFailedException(this.code, {super.message});

  /// Unexpected http status code.
  final int code;
}

/// Thread published, but the redirect location of published thread page
/// is not found in the response header.
@MappableClass()
final class ThreadPublishLocationNotFoundException extends AppException
    with ThreadPublishLocationNotFoundExceptionMappable {}

/// Why an attachment upload did not happen or was not taken, see [AttachmentUploadFailedException].
enum AttachmentUploadRefusal {
  /// The file is not of a type the forum takes (its extension is not in the form's image types).
  type,

  /// The file is larger than the forum's limit for one upload.
  size,

  /// The forum's upload script answered an error (`DISCUZUPLOAD|uid|error|…` with an error other than 0).
  refused,

  /// The answer was not one of the upload script (a login page, a 提示信息 page), or no upload transport is offered.
  unavailable,
}

/// The forum did not take an attachment upload (`misc.php?mod=swfupload`), or the file was refused before anything
/// was sent, see [reason].
///
/// [code] is the error of the upload script's answer for [AttachmentUploadRefusal.refused] (no permission or a wrong
/// hash, a damaged file, too large, a type the forum does not take, the day's quota…), null otherwise.
@MappableClass()
final class AttachmentUploadFailedException extends AppException with AttachmentUploadFailedExceptionMappable {
  /// Constructor.
  AttachmentUploadFailedException(this.reason, {this.code});

  /// Why.
  final AttachmentUploadRefusal reason;

  /// The upload script's error code, null without one.
  final int? code;
}

/// User not found when trying to operate on that user's notification.
@MappableClass()
final class NotificationUserNotFound extends AppException with NotificationUserNotFoundMappable {}

/// Notification not found in bloc.
@MappableClass()
final class NotificationNotFound extends AppException with NotificationNotFoundMappable {}

/// Cookie not found in storage when doing auto checkin for user [userInfo].
///
/// Means a checkin failure.
@MappableClass()
final class AutoCheckinCookieNotFound extends AppException with AutoCheckinCookieNotFoundMappable {
  /// Constructor.
  AutoCheckinCookieNotFound(this.userInfo);

  /// Whos cookie not found.
  final UserLoginInfo userInfo;
}

/// Invalid response in an image upload action.
///
/// The response data can not be parsed as known data.
@MappableClass()
final class ImageUploadInvalidResponse extends AppException with ImageUploadInvalidResponseMappable {}

/// Failed to upload image.
///
/// Unlike [ImageUploadInvalidResponse], the response data is successfully
/// parsed to known format, but the message carried indicates an error.
@MappableClass()
final class ImageUploadFailed extends AppException with ImageUploadFailedMappable {
  /// Constructor.
  ImageUploadFailed(String message) : super(message: message);
}

/// Failed to parse packet detail table
@MappableClass()
final class PacketDetailParseFailed extends AppException with PacketDetailParseFailedMappable {
  /// Constructor.
  PacketDetailParseFailed(this.tid, String message) : super(message: message);

  /// Thread id.
  final int tid;
}

/// Server responded an error, likely the client side sent an invalid request.
@MappableClass()
final class ServerRespFailure extends AppException with ServerRespFailureMappable {
  /// Constructor.
  ServerRespFailure({required this.status, required super.message});

  /// Non zero status code.
  final int? status;
}

/// Failed to do the switch user group action.
@MappableClass()
final class SwitchUserGroupFailed extends AppException with SwitchUserGroupFailedMappable {
  /// Constructor.
  SwitchUserGroupFailed(String message, {this.reason}) : super(message: message);

  /// What to tell the user, as the forum wrote it (its message, the login prompt) or the app's own account notice;
  /// null for a failure the forum did not explain.
  final String? reason;
}

/// Failed to find the avatar url.
@MappableClass()
final class EditAvatarUrlNotFound extends AppException with EditAvatarUrlNotFoundMappable {
  /// Constructor.
  EditAvatarUrlNotFound() : super(message: 'avatar url not found');
}

/// The forum did not take the avatar uploaded with its avatar editor.
@MappableClass()
final class EditAvatarUploadFailed extends AppException with EditAvatarUploadFailedMappable {
  /// Constructor.
  EditAvatarUploadFailed(this.answer) : super(message: 'avatar upload failed: $answer');

  /// What the forum answered, the name of an `AvatarUploadAnswer`.
  final String answer;
}

/// Failed to find the user profile form in edit page.
@MappableClass()
final class EditUserProfileFormNotFound extends AppException with EditUserProfileFormNotFoundMappable {
  /// Constructor.
  EditUserProfileFormNotFound({this.reason}) : super(message: 'user profile not found');

  /// The forum's message shown instead of the form (the login prompt, a locked account…) or the app's own account
  /// notice; null when there is none.
  final String? reason;
}

/// Failed to upload user profile data to server.
@MappableClass()
final class EditUserProfileUploadFailed extends AppException with EditUserProfileUploadFailedMappable {
  /// Constructor.
  EditUserProfileUploadFailed({this.reason}) : super();

  /// What the forum said: its message, or the field it refused (a required field left empty, a value not among
  /// its choices); null when it said nothing the app can tell.
  final String? reason;
}

/// A request that is not GET/HEAD (typically a form POST) was answered with the antitheft challenge page.
///
/// The interceptor never replays such a request: the challenge may be the final page of the redirect after the form
/// was accepted, and copying the request would submit the form again. Callers get this error instead of the challenge
/// html and decide themselves whether to retry.
@MappableClass()
final class AntitheftChallengedRequestException extends AppException with AntitheftChallengedRequestExceptionMappable {
  /// Constructor.
  AntitheftChallengedRequestException(this.method, this.url)
    : super(message: 'antitheft challenge received for $method $url, request not replayed');

  /// HTTP method of the challenged request.
  final String method;

  /// Url of the challenged request.
  final String url;
}

/// The pokemon plugin JSON API answered an error envelope (`success: false`).
///
/// [message] carries the human-readable `error` field, [code] the optional numeric `code` field (e.g. 401 when a login
/// is required, 400 for a rejected action).
@MappableClass()
final class PokemonApiException extends AppException with PokemonApiExceptionMappable {
  /// Constructor.
  PokemonApiException(String message, {this.code}) : super(message: message);

  /// Optional error code from the plugin API.
  final int? code;
}
