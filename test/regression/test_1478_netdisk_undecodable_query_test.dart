/// A floor holding the address of a share whose query has an escape that is no UTF-8 (`?kw=%D6%D0%CE%C4`, GBK, as old
/// Chinese sites write it) could not be shown: the parser read the extract code of the address from its decoded
/// query, which threw at the top of the munching of the floor's content. With a code written beside the address the
/// floor showed, but the open chip of its row threw when tapped. The floor's "copy all" of its shares read the floor
/// the same way.
///
/// Now such an address is a share without a code of its own: its row has the code written beside it, if any; the open
/// chip puts that code into the query, whose other pairs stay as written; the link opens the address as written, as
/// one whose query may hold a code ([netdiskLinkWithCodeOf]). Addresses whose query is decoded do as before.
///
/// Synthetic floors and recorded samples only: no network, nothing is sent.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/netdisk/models/netdisk_link.dart';
import 'package:tsdm_client/features/netdisk/utils/netdisk_parser.dart';
import 'package:tsdm_client/features/netdisk/utils/open_netdisk_link.dart';
import 'package:tsdm_client/features/netdisk/widgets/netdisk_row.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_page_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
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

/// A share of the service that takes the extract code in its address (`pwd`), with a query in GBK.
const _gbk = 'https://pan.baidu.com/s/1abc?kw=%D6%D0%CE%C4';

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

