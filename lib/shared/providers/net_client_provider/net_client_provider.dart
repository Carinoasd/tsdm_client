import 'dart:async';
import 'dart:convert';
import 'dart:io' if (dart.libaray.js) 'package:web/web.dart';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:dio_brotli_transformer/dio_brotli_transformer.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:fpdart/fpdart.dart';
import 'package:tsdm_client/constants/constants.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/map.dart';
import 'package:tsdm_client/extensions/uri.dart';
import 'package:tsdm_client/features/login_device/login_device_identity.dart';
import 'package:tsdm_client/features/points/stream.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/antitheft_interceptor.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/client_marker.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider_android.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/request_sign.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/response_size_limit.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/site_check.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/platform.dart';
import 'package:universal_html/parsing.dart';

/// Map exception to [AppException].
AppException mapException(Object error, StackTrace st) {
  // Exceptions raised on purpose inside a tryCatch body already carry the right type.
  if (error is AppException) {
    return error;
  }
  // Interceptors reject with an app exception wrapped in a DioException.
  if (error case DioException(error: final AppException inner)) {
    return inner;
  }
  if (error case DioException(:final response)) {
    return HttpHandshakeFailedException(
      error.message ?? error.error?.toString() ?? error.type.name,
      statusCode: response?.statusCode,
      headers: response?.headers,
      // Dio reports a failed connect as a connection error or timeout; the Android channel as its own exception. A
      // socket failing after the connect (reset, closed) is no such failure: the forum was reached.
      connectionFailed:
          response == null &&
          (error.type == DioExceptionType.connectionError ||
              error.type == DioExceptionType.connectionTimeout ||
              error.error is HostUnreachableException),
      // Connected, but the answer did not come in time: a slow forum or network, told apart from a dropped
      // connection.
      timedOut:
          response == null &&
          (error.type == DioExceptionType.sendTimeout ||
              error.type == DioExceptionType.receiveTimeout ||
              error.error is RequestTimedOutException),
      connectionLost:
          response == null &&
          error.error is IOException &&
          error.error is! HostUnreachableException &&
          error.error is! RequestTimedOutException,
    );
  }
  return HttpRequestFailedException(null);
}

/// The header the forum's own `ajaxget`/`ajaxpost` send with an AJAX request.
const _ajaxHeader = 'X-Requested-With';

/// [options] with `X-Requested-With: XMLHttpRequest` when [path] is a request the forum is asked as an AJAX one
/// (`inajax=1` in its query), as the forum's own scripts send it; a header the caller set is kept.
///
/// A forum set to verify its AJAX requests (`ajaxvalidate`) takes a GET without the header for a plain page request
/// and answers the whole page instead of the fragment (a POST is taken as AJAX either way). Set on the request itself
/// rather than by an interceptor: no extra hop on the event loop for every request.
Options? _withAjaxHeader(String path, Options? options) {
  if (Uri.tryParse(path)?.queryParameters['inajax'] != '1') {
    return options;
  }
  final headers = <String, dynamic>{...?options?.headers};
  if (headers.keys.any((k) => k.toLowerCase() == _ajaxHeader.toLowerCase())) {
    return options;
  }
  headers[_ajaxHeader] = 'XMLHttpRequest';
  return (options ?? Options()).copyWith(headers: headers);
}

extension _WithFormExt<T> on Dio {
  AsyncEither<Response<T>> postWithForm(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    bool singleAttempt = false,
    Set<int> acceptStatus = const {},
    Map<String, String> headers = const {},
    Duration? receiveTimeout,
  }) => AsyncEither.tryCatch(
    () async => post(
      path,
      data: data,
      queryParameters: queryParameters,
      options: _withAjaxHeader(
        path,
        Options(
          headers: {HttpHeaders.contentTypeHeader: 'application/x-www-form-urlencoded', ...headers},
          followRedirects: singleAttempt ? false : null,
          extra: singleAttempt ? {singleAttemptHttpRequestKey: true} : null,
          receiveTimeout: receiveTimeout,
          // An error status the caller reads the body of (the app API's 409 and 413 of `sync`) is a response, not an
          // exception; the others stay exceptions as by default.
          validateStatus: acceptStatus.isEmpty
              ? null
              : (code) => code != null && ((code >= 200 && code < 300) || acceptStatus.contains(code)),
        ),
      ),
    ),
    mapException,
  );
}

/// Http client acts on web request.
///
/// Also a wrapper of [Dio] instance.
///
/// Instance should be unique when making requests.
final class NetClientProvider with LoggerMixin {
  /// Constructor.
  NetClientProvider._(Dio dio, [this._session]) : _client = dio;

  /// Build a [NetClientProvider] instance.
  ///
  /// ## Parameters
  ///
  /// * [userLoginInfo] is the account this client acts for, the current account by default. The client is bound to
  ///   that account: once another account becomes current, pending requests of this client are dropped and their
  ///   cookies are neither read nor saved, see [_IdentityGuard] and [_IdentityScopedStorage]. Each request is also
  ///   bound to the session of that account the cookie provider holds when it is sent (`CookieProvider.generation`):
  ///   once another session of the account is loaded (a login with the password), the requests in flight are dropped
  ///   the same way and the next ones send the new session ([_SessionCookies]).
  /// * Set [forceDesktop] to false when desire server response with a mobile
  ///   layout page.
  factory NetClientProvider.build({Dio? dio, UserLoginInfo? userLoginInfo, bool forceDesktop = true}) {
    final d = dio ?? getIt.get<SettingsRepository>().buildDefaultDio();
    _SessionCookies? session;
    if (!isWeb) {
      talker.debug('build client with cookie');
      final cookie = getIt.get<CookieProvider>();
      session = _SessionCookies(d, cookie, userLoginInfo?.uid ?? cookie.userLoginInfo.uid)..refresh();
      if (forceDesktop) {
        d.interceptors.add(_ForceDesktopLayoutInterceptor());
      }

      d.interceptors.add(_ErrorHandler(d));
      d.interceptors.add(_PointsChangesChecker());
      d.interceptors.add(_GzipEncodingChecker());
      d.interceptors.add(AntitheftInterceptor(d));
      d
        ..httpClientAdapter = PlainTransportGuard(d.httpClientAdapter)
        // decode br content-type.
        ..transformer = DioBrotliTransformer();
    }

    return NetClientProvider._(d, session);
  }

