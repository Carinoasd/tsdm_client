/// U5: in the picture viewer, the controls hidden with the chrome leave the focus.
///
/// What the member met on a desktop: a tap on the picture hid the bar on top and the previous and next buttons from
/// the eye and the pointer only. Tab still walked to them, with no focus ring to be seen, and Enter pressed the button
/// unseen (Close left the viewer); a button focused when the chrome hid kept the focus.
///
/// Pinned here: hidden, Tab and Shift+Tab reach none of them and the arrow keys still turn the pages; a button focused
/// when the chrome hides hands the focus to the keys of the pages, where Enter presses nothing; shown again, nothing
/// jumps (the focus stays there) and Tab reaches the buttons again. On a picture that failed, Next reached by Tab past
/// the retry hands the focus to the keys of the pages too, not back to the retry: Enter asks for nothing again.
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

/// Answers the same picture for every url but the [missing] ones, which it answers 404, and counts the requests;
/// nothing leaves the test.
final class _ImageServer implements HttpClientAdapter {
  /// Urls of the pictures the host does not have.
  final missing = <String>{};

  final _requests = <String>[];

  /// How many times the picture at [url] was asked for.
  int requestsOf(String url) => _requests.where((e) => e == url).length;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    final url = '${uri.scheme}://${uri.host}${uri.path}';
    _requests.add(url);
    if (missing.contains(url)) {
      return ResponseBody.fromString('', 404);
    }
    return ResponseBody.fromBytes(
      _png,
      200,
      headers: {
        Headers.contentTypeHeader: ['image/png'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const ValueKey<String> _loading = ValueKey('image-gallery-loading');
const ValueKey<String> _close = ValueKey('image-gallery-close');
const ValueKey<String> _next = ValueKey('image-gallery-next');
const ValueKey<String> _retry = ValueKey('image-gallery-retry');

/// Every control of the chrome: the buttons of the bar on top, the previous and next buttons.
final Finder _chrome = find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      const {
        'image-gallery-close',
        'image-gallery-save',
        'image-gallery-save-all',
        'image-gallery-share',
        'image-gallery-more',
        'image-gallery-previous',
        'image-gallery-next',
      }.contains((widget.key! as ValueKey<String>).value),
);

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

/// Whether the focus is in a widget [target] finds.
bool _focusedIn(Finder target) {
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

/// Whether the focus is on the node taking the keys that turn the pages.
bool _onPagingKeys() => FocusManager.instance.primaryFocus?.debugLabel == 'image gallery paging keys';

void main() {
  late Directory tmp;
  late AppDatabase db;
  late SettingsRepository settings;
  late _ImageServer server;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
    tmp = Directory.systemTemp.createTempSync('tsdm_gallery_chrome_focus_');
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
    server = _ImageServer();
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = server)),
      );
    await settings.init();
    // A desktop, with the previous and next buttons, whatever the machine running the tests.
    HardwareKeyboardPresence.touchPlatformOverride = false;
  });

  tearDown(() async {
    HardwareKeyboardPresence.touchPlatformOverride = null;
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  /// A home page opening the viewer of the three pictures at the second one, under the back key of the app.
  Future<void> pumpGallery(WidgetTester tester) async {
    final router = GoRouter(
      observers: [popupRouteObserver, routeObserver],
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => openImageGallery(context, _pictures, 1),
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
    expect(find.byKey(_next), findsOneWidget, reason: 'a desktop: the previous and next buttons');
  }

  String counter(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('image-gallery-counter'))).data!;

  String counterAt(int index) => t.imageGallery.counter(index: index, total: _pictures.length);

  bool galleryOnTop(WidgetTester tester) => ModalRoute.of(tester.element(find.byType(ImageGalleryPage)))!.isCurrent;

  /// Whether the bar on top is shown, by its opacity.
  bool chromeShown(WidgetTester tester) =>
      tester
          .widget<AnimatedOpacity>(find.ancestor(of: find.byKey(_close), matching: find.byType(AnimatedOpacity)).first)
          .opacity ==
      1;

  /// A tap on the picture shown ([page]), which shows or hides the chrome.
  Future<void> tapPicture(WidgetTester tester, int page) async {
    await tester.tap(find.byKey(ValueKey('image-gallery-page-$page')));
    // A single tap waits to be sure it is not a double one.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  /// The page turned (or not) by [action], and the picture it shows loaded.
  Future<void> turned(WidgetTester tester, Future<void> Function() action) async {
    await action();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _settle(tester);
  }

  /// Tab from where the focus is to the control [key], as a member does.
  Future<void> tabTo(WidgetTester tester, ValueKey<String> key) async {
    for (var tabs = 0; !_focusedIn(find.byKey(key)); tabs++) {
      expect(tabs, lessThan(10), reason: 'Tab reaches $key');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
  }

  testWidgets('hidden, Tab and Shift+Tab reach none of the controls; the arrows still turn the pages', (tester) async {
    await pumpGallery(tester);
    await tapPicture(tester, 1);
    expect(chromeShown(tester), isFalse);

    for (var i = 0; i < 8; i++) {
      final backwards = i >= 4;
      if (backwards) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      if (backwards) {
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      }
      await tester.pump();
      expect(_focusedIn(_chrome), isFalse, reason: '${backwards ? 'Shift+Tab' : 'Tab'}: no hidden control takes it');
    }

    await turned(tester, () => tester.sendKeyEvent(LogicalKeyboardKey.arrowRight));
    expect(counter(tester), counterAt(3), reason: 'the arrows still turn the pages');
    expect(galleryOnTop(tester), isTrue);
  });

  testWidgets('Close focused when the chrome hides hands the focus to the keys of the pages; shown again, it stays', (
    tester,
  ) async {
    await pumpGallery(tester);
    await tabTo(tester, _close);
    await tapPicture(tester, 1);
    expect(_focusedIn(_chrome), isFalse, reason: 'the hidden Close lets the focus go');
    expect(_onPagingKeys(), isTrue, reason: 'to the keys of the pages');

    await turned(tester, () => tester.sendKeyEvent(LogicalKeyboardKey.enter));
    expect(galleryOnTop(tester), isTrue, reason: 'Enter pressed no hidden Close');
    expect(counter(tester), counterAt(2));
    await turned(tester, () => tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft));
    expect(counter(tester), counterAt(1), reason: 'the arrows turn the pages');

    await tapPicture(tester, 0);
    expect(chromeShown(tester), isTrue);
    expect(_onPagingKeys(), isTrue, reason: 'shown again, nothing jumps');
    await tabTo(tester, _close);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Next focused when the chrome hides: Enter turns no page', (tester) async {
    await pumpGallery(tester);
    await tabTo(tester, _next);
    await tapPicture(tester, 1);
    expect(_onPagingKeys(), isTrue, reason: 'the hidden Next lets the focus go to the keys of the pages');

    await turned(tester, () => tester.sendKeyEvent(LogicalKeyboardKey.enter));
    expect(counter(tester), counterAt(2), reason: 'Enter pressed no hidden Next');
    await turned(tester, () => tester.sendKeyEvent(LogicalKeyboardKey.pageDown));
    expect(counter(tester), counterAt(3));
    expect(galleryOnTop(tester), isTrue);
  });

  testWidgets('a picture that failed: Next reached past its retry hands the focus to the keys, Enter retries nothing', (
    tester,
  ) async {
    server.missing.add(_pictures[1].url);
    await pumpGallery(tester);
    expect(find.byKey(_retry), findsOneWidget, reason: 'the picture shown failed: "failed, tap to retry"');
    for (var tabs = 0; !_focusedIn(find.byKey(_retry)); tabs++) {
      expect(tabs, lessThan(12), reason: 'Tab reaches the retry');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    for (var tabs = 0; !_focusedIn(find.byKey(_next)); tabs++) {
      expect(tabs, lessThan(12), reason: 'Tab goes on past the retry to Next');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }

    // A tap on the picture's place clear of the retry in its middle, and of the previous and next buttons beside it.
    final page = tester.getRect(find.byKey(const ValueKey('image-gallery-page-1')));
    final retry = tester.getRect(find.byKey(_retry));
    final at = Offset(page.center.dx, (retry.bottom + page.bottom) / 2);
    expect(retry.contains(at), isFalse);
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(chromeShown(tester), isFalse);
    expect(_focusedIn(find.byKey(_retry)), isFalse, reason: 'the hidden Next hands the focus back to no retry');
    expect(_onPagingKeys(), isTrue, reason: 'but to the keys of the pages');

    final asked = server.requestsOf(_pictures[1].url);
    await turned(tester, () => tester.sendKeyEvent(LogicalKeyboardKey.enter));
    expect(server.requestsOf(_pictures[1].url), asked, reason: 'Enter asks for nothing again: it retries nothing');
    expect(counter(tester), counterAt(2), reason: 'nor turns a page');
    expect(find.byKey(_retry), findsOneWidget);
    expect(galleryOnTop(tester), isTrue);
    expect(tester.takeException(), isNull);
  });
}
