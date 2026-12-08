/// The editor of a new thread in a forum whose forms plugin binds a template (the music forum of the test forum):
/// the form drawn instead of the title and the post, its conditions followed while the member fills it, the forum's
/// preview asked before the thread is posted with the preview's title and post and the form's fields.
///
/// The plugin's answers of test/data/formpost behind a fake forum; nothing leaves the test.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/models/poll_create.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/post/view/post_edit_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';

const _bob = UserLoginInfo(username: 'Bob', uid: 1001);

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/formpost/$name.json').readAsStringSync()) as Map<String, dynamic>;

/// The fake forum: the post form and the form of the forms plugin of forum 11, the preview, the thread posted.
final class _Forum implements HttpClientAdapter {
  final gets = <Uri>[];
  final posts = <(Uri, Map<String, String>)>[];

  /// The form of the forms plugin answered.
  Map<String, dynamic> form = _json('form_new_music');

  /// The answers of the preview, in turn (the last one kept).
  final previews = <Map<String, dynamic>>[_json('preview_ok')];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final uri = options.uri;
    final query = uri.queryParameters;
    Object? answer;
    if (options.method == 'GET') {
      gets.add(uri);
      if (query['id'] == 'formpost:app' && query['op'] == 'form') {
        answer = form;
      } else if (query['mod'] == 'post' && query['tsdmapp'] == 'json') {
        answer = _json('post_v16_newthread_formpost');
      }
    } else {
      final body = <String, String>{};
      final raw = requestStream == null
          ? ''
          : utf8.decode(await requestStream.fold<List<int>>(<int>[], (a, b) => a..addAll(b)));
      final data = options.data;
      if (data is Map) {
        for (final MapEntry(:key, :value) in data.entries) {
          body['$key'] = '$value';
        }
      } else {
        body.addAll(Uri.splitQueryString(data is String ? data : raw));
      }
      posts.add((uri, body));
      if (query['id'] == 'formpost:preview') {
        answer = previews.length > 1 ? previews.removeAt(0) : previews.single;
      } else if (query['mod'] == 'post') {
        answer = _json('write_v13_formpost_ok');
      }
    }
    if (answer == null) {
      return ResponseBody.fromString('<html>not found</html>', 404);
    }
    return ResponseBody.fromString(
      jsonEncode(answer),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Let the queued writes of the local drafts (in memory, on microtasks) finish.
Future<void> _io(WidgetTester tester) async {
  var done = false;
  unawaited(getIt.get<LocalDraftStore>().pendingWrites.then((_) => done = true));
  for (var i = 0; i < 50 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  await tester.pump();
}

/// The page gone, its timers done.
Future<void> _unpump(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 3));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

/// The field of the form labelled [label] (its decoration's label).
Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && (w.decoration?.labelText == label || w.decoration?.labelText == '$label *'),
);

void main() {
  late AppDatabase db;
  late SettingsRepository settings;
  late _Forum forum;
  late SettingsBloc settingsBloc;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  setUp(() async {
    TsdmAppApi.reset();
    FloodControl.reset();
    FormPostRepository.resetAbsence();
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    forum = _Forum();
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<LocalDraftStore>(LocalDraftStore.memory())
      ..registerSingleton<RecentEmojiStore>(RecentEmojiStore.memory())
      ..registerFactory<NetClientProvider>(
        () => NetClientProvider.buildNoCookie(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
      );
    await settings.init();
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
  });

  tearDown(() async {
    await settingsBloc.close();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  Future<void> pump(WidgetTester tester, {String fid = '11', ThreadModeTransfer? transfer}) async {
    tester.view
      ..physicalSize = const Size(1000, 4000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = AuthenticationRepository(user: _bob);
    addTearDown(auth.dispose);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('below the editor')),
        ),
        GoRoute(
          path: ScreenPaths.editPost,
          name: ScreenPaths.editPost,
          builder: (_, state) => PostEditPage(
            editType: PostEditType.newThread,
            fid: state.pathParameters['fid']!,
            tid: null,
            pid: null,
            transfer: state.extra as ThreadModeTransfer?,
          ),
        ),
        GoRoute(
          path: ScreenPaths.threadV1,
          name: ScreenPaths.threadV1,
          builder: (_, _) => const Scaffold(body: Text('the thread')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      TranslationProvider(
        child: RepositoryProvider<AuthenticationRepository>.value(
          value: auth,
          child: BlocProvider<SettingsBloc>.value(
            value: settingsBloc,
            child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
          ),
        ),
      ),
    );
    unawaited(
      router.pushNamed(
        ScreenPaths.editPost,
        pathParameters: {'editType': '${PostEditType.newThread.index}', 'fid': fid},
        extra: transfer,
      ),
    );
    await _settle(tester);
  }

  Future<void> choose(WidgetTester tester, String label, String item) async {
    await tester.tap(
      find.ancestor(
        of: find.textContaining(RegExp('^${RegExp.escape(label)}( \\*)?\$')),
        matching: find.byType(DropdownButtonFormField<String>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  /// Fill what the music form and its tags require.
  Future<void> fillRequired(WidgetTester tester) async {
    await tester.enterText(_field('标题'), 'AP290 測試');
    await choose(tester, '网盘', '百度网盘');
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.enterText(_field('介绍'), '介紹');
    await tester.enterText(_field('网盘链接'), 'https://pan.baidu.com/s/1abc');
    await tester.enterText(_field('书名'), '书');
    await tester.enterText(_field('小说作者'), '作者');
    await tester.pumpAndSettle();
  }

  testWidgets("the preview: the forum's title and post shown, nothing posted", (tester) async {
    forum.previews
      ..clear()
      ..add({..._json('preview_ok'), 'html': _json('preview_errors')['html']});
    await pump(tester);
    await fillRequired(tester);
    await tester.tap(find.byKey(const ValueKey('form-post-preview')));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text(_json('preview_ok')['subject'] as String), findsOneWidget);
    expect(find.textContaining('网盘 Cloud', findRichText: true), findsWidgets);
    expect(forum.posts.single.$1.queryParameters['id'], 'formpost:preview');
    await tester.tap(find.text(context(tester).t.general.close));
    await _settle(tester);
    expect(forum.posts, hasLength(1));
    await _unpump(tester);
  });

  testWidgets('the local draft: the form kept while it is filled, put back in a new editor', (tester) async {
    await pump(tester);
    await tester.enterText(_field('标题'), '草稿標題');
    await tester.enterText(_field('介绍'), '草稿介紹\n第二行');
    await tester.tap(find.widgetWithText(FilterChip, 'CUE'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    await tester.pumpWidget(const SizedBox());
    await _io(tester);
    await tester.pump(const Duration(seconds: 3));
    final kept = (await getIt.get<LocalDraftStore>().list(1001)).single;
    expect(kept.formPost?['tpl'], 1);
    expect(kept.body, contains('草稿標題'));

    await pump(tester);
    expect(find.byKey(const ValueKey('draft-offer-banner')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '草稿標題');
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '草稿介紹\n第二行');
    expect(tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'CUE')).selected, isTrue);
    expect(forum.posts, isEmpty);
    await _unpump(tester);
  });

  testWidgets('the music template drawn: its intro, its fields, the tags; no title nor post of the forum', (
    tester,
  ) async {
    await pump(tester);
    final template = (_json('form_new_music')['templates'] as List).single as Map<String, dynamic>;
    expect(find.text(template['intro'] as String), findsOneWidget);
    expect(_field('标题'), findsOneWidget);
    expect(_field('作品名称'), findsOneWidget);
    expect(_field('介绍'), findsOneWidget);
    expect(_field('网盘链接'), findsOneWidget);
    expect(_field('书名'), findsOneWidget);
    expect(_field('小说作者'), findsOneWidget);
    expect(_field('商品網址'), findsOneWidget, reason: 'the template reads product pages');
    expect(_field('其他商店'), findsNothing, reason: 'hidden until the store is "其他"');
    expect(_field('網盤鏈接 2'), findsNothing);
    expect(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題'), findsNothing);
    expect(find.byKey(const ValueKey('form-post-preview')), findsOneWidget);
    expect(find.byKey(const ValueKey('form-post-toggle')), findsNothing, reason: 'the forum requires the form');
    expect(
      forum.gets.where((u) => u.queryParameters['id'] == 'formpost:app').single.queryParameters,
      containsPair('fid', '11'),
    );
    await _unpump(tester);
  });

  testWidgets('a condition followed: the other store shown once "其他" is chosen, hidden again after', (tester) async {
    await pump(tester);
    await choose(tester, '购买商店', '其他');
    expect(_field('其他商店'), findsOneWidget);
    await choose(tester, '购买商店', 'mora');
    expect(_field('其他商店'), findsNothing);
    await _unpump(tester);
  });

  testWidgets('sent: checked, the preview asked, its errors marked; then the thread with the form fields', (
    tester,
  ) async {
    forum.previews
      ..clear()
      ..addAll([_json('preview_errors'), _json('preview_ok')]);
    await pump(tester);

    // Nothing filled: the app's own checks, nothing sent.
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    expect(forum.posts, isEmpty);
    expect(find.text(context(tester).t.formPost.required(label: '标题')), findsWidgets);

    await tester.enterText(_field('标题'), 'AP290 測試');
    await choose(tester, '网盘', '百度网盘');
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.enterText(_field('介绍'), '介紹');
    await tester.enterText(_field('网盘链接'), 'https://pan.baidu.com/s/1abc');
    await tester.enterText(_field('书名'), '书');
    await tester.enterText(_field('小说作者'), '作者');
    await tester.tap(find.widgetWithText(FilterChip, 'CUE'));
    await tester.tap(find.widgetWithText(FilterChip, 'LOG'));
    await tester.pumpAndSettle();

    // The forum's preview refuses: its errors on their fields, nothing posted.
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    expect(forum.posts, hasLength(1));
    expect(forum.posts.single.$1.queryParameters['id'], 'formpost:preview');
    expect(find.text('「网盘链接」必须是 http:// 或 https:// 开头的网址'), findsOneWidget);

    // Accepted: confirmed, then posted with the preview's title and post.
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    expect(
      find.textContaining(_json('preview_ok')['subject'] as String, findRichText: true),
      findsWidgets,
      reason: 'in the confirmation',
    );
    await tester.tap(find.text('確定').last);
    await _settle(tester);

    final preview = forum.posts[1].$2;
    expect(preview['fp_preview'], '1');
    expect(preview['fp_tpl'], '1');
    expect(preview['fp[title]'], 'AP290 測試');
    expect(preview['fp[extras][0]'], 'CUE');
    expect(preview['fp[extras][1]'], 'LOG');
    expect(preview.containsKey('fp[store_other]'), isFalse);
    expect(preview['formhash'], 'XXXXXXXX');

    final thread = forum.posts.last;
    expect(thread.$1.queryParameters['topicsubmit'], 'yes');
    final body = thread.$2;
    expect(body['subject'], _json('preview_ok')['subject']);
    expect(body['message'], _json('preview_ok')['message']);
    expect(body['fp_submit'], '1');
    expect(body['fp_tpl'], '1');
    expect(body['fp[title]'], 'AP290 測試');
    expect(body['fp[link]'], 'https://pan.baidu.com/s/1abc');
    expect(body['fp[extras][1]'], 'LOG');
    expect(body['fpbt_book'], '书');
    expect(body['fpbt_author'], '作者');
    expect(body.containsKey('fp_price'), isFalse, reason: 'the group may not sell');
    expect(forum.posts, hasLength(3));
    await _unpump(tester);
  });

  testWidgets("a forum with the tags alone: the forum's editor with the two tags above it, posted with them", (
    tester,
  ) async {
    forum.form = _json('form_new_booktag');
    await pump(
      tester,
      fid: '2',
      transfer: const ThreadModeTransfer(uid: 1001, fid: '2', subject: '專輯標題', body: '內文內文內文內文'),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
    expect(_field('专辑'), findsOneWidget);
    expect(_field('歌手'), findsOneWidget);
    expect(find.text('填专辑名，不用写卷数'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    expect(forum.posts, isEmpty, reason: 'the required tag is empty');
    expect(find.text(context(tester).t.formPost.required(label: '专辑')), findsWidgets);

    await tester.enterText(_field('专辑'), '某专辑');
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    await tester.tap(find.text('確定').last);
    await _settle(tester);
    final body = forum.posts.single.$2;
    expect(body['subject'], '專輯標題');
    expect(body['fpbt_book'], '某专辑');
    expect(body['fpbt_author'], '');
    expect(body.containsKey('fp_submit'), isFalse);
    expect(body.containsKey('fp_bypass'), isFalse);
    await _unpump(tester);
  });

  testWidgets("allowed by the template: the forum's editor chosen, posted with fp_bypass and the template", (
    tester,
  ) async {
    final form = _json('form_new_music');
    ((form['templates'] as List).single as Map<String, dynamic>)['allow_editor'] = 1;
    forum.form = form;
    await pump(tester);
    expect(find.byKey(const ValueKey('form-post-toggle')), findsOneWidget);
    await tester.enterText(_field('标题'), 'AP290 選了編輯器');
    await tester.tap(find.byKey(const ValueKey('form-post-toggle')));
    await _settle(tester);
    // The title and the post the forum makes of the form so far went into the forum's editor.
    expect(forum.posts.single.$1.queryParameters['id'], 'formpost:preview');
    expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
    expect(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題'), findsOneWidget);
    expect(_field('书名'), findsOneWidget, reason: 'the tags stay');
    await tester.enterText(_field('书名'), '书');
    await tester.enterText(_field('小说作者'), '作者');
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    await tester.tap(find.text('確定').last);
    await _settle(tester);
    final body = forum.posts.last.$2;
    expect(body['subject'], _json('preview_ok')['subject']);
    expect(body['fp_bypass'], '1');
    expect(body['fp_tpl'], '1');
    expect(body['fpbt_book'], '书');
    expect(body.keys.where((k) => k.startsWith('fp[')), isEmpty);
    expect(body.containsKey('fp_submit'), isFalse);
    await _unpump(tester);
  });
}

BuildContext context(WidgetTester tester) => tester.element(find.byType(PostEditPage));
