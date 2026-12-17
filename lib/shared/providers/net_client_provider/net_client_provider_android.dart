import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:fpdart/fpdart.dart';
import 'package:http/http.dart' as http;
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/response_size_limit.dart';

/// Internal Dio metadata; never transmitted in an HTTP header or form body.
const singleAttemptHttpRequestKey = 'tsdm_single_attempt';

/// Internal Dio metadata: a POST of the Kotlin client of Android that answers a redirect as it is, set by
/// `PlainTransportGuard` on the hops of a request whose redirects it follows itself (each hop signed for its own url,
/// `RequestSignTransport`). A GET says so with [RequestOptions.followRedirects].
const kotlinNoRedirectKey = 'tsdm_kotlin_no_redirect';

/// The host of a request was not reached at all: no network, the name not resolved, the connection refused or timed out
/// while connecting (`KT_HTTP_UNREACHABLE` of the Android channel, see `HttpClient.errorCode` in `HttpClient.kt`).
///
/// Its own type, not a [SocketException]: a socket failing after the connection was made (reset, closed while
/// reading) means the forum was reached, and must not count as no network.
final class HostUnreachableException implements IOException {
  /// Constructor.
  const HostUnreachableException(this.message);

  /// What the platform said.
  final String message;

  @override
  String toString() => 'HostUnreachableException: $message';
}

/// The host was reached but the answer did not come in time: OkHttp's read or write timeout ("timeout", "Read timed
/// out", "SSL handshake timed out"), reported by the Android channel as `KT_HTTP_ERROR` with that message.
///
/// A connect that timed out is a [HostUnreachableException] instead (`KT_HTTP_UNREACHABLE`).
final class RequestTimedOutException implements IOException {
  /// Constructor.
  const RequestTimedOutException(this.message);

  /// What the platform said.
  final String message;

  @override
  String toString() => 'RequestTimedOutException: $message';
}

/// The connection to the host failed after it was made, without an answer: reset, closed, a failed TLS handshake
/// (`KT_HTTP_ERROR` of the Android channel, other than a timeout).
final class RequestDroppedException implements IOException {
  /// Constructor.
  const RequestDroppedException(this.message);

  /// What the platform said.
  final String message;

  @override
  String toString() => 'RequestDroppedException: $message';
}

/// The method channel for [KotlinHttpClient].
abstract class _AndroidHttpMethodChannel {
  static const _httpChannel = MethodChannel('kzs.th000.tsdm_client/httpChannel');

  /// Error code of a request whose host was not reached at all (no network, name not resolved, connection refused or timed
  /// out while connecting), see `HttpClient.errorCode` in `HttpClient.kt`.
  static const _unreachable = 'KT_HTTP_UNREACHABLE';

  /// Error code of every other failed request (see `HttpClient.errorCode` in `HttpClient.kt`): its details carry the
  /// message of the exception, "timeout" or "Read timed out" for a read or write timeout.
  static const _error = 'KT_HTTP_ERROR';

  /// Error code of a GET whose body was larger than the `maxBytes` it was sent with: given up, not read whole.
  static const _tooLarge = 'KT_HTTP_TOO_LARGE';

  static final _timeoutRe = RegExp(r'\btime(d)? ?out\b', caseSensitive: false);

  /// [e] as the failure the caller sees: [HostUnreachableException] when the host was not reached at all
  /// ([_unreachable]), so a post that never left is told apart from one that may have reached the forum (a reply
  /// failed after the connect may be stored); [RequestTimedOutException] when the answer did not come in time (still
  /// a request that may have reached the forum), [RequestDroppedException] for any other failure of the channel; null
  /// for an unknown code, a failed request without status.
  static IOException? _failureOf(PlatformException e) {
    if (e.code == _unreachable) {
      return HostUnreachableException('${e.details ?? e.message ?? 'host unreachable'}');
    }
    final details = '${e.details ?? ''}';
    if (e.code == _error) {
      return _timeoutRe.hasMatch(details) ? RequestTimedOutException(details) : RequestDroppedException(details);
    }
    return null;
  }

