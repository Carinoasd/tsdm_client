/// A `magnet:` link pasted as text in a post can be tapped (usability review of v1.69.0, improvement 10).
///
/// Bare `http(s)://` urls became links, a magnet link wrapped in `[url]` too; one pasted as text stayed dead text: the
/// member had to long-press the floor, open its text and drag over the long link. Now a bare `magnet:?xt=urn:` link
/// is linked by both renderers, and a tap does what a tap on a `[url]` magnet link does: handed to the download app,
/// or copied as written and said so where no app takes it.
///
/// * Any kind of hash after `urn:` (`btih`, a v2 torrent's `btmh`, `sha1`, ...).
/// * The link ends where a url would in the html renderer: at white space, at a sentence's closing punctuation, at
///   full-width punctuation or Chinese script (a raw Chinese name in `dn=` stays text; the hash is what a download app
///   needs). The app renderer ends it at Chinese script too, though a url there still runs on into it.
/// * Nothing after `urn:` is no link; neither is a magnet link without `?xt=urn:`, nor `ed2k://` (the forum links it).
/// * A magnet link inside a link is not split.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/thread/v1/bbcode/post_bbcode.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_page_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/utils/html/html_muncher.dart';
import 'package:tsdm_client/utils/html/link_gesture_recognizer.dart';
import 'package:tsdm_client/utils/html/post_typography.dart';
import 'package:universal_html/parsing.dart';

const _launcher = MethodChannel('plugins.flutter.io/url_launcher');

const _hash = '0123456789abcdef0123456789abcdef01234567';
const _magnet = 'magnet:?xt=urn:btih:$_hash';
const _named = '$_magnet&dn=Example.Name.mkv&tr=udp%3A%2F%2Ftracker.example.com%3A80';

/// A v2 torrent's link: another kind of hash after `urn:`.
const _v2 = 'magnet:?xt=urn:btmh:1220${_hash}0123456789abcdef01234567';

