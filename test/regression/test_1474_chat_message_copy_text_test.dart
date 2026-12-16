/// The text of a private message can be selected and copied: a long press on its bubble (a secondary tap on desktop)
/// opens the dialog to select and copy it, for the messages of the other member and the reader's own alike. The text
/// keeps its lines, "copy all" copies it and tells so. Links and pictures in the bubble keep their own gestures: a tap
/// opens them, a long press (a secondary tap on desktop) shows their own sheet, never the dialog. A message without
/// text (a picture alone) has nothing to copy and takes no gesture. A screen reader on a phone gets the long press,
/// named "copy text"; on desktop the bubble stays its text, the secondary tap being no action of a screen reader.
///
/// Before, the bubble took no gesture at all: a code, an address or a name sent in a message had to be typed again.
///
/// The host is a desktop: [debugMobileLinkGestureOverride] makes the content take a phone's gestures. Synthetic
/// messages; the picture is served by a fake host: no network.
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/chat/models/models.dart';
import 'package:tsdm_client/features/chat/widgets/chat_message_card.dart';
import 'package:tsdm_client/features/image/utils/image_sizes.dart';
import 'package:tsdm_client/features/image/widgets/post_image.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/html/link_gesture_recognizer.dart';
import 'package:tsdm_client/widgets/munched_html.dart';

import 'a11y_harness.dart';

const _picture = 'https://img.example/a.png';
const _thread = '$baseUrl/forum.php?mod=viewthread&tid=1000';
const _external = 'https://example.com/page';

/// A message of Bob (1001) to the reader, Alice (1000).
ChatMessage _fromBob(String html) =>
    ChatMessage(author: 'Bob', authorUid: '1001', authorAvatarUrl: null, message: html, dateTime: null);

/// A message the reader, Alice (1000), sent.
ChatMessage _fromAlice(String html) =>
    ChatMessage(author: 'Alice', authorUid: '1000', authorAvatarUrl: null, message: html, dateTime: null);

/// The account in use: Alice.
final class _Auth extends Fake implements AuthenticationRepository {
  @override
  UserLoginInfo? get currentUser => const UserLoginInfo(username: 'Alice', uid: 1000);
}

/// The picture host: [_picture] is [png], anything else is missing.
final class _PictureHost implements HttpClientAdapter {
  _PictureHost(this.png);