  /// Build a [NetClientProvider] instance that does NOT load cookie.
  ///
  /// ## Parameters
  ///
  /// * [cookie] is an optional parameters used to inject cookie. Sometimes
  ///   some actions are required to apply on [cookie] at a specified time.
  /// * Set [forceDesktop] to false when desire server response with a mobile
  ///   layout page.
  factory NetClientProvider.buildNoCookie({Dio? dio, bool forceDesktop = true, CookieProvider? cookie}) {
    talker.debug('build client without stored cookie');
    final d = dio ?? getIt.get<SettingsRepository>().buildDefaultDio();
    d.interceptors.add(_ErrorHandler(d));
    final cookieJar = PersistCookieJar(
      ignoreExpires: true,
      storage: cookie ?? getIt.get<CookieProvider>(instanceName: ServiceKeys.empty),
    );
    d.interceptors.add(_DropServerFlagCookies());
    d.interceptors.add(CookieManager(cookieJar));
    if (forceDesktop) {
      d.interceptors.add(_ForceDesktopLayoutInterceptor());
    }
    d.interceptors.add(AntitheftInterceptor(d));
    d
      ..httpClientAdapter = PlainTransportGuard(d.httpClientAdapter)
      // decode br content-type.
      ..transformer = DioBrotliTransformer();
    return NetClientProvider._(d);
  }

  final Dio _client;

  /// The cookie interceptors of a client of the global cookie ([NetClientProvider.build]), null otherwise.
  final _SessionCookies? _session;

  /// The client a request is sent with now, its cookie interceptors those of the session in use
  /// ([_SessionCookies.refresh]). Read when the request is sent.
  Dio get _dio {
    _session?.refresh();
    return _client;
  }

