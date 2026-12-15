/// Restoring an earlier version of a local draft (one kept aside, listed as "較早的版本") puts its text in place of the
/// draft of its target: the draft that held the target is kept aside first, as every other draft replaced is.
///
/// * Through the pages: the list of drafts, the earlier version opened, offered by the reply box of its thread,
///   restored and typed on: the draft that held the thread is kept aside, and the list shows both.
/// * The copy is that draft as it was (its text, its title, its settings, the read permission and the price too),
///   stamped with its own time ([LocalDraftKey.backupAt]), a millisecond later while that key holds another draft; it
///   is the draft of the restored version's own target (a floor's, restored in the reply box of the thread).
/// * No copy when that draft holds the same as the version restored, or as what the editor held (kept aside by the
///   restore already); the same step again leaves one copy.
/// * Not restored: something else typed while the earlier version is offered in place of that draft, or after it was
///   discarded, takes the target; that draft is kept aside before, once (also when the version is restored later).
///
/// Synthetic accounts and texts only: nothing reaches a forum.
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/local_draft/utils/draft_autosaver.dart';
import 'package:tsdm_client/features/local_draft/view/local_draft_page.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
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
import 'package:tsdm_client/widgets/reply_bar/bloc/reply_bloc.dart';
import 'package:tsdm_client/widgets/reply_bar/models/reply_types.dart';
import 'package:tsdm_client/widgets/reply_bar/reply_bar.dart';
import 'package:tsdm_client/widgets/reply_bar/repository/reply_repository.dart';

const _uid = 1000;
const _alice = UserLoginInfo(username: 'Alice', uid: _uid);
const _tid = '9600001';

final _reply = LocalDraftKey.threadReply(_tid);
final _thread = LocalDraftKey.newThread('7');

/// When the draft of the target was written, and the earlier version of it.
final _laterAt = DateTime(2026, 12, 2, 10);
final _earlierAt = DateTime(2026, 12, 1, 10);

/// No forum: nothing these pages do asks it anything.
final class _NoForum implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw StateError('unexpected request: ${options.method} ${options.uri}');

  @override
  void close({bool force = false}) {}
}

/// The page of thread [tid] as far as its reply box goes: the app's reply bar, written with [controller].
class _ThreadPage extends StatefulWidget {
  const _ThreadPage({required this.tid, required this.controller});

  final String tid;
  final ReplyBarController controller;

  @override
  State<_ThreadPage> createState() => _ThreadPageState();
}

class _ThreadPageState extends State<_ThreadPage> {
  late final ReplyBloc _bloc = ReplyBloc(replyRepository: const ReplyRepository())
    ..add(
      ReplyParametersUpdated(
        ReplyParameters(
          fid: '2',
          tid: widget.tid,
          postTime: '1700000000',
          formHash: 'XXXXXXXX',
          subject: '',
          viewerUid: _uid,
        ),
      ),
    )
    ..add(const ReplyThreadClosed(closed: false));

