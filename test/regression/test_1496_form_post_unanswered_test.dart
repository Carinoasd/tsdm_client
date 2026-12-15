/// A new thread where the forms plugin did not answer for its form.
///
/// * The question for the form has one more answer, "no answer this time": a timeout, a 5xx, a maintenance page, an
///   answer that is no JSON. It is not remembered. "No plugin" is only what the forum said (404, its "plugin not
///   found" page, `code: off`) and is kept for an hour.
/// * The editor says so above the forum's editor, which stays usable, and asks again in place: what was typed stays,
///   and goes on to the form when it comes, as the text of an editor switched from does. The form waits while a
///   dialog is open over the editor or an image goes up, whose answer still goes into the editor.
/// * A forum that refused a thread for lack of the form is remembered for the account in this run: its send button
///   asks for the form first. Forgotten once the plugin is gone or no longer requires its form, so nobody is kept
///   from sending.
///
/// The plugin's answers of test/data/formpost behind a fake forum; nothing leaves the test.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/post/bloc/post_edit_bloc.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/repository/post_edit_repository.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/post/view/post_edit_page.dart';
import 'package:tsdm_client/features/post/widgets/image_drop_area.dart';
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

import 'draft_fixtures.dart';

const _bob = UserLoginInfo(username: 'Bob', uid: 1001);

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/formpost/$name.json').readAsStringSync()) as Map<String, dynamic>;

/// What the forms plugin answers the question for its form with (`formpost:app`, `op=form`).
typedef _Probe = ResponseBody Function(RequestOptions options);

ResponseBody _jsonBody(Object? data) => ResponseBody.fromString(
  jsonEncode(data),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json; charset=utf-8'],
  },
);

ResponseBody _page(String html, [int status = 200]) => ResponseBody.fromString(
  html,
  status,
  headers: {
    Headers.contentTypeHeader: ['text/html; charset=utf-8'],
  },
);

/// The form [json] of the plugin.
_Probe _formOf(Map<String, dynamic> json) =>
    (_) => _jsonBody(json);

/// The forum's error page of a moment.
ResponseBody _unavailable(RequestOptions options) =>
    _page('<html><body><h1>503 Service Temporarily Unavailable</h1></body></html>', 503);

/// No answer in time, as dio tells it.
ResponseBody _timeout(RequestOptions options) =>
    throw DioException.receiveTimeout(timeout: options.receiveTimeout ?? Duration.zero, requestOptions: options);

/// A page that is no JSON: the forum closed for maintenance.
ResponseBody _maintenance(RequestOptions options) =>
    _page('<html><body><div id="messagetext"><p>站点维护中，请稍后访问</p></div></body></html>');

/// The file of the plugin's endpoint is not there.
ResponseBody _notFound(RequestOptions options) => _page('<html><body>404 Not Found</body></html>', 404);

/// A plugin before 2.9.0, which has no endpoint for the app: the forum's page for its missing file.
ResponseBody _oldPlugin(RequestOptions options) => _page(
  '<html><body><div id="messagetext"><p>指定的插件模块文件(formpost/app.inc.php)不存在或存在语法错误，请检查是否已将插件完整上传</p></div></body></html>',
);

/// The music form of forum 11, which requires it; with [allowEditor] its template lets the forum's editor be used.
Map<String, dynamic> _music({bool allowEditor = false}) {
  final json = _json('form_new_music');
  return {
    ...json,
    'templates': [
      {...(json['templates'] as List).single as Map<String, dynamic>, 'allow_editor': allowEditor ? 1 : 0},
    ],
  };
}

/// The web page of the post form of forum 11: the tags of the forms plugin are fields of it, which the post form of
/// the app API only names (`hook_fields`).
const _postPage = '''
<html><head><script>var discuz_uid = '1001';</script></head><body><form id="postform">
<input type="text" name="fpbt_book" value=""><input type="text" name="fpbt_author" value="">
</form></body></html>
''';

/// The fake forum: the post form of forum 11, the thread posted, an image uploaded, and the form of the forms plugin
/// answered as [probe] tells.
final class _Forum implements HttpClientAdapter {
  final posts = <(Uri, Map<String, String>)>[];

  /// The images uploaded (`mod=swfupload`).
  final uploads = <Uri>[];

  /// The attachment an image upload makes.
  static const uploadAid = 2001;

  /// When set, an image upload is answered once it completes.
  Completer<void>? uploadGate;

  /// What the plugin answers the question for its form with.
  _Probe probe = _unavailable;

  /// How many times the form was asked for.
  int asked = 0;

  /// When set, the question for the form is answered once it completes.
  Completer<void>? probeGate;

