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
import 'package:tsdm_client/features/form_post/widgets/form_post_view.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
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

  /// The post form of the app API answered.
  Map<String, dynamic> postForm = _json('post_v16_newthread_formpost');

  /// When set, a preview is answered once it completes.
  Completer<void>? previewGate;

  /// The forum's answer to the thread posted.
  String write = 'write_v13_formpost_ok';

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
        answer = postForm;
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
        await previewGate?.future;
        answer = previews.length > 1 ? previews.removeAt(0) : previews.single;
      } else if (query['mod'] == 'post') {
        answer = _json(write);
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

  Future<void> pump(WidgetTester tester, {String fid = '11', ThreadModeTransfer? transfer, bool settle = true}) async {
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
    if (settle) await _settle(tester);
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
    // The forum's html as it comes: a link in it (an image needs the image cache, not in this test).
    forum.previews
      ..clear()
      ..add({
        ..._json('preview_ok'),
        'html':
            '<div class="fp-pv"><b>封面</b><br /> '
            '网盘 Cloud：百度网盘<br /><a href="https://example.com/s/1abc" target="_blank">https://example.com/s/1abc</a></div>',
      });
    await pump(tester);
    await fillRequired(tester);
    await tester.tap(find.byKey(const ValueKey('form-post-preview')));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text(_json('preview_ok')['subject'] as String), findsOneWidget);
    expect(find.textContaining('网盘 Cloud', findRichText: true), findsWidgets);
    expect(find.textContaining('https://example.com/s/1abc', findRichText: true), findsWidgets);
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

  testWidgets("the bar's buttons of the form are there in the first frame of the form", (tester) async {
    forum.form = {..._json('form_new_music'), 'modbypass': 1};
    await pump(tester, settle: false);
    var frames = 0;
    while (find.byKey(const ValueKey('form-post-view')).evaluate().isEmpty && frames++ < 100) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
    // The same frame: no rebuild of the page needed.
    expect(find.byKey(const ValueKey('form-post-preview')), findsOneWidget);
    expect(find.byKey(const ValueKey('form-post-toggle')), findsOneWidget);
    await _unpump(tester);
  });

  testWidgets('a multi-line field grows with its text: the page scrolls, not the field', (tester) async {
    await pump(tester);
    expect(tester.widget<TextField>(_field('介绍')).maxLines, isNull);
    await _unpump(tester);
  });

  testWidgets('the keyboard: the form ends above it', (tester) async {
    await pump(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.byType(FormPostView)).dy, lessThanOrEqualTo(4000 - 600));
    await _unpump(tester);
  });

  testWidgets('another template cancelled: the picker shows the template still chosen', (tester) async {
    final json = _json('form_new_music');
    final first = (json['templates'] as List).single as Map<String, dynamic>;
    forum.form = {
      ...json,
      'templates': [
        first,
        {...first, 'id': 2, 'name': '另一个模板'},
      ],
    };
    await pump(tester);
    await tester.enterText(_field('标题'), '写了');
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('另一个模板').last);
    await tester.pumpAndSettle();
    // Asked: the values would go.
    await tester.tap(find.text(context(tester).t.general.cancel).last);
    await tester.pumpAndSettle();
    final picker = tester.widget<DropdownButtonFormField<int>>(find.byType(DropdownButtonFormField<int>));
    expect(picker.initialValue, first['id']);
    expect(find.text('另一个模板'), findsNothing);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '写了');
    await _unpump(tester);
  });

  testWidgets('the preview asked: the form waits, what is sent is what it was asked with', (tester) async {
    forum
      ..previewGate = Completer<void>()
      ..previews.first = {..._json('preview_ok'), 'html': _json('preview_errors')['html']};
    await pump(tester);
    await fillRequired(tester);
    await tester.tap(find.byKey(const ValueKey('form-post-preview')));
    await tester.pump();
    expect(tester.widget<FormPostView>(find.byType(FormPostView)).enabled, isFalse);
    forum.previewGate!.complete();
    await _settle(tester);
    await tester.tap(find.text(context(tester).t.general.close));
    await _settle(tester);
    expect(tester.widget<FormPostView>(find.byType(FormPostView)).enabled, isTrue);
    await _unpump(tester);
  });

  Future<void> restore(WidgetTester tester, LocalDraft draft) async {
    getIt.get<LocalDraftStore>().save(1001, draft);
    await _io(tester);
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
    await _settle(tester);
  }

  testWidgets('a draft of the form where the forum gives no form this time: its form kept in the drafts after', (
    tester,
  ) async {
    forum
      ..form = _json('form_new_none')
      // The forum's own form without the tags of the plugin.
      ..postForm = {
        ...jsonDecode(File('test/data/tsdmapp/post_v16_newthread.json').readAsStringSync()) as Map<String, dynamic>,
        'uid': 1001,
      };
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        body: '标题：保留的',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {
          'tpl': 1,
          'values': {'title': '保留的'},
          'src': 'mora:1',
        },
      ),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題'), '改了');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    final kept = (await getIt.get<LocalDraftStore>().list(1001)).single;
    expect(kept.formPost?['values'], {'title': '保留的'});
    expect(kept.formPost?['src'], 'mora:1');
    await _unpump(tester);
  });

  testWidgets("a draft written in the forum's editor where the form is now required: into its first multi-line field", (
    tester,
  ) async {
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        subject: '编辑器标题',
        body: '编辑器内文',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {'tpl': 1, 'values': <String, Object>{}, 'bypass': true},
      ),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, contains('编辑器标题\n编辑器内文'));
    await _unpump(tester);
  });

  testWidgets('a draft of the form: its thread type chosen again', (tester) async {
    forum.postForm = {..._json('post_v16_newthread_formpost'), 'types': _tsdmappTypes()};
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        body: '标题：有分类',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        typeId: '5',
        formPost: const {
          'tpl': 1,
          'values': {'title': '有分类'},
        },
      ),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
    expect(find.text('其他'), findsWidgets);
    await _unpump(tester);
  });

  testWidgets('a draft that fits no field of the form: kept as it is', (tester) async {
    final json = _json('form_new_music');
    final first = (json['templates'] as List).single as Map<String, dynamic>;
    forum.form = {
      ...json,
      'templates': [
        {
          ...first,
          'fields': [
            {'key': 'title', 'type': 'text', 'label': '标题', 'required': 1},
          ],
        },
      ],
    };
    final draft = LocalDraft(
      key: LocalDraftKey.newThread('11'),
      subject: '编辑器标题',
      body: '编辑器内文',
      updatedAt: DateTime(2026, 12, 8),
      threadKind: 'normal',
    );
    await restore(tester, draft);
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsOneWidget);
    await _io(tester);
    expect((await getIt.get<LocalDraftStore>().list(1001)).single.body, '编辑器内文');
    await _unpump(tester);
  });

  testWidgets('the tags the forum fills from the title: checked with the title of the preview, typing stopped', (
    tester,
  ) async {
    forum.previews
      ..clear()
      ..add({..._json('preview_ok'), 'html': _json('preview_errors')['html']});
    await pump(tester);
    await tester.enterText(_field('标题'), 'AP290 測試');
    await choose(tester, '网盘', '百度网盘');
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.enterText(_field('介绍'), '介紹');
    await tester.enterText(_field('网盘链接'), 'https://pan.baidu.com/s/1abc');
    await tester.pumpAndSettle();
    await tester.showKeyboard(_field('网盘链接'));
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    // Asked: the music title of the preview has no 《book》.
    expect(forum.posts.single.$1.queryParameters['id'], 'formpost:preview');
    expect(find.text(context(tester).t.formPost.required(label: '书名')), findsWidgets);
    // The field typed in lets go: its caret would keep it on screen while the keyboard goes, not the tags.
    expect(tester.testTextInput.isVisible, isFalse);
    await _unpump(tester);
  });

  testWidgets('refused for the form (a plugin before 2.9.0): the way to the website stays until taken', (tester) async {
    forum
      ..form = _json('form_new_booktag')
      ..write = 'write_v13_formpost_nofp';
    await pump(
      tester,
      fid: '2',
      transfer: const ThreadModeTransfer(uid: 1001, fid: '2', subject: '專輯標題', body: '內文內文內文內文'),
    );
    await tester.enterText(_field('专辑'), '某专辑');
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    await tester.tap(find.text('確定').last);
    await _settle(tester);
    expect(find.text('本版发帖请使用表单'), findsOneWidget);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(find.text(context(tester).t.draftBox.openBrowser), findsOneWidget, reason: 'still there after 20 s');
    await tester.tap(find.descendant(of: find.byType(SnackBar), matching: find.byIcon(Icons.close)));
    await tester.pumpAndSettle();
    expect(find.text('本版发帖请使用表单'), findsNothing);
    await _unpump(tester);
  });
}

BuildContext context(WidgetTester tester) => tester.element(find.byType(PostEditPage));

Map<String, dynamic> _tsdmappTypes() =>
    (jsonDecode(File('test/data/tsdmapp/post_v16_newthread_types.json').readAsStringSync()) as Map<String, dynamic>)['types']
        as Map<String, dynamic>;
