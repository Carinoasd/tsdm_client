/// The picture viewer turns its pages without a drag (read-7):
///
/// 1. Left / Right and Page Up / Page Down turn the pages, never past an end; zoomed in they do nothing; Esc stays
///    the back key of the app and closes the viewer;
/// 2. on a touch platform the keys work once a hardware keyboard is in use, and no buttons show;
/// 3. on a desktop, with more than one picture, a previous and a next button (with their tooltips) turn the pages,
///    each one gone at its end and hidden with the bar on top; none with one picture. Pressed from the keyboard, the
///    focus stays on them (at an end, on the other one or the keys of the pages); over a white picture they stand out
///    at 3:1 at least.
///
/// Synthetic pictures only: no network.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/image/models/gallery_image.dart';
import 'package:tsdm_client/features/image/view/image_gallery_page.dart';
import 'package:tsdm_client/features/keyboard/utils/hardware_keyboard_presence.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/app_routes.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/widgets/desktop_back_handler.dart';

final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

const _pictures = [
  GalleryImage('https://img.example/a.png'),
  GalleryImage('https://img.example/b.png'),
  GalleryImage('https://img.example/c.png'),
];

/// Answers the same picture for every url; nothing leaves the test.
final class _ImageServer implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromBytes(
    _png,
    200,
    headers: {
      Headers.contentTypeHeader: ['image/png'],
    },
  );

  @override
  void close({bool force = false}) {}
}

const ValueKey<String> _loading = ValueKey('image-gallery-loading');
const ValueKey<String> _previous = ValueKey('image-gallery-previous');
const ValueKey<String> _next = ValueKey('image-gallery-next');

/// Let the real work (the cache, decoding) and the frames go on until the picture shown is there.
Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (var i = 0; i < 60; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 15));
      await tester.pump(const Duration(milliseconds: 15));
      if (i > 1 && find.byKey(_loading).evaluate().isEmpty) {
        return;
      }
    }
  });
  await tester.pump();
}

