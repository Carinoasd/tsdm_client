/// A tap on an online storage link of a post opened the address as written, while the open chip of the row under it
/// took the extract code along: in the address for the services that read it there, copied first for the others. The
/// link is what most people tap, so the page of the service asked for a code the member had not copied.
///
/// Now the link and its mark open what the chip opens, through the same function. A share without a code, an address
/// that carries its code where the service reads it, any other link and everything outside a post's content open as
/// before, and the sheet of a long press still shows the address as written.
library;

import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/netdisk/models/netdisk_link.dart';
import 'package:tsdm_client/features/netdisk/utils/netdisk_parser.dart';
import 'package:tsdm_client/features/netdisk/utils/open_netdisk_link.dart';
import 'package:tsdm_client/features/netdisk/widgets/netdisk_row.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/html/html_muncher.dart';
import 'package:tsdm_client/utils/html/link_gesture_recognizer.dart';
import 'package:tsdm_client/utils/html/munch_options.dart';
import 'package:tsdm_client/utils/html/post_typography.dart';
import 'package:tsdm_client/widgets/munched_html.dart';
import 'package:universal_html/parsing.dart';

const _launcher = MethodChannel('plugins.flutter.io/url_launcher');

const _baidu = 'https://pan.baidu.com/s/1abc';
const _quark = 'https://pan.quark.cn/s/abc';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// What reached the platform, in order: `launch <url>` and `copy <text>`; `reported` for a tap told to the caller.
  late List<String> events;

  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  setUp(() {
    events = [];
    // Links are pressed the way a phone does: a tap opens, a long press shows the address.
    debugMobileLinkGestureOverride = true;
    messenger
      ..setMockMethodCallHandler(_launcher, (call) async {
        if (call.method == 'launch') {
          events.add('launch ${(call.arguments as Map)['url']}');
        }
        return true;
      })
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          events.add('copy ${(call.arguments as Map)['text']}');
        }
        return null;
      });
  });

  tearDown(() {
    debugMobileLinkGestureOverride = null;
    messenger
      ..setMockMethodCallHandler(_launcher, null)
      ..setMockMethodCallHandler(SystemChannels.platform, null);
  });

  /// The content of a floor ([post]) or the same html outside a post: a notice, a message.
  Widget content(String html, {bool post = true, MunchOptions options = const MunchOptions()}) {
    final body = parseHtmlDocument('<html><body>$html</body></html>').body!;
    final munched = Builder(builder: (context) => munchElement(context, body, options: options));
    return SingleChildScrollView(
      child: SizedBox(
        width: 400,
        child: post ? PostTypographyScope(typography: const PostTypography(), child: munched) : munched,
      ),
    );
  }

  Future<void> pump(
    WidgetTester tester,
    String html, {
    bool post = true,
    MunchOptions options = const MunchOptions(),
  }) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: content(html, post: post, options: options),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  /// The center of [text] where it is painted.
  Offset centerOf(WidgetTester tester, String text) {
    final range = find.textRange.ofSubstring(text).evaluate().single;
    final boxes = range.renderObject.getBoxesForSelection(
      TextSelection(baseOffset: range.textRange.start, extentOffset: range.textRange.end),
    );
    return range.renderObject.localToGlobal(boxes.first.toRect().center);
  }

  Future<void> tapLink(WidgetTester tester, String text) async {
    await tester.tapAt(centerOf(tester, text));
    await tester.pumpAndSettle();
  }

  /// Tap the open chip of the only row of the post.
  Future<void> tapOpenChip(WidgetTester tester) async {
    await tester.tap(find.widgetWithIcon(ActionChip, Icons.open_in_new));
    await tester.pumpAndSettle();
  }

  group('a tap on the link of a share in a post', () {
    testWidgets('takes the code along in the address where the service reads it there', (tester) async {
      await pump(tester, '<div>资源：<a href="$_baidu" target="_blank">点击下载</a> 提取码: abcd</div>');
      await tapLink(tester, '点击下载');
      expect(events, ['launch $_baidu?pwd=abcd']);
    });

    testWidgets('so does a link shown as its address, and an address the post only wrote as text', (tester) async {
      // What the forum makes of an address typed in a post.
      await pump(tester, '<div><a href="$_baidu" target="_blank">$_baidu</a> 提取码: abcd</div>');
      await tapLink(tester, _baidu);
      expect(events, ['launch $_baidu?pwd=abcd']);

      events.clear();
      await pump(tester, '<div>$_baidu 提取码: abcd</div>');
      await tapLink(tester, _baidu);
      expect(events, ['launch $_baidu?pwd=abcd']);
    });

    testWidgets('copies the code first where the service has no place for it in the address', (tester) async {
      await pump(tester, '<div><a href="$_quark">备用下载</a> 提取码: ab12</div>');
      await tapLink(tester, '备用下载');
      expect(events, ['copy ab12', 'launch $_quark']);

      events.clear();
      await pump(tester, '<div>https://tsdm.lanzoux.com/iAbc 密码: cd34</div>');
      await tapLink(tester, 'https://tsdm.lanzoux.com/iAbc');
      expect(events, ['copy cd34', 'launch https://tsdm.lanzoux.com/iAbc']);
    });

    testWidgets('the mark before the link opens what its text opens', (tester) async {
      await pump(tester, '<div><a href="$_baidu">点击下载</a> 提取码: abcd</div>');
      await tester.tap(find.byIcon(Icons.link));
      await tester.pumpAndSettle();
      expect(events, ['launch $_baidu?pwd=abcd']);
    });

    testWidgets('a mouse click does the same', (tester) async {
      debugMobileLinkGestureOverride = false;
      await pump(tester, '<div><a href="$_quark">备用下载</a> 提取码: ab12</div>');
      await tapLink(tester, '备用下载');
      expect(events, ['copy ab12', 'launch $_quark']);
    });

    testWidgets('the same share written twice, its code beside one of them: both links take it', (tester) async {
      await pump(tester, '<div><a href="$_baidu">主链接</a><br><a href="$_baidu">备用入口</a> 提取码: abcd</div>');
      await tapLink(tester, '主链接');
      await tapLink(tester, '备用入口');
      expect(events, ['launch $_baidu?pwd=abcd', 'launch $_baidu?pwd=abcd']);
    });

    testWidgets('is told to the caller in the same call, before anything is copied or opened', (tester) async {
      await pump(
        tester,
        '<div><a href="$_baidu">点击下载</a> 提取码: abcd</div>',
        options: MunchOptions(onUrlLaunched: () => events.add('reported')),
      );
      final recognizers = <GestureRecognizer>[];
      for (final text in tester.widgetList<Text>(find.byType(Text))) {
        text.textSpan?.visitChildren((span) {
          if (span is TextSpan && span.recognizer != null) {
            recognizers.add(span.recognizer!);
          }
          return true;
        });
      }
      (recognizers.single as TapGestureRecognizer).onTap!();
      // A card around the content tells the tap of the same touch apart by this report (GitHub #339).
      expect(events, ['reported']);
      await tester.pumpAndSettle();
      expect(events, ['reported', 'launch $_baidu?pwd=abcd']);

      events.clear();
      await pump(
        tester,
        '<div><a href="$_quark">备用下载</a> 提取码: ab12</div>',
        options: MunchOptions(onUrlLaunched: () => events.add('reported')),
      );
      await tapLink(tester, '备用下载');
      expect(events, ['reported', 'copy ab12', 'launch $_quark']);
    });

    testWidgets('in a floor of the thread page, munched once and kept in its cache', (tester) async {
      // The link acts through the context of the widget showing the kept content, not one of its own.
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: 400,
                  child: MunchCacheScope(
                    cache: MunchCache(),
                    child: const PostTypographyScope(
                      typography: PostTypography(),
                      child: MunchedHtml('<div><a href="$_quark">备用下载</a> 提取码: ab12</div>'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tapLink(tester, '备用下载');
      expect(tester.takeException(), isNull);
      expect(events, ['copy ab12', 'launch $_quark']);
    });

    testWidgets('opens the share even when the code cannot be copied', (tester) async {
      // Windows refuses the clipboard while another program holds it open.
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'Clipboard error', message: 'Unable to open clipboard');
        }
        return null;
      });
      await pump(tester, '<div><a href="$_quark">备用下载</a> 提取码: ab12</div>');
      await tapLink(tester, '备用下载');
      expect(tester.takeException(), isNull);
      expect(events, ['launch $_quark']);

      // The open chip of the row as well: the same function.
      events.clear();
      await tapOpenChip(tester);
      expect(tester.takeException(), isNull);
      expect(events, ['launch $_quark']);
    });
  });

  group('the share a tapped address is opened as', () {
    NetdiskLink share(String url, [String? code]) =>
        NetdiskLink(url: url, provider: netdiskProviderOf(url)!, extractCode: code);

    test('the one at that address a code is written for, the address read as the row under the link reads it', () {
      final links = [share(_quark), share(_baidu, 'abcd')];
      expect(netdiskLinkWithCodeOf(links, _baidu), same(links[1]));
      // An href as a page has it: white space around it, the punctuation of a sentence behind it.
      expect(netdiskLinkWithCodeOf(links, ' $_baidu\n'), same(links[1]));
      expect(netdiskLinkWithCodeOf(links, '$_baidu).'), same(links[1]));
    });

    test('none for a share without a code, for another address, for a link that is no share', () {
      final links = [share(_quark), share(_baidu, 'abcd')];
      expect(netdiskLinkWithCodeOf(links, _quark), isNull);
      expect(netdiskLinkWithCodeOf(links, '${_baidu}d'), isNull);
      expect(netdiskLinkWithCodeOf(links, 'https://example.com/s/1abc'), isNull);
      expect(netdiskLinkWithCodeOf(links, 'mailto:alice@example.com'), isNull);
      expect(netdiskLinkWithCodeOf(const [], _baidu), isNull);
    });

    test('none for an address that carries a code where its service reads it: it opens as written', () {
      // The code beside such a link may be another one's: the password of the archive, written as a plain 密码.
      final links = [
        share('$_baidu?pwd=wxyz', 'abcd'),
        share('https://115.com/s/sw1?password=wxyz', 'abcd'),
        share('$_quark?pwd=ab12', 'ab12'),
        share('$_baidu?pwd=', 'abcd'),
        share('$_baidu?kw=%D6%D0', 'abcd'),
      ];
      expect(netdiskLinkWithCodeOf(links, '$_baidu?pwd=wxyz'), isNull);
      expect(netdiskLinkWithCodeOf(links, 'https://115.com/s/sw1?password=wxyz'), isNull);
      // A service not known to read it there: the code is copied before the address opens, as its chip does.
      expect(netdiskLinkWithCodeOf(links, '$_quark?pwd=ab12'), same(links[2]));
      // An empty one is none.
      expect(netdiskLinkWithCodeOf(links, '$_baidu?pwd='), same(links[3]));
      // A query that cannot be read (an escape that is no UTF-8) is left alone.
      expect(netdiskLinkWithCodeOf(links, '$_baidu?kw=%D6%D0'), isNull);
    });

    test('a share written twice: the first code written for its address', () {
      // A tap only knows the address, not which of the two links it was on.
      final once = [share(_baidu), share(_baidu, 'abcd')];
      expect(netdiskLinkWithCodeOf(once, _baidu), same(once[1]));
      final twice = [share(_baidu, 'aaaa'), share(_baidu, 'bbbb')];
      expect(netdiskLinkWithCodeOf(twice, _baidu), same(twice[0]));
    });
  });

  group('the link opens what the open chip under it opens', () {
    /// What the open chip of the only row of the post [html] does, then what a tap on its link does.
    Future<({List<String> chip, List<String> link})> chipThenLink(WidgetTester tester, String html) async {
      await pump(tester, html);
      events.clear();
      await tapOpenChip(tester);
      final chip = List.of(events);
      events.clear();
      await tapLink(tester, '下载地址');
      return (chip: chip, link: List.of(events));
    }

    for (final provider in netdiskProviders) {
      testWidgets(provider.name, (tester) async {
        final url = 'https://${provider.hosts.first}/s/x1';
        final did = await chipThenLink(tester, '<div><a href="$url">下载地址</a> 提取码: ab12</div>');
        expect(
          did.chip,
          provider.codeParam == null ? ['copy ab12', 'launch $url'] : ['launch $url?${provider.codeParam}=ab12'],
        );
        expect(did.link, did.chip);
      });
    }

    testWidgets('an address with a code of its own', (tester) async {
      // None written beside it: the address as written.
      var did = await chipThenLink(tester, '<div><a href="$_baidu?pwd=wxyz">下载地址</a></div>');
      expect(did.chip, ['launch $_baidu?pwd=wxyz']);
      expect(did.link, did.chip);

      // A service that is not known to read it there: copied as well.
      did = await chipThenLink(tester, '<div><a href="$_quark?pwd=ab12">下载地址</a></div>');
      expect(did.chip, ['copy ab12', 'launch $_quark?pwd=ab12']);
      expect(did.link, did.chip);
    });
  });

  group('as before', () {
    testWidgets('a share without a code opens as written, nothing is copied', (tester) async {
      await pump(tester, '<div><a href="$_baidu">点击下载</a><br>$_quark 无需提取码</div>');
      await tapLink(tester, '点击下载');
      await tapLink(tester, _quark);
      expect(events, ['launch $_baidu', 'launch $_quark']);
    });

    testWidgets('an address that carries its code opens as written, whatever is written beside it', (tester) async {
      // The password of the archive, written as a plain 密码 beside a link that has its code: the row reads it as the
      // extract code, the link must not open with it in place of its own.
      await pump(tester, '<div><a href="$_baidu?pwd=abcd">点击下载</a><br>密码：xyz1</div>');
      expect(tester.widget<NetdiskRow>(find.byType(NetdiskRow)).link.extractCode, 'xyz1');
      await tapLink(tester, '点击下载');
      expect(events, ['launch $_baidu?pwd=abcd']);

      // The same where the post says 提取码: which of the two is right is not known, the address is not rewritten.
      events.clear();
      await pump(tester, '<div><a href="https://115.com/s/sw1?password=wxyz">点击下载</a> 提取码: abcd</div>');
      await tapLink(tester, '点击下载');
      expect(events, ['launch https://115.com/s/sw1?password=wxyz']);
    });

    testWidgets('another link of a post opens as written, whatever is written beside it', (tester) async {
      await pump(tester, '<div><a href="https://example.com/s/1abc">别处的链接</a> 提取码: abcd</div>');
      await tapLink(tester, '别处的链接');
      expect(events, ['launch https://example.com/s/1abc']);
    });

    testWidgets('outside a post a share opens as written, with or without a code beside it', (tester) async {
      const html = '<div><a href="$_baidu">点击下载</a> 提取码: abcd<br><a href="$_quark">备用下载</a> 提取码: ab12</div>';
      // A notice, a message.
      await pump(tester, html, post: false);
      expect(find.byType(NetdiskRow), findsNothing);
      await tapLink(tester, '点击下载');
      await tapLink(tester, '备用下载');
      expect(events, ['launch $_baidu', 'launch $_quark']);

      // Laid out as a post, not one: the rules of a forum.
      events.clear();
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: PostTypographyScope(
                typography: const PostTypography(),
                postContent: false,
                child: content(html, post: false),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(NetdiskRow), findsNothing);
      await tapLink(tester, '点击下载');
      await tapLink(tester, '备用下载');
      expect(events, ['launch $_baidu', 'launch $_quark']);
    });

    testWidgets('the sheet of a long press shows the address as written', (tester) async {
      await pump(tester, '<div><a href="$_baidu">点击下载</a> 提取码: abcd</div>');
      final gesture = await tester.startGesture(centerOf(tester, '点击下载'));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text(_baidu), findsOneWidget);
      expect(find.textContaining('pwd='), findsNothing);
      expect(events, isEmpty);
    });
  });

  group('every web link in the in-app browser', () {
    late AppDatabase db;
    late SettingsRepository settings;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      final storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings);
      await settings.init();
      await settings.setValue(SettingsKeys.inAppBrowserForAll, true);
    });

    tearDown(() async {
      await getIt.reset();
      await settings.dispose();
      await db.close();
    });

    testWidgets('the link of a share goes there too, its code in the address', (tester) async {
      final pushed = <String?>[];
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => Scaffold(
              body: content('<div><a href="$_baidu">点击下载</a> 提取码: abcd</div>'),
            ),
          ),
          GoRoute(
            path: ScreenPaths.inAppBrowser,
            name: ScreenPaths.inAppBrowser,
            builder: (context, state) {
              pushed.add(state.uri.queryParameters['url']);
              return const Scaffold(body: Text('browser'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(TranslationProvider(child: MaterialApp.router(routerConfig: router)));
      await tester.pump();
      await tapLink(tester, '点击下载');
      expect(pushed, ['$_baidu?pwd=abcd']);
      expect(events, isEmpty);
    });
  });
}
