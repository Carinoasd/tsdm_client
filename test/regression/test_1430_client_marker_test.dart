/// The app's requests to the forum are marked for the site in front of it (Cloudflare), which can then leave them out
/// of its browser check:
///
/// 1. every client the app builds sends `X-Tsdmapp-Client` to the forum and its own hosts (`*.tsdm39.com`), never to
///    another host,
///    and keeps one a request set itself;
/// 2. a redirect the app follows itself keeps the marker between the forum's hosts, where the session stays behind,
///    drops it on the way to another host and sets it again on the way back;
/// 3. the technical details of a failure carry the `cf-ray` of the site's answer, the id its admins look it up with.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/client_marker.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/load_failure.dart';

/// Answers every request with an empty 200 and keeps the headers each was sent with.
final class _Recorder implements HttpClientAdapter {
  final sent = <Uri, Map<String, dynamic>>{};

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    sent[options.uri] = Map.of(options.headers);
    return Future.value(ResponseBody.fromString('', 200));
  }

  @override
  void close({bool force = false}) {}
}

/// Answers each url with the redirect [redirects] names for it (by scheme, host and path: the clients add to the
/// query), any other with a page, and keeps what every hop was sent with. An [IOHttpClientAdapter] so the transport of the app follows the redirects itself
/// ([PlainTransportGuard]), as on iOS, the desktops and the image client of every platform; nothing leaves the machine.
final class _Hops extends IOHttpClientAdapter {
  _Hops(this.redirects);

  final Map<String, String> redirects;
  final sent = <({Uri uri, Map<String, dynamic> headers})>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    sent.add((uri: options.uri, headers: Map.of(options.headers)));
    final location = redirects['${options.uri.scheme}://${options.uri.host}${options.uri.path}'];
    if (location != null) {
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': [location],
        },
      );
    }
    return ResponseBody.fromString(
      'page',
      200,
      headers: {
        Headers.contentTypeHeader: ['text/plain'],
      },
    );
  }
}

Map<String, dynamic>? _headerOf(Map<String, dynamic>? headers) {
  if (headers == null) return null;
  final key = headers.keys.where((k) => k.toLowerCase() == tsdmAppClientHeader.toLowerCase()).firstOrNull;
  return key == null ? {} : {key: headers[key]};
}

