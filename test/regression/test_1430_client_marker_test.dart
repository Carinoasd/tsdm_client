/// The app's requests to the forum are marked for the site in front of it (Cloudflare), which can then leave them out
/// of its browser check:
///
/// 1. every client the app builds sends `X-Tsdmapp-Client` to the forum and its own hosts (`*.tsdm39.com`), never to
///    another host,
///    and keeps one a request set itself;
/// 2. a page that failed behind the site's browser check, or on too many requests, says so in its error card instead
///    of the raw message of the request;
/// 3. the technical details of a failure carry the `cf-ray` of the site's answer, the id its admins look it up with.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/client_marker.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart' show mapException;
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/widgets/card/error_card.dart';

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

Map<String, dynamic>? _headerOf(Map<String, dynamic>? headers) {
  if (headers == null) return null;
  final key = headers.keys.where((k) => k.toLowerCase() == tsdmAppClientHeader.toLowerCase()).firstOrNull;
  return key == null ? {} : {key: headers[key]};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late SettingsRepository settings;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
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

    Widget card() => TranslationProvider(
      child: MaterialApp(
        locale: AppLocale.zhTw.flutterLocale,
        home: Scaffold(
          body: ErrorCard(
            child: TextButton(onPressed: () {}, child: const Text('retry')),
          ),
        ),
      ),
    );

    testWidgets('the error card says the site asked for a browser check', (tester) async {
      final failure = rejected(403, {
        'cf-mitigated': ['challenge'],
      });
      getIt.get<NetErrorSaver>().save(failure.message, failure: mapException(failure, StackTrace.current));
      await tester.pumpWidget(card());

      final tr = t.loadState.failure;
      expect(find.textContaining(tr.challenge.title), findsOneWidget);
      expect(find.textContaining('raw message of the request'), findsNothing);
    });

    testWidgets('the error card says too many requests were made', (tester) async {
      final failure = rejected(429, {
        'retry-after': ['30'],
      });
      getIt.get<NetErrorSaver>().save(failure.message, failure: mapException(failure, StackTrace.current));
      await tester.pumpWidget(card());

      expect(find.textContaining(t.loadState.failure.rateLimited.title), findsOneWidget);
      expect(find.textContaining('raw message of the request'), findsNothing);
    });

    testWidgets('another failure keeps the message of the request', (tester) async {
      final failure = rejected(500, {});
      getIt.get<NetErrorSaver>().save(failure.message, failure: mapException(failure, StackTrace.current));
      await tester.pumpWidget(card());

      expect(find.textContaining('raw message of the request'), findsOneWidget);
    });

    testWidgets("a card's own message wins", (tester) async {
      final failure = rejected(403, {
        'cf-mitigated': ['challenge'],
      });
      getIt.get<NetErrorSaver>().save(failure.message, failure: mapException(failure, StackTrace.current));
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: ErrorCard(
                message: 'own words',
                child: TextButton(onPressed: () {}, child: const Text('retry')),
              ),
            ),
          ),
        ),
      );
      expect(find.text('own words'), findsOneWidget);
    });
  });
}