  /// Make a GET request to [path].
  ///
  /// [options] apply to this request only, e.g. a `validateStatus` that keeps the body of an error answer. An AJAX
  /// request (`inajax=1`) carries `X-Requested-With: XMLHttpRequest` as the forum's own scripts send it, unless
  /// [options] sets the header.
  ///
  /// [singleAttempt] marks a GET that writes (the forum's AJAX menus: a debate vote): no transport retry and no
  /// redirect follow up, as [postForm] does for a form, so it is never sent twice.
  AsyncEither<Response<dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
    bool singleAttempt = false,
  }) => AsyncEither.tryCatch(
    () async => _dio.get<dynamic>(
      path,
      queryParameters: queryParameters,
      options: _withAjaxHeader(
        path,
        singleAttempt
            ? (options ?? Options()).copyWith(
                followRedirects: false,
                extra: {...?options?.extra, singleAttemptHttpRequestKey: true},
              )
            : options,
      ),
    ),
    mapException,
  );

  /// Make a GET request to the given [uri].
  AsyncEither<Response<dynamic>> getUri(Uri uri) =>
      AsyncEither.tryCatch(() async => _dio.getUri<dynamic>(uri), mapException);

  /// Make a GET request to [path], with options set to image types.
  ///
  /// [headers] are added to the request (the `Referer` the forum's captcha asks for).
  ///
  /// [onReceiveProgress] is told the bytes received so far and the size of the answer (-1 when unknown) while it
  /// downloads, for the progress of an image being loaded.
  ///
  /// With [followRedirects] false a redirect is not followed: its answer (a 3xx status, the `Location` header) is the
  /// result, for the caller to decide where to go with which client. The Kotlin client of Android reads
  /// [Options.followRedirects] too; the request is still a read, sent again on a new connection when a kept one turned
  /// out closed (not a single attempt, [singleAttemptHttpRequestKey]).
  ///
  /// [maxBytes]: the most bytes the image may have; a larger one fails with [ResponseTooLargeException], not read
  /// whole ([responseMaxBytesKey]).
  AsyncEither<Response<dynamic>> getImage(
    String path, {
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    ProgressCallback? onReceiveProgress,
    bool followRedirects = true,
    int? maxBytes,
  }) => AsyncEither.tryCatch(() async {
    final resp = await _dio.get<dynamic>(
      path,
      queryParameters: queryParameters,
      onReceiveProgress: onReceiveProgress,
      options: Options(
        responseType: ResponseType.bytes,
        headers: {
          HttpHeaders.acceptHeader: 'image/avif,image/webp,*/*;q=0.8',
          HttpHeaders.acceptEncodingHeader: 'gzip, deflate, br',
          ...?headers,
        },
        followRedirects: followRedirects,
        validateStatus: followRedirects ? null : (status) => status != null && status < HttpStatus.badRequest,
        extra: {responseMaxBytesKey: ?maxBytes},
      ),
    );

    final status = resp.statusCode;
    if (!followRedirects && status != null && status >= 300 && status < 400) {
      return resp;
    }
    if (status != HttpStatus.ok) {
      throw HttpRequestFailedException(status);
    }
    // A body the transformer made larger than it arrived (brotli): not kept either.
    if (maxBytes != null && resp.data is Uint8List && (resp.data as Uint8List).length > maxBytes) {
      throw ResponseTooLargeException(maxBytes);
    }
    _ensureImageBody(resp);
    return resp;
  }, mapException);

  /// Get a image from the given [uri].
  AsyncEither<Response<dynamic>> getImageFromUri(Uri uri) => AsyncEither.tryCatch(() async {
    final resp = await _dio.getUri<dynamic>(
      uri,
      options: Options(
        responseType: ResponseType.bytes,
        headers: {
          HttpHeaders.acceptHeader: 'image/avif,image/webp,*/*;q=0.8',
          HttpHeaders.acceptEncodingHeader: 'gzip, deflate, br',
        },
      ),
    );

    if (resp.statusCode != HttpStatus.ok) {
      throw HttpRequestFailedException(resp.statusCode);
    }
    _ensureImageBody(resp);
    return resp;
  }, mapException);

  /// Post [data] to [path] with [queryParameters].
  ///
  /// When post a form data, use [postForm] instead.
  AsyncEither<Response<dynamic>> post(String path, {Object? data, Map<String, dynamic>? queryParameters}) =>
      AsyncEither.tryCatch(
        () async => _dio.post<dynamic>(path, data: data, queryParameters: queryParameters),
        mapException,
      );

  /// Post a form [data] to url [path] with [queryParameters].
  ///
  /// Automatically set `Content-Type` to `application/x-www-form-urlencoded`.
  /// [singleAttempt] prevents transport retries and redirects for non-idempotent
  /// transactions. Its caller must reconcile an ambiguous result through GET.
  ///
  /// The form is sent with [tsdmAppJsonWriteQuery] ([withTsdmAppJsonWrite]): the forum's app API (plugin 2.6.0)
  /// then answers the result as JSON ([tsdmAppWriteResultOf]) instead of the forum's AJAX fragment, message page or
  /// redirect, which an older plugin (or none) answers as before; the forum handles the form the same either way. A
  /// form the plugin leaves alone (the login, the plugin's own API) or whose answer is another plugin's JSON (the
  /// red packet, the `@` search) is posted as it is with [tsdmAppJson] false. The readers of every form posted with
  /// the parameter take the JSON result first. [headers] are added to the request's.
  ///
  /// [receiveTimeout] replaces the client's for a form whose answer comes only once the server is done with a slow
  /// job. The Android client does not take it: its timeouts are chosen there by the url (`HttpClient.kt`).
  AsyncEither<Response<dynamic>> postForm(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    bool singleAttempt = false,
    bool tsdmAppJson = true,
    Set<int> acceptStatus = const {},
    Map<String, String> headers = const {},
    Duration? receiveTimeout,
  }) => AsyncEither(
    () => _dio
        .postWithForm(
          tsdmAppJson ? withTsdmAppJsonWrite(path) : path,
          data: data,
          queryParameters: queryParameters,
          singleAttempt: singleAttempt,
          acceptStatus: acceptStatus,
          headers: headers,
          receiveTimeout: receiveTimeout,
        )
        .run(),
  );

  /// Post [data] as JSON (`Content-Type: application/json`) to [path].
  ///
  /// The response body is returned as a plain string and every status code is accepted so the caller can read the
  /// plugin's JSON envelope (including its error body) itself. [headers] are added to this request's headers.
  ///
  /// [singleAttempt] marks a write the server may already have carried out: no transport retry and no redirect follow
  /// up, so it is never sent twice (see `postWithForm` for the same idea on form posts).
  AsyncEither<Response<dynamic>> postJson(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    bool singleAttempt = false,
  }) => AsyncEither.tryCatch(
    () async {
      final resp = await _dio.post<dynamic>(
        path,
        data: data,
        queryParameters: queryParameters,
        options: Options(
          headers: {HttpHeaders.contentTypeHeader: Headers.jsonContentType, ...?headers},
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
          followRedirects: singleAttempt ? false : null,
          extra: singleAttempt ? {singleAttemptHttpRequestKey: true} : null,
        ),
      );
      final status = resp.statusCode ?? 0;
      if (status < HttpStatus.ok || status >= HttpStatus.multipleChoices) {
        // Every status is accepted above so the caller can read the plugin's own envelope; log the bad ones anyway, or a
        // call the server keeps rejecting leaves no trace in an exported log.
        warning('${resp.requestOptions.method} ${resp.requestOptions.uri} answered $status');
      }
      return resp;
    },
    mapException,
  );

  /// Post a form [data] to url [path] in `Content-Type` multipart/form-data.
  ///
  /// Automatically set `Content-Type` to `multipart/form-data`. Sent with [tsdmAppJsonWriteQuery] as [postForm]
  /// sends a form, unless [tsdmAppJson] is false.
  AsyncEither<Response<dynamic>> postMultipartForm(
    String path, {
    required Map<String, String> data,
    Map<String, String>? header,
    bool tsdmAppJson = true,
  }) => AsyncEither.tryCatch(
    () async => _dio.post<dynamic>(
      tsdmAppJson ? withTsdmAppJsonWrite(path) : path,
      options: _withAjaxHeader(
        path,
        Options(
          headers: <String, String>{
            HttpHeaders.contentTypeHeader: Headers.multipartFormDataContentType,
          }.copyWith(header ?? {}),
          validateStatus: (code) {
            if (code == 301 || code == 200) {
              return true;
            }
            return false;
          },
        ),
      ),
      // Use plain map for kotlin native http client.
      data: isAndroid ? data : FormData.fromMap(data),
    ),
    mapException,
  );

  /// Post the form [data] together with the [files] to url [path] as `multipart/form-data`: each file is a part named
  /// by its key, sent as [MultipartFilePart.filename] with its content type.
  ///
  /// Sent as the website sends a file upload, without [tsdmAppJsonWriteQuery]: the forum's upload script
  /// (`misc.php?mod=swfupload`) answers its own plain text, which the forum's app API leaves alone. Never sent twice
  /// (single attempt, no redirect followed): an upload the server took once must not leave a second copy.
  AsyncEither<Response<dynamic>> postMultipartFiles(
    String path, {
    required Map<String, String> data,
    required Map<String, MultipartFilePart> files,
    Map<String, String>? header,
  }) => AsyncEither.tryCatch(
    () async => _dio.post<dynamic>(
      path,
      options: _withAjaxHeader(
        path,
        Options(
          headers: <String, String>{
            HttpHeaders.contentTypeHeader: Headers.multipartFormDataContentType,
          }.copyWith(header ?? {}),
          validateStatus: (code) => code == 301 || code == 200,
          followRedirects: false,
          extra: {singleAttemptHttpRequestKey: true},
        ),
      ),
      // The kotlin client takes a plain map, a file part as the map `MultipartFilePart.toChannelMap` builds.
      data: isAndroid
          ? <String, Object>{...data, for (final MapEntry(:key, :value) in files.entries) key: value.toChannelMap()}
          : FormData.fromMap({
              ...data,
              for (final MapEntry(:key, :value) in files.entries)
                key: await MultipartFile.fromFile(
                  value.path,
                  filename: value.filename,
                  contentType: DioMediaType.parse(value.contentType),
                ),
            }),
    ),
    mapException,
  );

  /// Download the file from url [path] and save to [savePath]; the answer (its status and headers) is returned.
  AsyncEither<Response<dynamic>> download(
    String path,
    dynamic savePath, {
    ProgressCallback? onReceiveProgress,
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
    bool deleteOnError = true,
    String lengthHeader = Headers.contentLengthHeader,
    Object? data,
    Options? options,
  }) => AsyncEither.tryCatch(
    () async => _dio.download(
      path,
      savePath,
      onReceiveProgress: onReceiveProgress,
      queryParameters: queryParameters,
      cancelToken: cancelToken,
      deleteOnError: deleteOnError,
      lengthHeader: lengthHeader,
      data: data,
      options: options,
    ),
    mapException,
  );
}

