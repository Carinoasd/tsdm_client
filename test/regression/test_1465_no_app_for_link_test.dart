/// A download link of a post (`magnet:`, `ed2k://`, `thunder://`) did nothing when tapped where no app is installed
/// for it: iOS, macOS and Windows answer such a launch with false, which was dropped, and Android and Linux throw
/// (`ACTIVITY_NOT_FOUND`, `Launch Error`), which nothing caught, so the next start told of an error of the last run.
/// The link could only be copied through a long press, which nothing hinted at.
///
/// Now a launch no app took answers false ([launchExternalUrl]), and such a link is copied as written and the member
/// told so; a web page no browser took is told as the "Open in app" page tells it. A link an app opened, and one the
/// app never hands to another app (a file, a script), leave the clipboard alone and tell nothing.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/external_launch.dart';
import 'package:tsdm_client/utils/html/html_muncher.dart';
import 'package:tsdm_client/utils/html/link_gesture_recognizer.dart';
import 'package:tsdm_client/utils/html/post_typography.dart';
import 'package:universal_html/parsing.dart';

const _launcher = MethodChannel('plugins.flutter.io/url_launcher');

const _magnet = 'magnet:?xt=urn:btih:ABC';
const _ed2k = 'ed2k://|file|My.File.MKV|123|ABCDEF0123456789ABCDEF0123456789|/';
const _thunder = 'thunder://QUFodHRwOi8vZXhhbXBsZS5jb20vQS5aaXBaWg==';
const _web = 'https://example.com/a';

/// How the platform answers a launch.
enum _Answer {
  /// An app took the link.
  opened,

  /// No app took it: iOS, macOS and Windows answer false.
  refused,

  /// No app took it on Android: url_launcher_android throws.
  noActivity,

  /// No app took it on Linux: url_launcher_linux throws, with another code than Android's.
  launchError,
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late _Answer answer;

  /// The links handed to the platform, in order.
  late List<String> launched;

