/// The audio player fetches its files with a client of the `dart:io` adapter on every platform, as the attachment
/// downloads do (`NetAttachmentFetcher`), not with the app's default client: on Android that one is the Kotlin client,
/// which holds the whole answer in memory, tells no progress and goes on downloading after a cancel.
///
/// Here the app's default clients (with and without a cookie) stand for the Kotlin one and record any use; a song is
/// served by a loopback server, reached only through a `dart:io` client built from the settings.
library;

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/audio_player/controller/audio_fetcher.dart';
import 'package:tsdm_client/features/audio_player/models/audio_track.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

import '../network_guard.dart';

/// The app's default client: on Android the Kotlin one. Records every request it is given.
final class _DefaultClient implements HttpClientAdapter {
  final asked = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    asked.add('${options.uri}');
    throw DioException.connectionError(requestOptions: options, reason: 'the default client was used');
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late AppDatabase db;
  late SettingsRepository settings;
  late Directory tmp;
  late _DefaultClient defaultClient;

  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('tsdm_audio_');
    // The binding answers every dart:io request with 400 through its own HttpOverrides: the network guard's (which
    // lets the loopback server through) is put back.
    final guard = HttpOverrides.current;
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = guard;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => call.method == 'getTemporaryDirectory' ? tmp.path : null,
    );
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    await settings.init();
    defaultClient = _DefaultClient();
    Dio defaultDio() => Dio()..httpClientAdapter = defaultClient;
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerFactory<NetClientProvider>(() => NetClientProvider.buildNoCookie(dio: defaultDio()))
      ..registerFactory<NetClientProvider>(
        () => NetClientProvider.buildNoCookie(dio: defaultDio()),
        instanceName: ServiceKeys.noCookie,
      );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    await getIt.reset();
    await settings.dispose();
    await db.close();
    tmp.deleteSync(recursive: true);
  });

  test('a song streams through a dart:io client, its progress told, the default client never asked', () async {
    allowLoopbackNetwork();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    // An MP3 with an ID3 tag, 64 KiB, sent in parts.
    final song = Uint8List(64 * 1024)..setAll(0, 'ID3'.codeUnits);
    final seen = <String>[];
    server.listen((req) async {
      seen.add(req.uri.path);
      req.response
        ..statusCode = 200
        ..contentLength = song.length
        ..headers.contentType = ContentType('audio', 'mpeg');
      for (var i = 0; i < song.length; i += 16 * 1024) {
        req.response.add(song.sublist(i, i + 16 * 1024));
        await req.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await req.response.close();
    });
    final track = AudioTrack(
      id: 'netease:1000',
      title: 'Alice',
      url: 'http://${InternetAddress.loopbackIPv4.address}:${server.port}/song/1000.mp3',
      source: AudioTrackSource.netease,
    );
    final progress = <double?>[];
    final file = await NetAudioFetcher().fetch(track, cancelToken: CancelToken(), onProgress: progress.add);
    expect(defaultClient.asked, isEmpty, reason: 'the Kotlin client on Android');
    expect(seen, ['/song/1000.mp3']);
    expect(File(file).readAsBytesSync(), song);
    expect(progress, isNotEmpty);
    expect(progress.whereType<double>().any((p) => p > 0 && p < 1), isTrue, reason: 'told while it comes: $progress');
    expect(progress.last, 1);
  });
}
