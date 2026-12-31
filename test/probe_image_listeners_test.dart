// ignore_for_file: avoid_print, unused_element, unused_import

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/cache/models/models.dart';
import 'package:tsdm_client/features/homepage/bloc/homepage_bloc.dart';
import 'package:tsdm_client/features/homepage/models/models.dart';
import 'package:tsdm_client/features/homepage/widgets/widgets.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/models/models.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';
import 'package:tsdm_client/widgets/heroes.dart';

/// Answers every image with a new copy of a small PNG (the app's placeholder).
final class _Images implements HttpClientAdapter {
  final _png = File('assets/images/placeholder.png').readAsBytesSync();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromBytes(
    Uint8List.fromList(_png),
    200,
    headers: {
      Headers.contentTypeHeader: ['image/png'],
    },
  );

  @override
  void close({bool force = false}) {}
}

/// Tell the listeners one answer (an avatar not cached), and count the microtasks that took: each subscription an
/// answer is delivered to takes one at least.
Future<int> _costOfAnAnswer(ImageCacheProvider images) async {
  var microtasks = 0;
  await runZoned(
    () => images.queryUserAvatarCacheState(const ImageCacheUserAvatarRequest(username: 'Bob', imageUrl: '')),
    zoneSpecification: ZoneSpecification(
      scheduleMicrotask: (self, parent, zone, f) {
        microtasks++;
        parent.scheduleMicrotask(zone, f);
      },
    ),
  );
  return microtasks;
}

/// Make the garbage collector run until the targets of [refs] are gone, or [rounds] rounds went by (see test_257).
Future<void> _collect(Iterable<WeakReference<Object>> refs, {int rounds = 2000}) async {
  final garbage = <Uint8List>[];
  for (var i = 0; i < rounds && refs.any((e) => e.target != null); i++) {
    await Future<void>.delayed(i.isEven ? Duration.zero : const Duration(milliseconds: 1));
    garbage.add(Uint8List(1 << 20));
    if (garbage.length > 32) {
      garbage.removeAt(0);
    }
  }
}

final class _Homepage extends Cubit<HomepageState> implements HomepageBloc {
  _Homepage() : super(const HomepageState());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Big implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? s, Future<void>? c) async {
    final b = Uint8List(300 * 1024)..fillRange(0, 300 * 1024, 7);
    final png = File('assets/images/placeholder.png').readAsBytesSync();
    b.setRange(0, png.length > b.length ? b.length : png.length, png);
    return ResponseBody.fromBytes(b, 200, headers: {Headers.contentTypeHeader: ['image/png']});
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory tmp;
  late AppDatabase db;
  late ImageCacheProvider images;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    tmp = Directory.systemTemp.createTempSync('tsdm_image_listeners_');
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => call.method.startsWith('get') ? tmp.path : null,
    );
    await initCache();
  });

  tearDownAll(() => tmp.delete(recursive: true));

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    getIt
      ..registerSingleton<StorageProvider>(StorageProvider(db, {}, {}))
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty);
    images = ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _Images()));
    getIt.registerSingleton<ImageCacheProvider>(images);
  });

  tearDown(() async {
    await images.dispose();
    await getIt.reset();
    await db.close();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  test('PROBE time of an answer', () async {
    var added = 0;
    await _costOfAnAnswer(images);
    for (final n in [0, 1000, 3000]) {
      while (added < n) {
        await images.response.where((e) => e.imageId == 'x').listen((_) {}).cancel();
        added++;
      }
      Future<int> screen(int avatars) async {
        final times = <int>[];
        for (var i = 0; i < 25; i++) {
          final w = Stopwatch()..start();
          await Future.wait([
            for (var a = 0; a < avatars; a++)
              images.queryUserAvatarCacheState(ImageCacheUserAvatarRequest(username: 'Bob$a', imageUrl: '')),
          ]);
          await Future<void>.delayed(Duration.zero);
          times.add(w.elapsedMicroseconds);
        }
        times.sort();
        return times[times.length ~/ 2];
      }

      print('PROBE time n=$n one=${await screen(1)}us ten=${await screen(10)}us microtasks=${await _costOfAnAnswer(images)}');
    }
  });

  test('PROBE memory', () async {
    final big = ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _Big()));
    Future<void> gc() async {
      final garbage = <Uint8List>[];
      for (var i = 0; i < 600; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
        garbage.add(Uint8List(1 << 20));
        if (garbage.length > 32) {
          garbage.removeAt(0);
        }
      }
    }

    for (var i = 0; i < 20; i++) {
      await big.getOrMakeCache(ImageCacheGeneralRequest('https://img.example/warm_$i.png'));
    }
    await gc();
    final before = ProcessInfo.currentRss;
    for (var i = 0; i < 1000; i++) {
      final sub = big.response.where((e) => e.imageId == 'x').listen((_) {});
      await big.getOrMakeCache(ImageCacheGeneralRequest('https://img.example/big_$i.png'));
      await sub.cancel();
    }
    await gc();
    print('PROBE memory 1000 pictures of 300 KB: +${(ProcessInfo.currentRss - before) >> 20} MB');
    await big.dispose();
  });

  testWidgets('PROBE an hour on the homepage', (tester) async {
    tester.view
      ..physicalSize = const Size(1400, 1000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final homepage = _Homepage();
    Future<int> cost() async => (await tester.runAsync(() => _costOfAnAnswer(images)))!;
    await cost();
    final before = await cost();
    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider<HomepageBloc>.value(
          value: homepage,
          child: Scaffold(
            body: SingleChildScrollView(
              child: WelcomeSection(
                forumStatus: const ForumStatus.empty(),
                loggedUserInfo: null,
                swiperUrlList: [for (var i = 0; i < 10; i++) const SwiperUrl(coverUrl: '', linkUrl: '')],
              ),
            ),
          ),
        ),
      ),
    );
    final open = await cost();
    for (var i = 0; i < 900; i++) {
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 150));
    }
    print('PROBE home before=$before open=$open after900turns=${await cost()}');
    await tester.pumpWidget(const SizedBox());
    await homepage.close();
  });
}