  /// The texts put into the clipboard, in order.
  late List<String> copied;

  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  setUp(() {
    answer = _Answer.noActivity;
    launched = [];
    copied = [];
    messenger
      ..setMockMethodCallHandler(_launcher, (call) async {
        if (call.method != 'launch') {
          return null;
        }
        final url = (call.arguments as Map)['url'] as String;
        launched.add(url);
        return switch (answer) {
          _Answer.opened => true,
          _Answer.refused => false,
          _Answer.noActivity => throw PlatformException(
            code: 'ACTIVITY_NOT_FOUND',
            message: 'No Activity found to handle intent { $url }',
          ),
          _Answer.launchError => throw PlatformException(
            code: 'Launch Error',
            message: 'Failed to launch URL: Operation not supported',
          ),
        };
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

  group('launchExternalUrl', () {
    test('answers false where no app takes the link, instead of throwing', () async {
      for (final a in [_Answer.refused, _Answer.noActivity, _Answer.launchError]) {
        answer = a;
        // The first two are handed over as parsed, the other two as written, then as parsed.
        for (final link in [_magnet, _web, _ed2k, _thunder]) {
          expect(await launchExternalUrl(Uri.parse(link), original: link), isFalse, reason: '$link, ${a.name}');
        }
        // Without the link as written: "Open in browser" of a floor, a reported link.
        expect(await launchExternalUrl(Uri.parse(_web)), isFalse, reason: a.name);
      }
      answer = _Answer.opened;
      expect(await launchExternalUrl(Uri.parse(_magnet), original: _magnet), isTrue);
    });
  });

  group('dispatchAsUrl', () {
    late BuildContext context;

    /// A page with the app-level messenger, as the app has it.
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

    /// Open [url] as a tap on it does (with [external], as "Open in browser" does), then let a bar come in.
    Future<void> dispatch(WidgetTester tester, String url, {bool external = false}) async {
      await context.dispatchAsUrl(url, external: external);
      await tester.pumpAndSettle();
    }

    for (final (name, link) in [('magnet', _magnet), ('ed2k', _ed2k), ('thunder', _thunder)]) {
      for (final a in [_Answer.refused, _Answer.noActivity]) {
        testWidgets('a $name link no app took (${a.name}) is copied as written, and told', (tester) async {
          answer = a;
          await pump(tester);
          await dispatch(tester, link);
          expect(launched, isNotEmpty);
          expect(launched.first, link);
          expect(copied, [link]);
          expect(bar(t.openInAppPage.noAppLinkCopied), findsOneWidget);
        });
      }
    }

    testWidgets('as written where the platform got it as parsed, without the white space around it', (tester) async {
      await pump(tester);
      // A control character in it: handed over as parsed, the base64 of the link in small letters.
      const tabbed = 'thunder://QUFodHRw\tOi8v';
      await dispatch(tester, tabbed);
      expect(launched, ['${Uri.parse(tabbed)}']);
      await dispatch(tester, '$_magnet\n');
      expect(copied, [tabbed, _magnet]);
      expect(bar(t.openInAppPage.noAppLinkCopied), findsOneWidget);
    });

    testWidgets('so is one opened with "Open in browser"', (tester) async {
      await pump(tester);
      for (final a in [_Answer.refused, _Answer.noActivity]) {
        answer = a;
        copied.clear();
        await dispatch(tester, _thunder, external: true);
        expect(copied, [_thunder], reason: a.name);
        expect(bar(t.openInAppPage.noAppLinkCopied), findsOneWidget, reason: a.name);
      }
    });

    testWidgets('a web page no browser took is told so, and nothing is copied', (tester) async {
      await pump(tester);
      for (final a in [_Answer.refused, _Answer.noActivity]) {
        for (final external in [false, true]) {
          answer = a;
          launched.clear();
          await dispatch(tester, _web, external: external);
          expect(launched, [_web], reason: '${a.name}, external: $external');
          expect(bar(t.openInAppPage.browserLaunchFailed), findsOneWidget, reason: '${a.name}, external: $external');
        }
      }
      expect(copied, isEmpty);
      expect(bar(t.openInAppPage.noAppLinkCopied), findsNothing);
    });

    testWidgets('a link an app opened: nothing copied, nothing told', (tester) async {
      answer = _Answer.opened;
      await pump(tester);
      const links = [_magnet, _ed2k, _thunder, _web];
      for (final link in links) {
        await dispatch(tester, link);
        await dispatch(tester, link, external: true);
      }
      expect(launched, [
        for (final link in links) ...[link, link],
      ]);
      expect(copied, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a link never handed to another app: nothing launched, copied or told', (tester) async {
      await pump(tester);
      for (final link in [
        'file:///etc/hosts',
        'javascript:alert(1)',
        'intent://x#Intent;end',
        'weixin://dl/x',
        'ms-settings:privacy',
      ]) {
        await dispatch(tester, link);
        await dispatch(tester, link, external: true);
      }
      expect(launched, isEmpty);
      expect(copied, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a clipboard refusing the link: no error, and no bar telling a copy', (tester) async {
      // Windows refuses the clipboard while another program holds it open.
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'Clipboard error', message: 'Unable to open clipboard');
        }
        return null;
      });
      await pump(tester);
      await dispatch(tester, _magnet);
      expect(launched, [_magnet]);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('a tap on a download link of a post', () {
    setUp(() => debugMobileLinkGestureOverride = true);
    tearDown(() => debugMobileLinkGestureOverride = null);

    /// The center of [text] where it is painted.
    Offset centerOf(WidgetTester tester, String text) {
      final range = find.textRange.ofSubstring(text).evaluate().single;
      final boxes = range.renderObject.getBoxesForSelection(
        TextSelection(baseOffset: range.textRange.start, extentOffset: range.textRange.end),
      );
      return range.renderObject.localToGlobal(boxes.first.toRect().center);
    }

    testWidgets('with no app for it on Android: no uncaught error, the link copied as written, and told', (
      tester,
    ) async {
      final body = parseHtmlDocument(
        '<html><body><div>Download: <a href="$_magnet">magnet link</a></div></body></html>',
      ).body!;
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
      await tester.tapAt(centerOf(tester, 'magnet link'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(launched, [_magnet]);
      expect(copied, [_magnet]);
      expect(bar(t.openInAppPage.noAppLinkCopied), findsOneWidget);
    });
  });
}
