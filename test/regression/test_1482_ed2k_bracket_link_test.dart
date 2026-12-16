/// The file name of an `ed2k://` link in a resource post often holds square brackets
/// (`ed2k://|file|[Group] Name [1080p].mkv|…|/`). A `[` after `//` reads as the start of an IPv6 host, so
/// `Uri.tryParse` refuses the whole link. A tap on it in a post then led to `<forum>/ed2k://…` (the forum host put in
/// front of it), which opened the app's own "Open in app" page instead of the download app, and the same link opened
/// through dispatchAsUrl did nothing at all.
///
/// Now such a link is the link of another app as written ([parseLinkForLaunch]): the tap target is the link itself,
/// the launch gets it as written, and with no app for it the link is copied as written and the member told so.
/// http(s) links, relative forum links, anchors and scripts go where they went before.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/external_launch.dart';
import 'package:tsdm_client/utils/html/html_muncher.dart';
import 'package:tsdm_client/utils/html/link_gesture_recognizer.dart';
import 'package:tsdm_client/utils/html/post_typography.dart';
import 'package:universal_html/parsing.dart';

const _launcher = MethodChannel('plugins.flutter.io/url_launcher');

const _ed2k = 'ed2k://|file|[Group] Name [1080p].mkv|1234567|ABCDEF0123456789ABCDEF0123456789|/';
const _ed2kSources = 'ed2k://|file|Name [x].mkv|1|ABCDEF0123456789ABCDEF0123456789|/|sources,192.0.2.1:4662|/';
const _magnet = 'magnet:?xt=urn:btih:ABC&dn=[Group] Name [1080p]';
const _thunder = 'thunder://QUFodHRwOi8vZXhhbXBsZS5jb20vW0FdLnppcFpa';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// Whether an app takes the link (else Android's answer: it throws).
  late bool opens;

  /// The links handed to the platform, in order.
  late List<String> launched;

  /// The texts put into the clipboard, in order.
  late List<String> copied;

  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  setUp(() {
    opens = false;
    launched = [];
    copied = [];
    messenger
      ..setMockMethodCallHandler(_launcher, (call) async {
        if (call.method != 'launch') {
          return null;
        }
        final url = (call.arguments as Map)['url'] as String;
        launched.add(url);
        if (opens) {
          return true;
        }
        throw PlatformException(code: 'ACTIVITY_NOT_FOUND', message: 'No Activity found to handle intent { $url }');
      })
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
  });

  tearDown(() {
    messenger
      ..setMockMethodCallHandler(_launcher, null)
      ..setMockMethodCallHandler(SystemChannels.platform, null);
  });

  /// The snack bar saying [text].
  Finder bar(String text) => find.descendant(of: find.byType(SnackBar), matching: find.text(text));

  group('parseLinkForLaunch', () {
    test('an ed2k link with brackets in its file name parses, as a link of its scheme', () {
      expect(Uri.tryParse(_ed2k), isNull, reason: 'the case this is about');
      for (final link in [_ed2k, _ed2kSources, ' $_ed2k\n']) {
        final uri = parseLinkForLaunch(link);
        expect(uri, isNotNull, reason: link);
        expect(uri!.scheme, 'ed2k', reason: link);
        expect(mayLaunchExternally(uri), isTrue, reason: link);
        // What the platform gets is the link as written, not the escaped form.
        expect(externalLaunchTarget(uri, link), link.trim(), reason: link);
      }
    });

    test('a link that parses is read as before', () {
      for (final link in [_magnet, _thunder, 'https://example.com/a', 'forum.php?mod=viewthread&tid=1']) {
        expect(parseLinkForLaunch(link), Uri.tryParse(link), reason: link);
      }
    });

    test('nothing else that does not parse is made to', () {
      for (final link in [
        'https://[not a host/a',
        'http://[x]/b',
        'file://[x]/etc',
        'weixin://[x]/dl',
        '//[x]/a',
      ]) {
        expect(Uri.tryParse(link), isNull, reason: 'a link that does not parse: $link');
        expect(parseLinkForLaunch(link), isNull, reason: link);
      }
    });
  });

  group('linkTapTargetOf', () {
    test('a link of another app is its own tap target, as written, never on the forum host', () {
      for (final link in [_ed2k, _ed2kSources, _magnet, _thunder, 'ed2k://|file|Name.mkv|1|ABCDEF|/']) {
        expect(linkTapTargetOf(link), link, reason: link);
      }
      expect(linkTapTargetOf(' $_ed2k '), _ed2k);
    });

    test('web links, forum links, anchors and scripts go where they went', () {
      expect(linkTapTargetOf('https://example.com/a'), 'https://example.com/a');
      expect(linkTapTargetOf('//example.com/a'), 'https://example.com/a');
      expect(linkTapTargetOf('forum.php?mod=viewthread&tid=1'), '$baseUrl/forum.php?mod=viewthread&tid=1');
      expect(linkTapTargetOf('/forum.php?mod=viewthread&tid=1'), '$baseUrl/forum.php?mod=viewthread&tid=1');
      expect(linkTapTargetOf('#top'), isNull);
      expect(linkTapTargetOf('javascript:void(0)'), isNull);
    });
  });

  group('dispatchAsUrl', () {
    late BuildContext context;

    Future<void> pump(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          scaffoldMessengerKey: snackbarKey,
          home: Scaffold(
            body: Builder(
              builder: (c) {
                context = c;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
    }

    Future<void> dispatch(WidgetTester tester, String url, {bool external = false}) async {
      await context.dispatchAsUrl(url, external: external);
      await tester.pumpAndSettle();
    }

    testWidgets('an ed2k link with brackets reaches the launch as written', (tester) async {
      opens = true;
      await pump(tester);
      await dispatch(tester, _ed2k);
      await dispatch(tester, _ed2kSources, external: true);
      expect(launched, [_ed2k, _ed2kSources]);
      expect(copied, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('with no app for it, it is copied as written, and the member told', (tester) async {
      await pump(tester);
      await dispatch(tester, _ed2k);
      expect(launched.first, _ed2k);
      expect(copied, [_ed2k]);
      expect(bar(t.openInAppPage.noAppLinkCopied), findsOneWidget);
    });

    testWidgets('a web link that does not parse still opens nothing', (tester) async {
      opens = true;
      await pump(tester);
      await dispatch(tester, 'https://[not a host/a');
      expect(launched, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('a tap on such a link in a post', () {
    setUp(() => debugMobileLinkGestureOverride = true);
    tearDown(() => debugMobileLinkGestureOverride = null);

    Offset centerOf(WidgetTester tester, String text) {
      final range = find.textRange.ofSubstring(text).evaluate().single;
      final boxes = range.renderObject.getBoxesForSelection(
        TextSelection(baseOffset: range.textRange.start, extentOffset: range.textRange.end),
      );
      return range.renderObject.localToGlobal(boxes.first.toRect().center);
    }

    /// A floor holding [html], munched as both the web page and the plugin's `body_html` are.
    Future<void> pumpFloor(WidgetTester tester, String html) async {
      final body = parseHtmlDocument('<html><body><div>$html</div></body></html>').body!;
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            scaffoldMessengerKey: snackbarKey,
            home: Scaffold(
              body: SizedBox(
                width: 400,
                child: PostTypographyScope(
                  typography: const PostTypography(),
                  child: Builder(builder: (context) => munchElement(context, body)),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('opens the download app with the link as written', (tester) async {
      opens = true;
      // The forum writes `&` of a link's address as `&amp;` in the page; the `|` and brackets as they are.
      await pumpFloor(tester, 'Download: <a href="$_ed2k">[Group] Name</a>');
      await tester.tapAt(centerOf(tester, '[Group] Name'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(launched, [_ed2k]);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('with no app for it: no error, the link copied as written, and told', (tester) async {
      await pumpFloor(tester, 'Download: <a href="$_ed2k">[Group] Name</a>');
      await tester.tapAt(centerOf(tester, '[Group] Name'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // As written first; where that is refused, the parsed form is tried too ([launchExternalUrl]).
      expect(launched.first, _ed2k);
      expect(copied, [_ed2k]);
      expect(bar(t.openInAppPage.noAppLinkCopied), findsOneWidget);
    });
  });
}