  static const _methodGet = 'get';
  static const _methodPost = 'postForm';
  static const _methodPostMultipart = 'postMultipart';
  static const _methodPostJson = 'postJson';

  /// Called from Kotlin while a GET that carried a `progressId` downloads: `id`, `received` and `total` (-1 when the
  /// server did not tell the size).
  static const _methodProgress = 'progress';

  /// Who is told the progress of the GETs downloading now, by the id sent with them.
  static final _progressListeners = <int, ProgressCallback>{};

  static int _nextProgressId = 0;

  static bool _progressHandlerSet = false;

  /// Take the progress Kotlin reports ([_methodProgress]) from now on.
  static void _ensureProgressHandler() {
    if (_progressHandlerSet) {
      return;
    }
    _progressHandlerSet = true;
    _httpChannel.setMethodCallHandler((call) async => _handleProgressCall(call));
  }

  /// Hand a progress report of Kotlin ([call]) to the listener of its request; a report of a request already done is
  /// dropped.
  static void _handleProgressCall(MethodCall call) {
    if (call.method != _methodProgress || call.arguments is! Map<Object?, Object?>) {
      return;
    }
    final args = call.arguments as Map<Object?, Object?>;
    final id = args['id'];
    final received = args['received'];
    final total = args['total'];
    if (id is! int || received is! int) {
      return;
    }
    _progressListeners[id]?.call(received, total is int ? total : -1);
  }

  /// Make a GET request.
  ///
  /// [onProgress] is told how much of the body arrived while it downloads (an image showing its progress); Kotlin then
  /// reads the body in pieces.
  static Future<_KotlinHttpResponse?> _get({
    required String url,
    required Map<String, String> headers,
    bool singleAttempt = false,
    bool followRedirects = true,
    ProgressCallback? onProgress,
    int? maxBytes,
  }) async {
    int? progressId;
    if (onProgress != null) {
      _ensureProgressHandler();
      progressId = _nextProgressId++;
      _progressListeners[progressId] = onProgress;
    }
    try {
      final resp = await _httpChannel.invokeMethod<Map<Object?, Object?>>(_methodGet, {
        'url': url,
        'headers': headers,
        'singleAttempt': singleAttempt,
        // A redirect answered as it is (a read followed hop by hop); still sent again on a new connection when a kept
        // one turned out closed, unlike a single attempt.
        if (!followRedirects) 'followRedirects': false,
        'progressId': ?progressId,
        // Kotlin stops reading the body past it (KT_HTTP_TOO_LARGE).
        'maxBytes': ?maxBytes,
      });
      if (resp == null) {
        return null;
      }
      return _KotlinHttpResponse._fromRawResp(resp);
    } on PlatformException catch (e, st) {
      if (e.code == _tooLarge && maxBytes != null) {
        throw ResponseTooLargeException(maxBytes);
      }
      talker.handle(e, st, '[KtHttp] GET failed on $url');
      if (_failureOf(e) case final failure?) {
        // Its own exception, as dio's connection error and connection timeout are on the other platforms, so a thread
        // page can be read from its offline copy (see mapException), and a timeout as dio's receive timeout; still a
        // failed request without status for every other caller.
        throw failure;
      }
      return null;
    } finally {
      if (progressId != null) {
        _progressListeners.remove(progressId);
      }
    }
  }

  /// Post form data.
  static Future<_KotlinHttpResponse?> _postForm({
    required String url,
    required Map<String, String> headers,
    required Map<String, String> body,
    bool singleAttempt = false,
    bool followRedirects = true,
  }) async {
    try {
      final resp = await _httpChannel.invokeMethod<Map<Object?, Object?>>(_methodPost, {
        'url': url,
        'headers': headers,
        'body': body,
        'singleAttempt': singleAttempt,
        // A redirect answered as it is, for the caller to follow hop by hop (`PlainTransportGuard`); a single attempt
        // follows none either way.
        if (!followRedirects) 'followRedirects': false,
      });
      if (resp == null) {
        return null;
      }
      return _KotlinHttpResponse._fromRawResp(resp);
    } on PlatformException catch (e, st) {
      talker.handle(e, st, '[KtHttp] POST form failed on $url');
      if (_failureOf(e) case final failure?) {
        throw failure;
      }
      return null;
    }
  }

