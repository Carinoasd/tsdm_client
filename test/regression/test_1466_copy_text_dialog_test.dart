/// The floor menu's "copy text" (复制文字) opens the only dialog where a part of a floor can be selected: the floor
/// itself is not selectable. Its text was the text content of each top-level node of the floor's html, joined with
/// nothing between them: it held what the page does not show (the forum's jammer text, the tips of pictures and
/// attachments hidden by their style, the source of scripts), what the card shows on its own (the last edit line, the
/// rate log) and the "copy code" label; lines broken by a `<br>` alone ran together, and a named link gave its words
/// without its address.
///
/// Now it shows the text "copy as plain text" writes, on both paths a floor's html comes from (the web page's
/// `div.pcb`, the plugin's `body_html`), and a floor without any text still opens it.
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
import 'package:tsdm_client/widgets/card/post_card/post_card.dart';
import 'package:universal_html/parsing.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

String _data(String name) => File('test/data/$name').readAsStringSync();

final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// Answers a picture of one pixel to every request: the pictures of a floor (smileys and file icons too) decode, and
/// nothing leaves the test.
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

/// Let the real work (the database, the pictures) and the frames go on.
Future<void> _settle(WidgetTester tester, {int rounds = 10}) async {
  await tester.runAsync(() async {
    for (var i = 0; i < rounds; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
    }
  });
  await tester.pump();
}

/// A sheet or a dialog opened or closed: its transition, then what loads.
Future<void> _navigated(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await _settle(tester);
}

const _pid = '990001';

/// A floor of the thread page whose `div.pcb` holds [pcb], read as the web page is read.
Post _webFloor(String pcb) {
  final doc = parseHtmlDocument('''
<div id="post_$_pid"><table><tbody><tr>
<td class="pls"></td>
<td class="plc"><div class="pi"><strong><a href="forum.php?mod=redirect&amp;goto=findpost&amp;ptid=1&amp;pid=$_pid"><em>2</em></a>
</strong><div class="authi"><a href="home.php?mod=space&amp;uid=1001" class="xi2">Bob</a></div></div>
<div class="pct"><div class="pcb">$pcb</div></div>
</td>
</tr></tbody></table></div>''');
  return Post.fromPostNode(doc.querySelector('div#post_$_pid')!, 1)!;
}