  final Uint8List png;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.host != 'img.example' || options.uri.path != '/a.png') {
      return ResponseBody.fromString('', 404);
    }
    return ResponseBody(
      Stream.value(png),
      200,
      headers: {
        Headers.contentTypeHeader: ['image/png'],
        Headers.contentLengthHeader: ['${png.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Real work (the database, the picture host, decoding) and frames, until [until] holds.
Future<void> _settle(WidgetTester tester, {bool Function()? until, int rounds = 40}) async {
  await tester.runAsync(() async {
    for (var i = 0; i < rounds; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 15));
      await tester.pump(const Duration(milliseconds: 15));
      if (i > 1 && (until?.call() ?? true)) {
        return;
      }
    }
  });
  await tester.pump();
}

/// A page pushed or a sheet or a dialog shown: its transition.
Future<void> _shown(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump();
}

void main() {
  late Directory tmp;
  late Uint8List png;
  late AppDatabase db;
  late SettingsRepository settings;
  late ImageCacheProvider images;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
    tmp = Directory.systemTemp.createTempSync('tsdm_1474_');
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
    // A picture of 120 x 90: not an icon, a tap opens the gallery.
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 120, 90), Paint()..color = const Color(0xFF3366CC));
    final image = await recorder.endRecording().toImage(120, 90);
    png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    image.dispose();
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
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty);
    images = ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _PictureHost(png)));
    getIt.registerSingleton<ImageCacheProvider>(images);
    await settings.init();
    ImageSizes.clear();
    debugMobileLinkGestureOverride = true;
  });

  tearDown(() async {
    debugMobileLinkGestureOverride = null;
    await images.dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  /// What the clipboard was given.
  late List<String> copied;

  /// Where the page went: the thread opened, the gallery.
  late List<String> opened;

  /// The links handed to the browser.
  late List<String> launched;

  /// [messages] on the conversation page of Alice.
  Future<void> pumpMessages(WidgetTester tester, List<ChatMessage> messages) async {
    copied = [];
    opened = [];
    launched = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    for (final name in ['plugins.flutter.io/url_launcher', 'plugins.flutter.io/url_launcher_linux']) {
      final channel = MethodChannel(name);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'launch') {
          launched.add((call.arguments as Map)['url'] as String);
        }
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    }
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: ListView(children: [for (final m in messages) ChatMessageCard(m)]),
          ),
        ),
        GoRoute(
          path: ScreenPaths.threadV1,
          name: ScreenPaths.threadV1,
          builder: (_, state) {
            opened.add('thread ${state.uri.queryParameters['tid']}');
            return const Scaffold(body: Text('the thread'));
          },
        ),
        GoRoute(
          path: ScreenPaths.imageDetail,
          name: ScreenPaths.imageDetail,
          builder: (_, _) {
            opened.add('gallery');
            return const Scaffold(body: Text('the gallery'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      RepositoryProvider<AuthenticationRepository>.value(
        value: _Auth(),
        child: TranslationProvider(
          child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
        ),
      ),
    );
    await _settle(tester);
  }

  /// The center of [text] where it is painted.
  Offset centerOf(WidgetTester tester, String text) {
    final range = find.textRange.ofSubstring(text).evaluate().single;
    final boxes = range.renderObject.getBoxesForSelection(
      TextSelection(baseOffset: range.textRange.start, extentOffset: range.textRange.end),
    );
    return range.renderObject.localToGlobal(boxes.first.toRect().center);
  }

  Future<void> longPressAt(WidgetTester tester, Offset position) async {
    final gesture = await tester.startGesture(position);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    await gesture.up();
    await _shown(tester);
  }

  Future<void> secondaryTapAt(WidgetTester tester, Offset position) async {
    await tester.tapAt(position, buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await _shown(tester);
  }

  /// The bubble around [content].
  Finder bubbleOf(Finder content) => find.ancestor(of: content, matching: find.byType(DecoratedBox)).first;

  Finder copyDialog() => find.text(t.copyDialog.copySelectTitle);

  /// The text the dialog offers to select.
  String dialogText(WidgetTester tester) => tester
      .widget<SelectableText>(find.descendant(of: find.byType(AlertDialog), matching: find.byType(SelectableText)))
      .data!;

  Future<void> closeDialog(WidgetTester tester) async {
    Navigator.of(tester.element(copyDialog())).pop();
    await _shown(tester);
  }

  group('on a phone, a long press on the bubble', () {
    testWidgets("the other member's message: its text to select, copied whole with the copied notice", (tester) async {
      await pumpMessages(tester, [_fromBob('<div>code <b>1234</b></div>')]);
      await longPressAt(tester, centerOf(tester, 'code'));
      expect(copyDialog(), findsOneWidget, reason: 'a long press on the bubble opens the dialog');
      expect(dialogText(tester), 'code 1234', reason: 'the text of the message, not its html');
      expect(copied, isEmpty, reason: 'nothing is copied before it is asked');

      await tester.tap(find.text(t.copyDialog.copyAll));
      await _shown(tester);
      expect(copied, ['code 1234']);
      expect(find.text(t.general.copiedToClipboard), findsOneWidget);
      expect(copyDialog(), findsNothing, reason: 'the dialog closes once copied');
    });

    testWidgets("the reader's own message too, its lines kept", (tester) async {
      await pumpMessages(tester, [_fromAlice('line one<br />\r\nline two')]);
      final bubble = tester.widget<DecoratedBox>(bubbleOf(find.byType(MunchedHtml)));
      expect(
        (bubble.decoration as BoxDecoration).color,
        Theme.of(tester.element(find.byType(MunchedHtml))).colorScheme.primaryContainer,
        reason: "shown as the reader's own message",
      );
      await longPressAt(tester, centerOf(tester, 'line two'));
      expect(copyDialog(), findsOneWidget);
      expect(dialogText(tester), 'line one\nline two', reason: 'a message of two lines is not copied as one');
    });

    testWidgets('a message of the app API without its html: the characters sent, not their escapes', (tester) async {
      final message = ChatMessage.fromApi({
        'fromuid': 1001,
        'from': 'Bob',
        'message': 'a <b> & c\nline 2',
      }, timeOffset: 8);
      await pumpMessages(tester, [message!]);
      await longPressAt(tester, centerOf(tester, 'line 2'));
      expect(dialogText(tester), 'a <b> & c\nline 2');
    });

    testWidgets('a link keeps its own: a tap opens it, a long press shows what it is; no dialog', (tester) async {
      await pumpMessages(tester, [_fromBob('see <a href="$_thread">the thread</a> now')]);
      await longPressAt(tester, centerOf(tester, 'the thread'));
      expect(find.text(t.urlInfoBottomSheet.title), findsOneWidget, reason: "the link's own sheet");
      expect(copyDialog(), findsNothing);
      expect(opened, isEmpty, reason: 'a long press opens nothing');
      Navigator.of(tester.element(find.text(t.urlInfoBottomSheet.title))).pop();
      await _shown(tester);

      await tester.tapAt(centerOf(tester, 'the thread'));
      await _shown(tester);
      expect(opened, ['thread 1000'], reason: 'a tap opens the link once');
      expect(copyDialog(), findsNothing);
      expect(copied, isEmpty);
    });

    testWidgets('a picture keeps its own: a tap opens the gallery, a long press the image sheet; no dialog', (
      tester,
    ) async {
      await pumpMessages(tester, [_fromBob('look <img src="$_picture" />')]);
      await _settle(tester, until: () => ImageSizes.of(_picture) != null);
      final picture = find.byType(PostImage);
      expect(picture, findsOneWidget);

      await longPressAt(tester, tester.getCenter(picture));
      expect(find.text(t.imageBottomSheet.title), findsOneWidget, reason: "the picture's own sheet");
      expect(copyDialog(), findsNothing);
      Navigator.of(tester.element(find.text(t.imageBottomSheet.title))).pop();
      await _shown(tester);

      await tester.tapAt(tester.getCenter(picture));
      await _shown(tester);
      expect(opened, ['gallery']);
      expect(copyDialog(), findsNothing);
    });

    testWidgets('a picture alone: nothing to copy, the bubble takes no long press', (tester) async {
      await pumpMessages(tester, [_fromBob('<img src="$_picture" />')]);
      await _settle(tester, until: () => ImageSizes.of(_picture) != null);
      // On the bubble beside the picture, not on it.
      await longPressAt(tester, tester.getRect(bubbleOf(find.byType(MunchedHtml))).topLeft + const Offset(6, 6));
      expect(copyDialog(), findsNothing);
      expect(find.text(t.imageBottomSheet.title), findsNothing);
    });

    testWidgets('a screen reader: the long press of the message is named "copy text" and opens the dialog', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        await pumpMessages(tester, [_fromBob('code 1234')]);
        final node = tester.getSemantics(find.byType(MunchedHtml));
        expect(node, isSemantics(hasLongPressAction: true, onLongPressHint: t.postCard.copyText));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

        node.owner!.performAction(node.id, SemanticsAction.longPress);
        await _shown(tester);
        expect(copyDialog(), findsOneWidget);
        expect(dialogText(tester), 'code 1234');
        await closeDialog(tester);
      } finally {
        // Disposed within the test: the test checks that no handle is left before its tear-downs run.
        handle.dispose();
      }
    });
  });

  group('on desktop', () {
    setUp(() => debugMobileLinkGestureOverride = false);

    testWidgets("a secondary tap on the bubble opens the dialog; on a link, the link's own sheet", (tester) async {
      await pumpMessages(tester, [_fromBob('see <a href="$_thread">the thread</a> now')]);
      await secondaryTapAt(tester, centerOf(tester, 'now'));
      expect(copyDialog(), findsOneWidget);
      expect(dialogText(tester), 'see the thread ($_thread) now');
      await closeDialog(tester);

      await secondaryTapAt(tester, centerOf(tester, 'the thread'));
      expect(find.text(t.urlInfoBottomSheet.title), findsOneWidget);
      expect(copyDialog(), findsNothing);
      expect(opened, isEmpty);
    });

    testWidgets('a link held down opens once, the dialog does not come over it', (tester) async {
      // A link opens as soon as it is pressed on desktop. A link of the app pushes its page, which cancels the touch;
      // one for the browser does not: a long press of the bubble would then open the dialog too.
      await pumpMessages(tester, [_fromBob('see <a href="$_external">the page</a> now')]);
      await longPressAt(tester, centerOf(tester, 'the page'));
      expect(launched, [_external]);
      expect(copyDialog(), findsNothing);
    });

    testWidgets('a screen reader finds no tap on the bubble: a secondary tap is none of its actions', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await pumpMessages(tester, [_fromBob('code 1234')]);
        // The card reads as before: no node taking a tap that says nothing of what it is (the rule of test_990), no
        // long press.
        await expectLater(tester, meetsGuideline(const A11yTapRoles([])));
        expect(tester.getSemantics(find.byType(MunchedHtml)), isSemantics(hasLongPressAction: false));
      } finally {
        // Disposed within the test: the test checks that no handle is left before its tear-downs run.
        handle.dispose();
      }
    });

    testWidgets("a secondary tap on a picture is the picture's", (tester) async {
      await pumpMessages(tester, [_fromBob('look <img src="$_picture" />')]);
      await _settle(tester, until: () => ImageSizes.of(_picture) != null);
      await secondaryTapAt(tester, tester.getCenter(find.byType(PostImage)));
      expect(find.text(t.imageBottomSheet.title), findsOneWidget);
      expect(copyDialog(), findsNothing);
    });
  });
}