  /// Post multipart data: strings, and the maps of file parts (`MultipartFilePart.toChannelMap`).
  static Future<_KotlinHttpResponse?> _postMultipart({
    required String url,
    required Map<String, String> headers,
    required Map<String, Object?> body,
    bool singleAttempt = false,
    bool followRedirects = true,
  }) async {
    try {
      final resp = await _httpChannel.invokeMethod<Map<Object?, Object?>>(_methodPostMultipart, {
        'url': url,
        'headers': headers,
        'body': body,
        'singleAttempt': singleAttempt,
        if (!followRedirects) 'followRedirects': false,
      });
      if (resp == null) {
        return null;
      }
      return _KotlinHttpResponse._fromRawResp(resp);
    } on PlatformException catch (e, st) {
      talker.handle(e, st, '[KtHttp] POST multipart failed on $url');
      if (_failureOf(e) case final failure?) {
        throw failure;
      }
      return null;
    }
  }

  /// Post a raw JSON body.
  static Future<_KotlinHttpResponse?> _postJson({
    required String url,
    required Map<String, String> headers,
    required String body,
    required bool singleAttempt,
    bool followRedirects = true,
  }) async {
    try {
      final resp = await _httpChannel.invokeMethod<Map<Object?, Object?>>(_methodPostJson, {
        'url': url,
        'headers': headers,
        'body': body,
        'singleAttempt': singleAttempt,
        if (!followRedirects) 'followRedirects': false,
      });
      if (resp == null) {
        return null;
      }
      return _KotlinHttpResponse._fromRawResp(resp);
    } on PlatformException catch (e, st) {
      talker.handle(e, st, '[KtHttp] POST json failed on $url');
      if (_failureOf(e) case final failure?) {
        throw failure;
      }
      return null;
    }
  }
}

/// The http response.
///
/// Note that the response is not derived from `Response` or `BaseResponse` from `dart:http` package,
/// because we want to keep the header with multiple values as `Map<String, List<String>>` instead of
/// `Map<String, String>`.
final class _KotlinHttpResponse {
  const _KotlinHttpResponse._({
    required this.statusCode,
    required this.headers,
    required this.body,
    required this.isRedirect,
  });

  factory _KotlinHttpResponse._fromRawResp(Map<Object?, Object?> resp) => _KotlinHttpResponse._(
    statusCode: resp['statusCode']! as int,
    // headers: Map.castFrom(resp['headers']! as Map<Object?, Object?>),
    headers: _collectHeaders(resp['headers']! as Map<Object?, Object?>),
    body: resp['body']! as Uint8List,
    isRedirect: resp['isRedirect']! as bool,
  );

  final int statusCode;
  final Map<String, List<String>> headers;
  final Uint8List body;
  final bool isRedirect;

  static Map<String, List<String>> _collectHeaders(Map<Object?, Object?> headers) {
    final ret = <String, List<String>>{};
    for (final entry in headers.entries) {
      ret[entry.key! as String] = (entry.value! as List<Object?>).whereType<String>().toList();
    }

    return ret;
  }
}

/// The Http client implemented with Kotlin and OkHttp.
///
/// This http client is only available on Android platform, to solve the following issues:
///
/// 1. `dart:http` can not perform requests when app goes to background. It has been reported to the GitHub issue
///   tracker but no fix or workaround available.
/// 2. `dart:http` is slow on Android, compared to Kotlin ones and `cronet_http` package.
/// 3. The `cronet_http` package is not configurable and has issue on proxy detection.
///
/// Use kotlin native http client to overcome these issues.
///
/// Note that this class is not derived form `dart:http:BaseClient`, unlike `cronet_http`, because we want to keep
/// multiple header structure as `Map<String, List<String>>` instead of `Map<String, String>`.
final class KotlinHttpClient {
  /// Constructor; [android] overrides the platform check (tests driving the method channel).
  KotlinHttpClient({@visibleForTesting bool? android}) : _android = android ?? Platform.isAndroid;

  final bool _android;

