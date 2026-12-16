/// A forum link in a post whose query has an escape that is no UTF-8 (`forum.php?mod=viewthread&tid=1&highlight=%D6%D0`:
/// the GBK escapes of an old search, a stray `%A0`) was no link: whether it is the download address of an attachment
/// was asked of its decoded query, which threw while the link was built, and the floor showed the text of the link
/// without it. The same address written as text was a link, but threw when tapped. Its route was none either: the
/// whole query was dropped, so the link of an old search to a thread would not have opened the thread.
///
/// Now such a link is a link, and nothing is thrown or logged as an error for it. A `highlight` that does not decode
/// (the words of the search, which the thread page only marks) is left out of its route: the link opens its thread, as
/// on the web page. Any other pair that does not decode leaves it without a route, as before: it opens where links of
/// the forum the app has no page for open. The download address of an attachment, its credits and its purchase are
/// only recognised from a query that decodes whole.
///
/// Synthetic floors and a recorded plugin answer only: no network, nothing is sent.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/attachment_download/utils/attachment_protocol.dart';
import 'package:tsdm_client/features/audio_player/utils/audio_attachment.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_page_api.dart';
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
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/utils/html/link_gesture_recognizer.dart';
import 'package:tsdm_client/widgets/card/post_card/post_card.dart';
import 'package:universal_html/parsing.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

const _launcher = MethodChannel('plugins.flutter.io/url_launcher');

/// A link to thread 1 from an old search: its `highlight` is the GBK escape of 中.
const _gbkThread = 'forum.php?mod=viewthread&tid=1&highlight=%D6%D0';

/// The entries logged as errors since the test began.
Iterable<TalkerData> _errorsLogged() =>
    talker.history.where((e) => e.logLevel == LogLevel.error || e.logLevel == LogLevel.critical);

final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// Answers a picture of one pixel to every request: nothing leaves the test.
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

/// Let the real work (the database) and the frames go on.
Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
    }
  });
  await tester.pump();
}

/// The content of the floor [pid] holding [message], as both the web page and the plugin give it.
String _contentOf(String pid, String message) =>
    '<div class="t_fsz"><table cellspacing="0" cellpadding="0"><tr><td class="t_f" id="postmessage_$pid">$message'
    '</td></tr></table></div>';

const _pid = '990001';

/// A floor of the thread page holding [message], read as the web page is read.
Post _webFloor(String message) {
  final doc = parseHtmlDocument('''
<div id="post_$_pid"><table><tbody><tr>
<td class="pls"></td>
<td class="plc"><div class="pi"><strong><a href="forum.php?mod=redirect&amp;goto=findpost&amp;ptid=1&amp;pid=$_pid"><em>2</em></a>
</strong><div class="authi"><a href="home.php?mod=space&amp;uid=1001" class="xi2">Bob</a></div></div>
<div class="pct"><div class="pcb">${_contentOf(_pid, message)}</div></div>
</td>
</tr></tbody></table></div>''');
  return Post.fromPostNode(doc.querySelector('div#post_$_pid')!, 1)!;
}

