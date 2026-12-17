import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:tsdm_client/extensions/uri.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider_android.dart';

/// The header of the app's request signature (plugin 4.8.0, format 2): `2.<kid>.<ts>.<nonce>.<sig>`.
///
/// The forum's plugin may require it on every request of its API, its quiet entry and its JSON mode of the web pages,
/// so that only the app gets the plugin's answers. The signature covers the request itself (its method, path, query
/// and body, [RequestSigner.header]): a header taken off the wire only sends that one request again, and a read for
/// a minute only. Format 1 of plugin 4.6.0 (the build and the time alone, sent by build 188) is no longer sent: the
/// plugin takes it from no build after 188. Named `X-Tsdmapp-*`: it never follows a redirect to another host
/// (`PlainTransportGuard`, the Kotlin client of Android) and the logs hide its value (`log_redaction.dart`).
const tsdmAppSignHeader = 'X-Tsdmapp-Sign';

/// The answer header of a page asked in the JSON mode whose signature the plugin did not take: the reason
/// (`missing`, `format`, `old`, `time`, `bad`). The forum then answers the web page itself.
const tsdmAppSignErrorHeader = 'X-Tsdmapp-Sign-Error';

/// The answer header with the forum's time (Unix seconds), sent with [tsdmAppSignErrorHeader].
const tsdmAppTimeHeader = 'X-Tsdmapp-Time';

/// Signs the app's requests to the forum with the key of this build ([kid], the build number).
///
/// The build's key `K_kid` is derived by the release CI from the forum's master key and put in the app with
/// `--dart-define`s ([RequestSigner.fromEnvironment]); the master key never leaves the CI and the forum. A build
/// without them (a local build, the test build of a pull request, a fork) signs nothing, and the forum answers it as
/// before as long as it does not require the signature.
final class RequestSigner {
  /// Constructor.
  RequestSigner(this.kid, List<int> key) : _key = SecretKeyData(List<int>.unmodifiable(key));

  /// The signer of this build, null when the build has no key.
  ///
  /// `TSDMAPP_SIGN_KID` is the build number. `TSDMAPP_SIGN_KEY` is the build's key in hex: 64 digits as it is, or 128
  /// digits of a random mask followed by the key xor the mask (what the CI injects, so the key is not one string of
  /// the binary as it is). Only a cost for whoever digs it out, not a protection: the app has to hold the key.
  static RequestSigner? fromEnvironment() =>
      parse(const String.fromEnvironment('TSDMAPP_SIGN_KID'), const String.fromEnvironment('TSDMAPP_SIGN_KEY'));

  /// The signer of [kid] with [key] in the forms of [fromEnvironment]; null when either is missing or malformed.
  static RequestSigner? parse(String kid, String key) {
    if (!_kidRe.hasMatch(kid)) {
      return null;
    }
    final bytes = _hexBytes(key.trim());
    return switch (bytes?.length) {
      32 => RequestSigner(int.parse(kid), bytes!),
      64 => RequestSigner(int.parse(kid), [for (var i = 0; i < 32; i++) bytes![i] ^ bytes[i + 32]]),
      _ => null,
    };
  }

  /// The signer the app's clients use ([RequestSignInterceptor]), null when this build has none.
  static RequestSigner? current = fromEnvironment();

  /// What the plugin takes as a build number: 1 to 9 digits, no leading zero.
  static final _kidRe = RegExp(r'^[1-9][0-9]{0,8}$');

  static const _hmac = DartHmac(DartSha256());

  /// The build number this build signs as.
  final int kid;

  final SecretKeyData _key;

