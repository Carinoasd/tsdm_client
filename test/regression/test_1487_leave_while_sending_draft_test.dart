/// The editor of a new thread left while the thread is being sent ("still sending: leave anyway?"): the forum's answer
/// that comes after the page is gone still decides the local draft, as the editor promises. Taken, it goes; no answer
/// (the forum may have taken it), it stays, marked as maybe sent; refused, it stays as it was.
///
/// The same for an edit, of a post or of a draft thread published: taken after the page was left, its local draft goes
/// (it stayed, unmarked, and the next edit of the post offered to restore it over the post as the forum has it).
///
/// The page asks which account the editor is of each time it checks (before and after a request): once the page is
/// gone, the account is still known, so the answer is read and the draft handled.
///
/// The forum's answers of test/data/tsdmapp behind a fake forum (Alice, uid 1031, forum 7); nothing leaves the test.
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
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/post/models/models.dart';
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

const _alice = UserLoginInfo(username: 'Alice', uid: 1031);

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/tsdmapp/$name.json').readAsStringSync()) as Map<String, dynamic>;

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

/// The forum's answer of the edit of [page] taken: its post in its thread.
ResponseBody Function(RequestOptions options) _edited(PostEditPage page) =>
    (_) => _jsonBody({
      'ok': 1,
      'api': 1,
      'uid': 1031,
      'type': 'result',
      'schema': 13,
      'kind': 'redirect',
      'message': '',
      'message_key': 'post_edit_succeed',
      'url': 'forum.php?mod=viewthread&tid=${page.tid}&page=1#pid${page.pid}',
      'login': 0,
    });

/// The forum's answer of a thread posted: thread 9300009.
ResponseBody _posted(RequestOptions options) => _jsonBody({
  'ok': 1,
  'api': 1,
  'uid': 1031,
  'type': 'result',
  'schema': 13,
  'kind': 'redirect',
  'message': '',
  'message_key': 'post_newthread_succeed',
  'url': 'forum.php?mod=viewthread&tid=9300009&extra=',
  'login': 0,
});

/// No answer in time, as dio tells it.
ResponseBody _timeout(RequestOptions options) =>
    throw DioException.receiveTimeout(timeout: options.receiveTimeout ?? Duration.zero, requestOptions: options);

/// The forum's refusal: the interval between two posts.
ResponseBody _refused(RequestOptions options) => _jsonBody({
  'ok': 1,
  'api': 1,
  'uid': 1031,
  'type': 'result',
  'schema': 13,
  'kind': 'message',
  'message': '抱歉，您兩次發表間隔少於 15 秒，請稍候再發表',
  'message_key': 'post_flood_ctrl',
  'url': '',
  'login': 0,
});

/// The fake forum: the new thread form of forum 7 (no forms plugin) and the edit form of [editForm], the thread or the
/// edit sent answered as [write] tells once [gate] lets it through.
final class _Forum implements HttpClientAdapter {
  /// The threads and the edits sent.
  int posts = 0;

  /// The post form of an edit: `post_v16_[editForm].json`, without the fields of the forms plugin's tags (those
  /// are the plugin's to post, asked for a new thread only).
  String editForm = 'edit_first';

  /// The thread sent is answered once it completes.
  final gate = Completer<void>();

  /// The forum's answer to the thread sent.
  ResponseBody Function(RequestOptions options) write = _posted;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final query = options.uri.queryParameters;
    if (requestStream != null) await requestStream.drain<void>();
    if (options.method == 'GET') {
      if (query['mod'] == 'post' && query['action'] == 'edit') {
        return _jsonBody({..._json('post_v16_$editForm'), 'hook_fields': <Object?>[]});
      }
      if (query['mod'] == 'post') return _jsonBody({..._json('post_v16_newthread'), 'hook_fields': <Object?>[]});
      // No forms plugin: the 404 of its file.
      return _page('<html><body>404 Not Found</body></html>', 404);
    }
    if (query['mod'] == 'post') {
      posts++;
      await gate.future;
      return write(options);
    }
    return _page('<html><body>404 Not Found</body></html>', 404);
  }

  @override
  void close({bool force = false}) {}
}

/// [future], once the frames let it complete (the work of the page runs in the fake time of the test).
Future<T> _wait<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  late T value;
  unawaited(
    future.then((v) {
      value = v;
      done = true;
    }),
  );
  for (var i = 0; i < 50 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(done, isTrue, reason: 'the store answered');
  return value;
}