  @override
  void dispose() {
    unawaited(_bloc.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepositoryProvider<ReplyRepository>(
    create: (_) => const ReplyRepository(),
    child: BlocProvider<ReplyBloc>.value(
      value: _bloc,
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        appBar: AppBar(title: const Text('帖子')),
        body: const Center(child: Text('thread page')),
        bottomNavigationBar: ReplyBar(controller: widget.controller, replyType: ReplyTypes.thread),
      ),
    ),
  );
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  group('through the pages', () {
    late AppDatabase db;
    late SettingsRepository settings;
    late LocalDraftStore drafts;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      final storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      drafts = LocalDraftStore.memory();
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerSingleton<LocalDraftStore>(drafts)
        ..registerSingleton<RecentEmojiStore>(RecentEmojiStore.memory())
        ..registerFactory<NetClientProvider>(
          () =>
              NetClientProvider.buildNoCookie(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = _NoForum()),
        );
      await settings.init();
    });

    tearDown(() async {
      await getIt.reset();
      await settings.dispose();
      await db.close();
    });

    /// The list of drafts of Alice, the page of a thread opened from it with the reply box of [bar].
    Future<GoRouter> pumpPages(WidgetTester tester, ReplyBarController bar) async {
      tester.view
        ..physicalSize = const Size(420, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final auth = AuthenticationRepository(user: _alice);
      addTearDown(auth.dispose);
      final router = GoRouter(
        initialLocation: ScreenPaths.localDrafts,
        routes: [
          GoRoute(
            path: ScreenPaths.localDrafts,
            name: ScreenPaths.localDrafts,
            builder: (_, _) => const LocalDraftPage(),
          ),
          GoRoute(
            path: ScreenPaths.threadV1,
            name: ScreenPaths.threadV1,
            builder: (_, state) => _ThreadPage(tid: state.uri.queryParameters['tid']!, controller: bar),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        TranslationProvider(
          child: RepositoryProvider<AuthenticationRepository>.value(
            value: auth,
            child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
          ),
        ),
      );
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      return router;
    }

    /// The item of the list for [key].
    Finder item(LocalDraftKey key) => find.byKey(ValueKey('local-draft-${key.value}'));

    testWidgets('the earlier version opened from the list, restored in the reply box and typed on: the draft that held '
        'the thread is kept aside, the list shows both', (tester) async {
      final earlier = _reply.backupAt(_earlierAt.millisecondsSinceEpoch);
      drafts
        ..save(_uid, LocalDraft(key: _reply, body: '後來寫的回覆', updatedAt: _laterAt, fid: '2'))
        ..save(_uid, LocalDraft(key: earlier, body: '較早寫的回覆', updatedAt: _earlierAt, fid: '2'));
      await _wait(tester, drafts.pendingWrites);
      final bar = ReplyBarController();
      final router = await pumpPages(tester, bar);
      expect(item(_reply), findsOneWidget);
      expect(find.descendant(of: item(earlier), matching: find.textContaining(t.localDraft.older)), findsOneWidget);

      // Opened from the list: the reply box of the thread offers that very version.
      await tester.tap(item(earlier));
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(find.text('thread page'), findsOneWidget);
      final banner = find.byKey(const ValueKey('draft-offer-banner'));
      expect(find.descendant(of: banner, matching: find.textContaining('較早寫的回覆')), findsOneWidget);

      // Restored, then typed on.
      await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
      await _settle(tester);
      await _io(tester);
      expect(bar.showingEditor, isTrue);
      tester.widget<RichEditor>(find.byType(RichEditor)).controller
        ..moveCursorToEnd()
        ..insertTextAtCursor('，再補一句');
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      final stored = await _wait(tester, drafts.list(_uid));
      expect(stored.where((e) => !e.key.isBackup).single.body, '較早寫的回覆，再補一句');
      final kept = stored.where((e) => e.key.isBackup).toList();
      expect(
        [for (final d in kept) (d.key, d.body)],
        [
          (_reply.backupAt(_laterAt.millisecondsSinceEpoch), '後來寫的回覆'),
        ],
        reason: 'the draft that held the thread, kept aside; the earlier version is the draft of the thread now',
      );

      // Back in the list: both, the copy as an earlier version.
      bar.closeEditor();
      await tester.pumpAndSettle();
      router.pop();
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(find.text('thread page'), findsNothing);
      final copy = item(_reply.backupAt(_laterAt.millisecondsSinceEpoch));
      expect(find.descendant(of: copy, matching: find.textContaining('後來寫的回覆')), findsOneWidget);
      expect(find.descendant(of: copy, matching: find.textContaining(t.localDraft.older)), findsOneWidget);
      expect(find.descendant(of: item(_reply), matching: find.textContaining('較早寫的回覆，再補一句')), findsOneWidget);
      expect(find.descendant(of: item(_reply), matching: find.textContaining(t.localDraft.older)), findsNothing);
      expect(item(earlier), findsNothing, reason: 'restored: it is the draft of the thread now');
      await _unpump(tester);
    });

    testWidgets('the earlier version opened from the list and offered, another reply typed in the reply box without '
        'restoring it: the draft that held the thread is kept aside, the list shows it', (tester) async {
      final earlier = _reply.backupAt(_earlierAt.millisecondsSinceEpoch);
      drafts
        ..save(_uid, LocalDraft(key: _reply, body: '後來寫的回覆', updatedAt: _laterAt, fid: '2'))
        ..save(_uid, LocalDraft(key: earlier, body: '較早寫的回覆', updatedAt: _earlierAt, fid: '2'));
      await _wait(tester, drafts.pendingWrites);
      final bar = ReplyBarController();
      final router = await pumpPages(tester, bar);

      // Opened from the list: offered in place of the draft of the thread, which is not.
      await tester.tap(item(earlier));
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      final banner = find.byKey(const ValueKey('draft-offer-banner'));
      expect(find.descendant(of: banner, matching: find.textContaining('較早寫的回覆')), findsOneWidget);

      // Neither restored nor discarded: another reply typed.
      bar.setHintText('回覆');
      await tester.pumpAndSettle();
      expect(bar.showingEditor, isTrue);
      tester.widget<RichEditor>(find.byType(RichEditor)).controller
        ..moveCursorToEnd()
        ..insertTextAtCursor('另外打的回覆');
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      final stored = await _wait(tester, drafts.list(_uid));
      expect(
        {for (final d in stored) d.key.value: d.body},
        {
          _reply.value: '另外打的回覆',
          _reply.backupAt(_laterAt.millisecondsSinceEpoch).value: '後來寫的回覆',
          earlier.value: '較早寫的回覆',
        },
        reason:
            'the draft that held the thread, kept aside before the reply typed took its place; the version opened, '
            'still offered',
      );

      // Back in the list: the copy as an earlier version, beside the reply typed and the version opened.
      bar.closeEditor();
      await tester.pumpAndSettle();
      router.pop();
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(find.text('thread page'), findsNothing);
      final copy = item(_reply.backupAt(_laterAt.millisecondsSinceEpoch));
      expect(find.descendant(of: copy, matching: find.textContaining('後來寫的回覆')), findsOneWidget);
      expect(find.descendant(of: copy, matching: find.textContaining(t.localDraft.older)), findsOneWidget);
      expect(find.descendant(of: item(_reply), matching: find.textContaining('另外打的回覆')), findsOneWidget);
      expect(find.descendant(of: item(earlier), matching: find.textContaining('較早寫的回覆')), findsOneWidget);
      await _unpump(tester);
    });
  });

  group('the copy', () {
    late LocalDraftStore drafts;
    late DateTime now;

    setUp(() {
      drafts = LocalDraftStore.memory();
      now = DateTime(2026, 12, 3, 10);
    });

    tearDown(() => drafts.dispose());

    /// Open [version] from the list in the editor of [key] holding [holding], and restore it: the editor writes for the
    /// version's own target from then on (the reply box of a thread takes a floor's back) and writes what it holds at
    /// once, as the pages do.
    Future<void> restore(LocalDraftKey key, LocalDraftKey version, {LocalDraft? holding}) async {
      var target = key;
      var inEditor = holding;
      final saver = DraftAutosaver(
        store: drafts,
        read: () => (uid: _uid, key: target, draft: inEditor),
        now: () => now,
      )..attach();
      addTearDown(saver.dispose);
      drafts.preferNext(_uid, version);
      await saver.offerStored(_uid, (k) => key.kind == LocalDraftKind.threadReply ? k.tid == key.tid : k == key);
      expect(saver.offer.value?.draft.key, version, reason: 'the version opened is offered');
      final restored = saver.takeOffer()!;
      target = restored.key.target;
      inEditor = restored.withKey(target);
      saver.flush();
      await drafts.pendingWrites;
    }

    Future<Map<String, LocalDraft>> stored() async => {for (final d in await drafts.list(_uid)) d.key.value: d};

    /// The editor of [key], empty, offering [version] opened from the list; what it holds is set with the returned
    /// function.
    Future<({DraftAutosaver saver, void Function(String body) type})> offering(
      LocalDraftKey key,
      LocalDraftKey version,
    ) async {
      LocalDraft? inEditor;
      final saver = DraftAutosaver(store: drafts, read: () => (uid: _uid, key: key, draft: inEditor), now: () => now)
        ..attach();
      addTearDown(saver.dispose);
      drafts.preferNext(_uid, version);
      await saver.offerStored(_uid, (k) => k == key);
      expect(saver.offer.value?.draft.key, version, reason: 'the version opened is offered');
      return (saver: saver, type: (String body) => inEditor = LocalDraft(key: key, body: body, updatedAt: now));
    }

    test('the version opened from the list still offered, something else typed: the draft that held the target is '
        'kept aside first, once', () async {
      final live = LocalDraft(key: _thread, body: '後來寫的內文', subject: '後來的標題', updatedAt: _laterAt, fid: '7');
      final earlier = _thread.backupAt(_earlierAt.millisecondsSinceEpoch);
      drafts
        ..save(_uid, live)
        ..save(_uid, LocalDraft(key: earlier, body: '較早的內文', updatedAt: _earlierAt, fid: '7'));
      final editor = await offering(_thread, earlier);
      editor.type('另外打的內文');
      editor.saver.flush();
      now = now.add(const Duration(minutes: 1));
      editor.type('另外打的內文，再補一句');
      editor.saver.flush();
      await drafts.pendingWrites;
      final all = await stored();
      final copy = _thread.backupAt(_laterAt.millisecondsSinceEpoch);
      expect(all.keys, unorderedEquals([_thread.value, copy.value, earlier.value]));
      expect(all[_thread.value]!.body, '另外打的內文，再補一句');
      expect(all[copy.value]!.toJson(), live.withKey(copy).toJson());
      expect(editor.saver.offer.value?.draft.key, earlier, reason: 'still offered');
    });

    test('the version opened from the list discarded, then something else typed: the draft that held the target is '
        'kept aside first', () async {
      final live = LocalDraft(key: _reply, body: '後來寫的回覆', updatedAt: _laterAt);
      final earlier = _reply.backupAt(_earlierAt.millisecondsSinceEpoch);
      drafts
        ..save(_uid, live)
        ..save(_uid, LocalDraft(key: earlier, body: '較早寫的回覆', updatedAt: _earlierAt));
      final editor = await offering(_reply, earlier);
      editor.saver.discardOffer();
      editor.type('另外打的回覆');
      editor.saver.flush();
      await drafts.pendingWrites;
      final all = await stored();
      final copy = _reply.backupAt(_laterAt.millisecondsSinceEpoch);
      expect(all.keys, unorderedEquals([_reply.value, copy.value]));
      expect(all[_reply.value]!.body, '另外打的回覆');
      expect(all[copy.value]!.body, '後來寫的回覆');
    });

    test('something else typed, then the version opened restored after all: every text kept once', () async {
      final earlier = _reply.backupAt(_earlierAt.millisecondsSinceEpoch);
      drafts
        ..save(_uid, LocalDraft(key: _reply, body: '後來寫的回覆', updatedAt: _laterAt))
        ..save(_uid, LocalDraft(key: earlier, body: '較早寫的回覆', updatedAt: _earlierAt));
      final editor = await offering(_reply, earlier);
      editor.type('另外打的回覆');
      editor.saver.flush();
      await drafts.pendingWrites;
      now = now.add(const Duration(minutes: 1));
      final restored = editor.saver.takeOffer()!;
      editor.type(restored.body);
      editor.saver.flush();
      await drafts.pendingWrites;
      final all = await stored();
      expect(all[_reply.value]!.body, '較早寫的回覆');
      expect(
        [
          for (final d in all.values)
            if (d.key.isBackup) d.body,
        ],
        unorderedEquals(['後來寫的回覆', '另外打的回覆']),
      );
    });

    test('the draft of a new thread restored over: kept with its title and its settings, the read permission and the '
        'price too, stamped with its own time', () async {
      final live = LocalDraft(
        key: _thread,
        body: '後來寫的內文',
        subject: '後來的標題',
        updatedAt: _laterAt,
        fid: '7',
        title: '測試版塊',
        typeId: '3',
        threadKind: 'normal',
        perm: '50',
        price: 20,
      );
      final earlier = _thread.backupAt(_earlierAt.millisecondsSinceEpoch);
      drafts
        ..save(_uid, live)
        ..save(_uid, LocalDraft(key: earlier, body: '較早的內文', subject: '較早的標題', updatedAt: _earlierAt, fid: '7'));
      await restore(_thread, earlier);
      final all = await stored();
      expect(all.keys, unorderedEquals([_thread.value, _thread.backupAt(_laterAt.millisecondsSinceEpoch).value]));
      expect((all[_thread.value]!.subject, all[_thread.value]!.body), ('較早的標題', '較早的內文'));
      expect(all[_thread.backupAt(_laterAt.millisecondsSinceEpoch).value]!.toJson(), live.toJson());
    });

    test('the same content as the version restored: no copy', () async {
      final earlier = _reply.backupAt(_earlierAt.millisecondsSinceEpoch);
      drafts
        ..save(_uid, LocalDraft(key: _reply, body: '一樣的回覆', updatedAt: _laterAt))
        ..save(_uid, LocalDraft(key: earlier, body: '一樣的回覆', updatedAt: _earlierAt));
      await restore(_reply, earlier);
      expect((await stored()).keys, [_reply.value]);
    });

    test('the same text with another read permission or price: kept, the settings are not lost', () async {
      final live = LocalDraft(
        key: _thread,
        body: '一樣的內文',
        subject: '一樣的標題',
        updatedAt: _laterAt,
        fid: '7',
        perm: '50',
        price: 20,
      );
      final earlier = _thread.backupAt(_earlierAt.millisecondsSinceEpoch);
      drafts
        ..save(_uid, live)
        ..save(_uid, LocalDraft(key: earlier, body: '一樣的內文', subject: '一樣的標題', updatedAt: _earlierAt, fid: '7'));
      await restore(_thread, earlier);
      final all = await stored();
      final kept = _thread.backupAt(_laterAt.millisecondsSinceEpoch).value;
      expect(all.keys, unorderedEquals([_thread.value, kept]));
      expect((all[kept]!.perm, all[kept]!.price), ('50', 20));
    });

    test('a deleted draft taken back over the same text with other settings: both kept', () async {
      final live = LocalDraft(key: _thread, body: '一樣的內文', updatedAt: _laterAt, fid: '7', perm: '50');
      drafts.save(_uid, live);
      await drafts.pendingWrites;
      final deleted = LocalDraft(key: _thread, body: '一樣的內文', updatedAt: _earlierAt, fid: '7', price: 20);
      final back = await drafts.restoreDeleted(_uid, deleted);
      expect(back?.key.isBackup, isTrue, reason: 'kept aside, the draft in place stays');
      final all = await stored();
      expect(all[_thread.value]!.perm, '50');
      expect(all[back!.key.value]!.price, 20);
    });

    test('the same step again (the version put back aside, the target not written meanwhile): one copy', () async {
      final live = LocalDraft(key: _thread, body: '後來寫的內文', updatedAt: _laterAt);
      final version = LocalDraft(
        key: _thread.backupAt(_earlierAt.millisecondsSinceEpoch),
        body: '較早的內文',
        updatedAt: _earlierAt,
      );
      drafts
        ..save(_uid, live)
        ..save(_uid, version);
      // Taken, then put back aside unwritten (the thread editor does so with a draft that fits no field of its form).
      final saver = DraftAutosaver(store: drafts, read: () => (uid: _uid, key: _thread, draft: null), now: () => now)
        ..attach();
      addTearDown(saver.dispose);
      drafts.preferNext(_uid, version.key);
      await saver.offerStored(_uid, (k) => k == _thread);
      expect(saver.takeOffer()?.body, '較早的內文');
      drafts.save(_uid, version);
      await drafts.pendingWrites;
      // Opened from the list and restored again.
      await restore(_thread, version.key);
      final all = await stored();
      expect(all.keys, unorderedEquals([_thread.value, _thread.backupAt(_laterAt.millisecondsSinceEpoch).value]));
      expect(all[_thread.value]!.body, '較早的內文');
      expect(all[_thread.backupAt(_laterAt.millisecondsSinceEpoch).value]!.body, '後來寫的內文');
    });

    test('its key holding another draft: a millisecond later, the other one left alone', () async {
      final stamp = _laterAt.millisecondsSinceEpoch;
      final other = LocalDraft(key: _reply.backupAt(stamp), body: '同一刻留下的另一份', updatedAt: _laterAt);
      final earlier = _reply.backupAt(_earlierAt.millisecondsSinceEpoch);
      drafts
        ..save(_uid, LocalDraft(key: _reply, body: '後來寫的回覆', updatedAt: _laterAt))
        ..save(_uid, other)
        ..save(_uid, LocalDraft(key: earlier, body: '較早寫的回覆', updatedAt: _earlierAt));
      await restore(_reply, earlier);
      final all = await stored();
      expect(all.keys, unorderedEquals([_reply.value, _reply.backupAt(stamp).value, _reply.backupAt(stamp + 1).value]));
      expect(all[_reply.value]!.body, '較早寫的回覆');
      expect(all[_reply.backupAt(stamp).value]!.toJson(), other.toJson());
      expect(all[_reply.backupAt(stamp + 1).value]!.body, '後來寫的回覆');
    });

    test('what the editor held and wrote, kept aside by the restore: not kept a second time', () async {
      final typed = LocalDraft(key: _reply, body: '正在打的字', updatedAt: _laterAt);
      final earlier = _reply.backupAt(_earlierAt.millisecondsSinceEpoch);
      drafts
        ..save(_uid, typed)
        ..save(_uid, LocalDraft(key: earlier, body: '較早寫的回覆', updatedAt: _earlierAt));
      await restore(_reply, earlier, holding: typed);
      final all = await stored();
      expect(all[_reply.value]!.body, '較早寫的回覆');
      expect(
        [
          for (final d in all.values)
            if (d.key.isBackup) d.body,
        ],
        ['正在打的字'],
      );
    });

    test("a floor's earlier version restored in the reply box of the thread: the floor's draft is kept", () async {
      final floor = LocalDraftKey.floorReply(_tid, '9700002');
      final earlier = floor.backupAt(_earlierAt.millisecondsSinceEpoch);
      drafts
        ..save(_uid, LocalDraft(key: _reply, body: '回覆帖子', updatedAt: _laterAt))
        ..save(_uid, LocalDraft(key: floor, body: '後來寫的樓層回覆', updatedAt: _laterAt))
        ..save(_uid, LocalDraft(key: earlier, body: '較早寫的樓層回覆', updatedAt: _earlierAt));
      await restore(_reply, earlier);
      final all = await stored();
      expect(all[floor.value]!.body, '較早寫的樓層回覆');
      expect(all[floor.backupAt(_laterAt.millisecondsSinceEpoch).value]!.body, '後來寫的樓層回覆');
      expect(all[_reply.value]!.body, '回覆帖子', reason: 'the draft of the thread is not the one restored over');
      expect(all, hasLength(3));
    });
  });
}

/// Let the file and network work of the page (real futures) and its frames finish.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

/// Let the queued work of the store (in memory, on microtasks) and the frames it causes finish.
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

/// Take the pages down and let the timers of their indicators run out.
Future<void> _unpump(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await _io(tester);
  await tester.pump(const Duration(seconds: 3));
}