/// The floor [pid] of the plugin's answer [name], as the thread page reads it.
Post _pluginFloor(String name, String pid) {
  final json = jsonDecode(_data('tsdmapp/$name')) as Map<String, dynamic>;
  return threadPageFromApi(json, 1).postList
      .firstWhere((e) => e.postID == pid)
      .copyWith(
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
  late Directory tmp;
  late AppDatabase db;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;

  /// What was put on the clipboard last.
  String? copied;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
    tmp = Directory.systemTemp.createTempSync('tsdm_copy_text_dialog_');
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
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _ImageServer())),
      );
    await settings.init();
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
    copied = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
    await settingsBloc.close();
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  /// [post] on the thread page.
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
  }

  /// The floor's menu, then [item] in it.
  Future<void> pickInMenu(WidgetTester tester, String item) async {
    await tester.tap(find.byIcon(Icons.adaptive.more));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(item));
    await _navigated(tester);
  }

  /// The floor's menu, its sheet of sharing and copying, then [way] on the sheet.
  Future<void> pick(WidgetTester tester, String way) async {
    await pickInMenu(tester, tr.postCard.shareAndCopy);
    await tester.tap(find.text(way));
    await _navigated(tester);
  }

  /// The text of the dialog "copy text" of the floor's menu opens.
  Future<String> copyTextDialog(WidgetTester tester) async {
    await pickInMenu(tester, tr.postCard.copyText);
    expect(find.text(tr.copyDialog.copySelectTitle), findsOneWidget, reason: 'the select and copy dialog is open');
    return tester.widget<SelectableText>(find.byType(SelectableText)).data!;
  }

  /// The text "copy as plain text" puts on the clipboard.
  Future<String> copyAsPlainText(WidgetTester tester) async {
    copied = null;
    await pick(tester, tr.threadExport.copyPlain);
    expect(copied, isNotNull, reason: 'copied');
    return copied!;
  }

  testWidgets(
    'a floor of the web page: what it hides, its scripts, the last edit line and the rate log are left out, a <br> '
    'breaks the line and a named link keeps its address',
    (tester) async {
      final post = _webFloor(
        [
          '<div class="t_fsz"><table cellspacing="0" cellpadding="0"><tr><td class="t_f" id="postmessage_$_pid">',
          '<i class="pstatus"> 本帖最后由 Bob 于 2026-11-01 12:00 编辑 </i>',
          // No newline after the `<br>`: the line break is the tag's alone.
          '第一行<font class="jammer">zz</font><br />',
          '第二行 <a href="https://example.com/file.zip" target="_blank">下载</a>',
          '<div class="tip tip_4" id="attach_1_menu" style="display: none">点击文件名下载附件</div>',
          '<script type="text/javascript">replyreload += \',\' + $_pid;</script>',
          '</td></tr></table></div>',
          '<div id="comment_$_pid" class="cm"></div>',
          // The page heads the rate log with a heading of its own.
          '<h3 class="psth xs1"><span class="icon_ring vm"></span>评分</h3>',
          '<dl id="ratelog_$_pid" class="rate"><dd>参与人数 1 威望 +1 Carol 好</dd></dl>',
        ].join(),
      );
      await pumpFloor(tester, post);
      expect(await copyTextDialog(tester), '第一行\n第二行 下载 (https://example.com/file.zip)');
    },
  );

  testWidgets('a floor of the web page with jammer text: none of it, the lines as the floor breaks them', (
    tester,
  ) async {
    await pumpFloor(tester, _webFloor(_data('render_regression/floors/h01-jammer.html')));
    final text = await copyTextDialog(tester);
    expect(text, '律种子还于，提律事两统南间，建先资全少空。\n应节金织书条数音，次内及切。\n\n因节东为打两。');
    for (final jammer in ['运那信时', '图她至不门', '先南员名研', '回以']) {
      expect(text, isNot(contains(jammer)));
    }
  });

  testWidgets('a floor of the plugin: the text "copy as plain text" writes, the tips, the player script and the '
      '"copy code" label left out', (tester) async {
    await pumpFloor(tester, _pluginFloor('thread_v14_attachments.json', '4989'));
    final plain = await copyAsPlainText(tester);
    final text = await copyTextDialog(tester);
    expect(text, plain);

    final lines = text.split('\n');
    expect(lines.first, '首樓 [smile] 表情與各種標籤 282713');
    expect(
      lines,
      containsAll(['[图片] https://example.com/a.png', '連結 (https://example.com/) https://example.com/auto']),
    );
    expect(lines, contains('粗體 紅字 大字'), reason: 'a line of its own: the <br> after it breaks it');
    expect(text, contains('<?php echo 1; ?>'));
    expect(text, contains('結尾'));
    for (final left in ['detectPlayer(', '复制代码', '下载附件', '[记录]', '购买', '上传']) {
      expect(text, isNot(contains(left)), reason: left);
    }
  });

  testWidgets('a rated floor of the plugin: the rates of its rate log are left out', (tester) async {
    await pumpFloor(tester, _pluginFloor('thread_v3_rated.json', '200001'));
    final plain = await copyAsPlainText(tester);
    final text = await copyTextDialog(tester);
    expect(text, plain);
    expect(text, startsWith('申報如下：\n[master]\n[node1]13[/node1]\n'));
    expect(text, endsWith('[/master]\n以上，謝謝版主。'), reason: 'nothing of the rate log after it, its heading neither');
    for (final left in ['参与人数', '威望', '收起', '理由', '查看全部评分']) {
      expect(text, isNot(contains(left)), reason: left);
    }
  });

  testWidgets('a floor with no text it shows still opens the dialog, empty', (tester) async {
    await pumpFloor(
      tester,
      _webFloor('<div class="t_fsz"><font class="jammer">zz</font><span style="display:none">tip</span></div>'),
    );
    expect(await copyTextDialog(tester), isEmpty);
  });
}