/// The account a client was built for and the session of it a request is bound to: the session generation of the
/// shared [CookieProvider] when the request was sent.
final class _Identity {
  const _Identity(this.provider, this.uid, this.generation);

  final CookieProvider provider;
  final int? uid;
  final int generation;

  /// Whether the provider still names that account, whatever session of it it holds.
  bool get sameAccount => provider.userLoginInfo.uid == uid;

  /// Whether the provider still holds that session: neither another account nor another session of the same account
  /// (a login with the password, the switch's check) was loaded since.
  bool get current => sameAccount && provider.generation == generation;
}

/// The cookie interceptors of a client of the global cookie ([_IdentityGuard], [CookieManager] with its jar on
/// [_IdentityScopedStorage]), bound to one session of the client's account ([_Identity]).
///
/// The jar keeps the cookies it read in memory, so a set serves one session. Once the provider holds another session
/// of the account (a login with the password, the switch's check), the next request of the client gets a set of that
/// session with a jar of its own; the requests in flight keep theirs (dio takes the interceptors when a request
/// starts), and their answers are dropped. A client a page or a repository keeps goes on working after a new login of
/// its account, with the new session, as it did after a switch back to its account.
final class _SessionCookies {
  _SessionCookies(this._dio, this._provider, this._uid);

  final Dio _dio;
  final CookieProvider _provider;
  final int? _uid;

  /// The interceptors in place, of the session [_generation].
  List<Interceptor> _installed = const [];
  int? _generation;

  /// Put the interceptors of the session the provider holds now in place: the first ones, or those replacing the
  /// interceptors of a previous session of the same account. A client of another account than the one in use keeps
  /// its interceptors, which drop its requests.
  void refresh() {
    final generation = _provider.generation;
    if (_installed.isNotEmpty && (generation == _generation || _provider.userLoginInfo.uid != _uid)) {
      return;
    }
    final identity = _Identity(_provider, _uid, generation);
    final fresh = <Interceptor>[
      _IdentityGuard(identity),
      _DropServerFlagCookies(),
      CookieManager(PersistCookieJar(ignoreExpires: true, storage: _IdentityScopedStorage(identity))),
    ];
    if (_installed.isEmpty) {
      _dio.interceptors.addAll(fresh);
    } else {
      final at = _dio.interceptors.indexOf(_installed.first);
      for (final (i, interceptor) in fresh.indexed) {
        _dio.interceptors[at + i] = interceptor;
      }
    }
    _installed = fresh;
    _generation = generation;
  }
}

/// Cookie storage of one account's session.
///
/// Reads and writes reach the shared [CookieProvider] only while it still holds the session of that account the jar
/// was made for ([_Identity]). After a switch, a client built for the previous account neither sends its cookies nor
/// saves the cookies of a late answer into the new account; after a new login of the same account, a request of the
/// previous session does not write that session over the new one (any answer may carry a `Set-Cookie`, and the jar
/// writes back every cookie of the host it loaded, the previous auth cookie included).
final class _IdentityScopedStorage with LoggerMixin implements Storage {
  _IdentityScopedStorage(this._identity);

  final _Identity _identity;

  CookieProvider get _provider => _identity.provider;

  bool get _current => _identity.current;

  @override
  Future<void> init(bool persistSession, bool ignoreExpires) => _provider.init(persistSession, ignoreExpires);

  @override
  Future<String?> read(String key) async => _current ? _provider.read(key) : null;

  @override
  Future<void> write(String key, String value) async {
    if (!_current) {
      warning('drop cookie write of a client bound to a previous account or session');
      return;
    }
    await _provider.write(key, value);
  }

  @override
  Future<void> delete(String key) async {
    if (_current) {
      await _provider.delete(key);
    }
  }

  @override
  Future<void> deleteAll(List<String> keys) async {
    if (_current) {
      await _provider.deleteAll(keys);
    }
  }
}

/// Drops requests and answers of a client whose account is no longer the current one, or whose session is no longer
/// the one in use ([_Identity]).
///
/// A request started as account A must not go out as account B (reply, rate, favorite with A's form hash but B's
/// cookies), and an answer for A must not land on B's screen. An answer to the previous session of A after a new
/// login of A says nothing of the new session: its guest page must not mark the new login expired.
final class _IdentityGuard extends Interceptor with LoggerMixin {
  _IdentityGuard(this._identity);

  final _Identity _identity;

  /// Key of the request's extra naming the session ([_Identity]) the request was first sent with.
  ///
  /// A request sent again with the same options (the antitheft interceptor's retry, through the client's dio) carries
  /// the cookie header of its first send: sent again under another set of interceptors (another session of the
  /// account was loaded meanwhile), it would go out with the previous auth cookie before the new one, and its answer
  /// be taken as one to the new session.
  static const _identityKey = 'tsdm_identity';

  bool get _changed => !_identity.current;

  DioException _dropped(RequestOptions options) => DioException(
    requestOptions: options,
    type: DioExceptionType.cancel,
    error: IdentityChangedException(),
    message: 'account changed, request dropped',
  );

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final firstSentAs = options.extra[_identityKey];
    if (_changed || (firstSentAs != null && !identical(firstSentAs, _identity))) {
      warning('drop request of a previous account or session: ${options.method} ${options.uri.path}');
      handler.reject(_dropped(options));
      return;
    }
    options.extra = {...options.extra, _identityKey: _identity};
    handler.next(options);
  }

  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    if (_changed) {
      warning('drop answer for a previous account or session: ${response.requestOptions.uri.path}');
      handler.reject(_dropped(response.requestOptions), true);
      return;
    }
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    if (_changed && err.error is! IdentityChangedException) {
      if (err.response == null && _identity.sameAccount) {
        // No answer (the forum not reached, a timeout): nothing of the previous session to drop, and the failure is
        // the same for the session of the account in use now (a page reads its offline copy on a failed connect).
        handler.next(err);
        return;
      }
      // A failed answer for a previous account or session is no failure of the one in use either.
      warning('drop failed answer for a previous account or session: ${err.requestOptions.uri.path}');
      handler.reject(_dropped(err.requestOptions));
      return;
    }
    handler.next(err);
  }
}

