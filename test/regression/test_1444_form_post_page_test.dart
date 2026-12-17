/// The editor of a new thread in a forum whose forms plugin binds a template (the music forum of the test forum):
/// the form drawn instead of the title and the post, its conditions followed while the member fills it, the forum's
/// preview asked before the thread is posted with the preview's title and post and the form's fields.
///
/// The image button of the forum's editor as the reply bar's (test_1529): the image in on a line of its own without
/// asking for the keyboard; on a desktop the editor has the focus again once the picker answered, not once the image
/// went up, nor under a page opened on top; the editor and the title not built anew as the image comes in.
///
/// The plugin's answers of test/data/formpost behind a fake forum; nothing leaves the test.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_quill/flutter_quill.dart' show ChangeSource;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_controller.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_view.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/models/poll_create.dart';
import 'package:tsdm_client/features/post/models/special_thread_form.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/post/view/post_edit_page.dart';
import 'package:tsdm_client/features/post/widgets/image_drop_area.dart';
import 'package:tsdm_client/features/post/widgets/image_upload_button.dart';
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

  /// The images uploaded (`mod=swfupload`), each answered with the next attachment ([nextAid]).
  final uploads = <Uri>[];

  /// The attachment the next image upload makes.
  int nextAid = 2001;

  /// When set, an image upload is answered once it completes.
  Completer<void>? uploadGate;

  /// When set, the post of the preview is made of the values of the form sent (`fp[...]`), as the forum makes it: an
  /// attachment shown in a value sent is in the post, the one the thread's attachments are bound by.
  bool previewEchoes = false;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final uri = options.uri;
    final query = uri.queryParameters;
    Object? answer;
    if (options.method != 'GET' && query['mod'] == 'swfupload') {
      // The forum's upload script answers the bare aid; the file sent is not read.
      uploads.add(uri);
      await uploadGate?.future;
      return ResponseBody.fromString('${nextAid++}', 200);
    }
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
        final preview = previews.length > 1 ? previews.removeAt(0) : previews.single;
        answer = previewEchoes
            ? {
                ...preview,
                'message': [
                  for (final MapEntry(:key, :value) in body.entries)
                    if (key.startsWith('fp[')) value,
                ].join('\n'),
              }
            : preview;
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

/// The gallery of the platform: [paths] picked, once [gate] completes when set (a file dialog of the desktop, open
/// until then).
final class _Picker extends FilePicker {
  List<String> paths = const [];

  /// When set, the pick is answered once it completes.
  Completer<void>? gate;

  /// Whether the last pick asked for a dialog of the window (`lockParentWindow`).
  bool? locked;