  /// The forum's answer to the thread posted.
  String write = 'write_v13_formpost_ok';

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final query = options.uri.queryParameters;
    if (options.method != 'GET' && query['mod'] == 'swfupload') {
      // The forum's upload script answers the bare aid; the file sent is not read.
      uploads.add(options.uri);
      await uploadGate?.future;
      return ResponseBody.fromString('$uploadAid', 200);
    }
    if (options.method == 'GET') {
      if (query['id'] == 'formpost:app' && query['op'] == 'form') {
        asked++;
        await probeGate?.future;
        return probe(options);
      }
      if (query['id'] == 'formpost:app' && query['op'] == 'tpl_list') {
        return _jsonBody(_json('tpl_list'));
      }
      if (query['mod'] == 'post') {
        return query['tsdmapp'] == 'json' ? _jsonBody(_json('post_v16_newthread_formpost')) : _page(_postPage);
      }
      return _notFound(options);
    }
    final raw = requestStream == null
        ? ''
        : utf8.decode(await requestStream.fold<List<int>>(<int>[], (a, b) => a..addAll(b)));
    final data = options.data;
    posts.add((
      options.uri,
      data is Map
          ? {for (final MapEntry(:key, :value) in data.entries) '$key': '$value'}
          : Uri.splitQueryString(data is String ? data : raw),
    ));
    if (query['id'] == 'formpost:preview') {
      return _jsonBody(_json('preview_ok'));
    }
    if (query['mod'] == 'post') {
      return _jsonBody(_json(write));
    }
    return _notFound(options);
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

/// Real time for the fake forum to answer, and the frames meanwhile.
Future<void> _wait(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// [_wait], then the frames after the answer. Not while a request is held back: its progress indicator never settles.
Future<void> _settle(WidgetTester tester) async {
  await _wait(tester);
  await tester.pumpAndSettle();
}

/// The field of the form labelled [label] (its decoration's label).
Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && (w.decoration?.labelText == label || w.decoration?.labelText == '$label *'),
);

/// The title field of the forum's editor.
Finder _titleField() => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題');

BBCodeEditorController _editor(WidgetTester tester) => tester.widget<RichEditor>(find.byType(RichEditor)).controller;

BuildContext _context(WidgetTester tester) => tester.element(find.byType(PostEditPage));

/// The notice of the form not loaded, its button asking again, the send button.
final Finder _notice = find.byKey(const ValueKey('form-post-unanswered'));
final Finder _retry = find.byKey(const ValueKey('form-post-retry'));
final Finder _publish = find.byKey(const ValueKey('post-edit-publish'));
final Finder _formView = find.byKey(const ValueKey('form-post-view'));

/// The words of the notice, of its button and of the send button that asks for the form first (zh-TW).
const _loadFailed = '表單載入失敗';
const _retryLabel = '重試';
const _loadFirst = '先載入表單';
const _noForm = '本版沒有可在 App 填寫的表單';

/// The forum's refusal of a thread without the form (`write_v13_formpost_nofp`).
const _required = '本版发帖请使用表单';

/// A title and a post long enough for the forum (its post form asks for 10 bytes).
const _title = '打好的標題';
const _body = '打好的內文，夠長了';

Response<dynamic> _response(Object? data, {int status = 200}) =>
    Response<dynamic>(requestOptions: RequestOptions(), data: data, statusCode: status);

/// A new thread of forum 11 as the editor sends it.
const _info = ThreadPublishInfo(
  formHash: 'XXXXXXXX',
  postTime: '1700000000',
  delAttachOp: '0',
  wysiwyg: '1',
  fid: '11',
  threadType: null,
  checkbox: '0',
  subject: _title,
  message: _body,
  price: null,
  perm: null,
  save: '',
  options: [],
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
    FormPostRepository.now = DateTime.now;
    await settingsBloc.close();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  /// Open the editor of a new thread in forum 11.
  Future<void> pump(WidgetTester tester) async {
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
        pathParameters: {'editType': '${PostEditType.newThread.index}', 'fid': '11'},
      ),
    );
    await _settle(tester);
  }

  /// Type [_title] and [_body] into the forum's editor.
  Future<void> write(WidgetTester tester) async {
    await tester.enterText(_titleField(), _title);
    _editor(tester)
      ..moveCursorToEnd()
      ..insertTextAtCursor(_body);
    await tester.pump();
  }

  /// Send what the forum's editor holds: the button, then the confirmation.
  Future<void> send(WidgetTester tester) async {
    await tester.tap(_publish);
    await _settle(tester);
    await tester.tap(find.text('確定').last);
    await _settle(tester);
  }

  String? publishTooltip(WidgetTester tester) => tester.widget<IconButton>(_publish).tooltip;

  /// Choose [item] in the list of the form's field labelled [label].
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

  /// The back button or gesture: the page asks what to do with what is not sent.
  Future<void> leave(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  for (final (what, answer) in <(String, _Probe)>[
    ('a 503', _unavailable),
    ('a timeout', _timeout),
    ('a page that is no JSON', _maintenance),
  ]) {
    testWidgets("$what for the form: said above the forum's editor, which stays usable; asked again in place, what was "
        'typed goes on to the form', (tester) async {
      forum.probe = answer;
      await pump(tester);
      expect(tester.takeException(), isNull);
      expect(_notice, findsOneWidget);
      expect(find.descendant(of: _notice, matching: find.text(_loadFailed)), findsOneWidget);
      expect(find.descendant(of: _notice, matching: find.text(_retryLabel)), findsOneWidget);
      expect(_formView, findsNothing);
      expect(_titleField(), findsOneWidget);
      expect(publishTooltip(tester), _context(tester).t.postEditPage.publish, reason: 'nothing requires the form');
      await write(tester);

      // No answer again: the notice stays, and so does every letter.
      await tester.tap(_retry);
      await _settle(tester);
      expect(forum.asked, 2);
      expect(_notice, findsOneWidget);
      expect(find.text(_context(tester).t.formPost.requestFailed), findsOneWidget);
      expect(find.text(_context(tester).t.draftBox.openBrowser), findsNothing, reason: 'the editor sends as ever');
      expect(tester.widget<TextField>(_titleField()).controller!.text, _title);
      expect(_editor(tester).toForumBBCode(), _body);

      // The form comes: it requires itself, so the title and the post go into its first multi-line field.
      forum.probe = _formOf(_music());
      await tester.tap(_retry);
      await _settle(tester);
      expect(tester.takeException(), isNull);
      expect(forum.asked, 3);
      expect(_notice, findsNothing);
      expect(_formView, findsOneWidget);
      expect(tester.widget<TextField>(_field('介绍')).controller!.text, '$_title\n$_body');
      expect(find.text(_context(tester).t.formPost.draftNotPlaced), findsNothing);
      // The form's draft now holds them.
      await tester.pump(const Duration(seconds: 5));
      await _io(tester);
      final kept = (await getIt.get<LocalDraftStore>().list(1001)).single;
      expect((kept.formPost?['values'] as Map?)?['intro'], '$_title\n$_body');
      expect(forum.posts, isEmpty);
      await _unpump(tester);
    });
  }

  testWidgets('a 404 for the form: no plugin, nothing said, not asked again in this run', (tester) async {
    forum.probe = _notFound;
    await pump(tester);
    expect(_notice, findsNothing);
    expect(_titleField(), findsOneWidget);
    expect(forum.asked, 1);
    await _unpump(tester);

    forum.probe = _formOf(_music());
    await pump(tester);
    expect(forum.asked, 1, reason: 'kept for an hour');
    expect(_notice, findsNothing);
    expect(_formView, findsNothing);
    await _unpump(tester);
  });

  testWidgets('the form unknown in a forum that does not require it: posted from the editor as ever', (tester) async {
    await pump(tester);
    expect(_notice, findsOneWidget);
    await write(tester);
    await send(tester);
    final (uri, body) = forum.posts.single;
    expect(uri.queryParameters['topicsubmit'], 'yes');
    expect(body['subject'], _title);
    expect(body['message'], _body);
    expect(body.keys.where((k) => k.startsWith('fp')), ['fpbt_book', 'fpbt_author'], reason: 'as the page serves them');
    expect(forum.asked, 1, reason: 'sending does not ask for the form');
    await _unpump(tester);
  });

  testWidgets('refused for lack of the form: the send button asks for the form first, the refusal is not told again; '
      'the form comes with what was typed', (tester) async {
    forum.write = 'write_v13_formpost_nofp';
    await pump(tester);
    await write(tester);
    await send(tester);
    expect(forum.posts, hasLength(1));
    expect(find.text(_required), findsOneWidget);
    expect(_notice, findsOneWidget);
    expect(publishTooltip(tester), _loadFirst);
    // The forum would refuse a draft the same way.
    final saveDraft = find.ancestor(
      of: find.byTooltip(_context(tester).t.postEditPage.saveAsDraft),
      matching: find.byType(IconButton),
    );
    expect(tester.widget<IconButton>(saveDraft).onPressed, isNull);

    // Still no answer: nothing is sent, the way to the website stays, the refusal is not told as if it were new.
    await tester.tap(_publish);
    await _settle(tester);
    expect(forum.asked, 2);
    expect(forum.posts, hasLength(1), reason: 'not sent to be refused again');
    expect(find.text(_required), findsNothing);
    expect(find.text(_context(tester).t.formPost.requestFailed), findsOneWidget);
    expect(find.text(_context(tester).t.draftBox.openBrowser), findsOneWidget);
    expect(publishTooltip(tester), _loadFirst);
    expect(tester.widget<TextField>(_titleField()).controller!.text, _title);

    forum.probe = _formOf(_music());
    await tester.tap(_publish);
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(forum.asked, 3);
    expect(forum.posts, hasLength(1));
    expect(_formView, findsOneWidget);
    expect(_notice, findsNothing);
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '$_title\n$_body');
    expect(publishTooltip(tester), _context(tester).t.postEditPage.publish);
    expect(find.byType(SnackBar), findsNothing, reason: 'the refusal is done with');
    await _unpump(tester);
  });

  testWidgets('a forum that required the form, opened again while the form does not answer: the form first at once', (
    tester,
  ) async {
    forum.write = 'write_v13_formpost_nofp';
    await pump(tester);
    await write(tester);
    await send(tester);
    expect(find.text(_required), findsOneWidget);
    await _unpump(tester);

    await pump(tester);
    expect(_notice, findsOneWidget);
    expect(publishTooltip(tester), _loadFirst);
    await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
    await _settle(tester);
    final asked = forum.asked;
    await tester.tap(_publish);
    await _settle(tester);
    expect(forum.asked, asked + 1);
    expect(forum.posts, hasLength(1), reason: 'only the thread refused before');
    // Nothing is sent from here until the form comes: told with the way to the website, which only the refusal on the
    // page refused offered.
    expect(find.text(_context(tester).t.formPost.requestFailed), findsOneWidget);
    expect(find.text(_context(tester).t.draftBox.openBrowser), findsOneWidget);
    await _unpump(tester);
  });

  testWidgets('the plugin gone after a forum required its form: told, and the editor sends again', (tester) async {
    forum.write = 'write_v13_formpost_nofp';
    await pump(tester);
    await write(tester);
    await send(tester);
    expect(publishTooltip(tester), _loadFirst);

    forum
      ..probe = _notFound
      ..write = 'write_v13_formpost_ok';
    await tester.tap(_retry);
    await _settle(tester);
    expect(_notice, findsNothing);
    expect(find.text(_noForm), findsOneWidget);
    expect(find.text(_required), findsNothing);
    expect(publishTooltip(tester), _context(tester).t.postEditPage.publish);
    expect(tester.widget<TextField>(_titleField()).controller!.text, _title);

    await send(tester);
    expect(forum.posts, hasLength(2));
    expect(forum.posts.last.$2['subject'], _title);
    await _unpump(tester);
  });

  testWidgets('a plugin before 2.9.0 requiring its form, which the app cannot write: asked for after the refusal, '
      'told there is none, with the way to the website', (tester) async {
    forum
      ..probe = _oldPlugin
      ..write = 'write_v13_formpost_nofp';
    await pump(tester);
    expect(_notice, findsNothing, reason: 'no form for the app, as the forum says');
    expect(forum.asked, 1);
    await write(tester);
    await send(tester);
    // The plugin is there after all: what it has for the app is asked again.
    expect(find.text(_required), findsOneWidget);
    expect(_notice, findsOneWidget);
    expect(publishTooltip(tester), _loadFirst);

    await tester.tap(_publish);
    await _settle(tester);
    expect(forum.asked, 2, reason: 'asked although it was taken as absent a moment ago');
    expect(forum.posts, hasLength(1), reason: 'not sent to be refused again');
    expect(_notice, findsNothing);
    expect(find.text(_noForm), findsOneWidget);
    expect(find.text(_context(tester).t.draftBox.openBrowser), findsOneWidget);
    expect(publishTooltip(tester), _context(tester).t.postEditPage.publish);
    expect(tester.widget<TextField>(_titleField()).controller!.text, _title);
    expect(_editor(tester).toForumBBCode(), _body);
    await _unpump(tester);
  });

  testWidgets("the form comes and its template allows the forum's editor: what was typed stays in the editor", (
    tester,
  ) async {
    await pump(tester);
    await write(tester);
    forum.probe = _formOf(_music(allowEditor: true));
    await tester.tap(_retry);
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(_notice, findsNothing);
    expect(_formView, findsNothing);
    expect(tester.widget<TextField>(_titleField()).controller!.text, _title);
    expect(_editor(tester).toForumBBCode(), _body);
    expect(find.byKey(const ValueKey('form-post-toggle')), findsOneWidget);
    expect(_field('书名'), findsOneWidget, reason: 'the tags of the form');
    await _unpump(tester);
  });

  testWidgets('the form comes and what was typed holds an address, which the form puts into no field: kept aside in '
      'the local drafts, told so', (tester) async {
    const linked = '$_body https://pan.example.com/s/1FakeLink';
    await pump(tester);
    await tester.enterText(_titleField(), _title);
    _editor(tester)
      ..moveCursorToEnd()
      ..insertTextAtCursor(linked);
    await tester.pump();
    forum.probe = _formOf(_music());
    await tester.tap(_retry);
    await _settle(tester);
    expect(_formView, findsOneWidget);
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, isEmpty);
    expect(find.text(_context(tester).t.formPost.draftNotPlaced), findsOneWidget);
    await _io(tester);
    final aside = (await getIt.get<LocalDraftStore>().list(1001)).where((e) => e.key.isBackup).single;
    expect((aside.subject, aside.body), (_title, linked));
    await _unpump(tester);
  });

  testWidgets('a draft of the form restored while the form did not answer: its values back once the form comes', (
    tester,
  ) async {
    getIt.get<LocalDraftStore>().save(
      1001,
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
    await _io(tester);
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
    await _settle(tester);
    expect(_editor(tester).toForumBBCode(), '标题：保留的');

    forum.probe = _formOf(_music());
    await tester.tap(_retry);
    await _settle(tester);
    expect(_formView, findsOneWidget);
    expect(tester.widget<TextField>(_field('标题')).controller!.text, '保留的');
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, isEmpty, reason: 'the summary is not put in');
    expect(find.text(_context(tester).t.formPost.draftNotPlaced), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await _io(tester);
    expect(await getIt.get<LocalDraftStore>().list(1001), hasLength(1), reason: 'nothing kept aside');
    await _unpump(tester);
  });

  testWidgets('while the form is asked again: nothing is sent and it is not asked twice; typing goes on', (
    tester,
  ) async {
    await pump(tester);
    await write(tester);
    forum
      ..probeGate = Completer<void>()
      ..probe = _formOf(_music());
    await tester.tap(_retry);
    await _wait(tester);
    expect(forum.asked, 2);
    expect(_notice, findsOneWidget);
    expect(tester.widget<IconButton>(_publish).onPressed, isNull);
    expect(tester.widget<TextButton>(_retry).onPressed, isNull);
    await tester.enterText(_titleField(), '$_title，還在打');
    await tester.pump();

    forum.probeGate!.complete();
    await _settle(tester);
    expect(forum.asked, 2);
    expect(_formView, findsOneWidget);
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '$_title，還在打\n$_body');
    await _unpump(tester);
  });

  testWidgets('the form comes while a dialog is open over the editor: taken once the dialog is closed, with what it '
      'put into the editor', (tester) async {
    await pump(tester);
    await write(tester);
    forum
      ..probeGate = Completer<void>()
      ..probe = _formOf(_music());
    await tester.tap(_retry);
    await _wait(tester);
    // As a dialog of the editor (a link, the address of an image): what it gives goes into the forum's editor when
    // it closes.
    unawaited(
      showDialog<void>(
        context: _context(tester),
        builder: (_) => const AlertDialog(content: Text('a dialog of the editor')),
      ),
    );
    await tester.pump();
    forum.probeGate!.complete();
    await _settle(tester);
    expect(forum.asked, 2);
    expect(_notice, findsNothing);
    expect(_formView, findsNothing, reason: 'the editor stays under the dialog');
    _editor(tester).insertTextAtCursor('，對話框給的');
    Navigator.of(tester.element(find.text('a dialog of the editor'))).pop();
    await _settle(tester);
    expect(_formView, findsOneWidget);
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '$_title\n$_body，對話框給的');
    await _unpump(tester);
  });

  testWidgets('the form comes while an image goes up: taken once the image is in the editor, with the image and what '
      'was typed', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('tsdm_form_late_upload_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(channel, (call) async => '${tmp.path}/tmp');
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final image = File('${tmp.path}/shot.png')..writeAsBytesSync(img.encodePng(img.Image(width: 2, height: 2)));
    await pump(tester);
    await write(tester);
    forum
      ..probeGate = Completer<void>()
      ..uploadGate = Completer<void>()
      ..probe = _formOf(_music());
    await tester.tap(_retry);
    await _wait(tester);
    expect(forum.asked, 2);
    // Dropped on the editor (on a desktop) while the form is asked again: it goes to the cursor of the forum's editor.
    tester.widget<ImageDropArea>(find.byType(ImageDropArea)).onImages!([image.path]);
    for (var i = 0; i < 10 && forum.uploads.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(forum.uploads, hasLength(1), reason: 'the image going up');

    forum.probeGate!.complete();
    await _wait(tester);
    expect(_notice, findsNothing, reason: 'the plugin answered');
    expect(_formView, findsNothing, reason: 'the editor stays until the image is in it');

    forum.uploadGate!.complete();
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(_formView, findsOneWidget);
    expect(
      tester.widget<TextField>(_field('介绍')).controller!.text,
      '$_title\n$_body\n[attachimg]${_Forum.uploadAid}[/attachimg]\n',
    );
    await _unpump(tester);
  });

  testWidgets('the form come late is what the thread is posted with: what was typed in its field, its tags over the '
      'empty ones the page served', (tester) async {
    await pump(tester);
    await write(tester);
    forum.probe = _formOf(_music());
    await tester.tap(_retry);
    await _settle(tester);
    expect(tester.widget<TextField>(_field('介绍')).controller!.text, '$_title\n$_body');
    await tester.enterText(_field('标题'), '表單的標題');
    await choose(tester, '网盘', '其他');
    await tester.tap(find.widgetWithText(ChoiceChip, '否'));
    await tester.enterText(_field('网盘链接'), 'https://pan.example.com/s/1FakeLink');
    await tester.enterText(_field('书名'), '书');
    await tester.enterText(_field('小说作者'), '作者');
    await tester.pumpAndSettle();
    await send(tester);
    expect(tester.takeException(), isNull);
    expect(forum.posts, hasLength(2));
    final [(previewed, preview), (posted, thread)] = forum.posts;
    expect(previewed.queryParameters['id'], 'formpost:preview');
    expect(preview['fp[intro]'], '$_title\n$_body');
    expect(posted.queryParameters['topicsubmit'], 'yes');
    expect((thread['fp_submit'], thread['fp[intro]']), ('1', '$_title\n$_body'));
    expect((thread['fpbt_book'], thread['fpbt_author']), ('书', '作者'));
    expect(thread['subject'], _json('preview_ok')['subject'], reason: 'the title the forum made of the form');
    await _unpump(tester);
  });

  testWidgets('asked again and refused by the plugin: told in its words; a session that ended leaves the question '
      'open, no permission to post settles it', (tester) async {
    final login = _json('form_login')['error'] as String;
    final perm = _json('form_perm')['error'] as String;
    await pump(tester);
    await write(tester);
    forum.probe = _formOf(_json('form_login'));
    await tester.tap(_retry);
    await _settle(tester);
    expect(find.text(login), findsOneWidget);
    expect(_notice, findsOneWidget, reason: 'asked again once signed in');
    expect(tester.widget<TextButton>(_retry).onPressed, isNotNull);

    forum.probe = _formOf(_json('form_perm'));
    await tester.tap(_retry);
    await _settle(tester);
    expect(find.text(perm), findsOneWidget);
    expect(find.text(login), findsNothing);
    expect(_notice, findsNothing, reason: "the forum's own form decides, as when the editor opens");
    expect(publishTooltip(tester), _context(tester).t.postEditPage.publish);
    expect(tester.widget<TextField>(_titleField()).controller!.text, _title);
    expect(_editor(tester).toForumBBCode(), _body);
    expect(forum.posts, isEmpty);
    await _unpump(tester);
  });

  testWidgets('leaving while the forum requires the form the editor has not got: no draft of the forum offered, which '
      'would ask for the form and stay; what was typed is kept on this device', (tester) async {
    final saveDraft = find.byKey(const ValueKey('leave-edit-save-draft'));
    forum.write = 'write_v13_formpost_nofp';
    await pump(tester);
    await write(tester);
    // The form unknown, nothing requiring it: offered as ever.
    await leave(tester);
    expect(saveDraft, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('leave-edit-keep')));
    await _settle(tester);

    await send(tester);
    expect(publishTooltip(tester), _loadFirst);
    await leave(tester);
    expect(find.byKey(const ValueKey('leave-edit-discard')), findsOneWidget);
    expect(saveDraft, findsNothing);
    await tester.tap(find.byKey(const ValueKey('leave-edit-keep-draft')));
    await _settle(tester);
    expect(find.text('below the editor'), findsOneWidget);
    await _io(tester);
    final kept = (await getIt.get<LocalDraftStore>().list(1001)).single;
    expect((kept.subject, kept.body), (_title, _body));
    expect(forum.posts, hasLength(1), reason: 'only the thread refused');
    expect(forum.asked, 1, reason: 'leaving asks for no form');
    await _unpump(tester);
  });

  group('the form asked through the client of the app', () {
    FormPostRepository repo() => FormPostRepository.network(getIt.get<NetClientProvider>(), currentUid: () => 1001);

    test('a 503, a timeout, a page that is no JSON: no answer this time, asked again; a 404: no plugin, for an '
        'hour', () async {
      var clock = DateTime(2026, 12, 8, 10);
      FormPostRepository.now = () => clock;
      for (final (what, answer) in <(String, _Probe)>[
        ('a 503', _unavailable),
        ('a timeout', _timeout),
        ('a page that is no JSON', _maintenance),
      ]) {
        forum
          ..probe = answer
          ..asked = 0;
        expect(await repo().probe('11'), isA<FormPostUnanswered>(), reason: what);
        expect(await repo().probe('11'), isA<FormPostUnanswered>(), reason: what);
        expect(forum.asked, 2, reason: '$what: asked again');
        forum.probe = _formOf(_music());
        expect(await repo().probe('11'), isA<FormPostAvailable>(), reason: '$what: not remembered');
      }

      forum
        ..probe = _notFound
        ..asked = 0;
      expect(await repo().probe('11'), isA<FormPostAbsent>());
      forum.probe = _formOf(_music());
      clock = clock.add(const Duration(minutes: 59));
      expect(await repo().probe('11'), isA<FormPostAbsent>(), reason: 'kept');
      expect(forum.asked, 1);
      clock = clock.add(const Duration(minutes: 2));
      expect(await repo().probe('11'), isA<FormPostAvailable>(), reason: 'asked again after an hour');
    });
  });

  group('what the plugin answered', () {
    /// The plugin asked over a transport answering [answer], counted in [asked].
    var asked = 0;
    FormPostRepository repoOf(FormPostHttp? Function() answer, {int uid = 1001}) => FormPostRepository(
      currentUid: () => uid,
      get: (url) async {
        asked++;
        return answer();
      },
      post: (url, body) async => null,
    );
    setUp(() => asked = 0);

    test('no plugin only when the forum says so; anything else that is no form is no answer this time', () async {
      for (final missing in <FormPostHttp>[
        (status: 404, data: null),
        (status: 200, data: '<div id="messagetext"><p>插件不存在或已关闭</p></div>'),
        // A plugin before 2.9.0: its file of the endpoint is not there.
        (status: 200, data: '<p>指定的插件模块文件(formpost/app.inc.php)不存在或存在语法错误，请检查是否已将插件完整上传</p>'),
        (status: 200, data: {'ok': 0, 'code': 'off', 'error': '表单发帖已关闭'}),
      ]) {
        FormPostRepository.resetAbsence();
        asked = 0;
        expect(await repoOf(() => missing).probe('11'), isA<FormPostAbsent>(), reason: '$missing');
        expect(await repoOf(() => missing).probe('11'), isA<FormPostAbsent>(), reason: '$missing');
        expect(asked, 1, reason: '$missing: kept');
      }
      for (final other in <FormPostHttp?>[
        null,
        (status: 500, data: null),
        (status: 502, data: '<html>Bad Gateway</html>'),
        (status: 503, data: {'ok': 0, 'code': 'off'}),
        (status: 200, data: '<html>Wi-Fi sign in</html>'),
        (status: 200, data: ''),
        // A refusal without a code, JSON of something else.
        (status: 200, data: {'ok': 0, 'error': '参数不对'}),
        (status: 200, data: {'ok': 1, 'type': 'post'}),
      ]) {
        FormPostRepository.resetAbsence();
        asked = 0;
        expect(await repoOf(() => other).probe('11'), isA<FormPostUnanswered>(), reason: '$other');
        expect(await repoOf(() => other).probe('11'), isA<FormPostUnanswered>(), reason: '$other');
        expect(asked, 2, reason: '$other: not kept');
      }
    });

    test('a forum that refused a thread for lack of the form: remembered for the account, the plugin asked '
        'again', () async {
      FormPostHttp? answer = (status: 404, data: null);
      final repo = repoOf(() => answer);
      expect(await repo.probe('11'), isA<FormPostAbsent>());
      expect(repo.requiresForm('11'), isFalse);

      repo.noteRequired('11');
      expect(repo.requiresForm('11'), isTrue);
      expect(repo.requiresForm('12'), isFalse, reason: 'another forum');
      expect(repoOf(() => answer, uid: 1000).requiresForm('11'), isFalse, reason: 'another account');
      expect(repoOf(() => answer).requiresForm('11'), isTrue, reason: 'the next editor of this run');

      // The plugin is there: asked again within the hour. Nothing it leaves open changes what the forum said.
      answer = null;
      expect(await repo.probe('11'), isA<FormPostUnanswered>());
      expect(asked, 2);
      answer = (status: 200, data: _json('form_perm'));
      expect(await repo.probe('11'), isA<FormPostRefused>());
      answer = (status: 200, data: _music());
      expect(await repo.probe('11'), isA<FormPostAvailable>());
      expect(repo.requiresForm('11'), isTrue, reason: 'the form says so too');
    });

    test('forgotten once the plugin is gone or the forum no longer requires its form: nobody is kept from '
        'sending', () async {
      FormPostHttp? answer = (status: 200, data: {..._music(), 'guard': 0});
      final repo = repoOf(() => answer);
      final other = repoOf(() => answer, uid: 1000)..noteRequired('11');
      repo
        ..noteRequired('11')
        ..noteRequired('12');
      expect(await repo.probe('11'), isA<FormPostAvailable>());
      expect(repo.requiresForm('11'), isFalse, reason: 'the forum takes a thread without the form now');
      expect(repo.requiresForm('12'), isTrue, reason: 'another forum was not asked about');

      answer = (status: 200, data: '<p>插件不存在或已关闭</p>');
      expect(await repo.probe('11'), isA<FormPostAbsent>());
      expect(repo.requiresForm('12'), isFalse, reason: 'no plugin, nothing to require');
      expect(other.requiresForm('11'), isTrue, reason: 'said to another account');
    });
  });

  group('the editor', () {
    /// The editor of a new thread in a forum whose forms plugin answers [probe] each time it is asked, the forum's
    /// own form [postForm] (the post form of the app API without fields of other plugins, when null) and a thread
    /// posted with [write].
    ({PostEditBloc bloc, FormPostRepository forms}) editor(
      FormPostHttp? Function() probe, {
      Object? postForm,
      String write = 'write_v13_formpost_ok',
      int? Function()? uid,
    }) {
      final forms = FormPostRepository(
        currentUid: uid ?? () => 1001,
        get: (url) async => probe(),
        post: (url, body) async => null,
      );
      final bloc = PostEditBloc(
        postEditRepository: PostEditRepository.withTransport(
          currentUid: uid ?? () => 1001,
          getPage: (url) async => right(
            _response(
              postForm ??
                  {
                    ...jsonDecode(File('test/data/tsdmapp/post_v16_newthread.json').readAsStringSync())
                        as Map<String, dynamic>,
                    'uid': 1001,
                  },
            ),
          ),
          sendForm: (url, body) async => right(_response(_json(write))),
        ),
        formPostRepository: forms,
      );
      addTearDown(bloc.close);
      return (bloc: bloc, forms: forms);
    }

    Future<PostEditState> opened(PostEditBloc bloc) =>
        (bloc..add(const ThreadPubFetchInfoRequested(fid: '11'))).stream.firstWhere(
          (s) => s.status != PostEditStatus.loading,
        );

    /// The form asked again: the state while it is asked, and the one after.
    Future<(PostEditState, PostEditState)> askedAgain(PostEditBloc bloc) async {
      final states = bloc.stream.take(2).toList();
      bloc.add(const ThreadPubFormPostRequested(fid: '11'));
      final [asking, after] = await states;
      return (asking, after);
    }

    test(
      'opened: the form not answered leaves the question open; no plugin, a refusal or the form settle it',
      () async {
        for (final (answer, query, hasForm) in <(FormPostHttp?, FormPostQuery, bool)>[
          (null, FormPostQuery.unanswered, false),
          ((status: 503, data: null), FormPostQuery.unanswered, false),
          ((status: 200, data: '<html>站点维护中</html>'), FormPostQuery.unanswered, false),
          ((status: 404, data: null), FormPostQuery.settled, false),
          ((status: 200, data: {'ok': 0, 'code': 'off', 'error': '表单发帖已关闭'}), FormPostQuery.settled, false),
          ((status: 200, data: _json('form_perm')), FormPostQuery.settled, false),
          ((status: 200, data: _json('form_new_none')), FormPostQuery.settled, false),
          ((status: 200, data: _music()), FormPostQuery.settled, true),
        ]) {
          FormPostRepository.resetAbsence();
          final state = await opened(editor(() => answer).bloc);
          expect(state.status, PostEditStatus.editing, reason: '$answer');
          expect(state.formPostQuery, query, reason: '$answer');
          expect(state.formPost != null, hasForm, reason: '$answer');
        }
      },
    );

    test('opened on the web page of the form (no app API): the form of the plugin cannot be written there, nothing '
        'to ask again', () async {
      final state = await opened(editor(() => null, postForm: draftEditForm(uid: 1001)).bloc);
      expect(state.status, PostEditStatus.editing);
      expect(state.content?.form, isNull);
      expect(state.formPostQuery, FormPostQuery.settled);
    });

    test('the plugin throwing: no answer this time', () async {
      final state = await opened(editor(() => throw const FormatException('unexpected')).bloc);
      expect((state.status, state.formPostQuery), (PostEditStatus.editing, FormPostQuery.unanswered));
    });

    test('asked again: only the form changes, the editor is left as it is; nothing is sent meanwhile', () async {
      FormPostHttp? answer;
      final gate = Completer<void>();
      var asked = 0;
      final forms = FormPostRepository(
        currentUid: () => 1001,
        get: (url) async {
          if (++asked == 2) await gate.future;
          return answer;
        },
        post: (url, body) async => null,
      );
      var posted = 0;
      final bloc = PostEditBloc(
        postEditRepository: PostEditRepository.withTransport(
          currentUid: () => 1001,
          getPage: (url) async => right(
            _response({
              ...jsonDecode(File('test/data/tsdmapp/post_v16_newthread.json').readAsStringSync())
                  as Map<String, dynamic>,
              'uid': 1001,
            }),
          ),
          sendForm: (url, body) async {
            posted++;
            return right(_response(_json('write_v13_formpost_ok')));
          },
        ),
        formPostRepository: forms,
      );
      addTearDown(bloc.close);
      final before = await opened(bloc);
      expect(before.formPostQuery, FormPostQuery.unanswered);
      expect(bloc.canSubmit, isTrue, reason: 'the editor is usable while the form is unknown');

      final states = <PostEditState>[];
      final sub = bloc.stream.listen(states.add);
      addTearDown(sub.cancel);
      bloc.add(const ThreadPubFormPostRequested(fid: '11'));
      await Future<void>.delayed(Duration.zero);
      expect(states.single.formPostQuery, FormPostQuery.asking);
      expect(bloc.canSubmit, isFalse);
      // Neither sent nor asked a second time meanwhile.
      bloc
        ..add(const ThreadPubPostThread(_info))
        ..add(const ThreadPubFormPostRequested(fid: '11'));
      await Future<void>.delayed(Duration.zero);
      expect((posted, asked), (0, 2));

      answer = (status: 200, data: _music());
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(states, hasLength(2));
      final after = states.last;
      expect(after.formPostQuery, FormPostQuery.settled);
      expect(after.formPost?.templates.single.id, 1);
      expect(after.status, before.status);
      expect(identical(after.content, before.content), isTrue, reason: 'the form of the forum is not loaded again');
      expect(bloc.canSubmit, isTrue);
    });

    test('asked again: no answer keeps the question open; no plugin, a refusal or no form here settle it', () async {
      for (final (answer, query, said) in <(FormPostHttp?, FormPostQuery, String?)>[
        (null, FormPostQuery.unanswered, null),
        ((status: 503, data: null), FormPostQuery.unanswered, null),
        ((status: 404, data: null), FormPostQuery.settled, null),
        ((status: 200, data: _json('form_new_none')), FormPostQuery.settled, null),
        // The session ended: the member signs in and asks again; told in the plugin's words.
        ((status: 200, data: _json('form_login')), FormPostQuery.unanswered, _json('form_login')['error'] as String),
        ((status: 200, data: _json('form_perm')), FormPostQuery.settled, _json('form_perm')['error'] as String),
      ]) {
        FormPostRepository.resetAbsence();
        FormPostHttp? now;
        final bloc = editor(() => now).bloc;
        final before = await opened(bloc);
        now = answer;
        final (asking, after) = await askedAgain(bloc);
        expect(asking.formPostQuery, FormPostQuery.asking, reason: '$answer');
        expect(after.formPostQuery, query, reason: '$answer');
        expect(after.formPostRefusal, said, reason: '$answer');
        expect(after.formPost, isNull, reason: '$answer');
        expect((after.status, identical(after.content, before.content)), (PostEditStatus.editing, true));
      }
    });

    test('nothing to ask again once the question is settled', () async {
      var asked = 0;
      final bloc = editor(() {
        asked++;
        return (status: 200, data: _json('form_new_none'));
      }).bloc;
      expect((await opened(bloc)).formPostQuery, FormPostQuery.settled);
      bloc.add(const ThreadPubFormPostRequested(fid: '11'));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(asked, 1);
      expect(bloc.state.formPostQuery, FormPostQuery.settled);
    });

    test('refused for lack of the form: remembered, and the form is asked for, also where it was taken as '
        'absent', () async {
      for (final atOpen in <FormPostHttp?>[null, (status: 404, data: null)]) {
        FormPostRepository.resetAbsence();
        final (:bloc, :forms) = editor(() => atOpen, write: 'write_v13_formpost_nofp');
        await opened(bloc);
        expect(forms.requiresForm('11'), isFalse);
        bloc.add(const ThreadPubPostThread(_info));
        final refused = await bloc.stream.firstWhere((s) => s.status == PostEditStatus.failedToUpload);
        expect(refused.errorText, _required);
        expect(refused.formPostQuery, FormPostQuery.unanswered, reason: '$atOpen');
        expect(forms.requiresForm('11'), isTrue, reason: '$atOpen');
        expect(bloc.canSubmit, isTrue);
      }
    });

    test('refused for lack of the form with the form of the plugin in the editor: nothing to ask again', () async {
      final (:bloc, :forms) = editor(
        () => (status: 200, data: _json('form_new_booktag')..['uid'] = 1001),
        write: 'write_v13_formpost_nofp',
      );
      expect((await opened(bloc)).formPost, isNotNull);
      bloc.add(const ThreadPubPostThread(_info));
      final refused = await bloc.stream.firstWhere((s) => s.status == PostEditStatus.failedToUpload);
      expect(refused.formPostQuery, FormPostQuery.settled);
      expect(refused.offersBrowser, isTrue, reason: 'the website, as before');
    });

    test('another refusal of the forum: the question stays as it was', () async {
      final (:bloc, :forms) = editor(() => (status: 404, data: null), write: 'write_v13_formpost_error');
      await opened(bloc);
      bloc.add(const ThreadPubPostThread(_info));
      final refused = await bloc.stream.firstWhere((s) => s.status == PostEditStatus.failedToUpload);
      expect(refused.formPostQuery, FormPostQuery.settled);
      expect(forms.requiresForm('11'), isFalse);
    });

    test('the account changed while the form was asked again: nothing of the form is taken', () async {
      var uid = 1001;
      final gate = Completer<void>();
      var asked = 0;
      final forms = FormPostRepository(
        currentUid: () => uid,
        get: (url) async {
          if (++asked == 2) {
            await gate.future;
            return (status: 200, data: _music());
          }
          return null;
        },
        post: (url, body) async => null,
      );
      final bloc = PostEditBloc(
        postEditRepository: PostEditRepository.withTransport(
          currentUid: () => 1001,
          getPage: (url) async => right(
            _response({
              ...jsonDecode(File('test/data/tsdmapp/post_v16_newthread.json').readAsStringSync())
                  as Map<String, dynamic>,
              'uid': 1001,
            }),
          ),
          sendForm: (url, body) async => left(HttpRequestFailedException(502)),
        ),
        formPostRepository: forms,
      );
      addTearDown(bloc.close);
      await opened(bloc);
      bloc.add(const ThreadPubFormPostRequested(fid: '11'));
      await Future<void>.delayed(Duration.zero);
      uid = 1000;
      gate.complete();
      final after = await bloc.stream.firstWhere((s) => s.formPostQuery != FormPostQuery.asking);
      expect(after.status, PostEditStatus.identityChanged);
      expect(after.formPost, isNull);
    });
  });
}