/// The transport of every client, around the platform's ([HttpClientAdapter]): what leaves after every interceptor
/// (the cookie of `CookieManager`, the device id of `_ErrorHandler`, the antitheft resend) is looked at once more, so a
/// request over plain `http` never carries the account.
///
/// * To the forum's host ([baseHost], [baseHostAlt]) it goes over https instead, on the same host, when the forum is
///   served over https ([baseUrl]; a build pointed at a test forum over http keeps http). The host is kept: the cookie
///   was read for it.
/// * To the forum's hosts it goes with what the web view got by passing the browser check of the site in front of the
///   forum, when it passed one ([SiteCheck.apply]): the cookie of the site and the User-Agent it was given to.
/// * To any other host it goes without `Cookie` and without the app's `X-Tsdmapp-*` headers.
/// * A redirect the platform's transport would follow is followed here one hop at a time ([_fetchFollowing]), by the
///   rules of that transport ([_RedirectRules]): a hop to another host, or from https to http, goes without the
///   session headers. The marker of the app's requests (`X-Tsdmapp-Client`) is set for each hop by where it goes
///   ([markTsdmAppClientHop]): it stays between the forum's own hosts, where the session does not. And each hop is
///   signed for its own url ([RequestSignTransport], the transport under this one): the Kotlin client of Android,
///   following a redirect itself, sent the signature of the first url with every hop.
///
/// The entries that fetch with the session (attachments, images, audio) already ask for the canonical https url; this
/// catches whatever still names `http`. The answer is held to the size the request takes, when it says one ([responseMaxBytesKey]). An adapter, not one more interceptor: each interceptor is one more turn of the
/// event loop for every request.
final class PlainTransportGuard implements HttpClientAdapter {
  /// Constructor.
  PlainTransportGuard(this._inner);