void main() {
  late Directory tmp;
  late AppDatabase db;
  late SettingsRepository settings;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
    tmp = Directory.systemTemp.createTempSync('tsdm_gallery_paging_');
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => switch (call.method) {
        'getApplicationCachePath' || 'getApplicationCacheDirectory' => '${tmp.path}/cache',
        'getApplicationSupportPath' || 'getApplicationSupportDirectory' => '${tmp.path}/support',
        'getTemporaryPath' || 'getTemporaryDirectory' => '${tmp.path}/tmp',
        'getApplicationDocumentsPath' || 'getApplicationDocumentsDirectory' => '${tmp.path}/docs',
        _ => null,
      },
    );
    await initCache();
  });

  tearDownAll(() => tmp.delete(recursive: true));

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _ImageServer())),
      );
    await settings.init();
    // A desktop unless a test says otherwise, whatever the machine running the tests.
    HardwareKeyboardPresence.touchPlatformOverride = false;
  });

  tearDown(() async {
    HardwareKeyboardPresence.touchPlatformOverride = null;
    HardwareKeyboardPresence.seen.value = false;
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  /// A home page opening the viewer of [images] at [index], under the back key of the app.
  Future<void> pumpGallery(WidgetTester tester, List<GalleryImage> images, {int index = 0}) async {
    final router = GoRouter(
      observers: [popupRouteObserver, routeObserver],
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => openImageGallery(context, images, index),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        ImageGalleryRoute(),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => DesktopBackHandler(child: child ?? const SizedBox.shrink()),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);
    expect(find.byType(ImageGalleryPage), findsOneWidget);
  }

  String counter(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('image-gallery-counter'))).data!;

  /// The page turned (or not) by [action], and the picture it shows loaded.
  Future<void> turned(WidgetTester tester, Future<void> Function() action) async {
    await action();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) => turned(tester, () => tester.sendKeyEvent(key));

  Future<void> doubleTap(WidgetTester tester, int page) async {
    final finder = find.byKey(ValueKey('image-gallery-page-$page'));
    await tester.tap(finder);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  group('1. the keys', () {
    testWidgets('Left / Right and Page Up / Page Down turn the pages, never past an end', (tester) async {
      await pumpGallery(tester, _pictures);
      expect(counter(tester), '1 / 3');

      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(counter(tester), '2 / 3');
      await press(tester, LogicalKeyboardKey.arrowLeft);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(counter(tester), '1 / 3', reason: 'no page before the first one');

      await press(tester, LogicalKeyboardKey.pageDown);
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(counter(tester), '3 / 3');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(counter(tester), '3 / 3', reason: 'no page after the last one');
      await press(tester, LogicalKeyboardKey.pageUp);
      expect(counter(tester), '2 / 3');
      expect(find.byType(ImageGalleryPage), findsOneWidget);
    });

    testWidgets('zoomed in, the keys turn no page; zoomed out again, they do', (tester) async {
      await pumpGallery(tester, _pictures);
      await doubleTap(tester, 0);
      final zoom = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!;
      expect(zoom.value.getMaxScaleOnAxis(), greaterThan(2));

      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.pageDown);
      expect(counter(tester), '1 / 3');

      await doubleTap(tester, 0);
      expect(zoom.value.getMaxScaleOnAxis(), closeTo(1, 0.01));
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(counter(tester), '2 / 3');
    });

    testWidgets('Esc is still the back key of the app: it closes the viewer', (tester) async {
      await pumpGallery(tester, _pictures);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ImageGalleryPage), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });
  });

  group('2. a touch platform', () {
    testWidgets('the keys work once a hardware keyboard is in use; no buttons', (tester) async {
      HardwareKeyboardPresence.touchPlatformOverride = true;
      await pumpGallery(tester, _pictures);
      expect(find.byKey(_next), findsNothing, reason: 'a phone swipes');

      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(counter(tester), '1 / 3', reason: 'no keyboard in use: the keys are not the shortcuts');

      HardwareKeyboardPresence.seen.value = true;
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(counter(tester), '2 / 3');
      expect(find.byKey(_previous), findsNothing);
      expect(find.byKey(_next), findsNothing);
    });
  });

  group('3. the buttons on a desktop', () {
    testWidgets('previous and next turn the pages, each one gone at its end, with their tooltips', (tester) async {
      await pumpGallery(tester, _pictures);
      expect(find.byKey(_previous), findsNothing, reason: 'the first picture');
      expect(find.byTooltip(t.imageGallery.next), findsOneWidget);

      await turned(tester, () => tester.tap(find.byKey(_next)));
      expect(counter(tester), '2 / 3');
      expect(find.byTooltip(t.imageGallery.previous), findsOneWidget);
      expect(find.byKey(_next), findsOneWidget);

      await turned(tester, () => tester.tap(find.byKey(_next)));
      expect(counter(tester), '3 / 3');
      expect(find.byKey(_next), findsNothing, reason: 'the last picture');

      await turned(tester, () => tester.tap(find.byKey(_previous)));
      expect(counter(tester), '2 / 3');
    });

    /// Whether the focus is in the widget [target] finds.
    bool focusedIn(Finder target) {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) {
        return false;
      }
      final targets = target.evaluate().toSet();
      var found = targets.contains(focused);
      if (!found) {
        focused.visitAncestorElements((element) {
          found = targets.contains(element);
          return !found;
        });
      }
      return found;
    }

    /// Tab from the start of the viewer to the button [key], through the bar on top as a member does.
    Future<void> tabTo(WidgetTester tester, ValueKey<String> key) async {
      for (var tabs = 0; !focusedIn(find.byKey(key)); tabs++) {
        expect(tabs, lessThan(10), reason: 'Tab reaches $key');
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
    }

    bool galleryOnTop(WidgetTester tester) => ModalRoute.of(tester.element(find.byType(ImageGalleryPage)))!.isCurrent;

    testWidgets('from the keyboard: Enter turns page after page, the focus stays on the paging buttons', (
      tester,
    ) async {
      await pumpGallery(tester, _pictures);
      await tabTo(tester, _next);

      await turned(tester, () => tester.sendKeyEvent(LogicalKeyboardKey.enter));
      expect(counter(tester), '2 / 3');
      expect(focusedIn(find.byKey(_next)), isTrue, reason: 'the button pressed keeps the focus');

      await turned(tester, () => tester.sendKeyEvent(LogicalKeyboardKey.enter));
      expect(counter(tester), '3 / 3');
      expect(find.byKey(_next), findsNothing);
      expect(focusedIn(find.byKey(_previous)), isTrue, reason: 'gone at its end, it hands the focus to the other one');

      await turned(tester, () => tester.sendKeyEvent(LogicalKeyboardKey.enter));
      expect(counter(tester), '2 / 3');
      expect(galleryOnTop(tester), isTrue, reason: 'no button of the bar was pressed');
      await turned(tester, () => tester.sendKeyEvent(LogicalKeyboardKey.enter));
      expect(counter(tester), '1 / 3');
      expect(focusedIn(find.byKey(_next)), isTrue);

      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(counter(tester), '2 / 3', reason: 'the arrows still turn the pages');
      expect(galleryOnTop(tester), isTrue);
    });

    testWidgets('two pictures: the button gone at its end leaves the focus to the keys of the pages', (tester) async {
      await pumpGallery(tester, _pictures.take(2).toList());
      await tabTo(tester, _next);

      await turned(tester, () => tester.sendKeyEvent(LogicalKeyboardKey.enter));
      expect(counter(tester), '2 / 2');
      await turned(tester, () => tester.sendKeyEvent(LogicalKeyboardKey.enter));
      expect(counter(tester), '2 / 2');
      expect(galleryOnTop(tester), isTrue, reason: 'Enter presses no button of the bar');
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(counter(tester), '1 / 2');
    });

    testWidgets('zoomed in, a button still turns the page, and the picture left goes back to its fit', (tester) async {
      await pumpGallery(tester, _pictures);
      await doubleTap(tester, 0);
      final zoom = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!;
      expect(zoom.value.getMaxScaleOnAxis(), greaterThan(2));

      await turned(tester, () => tester.tap(find.byKey(_next)));
      expect(counter(tester), '2 / 3');
      expect(zoom.value.getMaxScaleOnAxis(), closeTo(1, 0.01));
    });

    testWidgets('a tap on the picture hides them with the bar on top', (tester) async {
      await pumpGallery(tester, _pictures, index: 1);
      await tester.tap(find.byKey(const ValueKey('image-gallery-page-1')));
      // A single tap waits to be sure it is not a double one.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      for (final key in [_previous, _next]) {
        final opacity = tester.widget<AnimatedOpacity>(
          find.ancestor(of: find.byKey(key), matching: find.byType(AnimatedOpacity)).first,
        );
        expect(opacity.opacity, 0, reason: '$key');
        final ignore = tester.widget<IgnorePointer>(
          find.ancestor(of: find.byKey(key), matching: find.byType(IgnorePointer)).first,
        );
        expect(ignore.ignoring, isTrue, reason: '$key');
      }
    });

    testWidgets('over a white picture they stand out at 3:1 at least, hovered, focused or pressed as well', (
      tester,
    ) async {
      await pumpGallery(tester, _pictures);
      final style = tester.widget<IconButton>(find.byKey(_next)).style!;
      for (final states in [
        <WidgetState>{},
        {WidgetState.hovered},
        {WidgetState.focused},
        {WidgetState.pressed},
      ]) {
        // The fill and the overlay of the state over the brightest picture, against the white icon.
        final shown = Color.alphaBlend(
          style.overlayColor?.resolve(states) ?? Colors.transparent,
          Color.alphaBlend(style.backgroundColor!.resolve(states)!, Colors.white),
        );
        expect(1.05 / (shown.computeLuminance() + 0.05), greaterThanOrEqualTo(3), reason: '$states');
      }
    });

    testWidgets('one picture: no buttons', (tester) async {
      await pumpGallery(tester, _pictures.take(1).toList());
      expect(counter(tester), '1 / 1');
      expect(find.byKey(_previous), findsNothing);
      expect(find.byKey(_next), findsNothing);
    });
  });
}