  /// When set, the pick fails with it (a permission refused, the platform's picker failing).
  Exception? error;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    locked = lockParentWindow;
    await gate?.future;
    if (error case final e?) throw e;
    return FilePickerResult([
      for (final path in paths) PlatformFile(path: path, name: path.split('/').last, size: File(path).lengthSync()),
    ]);
  }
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
    List<String>? sharedImages,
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
            sharedImages: sharedImages,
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

  /// Fill what the music form and its tags require (the intro left as it is without [intro]).
  Future<void> fillRequired(WidgetTester tester, {bool intro = true}) async {
    await tester.enterText(_field('标题'), 'AP290 測試');
    await choose(tester, '网盘', '百度网盘');
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    if (intro) await tester.enterText(_field('介绍'), '介紹');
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

    // Nothing filled: the app's own checks, nothing sent. What to put right is listed over the form, closed (a tap
    // beside it) to go on.
    final titleRequired = context(tester).t.formPost.required(label: '标题');
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    expect(forum.posts, isEmpty);
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.text(titleRequired)), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text(titleRequired), findsOneWidget, reason: 'on its field');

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

    // The forum's preview refuses: its errors listed and on their fields, nothing posted.
    const linkError = '「网盘链接」必须是 http:// 或 https:// 开头的网址';
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    expect(forum.posts, hasLength(1));
    expect(forum.posts.single.$1.queryParameters['id'], 'formpost:preview');
    expect(find.descendant(of: find.byType(BottomSheet), matching: find.text(linkError)), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text(linkError), findsOneWidget);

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

  testWidgets('a draft of a template the forum no longer offers, written in an editor without the form, its post the '
      'summary its values make here: the title alone into the form', (tester) async {
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        subject: '编辑器标题',
        // The summary of the other template, the same as the summary of the template here is.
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
    // The values hold the post: what was written besides alone goes in.
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '编辑器标题');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    await _io(tester);
    expect((await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup), isEmpty);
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

  testWidgets('the form carried of a template the forum no longer offers, written in the editor of another kind, its '
      'post the summary its values make here: the title alone into the form', (tester) async {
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
    // The values hold the post: what was written besides alone goes in.
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '懸賞頁的標題');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    await _io(tester);
    expect((await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup), isEmpty);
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

  testWidgets('the form carried with a title where the forum gives the tags alone: the title and the post in the '
      "forum's editor, nothing kept aside, nothing told", (tester) async {
    forum.form = tagsOnly();
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: 'Alice 的標題',
        body: '标题：带回来的',
        formPost: {
          'tpl': 1,
          'values': {'title': '带回来的'},
        },
      ),
    );
    // No form to write in: the title is not one beside it.
    final title = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題');
    expect(tester.widget<TextField>(title).controller!.text, 'Alice 的標題');
    expect(editor(tester).toForumBBCode(), '标题：带回来的');
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    await _io(tester);
    expect((await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup), isEmpty);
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

  /// A picture of the gallery ([_Picker]) to upload, its answer held until [_Forum.uploadGate] completes; the files
  /// written for the upload go into a directory of the test.
  String picture() {
    final tmp = Directory.systemTemp.createTempSync('tsdm_form_upload_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(channel, (call) async => '${tmp.path}/tmp');
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final image = File('${tmp.path}/shot.png')..writeAsBytesSync(img.encodePng(img.Image(width: 2, height: 2)));
    FilePicker.platform = _Picker()..paths = [image.path];
    forum.uploadGate = Completer<void>();
    return image.path;
  }

  /// Real time for the files, the isolates and the forum until [done]. The bar of an upload moves meanwhile: no
  /// pumpAndSettle.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 50 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The image button of the multi-line field [key] of the music template.
  Finder imageButton(String key) =>
      find.descendant(of: find.byKey(ValueKey('form-post-field-1-$key')), matching: find.byType(ImageUploadButton));

  /// Pick the picture from [source] (the gallery, [_Picker]; the clipboard) with the image button of [key]; through the
  /// image editor when [edit] (the button long pressed), else until the forum is asked when told to [wait].
  Future<void> pickWith(
    WidgetTester tester,
    String key, {
    bool edit = false,
    bool wait = true,
    ImageUploadSource source = ImageUploadSource.gallery,
  }) async {
    await tester.ensureVisible(imageButton(key));
    await tester.pumpAndSettle();
    if (edit) {
      await tester.longPress(imageButton(key));
    } else {
      await tester.tap(imageButton(key));
    }
    await tester.pumpAndSettle();
    final tr = context(tester).t.imageUpload;
    await tester.tap(
      find.text(switch (source) {
        ImageUploadSource.gallery => tr.gallery,
        ImageUploadSource.camera => tr.camera,
        ImageUploadSource.clipboard => tr.clipboard,
      }).last,
    );
    // The choice runs once the menu took the tap: the page waits from the frame after it.
    await tester.pump();
    await tester.pump();
    if (!edit && wait) await until(tester, () => forum.uploads.isNotEmpty);
  }

  /// The upload answered, the page once the image is in.
  Future<void> uploaded(WidgetTester tester) async {
    forum.uploadGate!.complete();
    await until(tester, () => find.byType(LinearProgressIndicator).evaluate().isEmpty);
    await _settle(tester);
  }

  String textOf(WidgetTester tester, String label) => tester.widget<TextField>(_field(label)).controller!.text;

  testWidgets('an image going up into the proof, the intro tapped meanwhile: the image in the proof, not the intro', (
    tester,
  ) async {
    picture();
    await pump(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.enterText(_field('介绍'), '介紹');
    await tester.enterText(_field('标题'), '標題');
    await tester.pumpAndSettle();
    await pickWith(tester, 'proof');
    expect(forum.uploads, hasLength(1));
    // Written on in the intro while the image goes up.
    await tester.tap(_field('介绍'));
    await tester.pump();
    await uploaded(tester);
    expect(textOf(tester, '介绍'), '介紹');
    expect(textOf(tester, '自购证明'), '[attachimg]2001[/attachimg]\n');
    await _unpump(tester);
  });

  testWidgets('an image going up into the proof, the proof hidden meanwhile: kept in the proof, not sent, not bound', (
    tester,
  ) async {
    picture();
    forum.previewEchoes = true;
    await pump(tester);
    await fillRequired(tester);
    await pickWith(tester, 'proof');
    // Not bought after all: the proof goes, and its block of the post with it.
    await tester.tap(find.widgetWithText(ChoiceChip, '否'));
    await tester.pump();
    expect(_field('自购证明'), findsNothing);
    await uploaded(tester);
    expect(textOf(tester, '介绍'), '介紹');
    // Bought: the proof back with its image.
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.pumpAndSettle();
    expect(textOf(tester, '自购证明'), '[attachimg]2001[/attachimg]\n');
    await tester.tap(find.widgetWithText(ChoiceChip, '否'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    await tester.tap(find.text('確定').last);
    await _settle(tester);
    final body = forum.posts.last.$2;
    expect(body['fp_submit'], '1');
    expect(body['fp[intro]'], '介紹');
    expect(body.containsKey('fp[proof]'), isFalse);
    expect(body['message'], isNot(contains('2001')));
    expect(body.keys.where((k) => k.startsWith('attachnew')), isEmpty);
    await _unpump(tester);
  });

  testWidgets('an image through the image editor into the proof, the intro written in before: the image in the proof', (
    tester,
  ) async {
    picture();
    await pump(tester);
    final skip = find.text(context(tester).t.imageUpload.edit.skip);
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    // Written in last: the intro has the focus again once the editor's page is gone.
    await tester.enterText(_field('介绍'), '介紹');
    await tester.pumpAndSettle();
    await pickWith(tester, 'proof', edit: true);
    await until(tester, () => skip.evaluate().isNotEmpty);
    await tester.tap(skip);
    await until(tester, () => forum.uploads.isNotEmpty);
    expect(forum.uploads, hasLength(1));
    await uploaded(tester);
    expect(textOf(tester, '介绍'), '介紹');
    expect(textOf(tester, '自购证明'), '[attachimg]2001[/attachimg]\n');
    await _unpump(tester);
  });

  testWidgets('an image shared into the form: into the multi-line field worked in last when it is there', (
    tester,
  ) async {
    final path = picture();
    await pump(tester, sharedImages: [path], settle: false);
    await until(tester, () => forum.uploads.isNotEmpty);
    expect(forum.uploads, hasLength(1));
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.pump();
    await tester.tap(_field('自购证明'));
    await tester.pump();
    await uploaded(tester);
    expect(textOf(tester, '自购证明'), '[attachimg]2001[/attachimg]\n');
    expect(textOf(tester, '介绍'), isEmpty);
    await _unpump(tester);
  });

  testWidgets('an image going up: no other template meanwhile, not even one asked for before it began', (tester) async {
    picture();
    forum.form = twoTemplates();
    await pump(tester);
    DropdownButtonFormField<int> picker() =>
        tester.widget<DropdownButtonFormField<int>>(find.byType(DropdownButtonFormField<int>));
    await tester.enterText(_field('标题'), '写了');
    await tester.pumpAndSettle();
    // Another template asked for: the question of its values still open when an image begins going up.
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('另一个模板').last);
    await tester.pumpAndSettle();
    tester.widget<FormPostView>(find.byType(FormPostView)).onPickImages!(
      'intro',
      ImageUploadSource.gallery,
      edit: false,
    );
    await until(tester, () => forum.uploads.isNotEmpty);
    expect(tester.widget<FormPostView>(find.byType(FormPostView)).uploading, isTrue);
    await tester.tap(find.text(context(tester).t.general.ok).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(picker().initialValue, 1);
    expect(picker().onChanged, isNull);
    expect(textOf(tester, '标题'), '写了');

    await uploaded(tester);
    expect(textOf(tester, '介绍'), '[attachimg]2001[/attachimg]\n');
    expect(picker().onChanged, isNotNull);
    expect(find.text('另一个模板'), findsNothing);
    await _unpump(tester);
  });

  /// The music form with another template ([twoTemplates]), both allowing the forum's editor; the proof of the other
  /// one a part everyone sees, under the same key.
  Map<String, dynamic> editorTemplates() {
    final json = twoTemplates();
    final [first, second] = (json['templates'] as List).cast<Map<String, dynamic>>();
    return {
      ...json,
      'templates': [
        {...first, 'allow_editor': 1},
        {
          ...second,
          'fields': [
            for (final f in (second['fields'] as List).cast<Map<String, dynamic>>())
              if (f['key'] == 'proof') {...f, 'label': '心得', 'showif': ''} else f,
          ],
        },
      ],
    };
  }

  /// The form of the page.
  FormPostController formOf(WidgetTester tester) => tester.widget<FormPostView>(find.byType(FormPostView)).controller;

  testWidgets("the gallery asked for from a field's button, its dialog open: the dialog the window's, the page waiting "
      'as for an upload; the image in that field once picked', (tester) async {
    picture();
    final picker = (FilePicker.platform as _Picker)..gate = Completer<void>();
    forum.form = editorTemplates();
    await pump(tester);
    IconButton button(String key) => tester.widget<IconButton>(find.byKey(ValueKey(key)));
    DropdownButtonFormField<int> templates() =>
        tester.widget<DropdownButtonFormField<int>>(find.byType(DropdownButtonFormField<int>));
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.enterText(_field('介绍'), '介紹');
    await tester.pumpAndSettle();
    expect(button('form-post-toggle').onPressed, isNotNull);
    await pickWith(tester, 'proof', wait: false);
    // A dialog of the window on Windows and Linux (a sheet of it on macOS): the page takes nothing meanwhile.
    expect(picker.locked, isTrue);
    // Where the window still takes input, nothing that leaves the image no place where it was asked for, or sends the
    // post without it.
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(button('form-post-toggle').onPressed, isNull);
    expect(button('form-post-preview').onPressed, isNull);
    expect(button('post-edit-publish').onPressed, isNull);
    expect(templates().onChanged, isNull);
    expect(forum.uploads, isEmpty);

    picker.gate!.complete();
    await until(tester, () => forum.uploads.isNotEmpty);
    await uploaded(tester);
    expect(textOf(tester, '自购证明'), '[attachimg]2001[/attachimg]\n');
    expect(textOf(tester, '介绍'), '介紹');
    expect(button('form-post-toggle').onPressed, isNotNull);
    expect(templates().onChanged, isNotNull);
    await _unpump(tester);
  });

  testWidgets("the gallery's dialog closed without a file: the page as before, nothing uploaded", (tester) async {
    picture();
    final picker = (FilePicker.platform as _Picker)
      ..paths = const []
      ..gate = Completer<void>();
    forum.form = editorTemplates();
    await pump(tester);
    await pickWith(tester, 'intro', wait: false);
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('form-post-toggle'))).onPressed, isNull);
    picker.gate!.complete();
    await until(tester, () => find.byType(LinearProgressIndicator).evaluate().isEmpty);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('form-post-toggle'))).onPressed, isNotNull);
    expect(forum.uploads, isEmpty);
    expect(textOf(tester, '介绍'), isEmpty);
    await _unpump(tester);
  });

  testWidgets("the gallery failing (its permission refused) when asked for from a field's button: the page as before, "
      'nothing uploaded', (tester) async {
    picture();
    (FilePicker.platform as _Picker).error = PlatformException(code: 'read_external_storage_denied');
    forum.form = editorTemplates();
    await pump(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.pumpAndSettle();
    await pickWith(tester, 'proof', wait: false);
    await tester.pump();
    // The pick over, nothing waits for it any more.
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.widget<DropdownButtonFormField<int>>(find.byType(DropdownButtonFormField<int>)).onChanged, isNotNull);
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('post-edit-publish'))).onPressed, isNotNull);
    expect(forum.uploads, isEmpty);
    expect(textOf(tester, '自购证明'), isEmpty);
    // Told, not a button that seems to do nothing.
    await tester.pumpAndSettle();
    expect(find.text(context(tester).t.imageUpload.pickFailed), findsOneWidget);
    await _unpump(tester);
  });

  testWidgets('the camera refused to the app: the member is told to allow it, nothing uploaded', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/image_picker');
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'camera_access_denied', message: 'The user did not allow it'),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    picture();
    forum.form = editorTemplates();
    await pump(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.pumpAndSettle();
    // Offered on a phone alone: the button's choice as it calls the page.
    tester.widget<FormPostView>(find.byType(FormPostView)).onPickImages!(
      'proof',
      ImageUploadSource.camera,
      edit: false,
    );
    await tester.pumpAndSettle();
    expect(find.text(context(tester).t.imageUpload.cameraDenied), findsOneWidget);
    expect(find.text(context(tester).t.imageUpload.pickFailed), findsNothing);
    expect(forum.uploads, isEmpty);
    await _unpump(tester);
  });

  // What the page no longer lets happen while the dialog is open, done to the form all the same: the image asked for
  // from a field goes into that field of the template it was asked in, or nowhere, told.
  testWidgets("the forum's editor chosen while the gallery's dialog is open: the image in the field asked from, back "
      "with the form, not in the forum's editor", (tester) async {
    picture();
    final picker = (FilePicker.platform as _Picker)..gate = Completer<void>();
    forum.form = editorTemplates();
    await pump(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.pumpAndSettle();
    await pickWith(tester, 'proof', wait: false);
    final form = formOf(tester)..bypass = true;
    // The bar of the dialog moves meanwhile: no pumpAndSettle.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(FormPostView), findsNothing);
    picker.gate!.complete();
    await until(tester, () => forum.uploads.isNotEmpty);
    await uploaded(tester);
    expect(editor(tester).toForumBBCode(), '');
    expect(find.text(context(tester).t.formPost.noImageField), findsNothing);
    form.bypass = false;
    await tester.pumpAndSettle();
    expect(textOf(tester, '自购证明'), '[attachimg]2001[/attachimg]\n');
    expect(textOf(tester, '介绍'), isEmpty);
    await _unpump(tester);
  });

  testWidgets("another template chosen while the gallery's dialog is open: the image in none of its fields, not even "
      'one of the same key, told', (tester) async {
    picture();
    final picker = (FilePicker.platform as _Picker)..gate = Completer<void>();
    forum.form = editorTemplates();
    await pump(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.pumpAndSettle();
    await pickWith(tester, 'proof', wait: false);
    final form = formOf(tester)..selectTemplate(2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(_field('心得'), findsOneWidget);
    picker.gate!.complete();
    await until(tester, () => forum.uploads.isNotEmpty);
    await uploaded(tester);
    expect(form.template?.id, 2);
    expect(find.text(context(tester).t.formPost.noImageField), findsOneWidget);
    expect(textOf(tester, '心得'), isEmpty);
    expect(textOf(tester, '介绍'), isEmpty);
    await _unpump(tester);
  });

  for (final (what, source, copiedFile) in [
    ('of the camera', ImageUploadSource.camera, false),
    ('copied', ImageUploadSource.clipboard, false),
    ('copied as a file', ImageUploadSource.clipboard, true),
  ]) {
    testWidgets('an image $what going up into the proof, the intro tapped meanwhile: the image in the proof, not the '
        'intro', (tester) async {
      final path = picture();
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      switch (source) {
        case ImageUploadSource.camera:
          // The photo is a copy the picker wrote for the app, deleted once it went up.
          final photo = File(path).copySync('${File(path).parent.path}/photo.png').path;
          const channel = MethodChannel('plugins.flutter.io/image_picker');
          messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'pickImage' ? photo : null);
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        case ImageUploadSource.clipboard:
          // The file copied in the file manager (a desktop's), else the picture copied.
          final bytes = File(path).readAsBytesSync();
          const channel = MethodChannel('pasteboard');
          messenger.setMockMethodCallHandler(
            channel,
            (call) async => switch (call.method) {
              'files' => copiedFile ? [path] : const <String>[],
              'image' => copiedFile ? null : bytes,
              _ => null,
            },
          );
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        case ImageUploadSource.gallery:
          break;
      }
      await pump(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, '是'));
      await tester.enterText(_field('介绍'), '介紹');
      // The title written last: the tap into the intro below makes it the field worked in last again.
      await tester.enterText(_field('标题'), '標題');
      await tester.pumpAndSettle();
      if (source == ImageUploadSource.camera) {
        // Offered on a phone alone: the button's choice as it calls the page.
        tester.widget<FormPostView>(find.byType(FormPostView)).onPickImages!('proof', source, edit: false);
        await until(tester, () => forum.uploads.isNotEmpty);
      } else {
        await pickWith(tester, 'proof', source: source);
      }
      expect(forum.uploads, hasLength(1));
      await tester.tap(_field('介绍'));
      await tester.pump();
      await uploaded(tester);
      expect(textOf(tester, '介绍'), '介紹');
      expect(textOf(tester, '自购证明'), '[attachimg]2001[/attachimg]\n');
      await _unpump(tester);
    });
  }

  /// The drafts kept aside of the member (a copy that could not be put into the form).
  Future<List<LocalDraft>> backups(WidgetTester tester) async {
    await _io(tester);
    return [...(await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup)];
  }

  /// The snack bar shown gone after its time, the next one queued behind it shown.
  Future<void> nextSnackBar(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  /// The messages of the snack bars shown from now on, in turn, each gone after its time.
  Future<List<String>> notices(WidgetTester tester) async {
    final shown = <String>[];
    for (var i = 0; i < 6 && find.byType(SnackBar).evaluate().isNotEmpty; i++) {
      shown.add((tester.widget<SnackBar>(find.byType(SnackBar)).content as Text).data!);
      await nextSnackBar(tester);
    }
    return shown;
  }

  /// The music form where the member's group may sell (the drive section of a thread with a price is for buyers
  /// alone), its intro not required (a thread sent with nothing in it); its template as [change] makes it.
  Map<String, dynamic> sellingForm([Map<String, dynamic> Function(Map<String, dynamic> template)? change]) {
    final json = _json('form_new_music');
    final first = (json['templates'] as List).single as Map<String, dynamic>;
    final template = {
      ...first,
      'fields': [
        for (final f in (first['fields'] as List).cast<Map<String, dynamic>>())
          if (f['key'] == 'intro') {...f, 'required': 0} else f,
      ],
    };
    return {
      ...json,
      'price': {...json['price'] as Map<String, dynamic>, 'max': 100},
      'templates': [if (change == null) template else change(template)],
    };
  }

  const shareText = '链接：https://pan.example.com/s/1FakeLink\n提取码：abcd';

  testWidgets('a share of a drive shared into the form: into the link of the drive as one line, not the intro', (
    tester,
  ) async {
    forum.form = sellingForm();
    await pump(
      tester,
      transfer: const ThreadModeTransfer(uid: 1001, fid: '11', subject: '', body: shareText),
    );
    expect(textOf(tester, '网盘链接'), '链接：https://pan.example.com/s/1FakeLink 提取码：abcd');
    expect(textOf(tester, '介绍'), isEmpty);
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    // The rest of what the form requires, the intro left empty.
    await tester.enterText(_field('标题'), 'AP290 測試');
    await choose(tester, '网盘', '其他');
    await tester.tap(find.widgetWithText(ChoiceChip, '否'));
    await tester.enterText(_field('书名'), '书');
    await tester.enterText(_field('小说作者'), '作者');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    await tester.tap(find.text('確定').last);
    await _settle(tester);
    final body = forum.posts.last.$2;
    expect(body['fp_submit'], '1');
    expect(body['fp[intro]'], '');
    // Sent as written: the forum reads the address and the code out of it (`share_normalize()`), into the code field
    // sent empty.
    expect(body['fp[link]'], '链接：https://pan.example.com/s/1FakeLink 提取码：abcd');
    expect(body['fp[code]'], '');
    await _unpump(tester);
  });

  testWidgets('a share of a drive into the form of an answer without share: into the link its key pairs', (
    tester,
  ) async {
    forum.form = sellingForm((t) => Map.of(t)..remove('share'));
    await pump(
      tester,
      transfer: const ThreadModeTransfer(uid: 1001, fid: '11', subject: '', body: shareText),
    );
    expect(textOf(tester, '网盘链接'), '链接：https://pan.example.com/s/1FakeLink 提取码：abcd');
    expect(textOf(tester, '介绍'), isEmpty);
    await _unpump(tester);
  });

  testWidgets('a text without a link shared into the form: into the intro as ever', (tester) async {
    forum.form = sellingForm();
    await pump(
      tester,
      transfer: const ThreadModeTransfer(uid: 1001, fid: '11', subject: '', body: '沒有連結的分享\n第二行'),
    );
    expect(textOf(tester, '介绍'), '沒有連結的分享\n第二行');
    expect(textOf(tester, '网盘链接'), isEmpty);
    await _unpump(tester);
  });

  testWidgets('a share of a drive in four lines shared into the form: into the link of the drive as one line', (
    tester,
  ) async {
    forum.form = sellingForm();
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: '',
        body: '链接：\nhttps://pan.example.com/s/1FakeLink\n提取码：\nabcd',
      ),
    );
    expect(textOf(tester, '网盘链接'), '链接： https://pan.example.com/s/1FakeLink 提取码： abcd');
    expect(textOf(tester, '介绍'), isEmpty);
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    await _unpump(tester);
  });

  for (final (what, subject, body, change)
      in <(String, String, String, Map<String, dynamic> Function(Map<String, dynamic>)?)>[
        ('a title with it', 'Alice 的分享', shareText, null),
        // Words the forum drops from a link as well: the title alone keeps it out.
        ('a title naming the link alone', '网盘链接', shareText, null),
        ('an address in the title alone', '分享 https://pan.example.com/s/1FakeLink', '介紹文字', null),
        ('more than four lines', '', '网盘：\n链接：\nhttps://pan.example.com/s/1FakeLink\n提取码：\nabcd', null),
        ('no link of a drive in the template', '', shareText, (t) => {...t, 'share': <Object>[]}),
        // What the forum drops when it reads the link: it keeps the address and the code alone.
        ('the password of an archive after the code', '', '$shareText\n解压密码：xyz', null),
        ('a note after the code', '', '$shareText\n备注：内含 flac 与 cue', null),
        ('a second address', '', '$shareText\n第二卷另见 https://pan.example.com/s/2Other', null),
        // Links the forum does not read as the link of a drive: the link all the same.
        ('an address without its scheme', '', '链接：pan.example.com/s/1FakeLink\n提取码：abcd', null),
        ('an address with ideographic full stops', '', '链接：pan。example。com/s/1FakeLink\n提取码：abcd', null),
        ('an address with a full-width colon', '', '链接：https：//pan.example.com/s/1FakeLink\n提取码：abcd', null),
        ('a [url] without a scheme', '', '[url=pan.example.com/s/1FakeLink]网盘[/url] 提取码：abcd', null),
        ('a magnet link', '', 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567', null),
        ('an ed2k link', '', 'ed2k://|file|a.flac|1|0123456789ABCDEF0123456789ABCDEF|/', null),
        ('a thunder link', '', 'thunder://QUFodHRwOi8vZXhhbXBsZS5jb20vYS5mbGFjWlo=', null),
      ]) {
    testWidgets('a text with a link shared into the form, $what: kept aside in the local drafts, not in the intro', (
      tester,
    ) async {
      forum.form = sellingForm(change);
      await pump(
        tester,
        transfer: ThreadModeTransfer(uid: 1001, fid: '11', subject: subject, body: body),
      );
      expect(find.text(context(tester).t.formPost.draftNotPlaced), findsOneWidget);
      expect(textOf(tester, '介绍'), isEmpty);
      expect(textOf(tester, '网盘链接'), isEmpty);
      await _io(tester);
      final aside = (await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup).single;
      expect((aside.subject, aside.body), (subject, body));
      await _unpump(tester);
    });
  }

  testWidgets('a text with a link shared into the form, the link of the drive hidden: kept aside, not in the intro', (
    tester,
  ) async {
    // The link shown once a drive is chosen: a value put into it now would not be sent.
    forum.form = sellingForm(
      (t) => {
        ...t,
        'fields': [
          for (final f in (t['fields'] as List).cast<Map<String, dynamic>>())
            if (f['key'] == 'link') {...f, 'showif': 'drive'} else f,
        ],
      },
    );
    await pump(
      tester,
      transfer: const ThreadModeTransfer(uid: 1001, fid: '11', subject: '', body: shareText),
    );
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsOneWidget);
    expect(textOf(tester, '介绍'), isEmpty);
    expect(_field('网盘链接'), findsNothing);
    await choose(tester, '网盘', '其他');
    expect(textOf(tester, '网盘链接'), isEmpty);
    await _io(tester);
    final aside = (await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup).single;
    expect((aside.subject, aside.body), ('', shareText));
    await _unpump(tester);
  });

  testWidgets('a text with a link and its code shared into the form, the code of the drive hidden: kept aside, not in '
      'the link nor the intro', (tester) async {
    // The code shown once a drive is chosen: the forum would drop the code read out of the link, its field not sent.
    forum.form = sellingForm(
      (t) => {
        ...t,
        'fields': [
          for (final f in (t['fields'] as List).cast<Map<String, dynamic>>())
            if (f['key'] == 'code') {...f, 'showif': 'drive'} else f,
        ],
      },
    );
    await pump(
      tester,
      transfer: const ThreadModeTransfer(uid: 1001, fid: '11', subject: '', body: shareText),
    );
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsOneWidget);
    expect(_field('提取码'), findsNothing);
    expect(textOf(tester, '网盘链接'), isEmpty);
    expect(textOf(tester, '介绍'), isEmpty);
    await _io(tester);
    final aside = (await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup).single;
    expect((aside.subject, aside.body), ('', shareText));
    await _unpump(tester);
  });

  testWidgets('a draft written in the editor holding a link: into the link of the drive, not the intro', (
    tester,
  ) async {
    forum.form = sellingForm();
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        subject: '',
        body: shareText,
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
      ),
    );
    expect(textOf(tester, '网盘链接'), '链接：https://pan.example.com/s/1FakeLink 提取码：abcd');
    expect(textOf(tester, '介绍'), isEmpty);
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    await _unpump(tester);
  });

  // The link taken already; its code taken, the one in the text would be dropped by the forum. The share text written
  // in the editor after the summary of those values (the editor's post when switched to): it alone is to be placed.
  for (final (what, values, summary) in [
    (
      'the link of the drive filled',
      {'link': 'https://pan.example.com/s/1Before'},
      '网盘链接：https://pan.example.com/s/1Before',
    ),
    ('the code of the drive filled', {'code': 'efgh'}, '提取码：efgh'),
  ]) {
    testWidgets('a draft written in the editor holding a link, $what: kept aside, not in the intro', (tester) async {
      forum.form = sellingForm();
      final body = '$summary\n$shareText';
      await restore(
        tester,
        LocalDraft(
          key: LocalDraftKey.newThread('11'),
          subject: '',
          body: body,
          updatedAt: DateTime(2026, 12, 8),
          threadKind: 'normal',
          formPost: {'tpl': 1, 'values': values, 'bypass': true},
        ),
      );
      expect(
        [textOf(tester, '网盘链接'), textOf(tester, '提取码'), textOf(tester, '介绍')],
        [values['link'] ?? '', values['code'] ?? '', ''],
      );
      expect(find.text(context(tester).t.formPost.draftNotPlaced), findsOneWidget);
      final aside = await backups(tester);
      expect([for (final e in aside) (e.subject, e.body)], [('', body)]);
      await _unpump(tester);
    });
  }

  testWidgets("a text with a link shared where the template allows the forum's editor: in the editor", (tester) async {
    forum.form = sellingForm((t) => {...t, 'allow_editor': 1});
    await pump(
      tester,
      transfer: const ThreadModeTransfer(uid: 1001, fid: '11', subject: '', body: shareText),
    );
    expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
    expect(editor(tester).toForumBBCode(), shareText);
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    await _unpump(tester);
  });

  /// A form of the music template written in the form (no `bypass`): the values of another device kept with a copy
  /// written in the forum's editor there.
  const olderForm = {
    'tpl': 1,
    'values': {'title': '舊的標題', 'intro': '舊的介紹'},
  };

  // The title of the forum's editor left empty there: its post alone, other than the summary of the values. A title
  // written there alone: the post the summary of these values.
  for (final (what, subject, body) in [
    ('a title and a post', 'Alice 的新標題', 'new text'),
    ('a post', '', 'new text'),
    ('a title', 'Alice 的新標題', '标题：舊的標題\n介绍：\n舊的介紹'),
  ]) {
    testWidgets('a draft of the form with $what written beside it: its values back, what was written kept aside, told '
        'so', (tester) async {
      await restore(
        tester,
        LocalDraft(
          key: LocalDraftKey.newThread('11'),
          subject: subject,
          body: body,
          updatedAt: DateTime(2026, 12, 8),
          threadKind: 'normal',
          formPost: olderForm,
        ),
      );
      expect(textOf(tester, '标题'), '舊的標題');
      expect(textOf(tester, '介绍'), '舊的介紹');
      expect(find.text(context(tester).t.formPost.draftNotPlaced), findsOneWidget);
      await _io(tester);
      final aside = (await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup).single;
      expect(aside.key.value, startsWith('thread:11~'));
      expect((aside.subject, aside.body), (subject, body));
      await _unpump(tester);
    });
  }

  testWidgets('the form carried with a title and a post written beside it: its values back, the title and the post '
      'kept aside, told so', (tester) async {
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: 'Alice 的新標題',
        body: 'new text',
        restoredDraft: true,
        formPost: olderForm,
      ),
    );
    expect(textOf(tester, '标题'), '舊的標題');
    expect(textOf(tester, '介绍'), '舊的介紹');
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsOneWidget);
    await _io(tester);
    final aside = (await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup).single;
    expect((aside.subject, aside.body), ('Alice 的新標題', 'new text'));
    await _unpump(tester);
  });

  /// The draft the form keeps once [title] and [intro] are written in it, the page left.
  Future<LocalDraft> formDraft(WidgetTester tester, String title, String intro) async {
    await pump(tester);
    await tester.enterText(_field('标题'), title);
    await tester.enterText(_field('介绍'), intro);
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    await tester.pumpWidget(const SizedBox());
    await _io(tester);
    await tester.pump(const Duration(seconds: 3));
    return (await getIt.get<LocalDraftStore>().list(1001)).single;
  }

  testWidgets('a draft of the form as the form keeps it: back with nothing kept aside, nothing told', (tester) async {
    final kept = await formDraft(tester, '表單標題', '表單介紹');
    expect(kept.subject, isNull);
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
    await _settle(tester);
    expect(textOf(tester, '标题'), '表單標題');
    expect(textOf(tester, '介绍'), '表單介紹');
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    await _io(tester);
    expect((await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup), isEmpty);
    await _unpump(tester);
  });

  testWidgets('a draft of the form, a line written after its summary: its values back, the draft kept aside', (
    tester,
  ) async {
    final kept = await formDraft(tester, '表單標題', '表單介紹');
    // Written on in the forum's editor, which keeps a title (empty here) with every draft: the form keeps none.
    final draft = LocalDraft(
      key: kept.key,
      subject: '',
      body: '${kept.body}\n加的一行',
      updatedAt: kept.updatedAt.add(const Duration(minutes: 1)),
      threadKind: kept.threadKind,
      formPost: kept.formPost,
    );
    await restore(tester, draft);
    expect(textOf(tester, '标题'), '表單標題');
    expect(textOf(tester, '介绍'), '表單介紹');
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsOneWidget);
    await _io(tester);
    final aside = (await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup).single;
    expect((aside.subject, aside.body), ('', draft.body));
    expect(aside.body, endsWith('\n加的一行'));
    await _unpump(tester);
  });

  /// The values of the music form a draft of the form keeps, and its summary as the app in Chinese makes it.
  const formValues = {'title': '表單標題', 'intro': '表單介紹'};
  const formSummary = '标题：表單標題\n介绍：\n表單介紹';

  // The summary of a draft written in the form, made then: not the one the form makes of its values now.
  for (final (what, body, change) in <(String, String, Map<String, dynamic> Function(Map<String, dynamic>)?)>[
    (
      'a label of its template renamed since',
      formSummary,
      (t) => {
        ...t,
        'fields': [
          for (final f in (t['fields'] as List).cast<Map<String, dynamic>>())
            if (f['key'] == 'intro') {...f, 'label': '简介'} else f,
        ],
      },
    ),
    (
      'a default given to a field since',
      formSummary,
      (t) => {
        ...t,
        'fields': [
          for (final f in (t['fields'] as List).cast<Map<String, dynamic>>())
            if (f['key'] == 'unzip') {...f, 'default': 'tsdm'} else f,
        ],
      },
    ),
    ('made with the app in English', 'Title: 表單標題\nIntro: \n表單介紹', null),
  ]) {
    testWidgets('a draft of the form, $what: its values back, nothing kept aside, nothing told', (tester) async {
      forum.form = sellingForm(change);
      await restore(
        tester,
        LocalDraft(
          key: LocalDraftKey.newThread('11'),
          body: body,
          updatedAt: DateTime(2026, 12, 8),
          threadKind: 'normal',
          formPost: const {'tpl': 1, 'values': formValues},
        ),
      );
      final form = formOf(tester);
      expect(
        [
          for (final key in ['title', 'intro']) form.valueOf(form.template!.field(key)!),
        ],
        ['表單標題', '表單介紹'],
      );
      expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
      expect(await backups(tester), isEmpty);
      await _unpump(tester);
    });
  }

  testWidgets('the form carried with the summary the app makes in English: its values back, nothing kept aside, '
      'nothing told', (tester) async {
    // A draft of another device, restored in the editor of another kind.
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: '',
        body: 'Title: 表單標題\nIntro: \n表單介紹',
        restoredDraft: true,
        formPost: {'tpl': 1, 'values': formValues},
      ),
    );
    expect(textOf(tester, '标题'), '表單標題');
    expect(textOf(tester, '介绍'), '表單介紹');
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    expect(await backups(tester), isEmpty);
    await _unpump(tester);
  });

  testWidgets('the form carried with the summary the app makes in Chinese, the app in English: its values back, '
      'nothing kept aside, nothing told', (tester) async {
    await LocaleSettings.setLocale(AppLocale.en);
    addTearDown(() => LocaleSettings.setLocale(AppLocale.zhTw));
    await pump(
      tester,
      transfer: const ThreadModeTransfer(
        uid: 1001,
        fid: '11',
        subject: '',
        body: formSummary,
        restoredDraft: true,
        formPost: {'tpl': 1, 'values': formValues},
      ),
    );
    // Labelled as the editor's title is: read from the form.
    final form = formOf(tester);
    expect(
      [
        for (final key in ['title', 'intro']) form.valueOf(form.template!.field(key)!),
      ],
      ['表單標題', '表單介紹'],
    );
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    expect(await backups(tester), isEmpty);
    await _unpump(tester);
  });

  testWidgets('a draft written in the editor after the summary the app makes in English, where the form is required: '
      'what was added alone goes into the form', (tester) async {
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        subject: '',
        body: 'Title: 表單標題\nIntro: \n表單介紹\n加的一行',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {'tpl': 1, 'values': formValues, 'bypass': true},
      ),
    );
    expect(textOf(tester, '标题'), '表單標題');
    expect(textOf(tester, '介绍'), '表單介紹\n加的一行');
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    expect(await backups(tester), isEmpty);
    await _unpump(tester);
  });

  // What is new in a summary changed there cannot be told, and it holds the values of the parts only moderators or
  // buyers see: none of it goes into the free intro.
  testWidgets('a draft written in the editor, the summary of its form changed there, where the form is required: its '
      'values back, the draft kept aside, none of it in the form', (tester) async {
    final draft = LocalDraft(
      key: LocalDraftKey.newThread('11'),
      subject: '',
      // The password of the archive, for buyers alone, written on.
      body: '标题：表單標題\n介绍：\n表單介紹\n解压密码：abcd',
      updatedAt: DateTime(2026, 12, 8),
      threadKind: 'normal',
      formPost: const {
        'tpl': 1,
        'values': {...formValues, 'unzip': 'abc'},
        'bypass': true,
      },
    );
    await restore(tester, draft);
    expect([textOf(tester, '标题'), textOf(tester, '介绍'), textOf(tester, '解压密码')], ['表單標題', '表單介紹', 'abc']);
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsOneWidget);
    expect([for (final e in await backups(tester)) (e.subject, e.body)], [('', draft.body)]);
    await _unpump(tester);
  });

  // Kept by the forum's editor while the forum gave no form, as the form's summary was put there (a title kept, empty;
  // nothing written, no `bypass`), and maybe written on there: compared with the summary its values make in the
  // template now. One in the labels of its own template is kept aside too (a spare copy, nothing lost). The form's own
  // draft (no title at all) is its summary, never compared.
  for (final (what, subject, body, aside) in <(String, String?, String, bool)>[
    ('its post in the labels of its template', '', '歌名：表單標題\n簡介：\n表單介紹', true),
    ('a line written after its summary', '', '$formSummary\n新寫的一行', true),
    ('its post the summary its values make here', '', formSummary, false),
    ("the form's own, in the labels of its template", null, '歌名：表單標題\n簡介：\n表單介紹', false),
  ]) {
    testWidgets('a copy of a draft of a template no longer offered, $what: its values in the template now, told so; '
        '${aside ? 'the copy kept aside as it was, told so' : 'nothing kept aside'}', (tester) async {
      await restore(
        tester,
        LocalDraft(
          key: LocalDraftKey.newThread('11'),
          subject: subject,
          body: body,
          updatedAt: DateTime(2026, 12, 8),
          threadKind: 'normal',
          formPost: const {'tpl': 9, 'values': formValues},
        ),
      );
      expect([textOf(tester, '标题'), textOf(tester, '介绍')], ['表單標題', '表單介紹']);
      final tr = context(tester).t.formPost;
      expect(await notices(tester), [tr.draftTemplateGone, if (aside) tr.draftNotPlaced]);
      expect(
        [for (final e in await backups(tester)) (e.key.value.startsWith('thread:11~'), e.subject, e.body)],
        [if (aside) (true, subject, body)],
      );
      await _unpump(tester);
    });
  }

  testWidgets('a copy of a draft with a value no field takes: kept aside once, told that alone', (tester) async {
    final draft = LocalDraft(
      key: LocalDraftKey.newThread('11'),
      subject: '',
      body: '$formSummary\n舊欄位：舊欄位的值',
      updatedAt: DateTime(2026, 12, 8),
      threadKind: 'normal',
      formPost: const {
        'tpl': 1,
        'values': {...formValues, 'gone': '舊欄位的值'},
      },
    );
    await restore(tester, draft);
    expect(textOf(tester, '标题'), '表單標題');
    expect(textOf(tester, '介绍'), '表單介紹');
    expect(find.text(context(tester).t.formPost.draftValuesKeptAside), findsOneWidget);
    await nextSnackBar(tester);
    expect(find.text(context(tester).t.formPost.draftNotPlaced), findsNothing);
    final aside = await backups(tester);
    expect([for (final e in aside) (e.subject, e.body, e.formPost)], [('', draft.body, draft.formPost)]);
    await _unpump(tester);
  });

  /// Values of the music form with parts only buyers (the password of the archive) and moderators (the proof of
  /// purchase) see, and their summary as the app makes it here.
  const paidValues = {
    'title': '表單標題',
    'selfbuy': '是',
    'intro': '表單介紹',
    'unzip': 'secret',
    'proof': '[attachimg]2001[/attachimg]',
  };
  const paidSummary = '标题：表單標題\n是否自购：是\n介绍：\n表單介紹\n解压密码：secret\n自购证明：\n[attachimg]2001[/attachimg]';

  // Written in the forum's editor with a form of a template (`bypass`): the post was made of a summary of its values.
  // Only lines after the summary they make now are told apart from them; anything else holds them, the paid parts too,
  // and goes into no field: never into the free intro.
  for (final carried in [false, true]) {
    testWidgets('${carried ? 'the form carried' : 'a draft'} of a template no longer offered, written in the editor, '
        'its post a summary in other labels with a line added: its values back, the post kept aside as it was, told '
        'so; none of it in the intro', (tester) async {
      const body = '歌名：表單標題\n是否自购：是\n簡介：\n表單介紹\n解压密码：secret\n自购证明：\n[attachimg]2001[/attachimg]\n加的一行';
      const form = {'tpl': 9, 'values': paidValues, 'bypass': true};
      if (carried) {
        await pump(
          tester,
          transfer: const ThreadModeTransfer(uid: 1001, fid: '11', subject: '', body: body, formPost: form),
        );
      } else {
        await restore(
          tester,
          LocalDraft(
            key: LocalDraftKey.newThread('11'),
            subject: '',
            body: body,
            updatedAt: DateTime(2026, 12, 8),
            threadKind: 'normal',
            formPost: form,
          ),
        );
      }
      expect(
        [textOf(tester, '介绍'), textOf(tester, '解压密码'), textOf(tester, '自购证明')],
        ['表單介紹', 'secret', '[attachimg]2001[/attachimg]'],
      );
      final tr = context(tester).t.formPost;
      expect(await notices(tester), [tr.draftTemplateGone, tr.draftNotPlaced]);
      expect([for (final e in await backups(tester)) (e.subject, e.body)], [('', body)]);
      await _unpump(tester);
    });
  }

  testWidgets('a draft of a template no longer offered, written in the editor, its post the summary its values make '
      'here with a line added: its values back, the line alone into the intro', (tester) async {
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        subject: '',
        body: '$paidSummary\n加的一行',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {'tpl': 9, 'values': paidValues, 'bypass': true},
      ),
    );
    expect(
      [textOf(tester, '介绍'), textOf(tester, '解压密码'), textOf(tester, '自购证明')],
      ['表單介紹\n加的一行', 'secret', '[attachimg]2001[/attachimg]'],
    );
    final tr = context(tester).t.formPost;
    expect(await notices(tester), [tr.draftTemplateGone]);
    expect(await backups(tester), isEmpty);
    await _unpump(tester);
  });

  testWidgets('a draft written in the editor, every value of its form left out: its post kept aside with them, told '
      'so; none of it in the intro', (tester) async {
    // No value goes into the form, so no summary to compare with: the post may hold them all.
    const body = '舊的解压密码：secret\n加的一行';
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        subject: '',
        body: body,
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {
          'tpl': 1,
          'values': {'oldunzip': 'secret'},
          'bypass': true,
        },
      ),
    );
    expect([textOf(tester, '介绍'), textOf(tester, '解压密码')], ['', '']);
    final tr = context(tester).t.formPost;
    expect(await notices(tester), [tr.draftValuesKeptAside, tr.draftNotPlaced]);
    expect([for (final e in await backups(tester)) (e.subject, e.body)], [('', body)]);
    await _unpump(tester);
  });

  // A form without any value gave the post no summary: all of it was written there.
  for (final tpl in [1, 9]) {
    testWidgets('a draft written in the editor, its form of template $tpl without a value: the title and the post into '
        'the intro as written', (tester) async {
      await restore(
        tester,
        LocalDraft(
          key: LocalDraftKey.newThread('11'),
          subject: 'Alice 的標題',
          body: '自己寫的內文\n第二行',
          updatedAt: DateTime(2026, 12, 8),
          threadKind: 'normal',
          formPost: {'tpl': tpl, 'values': const <String, Object>{}, 'bypass': true},
        ),
      );
      expect([textOf(tester, '介绍'), textOf(tester, '解压密码')], ['Alice 的標題\n自己寫的內文\n第二行', '']);
      final tr = context(tester).t.formPost;
      expect(await notices(tester), [if (tpl == 9) tr.draftTemplateGone]);
      expect(await backups(tester), isEmpty);
      await _unpump(tester);
    });
  }

  /// The attachments the thread posted last binds.
  Set<String> boundOf(Map<String, String> body) => body.keys.where((k) => k.startsWith('attachnew')).toSet();

  testWidgets("the form's post showing an unused image of the account: bound to the thread, with this session's upload "
      'and the cover kept; an attachment not unused, not', (tester) async {
    picture();
    final form = _json('post_v16_newthread_formpost');
    forum
      ..previewEchoes = true
      ..postForm = {
        ...form,
        'attach': {
          ...form['attach'] as Map<String, dynamic>,
          'unused': [
            {'aid': 1000, 'isimage': 1, 'filename': 'a.png'},
          ],
        },
      };
    await restore(
      tester,
      LocalDraft(
        key: LocalDraftKey.newThread('11'),
        body: '',
        updatedAt: DateTime(2026, 12, 8),
        threadKind: 'normal',
        formPost: const {
          'tpl': 1,
          'values': {
            'intro': '[attachimg]1000[/attachimg]\n[attachimg]1004[/attachimg]\n[attachimg]2002[/attachimg]\n',
          },
          'covers': [2002],
        },
      ),
    );
    await fillRequired(tester, intro: false);
    await pickWith(tester, 'intro');
    await uploaded(tester);
    expect(
      textOf(tester, '介绍'),
      '[attachimg]1000[/attachimg]\n[attachimg]1004[/attachimg]\n[attachimg]2002[/attachimg]\n[attachimg]2001[/attachimg]\n',
    );
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    await tester.tap(find.text('確定').last);
    await _settle(tester);
    final body = forum.posts.last.$2;
    expect(body['fp_submit'], '1');
    expect(boundOf(body), {
      'attachnew[1000][description]',
      'attachnew[2001][description]',
      'attachnew[2002][description]',
    });
    await _unpump(tester);
  });

  /// The forum's own form of a new thread (the plugin gives no form), the unused images of the account [unused] in its
  /// attachments; without them at all when [attach] is false.
  Map<String, dynamic> editorForm({List<Object> unused = const [], bool attach = true}) {
    final json =
        jsonDecode(File('test/data/tsdmapp/post_v16_newthread.json').readAsStringSync()) as Map<String, dynamic>;
    return {
      ...json,
      'uid': 1001,
      'attach': attach ? {...json['attach'] as Map<String, dynamic>, 'unused': unused} : null,
    };
  }

  for (final (what, attach, bound) in [
    (
      'an unused image of the account and an image uploaded now: bound to the thread; an attachment not unused, not',
      true,
      {1000, 2001},
    ),
    ('no attachments in the form: nothing bound', false, <int>{}),
  ]) {
    testWidgets("a draft of the forum's editor showing attachments, $what", (tester) async {
      final path = picture();
      forum
        ..form = _json('form_new_none')
        ..postForm = editorForm(
          attach: attach,
          unused: [
            {'aid': 1000, 'isimage': 1, 'filename': 'a.png'},
          ],
        );
      await restore(
        tester,
        LocalDraft(
          key: LocalDraftKey.newThread('11'),
          subject: 'Alice 的標題',
          body: '有圖的內文\n[attachimg]1000[/attachimg]\n[attachimg]1004[/attachimg]',
          updatedAt: DateTime(2026, 12, 8),
          threadKind: 'normal',
        ),
      );
      expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
      const restored = '有圖的內文\n[attachimg]1000[/attachimg]\n[attachimg]1004[/attachimg]';
      expect(editor(tester).toForumBBCode(), restored);
      if (attach) {
        // An image dropped on the editor (on a desktop), uploaded through the form's upload.
        tester.widget<ImageDropArea>(find.byType(ImageDropArea)).onImages!([path]);
        await until(tester, () => forum.uploads.isNotEmpty);
        await uploaded(tester);
      }
      final message = editor(tester).toForumBBCode();
      // At the cursor, the end of the post restored, on a line of its own.
      expect(message, attach ? '$restored\n[attachimg]2001[/attachimg]\n' : restored);
      await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
      await _settle(tester);
      await tester.tap(find.text('確定').last);
      await _settle(tester);
      final body = forum.posts.last.$2;
      expect((body['subject'], body['message']), ('Alice 的標題', message));
      expect(boundOf(body), {for (final aid in bound) 'attachnew[$aid][description]'});
      await _unpump(tester);
    });
  }

  group("the image button of the forum's editor", () {
    /// The forum's editor of a new thread with the upload of the form, a picture in the gallery ([picture]) answered
    /// at once by the forum unless [held]; the editor's focus.
    Future<FocusNode> pumpEditor(WidgetTester tester, {bool held = false}) async {
      picture();
      if (!held) forum.uploadGate = null;
      forum
        ..form = _json('form_new_none')
        ..postForm = editorForm();
      await pump(tester);
      expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
      final focus = tester.widget<RichEditor>(find.byType(RichEditor)).editorFocusNode!;
      expect(focus.hasPrimaryFocus, isTrue, reason: 'the editor opens focused');
      return focus;
    }

    /// The gallery chosen from the image button with the mouse; the picker asked, the frame after it.
    Future<void> clickGallery(WidgetTester tester) async {
      await tester.tap(find.byType(ImageUploadButton), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await tester.tap(find.text(context(tester).t.imageUpload.gallery).last, kind: PointerDeviceKind.mouse);
      await tester.pump();
      await tester.pump();
    }

    testWidgets(
      'on a desktop the editor has the focus again once the picker answered: nothing picked, or the image in',
      (
        tester,
      ) async {
        final focus = await pumpEditor(tester);
        final picker = FilePicker.platform as _Picker;
        final picked = picker.paths;
        picker.paths = const [];
        await clickGallery(tester);
        await _settle(tester);
        expect(forum.uploads, isEmpty);
        expect(focus.hasPrimaryFocus, isTrue, reason: 'nothing picked: writing goes on');

        picker.paths = picked;
        await clickGallery(tester);
        await until(tester, () => editor(tester).toForumBBCode().contains('[attachimg]2001[/attachimg]'));
        await tester.pump();
        expect(focus.hasPrimaryFocus, isTrue, reason: 'writing goes on after the image');
        expect(tester.takeException(), isNull);
        await _unpump(tester);
      },
    );

    testWidgets('an image going up a while leaves the focus in the title, where it was moved meanwhile', (
      tester,
    ) async {
      final focus = await pumpEditor(tester, held: true);
      await clickGallery(tester);
      await until(tester, () => forum.uploads.isNotEmpty);
      await tester.pump();
      expect(focus.hasPrimaryFocus, isTrue, reason: 'back in the editor once the picker answered');

      // The title written in while it goes up.
      final title = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題');
      FocusNode titleFocus() =>
          tester.widget<EditableText>(find.descendant(of: title, matching: find.byType(EditableText))).focusNode;
      await tester.tap(title);
      await tester.pump();
      expect(titleFocus().hasPrimaryFocus, isTrue);
      final editorState = tester.state(find.byType(RichEditor));

      // The image in, the count of the post shown below the editor in the same frame as the bar above it goes.
      forum.uploadGate!.complete();
      await until(tester, () => editor(tester).toForumBBCode().contains('[attachimg]2001[/attachimg]'));
      await tester.pump();
      expect(find.byKey(const ValueKey('post-edit-body-length')), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.state(find.byType(RichEditor)), same(editorState), reason: 'the editor is not built anew');
      expect(focus.hasFocus, isFalse, reason: 'what is typed next goes where the focus went, not into the post');
      expect(titleFocus().hasPrimaryFocus, isTrue);
      expect(tester.takeException(), isNull);
      await _unpump(tester);
    });

    testWidgets('on a desktop a picker that fails hands the focus back to the editor all the same', (tester) async {
      final focus = await pumpEditor(tester);
      (FilePicker.platform as _Picker).error = PlatformException(code: 'portal', message: 'no file chooser');
      await clickGallery(tester);
      await _settle(tester);
      expect(forum.uploads, isEmpty);
      expect(focus.hasPrimaryFocus, isTrue, reason: 'the click on the menu took it, the failure gives it back');
      expect(tester.takeException(), isNull);
      await _unpump(tester);
    });

    testWidgets('on a desktop a page opened on top while the picker is open keeps the focus (the chooser of Linux)', (
      tester,
    ) async {
      final focus = await pumpEditor(tester);
      final controller = editor(tester);
      final picker = (FilePicker.platform as _Picker)..gate = Completer<void>();
      await clickGallery(tester);

      // The app is usable while the chooser is open: another page opened over the editor, its field focused. The page
      // waits meanwhile with a moving bar: no pumpAndSettle.
      final field = FocusNode(debugLabel: 'a field of the page on top');
      addTearDown(field.dispose);
      final navigator = Navigator.of(context(tester));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(body: TextField(focusNode: field)),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      field.requestFocus();
      await tester.pump();
      expect(field.hasPrimaryFocus, isTrue);

      // The image picked, its upload answered under the page on top.
      picker.gate!.complete();
      await until(tester, () => controller.toForumBBCode().contains('[attachimg]2001[/attachimg]'));
      await tester.pump();
      expect(field.hasPrimaryFocus, isTrue, reason: 'what is typed next goes into the page on top, not into the post');
      expect(focus.hasFocus, isFalse);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(identical(editor(tester), controller), isTrue);
      expect(tester.takeException(), isNull);
      await _unpump(tester);
    });

    testWidgets('on a desktop a click on the title while the picker is open keeps the focus there (the chooser of '
        'Linux)', (tester) async {
      final focus = await pumpEditor(tester);
      final controller = editor(tester);
      final picker = (FilePicker.platform as _Picker)..gate = Completer<void>();
      await clickGallery(tester);

      final title = find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題');
      FocusNode titleFocus() =>
          tester.widget<EditableText>(find.descendant(of: title, matching: find.byType(EditableText))).focusNode;
      await tester.tap(title, kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(titleFocus().hasPrimaryFocus, isTrue);

      picker.gate!.complete();
      await until(tester, () => controller.toForumBBCode().contains('[attachimg]2001[/attachimg]'));
      await tester.pump();
      expect(titleFocus().hasPrimaryFocus, isTrue, reason: 'what is typed next goes into the title, not the post');
      expect(focus.hasFocus, isFalse);
      expect(tester.takeException(), isNull);
      await _unpump(tester);
    });

    testWidgets('on a desktop a click in the editor while the picker is open still hands the focus back to it', (
      tester,
    ) async {
      final focus = await pumpEditor(tester);
      final controller = editor(tester);
      final picker = (FilePicker.platform as _Picker)..gate = Completer<void>();
      await clickGallery(tester);
      await tester.tapAt(tester.getCenter(find.byType(RichEditor)), kind: PointerDeviceKind.mouse);
      await tester.pump();
      // The click itself may focus the editor: unfocused again, so that the focus seen is the one handed back.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(focus.hasFocus, isFalse);

      picker.gate!.complete();
      await until(tester, () => controller.toForumBBCode().contains('[attachimg]2001[/attachimg]'));
      await tester.pump();
      expect(focus.hasPrimaryFocus, isTrue, reason: 'writing goes on in the post');
      expect(tester.takeException(), isNull);
      await _unpump(tester);
    });

    testWidgets('the image goes in without asking for the keyboard (on a phone it takes the focus back), on a line '
        'of its own after what was selected meanwhile', (tester) async {
      await pumpEditor(tester, held: true);
      final controller = editor(tester)..insertTextAtCursor('Alice 寫的字');
      await tester.pump();
      await clickGallery(tester);
      await until(tester, () => forum.uploads.isNotEmpty);
      // A word selected while it goes up.
      controller.updateSelection(const TextSelection(baseOffset: 0, extentOffset: 5), ChangeSource.local);
      await tester.pump();

      // What flutter_quill's editor does at each change of the document while the keyboard of a phone is down (a
      // test takes the keyboard as up and asks for nothing): asks for the keyboard, unless the change ignores the
      // focus or a skip is armed, which that one request uses up.
      var requests = 0;
      void phone() {
        if (controller.ignoreFocusOnTextChange) return;
        if (controller.skipRequestKeyboard) {
          controller.skipRequestKeyboard = false;
          return;
        }
        requests++;
      }

      controller.addListener(phone);
      addTearDown(() => controller.removeListener(phone));
      forum.uploadGate!.complete();
      await until(tester, () => controller.toForumBBCode().contains('[attachimg]2001[/attachimg]'));
      controller.removeListener(phone);
      expect(requests, 0, reason: 'none of the changes of the insert asks for the keyboard');
      expect(controller.skipRequestKeyboard, isFalse, reason: 'not left set for the next tap on the editor');
      expect(controller.toForumBBCode(), 'Alice\n[attachimg]2001[/attachimg]\n 寫的字', reason: 'the word stays');
      expect(tester.takeException(), isNull);
      await _unpump(tester);
    });
  });
}

BuildContext context(WidgetTester tester) => tester.element(find.byType(PostEditPage));

Map<String, dynamic> _tsdmappTypes() =>
    (jsonDecode(File('test/data/tsdmapp/post_v16_newthread_types.json').readAsStringSync())
            as Map<String, dynamic>)['types']
        as Map<String, dynamic>;