  /// The value of [tsdmAppSignHeader] for the request [method] [uri] as it is sent, [body] its body line
  /// ([bodyOfBytes], [bodyOfFields], [multipartBody]), at [serverSeconds] (the forum's time, see [ServerClock]).
  ///
  /// `2.<kid>.<ts>.<nonce>.<sig>`, `sig = hex(HMAC-SHA256(K_kid, M))` and `M` the eight lines
  /// `tsdmapp-sign-2`, kid, ts, nonce, the method in upper case, the path, the canonical form of the query
  /// ([canonical]) and [body]. [nonce] is 16 lower case hex digits, new for every send (tests name one).
  String header({
    required String method,
    required Uri uri,
    required String body,
    required int serverSeconds,
    @visibleForTesting String? nonce,
  }) {
    final n = nonce ?? newNonce();
    // What goes on the request line: dart:io and OkHttp both send `/` for an empty path.
    final path = uri.path.isEmpty ? '/' : uri.path;
    final message = [
      'tsdmapp-sign-2',
      '$kid',
      '$serverSeconds',
      n,
      method.toUpperCase(),
      path,
      canonical(utf8.encode(uri.query)),
      body,
    ].join('\n');
    return '2.$kid.$serverSeconds.$n.${_hex(_mac(_key, message))}';
  }

  static final _random = Random.secure();

  /// A nonce: 16 lower case hex digits of the system's secure random numbers.
  static String newNonce() => _hex([for (var i = 0; i < 8; i++) _random.nextInt(256)]);

  /// The body line of a `multipart/form-data` request: the plugin cannot read its raw body, so it is not bound.
  static const multipartBody = '-';

  /// The body line of a request with [contentType] (null when it has none) whose body is [bytes] as sent (empty when
  /// it has no body): `-` for a multipart form, the hash of the canonical form for a url-encoded form
  /// ([canonical]), the hash of the bytes for anything else. The type is judged as the plugin does: by its start,
  /// whatever the case.
  static String bodyOfBytes(String? contentType, List<int> bytes) {
    if (isMultipart(contentType)) {
      return multipartBody;
    }
    return _hex(_sha256(isForm(contentType) ? ascii.encode(canonical(bytes)) : bytes));
  }

  /// Whether [contentType] is a multipart form's.
  static bool isMultipart(String? contentType) => _startsWith(contentType, 'multipart/form-data');

  /// Whether [contentType] is a url-encoded form's.
  static bool isForm(String? contentType) => _startsWith(contentType, Headers.formUrlEncodedContentType);

  static bool _startsWith(String? contentType, String type) =>
      (contentType ?? '').trimLeft().toLowerCase().startsWith(type);

  /// The body line of a url-encoded form whose [fields] (names and values as they are, not encoded) another encoder
  /// writes: the Kotlin client of Android gets the map of a form and encodes it itself, in an order of its own.
  /// Whatever it writes, the plugin decodes it to these names and values.
  static String bodyOfFields(Iterable<MapEntry<String, String>> fields) {
    final pairs = [for (final f in fields) '${_encode(utf8.encode(f.key))}=${_encode(utf8.encode(f.value))}']..sort();
    return _hex(_sha256(ascii.encode(pairs.join('&'))));
  }

  /// The canonical form of [bytes], a query string or the body of a url-encoded form (plugin 4.8.0, `C(s)`).
  ///
  /// Either may be encoded again or put in another order on its way (the form of Android is encoded by OkHttp, a
  /// proxy changes the case of `%xx` or `+` into `%20`), so both ends sign one spelling: split at `&`, the empty
  /// pieces dropped; each piece split at its first `=` into a name and a value (no `=`: the value is empty); each
  /// decoded to bytes (`+` a space, `%XX` that byte, a `%` not followed by two hex digits kept as it is) and encoded
  /// again (`A-Z a-z 0-9 - _ . ~` as they are, any other byte `%XX` in upper case); the `name=value` pieces sorted
  /// by their bytes and joined with `&`. PHP's `rawurlencode(urldecode(…))`.
  static String canonical(List<int> bytes) {
    final pairs = <String>[];
    var start = 0;
    for (var i = 0; i <= bytes.length; i++) {
      if (i < bytes.length && bytes[i] != 0x26) {
        continue;
      }
      if (i > start) {
        var eq = start;
        while (eq < i && bytes[eq] != 0x3d) {
          eq++;
        }
        final value = eq < i ? _encode(_decode(bytes, eq + 1, i)) : '';
        pairs.add('${_encode(_decode(bytes, start, eq))}=$value');
      }
      start = i + 1;
    }
    // The pieces are ASCII: the order of their code units is the order of their bytes.
    pairs.sort();
    return pairs.join('&');
  }