bool _hasCookie(Map<String, dynamic> headers) => headers.keys.any((k) => k.toLowerCase() == 'cookie');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late SettingsRepository settings;

  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    settings = SettingsRepository(StorageProvider(db, {}, {}));
    getIt
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver());
    await settings.init();
  });

  tearDown(() async {
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  group('the marker header', () {
    test('a client the app builds sends it to the forum and its own hosts, and to no other host', () async {
      final recorder = _Recorder();
      // Not the Kotlin client: the adapter is replaced by the recorder either way.
      final dio = settings.buildDefaultDio(nativeHttp: false)..httpClientAdapter = recorder;

      await dio.get<dynamic>('$baseUrl/forum.php?mod=viewthread&tid=1');
      await dio.get<dynamic>('https://$baseHostAlt/forum.php?mod=attachment&aid=1');
      await dio.get<dynamic>('https://img.$baseHostAlt/img01/title/a.gif');
      await dio.get<dynamic>('https://img.example.com/a.png');
      await dio.get<dynamic>('https://not$baseHostAlt/a.png');

      final thread = recorder.sent[Uri.parse('$baseUrl/forum.php?mod=viewthread&tid=1')];
      final attachment = recorder.sent[Uri.parse('https://$baseHostAlt/forum.php?mod=attachment&aid=1')];
      final image = recorder.sent[Uri.parse('https://img.$baseHostAlt/img01/title/a.gif')];
      final other = recorder.sent[Uri.parse('https://img.example.com/a.png')];
      final lookalike = recorder.sent[Uri.parse('https://not$baseHostAlt/a.png')];
      expect(_headerOf(thread)!.values.single, tsdmAppClientValue);
      expect(_headerOf(attachment)!.values.single, tsdmAppClientValue);
      expect(_headerOf(image)!.values.single, tsdmAppClientValue);
      expect(_headerOf(other), isEmpty);
      expect(_headerOf(lookalike), isEmpty);
      expect(tsdmAppClientValue, matches(RegExp(r'^tsdm_client/\S+ \((android|ios|windows|macos|linux|other)\)$')));
    });

    test('the User-Agent stays as it was set: the forum derives its session key from it', () async {
      final recorder = _Recorder();
      final dio = settings.buildDefaultDio(nativeHttp: false)..httpClientAdapter = recorder;
      await dio.get<dynamic>('$baseUrl/index.php');
      final sent = recorder.sent.values.single;
      final agent = sent.entries.firstWhere((e) => e.key.toLowerCase() == 'user-agent').value as String;
      expect(agent, settings.currentSettings.netClientUserAgent);
      expect(agent, isNot(contains('tsdm_client')));
    });

    test('a header the request set itself is kept', () {
      final options = RequestOptions(path: '$baseUrl/index.php', headers: {'x-tsdmapp-client': 'mine'});
      addTsdmAppClientHeader(options);
      expect(options.headers.length, 1);
      expect(options.headers['x-tsdmapp-client'], 'mine');
    });
  });

  group('a redirect the app follows itself', () {
    const session = {'Cookie': 's_auth=synthetic'};

    /// A client of the app as the image cache and the attachment downloads build theirs, answered by [hops].
    NetClientProvider client(_Hops hops) => NetClientProvider.buildNoCookie(
      dio: settings.buildDefaultDio(nativeHttp: false)..httpClientAdapter = hops,
      cookie: CookieProvider.buildEmpty(),
    );

    test("between the forum's hosts keeps the marker, where the session stays behind", () async {
      final hops = _Hops({'$baseUrl/forum.php': 'https://img.$baseHostAlt/data/a.png'});

      final resp = await client(
        hops,
      ).get('$baseUrl/forum.php?mod=image&aid=1', options: Options(headers: session)).run();

      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(hops.sent.map((e) => e.uri.host), [baseHost, 'img.$baseHostAlt']);
      expect(_headerOf(hops.sent[0].headers)!.values.single, tsdmAppClientValue);
      expect(_hasCookie(hops.sent[0].headers), isTrue);
      // Another host than the one asked for: the session is not this host's, the marker is the site's.
      expect(_headerOf(hops.sent[1].headers)!.values.single, tsdmAppClientValue);
      expect(_hasCookie(hops.sent[1].headers), isFalse);
    });

    test('from one of the hosts to the forum keeps the marker as well', () async {
      final hops = _Hops({'https://img.$baseHostAlt/a.gif': '$baseUrl/static/a.gif'});

      final resp = await client(hops).get('https://img.$baseHostAlt/a.gif').run();

      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(hops.sent.map((e) => e.uri.host), ['img.$baseHostAlt', baseHost]);
      expect(_headerOf(hops.sent[1].headers)!.values.single, tsdmAppClientValue);
    });

    test('to another host goes without the marker, which is set again on the way back, without the session', () async {
      final hops = _Hops({
        '$baseUrl/forum.php': 'https://cdn.example.com/file',
        'https://cdn.example.com/file': '$baseUrl/back.php',
      });

      final resp = await client(
        hops,
      ).get('$baseUrl/forum.php?mod=attachment&aid=1', options: Options(headers: session)).run();

      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(hops.sent.map((e) => e.uri.host), [baseHost, 'cdn.example.com', baseHost]);
      expect(_headerOf(hops.sent[1].headers), isEmpty);
      expect(_hasCookie(hops.sent[1].headers), isFalse);
      expect(_headerOf(hops.sent[2].headers)!.values.single, tsdmAppClientValue);
      // The session does not come back with it: the hop left the host it was read for.
      expect(_hasCookie(hops.sent[2].headers), isFalse);
    });

    test("over plain http to one of the forum's hosts goes without the marker", () async {
      final hops = _Hops({'https://img.$baseHostAlt/a.gif': 'http://img.$baseHostAlt/b.gif'});

      final resp = await client(hops).get('https://img.$baseHostAlt/a.gif').run();

      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(hops.sent.map((e) => '${e.uri}'), ['https://img.$baseHostAlt/a.gif', 'http://img.$baseHostAlt/b.gif']);
      expect(_headerOf(hops.sent[1].headers), isEmpty);
    });

    test('the marker of a hop is set by where the hop goes', () {
      RequestOptions marked(String url, {Map<String, dynamic>? headers}) {
        final hop = RequestOptions(path: url, headers: headers);
        markTsdmAppClientHop(hop);
        return hop;
      }

      expect(_headerOf(marked('$baseUrl/next').headers)!.values.single, tsdmAppClientValue);
      expect(_headerOf(marked('https://img.$baseHostAlt/a.gif').headers)!.values.single, tsdmAppClientValue);
      // One the request before it carried is kept as it is.
      expect(marked('$baseUrl/next', headers: {'x-tsdmapp-client': 'mine'}).headers['x-tsdmapp-client'], 'mine');
      for (final url in [
        'https://cdn.example.com/file',
        'https://not$baseHostAlt/a.png',
        'https://$baseHost.example.com/a.png',
        'http://img.$baseHostAlt/a.gif',
      ]) {
        final hop = marked(url, headers: {tsdmAppClientHeader: tsdmAppClientValue, 'Accept': 'image/*'});
        expect(_headerOf(hop.headers), isEmpty, reason: url);
        expect(hop.headers['Accept'], 'image/*', reason: url);
      }
    });
  });

  group('a failure behind the site', () {
    DioException rejected(int status, Map<String, List<String>> headers) {
      final options = RequestOptions(path: '$baseUrl/forum.php');
      return DioException(
        requestOptions: options,
        type: DioExceptionType.badResponse,
        message: 'raw message of the request',
        response: Response<dynamic>(requestOptions: options, statusCode: status, headers: Headers.fromMap(headers)),
      );
    }

    test('its details carry the cf-ray of the answer', () {
      final failure = LoadFailure.of(
        mapException(
          rejected(403, {
            'cf-mitigated': ['challenge'],
            'cf-ray': ['8f0a1b2c3d4e5f60-HKG'],
          }),
          StackTrace.current,
        ),
      );
      expect(failure.kind, LoadFailureKind.challenge);
      expect(failure.details, contains('HTTP 403, cf-ray 8f0a1b2c3d4e5f60-HKG'));

      final plain = LoadFailure.of(mapException(rejected(500, {}), StackTrace.current));
      expect(plain.details, contains('(HTTP 500)'));
    });

    test('an answer that names a header twice is still told, by the first value', () {
      // `Headers.value` throws for these: the page would get an exception in place of its failure.
      final checked = LoadFailure.of(
        mapException(
          rejected(403, {
            'cf-mitigated': ['challenge', 'challenge'],
            'cf-ray': ['8f0a1b2c3d4e5f60-HKG', '8f0a1b2c3d4e5f61-HKG'],
          }),
          StackTrace.current,
        ),
      );
      expect(checked.kind, LoadFailureKind.challenge);
      expect(checked.details, contains('HTTP 403, cf-ray 8f0a1b2c3d4e5f60-HKG'));

      final heldOff = LoadFailure.of(
        mapException(
          rejected(429, {
            'retry-after': ['30', '60'],
          }),
          StackTrace.current,
        ),
      );
      expect(heldOff.kind, LoadFailureKind.rateLimited);
      expect(heldOff.retryAfterSeconds, 30);
    });
  });
}
