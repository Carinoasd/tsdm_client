import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:tsdm_client/extensions/uri.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider_android.dart';

/// The header of the app's request signature (plugin 4.6.0): `1.<kid>.<ts>.<sig>`.
///
/// The forum's plugin may require it on every request of its API, its quiet entry and its JSON mode of the web pages,
/// so that only the app gets the plugin's answers. Named `X-Tsdmapp-*`: it never follows a redirect to another host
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

  /// The value of [tsdmAppSignHeader] for a request sent at [serverSeconds] (the forum's time, see [ServerClock]).
  String headerAt(int serverSeconds) => '1.$kid.$serverSeconds.${signatureAt(serverSeconds)}';

  /// `hex(HMAC-SHA256(K_kid, "tsdmapp-sign-1\n" + kid + "\n" + ts))`.
  String signatureAt(int serverSeconds) => _hex(_mac(_key, 'tsdmapp-sign-1\n$kid\n$serverSeconds'));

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
/// The plugin takes a signature only within 300 seconds of its own time; a device whose clock is off by more still
/// signs right once an answer of the forum came. Kept per isolate (the background message service learns its own).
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

/// Signs the app's requests to the forum ([signsRequestTo]) with [RequestSigner.current], and sends a request once
/// more when the forum refused its signature for the time only (the device's clock off by more than the plugin
/// takes): with the forum's time it told ([ServerClock]).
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
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final signer = RequestSigner.current;
    if (signer != null && signsRequestTo(options.uri)) {
      // Every send signs anew: a request sent again carries the time of now.
      options.headers[tsdmAppSignHeader] = signer.headerAt(ServerClock.serverSeconds);
    }
    handler.next(options);
  }

  @override
  Future<void> onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) async {
    final options = response.requestOptions;
    if (!options.uri.isForumHost) {
      handler.next(response);
      return;
    }
    ServerClock.noteHeaders(response.headers);
    if (options.headers[tsdmAppSignHeader] == null || options.extra[_resentKey] == true) {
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