  Future<_KotlinHttpResponse> _get(
    Uri url, {
    Map<String, String>? headers,
    bool singleAttempt = false,
    bool followRedirects = true,
    ProgressCallback? onProgress,
    int? maxBytes,
  }) async {
    if (!_android) {
      throw http.ClientException('Only available on Android');
    }
    final rawResp = await _AndroidHttpMethodChannel._get(
      url: url.toString(),
      headers: headers ?? {},
      singleAttempt: singleAttempt,
      followRedirects: followRedirects,
      onProgress: onProgress,
      maxBytes: maxBytes,
    );
    if (rawResp == null) {
      throw http.ClientException('null raw response');
    }
    return rawResp;
  }

  Future<_KotlinHttpResponse> _post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    bool singleAttempt = false,
    bool followRedirects = true,
  }) async {
    if (!_android) {
      throw http.ClientException('Only available on Android');
    }

    if (body == null) {
      throw http.ClientException('post body is null');
    }

    final contentType = headers?[HttpHeaders.contentTypeHeader]?.split(';').firstOrNull ?? '';
    if (singleAttempt &&
        contentType != 'application/x-www-form-urlencoded' &&
        contentType != 'application/json' &&
        contentType != 'multipart/form-data') {
      throw UnsupportedError('Single-attempt requests require a URL-encoded form, a JSON body or a multipart form');
    }

    final rawResp = switch (contentType) {
      'application/x-www-form-urlencoded' => await _AndroidHttpMethodChannel._postForm(
        url: url.toString(),
        headers: headers ?? {},
        body: body as Map<String, String>,
        singleAttempt: singleAttempt,
        followRedirects: followRedirects,
      ),
      'multipart/form-data' => await _AndroidHttpMethodChannel._postMultipart(
        url: url.toString(),
        headers: headers ?? {},
        body: body as Map<String, Object?>,
        singleAttempt: singleAttempt,
        followRedirects: followRedirects,
      ),
      'application/json' => await _AndroidHttpMethodChannel._postJson(
        url: url.toString(),
        headers: headers ?? {},
        body: body as String,
        singleAttempt: singleAttempt,
        followRedirects: followRedirects,
      ),
      final v => throw UnsupportedError('unsupported content type: $v'),
    };
    if (rawResp == null) {
      throw http.ClientException('null raw response');
    }
    return rawResp;
  }
}

/// The adaptor for [KotlinHttpClient] to run together with `dio`.
class KotlinHttpClientAdapter implements HttpClientAdapter {
  /// Constructor.
  const KotlinHttpClientAdapter(this._client);

  final KotlinHttpClient _client;

  @override
  void close({bool force = false}) {
    // Do nothing.
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    // Remove accept encoding header to let kotlin side handle it.
    final resp = await switch (options.method) {
      'GET' => _client._get(
        options.uri,
        headers: Map.from(options.headers.filter((v) => v is String))
          ..removeWhere((k, v) => k.toLowerCase() == HttpHeaders.acceptEncodingHeader),
        singleAttempt: options.extra[singleAttemptHttpRequestKey] == true,
        followRedirects: options.followRedirects,
        // The body arrives here at once, dio would only tell its progress at the end: Kotlin tells it while it loads.
        onProgress: options.onReceiveProgress,
        maxBytes: responseMaxBytesOf(options),
      ),
      'POST' => _client._post(
        options.uri,
        headers: Map.from(options.headers.filter((v) => v is String))
          ..removeWhere((k, v) => k.toLowerCase() == HttpHeaders.acceptEncodingHeader),
        body: options.data,
        singleAttempt: options.extra[singleAttemptHttpRequestKey] == true,
        // Only what `PlainTransportGuard` asks while it follows the redirects of a request hop by hop: a POST that
        // says so itself was followed in Kotlin whatever it said, and still is.
        followRedirects: options.extra[kotlinNoRedirectKey] != true,
      ),
      final v => throw UnsupportedError('unsupported http method $v'),
    };

    return ResponseBody.fromBytes(
      resp.body,
      resp.statusCode,
      isRedirect: resp.isRedirect,
      headers: Map.castFrom(resp.headers),
    );
  }
}