  /// The bytes [start] to [end] of [bytes] decoded as PHP's `urldecode` does.
  static List<int> _decode(List<int> bytes, int start, int end) {
    final out = <int>[];
    for (var i = start; i < end; i++) {
      final b = bytes[i];
      if (b == 0x2b) {
        out.add(0x20);
      } else if (b == 0x25 && i + 2 < end && _hexValue(bytes[i + 1]) >= 0 && _hexValue(bytes[i + 2]) >= 0) {
        out.add(_hexValue(bytes[i + 1]) * 16 + _hexValue(bytes[i + 2]));
        i += 2;
      } else {
        out.add(b);
      }
    }
    return out;
  }

  static int _hexValue(int c) => switch (c) {
    >= 0x30 && <= 0x39 => c - 0x30,
    >= 0x41 && <= 0x46 => c - 0x41 + 10,
    >= 0x61 && <= 0x66 => c - 0x61 + 10,
    _ => -1,
  };

  /// [bytes] encoded as PHP's `rawurlencode` does (RFC 3986).
  static String _encode(List<int> bytes) {
    final out = StringBuffer();
    for (final b in bytes) {
      final unreserved =
          (b >= 0x30 && b <= 0x39) ||
          (b >= 0x41 && b <= 0x5a) ||
          (b >= 0x61 && b <= 0x7a) ||
          b == 0x2d ||
          b == 0x5f ||
          b == 0x2e ||
          b == 0x7e;
      if (unreserved) {
        out.writeCharCode(b);
      } else {
        out
          ..write('%')
          ..write(b.toRadixString(16).toUpperCase().padLeft(2, '0'));
      }
    }
    return out.toString();
  }

  static List<int> _sha256(List<int> bytes) => const DartSha256().hashSync(bytes).bytes;

  /// The key of build [kid] derived from the forum's [master] key: `HMAC-SHA256(master, "tsdmapp-app-key-1\n" + kid)`.
  /// What the CI does (`scripts/ci_tsdmapp_sign.dart`); the app itself never has the master key.
  @visibleForTesting
  static List<int> deriveKey(List<int> master, int kid) => _mac(SecretKeyData(master), 'tsdmapp-app-key-1\n$kid');

  static List<int> _mac(SecretKeyData key, String message) =>
      _hmac.calculateMacSync(utf8.encode(message), secretKeyData: key, nonce: const []).bytes;

  static String _hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static final _hexRe = RegExp(r'^(?:[0-9a-fA-F]{2})+$');

  static List<int>? _hexBytes(String hex) {
    if (!_hexRe.hasMatch(hex)) {
      return null;
    }
    return [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
  }
}

/// The forum's time as the app estimates it: the device's clock and the difference to the forum's, learned from the
/// forum's answers (`Date`, [tsdmAppTimeHeader], the `time` of a refused signature).
///
/// The plugin takes a signature only near its own time (a read within 60 seconds, anything else within 300); a
/// device whose clock is off by more still signs right once an answer of the forum came. Kept per isolate (the background message service learns its own).
abstract final class ServerClock {
  static int _offset = 0;

  /// The device's clock (tests replace it).
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// The forum's time minus the device's, in seconds.
  static int get offsetSeconds => _offset;

  /// The forum's time now (Unix seconds).
  static int get serverSeconds => now().millisecondsSinceEpoch ~/ 1000 + _offset;

  /// Note that the forum's time is [serverSeconds] now.
  static void noteServerTime(int serverSeconds) {
    if (serverSeconds <= 0) {
      return;
    }
    _offset = serverSeconds - now().millisecondsSinceEpoch ~/ 1000;
  }

  /// Note the forum's time an answer with [headers] tells: [tsdmAppTimeHeader], else `Date`.
  static void noteHeaders(Headers headers) {
    final time = int.tryParse(_first(headers, tsdmAppTimeHeader)?.trim() ?? '');
    if (time != null) {
      noteServerTime(time);
      return;
    }
    final date = _first(headers, HttpHeaders.dateHeader);
    if (date == null) {
      return;
    }
    try {
      noteServerTime(HttpDate.parse(date).millisecondsSinceEpoch ~/ 1000);
    } on HttpException {
      // A date that is not an HTTP date tells nothing.
    }
  }

