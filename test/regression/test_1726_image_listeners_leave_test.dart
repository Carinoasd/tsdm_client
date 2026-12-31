/// Nothing of an image or an avatar stays behind once its widget is gone (user report: the app stutters after it was
/// open for a while on the desktop).
///
/// `ImageCacheProvider.response` was `BehaviorSubject.asBroadcastStream()`, which stays subscribed to the subject after
/// its last listener left. Every image and avatar built since the start of the app was still told each answer, and
/// held the bytes of the answer replayed to it when it was built:
///
/// * an answer costs the same however many images and avatars were shown before;
/// * the bytes of an answer are not held by listeners that left;
/// * a new listener still gets the latest answer first;
/// * the authentication status, listened to by pages and reply bars, is the stream of its subject as well.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/cache/models/models.dart';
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

  testWidgets('an answer costs the same after hundreds of images and avatars were shown', (tester) async {
    Future<int> cost() async => (await tester.runAsync(() => _costOfAnAnswer(images)))!;

    // The first one opens the database.
    await cost();
    final before = await cost();
    for (var i = 0; i < 20; i++) {
      await tester.pumpWidget(
        MaterialApp(
          home: SingleChildScrollView(
            child: Column(
              key: ValueKey(i),
              children: [
                for (var n = 0; n < 10; n++) ...[
                  HeroUserAvatar(username: 'user $n', avatarUrl: null, disableHero: true),
                  // Without an address it loads nothing, and listens like any other.
                  CachedImage('', width: 20, height: 20),
                ],
              ],
            ),
          ),
        ),
      );
    }
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    expect(find.byType(CachedImage), findsNothing);
    // 400 were shown.
    expect(await cost(), lessThan(before + 100), reason: '$before before any was shown');
  });

  test('the bytes of an answer are not held by listeners that left', () async {
    Future<WeakReference<Uint8List>> show(int i) async {
      final data = await images.getOrMakeCache(ImageCacheGeneralRequest('https://img.example/held_$i.png'));
      // An image built now: the answer is replayed to it, then it goes.
      final told = Completer<ImageCacheResponse>();
      final sub = images.response.listen(told.complete);
      expect((await told.future).imageId, 'https://img.example/held_$i.png');
      await sub.cancel();
      return WeakReference(data.toNullable()!);
    }

    final shown = [for (var i = 0; i < 5; i++) await show(i)];
    // The latest answer is kept for the next listener: one without bytes.
    await images.queryUserAvatarCacheState(const ImageCacheUserAvatarRequest(username: 'Bob', imageUrl: ''));
    await _collect(shown);
    expect([for (final e in shown) e.target?.length], everyElement(isNull));
  });

  test('a new listener gets the latest answer first, then the next ones', () async {
    await images.queryUserAvatarCacheState(const ImageCacheUserAvatarRequest(username: 'Alice', imageUrl: ''));
    for (var i = 0; i < 2; i++) {
      final told = <String>[];
      final sub = images.response.listen((e) => told.add(e.imageId));
      await pumpEventQueue();
      expect(told, ['Alice']);
      await images.queryUserAvatarCacheState(const ImageCacheUserAvatarRequest(username: 'Bob', imageUrl: ''));
      await images.queryUserAvatarCacheState(const ImageCacheUserAvatarRequest(username: 'Alice', imageUrl: ''));
      await pumpEventQueue();
      expect(told, ['Alice', 'Bob', 'Alice']);
      await sub.cancel();
    }
  });

  test('the authentication status is the stream of its subject', () async {
    final auth = AuthenticationRepository();
    addTearDown(auth.dispose);
    expect(auth.status, isA<ValueStream<AuthStatus>>());
  });
}
