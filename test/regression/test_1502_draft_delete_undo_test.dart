/// A local draft deleted by one tap can be taken back (reply-3): the bin of the list of drafts and the "捨棄" of the
/// banner offering a draft (the reply box, the editor of a thread) say "草稿已刪除" with "復原".
///
/// * the list: the draft comes back, written at the undo; something written for its target meanwhile stays and the
///   draft is kept aside beside it; the undo still works once the list is left;
/// * the banner: the draft is stored and offered again; the message stands above the keyboard; something written in
///   the editor meanwhile stays (in the editor and stored) and the draft is kept aside, offered; once the editor of
///   the thread is left, the draft is stored all the same; a message already on screen (a failure with its action)
///   is not taken away, the discard is told after it;
/// * the cross-device sync: a draft taken back after the forum recorded its deletion is not deleted again by that
///   record, it goes to the forum again.
///
/// Synthetic data, no real account or forum.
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
import 'package:rxdart/rxdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/local_draft/view/local_draft_page.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/view/post_edit_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/sync/models/sync_document.dart';
import 'package:tsdm_client/features/sync/repository/sync_api.dart';
import 'package:tsdm_client/features/sync/repository/sync_local_store.dart';
import 'package:tsdm_client/features/sync/repository/sync_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/reply_bar/bloc/reply_bloc.dart';
import 'package:tsdm_client/widgets/reply_bar/models/reply_types.dart';
import 'package:tsdm_client/widgets/reply_bar/reply_bar.dart';
import 'package:tsdm_client/widgets/reply_bar/repository/reply_repository.dart';

const _uid = 1000;
const _alice = UserLoginInfo(username: 'Alice', uid: _uid);

const _screen = Size(420, 900);
const _keyboard = 300.0;

/// The reply to the thread of the tests, and a new thread in forum 7.
final _reply = LocalDraftKey.threadReply('9600001');
final _thread = LocalDraftKey.newThread('7');

const _parameters = ReplyParameters(
  fid: '2',
  tid: '9600001',
  postTime: '1700000000',
  formHash: 'XXXXXXXX',
  subject: '',
  viewerUid: _uid,
);

/// The form of a new thread in forum 7 as the plugin answers it, for Alice.
Map<String, dynamic> _newThreadForm() =>
    (jsonDecode(File('test/data/tsdmapp/post_v16_newthread.json').readAsStringSync()) as Map<String, dynamic>)
      ..['uid'] = _uid
      ..['formhash'] = 'XXXXXXXX';

/// The forum: answers every request through [answer].
final class _Forum implements HttpClientAdapter {
  _Forum(this.answer);

  Object Function(RequestOptions options) answer;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode(answer(options)),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );

  @override
  void close({bool force = false}) {}
}

/// The forum's side of the sync: the document it holds, written by every push.
final class _SyncForum implements SyncApi {
  SyncPullAnswer pullAnswer = const SyncPulled(updated: 0, data: null, formhash: 'XXXXXXXX', uid: _uid);

  @override
  Future<SyncPullAnswer> pull(int uid) async => pullAnswer;

  @override
  Future<SyncPushAnswer> push(
    int uid, {
    required String data,
    required int baseUpdated,
    required String formhash,
  }) async {
    final updated = baseUpdated + 1;
    pullAnswer = SyncPulled(updated: updated, data: data, formhash: 'XXXXXXXX', uid: _uid);
    return SyncPushed(updated);
  }

  /// The drafts of the document the forum holds.
  Map<String, Map<String, dynamic>> get drafts => SyncDocument.parse((pullAnswer as SyncPulled).data).items('drafts');
}

final class _Auth extends Fake implements AuthenticationRepository {
  final _status = BehaviorSubject<AuthStatus>.seeded(const AuthStatusAuthed(_alice));

  @override
  int? get effectiveCurrentUid => _uid;

  @override
  Stream<AuthStatus> get status => _status.stream;

  @override
  Future<void> dispose() => _status.close();
}

Finder _banner() => find.byKey(const ValueKey('draft-offer-banner'));

Finder _deleted() => find.text(t.localDraft.deleted);