  /// Forget what was learned (tests).
  @visibleForTesting
  static void reset() {
    _offset = 0;
    now = DateTime.now;
  }
}

/// The first value of header [name] in [headers]: `Headers.value` throws on a header sent more than once.
String? _first(Headers headers, String name) => headers[name]?.firstOrNull;

/// Whether a request to [uri] is signed: a script (`.php`) on the forum's host. The plugin wants the signature on
/// its API (`plugin.php?id=tsdmapp:api`), its quiet entry (`poll.php`) and the pages asked in the JSON mode; on the
/// forum's other scripts it does no harm. Pictures and other files are never signed.
bool signsRequestTo(Uri uri) => uri.isForumHost && uri.path.toLowerCase().endsWith('.php');

/// The transport that signs: each request to the forum ([signsRequestTo]) leaves [inner] with the signature of
/// [RequestSigner.current] over what is sent ([RequestSigner.header]).
///
/// A transport, not an interceptor: the signature covers the url and the body as they leave, after every
/// interceptor (the antitheft sign of the query) and dio's transformer (the bytes of a form), and it is made anew
/// for every send: each hop of a redirect `PlainTransportGuard` follows through this transport (the plugin carries
/// `tsdmapp=json` to the url it redirects to: the signature of the first hop is not that url's), a request sent
/// again. Every client the app builds has it (`SettingsRepository.buildDefaultDio`).
///
/// The body is what [inner] sends. The Kotlin client of Android ([KotlinHttpClientAdapter]) is handed the data of
/// the request and writes the body itself: a form from its map ([RequestSigner.bodyOfFields]), a JSON body from its
/// string. Any other transport sends the stream dio made of the data, which is read here to its end before it is
/// sent (the forms and JSON bodies of the app are in memory already; a multipart form is not read at all).
final class RequestSignTransport implements HttpClientAdapter {
  /// Constructor.
  RequestSignTransport(this.inner);

  /// The transport that sends.
  final HttpClientAdapter inner;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    // The signature of another send (the hop before, the first attempt) is never this one's.
    options.headers.removeWhere((key, _) => key.toLowerCase() == _signHeaderLower);
    final signer = RequestSigner.current;
    final uri = options.uri;
    if (signer == null || !signsRequestTo(uri)) {
      return inner.fetch(options, requestStream, cancelFuture);
    }
    var stream = requestStream;
    final contentType = _contentTypeOf(options);
    String body;
    if (RequestSigner.isMultipart(contentType)) {
      body = RequestSigner.multipartBody;
    } else if (inner is KotlinHttpClientAdapter) {
      body = _kotlinBody(options, contentType);
    } else if (stream == null) {
      body = RequestSigner.bodyOfBytes(contentType, const []);
    } else {
      final chunks = await stream.toList();
      stream = Stream.fromIterable(chunks);
      body = RequestSigner.bodyOfBytes(contentType, [for (final chunk in chunks) ...chunk]);
    }
    options.headers[tsdmAppSignHeader] = signer.header(
      method: options.method,
      uri: uri,
      body: body,
      serverSeconds: ServerClock.serverSeconds,
    );
    return inner.fetch(options, stream, cancelFuture);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);

  static final String _signHeaderLower = tsdmAppSignHeader.toLowerCase();

  static String? _contentTypeOf(RequestOptions options) {
    for (final MapEntry(:key, :value) in options.headers.entries) {
      if (key.toLowerCase() == HttpHeaders.contentTypeHeader && value is String) {
        return value;
      }
    }
    return null;
  }

  /// The body line of what the Kotlin client sends for [options] (`HttpClient.kt`): nothing with a GET; with a POST
  /// the fields of a form, written by OkHttp, or the string of a JSON body in UTF-8.
  static String _kotlinBody(RequestOptions options, String? contentType) {
    final data = options.data;
    if (options.method.toUpperCase() != 'POST' || data == null) {
      return RequestSigner.bodyOfBytes(contentType, const []);
    }
    if (data is Map && RequestSigner.isForm(contentType)) {
      return RequestSigner.bodyOfFields([for (final e in data.entries) MapEntry('${e.key}', '${e.value}')]);
    }
    return RequestSigner.bodyOfBytes(contentType, utf8.encode('$data'));
  }
}

