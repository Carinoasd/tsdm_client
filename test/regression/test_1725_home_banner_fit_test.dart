/// The swiper of the homepage: as wide as the cards around it, its pictures whole (user report: the pictures were
/// 300 wide whatever the page, and cropped).
///
/// * how many pictures stand side by side, and which ones a page has;
/// * its edges are the edges of the column, at phone and desktop widths;
/// * the first picture gives the height, one of another shape changes nothing and is shown whole on a blurred copy;
/// * it goes round by itself with two pictures too, waits while dragged and on another tab, and stays still with
///   reduced motion.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/homepage/bloc/homepage_bloc.dart';
import 'package:tsdm_client/features/homepage/models/models.dart';
import 'package:tsdm_client/features/homepage/widgets/widgets.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';

/// Only the state of the homepage matters here.
final class _Homepage extends Cubit<HomepageState> implements HomepageBloc {
  _Homepage() : super(const HomepageState());

  void scroll({required bool on}) => emit(state.copyWith(scrollSwiper: on));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The host of the pictures.
final class _Images implements HttpClientAdapter {
  final pictures = <String, Uint8List>{};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromBytes(
    pictures['${options.uri}']!,
    200,
    headers: {
      Headers.contentTypeHeader: ['image/png'],
    },
  );

  @override
  void close({bool force = false}) {}
}

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(const Color(0xFF3366CC), BlendMode.src);
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

// The shapes of the pictures of the forum: 327x218 (1.5) and 300x218 (1.38).
const _wide = 'https://example.com/wide.png';
const _narrow = 'https://example.com/narrow.png';

SwiperUrl _slide(String url) => SwiperUrl(coverUrl: url, linkUrl: '');

void main() {
  final images = _Images();
  late Directory tmp;
  late AppDatabase db;
  late _Homepage homepage;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = Directory.systemTemp.createTempSync('tsdm_home_banner_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => call.method.startsWith('get') ? tmp.path : null,
    );
    await initCache();
    images.pictures[_wide] = await _png(327, 218);
    images.pictures[_narrow] = await _png(300, 218);
  });

  tearDownAll(() => tmp.delete(recursive: true));

  setUp(() {
    homepage = _Homepage();
    db = AppDatabase(NativeDatabase.memory());
    getIt
      ..registerSingleton<StorageProvider>(StorageProvider(db, {}, {}))
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = images)),
      );
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  tearDown(() async {
    await homepage.close();
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await db.close();
  });

  /// Let the pictures built so far load (real files and decoding), within a few seconds, and what they change show.
  Future<void> settle(WidgetTester tester) async {
    bool loaded() {
      final pictures = find.byKey(const ValueKey('picture'));
      final decoded = find.descendant(
        of: pictures,
        matching: find.byWidgetPredicate((e) => e is RawImage && e.image != null),
      );
      return decoded.evaluate().length == pictures.evaluate().length;
    }

    for (var i = 0; i < 200 && !loaded(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(loaded(), isTrue, reason: 'the pictures load');
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));
  }

  /// The swiper of [slides] in a column [width] wide, a card above and one below it.
  Future<void> pump(
    WidgetTester tester,
    List<SwiperUrl> slides, {
    required double width,
    bool reducedMotion = false,
    bool load = true,
  }) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
          child: child!,
        ),
        home: BlocProvider<HomepageBloc>.value(
          value: homepage,
          child: Scaffold(
            body: SingleChildScrollView(
              child: Center(
                child: SizedBox(
                  width: width,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(key: ValueKey('above'), height: 40),
                      WelcomeSection(
                        forumStatus: const ForumStatus.empty(),
                        loggedUserInfo: null,
                        swiperUrlList: slides,
                      ),
                      const SizedBox(key: ValueKey('below'), height: 40),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (load) {
      await settle(tester);
    }
  }

  final banner = find.byKey(const ValueKey('home-banner'));

  /// The pictures in view, left to right.
  List<Rect> boxes(WidgetTester tester) {
    final view = tester.getRect(banner);
    return [
      for (final e in find.byKey(const ValueKey('tap')).evaluate())
        if (tester.getRect(find.byElementPredicate((o) => o == e)) case final rect when rect.overlaps(view.deflate(1)))
          rect,
    ]..sort((a, b) => a.left.compareTo(b.left));
  }

  /// The page marked by the dots.
  int dot(WidgetTester tester) {
    final row = find.byKey(const ValueKey('home-banner-dots'));
    final primary = Theme.of(tester.element(row)).colorScheme.primary;
    return tester
        .widgetList<Container>(find.descendant(of: row, matching: find.byType(Container)))
        .toList()
        .indexWhere((e) => (e.decoration! as BoxDecoration).color == primary);
  }

  Future<void> wait(WidgetTester tester, Duration duration) async {
    await tester.pump(duration);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
  }

  test('how many pictures stand side by side', () {
    expect(homeBannerColumns(280, 10), 1);
    expect(homeBannerColumns(360, 10), 1);
    expect(homeBannerColumns(647, 10), 1);
    expect(homeBannerColumns(648, 10), 2);
    expect(homeBannerColumns(975, 10), 2);
    expect(homeBannerColumns(976, 10), 3);
    expect(homeBannerColumns(1320, 10), 3);
    expect(homeBannerColumns(1320, 2), 2, reason: 'no more than there are');
    expect(homeBannerColumns(1320, 1), 1);
  });

  test('the last page is filled up', () {
    expect([for (var p = 0; p < 4; p++) homeBannerFirstOfPage(p, 10, 3)], [0, 3, 6, 7]);
    expect(homeBannerFirstOfPage(0, 1, 1), 0);
  });

  for (final (width, columns) in [(360.0, 1), (700.0, 2), (976.0, 3)]) {
    testWidgets('$width wide: $columns whole pictures from edge to edge', (tester) async {
      await pump(tester, [for (var i = 0; i < 10; i++) _slide(_wide)], width: width);
      final above = tester.getRect(find.byKey(const ValueKey('above')));
      final rects = boxes(tester);
      expect(rects, hasLength(columns));
      expect(rects.first.left, moreOrLessEquals(above.left));
      expect(rects.last.right, moreOrLessEquals(above.right));
      for (final rect in rects) {
        expect(rect.width / rect.height, closeTo(1.5, 0.01), reason: 'the shape of the picture');
      }
      for (final image in tester.widgetList<CachedImage>(find.byType(CachedImage))) {
        expect(image.fit, BoxFit.contain);
      }
      expect(find.byKey(const ValueKey('backdrop')), findsNothing, reason: 'no room to fill');
    });
  }

  testWidgets('a picture of another shape is whole on a blurred copy and moves nothing below', (tester) async {
    await pump(tester, [_slide(_wide), _slide(_narrow)], width: 360);
    final below = tester.getTopLeft(find.byKey(const ValueKey('below')));
    expect(tester.getSize(banner).height, closeTo(240, 0.01));

    await tester.drag(banner, const Offset(-300, 0));
    // The page snaps in place first, and brings the next picture with it.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(dot(tester), 1);
    expect(find.byKey(const ValueKey('backdrop')), findsOneWidget);
    expect(tester.widget<CachedImage>(find.byKey(const ValueKey('picture'))).fit, BoxFit.contain);
    expect(tester.getTopLeft(find.byKey(const ValueKey('below'))), below);
  });

  testWidgets('two pictures go round', (tester) async {
    await pump(tester, [_slide(_wide), _slide(_narrow)], width: 360, load: false);
    expect(dot(tester), 0);
    await wait(tester, const Duration(seconds: 4));
    expect(dot(tester), 1);
    await wait(tester, const Duration(seconds: 4));
    expect(dot(tester), 0);
  });

  testWidgets('it waits while held, then a whole interval', (tester) async {
    await pump(tester, [_slide(_wide), _slide(_narrow)], width: 360, load: false);
    await tester.pump(const Duration(seconds: 3));
    final finger = await tester.startGesture(tester.getCenter(banner));
    await finger.moveBy(const Offset(-30, 0));
    await finger.moveBy(const Offset(-10, 0));
    await wait(tester, const Duration(seconds: 9));
    expect(dot(tester), 0);
    await finger.moveBy(const Offset(40, 0));
    await finger.up();
    await tester.pump();
    await wait(tester, const Duration(seconds: 1));
    await wait(tester, const Duration(seconds: 1));
    expect(dot(tester), 0);
    await wait(tester, const Duration(seconds: 3));
    expect(dot(tester), 1);
  });

  testWidgets('it stops on another tab', (tester) async {
    await pump(tester, [_slide(_wide), _slide(_narrow)], width: 360, load: false);
    homepage.scroll(on: false);
    await tester.pump();
    await wait(tester, const Duration(seconds: 9));
    expect(dot(tester), 0);
    homepage.scroll(on: true);
    await tester.pump();
    await wait(tester, const Duration(seconds: 4));
    expect(dot(tester), 1);
  });

  testWidgets('still with reduced motion, and with one page', (tester) async {
    await pump(tester, [_slide(_wide), _slide(_narrow)], width: 360, reducedMotion: true, load: false);
    await wait(tester, const Duration(seconds: 9));
    expect(dot(tester), 0);

    await pump(tester, [_slide(_wide)], width: 360, load: false);
    await wait(tester, const Duration(seconds: 9));
    expect(find.byKey(const ValueKey('home-banner-dots')), findsNothing);
  });
}