Finder _undo() => find.widgetWithText(SnackBarAction, t.localDraft.undo);

void main() {
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late LocalDraftStore drafts;
  late _Forum forum;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  setUp(() async {
    TsdmAppApi.reset();
    db = AppDatabase(NativeDatabase.memory());
    storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    drafts = LocalDraftStore.memory();
    forum = _Forum((o) => throw StateError('unexpected request: ${o.method} ${o.uri}'));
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
  });

  tearDown(() async {
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  group('the list of drafts', () {
    late AuthenticationRepository auth;

    setUp(() => auth = AuthenticationRepository(user: _alice));
    tearDown(() => auth.dispose());

    Future<void> pumpList(WidgetTester tester, {Widget? home}) async {
      await tester.pumpWidget(
        TranslationProvider(
          child: RepositoryProvider<AuthenticationRepository>.value(
            value: auth,
            child: MaterialApp(scaffoldMessengerKey: snackbarKey, home: home ?? const LocalDraftPage()),
          ),
        ),
      );
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
    }

    Finder bin(LocalDraftKey key) => find.byKey(ValueKey('local-draft-delete-${key.value}'));

    testWidgets('the bin says so with "復原": the draft comes back, written at the undo', (tester) async {
      final draft = LocalDraft(key: _reply, body: '刪錯的回覆', updatedAt: DateTime(2026, 10, 23, 10));
      drafts
        ..save(_uid, draft)
        ..save(_uid, LocalDraft(key: _thread, body: '新帖內文', subject: '新帖標題', updatedAt: DateTime(2026, 10, 23, 11)));
      await _wait(tester, drafts.pendingWrites);
      await pumpList(tester);
      expect(find.textContaining('刪錯的回覆'), findsOneWidget);

      await tester.tap(bin(_reply));
      await tester.pumpAndSettle();
      await _io(tester);
      expect(find.textContaining('刪錯的回覆'), findsNothing);
      expect([for (final d in await _wait(tester, drafts.list(_uid))) d.key], [_thread]);
      expect(_deleted(), findsOneWidget);
      expect(_undo(), findsOneWidget);

      final undoneAt = DateTime.now();
      await tester.tap(_undo());
      await tester.pumpAndSettle();
      await _io(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('刪錯的回覆'), findsOneWidget, reason: 'listed again');
      final back = await _wait(tester, drafts.load(_uid, _reply));
      expect(back?.body, draft.body);
      // A deletion the sync recorded meanwhile is stamped before the undo: it must not win over the draft.
      expect(back!.updatedAt.isBefore(undoneAt), isFalse, reason: 'written at the undo, not at its old time');
      expect(back.key.isBackup, isFalse);
      await _unpump(tester);
    });

    testWidgets('written for the target meanwhile: that stays, the draft taken back is kept aside beside it', (
      tester,
    ) async {
      drafts.save(_uid, LocalDraft(key: _reply, body: '刪錯的回覆', updatedAt: DateTime(2026, 10, 23, 10)));
      await _wait(tester, drafts.pendingWrites);
      await pumpList(tester);
      await tester.tap(bin(_reply));
      await tester.pumpAndSettle();
      await _io(tester);

      // The editor of the thread (or another device) writes for the same target before the undo.
      drafts.save(_uid, LocalDraft(key: _reply, body: '之後寫的回覆', updatedAt: DateTime.now()));
      await _io(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('之後寫的回覆'), findsOneWidget);

      await tester.tap(_undo());
      await tester.pumpAndSettle();
      await _io(tester);
      await tester.pumpAndSettle();
      final listed = await _wait(tester, drafts.list(_uid));
      expect(listed, hasLength(2));
      expect((await _wait(tester, drafts.load(_uid, _reply)))?.body, '之後寫的回覆', reason: 'not written over');
      final aside = listed.singleWhere((d) => d.key.isBackup);
      expect(aside.key.target, _reply);
      expect(aside.body, '刪錯的回覆');
      expect(find.textContaining('之後寫的回覆'), findsOneWidget);
      expect(find.textContaining('刪錯的回覆'), findsOneWidget);
      expect(find.textContaining(t.localDraft.older), findsOneWidget, reason: 'listed as an earlier version');
      await _unpump(tester);
    });

    testWidgets('the list left before the undo: the draft comes back all the same', (tester) async {
      drafts.save(_uid, LocalDraft(key: _reply, body: '刪錯的回覆', updatedAt: DateTime(2026, 10, 23, 10)));
      await _wait(tester, drafts.pendingWrites);
      await pumpList(
        tester,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LocalDraftPage())),
                child: const Text('草稿列表'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('草稿列表'));
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      await tester.tap(bin(_reply));
      await tester.pumpAndSettle();
      await _io(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(LocalDraftPage), findsNothing);
      expect(_undo(), findsOneWidget, reason: 'the message stays on the page below');

      await tester.tap(_undo());
      await tester.pumpAndSettle();
      await _io(tester);
      expect((await _wait(tester, drafts.load(_uid, _reply)))?.body, '刪錯的回覆');
      await _unpump(tester);
    });
  });

  group('the banner of the reply box', () {
    late AuthenticationRepository auth;
    late ReplyBloc bloc;
    late ReplyBarController controller;

    Future<void> pumpBar(WidgetTester tester) async {
      tester.view
        ..physicalSize = _screen
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      auth = AuthenticationRepository(user: _alice);
      controller = ReplyBarController();
      bloc = ReplyBloc(replyRepository: const ReplyRepository())
        ..add(const ReplyParametersUpdated(_parameters))
        ..add(const ReplyThreadClosed(closed: false));
      addTearDown(() async {
        await bloc.close();
        await auth.dispose();
      });
      await tester.pumpWidget(
        RepositoryProvider<AuthenticationRepository>.value(
          value: auth,
          child: RepositoryProvider<ReplyRepository>(
            create: (_) => const ReplyRepository(),
            child: BlocProvider<ReplyBloc>.value(
              value: bloc,
              child: TranslationProvider(
                child: MaterialApp(
                  scaffoldMessengerKey: snackbarKey,
                  home: Scaffold(
                    resizeToAvoidBottomInset: false,
                    appBar: AppBar(title: const Text('帖子')),
                    body: const Center(child: Text('thread page')),
                    bottomNavigationBar: ReplyBar(controller: controller, replyType: ReplyTypes.thread),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
    }

    BBCodeEditorController editorOf(WidgetTester tester) =>
        tester.widget<RichEditor>(find.byType(RichEditor)).controller;

    testWidgets('"捨棄" says so with "復原": the draft is stored and offered again', (tester) async {
      drafts.save(_uid, LocalDraft(key: _reply, body: '捨棄前的回覆', updatedAt: DateTime(2026, 10, 23, 10)));
      await _wait(tester, drafts.pendingWrites);
      await pumpBar(tester);
      expect(_banner(), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('draft-offer-discard')));
      await tester.pumpAndSettle();
      await _io(tester);
      expect(_banner(), findsNothing);
      expect(await _wait(tester, drafts.list(_uid)), isEmpty, reason: 'discarded at once');
      expect(_deleted(), findsOneWidget);

      final undoneAt = DateTime.now();
      await tester.tap(_undo());
      await tester.pumpAndSettle();
      await _io(tester);
      await tester.pumpAndSettle();
      final back = await _wait(tester, drafts.load(_uid, _reply));
      expect(back?.body, '捨棄前的回覆');
      expect(back!.updatedAt.isBefore(undoneAt), isFalse, reason: 'written at the undo');
      expect(_banner(), findsOneWidget, reason: 'offered again');

      await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
      await tester.pumpAndSettle();
      expect(controller.showingEditor, isTrue);
      expect(editorOf(tester).toForumBBCode(), '捨棄前的回覆');
      await _unpump(tester);
    });

    testWidgets('in the editor, the keyboard up: the message above it; written meanwhile, that stays', (tester) async {
      drafts.save(_uid, LocalDraft(key: _reply, body: '捨棄前的回覆', updatedAt: DateTime(2026, 10, 23, 10)));
      await _wait(tester, drafts.pendingWrites);
      await pumpBar(tester);
      // The box tapped while the draft is offered: the editor opens, the offer in it, the keyboard up.
      await tester.tap(find.byKey(const ValueKey('reply-bar-field')));
      await tester.pumpAndSettle();
      expect(find.byType(RichEditor), findsOneWidget);
      expect(tester.testTextInput.isVisible, isTrue);
      tester.view.viewInsets = const FakeViewPadding(bottom: _keyboard);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(_banner(), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('draft-offer-discard')));
      await tester.pumpAndSettle();
      expect(_deleted(), findsOneWidget);
      expect(
        tester.getRect(_deleted()).bottom,
        lessThanOrEqualTo(_screen.height - _keyboard),
        reason: 'the message is not drawn under the keyboard',
      );

      // Written in the editor before the undo, and stored for the target.
      editorOf(tester).insertBBCode('之後寫的回覆');
      await tester.pump();
      drafts.flushAll();
      await _io(tester);
      expect((await _wait(tester, drafts.load(_uid, _reply)))?.body, '之後寫的回覆');

      await tester.tap(_undo());
      await tester.pumpAndSettle();
      await _io(tester);
      await tester.pumpAndSettle();
      expect(editorOf(tester).toForumBBCode(), '之後寫的回覆', reason: 'the editor keeps what it holds');
      final listed = await _wait(tester, drafts.list(_uid));
      expect(listed, hasLength(2));
      expect(listed.singleWhere((d) => d.key == _reply).body, '之後寫的回覆', reason: 'not written over');
      final aside = listed.singleWhere((d) => d.key.isBackup);
      expect(aside.key.target, _reply);
      expect(aside.body, '捨棄前的回覆');
      expect(_banner(), findsOneWidget, reason: 'offered again, from aside');
      expect(find.descendant(of: _banner(), matching: find.textContaining('捨棄前的回覆')), findsOneWidget);
      await _unpump(tester);
    });

    testWidgets('a message on screen stays with its action: "草稿已刪除" comes after it, its undo still works', (
      tester,
    ) async {
      drafts.save(_uid, LocalDraft(key: _reply, body: '捨棄前的回覆', updatedAt: DateTime(2026, 10, 23, 10)));
      await _wait(tester, drafts.pendingWrites);
      await pumpBar(tester);
      expect(_banner(), findsOneWidget);
      // The page tells that the reply sent may be on the forum already, with the way to look before sending it again
      // (the editor of a thread: the forum's refusal, with the way to the website).
      var checked = 0;
      showSnackBar(
        context: tester.element(_banner()),
        message: t.threadPage.replyMaybeSent,
        action: SnackBarAction(label: t.threadPage.refreshToCheck, onPressed: () => checked++),
      );
      await tester.pumpAndSettle();
      expect(find.text(t.threadPage.replyMaybeSent), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('draft-offer-discard')));
      await tester.pumpAndSettle();
      await _io(tester);
      expect(_banner(), findsNothing);
      expect(await _wait(tester, drafts.list(_uid)), isEmpty, reason: 'discarded at once');
      expect(find.text(t.threadPage.replyMaybeSent), findsOneWidget, reason: 'the message shown stays');
      final refresh = find.widgetWithText(SnackBarAction, t.threadPage.refreshToCheck);
      expect(refresh, findsOneWidget, reason: 'with its action');
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(checked, 1);

      expect(_deleted(), findsOneWidget, reason: 'the discard is told next');
      await tester.tap(_undo());
      await tester.pumpAndSettle();
      await _io(tester);
      await tester.pumpAndSettle();
      expect((await _wait(tester, drafts.load(_uid, _reply)))?.body, '捨棄前的回覆');
      expect(_banner(), findsOneWidget, reason: 'offered again');
      await _unpump(tester);
    });
  });

  group('the banner of the editor of a thread', () {
    late SettingsBloc settingsBloc;
    late AuthenticationRepository auth;

    setUp(() {
      settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
      auth = AuthenticationRepository(user: _alice);
    });
    tearDown(() async {
      await settingsBloc.close();
      await auth.dispose();
    });

    Future<GoRouter> pumpEditor(WidgetTester tester) async {
      forum.answer = (o) => o.method == 'GET' ? _newThreadForm() : throw StateError('no post');
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('below the editor')),
            routes: [
              GoRoute(
                path: 'edit',
                builder: (_, _) => const PostEditPage(editType: PostEditType.newThread, fid: '7', tid: null, pid: null),
              ),
            ],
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
      unawaited(router.push('/edit'));
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      return router;
    }

    testWidgets('"捨棄" says so with "復原": offered again; the editor left before the undo, stored all the same', (
      tester,
    ) async {
      final draft = LocalDraft(
        key: _thread,
        body: '捨棄前的內文',
        subject: '捨棄前的標題',
        updatedAt: DateTime(2026, 10, 23, 10),
      );
      drafts.save(_uid, draft);
      await _wait(tester, drafts.pendingWrites);
      await pumpEditor(tester);
      expect(_banner(), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('draft-offer-discard')));
      await tester.pumpAndSettle();
      await _io(tester);
      expect(_banner(), findsNothing);
      expect(await _wait(tester, drafts.list(_uid)), isEmpty);
      await tester.tap(_undo());
      await tester.pumpAndSettle();
      await _io(tester);
      await tester.pumpAndSettle();
      expect(_banner(), findsOneWidget, reason: 'offered again');
      expect((await _wait(tester, drafts.load(_uid, _thread)))?.subject, '捨棄前的標題');

      // Discarded again, then the editor is left (nothing typed: it goes without asking) before the undo.
      await tester.tap(find.byKey(const ValueKey('draft-offer-discard')));
      await tester.pumpAndSettle();
      await _io(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('below the editor'), findsOneWidget);
      expect(find.byType(PostEditPage), findsNothing);
      await tester.tap(_undo());
      await tester.pumpAndSettle();
      await _io(tester);
      final back = await _wait(tester, drafts.load(_uid, _thread));
      expect(back?.subject, '捨棄前的標題');
      expect(back?.body, '捨棄前的內文');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });
  });

  test('the sync: a draft taken back after the forum recorded its deletion is not deleted again by it', () async {
    final remote = _SyncForum();
    final blocks = UserBlockRepository(storage);
    final auth = _Auth();
    addTearDown(() async {
      await auth.dispose();
      await blocks.dispose();
    });
    late DateTime now;
    final sync = SyncRepository(
      api: remote,
      store: StorageSyncLocalStore(storage: storage, settings: settings, blocks: blocks, authentication: auth),
      enabled: () => true,
      now: () => now,
    );
    final draft = LocalDraft(
      key: _reply,
      body: '刪掉又復原的回覆',
      updatedAt: DateTime.now().subtract(const Duration(hours: 1)),
    );
    drafts.save(_uid, draft);

    // Synced: the forum holds it.
    now = DateTime.now().subtract(const Duration(minutes: 30));
    expect(await sync.pull(_uid), SyncOutcome.pushed);
    expect(remote.drafts[_reply.value]?['body'], draft.body);

    // Deleted here: the next run records the deletion, stamped then.
    drafts.delete(_uid, _reply);
    now = DateTime.now().subtract(const Duration(minutes: 1));
    expect(await sync.pull(_uid), SyncOutcome.pushed);
    expect(SyncDocument.isDeleted(remote.drafts[_reply.value]!), isTrue);

    // Taken back, as the "復原" of the list and of the banner do.
    expect((await drafts.restoreDeleted(_uid, draft))?.body, draft.body);
    now = DateTime.now();
    final outcome = await sync.pull(_uid);
    expect((await drafts.load(_uid, _reply))?.body, draft.body, reason: 'not deleted by the record of the deletion');
    expect(remote.drafts[_reply.value]?['body'], draft.body, reason: 'the forum holds it again');
    expect(outcome, SyncOutcome.pushed);
  });
}

/// A few frames with real time in between, for the database and the stores.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

/// Let the queued work of the drafts store (in memory, on microtasks) and the frames it causes finish.
Future<void> _io(WidgetTester tester) async {
  await _wait(tester, getIt.get<LocalDraftStore>().pendingWrites);
  await tester.pump();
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

/// Take the page down and let the timers of its indicators and of the message run out.
Future<void> _unpump(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await _io(tester);
  await tester.pump(const Duration(seconds: 5));
}