/// Sends a signed request ([RequestSignTransport]) once more when the forum refused its signature for the time only
/// (the device's clock off by more than the plugin takes): with the forum's time it told ([ServerClock]), signed
/// anew as every send is.
///
/// Every other refusal is left to the caller: the API answers `{"ok":0,"error":"sign"}`, which `TsdmAppApi` takes as
/// no answer (the web page is read instead); a page in the JSON mode comes back as the web page.
///
/// A page in the JSON mode is sent again only when that is a read (GET or HEAD, no form hash, not a single attempt):
/// the forum answered it as the web page, so a write went through already. A refused API request is sent again
/// whatever it is: the plugin refuses before the action runs.
final class RequestSignInterceptor extends Interceptor {
  /// Constructor. [_dio] sends a request again.
  RequestSignInterceptor(this._dio);

  final Dio _dio;

  /// Key in the request's extra: sent again for the time already.
  static const _resentKey = 'tsdmapp_sign_resent';

  @override
  Future<void> onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) async {
    final options = response.requestOptions;
    if (!options.uri.isForumHost) {
      handler.next(response);
      return;
    }
    ServerClock.noteHeaders(response.headers);
    // What the transport signed: the hops of a redirect are signed on copies of the request, not on [options].
    if (RequestSigner.current == null || !signsRequestTo(options.uri) || options.extra[_resentKey] == true) {
      handler.next(response);
      return;
    }
    bool mayResend;
    if (_first(response.headers, tsdmAppSignErrorHeader)?.trim().toLowerCase() == 'time') {
      mayResend = isRead(options);
    } else if (refusedForTime(options.uri, response.data) case final time?) {
      ServerClock.noteServerTime(time);
      mayResend = options.data is! Stream;
    } else {
      mayResend = false;
    }
    if (!mayResend) {
      handler.next(response);
      return;
    }
    final data = options.data;
    try {
      final resp = await _dio.fetch<dynamic>(
        options.copyWith(data: data is FormData ? data.clone() : data, extra: {...options.extra, _resentKey: true}),
      );
      handler.resolve(resp);
    } on DioException catch (e) {
      handler.reject(e);
    }
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final response = err.response;
    if (response != null && err.requestOptions.uri.isForumHost) {
      ServerClock.noteHeaders(response.headers);
    }
    handler.next(err);
  }

  /// Whether [options] only reads: GET or HEAD, no form hash in its url, not a request that must not be repeated.
  @visibleForTesting
  static bool isRead(RequestOptions options) {
    final method = options.method.toUpperCase();
    return (method == 'GET' || method == 'HEAD') &&
        options.extra[singleAttemptHttpRequestKey] != true &&
        !options.uri.queryParameters.containsKey('formhash');
  }

  /// The forum's time when [data], the answer of the plugin's API or quiet entry at [uri], refused the signature for
  /// the time (`{"ok":0,"error":"sign","reason":"time","time":…}`); null for any other answer. 0 when it named no time.
  @visibleForTesting
  static int? refusedForTime(Uri uri, Object? data) {
    final path = uri.path.toLowerCase();
    if (!path.endsWith('/plugin.php') && !path.endsWith('/poll.php')) {
      return null;
    }
    var json = data;
    if (data is String) {
      // The refusal is a short object; a page is not looked at.
      if (data.length > 1024 || !data.trimLeft().startsWith('{')) {
        return null;
      }
      try {
        json = jsonDecode(data);
      } on FormatException {
        return null;
      }
    }
    if (json is! Map || json['ok'] != 0 || json['error'] != 'sign' || json['reason'] != 'time') {
      return null;
    }
    return switch (json['time']) {
      final int t => t,
      final num t => t.toInt(),
      final String t => int.tryParse(t) ?? 0,
      _ => 0,
    };
  }
}