  final HttpClientAdapter _inner;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    guard(options);
    // Before the redirects are looked at: with the cookie of the site the request is followed hop by hop.
    SiteCheck.apply(options);
    final rules = _rulesFor(options);
    final body = rules != null
        ? await _fetchFollowing(options, requestStream, cancelFuture, rules)
        : await _inner.fetch(options, requestStream, cancelFuture);
    // Held to the size the request takes (an image), on every platform.
    return limitResponseBody(options, body);
  }

  @override
  void close({bool force = false}) => _inner.close(force: force);

  /// The headers that carry the account or the app's credentials: the cookie, an `Authorization`, the app's
  /// `X-Tsdmapp-*` (the device id, the admin token). The marker of the app's requests is one of these by its name,
  /// so a request to the forum is followed hop by hop here even without a session, and the marker set for each hop.
  static bool _isSessionHeader(String key) {
    final k = key.toLowerCase();
    return k == 'cookie' || k == 'authorization' || k.startsWith('x-tsdmapp-');
  }

  /// The rules the redirects of [options] are followed by here, null when they are not followed here: a request that
  /// follows none, one without a session header (the platform's transport follows its redirects, nothing to keep
  /// from another host), a transport that is neither dart:io's nor the Kotlin client (a test's).
  ///
  /// The Kotlin client never followed the redirect of a single attempt, whatever the request said: neither is it
  /// followed here.
  _RedirectRules? _rulesFor(RequestOptions options) {
    if (!options.followRedirects || !options.headers.keys.any(_isSessionHeader)) {
      return null;
    }
    final inner = _inner;
    return switch (inner is RequestSignTransport ? inner.inner : inner) {
      IOHttpClientAdapter() => _RedirectRules.dartIo,
      // The Kotlin client sends the headers that are strings: a cookie header left empty (null) is no session.
      KotlinHttpClientAdapter() =>
        options.extra[singleAttemptHttpRequestKey] == true ||
                !options.headers.entries.any((e) => e.value is String && _isSessionHeader(e.key))
            ? null
            : _RedirectRules.okHttp,
      _ => null,
    };
  }

  /// Whether a hop to [hop] of a request asked for [origin] may carry the session headers: the same port, on the same
  /// host or on the forum's hosts both ([UriOriginExt.isForumHost], `www` or not), and not https turned into http. The
  /// rule of the Kotlin client of Android (`HttpClient.keepsSession`, [keepsSessionOnAndroid]), which does not look
  /// at the port and strips them between the forum's two hosts too.
  @visibleForTesting
  static bool keepsSession(Uri origin, Uri hop) =>
      origin.port == hop.port &&
      (origin.host.toLowerCase() == hop.host.toLowerCase() || (origin.isForumHost && hop.isForumHost)) &&
      (hop.scheme == 'https' || origin.scheme != 'https');

  /// [keepsSession] as the Kotlin client of Android judged it while it followed the redirects itself
  /// (`HttpClient.keepsSession`): the same host, and not https turned into http.
  @visibleForTesting
  static bool keepsSessionOnAndroid(Uri origin, Uri hop) =>
      origin.host.toLowerCase() == hop.host.toLowerCase() && (hop.scheme == 'https' || origin.scheme != 'https');

  /// Fetch [options] following its redirects one hop at a time, the way the platform's transport follows them itself
  /// ([rules]), but a hop that [keepsSession] refuses, and every hop after it, goes without the session headers and
  /// the `Set-Cookie` of its answer is dropped.
  ///
  /// * dart:io ([_RedirectRules.dartIo]): a GET or HEAD on 301, 302, 303, 307 and 308; a POST only on 303, read with
  ///   a GET; at most [RequestOptions.maxRedirects] hops. It copies every header to the next hop, `Cookie` and
  ///   `Authorization` only to the same host (or a parent domain of it) on the same scheme and port: the app's
  ///   `X-Tsdmapp-*` went to any host a redirect named, in clear text over http too.
  /// * OkHttp, the Kotlin client of Android ([_RedirectRules.okHttp]): a GET on 300 to 303, 307 and 308; a POST on
  ///   300 to 303 read with a GET, without its body and its `Content-Type`, on 307 and 308 posted again as it is; at
  ///   most 20 hops; a redirect without a `Location` is the answer. The Kotlin client is asked for no redirect
  ///   (`followRedirects` of the channel) and each hop goes through it as a request of its own: it kept the session
  ///   headers on the host asked for only ([keepsSessionOnAndroid]), which holds here.
  ///
  /// Nothing is sent twice but the POST a 307 or 308 asks again on Android, as OkHttp sent it: the body only goes
  /// with the first hop otherwise, and a request that must not be repeated follows no redirect at all.
  ///
  /// Each hop leaves through the transport under this one, which signs it for its own url and time
  /// ([RequestSignTransport]). The time limits of [options] hold for each hop, where dart:io held them for the whole
  /// chain.
  Future<ResponseBody> _fetchFollowing(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
    _RedirectRules rules,
  ) async {
    final okHttp = rules == _RedirectRules.okHttp;
    final origin = options.uri;
    final redirects = <RedirectRecord>[];
    final maxRedirects = okHttp ? _okHttpMaxFollowUps : options.maxRedirects;
    var hop = options.copyWith(
      followRedirects: false,
      extra: {...options.extra, if (okHttp) kotlinNoRedirectKey: true},
    );
    var stream = requestStream;
    var keeps = true;
    while (true) {
      // What the web view got by passing the site's browser check goes with every hop to the forum's hosts: the
      // cookie was dropped with the session on a hop to another of them, and is never left on a hop elsewhere.
      SiteCheck.apply(hop);
      final body = await _inner.fetch(hop, stream, cancelFuture);
      final status = body.statusCode;
      final method = hop.method.toUpperCase();
      final location = body.headers[HttpHeaders.locationHeader]?.firstOrNull;
      final follows = switch (method) {
        'GET' || 'HEAD' => (okHttp ? const {300, 301, 302, 303, 307, 308} : const {301, 302, 303, 307, 308}).contains(
          status,
        ),
        'POST' => okHttp ? const {300, 301, 302, 303, 307, 308}.contains(status) : status == HttpStatus.seeOther,
        _ => false,
      };
      if (!keeps) {
        body.headers.remove(HttpHeaders.setCookieHeader);
      }
      // OkHttp answers a redirect it cannot follow (no `Location`, not a url of http or https) as it is.
      final target = location == null
          ? null
          : okHttp
          ? _resolve(hop.uri, location)
          : hop.uri.resolve(location);
      if (!follows || (okHttp && target == null)) {
        return ResponseBody(
          body.stream,
          status,
          headers: body.headers,
          statusMessage: body.statusMessage,
          isRedirect: body.isRedirect || redirects.isNotEmpty,
          redirects: redirects,
        );
      }
      if (target == null) {
        unawaited(body.stream.listen(null, onError: (_) {}, cancelOnError: true).cancel());
        throw RedirectException('Server response has no Location header for redirect', [
          for (final r in redirects) _Redirect(r),
        ]);
      }
      await _drain(body, hop, cancelFuture);
      // OkHttp posts again on 307 and 308; anything else a POST is redirected by is read with a GET.
      final keepsBody = okHttp && method == 'POST' && (status == 307 || status == 308);
      final nextMethod = method == 'POST' && !keepsBody ? 'GET' : method;
      if (redirects.length >= maxRedirects) {
        throw RedirectException('Redirect limit exceeded', [for (final r in redirects) _Redirect(r)]);
      }
      hop = hop.copyWith(path: '$target', method: nextMethod, queryParameters: <String, dynamic>{});
      if (!keepsBody) {
        // No body goes with a later hop, as dart:io sends it (`contentLength = 0`): a length left here would have the
        // server wait for a body that never comes. OkHttp drops the type of the body with it.
        hop.headers.removeWhere((key, _) {
          final k = key.toLowerCase();
          return k == HttpHeaders.contentLengthHeader ||
              k == HttpHeaders.transferEncodingHeader ||
              (okHttp && method == 'POST' && k == HttpHeaders.contentTypeHeader);
        });
        if (okHttp && method == 'POST') {
          hop.data = null;
        }
      }
      stream = null;
      // The forum over http goes over https here too: the session is judged on the url sent.
      guard(hop);
      if (redirects.any((r) => r.location == hop.uri)) {
        throw RedirectException('Redirect loop detected', [for (final r in redirects) _Redirect(r)]);
      }
      keeps = keeps && (okHttp ? keepsSessionOnAndroid(origin, hop.uri) : keepsSession(origin, hop.uri));
      if (!keeps) {
        hop.headers.removeWhere((key, _) => _isSessionHeader(key));
      }
      // The marker of the app's requests is no part of the session: it goes with every hop to the forum's hosts
      // (`www.` to `img.`, or back from another host), which the site would take for a browser's otherwise.
      markTsdmAppClientHop(hop);
      redirects.add(RedirectRecord(status, nextMethod, hop.uri));
    }
  }

  /// How many redirects OkHttp follows for one call.
  static const _okHttpMaxFollowUps = 20;

  /// Where a redirect of [from] to [location] goes; null when [location] is no url of http or https.
  static Uri? _resolve(Uri from, String location) {
    try {
      final target = from.resolve(location);
      return target.scheme == 'http' || target.scheme == 'https' ? target : null;
    } on FormatException {
      return null;
    }
  }

  /// Read the answer of a redirect to its end, so its connection goes back to the client, within the receive timeout
  /// of [options]; the rest of it is not read once the request is cancelled.
  static Future<void> _drain(ResponseBody body, RequestOptions options, Future<void>? cancelFuture) {
    final done = Completer<void>();
    late final StreamSubscription<Uint8List> sub;
    Timer? timer;
    void finish([Object? error]) {
      if (done.isCompleted) {
        return;
      }
      timer?.cancel();
      if (error == null) {
        done.complete();
      } else {
        unawaited(sub.cancel());
        done.completeError(error);
      }
    }

    sub = body.stream.listen(null, onError: finish, onDone: finish, cancelOnError: true);
    final timeout = options.receiveTimeout;
    if (timeout != null && timeout > Duration.zero) {
      timer = Timer(timeout, () => finish(DioException.receiveTimeout(timeout: timeout, requestOptions: options)));
    }
    if (cancelFuture != null) {
      unawaited(
        cancelFuture.whenComplete(
          () => finish(DioException.requestCancelled(requestOptions: options, reason: 'cancelled')),
        ),
      );
    }
    return done.future;
  }

  /// Apply the rules to [options] in place.
  @visibleForTesting
  static void guard(RequestOptions options) {
    final uri = options.uri;
    if (uri.scheme == 'https') {
      return;
    }
    final host = uri.host.toLowerCase();
    if (host == baseHost || host == baseHostAlt) {
      if (Uri.parse(baseUrl).scheme == 'https') {
        // The query is in the url already (the antitheft sign too): not added a second time.
        options
          ..path = '${uri.replace(scheme: 'https')}'
          ..queryParameters = <String, dynamic>{};
      }
      return;
    }
    options.headers.removeWhere((key, _) {
      final k = key.toLowerCase();
      return k == 'cookie' || k.startsWith('x-tsdmapp-');
    });
  }
}