/// What the html renderer and the app renderer link in the text, and what stays text around it.
final _cases = <(String, String, List<String>)>[
  ('alone on its line', _magnet, [_magnet]),
  ('with a name and a tracker', '下載：$_named', [_named]),
  ('a sentence ending after it', '磁力 $_magnet. 謝謝', [_magnet]),
  ('in brackets', '（備用）($_magnet)', [_magnet]),
  ('before full-width punctuation', '$_magnet，謝謝分享', [_magnet]),
  ('right before Chinese text', '$_magnet謝謝分享', [_magnet]),
  ('a raw Chinese name', '$_magnet&dn=範例', ['$_magnet&dn=']),
  ('a v2 torrent (urn:btmh)', '下載 $_v2 謝謝', [_v2]),
  ('a sha1 hash (urn:sha1)', 'magnet:?xt=urn:sha1:EXAMPLEHASH234567', ['magnet:?xt=urn:sha1:EXAMPLEHASH234567']),
  ('two of them and a url', '$_magnet https://example.com/a $_named', [_magnet, 'https://example.com/a', _named]),
  ('nothing after urn:', 'magnet:?xt=urn:', []),
  ('nothing after urn: but a full stop', 'magnet:?xt=urn:.', []),
  ('no exact topic', 'magnet:?dn=Example', []),
  ('an ed2k link: the forum links it', 'ed2k://|file|Example.mkv|123|$_hash|/', []),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  group('the html renderer', () {
    List<TextSpan> spansOf(WidgetTester tester) {
      final out = <TextSpan>[];
      for (final r in tester.widgetList<RichText>(find.byType(RichText))) {
        r.text.visitChildren((span) {
          if (span is TextSpan) {
            out.add(span);
          }
          return true;
        });
      }
      return out;
    }

    Future<void> pump(WidgetTester tester, String html) async {
      final body = parseHtmlDocument('<html><body>$html</body></html>').body!;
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

    for (final (name, text, linked) in _cases) {
      testWidgets(name, (tester) async {
        await pump(tester, '<div>${const HtmlEscape(HtmlEscapeMode.element).convert(text)}</div>');
        final spans = spansOf(tester);
        expect(spans.where((s) => s.recognizer != null).map((s) => s.text), linked);
        expect(spans.map((s) => s.text ?? '').join(), text, reason: 'nothing lost or doubled');
      });
    }

    testWidgets('inside a link: one link, not split', (tester) async {
      await pump(tester, '<div><a href="https://example.com/x">mirror $_magnet</a></div>');
      final links = spansOf(tester).where((s) => s.recognizer != null).toList();
      expect(links.map((s) => s.text), ['mirror $_magnet']);
    });

    group('a tap', () {
      late List<String> launched;
      late List<String> copied;
      late bool opens;

      setUp(() {
        launched = [];
        copied = [];
        opens = false;
        debugMobileLinkGestureOverride = true;
        messenger
          ..setMockMethodCallHandler(_launcher, (call) async {
            if (call.method != 'launch') {
              return null;
            }
            launched.add((call.arguments as Map)['url'] as String);
            if (!opens) {
              throw PlatformException(code: 'ACTIVITY_NOT_FOUND', message: 'No Activity found');
            }
            return true;
          })
          ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied.add((call.arguments as Map)['text'] as String);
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

      Offset centerOf(WidgetTester tester, String text) {
        final range = find.textRange.ofSubstring(text).evaluate().single;
        final boxes = range.renderObject.getBoxesForSelection(
          TextSelection(baseOffset: range.textRange.start, extentOffset: range.textRange.end),
        );
        return range.renderObject.localToGlobal(boxes.first.toRect().center);
      }

      testWidgets('hands the link to the download app as written', (tester) async {
        opens = true;
        await pump(tester, '<div>下載：$_named</div>');
        await tester.tapAt(centerOf(tester, 'btih'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(launched, [_named]);
        expect(copied, isEmpty);
        expect(find.byType(SnackBar), findsNothing);
      });

      testWidgets('with no app for it: copied as written, and said so', (tester) async {
        await pump(tester, '<div>下載：$_named 謝謝</div>');
        await tester.tapAt(centerOf(tester, 'btih'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(launched.first, _named);
        expect(copied, [_named]);
        expect(
          find.descendant(of: find.byType(SnackBar), matching: find.text(t.openInAppPage.noAppLinkCopied)),
          findsOneWidget,
        );
      });

      testWidgets('a long press shows the link with its copy, and launches nothing', (tester) async {
        await pump(tester, '<div>下載：$_magnet</div>');
        final gesture = await tester.startGesture(centerOf(tester, 'btih'));
        await tester.pump(const Duration(seconds: 1));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(launched, isEmpty);
        expect(find.text(t.urlInfoBottomSheet.title), findsOneWidget);
        expect(find.textContaining(_hash), findsNWidgets(2), reason: 'the post, and the link on the sheet');
      });
    });
  });

  group('the app renderer', () {
    Post synthetic(String message) {
      final json =
          jsonDecode(File('test/data/tsdmapp/thread_v14_plain.json').readAsStringSync()) as Map<String, dynamic>;
      final floor = (json['posts'] as List).cast<Map<String, dynamic>>().first
        ..['message'] = message
        ..['bbcodeoff'] = 0
        ..['smileyoff'] = 1
        ..['parseurloff'] = 0
        ..['attachments'] = const <Object>[]
        ..['customtags'] = const ['spoiler'];
      return threadPageFromApi(json, 1).postList.firstWhere((e) => e.postID == '${floor['pid']}');
    }

    List<BbNode> all(List<BbNode> nodes) => [
      for (final node in nodes) ...[
        node,
        ...switch (node) {
          BbLink(:final children) ||
          BbQuote(:final children) ||
          BbSpoiler(:final children) ||
          BbAlign(
            :final children,
          ) => all(children),
          _ => const <BbNode>[],
        },
      ],
    ];

    for (final (name, text, linked) in _cases) {
      test(name, () {
        final decision = decidePostBbcode(synthetic(text));
        if (decision is PostBbcodeFallback) {
          // Shown by the html renderer (an `ed2k://` link: a special url), whose case is above.
          expect(linked, isEmpty, reason: '$decision');
          return;
        }
        final nodes = all((decision as PostBbcodeRender).nodes);
        final links = nodes.whereType<BbLink>().toList();
        expect(links.map((e) => e.href), linked);
        expect(links.every((e) => e.auto), isTrue);
      });
    }

    test('a url right before Chinese text still runs on into it, as it always has here', () {
      final decision = decidePostBbcode(synthetic('https://example.com/a謝謝 $_magnet謝謝')) as PostBbcodeRender;
      expect(all(decision.nodes).whereType<BbLink>().map((e) => e.href), ['https://example.com/a謝謝', _magnet]);
    });

    test('inside a [url]: one link, not split', () {
      final decision =
          decidePostBbcode(synthetic('[url=https://example.com/x]mirror $_magnet[/url]')) as PostBbcodeRender;
      expect(all(decision.nodes).whereType<BbLink>().map((e) => e.href), ['https://example.com/x']);
    });
  });
}