/// A sheet opened or closed: its transition, then what loads.
Future<void> _navigated(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await _settle(tester);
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

  /// What reached the platform, in order: `launch <url>` and `copy <text>`.
  late List<String> events;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
    tmp = Directory.systemTemp.createTempSync('tsdm_netdisk_undecodable_');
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

  group('the parser', () {
    test('the address is a share, and no code is read from its query', () {
      for (final url in [
        _gbk,
        // A code of the address beside the escape is not read either: the query is not decoded.
        'https://pan.baidu.com/s/1abc?kw=%D6%D0&pwd=wxyz',
        'https://115.com/s/sw1?password=wxyz&kw=%D6%D0',
        'https://www.123pan.com/s/x?kw=%CE%C4&pwd=wxyz',
        'https://pan.xunlei.com/s/VOabc?kw=%D6%D0',
        'https://pan.quark.cn/s/abc?kw=%D6%D0',
      ]) {
        final link = parseNetdiskLinks('下载 $url 完').single;
        expect(link.url, url);
        expect(link.provider, same(netdiskProviderOf(url)));
        expect(link.extractCode, isNull, reason: url);
      }
    });

    test('the codes written beside it are kept', () {
      expect(parseNetdiskLinks('$_gbk 提取码：abcd').single.extractCode, 'abcd');
      expect(parseNetdiskLinks('提取码：abcd $_gbk').single.extractCode, 'abcd');
      final link = parseNetdiskLinks('$_gbk\n提取码：abcd\n解压密码：x1').single;
      expect(link.extractCode, 'abcd');
      expect(link.unzipPassword, 'x1');
    });

    test('in the html of a floor, as a named link', () {
      final body = parseHtmlDocument('<html><body><a href="$_gbk">点击下载</a> 提取码：abcd</body></html>').body!;
      final link = parseNetdiskLinks(netdiskTextOf(body)).single;
      expect(link.url, _gbk);
      expect(link.extractCode, 'abcd');
    });

    test('a share beside it whose query is read keeps its code', () {
      final links = parseNetdiskLinks('$_gbk\nhttps://pan.baidu.com/s/1AbCdEfG?pwd=zz99');
      expect(links.map((l) => l.extractCode), [null, 'zz99']);
    });
  });

  group('opening', () {
    NetdiskLink link(String url, {String? code}) =>
        NetdiskLink(url: url, provider: netdiskProviderOf(url)!, extractCode: code);

    test('the code goes into the query, every other pair as written', () {
      final baidu = link(_gbk, code: 'abcd');
      expect(baidu.openUrl, '$_gbk&pwd=abcd');
      expect(baidu.needsCopyBeforeOpen, isFalse);
      expect(
        link('https://115.com/s/sw1?kw=%D6%D0', code: 'abcd').openUrl,
        'https://115.com/s/sw1?kw=%D6%D0&password=abcd',
      );
      // Not decoded and encoded again: a `+` stays one, a pair without a value stays so, in their order.
      expect(
        link('https://pan.baidu.com/s/1abc?a=b+c&kw=%D6%D0&x', code: 'abcd').openUrl,
        'https://pan.baidu.com/s/1abc?a=b+c&kw=%D6%D0&x&pwd=abcd',
      );
      // The fragment stays after the query.
      expect(
        link('https://pan.baidu.com/s/1abc?kw=%D6%D0#list/path=%2F', code: 'abcd').openUrl,
        'https://pan.baidu.com/s/1abc?kw=%D6%D0&pwd=abcd#list/path=%2F',
      );
    });

    test('the code on the chip takes the place of the one in the query, as where the query is read', () {
      expect(
        link('https://pan.baidu.com/s/1abc?pwd=wxyz&kw=%D6%D0', code: 'abcd').openUrl,
        'https://pan.baidu.com/s/1abc?kw=%D6%D0&pwd=abcd',
      );
    });

    test('a code that is no plain word is encoded', () {
      expect(link(_gbk, code: 'a b&c').openUrl, '$_gbk&pwd=a+b%26c');
    });

    test('no code, or a service without a place for it: the address as written', () {
      expect(link(_gbk).openUrl, _gbk);
      final quark = link('https://pan.quark.cn/s/abc?kw=%D6%D0', code: 'ab12');
      expect(quark.openUrl, quark.url);
      expect(quark.needsCopyBeforeOpen, isTrue);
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
      // Links are pressed the way a phone does: a tap opens.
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

    tearDown(() async {
      debugMobileLinkGestureOverride = null;
      messenger
        ..setMockMethodCallHandler(_launcher, null)
        ..setMockMethodCallHandler(SystemChannels.platform, null);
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
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(body: SingleChildScrollView(child: PostCard(post))),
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

    /// The share of the only row of the floor.
    NetdiskLink rowOf(WidgetTester tester) => tester.widget<NetdiskRow>(find.byType(NetdiskRow)).link;

    /// Tap the open chip of the only row of the floor; what reached the platform.
    Future<List<String>> tapOpenChip(WidgetTester tester) async {
      events.clear();
      await tester.tap(find.widgetWithIcon(ActionChip, Icons.open_in_new));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      return List.of(events);
    }

    /// Tap the link whose text is [text] where it is painted; what reached the platform.
    Future<List<String>> tapLink(WidgetTester tester, String text) async {
      events.clear();
      final range = find.textRange.ofSubstring(text).evaluate().single;
      final boxes = range.renderObject.getBoxesForSelection(
        TextSelection(baseOffset: range.textRange.start, extentOffset: range.textRange.end),
      );
      await tester.tapAt(range.renderObject.localToGlobal(boxes.first.toRect().center));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      return List.of(events);
    }

    /// The floor's "copy all" of its shares, from its sheet of sharing and copying; what reached the platform.
    Future<List<String>> copyAllShares(WidgetTester tester) async {
      events.clear();
      await tester.tap(find.byIcon(Icons.adaptive.more));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text(tr.postCard.shareAndCopy));
      await _navigated(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(tr.netdisk.copyAll));
      await _navigated(tester);
      expect(tester.takeException(), isNull);
      return List.of(events);
    }

    final paths = <String, Post Function(String message)>{'of the web page': _webFloor, 'of the plugin': _pluginFloor};
    for (final MapEntry(key: path, value: floorOf) in paths.entries) {
      testWidgets('$path, the code written beside the address', (tester) async {
        // What the forum makes of an address typed in a post.
        await pumpFloor(tester, floorOf('资源：<a href="$_gbk" target="_blank">$_gbk</a> 提取码：abcd'));
        final share = rowOf(tester);
        expect(share.url, _gbk);
        expect(share.provider.name, '百度网盘');
        expect(share.extractCode, 'abcd');

        expect(await tapOpenChip(tester), ['launch $_gbk&pwd=abcd']);
        // A query that is not decoded is not rewritten by a tap on the link (test_1464): the code is on its row.
        expect(await tapLink(tester, _gbk), ['launch $_gbk']);
        expect(await copyAllShares(tester), ['copy 百度网盘\n$_gbk\n提取码: abcd']);
      });

      testWidgets('$path, no code written', (tester) async {
        await pumpFloor(tester, floorOf('<a href="$_gbk" target="_blank">点击下载</a>'));
        final share = rowOf(tester);
        expect(share.url, _gbk);
        expect(share.provider.name, '百度网盘');
        expect(share.extractCode, isNull);

        expect(await tapOpenChip(tester), ['launch $_gbk']);
        expect(await tapLink(tester, '点击下载'), ['launch $_gbk']);
        // Without a code written, the sheet reads the code of the address: there is none.
        expect(await copyAllShares(tester), ['copy 百度网盘\n$_gbk']);
      });
    }
  });
}