/// Whose rules [PlainTransportGuard] follows the redirects of a request by: those of the transport that would
/// follow them otherwise.
enum _RedirectRules {
  /// dart:io's `HttpClient`.
  dartIo,

  /// OkHttp's, the Kotlin client of Android.
  okHttp,
}

/// A hop of [RedirectException] ([PlainTransportGuard]), as dart:io names its hops.
final class _Redirect implements RedirectInfo {
  const _Redirect(this._record);

  final RedirectRecord _record;

  @override
  int get statusCode => _record.statusCode;

  @override
  String get method => _record.method;

  @override
  Uri get location => _record.location;
}

/// Handle exceptions during web request.
///
/// Also carries the device id of the forum's app API both ways ([LoginDeviceHeader]): every client has this
/// interceptor (the login, the switch's check and the polls of every account too), after `_IdentityGuard`, and one
/// more interceptor would be one more hop on the event loop for every request.
class _ErrorHandler extends Interceptor with LoggerMixin {
  _ErrorHandler(this._dio);

  /// The client, to send a request again once the browser check its answer asked for is passed ([SiteCheck]).
  final Dio _dio;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    LoginDeviceHeader.addTo(options);
    handler.next(options);
  }

  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    if (LoginDeviceHeader.revokedError(response) case final revoked?) {
      handler.reject(revoked);
      return;
    }
    if (_tellsPages(response.requestOptions)) {
      getIt.get<NetErrorSaver>().clear();
    }
    handler.next(response);
  }

  /// Whether the outcome of the request is what a page that kept no failure of its own tells (`NetErrorSaver`,
  /// `LoadFailure.lastRequest`): a page or an API request to the forum.
  ///
  /// Not an image or another host's: a picture of a post that an image host refused (429, 403) is no failure of the
  /// page it is on, and would be told as the forum holding off; nor does a picture that loaded mean the page did.
  static bool _tellsPages(RequestOptions options) => options.uri.isForumHost && !_asksPicture(options);

  /// Whether the request asks for a picture: with an `Accept` that starts with an image type
  /// (`NetClientProvider.getImage`). The `Accept` of the pages names image types too, after `text/html` (the default of
  /// the settings, as a browser's): naming one does not make a request a picture's.
  static bool _asksPicture(RequestOptions options) {
    final accept = options.headers[HttpHeaders.acceptHeader]?.toString() ?? '';
    return accept.trimLeft().toLowerCase().startsWith('image/');
  }

  /// Whether a 404 is an answer the app asked for rather than a page it lost.
  ///
  /// A pokemon sprite that is not on the cdn and the plugin's `recover` (which answers 404 while no battle is running)
  /// are normal answers, kept out of the error log and the network error banner. A plugin that is disabled or renamed
  /// answers 404 as well, and that is not an answer anybody asked for: it keeps reporting.
  bool _isExpectedMissing(RequestOptions options) {
    // A page names image types in its `Accept` as well: only a picture's 404 is one nobody needs to hear about.
    if (_asksPicture(options)) return true;
    final query = options.uri.queryParameters;
    return query['id'] == 'pokemon:pokemon' && query['endpoint'] == 'battle' && query['action'] == 'recover';
  }

  /// The request of [err], whose answer was the site in front of the forum asking for a browser check, once the check
  /// was passed in the web view ([SiteCheck.retryOf]): sent again, its answer ends the request. When it is not sent
  /// again (the check not passed, a second refusal), [err] is its failure, told as any other ([_tell]).
  ///
  /// Ends the request in every case: nothing thrown here may leave it waiting.
  Future<void> _afterSiteCheck(DioException err, ErrorInterceptorHandler handler) async {
    Response<dynamic>? answer;
    try {
      final again = await SiteCheck.retryOf(err);
      if (again != null) {
        info('site check passed, sending again: ${again.method} ${again.uri.path}');
        answer = await _dio.fetch<dynamic>(again);
      }
    } on DioException catch (e) {
      // The failure of the second send, told by the interceptors of that send already.
      handler.reject(e);
      return;
    } on Object catch (e, st) {
      // Whatever went wrong with the check, the request ends with the failure it had.
      talker.handle(e, st, 'failed to pass the site check');
    }
    if (answer != null) {
      handler.resolve(answer);
      return;
    }
    try {
      _tell(err, handler);
    } on Object catch (e, st) {
      talker.handle(e, st, 'failed to tell the failure of a request');
      handler.next(err);
    }
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    // A request cancelled by its caller, or dropped on purpose for a previous account or session (`_IdentityGuard`),
    // failed nothing: it is not logged as an error and does not replace the failure the pages tell. Dio runs every
    // error interceptor for a cancel even when the one before rejected it without asking for the following ones.
    if (err.type == DioExceptionType.cancel) {
      debug('${err.requestOptions.uri.path} cancelled: ${err.error.runtimeType}');
      handler.next(err);
      return;
    }
    if (SiteCheck.isChallenge(err.response)) {
      unawaited(_afterSiteCheck(err, handler));
      return;
    }
    _tell(err, handler);
  }

  /// Log the failure [err] of a request, keep it for the pages to tell, and hand it on.
  void _tell(DioException err, ErrorInterceptorHandler handler) {
    final status = err.response?.statusCode;
    if (err.type == DioExceptionType.badResponse && status == 404 && _isExpectedMissing(err.requestOptions)) {
      debug('${err.requestOptions.uri} ${err.type}: status code: $status');
      handler.next(err);
      return;
    }
    error('${err.requestOptions.uri} ${err.type}: error: ${err.error}, status code: $status');
    // The failure as the caller gets it, so a page that did not keep its own can still tell what went wrong.
    if (_tellsPages(err.requestOptions)) {
      getIt.get<NetErrorSaver>().save(err.message, failure: mapException(err, err.stackTrace));
    }

    if (err.type == DioExceptionType.badResponse) {
      // Till now we can do nothing if encounter a bad response.
    }

    if (err.type == DioExceptionType.unknown && err.error.runtimeType == HandshakeException) {
      // Likely we have an error in SSL handshake.
    }

    // Do not block error handling.
    handler.next(err);
  }
}

