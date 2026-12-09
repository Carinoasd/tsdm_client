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
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_view.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/models/poll_create.dart';
import 'package:tsdm_client/features/post/models/special_thread_form.dart';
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

  /// The answer of a product read.
  Map<String, dynamic> fetchAnswer = _json('fetch_ok');

  /// When set, a product read times out as dio tells it.
  bool fetchTimesOut = false;

  /// When set, a product read is answered once it completes.
  Completer<void>? fetchGate;

  /// The member's templates listed (`op=tpl_list`).
  Map<String, dynamic> userTemplates = _json('tpl_list');

  /// The receive timeout each request of the forms plugin was sent with, by its endpoint (`formpost:fetch`).
  final timeouts = <String, Duration?>{};

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final uri = options.uri;
    final query = uri.queryParameters;
    Object? answer;
    if (options.method == 'GET') {
      gets.add(uri);
      if (query['id'] == 'formpost:app' && query['op'] == 'form') {
        answer = form;
      } else if (query['id'] == 'formpost:app' && query['op'] == 'tpl_list') {
        answer = userTemplates;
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
      if (query['id'] case final id? when id.startsWith('formpost:')) {
        timeouts[id] = options.receiveTimeout;
      }
      if (query['id'] == 'formpost:preview') {
        await previewGate?.future;
        answer = previews.length > 1 ? previews.removeAt(0) : previews.single;
      } else if (query['id'] == 'formpost:app' && query['op'] == 'tpl_save') {
        answer = _json('tpl_save_ok');
      } else if (query['id'] == 'formpost:fetch') {
        await fetchGate?.future;
        if (fetchTimesOut) {
          throw DioException.receiveTimeout(timeout: options.receiveTimeout ?? Duration.zero, requestOptions: options);
        }
        answer = fetchAnswer;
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

  Future<void> pump(
    WidgetTester tester, {
    String fid = '11',
    ThreadModeTransfer? transfer,
    bool settle = true,
    bool pollOffered = false,
  }) async {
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
            pollOffered: pollOffered,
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
          'tags': ['旧书', '旧作者'],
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
    // No form to show the tags here: kept as they were typed.
    expect(kept.formPost?['tags'], ['旧书', '旧作者']);
    // Written in the editor now: back with the form, the title and the post come too.
    expect(kept.formPost?['bypass'], isTrue);
    await _unpump(tester);

    forum
      ..form = _json('form_new_music')
      ..postForm = _json('post_v16_newthread_formpost');
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
    await _settle(tester);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '保留的');
    // The post kept was the summary of these values: the title written alone goes in.
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '改了');
    expect(tester.widget<TextField>(_field('书名')).controller!.text, '旧书');
    await _unpump(tester);
  });

  testWidgets('a draft of the form where the forum gives no form, not changed: back with the form, its values alone', (
    tester,
  ) async {
    forum
      ..form = _json('form_new_none')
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
        },
      ),
    );
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    expect((await getIt.get<LocalDraftStore>().list(1001)).single.formPost?['bypass'], isNull);
    await _unpump(tester);

    forum
      ..form = _json('form_new_music')
      ..postForm = _json('post_v16_newthread_formpost');
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
    await _settle(tester);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '保留的');
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, isEmpty, reason: 'no summary put in');
    await _unpump(tester);
  });

  testWidgets('a draft of the form with a style around a block marker, where the forum gives no form: the editor holds '
      'its summary repaired; back in the form, what was written there besides', (tester) async {
    forum
      ..form = _json('form_new_none')
      ..postForm = {
        ...jsonDecode(File('test/data/tsdmapp/post_v16_newthread.json').readAsStringSync()) as Map<String, dynamic>,
        'uid': 1001,
      };
    const intro = '[color=red][spoiler=x][/color]內容[color=red][/spoiler][/color]';
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        body: '标题：保留的\n介绍：\n$intro',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {
          'tpl': 1,
          'values': {'title': '保留的', 'intro': intro},
        },
      ),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
    // A draft of the form keeps no document of the editor: its post is parsed, the nesting repaired first (the
    // spoiler's head kept, the colors around nothing dropped), as the editor takes any post in.
    expect(
      tester.widget<RichEditor>(find.byType(RichEditor)).controller.toForumBBCode(),
      '标题：保留的\n介绍：\n[spoiler=x]內容[/spoiler]',
    );
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題'), '改了');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    await _unpump(tester);

    forum
      ..form = _json('form_new_music')
      ..postForm = _json('post_v16_newthread_formpost');
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
    await _settle(tester);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '保留的');
    // The post kept was the summary of these values as the editor writes it: the title written alone goes in.
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '$intro\n改了');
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
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '编辑器标题\n编辑器内文');
    await _unpump(tester);
  });

  testWidgets('a draft of the form written on in an editor without it: its values back, what was added after them', (
    tester,
  ) async {
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        subject: '编辑器标题',
        // The summary of the values, as the forum's editor wrote it back (no last line break), and a line added.
        body: '标题：保留的\n介绍：\n保留的介绍\n\n编辑器加的一行',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {
          'tpl': 1,
          'values': {'title': '保留的', 'intro': '保留的介绍\n'},
          'bypass': true,
        },
      ),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '保留的');
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '保留的介绍\n编辑器标题\n编辑器加的一行');
    await _unpump(tester);
  });

  testWidgets('a draft of the form whose post is its summary with line breaks added after it: nothing put in', (
    tester,
  ) async {
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        subject: '',
        // Written on in the forum's editor (`bypass`) with only line breaks: nothing to add to the values, and the last
        // of them does not end with a line break, so a line put after it would show.
        body: '标题：保留的\n介绍：\n保留的介绍\n\n',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {
          'tpl': 1,
          'values': {'title': '保留的', 'intro': '保留的介绍'},
          'bypass': true,
        },
      ),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '保留的');
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '保留的介绍', reason: 'no empty line put in');
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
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

  testWidgets('a draft of a template the forum no longer offers: its values in the template now, told so', (
    tester,
  ) async {
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        body: '标题：旧模板的标题',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {
          'tpl': 99,
          'values': {'title': '旧模板的标题'},
        },
      ),
    );
    expect(find.text(context(tester).t.formPost.draftTemplateGone), findsOneWidget);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '旧模板的标题');
    await _unpump(tester);
  });

  testWidgets('a draft of a template the forum no longer offers, written in an editor without the form: the whole post '
      'into the form', (tester) async {
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        subject: '编辑器标题',
        // The summary of the other template, the same as the summary of the template here would be.
        body: '标题：旧模板的标题',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {
          'tpl': 99,
          'values': {'title': '旧模板的标题'},
          'bypass': true,
        },
      ),
    );
    expect(find.text(context(tester).t.formPost.draftTemplateGone), findsOneWidget);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '旧模板的标题');
    // Made of the labels of another template: put in as it is.
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '编辑器标题\n标题：旧模板的标题');
    await _unpump(tester);
  });

  for (final (what, tpl) in [
    ('a template the forum no longer offers', 99),
    ('the template still offered, one of its fields removed since', 1),
  ]) {
    testWidgets('a draft of $what, with a value no field here takes: the draft kept aside as it was, told so', (
      tester,
    ) async {
      final draft = LocalDraft(
        key: LocalDraftKey.newThread('11'),
        body: '标题：旧的标题\n旧栏位：只在旧模板的内容',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: {
          'tpl': tpl,
          'values': const {'title': '旧的标题', 'oldkey': '只在旧模板的内容'},
        },
      );
      await restore(tester, draft);
      final tr = context(tester).t.formPost;
      expect(find.text(tr.draftValuesKeptAside), findsOneWidget);
      expect(find.text(tr.draftTemplateGone), findsNothing, reason: 'not all of it went into the template');
      expect(tester.widget<TextField>(_field('标题')).controller!.text, '旧的标题');
      expect(tester.widget<TextField>(_field('介绍')).controller!.text, isEmpty);
      // Written in the form after: its draft goes over the key of the draft taken, which is kept aside as it was.
      await tester.enterText(_field('解压密码'), 'x');
      await tester.pump(const Duration(seconds: 5));
      await _io(tester);
      final stored = await getIt.get<LocalDraftStore>().list(1001);
      final aside = stored.where((e) => e.key.isBackup).single;
      expect(aside.key.target, LocalDraftKey.newThread('11'));
      expect((aside.body, aside.formPost), (draft.body, draft.formPost));
      expect(stored.where((e) => !e.key.isBackup).single.formPost?['values'], {'title': '旧的标题', 'unzip': 'x'});
      await _unpump(tester);
    });
  }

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
    // Written in the form after: its draft goes over the key of the draft taken, which is kept aside.
    await tester.enterText(_field('标题'), '表單標題');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    final stored = await getIt.get<LocalDraftStore>().list(1001);
    final aside = stored.where((e) => e.key.isBackup).single;
    expect(aside.key.target, LocalDraftKey.newThread('11'));
    expect(aside.subject, '编辑器标题');
    expect(aside.body, '编辑器内文');
    expect(stored.where((e) => !e.key.isBackup).single.formPost?['values'], {'title': '表單標題'});
    await _unpump(tester);
  });

  testWidgets('a draft opened from the list, kept aside, that fits no field: kept aside still', (tester) async {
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
    final key = LocalDraftKey.newThread('11').backupAt(1765000000000);
    final store = getIt.get<LocalDraftStore>()
      ..save(
        1001,
        LocalDraft(key: key, subject: '备份标题', body: '备份内文', updatedAt: DateTime(2026, 12, 6), threadKind: 'normal'),
      );
    await _io(tester);
    store.preferNext(1001, key);
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
    await _settle(tester);
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsOneWidget);
    await tester.enterText(_field('标题'), '表單標題');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    final kept = (await store.list(1001)).where((e) => e.key == key).single;
    expect(kept.subject, '备份标题');
    expect(kept.body, '备份内文');
    await _unpump(tester);
  });

  testWidgets('shared into a forum requiring the form: the title and the post go into its first multi-line field', (
    tester,
  ) async {
    await pump(
      tester,
      transfer: const ThreadModeTransfer(uid: 1001, fid: '11', subject: '分享標題', body: '分享內文'),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '分享標題\n分享內文');
    // Content of the form now: kept in its draft (and asked about when leaving).
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    final kept = (await getIt.get<LocalDraftStore>().list(1001)).single;
    expect(kept.body, contains('分享內文'));
    expect((kept.formPost?['values'] as Map?)?['intro'], '分享標題\n分享內文');
    await _unpump(tester);
  });

  // An older draft with the title or the post of the share, not both: not what an editor switched from wrote last.
  for (final (subject, body) in [('分享標題', '舊草稿內文'), ('舊草稿標題', '分享內文')]) {
    testWidgets('shared into a forum requiring the form, an older draft "$subject" stored: that draft offered, kept '
        'aside once the form is written', (tester) async {
      getIt.get<LocalDraftStore>().save(
        1001,
        LocalDraft(
          key: LocalDraftKey.newThread('11'),
          subject: subject,
          body: body,
          updatedAt: DateTime(2026, 12, 7),
          threadKind: 'normal',
        ),
      );
      await _io(tester);
      await pump(
        tester,
        transfer: const ThreadModeTransfer(uid: 1001, fid: '11', subject: '分享標題', body: '分享內文'),
      );
      expect(tester.widget<TextField>(_field('介绍')).controller!.text, '分享標題\n分享內文');
      // Another draft, which the form's draft must not go over.
      expect(find.byKey(const ValueKey('draft-offer-restore')), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await _io(tester);
      final stored = await getIt.get<LocalDraftStore>().list(1001);
      final aside = stored.where((e) => e.key.isBackup).single;
      expect((aside.subject, aside.body), (subject, body));
      expect(stored.where((e) => !e.key.isBackup).single.formPost?['values'], {'intro': '分享標題\n分享內文'});
      await _unpump(tester);
    });
  }

  testWidgets('shared into a forum requiring the form without a multi-line field: kept aside in the local drafts', (
    tester,
  ) async {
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
    await pump(
      tester,
      transfer: const ThreadModeTransfer(uid: 1001, fid: '11', subject: '分享標題', body: '分享內文'),
    );
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsOneWidget);
    await _io(tester);
    final aside = (await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup).single;
    expect(aside.subject, '分享標題');
    expect(aside.body, '分享內文');
    await _unpump(tester);
  });

  testWidgets('shared where the plugin requires the form but gives no template: in the editor, nothing said', (
    tester,
  ) async {
    forum.form = {..._json('form_new_music'), 'templates': <Object>[]};
    await pump(
      tester,
      transfer: const ThreadModeTransfer(uid: 1001, fid: '11', subject: '分享標題', body: '分享內文'),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    expect(find.text('分享標題'), findsWidgets);
    await _unpump(tester);
  });

  testWidgets('the form carried from the editor of another kind: its values back, its summary not into the form', (
    tester,
  ) async {
    // Kept as the drafts keep it by the editor switched from, which wrote it last.
    getIt.get<LocalDraftStore>().save(
      1001,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        body: '标题：带回来的',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {
          'tpl': 1,
          'values': {'title': '带回来的'},
        },
      ),
    );
    await _io(tester);
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: '',
        body: '标题：带回来的',
        formPost: {
          'tpl': 1,
          'values': {'title': '带回来的'},
        },
      ),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '带回来的');
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, isEmpty);
    expect(find.byKey(const ValueKey('draft-offer-banner')), findsNothing, reason: 'what the other editor wrote');
    await _unpump(tester);
  });

  testWidgets('the form carried, written in the editor of another kind: what was written into the form as well', (
    tester,
  ) async {
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: '懸賞頁的標題',
        body: '标题：带回来的',
        formPost: {
          'tpl': 1,
          'values': {'title': '带回来的'},
          'bypass': true,
        },
      ),
    );
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '带回来的');
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '懸賞頁的標題');
    await _unpump(tester);
  });

  testWidgets('the form carried of a template the forum no longer offers, written in the editor of another kind: the '
      'whole post into the form', (tester) async {
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: '懸賞頁的標題',
        body: '标题：旧模板的标题',
        formPost: {
          'tpl': 99,
          'values': {'title': '旧模板的标题'},
          'bypass': true,
        },
      ),
    );
    expect(find.text(context(tester).t.formPost.draftTemplateGone), findsOneWidget);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '旧模板的标题');
    // Made of the labels of another template: put in as it is.
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '懸賞頁的標題\n标题：旧模板的标题');
    await _unpump(tester);
  });

  testWidgets('the form carried of a template the forum no longer offers, written in the editor of another kind, to a '
      "template allowing the forum's editor: in that editor, nothing put into the form behind it", (tester) async {
    final json = _json('form_new_music');
    final first = (json['templates'] as List).single as Map<String, dynamic>;
    forum.form = {
      ...json,
      'templates': [
        {...first, 'allow_editor': 1},
      ],
    };
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: '懸賞頁的標題',
        body: '标题：旧模板的标题',
        formPost: {
          'tpl': 99,
          'values': {'title': '旧模板的标题'},
          'bypass': true,
        },
      ),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsNothing, reason: "the forum's editor shown");
    expect(find.text(context(tester).t.formPost.draftTemplateGone), findsOneWidget);
    final title = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題');
    expect(tester.widget<TextField>(title).controller!.text, '懸賞頁的標題');
    expect(tester.widget<RichEditor>(find.byType(RichEditor)).controller.toForumBBCode(), '标题：旧模板的标题');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    final kept = (await getIt.get<LocalDraftStore>().list(1001)).single;
    expect(kept.formPost?['values'], {'title': '旧模板的标题'}, reason: 'nothing put into the form behind the editor');
    await _unpump(tester);
  });

  testWidgets('the form carried of a template the forum no longer offers: its values in the template now, told so', (
    tester,
  ) async {
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: '',
        body: '标题：旧模板的标题',
        formPost: {
          'tpl': 99,
          'values': {'title': '旧模板的标题'},
        },
      ),
    );
    expect(find.text(context(tester).t.formPost.draftTemplateGone), findsOneWidget);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '旧模板的标题');
    await _unpump(tester);
  });

  testWidgets('the form carried of a template the forum no longer offers, with a value no field here takes: kept aside '
      'as it came, told so', (tester) async {
    const transfer = ThreadModeTransfer(
      uid: 1001,
      fid: '11',
      subject: '',
      body: '标题：旧模板的标题\n旧栏位：只在旧模板的内容',
      formPost: {
        'tpl': 99,
        'values': {'title': '旧模板的标题', 'oldkey': '只在旧模板的内容'},
      },
    );
    await pump(tester, transfer: transfer);
    final tr = context(tester).t.formPost;
    expect(find.text(tr.draftValuesKeptAside), findsOneWidget);
    expect(find.text(tr.draftTemplateGone), findsNothing);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '旧模板的标题');
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, isEmpty, reason: 'its summary not put in');
    await _io(tester);
    final aside = (await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup).single;
    expect(aside.key.target, LocalDraftKey.newThread('11'));
    expect((aside.body, aside.formPost), (transfer.body, transfer.formPost));
    await _unpump(tester);
  });

  /// The music form without its template: the tags alone.
  Map<String, dynamic> tagsOnly() => {..._json('form_new_music'), 'templates': <Object>[]};

  BBCodeEditorController editor(WidgetTester tester) => tester.widget<RichEditor>(find.byType(RichEditor)).controller;

  testWidgets('a draft of a template where the forum gives the tags alone: its values kept, the tags taken; back in '
      'the form once the template is', (tester) async {
    forum.form = tagsOnly();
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
          'tags': ['旧书', '旧作者'],
          'src': 'mora:1',
        },
      ),
    );
    // No template its values could have gone into: nothing said of one.
    expect(find.text(context(tester).t.formPost.draftTemplateGone), findsNothing);
    expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
    expect(editor(tester).toForumBBCode(), '标题：保留的');
    expect(tester.widget<TextField>(_field('书名')).controller!.text, '旧书');
    await tester.enterText(_field('书名'), '新书');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    var kept = (await getIt.get<LocalDraftStore>().list(1001)).single;
    expect(kept.formPost?['tpl'], 1);
    expect(kept.formPost?['values'], {'title': '保留的'});
    expect(kept.formPost?['src'], 'mora:1');
    expect(kept.formPost?['tags'], ['新书', '旧作者']);
    expect(kept.formPost?['bypass'], isNull, reason: 'the title and the post as the summary put them');

    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題'), '新标题');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    kept = (await getIt.get<LocalDraftStore>().list(1001)).single;
    expect(kept.formPost?['values'], {'title': '保留的'});
    expect(kept.formPost?['bypass'], isTrue, reason: 'written in the editor');
    await _unpump(tester);

    forum.form = _json('form_new_music');
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
    await _settle(tester);
    expect(find.text(context(tester).t.formPost.draftTemplateGone), findsNothing);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '保留的');
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '新标题');
    expect(tester.widget<TextField>(_field('书名')).controller!.text, '新书');
    await _unpump(tester);
  });

  testWidgets('the form carried where the forum gives the tags alone: its values kept with the tags typed here', (
    tester,
  ) async {
    forum.form = tagsOnly();
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: '',
        body: '标题：带回来的',
        formPost: {
          'tpl': 1,
          'values': {'title': '带回来的'},
        },
      ),
    );
    expect(find.text(context(tester).t.formPost.draftTemplateGone), findsNothing);
    expect(editor(tester).toForumBBCode(), '标题：带回来的');
    await tester.enterText(_field('书名'), '某书');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    var kept = (await getIt.get<LocalDraftStore>().list(1001)).single;
    expect(kept.formPost?['tpl'], 1);
    expect(kept.formPost?['values'], {'title': '带回来的'});
    expect(kept.formPost?['tags'], ['某书', '']);
    expect(kept.formPost?['bypass'], isNull);

    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題'), '新标题');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    kept = (await getIt.get<LocalDraftStore>().list(1001)).single;
    expect(kept.formPost?['values'], {'title': '带回来的'});
    expect(kept.formPost?['bypass'], isTrue, reason: 'written in the editor');
    await _unpump(tester);
  });

  for (final carried in [false, true]) {
    testWidgets('the form ${carried ? 'carried' : 'of a draft restored'} where the forum gives the tags alone, the '
        "forum's editor emptied: its values still the draft", (tester) async {
      forum.form = tagsOnly();
      const form = {
        'tpl': 1,
        'values': {'title': '保留的'},
      };
      if (carried) {
        await pump(
          tester,
          transfer: const ThreadModeTransfer(uid: 1001, fid: '11', subject: '', body: '标题：保留的', formPost: form),
        );
      } else {
        await restore(
          tester,
          LocalDraft(
            key: LocalDraftKey.newThread('11'),
            body: '标题：保留的',
            updatedAt: DateTime(2026, 12, 8),
            threadKind: 'normal',
            formPost: form,
          ),
        );
      }
      expect(editor(tester).toForumBBCode(), '标题：保留的');
      await tester.pump(const Duration(seconds: 5));
      await _io(tester);
      expect((await getIt.get<LocalDraftStore>().list(1001)).single.body, '标题：保留的');
      final written = editor(tester);
      written.replaceText(0, written.document.length - 1, '', const TextSelection.collapsed(offset: 0));
      await tester.pump(const Duration(seconds: 5));
      await _io(tester);
      // The tags as the forum gives them and the editor empty: the values kept are all there is, still the draft.
      final stored = await getIt.get<LocalDraftStore>().list(1001);
      expect(stored, hasLength(1), reason: 'not deleted with what the editor held');
      final kept = stored.single;
      expect(kept.body, '');
      expect(kept.formPost?['tpl'], 1);
      expect(kept.formPost?['values'], {'title': '保留的'});
      await _unpump(tester);
    });
  }

  testWidgets('a draft of a template with its tags alone, where the forum gives the tags alone, the tags cleared: the '
      'draft goes', (tester) async {
    forum.form = tagsOnly();
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        body: '',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {
          'tpl': 1,
          'values': <String, Object>{},
          'tags': ['旧书', '旧作者'],
        },
      ),
    );
    expect(tester.widget<TextField>(_field('书名')).controller!.text, '旧书');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    expect(await getIt.get<LocalDraftStore>().list(1001), hasLength(1));
    await tester.enterText(_field('书名'), '');
    await tester.enterText(_field('小说作者'), '');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    // The tags shown are the draft's: cleared there, the ones it came with are no content.
    expect(await getIt.get<LocalDraftStore>().list(1001), isEmpty);
    await _unpump(tester);
  });

  testWidgets("the form carried into its template, its values cleared there and the forum's editor chosen, nothing "
      'written: no draft, leaving asks nothing', (tester) async {
    final json = _json('form_new_music');
    ((json['templates'] as List).single as Map<String, dynamic>)['allow_editor'] = 1;
    forum.form = json;
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: '',
        body: '标题：帶過來的',
        formPost: {
          'tpl': 1,
          'values': {'title': '帶過來的'},
        },
      ),
    );
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '帶過來的');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    expect((await getIt.get<LocalDraftStore>().list(1001)).single.formPost?['values'], {'title': '帶過來的'});
    await tester.enterText(_field('标题'), '');
    await tester.tap(find.byKey(const ValueKey('form-post-toggle')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('form-post-view')), findsNothing, reason: "the forum's editor shown");
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    // The form carried went into this form, which shows its values: nothing of it is kept beside the form.
    expect(await getIt.get<LocalDraftStore>().list(1001), isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('leave-edit-discard')), findsNothing);
    expect(find.text('below the editor'), findsOneWidget);
    await _unpump(tester);
  });

  /// The title field of the forum's editor.
  Finder titleField() => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題');

  testWidgets('a draft written where the forum gave the tags alone, restored where it requires a template: the title '
      'and the post into its first multi-line field', (tester) async {
    forum.form = tagsOnly();
    await pump(tester);
    await tester.enterText(titleField(), '标签页的标题');
    editor(tester)
      ..moveCursorToEnd()
      ..insertTextAtCursor('标签页的内文');
    await tester.enterText(_field('书名'), '某书');
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    final written = (await getIt.get<LocalDraftStore>().list(1001)).single;
    expect((written.subject, written.body), ('标签页的标题', '标签页的内文'));
    expect(written.formPost?['tpl'], isNull);
    await _unpump(tester);

    forum.form = _json('form_new_music');
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '标签页的标题\n标签页的内文');
    expect(tester.widget<TextField>(_field('书名')).controller!.text, '某书');
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    final kept = (await getIt.get<LocalDraftStore>().list(1001)).single;
    expect((kept.formPost?['values'] as Map?)?['intro'], '标签页的标题\n标签页的内文');
    await _unpump(tester);
  });

  testWidgets('switched in from where the forum gave the tags alone, to a template required: the title and the post '
      'into its first multi-line field', (tester) async {
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: '标签页的标题',
        body: '标签页的内文',
        formPost: {
          'tpl': null,
          'values': <String, Object>{},
          'tags': ['某书', ''],
        },
      ),
    );
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '标签页的标题\n标签页的内文');
    expect(tester.widget<TextField>(_field('书名')).controller!.text, '某书');
    await _unpump(tester);
  });

  testWidgets('a draft written where the forum gave the tags alone, restored where the template allows the editor: in '
      'the editor', (tester) async {
    final json = _json('form_new_music');
    final first = (json['templates'] as List).single as Map<String, dynamic>;
    forum.form = {
      ...json,
      'templates': [
        {...first, 'allow_editor': 1},
      ],
    };
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        subject: '标签页的标题',
        body: '标签页的内文',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {
          'tpl': null,
          'values': <String, Object>{},
          'tags': ['某书', ''],
        },
      ),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
    expect(tester.widget<TextField>(titleField()).controller!.text, '标签页的标题');
    expect(editor(tester).toForumBBCode(), '标签页的内文');
    expect(tester.widget<TextField>(_field('书名')).controller!.text, '某书');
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

  testWidgets('a product read: waited for as long as the plugin may take; one that timed out told to be tried again', (
    tester,
  ) async {
    forum.fetchTimesOut = true;
    await pump(tester);
    await tester.enterText(
      find.byKey(const ValueKey('form-post-fetch-url')),
      'https://mora.jp/package/43000066/CVRD-836H/',
    );
    await tester.tap(find.byKey(const ValueKey('form-post-fetch')));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(forum.timeouts['formpost:fetch'], FormPostRepository.fetchTimeout);
    // Past what the forum may take: its fetch endpoint runs up to 90 seconds (`set_time_limit(90)` of fetch.inc.php),
    // the website waiting 75 (fp.js); a read the forum finished is never dropped by the app.
    expect(FormPostRepository.fetchTimeout, greaterThan(const Duration(seconds: 90)));
    expect(find.text(context(tester).t.formPost.fetchTimedOut), findsOneWidget);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, isEmpty);

    // Read again once the forum is done: filled. The preview keeps the client's timeout (its html without an image,
    // which needs the image cache).
    forum
      ..fetchTimesOut = false
      ..previews.clear()
      ..previews.add({..._json('preview_ok'), 'html': '<div class="fp-pv">网盘 Cloud：百度网盘</div>'});
    await tester.tap(find.byKey(const ValueKey('form-post-fetch')));
    await _settle(tester);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '[261013] 音乃瀬奏 - アイシカケ');
    await fillRequired(tester);
    await tester.tap(find.byKey(const ValueKey('form-post-preview')));
    await _settle(tester);
    expect(forum.timeouts.keys, containsAll(['formpost:fetch', 'formpost:preview']));
    expect(forum.timeouts['formpost:preview'], isNull);
    await _unpump(tester);
  });

  testWidgets('a product read (2.9.2): what it says of the cover told; its cover kept when nothing is taken', (
    tester,
  ) async {
    forum.fetchAnswer = _json('fetch_v292_cover_attach');
    await pump(tester);
    final tr = context(tester).t.formPost;
    await tester.enterText(_field('标题'), '已經寫好的標題');
    await tester.enterText(find.byKey(const ValueKey('form-post-fetch-url')), 'https://ototoy.jp/_/default/p/1000');
    await tester.tap(find.byKey(const ValueKey('form-post-fetch')));
    await _settle(tester);
    // The title differs: asked, and cancelled: nothing taken.
    expect(find.text(tr.fetchOverwrite), findsOneWidget);
    await tester.tap(find.text(context(tester).t.general.cancel).last);
    await _settle(tester);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '已經寫好的標題');
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, isEmpty);

    // Read again: the cover the forum saved the first time is given back (`cover_aids`), not saved once more.
    await tester.tap(find.byKey(const ValueKey('form-post-fetch')));
    await _settle(tester);
    expect(forum.posts.last.$2['cover_aids'], '2001');
    await tester.tap(find.text(tr.fetchReplace).last);
    await _settle(tester);
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, contains('[attachimg]2001[/attachimg]'));
    final done = tr.fetchDone(what: 'OTOTOY / テストアルバム / テストアーティスト', count: 5);
    expect(find.text(tr.fetchCover(text: done, cover: 'Apple Music 找不到同一张专辑，OTOTOY 封面存成附件')), findsOneWidget);
    await _unpump(tester);
  });

  testWidgets('a product read before 2.9.2: nothing said of a linked cover; a cover saved told as such', (
    tester,
  ) async {
    await pump(tester);
    final tr = context(tester).t.formPost;
    await tester.enterText(
      find.byKey(const ValueKey('form-post-fetch-url')),
      'https://mora.jp/package/43000066/CVRD-836H/',
    );
    await tester.tap(find.byKey(const ValueKey('form-post-fetch')));
    await _settle(tester);
    final done = tr.fetchDone(what: 'mora / アイシカケ / 音乃瀬奏', count: 5);
    expect(find.text(done), findsOneWidget);
    // Its bar gone: the next one waits behind it.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // A cover saved as an attachment, the answer saying nothing of it (a plugin before 1.6.2 or a store's own cover).
    forum.fetchAnswer = {
      ..._json('fetch_ok'),
      'cover': {'mode': 'attach', 'aid': 2002, 'attached': 0, 'bb': '[attachimg]2002[/attachimg]', 'thumb': ''},
    };
    await tester.tap(find.byKey(const ValueKey('form-post-fetch')));
    await _settle(tester);
    expect(find.text(tr.fetchCover(text: done, cover: tr.fetchCoverAttached)), findsOneWidget);
    await _unpump(tester);
  });

  /// The music form with another template, which allows the forum's editor.
  Map<String, dynamic> twoTemplates() {
    final json = _json('form_new_music');
    final first = (json['templates'] as List).single as Map<String, dynamic>;
    return {
      ...json,
      'templates': [
        first,
        {...first, 'id': 2, 'name': '另一个模板', 'allow_editor': 1},
      ],
    };
  }

  testWidgets('a product read going on: nothing sent, no other template; all back once the forum answered', (
    tester,
  ) async {
    forum
      ..form = twoTemplates()
      ..fetchGate = Completer<void>();
    await pump(tester, pollOffered: true);
    final tr = context(tester).t;
    IconButton button(String key) => tester.widget<IconButton>(find.byKey(ValueKey(key)));
    IconButton tooltipped(String tooltip) =>
        tester.widget<IconButton>(find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(IconButton)));
    DropdownButtonFormField<int> picker() =>
        tester.widget<DropdownButtonFormField<int>>(find.byType(DropdownButtonFormField<int>));
    bool kindsEnabled() => tester.widget<PopupMenuButton<ThreadKind>>(find.byType(PopupMenuButton<ThreadKind>)).enabled;
    // The template that allows the forum's editor: its switch in the bar.
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('另一个模板').last);
    await tester.pumpAndSettle();
    expect(button('post-edit-publish').onPressed, isNotNull);
    expect(button('form-post-toggle').onPressed, isNotNull);
    expect(tooltipped(tr.postEditPage.saveAsDraft).onPressed, isNotNull);
    expect(tooltipped(tr.pollCreate.switchToPoll).onPressed, isNotNull);
    expect(kindsEnabled(), isTrue);
    expect(picker().onChanged, isNotNull);

    await tester.enterText(
      find.byKey(const ValueKey('form-post-fetch-url')),
      'https://mora.jp/package/43000066/CVRD-836H/',
    );
    await tester.tap(find.byKey(const ValueKey('form-post-fetch')));
    // The forum still reading (the button turning: not settled).
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(button('post-edit-publish').onPressed, isNull);
    expect(button('form-post-preview').onPressed, isNull);
    expect(button('form-post-toggle').onPressed, isNull);
    expect(tooltipped(tr.postEditPage.saveAsDraft).onPressed, isNull);
    // Leaving for the editor of another kind or the poll editor would drop the answer (and a cover the forum saved).
    expect(tooltipped(tr.pollCreate.switchToPoll).onPressed, isNull);
    expect(kindsEnabled(), isFalse);
    expect(picker().onChanged, isNull);
    expect(forum.posts.map((p) => p.$1.queryParameters['id']), ['formpost:fetch']);

    forum.fetchGate!.complete();
    await _settle(tester);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '[261013] 音乃瀬奏 - アイシカケ');
    expect(button('post-edit-publish').onPressed, isNotNull);
    expect(button('form-post-preview').onPressed, isNotNull);
    expect(button('form-post-toggle').onPressed, isNotNull);
    expect(tooltipped(tr.postEditPage.saveAsDraft).onPressed, isNotNull);
    expect(tooltipped(tr.pollCreate.switchToPoll).onPressed, isNotNull);
    expect(kindsEnabled(), isTrue);
    expect(picker().onChanged, isNotNull);
    await _unpump(tester);
  });

  testWidgets('a product read going on: leaving offers no draft on the forum, its saving refused until the read ends', (
    tester,
  ) async {
    forum.fetchGate = Completer<void>();
    await pump(tester);
    // Written in a field the read leaves alone: nothing asked when its answer comes.
    await tester.enterText(_field('解压密码'), 'synthetic');
    await tester.enterText(
      find.byKey(const ValueKey('form-post-fetch-url')),
      'https://mora.jp/package/43000066/CVRD-836H/',
    );
    await tester.tap(find.byKey(const ValueKey('form-post-fetch')));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    // The button turning while the forum reads: no settling.
    Future<void> leave() async {
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await leave();
    expect(find.byKey(const ValueKey('leave-edit-discard')), findsOneWidget);
    expect(find.byKey(const ValueKey('leave-edit-save-draft')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('leave-edit-keep')));
    await tester.pump(const Duration(milliseconds: 300));

    forum.fetchGate!.complete();
    await _settle(tester);
    await leave();
    expect(find.byKey(const ValueKey('leave-edit-save-draft')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('leave-edit-keep')));
    await _settle(tester);
    expect(forum.posts.map((p) => p.$1.queryParameters['id']), ['formpost:fetch']);
    await _unpump(tester);
  });

  testWidgets('a request of the page going on (a product read, a preview): the draft offered is not restored then', (
    tester,
  ) async {
    forum
      ..fetchGate = Completer<void>()
      ..previewGate = Completer<void>()
      ..previews.first = {..._json('preview_ok'), 'html': _json('preview_errors')['html']};
    getIt.get<LocalDraftStore>().save(
      1001,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        subject: '编辑器的标题',
        body: '编辑器的内文',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
      ),
    );
    await _io(tester);
    await pump(tester);
    TextButton restoreButton() => tester.widget<TextButton>(find.byKey(const ValueKey('draft-offer-restore')));
    expect(restoreButton().onPressed, isNotNull);

    await tester.enterText(
      find.byKey(const ValueKey('form-post-fetch-url')),
      'https://mora.jp/package/43000066/CVRD-836H/',
    );
    await tester.tap(find.byKey(const ValueKey('form-post-fetch')));
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(restoreButton().onPressed, isNull, reason: 'the product read going on');
    forum.fetchGate!.complete();
    await _settle(tester);
    expect(restoreButton().onPressed, isNotNull);

    await fillRequired(tester);
    await tester.tap(find.byKey(const ValueKey('form-post-preview')));
    await tester.pump();
    expect(restoreButton().onPressed, isNull, reason: 'the preview asked');
    forum.previewGate!.complete();
    await _settle(tester);
    await tester.tap(find.text(context(tester).t.general.close));
    await _settle(tester);
    expect(restoreButton().onPressed, isNotNull);
    await _unpump(tester);
  });

  testWidgets('the form changed after its preview was asked, or while the post is confirmed: nothing sent, told so', (
    tester,
  ) async {
    forum.previewGate = Completer<void>();
    await pump(tester, pollOffered: true);
    final tr = context(tester).t.formPost;
    bool kindsEnabled() => tester.widget<PopupMenuButton<ThreadKind>>(find.byType(PopupMenuButton<ThreadKind>)).enabled;
    IconButton toPoll() => tester.widget<IconButton>(
      find.ancestor(of: find.byTooltip(context(tester).t.pollCreate.switchToPoll), matching: find.byType(IconButton)),
    );
    await fillRequired(tester);
    final form = tester.widget<FormPostView>(find.byType(FormPostView)).controller;
    final title = form.template!.field('title')!;

    // Something put into the form while the forum makes its preview (a draft restored, an image uploaded).
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await tester.pump();
    form.setValue(title, 'AP290 測試 改');
    forum.previewGate!.complete();
    await _settle(tester);
    expect(find.text(tr.formChanged), findsOneWidget);
    expect(find.text('確定'), findsNothing, reason: 'not confirmed');
    expect(forum.posts.map((p) => p.$1.queryParameters['id']), ['formpost:preview']);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // While the post is confirmed.
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    expect(find.text('確定'), findsWidgets);
    // The page is not left for another editor meanwhile: what is confirmed is this page's.
    expect(kindsEnabled(), isFalse);
    expect(toPoll().onPressed, isNull);
    form.setValue(title, 'AP290 測試 再改');
    await tester.tap(find.text('確定').last);
    await _settle(tester);
    expect(find.text(tr.formChanged), findsOneWidget);
    expect(kindsEnabled(), isTrue);
    expect(toPoll().onPressed, isNotNull);
    expect(forum.posts.where((p) => p.$1.queryParameters['topicsubmit'] == 'yes'), isEmpty);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Nothing changed: posted, with the form as previewed.
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    await tester.tap(find.text('確定').last);
    await _settle(tester);
    final thread = forum.posts.last;
    expect(thread.$1.queryParameters['topicsubmit'], 'yes');
    expect(thread.$2['fp[title]'], 'AP290 測試 再改');
    expect(forum.posts[forum.posts.length - 2].$2['fp[title]'], 'AP290 測試 再改');
    await _unpump(tester);
  });

  testWidgets("another template chosen: the switch to the forum's editor there as that template allows it", (
    tester,
  ) async {
    forum.form = twoTemplates();
    await pump(tester);
    expect(find.byKey(const ValueKey('form-post-toggle')), findsNothing);
    Future<void> chooseTemplate(String name) async {
      await tester.tap(find.byType(DropdownButtonFormField<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    await chooseTemplate('另一个模板');
    expect(find.byKey(const ValueKey('form-post-toggle')), findsOneWidget);
    await chooseTemplate('資源分享（網盤）');
    expect(find.byKey(const ValueKey('form-post-toggle')), findsNothing);
    await _unpump(tester);
  });

  testWidgets('a template of mine renamed from another field: it stays the template of its own field', (tester) async {
    final items = (_json('tpl_list')['items'] as List).cast<Map<String, dynamic>>();
    forum.userTemplates = {
      ..._json('tpl_list'),
      'items': [
        {...items.first, 'fkey': 'proof'},
        ...items.skip(1),
      ],
    };
    await pump(tester);
    final tr = context(tester).t.formPost.userTemplates;
    await tester.tap(
      find.descendant(of: find.byKey(const ValueKey('form-post-field-1-intro')), matching: find.byTooltip(tr.title)),
    );
    await _settle(tester);
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, items.first['name'] as String),
        matching: find.byType(PopupMenuButton<int>),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr.rename).last);
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '改了名');
    await tester.tap(find.text(context(tester).t.general.ok).last);
    await _settle(tester);
    final (uri, body) = forum.posts.last;
    expect(uri.queryParameters['op'], 'tpl_save');
    expect(body['utid'], '${items.first['id']}');
    expect(body['name'], '改了名');
    expect(body['content'], items.first['content']);
    expect(body['fkey'], 'proof');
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
    (jsonDecode(File('test/data/tsdmapp/post_v16_newthread_types.json').readAsStringSync())
            as Map<String, dynamic>)['types']
        as Map<String, dynamic>;