/// A floor of the plugin's answer holding [message] (a recorded answer, its content replaced), as the thread page
/// reads it.
Post _pluginFloor(String message) {
  final json = jsonDecode(File('test/data/tsdmapp/thread_v14_plain.json').readAsStringSync()) as Map<String, dynamic>;
  final floor = (json['posts'] as List<dynamic>).single as Map<String, dynamic>;
  floor['body_html'] = _contentOf('${floor['pid']}', message);
  return threadPageFromApi(json, 1).postList.single.copyWith(
    author: const User(name: 'Alice', uid: '1000', url: 'https://example.com/home.php?mod=space&uid=1000'),
    userBriefProfile: null,
    postMedals: null,
    badge: null,
    secondBadge: null,
    signature: null,
    pokemon: null,
    checkin: null,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late AppDatabase db;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// What a tap reached, in order: `launch <url>` (the platform), `thread <tid>`, `open <url>` and `browser <url>`
  /// (pages of the app).
  late List<String> events;

  /// The router of the floor's page.
  late GoRouter router;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(useConsoleLogs: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
    tmp = Directory.systemTemp.createTempSync('tsdm_link_undecodable_');
    messenger.setMockMethodCallHandler(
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

  // A log of its own for each test: what it logged as an error is checked.
  setUp(() => talker.cleanHistory());

  group('the helpers', () {
    test('an address whose query does not decode is no download, credit or purchase, and no error', () {
      for (final url in [
        _gbkThread,
        '/$_gbkThread',
        '$baseUrl/$_gbkThread',
        'forum.php?mod=viewthread&tid=1&x=%A0',
        // Looks like the address of an attachment, but its query does not decode whole.
        'forum.php?mod=attachment&aid=MTIz&x=%D6',
        '$baseUrl/forum.php?mod=attachment&aid=MTIz&x=%A0',
        'forum.php?mod=misc&action=attachcredit&aid=1&x=%D6',
        'forum.php?mod=misc&action=attachpay&aid=1&tid=1&x=%D6',
      ]) {
        expect(isAttachmentDownloadUrl(url), isFalse, reason: url);
        expect(isAttachCreditUrl(url), isFalse, reason: url);
        expect(isAttachPayUrl(url), isFalse, reason: url);
        expect(uidOfAttachmentUrl(url), isNull, reason: url);
        expect(tidOfAttachmentUrl(url), isNull, reason: url);
      }
      expect(_errorsLogged(), isEmpty);
    });

    test('the same addresses with a query that decodes are what they were', () {
      final token = Uri.encodeQueryComponent(base64.encode(utf8.encode('7|abc|1700000000|1000|42')));
      expect(isAttachmentDownloadUrl('forum.php?mod=attachment&aid=MTIz'), isTrue);
      expect(isAttachmentDownloadUrl('$baseUrl/forum.php?mod=attachment&aid=MTIz'), isTrue);
      expect(isAttachmentDownloadUrl(_gbkThread.replaceFirst('&highlight=%D6%D0', '')), isFalse);
      expect(isAttachCreditUrl('forum.php?mod=misc&action=attachcredit&aid=1'), isTrue);
      expect(isAttachPayUrl('forum.php?mod=misc&action=attachpay&aid=1&tid=1'), isTrue);
      expect(uidOfAttachmentUrl('forum.php?mod=attachment&aid=$token'), 1000);
      expect(tidOfAttachmentUrl('forum.php?mod=attachment&aid=$token'), '42');
    });

    test('a link of an old search leads to its thread, its words left out', () {
      for (final link in [_gbkThread, '/$_gbkThread', '$baseUrl/$_gbkThread', '$_gbkThread&page=2&highlight=%A0']) {
        final route = link.parseUrlToRoute();
        expect(route?.screenPath, ScreenPaths.threadV1, reason: link);
        expect(route?.queryParameters['tid'], '1', reason: link);
      }
      expect('$_gbkThread&page=2'.parseUrlToRoute()?.queryParameters['pageNumber'], '2');
      // The other pairs are read as they decode, an escaped one included.
      expect(
        'forum.php?mod=viewthread&tid=1&highlight=%D6&authorid=%31%30%30%30'.parseUrlToRoute()?.queryParameters,
        containsPair('onlyVisibleUid', '1000'),
      );
      final floor = 'forum.php?mod=redirect&goto=findpost&ptid=1&pid=2&highlight=%D6%D0'.parseUrlToRoute();
      expect(floor?.queryParameters['pid'], '2');
      expect(_errorsLogged(), isEmpty);
    });

    test('any other pair that does not decode leaves a link without a route, and nothing else is made of it', () {
      for (final link in [
        'forum.php?mod=viewthread&tid=%D6',
        'forum.php?mod=viewthread&tid=%D6&highlight=%D6',
        'forum.php?mod=viewthread&tid=1&highlight=%D6&x=%A0',
        // A member, a tag, a search named in GBK: never someone else, the cloud of tags, an empty search.
        'home.php?mod=space&username=%D5%C5%C8%FD',
        'misc.php?mod=tag&name=%D6%D0',
        'search.php?mod=forum&srchtxt=%D6%D0',
        // Only links of the forum are routed, whatever their query.
        'https://example.com/$_gbkThread',
      ]) {
        expect(link.parseUrlToRoute(), isNull, reason: link);
      }
      expect('home.php?mod=space&uid=1000&from=%D6'.isUserSpaceUrl, isFalse);
      expect('home.php?mod=space&uid=1000'.isUserSpaceUrl, isTrue);
      expect(neteaseSongIdOf('https://music.163.com/song?id=1&from=%D6'), isNull);
      expect(neteaseSongIdOf('https://music.163.com/song?id=1'), '1');
      expect(_errorsLogged(), isEmpty);
    });
  });

  group('a floor', () {
    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      final storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerSingleton<ImageCacheProvider>(
          ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _ImageServer())),
        );
      await settings.init();
      settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
      events = [];
      // Links are pressed the way a phone does: a tap opens, a long press tells what the link is.
      debugMobileLinkGestureOverride = true;
      messenger.setMockMethodCallHandler(_launcher, (call) async {
        if (call.method == 'launch') {
          events.add('launch ${(call.arguments as Map)['url']}');
        }
        return true;
      });
    });

    tearDown(() async {
      debugMobileLinkGestureOverride = null;
      messenger.setMockMethodCallHandler(_launcher, null);
      await settingsBloc.close();
      await getIt.get<ImageCacheProvider>().dispose();
      await getIt.reset();
      await settings.dispose();
      await db.close();
    });

    /// [post] on the thread page: it builds, nothing thrown.
    Future<void> pumpFloor(WidgetTester tester, Post post) async {
      tester.view
        ..physicalSize = const Size(1200, 4000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(body: SingleChildScrollView(child: PostCard(post))),
          ),
          GoRoute(
            path: ScreenPaths.threadV1,
            name: ScreenPaths.threadV1,
            redirect: (_, state) {
              events.add('thread ${state.uri.queryParameters['tid']}');
              return null;
            },
            builder: (_, _) => const Scaffold(body: Text('thread page')),
          ),
          GoRoute(
            path: ScreenPaths.openInApp,
            name: ScreenPaths.openInApp,
            redirect: (_, state) {
              events.add('open ${state.uri.queryParameters['url']}');
              return null;
            },
            builder: (_, _) => const Scaffold(body: Text('open in app page')),
          ),
          GoRoute(
            path: ScreenPaths.inAppBrowser,
            name: ScreenPaths.inAppBrowser,
            redirect: (_, state) {
              events.add('browser ${state.uri.queryParameters['url']}');
              return null;
            },
            builder: (_, _) => const Scaffold(body: Text('in-app browser')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        BlocProvider<SettingsBloc>.value(
          value: settingsBloc,
          child: TranslationProvider(child: MaterialApp.router(routerConfig: router)),
        ),
      );
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: 'the floor builds');
    }

    /// Where [text] is painted, and the recognizer of the span it is in (null when it is no link).
    (Offset, GestureRecognizer?) spanOf(WidgetTester tester, String text) {
      final range = find.textRange.ofSubstring(text).evaluate().single;
      final boxes = range.renderObject.getBoxesForSelection(
        TextSelection(baseOffset: range.textRange.start, extentOffset: range.textRange.end),
      );
      final at = range.renderObject.localToGlobal(boxes.first.toRect().center);
      GestureRecognizer? recognizer;
      range.renderObject.text.visitChildren((span) {
        if (span is TextSpan && (span.text?.contains(text) ?? false)) {
          recognizer = span.recognizer;
          return false;
        }
        return true;
      });
      return (at, recognizer);
    }

    /// Tap [text] where it is painted; what the tap reached. A page it opened is closed again.
    Future<List<String>> tapText(WidgetTester tester, String text) async {
      events.clear();
      await tester.tapAt(spanOf(tester, text).$1);
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: 'a tap on $text');
      final reached = List.of(events);
      if (router.canPop()) {
        router.pop();
        await tester.pump(const Duration(milliseconds: 600));
        await _settle(tester);
      }
      return reached;
    }

    final paths = <String, Post Function(String message)>{'of the web page': _webFloor, 'of the plugin': _pluginFloor};
    for (final MapEntry(key: path, value: floorOf) in paths.entries) {
      testWidgets('$path: the link is a link to its thread, between links that are as they were', (tester) async {
        await pumpFloor(
          tester,
          floorOf(
            '<a href="forum.php?mod=viewthread&amp;tid=2" target="_blank">二号帖</a> '
            '<a href="${_gbkThread.replaceAll('&', '&amp;')}" target="_blank">旧搜索结果</a> '
            '<a href="https://example.com/page" target="_blank">外站页面</a>',
          ),
        );
        expect(spanOf(tester, '旧搜索结果').$2, isA<LinkTapGestureRecognizer>(), reason: 'shown as a link');

        expect(await tapText(tester, '旧搜索结果'), ['thread 1']);
        expect(await tapText(tester, '二号帖'), ['thread 2']);
        expect(await tapText(tester, '外站页面'), ['launch https://example.com/page']);

        // A long press tells what it is: a page of the forum.
        await tester.longPressAt(spanOf(tester, '旧搜索结果').$1);
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text(tr.urlInfoBottomSheet.urlTypes.internal.title), findsOneWidget);
        expect(_errorsLogged(), isEmpty);
      });

      testWidgets('$path: the address written as text opens its thread', (tester) async {
        await pumpFloor(tester, floorOf('见 $baseUrl/${_gbkThread.replaceAll('&', '&amp;')} 一帖'));
        expect(await tapText(tester, 'highlight=%D6%D0'), ['thread 1']);
        expect(_errorsLogged(), isEmpty);
      });

      testWidgets('$path: a link whose route needs the pair that does not decode opens as a page of the forum', (
        tester,
      ) async {
        await pumpFloor(tester, floorOf('<a href="forum.php?mod=viewthread&amp;tid=%D6">坏链接</a>'));
        expect(spanOf(tester, '坏链接').$2, isA<LinkTapGestureRecognizer>());
        // Where any link of the forum the app has no page for goes, as the settings say: the in-app browser or the
        // "Open in app" page.
        const url = '$baseUrl/forum.php?mod=viewthread&tid=%D6';
        expect(
          await tapText(tester, '坏链接'),
          anyOf([
            equals(['browser $url']),
            equals(['open $url']),
          ]),
        );
      });
    }
  });
}