/// Real time for the fake forum to answer, and the frames meanwhile.
Future<void> _run(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

BBCodeEditorController _editor(WidgetTester tester) => tester.widget<RichEditor>(find.byType(RichEditor)).controller;

final _key = LocalDraftKey.newThread('7');

/// What the edits add to the post.
const _edit = '，編輯時補上的一句';

void main() {
  late AppDatabase db;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;
  late LocalDraftStore drafts;
  late _Forum forum;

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
    drafts = LocalDraftStore.memory();
    forum = _Forum();
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<LocalDraftStore>(drafts)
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

  /// Open [page] over a page below it.
  Future<void> open(WidgetTester tester, PostEditPage page) async {
    tester.view
      ..physicalSize = const Size(1000, 4000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = AuthenticationRepository(user: _alice);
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
          builder: (_, _) => page,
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
        pathParameters: {'editType': '${page.editType.index}', 'fid': page.fid},
      ),
    );
    await _run(tester);
    await tester.pumpAndSettle();
  }

  /// Open the editor of a new thread in forum 7, write a thread and send it; the forum holds its answer.
  Future<void> sendAndHold(WidgetTester tester) async {
    await open(tester, const PostEditPage(editType: PostEditType.newThread, fid: '7', tid: null, pid: null));
    await tester.enterText(
      find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題'),
      '新番討論',
    );
    _editor(tester)
      ..moveCursorToEnd()
      ..insertTextAtCursor('寫好的內文，夠長了');
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _run(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('確定').last);
    await _run(tester);
    expect(forum.posts, 1, reason: 'sent, its answer held');
  }

  /// Open [page], the edit of post 9700001 or of draft thread 9600005, change its post and send it (a draft thread
  /// published, confirmed); the forum holds its answer.
  Future<void> editAndHold(WidgetTester tester, PostEditPage page) async {
    await open(tester, page);
    _editor(tester)
      ..moveCursorToEnd()
      ..insertTextAtCursor(_edit);
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _run(tester);
    if (page.editType == PostEditType.editDraft) {
      // Publishing a draft thread is confirmed first.
      await tester.pumpAndSettle();
      await tester.tap(find.text('確定').last);
      await _run(tester);
    }
    expect(forum.posts, 1, reason: 'sent, its answer held');
  }

  /// The back button while sending: asked, and left. What was written is kept as the local draft of [key].
  Future<LocalDraft?> leave(WidgetTester tester, {LocalDraftKey? key}) async {
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('仍在送出，離開後無法得知結果，確定離開？'), findsOneWidget);
    await tester.tap(find.text('確定').last);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(PostEditPage), findsNothing);
    expect(find.text('below the editor'), findsOneWidget);
    await _wait(tester, drafts.pendingWrites);
    final kept = await _wait(tester, drafts.load(1031, key ?? _key));
    expect(kept?.maybeSent, isFalse);
    return kept;
  }

  /// The forum answers the thread or the edit sent, the page gone: the local draft of [key] then.
  Future<LocalDraft?> answer(WidgetTester tester, {LocalDraftKey? key}) async {
    forum.gate.complete();
    await _run(tester);
    await _wait(tester, drafts.pendingWrites);
    final draft = await _wait(tester, drafts.load(1031, key ?? _key));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
    return draft;
  }

  testWidgets('taken after the page was left: the local draft goes', (tester) async {
    await sendAndHold(tester);
    expect((await leave(tester))?.subject, '新番討論', reason: 'what was written is kept when the page goes');
    expect(await answer(tester), isNull);
  });

  testWidgets('no answer after the page was left: the local draft stays, marked as maybe sent', (tester) async {
    forum.write = _timeout;
    await sendAndHold(tester);
    expect((await leave(tester))?.subject, '新番討論');
    final draft = await answer(tester);
    expect(draft?.subject, '新番討論');
    expect(draft?.maybeSent, isTrue);
  });

  testWidgets('refused after the page was left: the local draft stays as it was', (tester) async {
    forum.write = _refused;
    await sendAndHold(tester);
    expect((await leave(tester))?.subject, '新番討論');
    final draft = await answer(tester);
    expect(draft?.subject, '新番討論');
    expect(draft?.maybeSent, isFalse);
  });

  group('an edit', () {
    for (final (what, page) in [
      ('of a post', const PostEditPage(editType: PostEditType.editPost, fid: '2', tid: '9600001', pid: '9700001')),
      (
        'of a draft thread, published',
        const PostEditPage(editType: PostEditType.editDraft, fid: '2', tid: '9600005', pid: '9700007'),
      ),
    ]) {
      final key = LocalDraftKey.edit(page.pid!);

      testWidgets('$what, taken after the page was left: the local draft goes', (tester) async {
        forum
          ..editForm = page.editType == PostEditType.editDraft ? 'edit_draft' : 'edit_first'
          ..write = _edited(page);
        await editAndHold(tester, page);
        expect((await leave(tester, key: key))?.body, contains(_edit), reason: 'the edit is kept when the page goes');
        expect(await answer(tester, key: key), isNull, reason: 'taken: nothing to restore over the post next time');
      });
    }

    testWidgets('no answer after the page was left: the local draft stays, marked as maybe sent', (tester) async {
      forum.write = _timeout;
      final key = LocalDraftKey.edit('9700001');
      await editAndHold(
        tester,
        const PostEditPage(editType: PostEditType.editPost, fid: '2', tid: '9600001', pid: '9700001'),
      );
      await leave(tester, key: key);
      final draft = await answer(tester, key: key);
      expect(draft?.body, contains(_edit));
      expect(draft?.maybeSent, isTrue);
    });
  });
}