/// Force request url with desktop, only for server site.
///
/// Works by append query parameter "mobile=no".
///
/// Only use this class when sending request to forum server.
class _ForceDesktopLayoutInterceptor extends Interceptor with LoggerMixin {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    // Only append query parameter if request is target forum server host.
    final host = options.uri.host;
    if (host == baseHost || host == baseHostAlt) {
      options.queryParameters['mobile'] = 'no';
    }

    handler.next(options);
  }
}

/// Drop the server's per-session flag cookies before the cookie jar sees them.
///
/// Runs before [CookieManager] so `Set-Cookie: <prefix>_nofavfid=1` never enters the jar: with that flag Discuz!
/// skips the "我收藏的版块" panel of the forum index for the whole session (issue #1). Rows persisted earlier are
/// cleaned when the cookie provider loads them ([stripServerFlagCookies]).
class _DropServerFlagCookies extends Interceptor {
  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    final setCookie = response.headers[HttpHeaders.setCookieHeader];
    if (setCookie != null && setCookie.any(_isFlag)) {
      response.headers.set(HttpHeaders.setCookieHeader, setCookie.where((e) => !_isFlag(e)).toList());
    }
    handler.next(response);
  }

  static bool _isFlag(String header) {
    final name = header.split('=').first.trim();
    return serverFlagCookieSuffixes.any(name.endsWith);
  }
}

/// Check user points changes.
///
/// In user actions' result, points (or call it credit) may change, and the changes info is stored in cookie by the
/// `set-cookie` header in response. Here we should check for those points changes and parse them into points change
/// event which can be sent to user side later.
///
/// Two reasons why we do it here, not in cookie provider:
///
/// 1. We need to identify which action caused the points change event, for some reason we already have result messages
///   on user actions but it only contains success or failure info, without the points change if it exists. If we want
///   to combine the original info result (succeed or not) and the points change (if any), the request side shall have
///   some access to the relevant points change event produced by the request, impossible in cookie provider.
/// 2. It's more expensive to decode and parse points changes in cookie provider because there is literally the storage
///   layer, cookie are passed in format friendly to store but not operating.
final class _PointsChangesChecker extends Interceptor {
  static const _creditNotice = '${cookiePrefix}_creditnotice';

  static final _creditNoticeRe = RegExp('$_creditNotice=(?<value>[^ ;]+)');

  /// Filter credit notice cookie values from cookie strings.
  Option<List<String>> _filterCreditNotice(List<String> cookie) {
    final filtered = cookie
        .filter((v) => v.contains(_creditNotice))
        .map(_creditNoticeRe.firstMatch)
        .whereType<RegExpMatch>();
    if (filtered.isEmpty) {
      return const None();
    }

    return Option.of(filtered.map((v) => v.namedGroup('value')!).toList());
  }

  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    response.headers.map
        .lookup('set-cookie')
        .filterMap(_filterCreditNotice)
        // All notice changes cookie value.
        .map((x) => x.forEach(pointsChangesStream.add));

    handler.next(response);
  }
}

/// This interceptor checks if gzip encoding is available in request.
///
/// Ref:
/// https://github.com/flutter/flutter/issues/32558#issuecomment-886022246
///
/// Remove "gzip" encoding in "Accept-Encoding" can fix the issue above.
/// Those requests intend to have a 301 status code need to remove "gzip" encoding in request.
/// But the server may still return gzip content data.
final class _GzipEncodingChecker extends Interceptor with LoggerMixin {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    // Likely to have redirect on post methods.
    if (options.method != 'GET' || options.uri.queryParameters['goto'] == 'findpost') {
      // The method and the url belong in the line: without them a burst of these lines cannot be traced back to a caller
      // from an exported log, where a repeating write request otherwise leaves no trace at all.
      info('removing gzip encoding in request: ${options.method} ${options.uri}');
      options.headers[HttpHeaders.acceptEncodingHeader] = 'deflate, br';
    }

    super.onRequest(options, handler);
  }
}

/// Throw [ImageResponseNotImageException] when an image request was answered with an HTML page.
///
/// Discuz! X5 answers permission failures on attachments with HTTP 200 and a 提示信息 page, and serves real
/// attachments with a bare `Content-Type: image`, so only reject what is provably a page: a `text/html` content type
/// or a body that starts with a tag.
void _ensureImageBody(Response<dynamic> resp) {
  final contentType = resp.headers.value(Headers.contentTypeHeader) ?? '';
  final data = resp.data;
  final looksHtml = contentType.startsWith('text/html') || (data is Uint8List && _startsWithTag(data));
  if (!looksHtml) {
    return;
  }
  String? message;
  if (data is Uint8List) {
    final node = parseHtmlDocument(utf8.decode(data, allowMalformed: true)).querySelector('div#messagetext > p');
    node?.querySelectorAll('script').forEach((e) => e.remove());
    message = node?.text?.trim();
  }
  throw ImageResponseNotImageException(message, contentType: contentType);
}

/// Whether [data] starts with `<` after an optional UTF-8 BOM and whitespace.
bool _startsWithTag(Uint8List data) {
  var i = 0;
  if (data.length >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF) {
    i = 3;
  }
  while (i < data.length && (data[i] == 0x20 || data[i] == 0x09 || data[i] == 0x0A || data[i] == 0x0D)) {
    i++;
  }
  return i < data.length && data[i] == 0x3C;
}

/// A file sent as one part of a multipart form ([NetClientProvider.postMultipartFiles]): the file at [path], named
/// [filename] in the part, with the media type [contentType] (`image/jpeg`).
final class MultipartFilePart {
  /// Constructor.
  const MultipartFilePart({required this.path, required this.filename, required this.contentType});

  /// Path of the file on this device.
  final String path;

  /// The file name the server sees.
  final String filename;

  /// Media type of the part.
  final String contentType;

  /// The part as the kotlin http client reads it (`HttpClient.postMultipart`).
  Map<String, String> toChannelMap() => {'path': path, 'filename': filename, 'contentType': contentType};
}
