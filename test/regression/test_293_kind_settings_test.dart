/// The reward price and the red packet go along when the kind of a new thread is switched, and with its local draft.
///
/// The editor of a new thread offers the kinds the forum allows (an ordinary thread, a reward, a red packet). Switching
/// hands the title and the post to the editor of the other kind ([ThreadModeTransfer]), now with the reward price and
/// the red packet set: carried through the other kinds, set again once the member is back on their kind, posted only
/// on the form of their kind ([PostForm.bodyWith]). The local draft keeps the kind and both settings
/// ([LocalDraft.threadKind], [LocalDraft.rewardPrice], [LocalDraft.hongbao]); a draft written as another kind is
/// restored in the editor of its kind.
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
import 'package:fpdart/fpdart.dart' hide State;
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/local_draft/utils/draft_autosaver.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/models/poll_create.dart';
import 'package:tsdm_client/features/post/models/post_form.dart';
import 'package:tsdm_client/features/post/models/special_thread_form.dart';
import 'package:tsdm_client/features/post/repository/poll_create_repository.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/post/view/poll_create_page.dart';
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

import 'poll_fixtures.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1031);

/// The title field of the editor (the thread type field comes before it).
final Finder _titleField = find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == '標題',
);

const _dir = 'test/data/tsdmapp';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('$_dir/post_v16_$name.json').readAsStringSync()) as Map<String, dynamic>;

/// The thread types of a forum offering them (`post_v16_newthread_types`).
Map<String, dynamic> _types() => _json('newthread_types')['types'] as Map<String, dynamic>;

/// The form of an ordinary new thread in a forum allowing rewards too, with thread types.
Map<String, dynamic> _ordinary() {
  final json = _json('newthread');
  json['special'] = {
    ...json['special'] as Map<String, dynamic>,
    'allowed': [0, 1, 3],
  };
  json['types'] = _types();
  return json;
}

/// The form of a new reward thread, with thread types.
Map<String, dynamic> _reward() => {..._json('newthread_reward'), 'types': _types()};

const _packet = HongbaoEdits(
  total: 100,
  shares: 5,
  split: HongbaoSplit.even,
  condReply: true,
  password: 'pw',
  appoint: 'Bob',
  expire: '24',
  blessing: '恭喜',
);

/// The form of the forms plugin of forum 7 for Alice: a template required (the music forum's), the fields named in
/// [defaults] given these defaults.
Map<String, dynamic> _musicForm({Map<String, String> defaults = const {}}) {
  final json = jsonDecode(File('test/data/formpost/form_new_music.json').readAsStringSync()) as Map<String, dynamic>;
  final template = (json['templates'] as List).single as Map<String, dynamic>;
  return {
    ...json,
    'fid': 7,
    'uid': 1031,
    'templates': [
      {
        ...template,
        'fields': [
          for (final f in (template['fields'] as List).cast<Map<String, dynamic>>())
            {...f, 'default': ?defaults[f['key']]},
        ],
      },
    ],
  };
}

/// The field of the form of the forms plugin labelled [label].
Finder _formField(String label) => find.byWidgetPredicate(
  (w) => w is TextField && (w.decoration?.labelText == label || w.decoration?.labelText == '$label *'),
);

/// The fake forum: the new thread form of the kind asked for.
final class _Forum implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  /// The form of the forms plugin answered, none when null (the forum's form answered instead, read as no form).
  Map<String, dynamic>? form;

  /// When set, an image upload is answered once it completes.
  Completer<void>? uploadGate;

  /// The attachment an image upload makes.
  static const uploadAid = 1602;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    requests.add(options);
    if (options.method != 'GET') {
      if (options.uri.queryParameters['mod'] != 'swfupload') {
        throw StateError('nothing is posted');
      }
      // The forum's upload script answers the bare aid.
      await uploadGate?.future;
      return ResponseBody.fromString('$uploadAid', 200);
    }
    final query = options.uri.queryParameters;
    final json = switch (form) {
      final form? when query['id'] == 'formpost:app' => form,
      _ => query['special'] == '3' ? _reward() : _ordinary(),
    };
    return ResponseBody.fromString(
      jsonEncode(json),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late AppDatabase db;
  late SettingsRepository settings;
  late LocalDraftStore drafts;
  late _Forum forum;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  setUp(() async {
    TsdmAppApi.reset();
    FloodControl.reset();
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
  });

  tearDown(() async {
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  group('kept', () {
    test('a red packet as a map and back', () {
      expect(HongbaoEdits.fromJson(_packet.toJson())?.toFields(), _packet.toFields());
      expect(HongbaoEdits.fromJson(jsonDecode(jsonEncode(_packet.toJson())))?.toFields(), _packet.toFields());
      expect(HongbaoEdits.fromJson(null), isNull);
      expect(HongbaoEdits.fromJson('100'), isNull);
      // What is not a count is not set.
      final broken = HongbaoEdits.fromJson({'total': -1, 'shares': '5', 'split': 'x'})!;
      expect(broken.total, isNull);
      expect(broken.shares, isNull);
      expect(broken.split, HongbaoSplit.lucky);
    });

    test('a local draft with its kind and settings, and one written before them', () {
      final key = LocalDraftKey.newThread('7');
      final draft = LocalDraft(
        key: key,
        body: '內文',
        subject: '標題',
        updatedAt: DateTime(2026, 11, 7),
        threadKind: 'reward',
        rewardPrice: 50,
        hongbao: _packet.toJson(),
      );
      final read = LocalDraft.fromJson(key, jsonDecode(jsonEncode(draft.toJson())))!;
      expect(read.threadKind, 'reward');
      expect(read.rewardPrice, 50);
      expect(HongbaoEdits.fromJson(read.hongbao)?.toFields(), _packet.toFields());
      expect(read.copyWith(maybeSent: true).rewardPrice, 50);
      expect(read.withKey(key.backupAt(1)).threadKind, 'reward');
      // The same title and post: the same draft, whatever the kind (an editor switched to another kind holds it).
      expect(read.sameContent(LocalDraft(key: key, body: '內文', subject: '標題', updatedAt: DateTime(2026))), isTrue);
      final old = LocalDraft.fromJson(key, {'body': '內文', 'updatedAt': 1})!;
      expect(old.threadKind, isNull);
      expect(old.rewardPrice, isNull);
      expect(old.hongbao, isNull);
      expect(old.toJson().keys, isNot(contains('threadKind')));
    });

    test('a change of the settings alone is written', () async {
      final key = LocalDraftKey.newThread('7');
      var price = 10;
      final saver = DraftAutosaver(
        read: () => (
          uid: 1031,
          key: key,
          draft: LocalDraft(key: key, body: '內文', updatedAt: DateTime.now(), threadKind: 'reward', rewardPrice: price),
        ),
      )..attach();
      addTearDown(saver.dispose);
      saver.flush();
      await drafts.pendingWrites;
      expect((await drafts.load(1031, key))?.rewardPrice, 10);
      price = 20;
      saver.flush();
      await drafts.pendingWrites;
      expect((await drafts.load(1031, key))?.rewardPrice, 20);
    });
  });

  testWidgets('the poll editor passes the settings, the uploads and the thread type on, not the document', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1000, 2000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = AuthenticationRepository(user: const UserLoginInfo(uid: 1000, username: 'Synthetic A'));
    addTearDown(auth.dispose);
    await LocaleSettings.setLocale(AppLocale.en);
    addTearDown(() => LocaleSettings.setLocale(AppLocale.zhTw));
    Object? carried;
    final router = GoRouter(
      initialLocation: '/poll',
      routes: [
        GoRoute(
          path: '/poll',
          builder: (_, _) => PollCreatePage(
            fid: '4',
            transfer: const ThreadModeTransfer(
              uid: 1000,
              fid: '4',
              subject: '標題',
              body: '內文',
              rewardPrice: 50,
              hongbao: _packet,
              typeId: '5',
              delta: '[]',
              attachNew: [301, 302],
            ),
            repositoryBuilder: (currentUid) => PollCreateRepository.withTransport(
              currentUid: currentUid,
              getPage: (_) async => right(pollResponse(pollForm())),
              sendForm: (_, _) async => throw StateError('nothing is posted'),
            ),
          ),
        ),
        GoRoute(
          path: ScreenPaths.editPost,
          name: ScreenPaths.editPost,
          builder: (_, state) {
            carried = state.extra;
            return const Scaffold(body: Text('thread editor'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      RepositoryProvider<AuthenticationRepository>.value(
        value: auth,
        child: TranslationProvider(child: MaterialApp.router(routerConfig: router)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Switch to normal thread'));
    await tester.pumpAndSettle();
    final transfer = carried! as ThreadModeTransfer;
    // This form offers no thread type: the one carried goes back.
    expect(transfer.rewardPrice, 50);
    // Not posted here: bound in the thread editor to the post or the form showing them.
    expect(transfer.attachNew, [301, 302]);
    expect(transfer.hongbao?.toFields(), _packet.toFields());
    expect(transfer.typeId, '5');
    expect(transfer.delta, isNull, reason: 'the body was edited as text');
  });

  testWidgets('the poll editor chooses the thread type carried, and passes it back', (tester) async {
    tester.view
      ..physicalSize = const Size(1000, 2000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = AuthenticationRepository(user: const UserLoginInfo(uid: 1000, username: 'Synthetic A'));
    addTearDown(auth.dispose);
    await LocaleSettings.setLocale(AppLocale.en);
    addTearDown(() => LocaleSettings.setLocale(AppLocale.zhTw));
    Object? carried;
    final router = GoRouter(
      initialLocation: '/poll',
      routes: [
        GoRoute(
          path: '/poll',
          builder: (_, _) => PollCreatePage(
            fid: '4',
            transfer: const ThreadModeTransfer(
              uid: 1000,
              fid: '4',
              subject: '標題',
              body: '內文',
              rewardPrice: 50,
              hongbao: _packet,
              typeId: '7',
              delta: '[]',
            ),
            repositoryBuilder: (currentUid) => PollCreateRepository.withTransport(
              currentUid: currentUid,
              getPage: (_) async => right(pollResponse(pollForm(typeSelect: pollTypeSelect))),
              sendForm: (_, _) async => throw StateError('nothing is posted'),
            ),
          ),
        ),
        GoRoute(
          path: ScreenPaths.editPost,
          name: ScreenPaths.editPost,
          builder: (_, state) {
            carried = state.extra;
            return const Scaffold(body: Text('thread editor'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      RepositoryProvider<AuthenticationRepository>.value(
        value: auth,
        child: TranslationProvider(child: MaterialApp.router(routerConfig: router)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Synthetic type'), findsOneWidget);
    await tester.tap(find.byTooltip('Switch to normal thread'));
    await tester.pumpAndSettle();
    final transfer = carried! as ThreadModeTransfer;
    expect(transfer.rewardPrice, 50);
    expect(transfer.hongbao?.toFields(), _packet.toFields());
    expect(transfer.typeId, '7');
    expect(transfer.delta, isNull, reason: 'the body was edited as text');
  });

  group('the poll editor hands the form of the forms plugin back', () {
    // A form switched from: the poll editor shows its summary as the post, the title the form makes is none.
    const form = {
      'tpl': 1,
      'values': {'title': 'AP290'},
    };
    const summary = '标题：AP290';

    /// What the poll editor, switched to from the form ([handed] to it), hands back to the thread editor after [edit].
    Future<ThreadModeTransfer> switchBack(
      WidgetTester tester, {
      Future<void> Function()? edit,
      Map<String, dynamic> handed = form,
    }) async {
      tester.view
        ..physicalSize = const Size(1000, 2000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final auth = AuthenticationRepository(user: const UserLoginInfo(uid: 1000, username: 'Synthetic A'));
      addTearDown(auth.dispose);
      await LocaleSettings.setLocale(AppLocale.en);
      addTearDown(() => LocaleSettings.setLocale(AppLocale.zhTw));
      Object? carried;
      final router = GoRouter(
        initialLocation: '/poll',
        routes: [
          GoRoute(
            path: '/poll',
            builder: (_, _) => PollCreatePage(
              fid: '4',
              transfer: ThreadModeTransfer(uid: 1000, fid: '4', subject: '', body: summary, formPost: handed),
              repositoryBuilder: (currentUid) => PollCreateRepository.withTransport(
                currentUid: currentUid,
                getPage: (_) async => right(pollResponse(pollForm())),
                sendForm: (_, _) async => throw StateError('nothing is posted'),
              ),
            ),
          ),
          GoRoute(
            path: ScreenPaths.editPost,
            name: ScreenPaths.editPost,
            builder: (_, state) {
              carried = state.extra;
              return const Scaffold(body: Text('thread editor'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        RepositoryProvider<AuthenticationRepository>.value(
          value: auth,
          child: TranslationProvider(child: MaterialApp.router(routerConfig: router)),
        ),
      );
      await tester.pumpAndSettle();
      await edit?.call();
      await tester.tap(find.byTooltip('Switch to normal thread'));
      await tester.pumpAndSettle();
      return carried! as ThreadModeTransfer;
    }

    testWidgets('the title and the post untouched: the form as it came, back in the form', (tester) async {
      final back = await switchBack(tester);
      expect(back.formPost, form);
      expect((back.subject, back.body), ('', summary));
    });

    // Written here: the thread editor shows the editor with what was written, the form's values kept for the draft.
    for (final (label, text) in [('Subject', '投票頁寫的標題'), ('Body (optional)', '投票頁寫的內文')]) {
      testWidgets('the ${label.split(' ').first.toLowerCase()} written here: the form handed back as written in '
          'the editor', (tester) async {
        final back = await switchBack(
          tester,
          edit: () async {
            await tester.enterText(find.widgetWithText(TextField, label), text);
            await tester.pump();
          },
        );
        expect(back.formPost, {...form, 'bypass': true});
        expect([back.subject, back.body], contains(text));
      });
    }

    // The summary deleted, nothing written instead: back where the template allows the forum's editor, the form shows
    // its values, not that editor empty with the values behind its switch.
    for (final (what, handed) in <(String, Map<String, dynamic>)>[
      ('', form),
      (', the form handed to it as written in the editor', {...form, 'bypass': true}),
    ]) {
      testWidgets('the post emptied here$what: the form handed back as written in the form', (tester) async {
        final back = await switchBack(
          tester,
          handed: handed,
          edit: () async {
            await tester.enterText(find.widgetWithText(TextField, 'Body (optional)'), ' ');
            await tester.pump();
          },
        );
        expect(back.formPost, form);
        expect((back.subject, back.body), ('', ' '));
      });
    }

    testWidgets('a title written here, the post emptied: the form handed back as written in the editor', (
      tester,
    ) async {
      final back = await switchBack(
        tester,
        edit: () async {
          await tester.enterText(find.widgetWithText(TextField, 'Subject'), '投票頁寫的標題');
          await tester.enterText(find.widgetWithText(TextField, 'Body (optional)'), '');
          await tester.pump();
        },
      );
      expect(back.formPost, {...form, 'bypass': true});
      expect((back.subject, back.body), ('投票頁寫的標題', ''));
    });
  });

  group('the editor', () {
    late SettingsBloc settingsBloc;
    setUp(() => settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository()));
    tearDown(() => settingsBloc.close());

    Object? toPoll;

    /// The editor of a new thread of [kind] in forum 7; the poll editor is a page that keeps what it is handed
    /// ([toPoll]), the real one with [pollEditor].
    Future<GoRouter> pump(
      WidgetTester tester, {
      required String kind,
      ThreadModeTransfer? transfer,
      bool pollEditor = false,
    }) async {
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
            builder: (_, state) => PostEditPage(
              editType: PostEditType.newThread,
              fid: state.pathParameters['fid']!,
              tid: null,
              pid: null,
              threadKind: ThreadKind.fromQuery(state.uri.queryParameters['kind']),
              transfer: state.extra as ThreadModeTransfer?,
              pollOffered: true,
            ),
          ),
          GoRoute(
            path: ScreenPaths.createPoll,
            name: ScreenPaths.createPoll,
            builder: (_, state) {
              toPoll = state.extra;
              if (pollEditor) {
                return PollCreatePage(
                  fid: state.pathParameters['fid']!,
                  transfer: state.extra as ThreadModeTransfer?,
                  repositoryBuilder: (currentUid) => PollCreateRepository.withTransport(
                    currentUid: currentUid,
                    getPage: (_) async => right(
                      pollResponse(
                        pollForm(
                          uid: 1031,
                          fid: '7',
                          action: 'forum.php?mod=post&amp;action=newthread&amp;fid=7&amp;extra=&amp;topicsubmit=yes',
                        ),
                      ),
                    ),
                    sendForm: (_, _) async => throw StateError('nothing is posted'),
                  ),
                );
              }
              return const Scaffold(body: Text('poll editor'));
            },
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
          pathParameters: {'editType': '${PostEditType.newThread.index}', 'fid': '7'},
          queryParameters: {'kind': ?ThreadKind.fromQuery(kind).query},
          extra: transfer,
        ),
      );
      await _settle(tester);
      return router;
    }

    PostEditPage page(WidgetTester tester) => tester.widget<PostEditPage>(find.byType(PostEditPage));

    /// Switch to the editor of the kind labelled [label] with the kind menu, once it is there.
    Future<void> switchKind(WidgetTester tester, String label) async {
      await tester.tap(find.byType(PopupMenuButton<ThreadKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
    }

    /// The text of the field of the form of the forms plugin labelled [label].
    String formText(WidgetTester tester, String label) => tester.widget<TextField>(_formField(label)).controller!.text;

    /// The forum's editor shown.
    BBCodeEditorController editor(WidgetTester tester) => tester.widget<RichEditor>(find.byType(RichEditor)).controller;

    testWidgets('switched in with a reward price and a red packet: the price shown, both kept in the draft', (
      tester,
    ) async {
      await pump(
        tester,
        kind: 'reward',
        transfer: const ThreadModeTransfer(
          uid: 1031,
          fid: '7',
          subject: '帶過來的標題',
          body: '帶過來的內文',
          rewardPrice: 50,
          hongbao: _packet,
        ),
      );
      expect(page(tester).threadKind, ThreadKind.reward);
      expect(find.byIcon(Icons.emoji_events), findsOneWidget, reason: 'the reward button, set');
      expect(find.text('50'), findsOneWidget);
      await tester.enterText(_titleField, '改過的標題');
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      final stored = await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7')));
      expect(stored?.subject, '改過的標題');
      expect(stored?.threadKind, 'reward');
      expect(stored?.rewardPrice, 50);
      // Carried for when the member is on a red packet thread again.
      expect(HongbaoEdits.fromJson(stored?.hongbao)?.toFields(), _packet.toFields());
      await _unpump(tester);
    });

    testWidgets("switching the kind: the draft written last is the next editor's, not offered there", (tester) async {
      await pump(tester, kind: 'normal');
      await tester.enterText(_titleField, '切換前的標題');
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      await tester.tap(find.byType(PopupMenuButton<ThreadKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('懸賞').last);
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(page(tester).threadKind, ThreadKind.reward);
      expect(find.text('切換前的標題'), findsWidgets);
      expect(find.byKey(const ValueKey('draft-offer-banner')), findsNothing);
      final stored = await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7')));
      expect(stored?.subject, '切換前的標題');
      expect(stored?.threadKind, 'reward');
      await _unpump(tester);
    });

    testWidgets('a draft of an ordinary thread is written as one; one written before the kinds is restored in place', (
      tester,
    ) async {
      await pump(tester, kind: 'normal');
      await tester.enterText(_titleField, '普通帖標題');
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      expect((await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7'))))?.threadKind, 'normal');
      await _unpump(tester);

      drafts.save(
        1031,
        LocalDraft(
          key: LocalDraftKey.newThread('7'),
          body: '舊草稿內文',
          subject: '舊草稿標題',
          updatedAt: DateTime(2026, 11, 2),
        ),
      );
      await _wait(tester, drafts.pendingWrites);
      await pump(tester, kind: 'reward');
      await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
      await _settle(tester);
      expect(page(tester).threadKind, ThreadKind.reward, reason: 'not switched to an ordinary thread');
      expect(find.text('舊草稿標題'), findsWidgets);
      await _unpump(tester);
    });

    testWidgets('to the poll editor: the settings and the thread type go along', (tester) async {
      await pump(
        tester,
        kind: 'normal',
        transfer: const ThreadModeTransfer(
          uid: 1031,
          fid: '7',
          subject: '標題',
          body: '內文',
          rewardPrice: 50,
          hongbao: _packet,
          typeId: '5',
        ),
      );
      expect(find.text('其他'), findsWidgets);
      await tester.tap(find.byTooltip('改為發起投票'));
      await _settle(tester);
      final transfer = toPoll! as ThreadModeTransfer;
      expect(transfer.typeId, '5');
      expect(transfer.rewardPrice, 50);
      expect(transfer.hongbao?.toFields(), _packet.toFields());
      await _unpump(tester);
    });

    testWidgets('the form of the forms plugin goes along to another kind and back: its values, not its summary', (
      tester,
    ) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal');
      expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
      await tester.enterText(_formField('标题'), '帶過去的標題');
      await tester.enterText(_formField('介绍'), '帶過去的介紹');
      await tester.enterText(_formField('书名'), '某书');
      await tester.pump();
      await tester.tap(find.byType(PopupMenuButton<ThreadKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('懸賞').last);
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(page(tester).threadKind, ThreadKind.reward);
      // No form there: its summary in the editor, the form kept with the draft; not offered as another draft.
      expect(find.byKey(const ValueKey('draft-offer-banner')), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      final stored = await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7')));
      expect(stored?.threadKind, 'reward');
      expect(stored?.body, contains('帶過去的介紹'));
      expect((stored?.formPost?['values'] as Map?)?['title'], '帶過去的標題');
      expect(stored?.formPost?['tags'], ['某书', ''], reason: 'the tags typed, though no form shows them here');
      expect(stored?.formPost?['bypass'], isNull, reason: 'nothing written in the editor');

      await tester.tap(find.byType(PopupMenuButton<ThreadKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('普通帖子').last);
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(page(tester).threadKind, ThreadKind.normal);
      expect(tester.widget<TextField>(_formField('标题')).controller!.text, '帶過去的標題');
      expect(tester.widget<TextField>(_formField('介绍')).controller!.text, '帶過去的介紹');
      expect(formText(tester, '书名'), '某书');
      expect(find.byKey(const ValueKey('draft-offer-banner')), findsNothing);
      await _unpump(tester);
    });

    /// The music form written in (标题, 介绍), switched to the reward editor (no form there: the form kept with the
    /// draft), that editor's draft written; then all of its post selected and deleted, and the draft written again.
    Future<void> keptThenEmptied(WidgetTester tester) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal');
      await tester.enterText(_formField('标题'), '留著的標題');
      await tester.enterText(_formField('介绍'), '留著的介紹');
      await tester.pump();
      await switchKind(tester, '懸賞');
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      expect(editor(tester).toForumBBCode(), '标题：留著的標題\n介绍：\n留著的介紹');
      final written = editor(tester);
      written.replaceText(0, written.document.length - 1, '', const TextSelection.collapsed(offset: 0));
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      expect(editor(tester).toForumBBCode(), '');
    }

    testWidgets('the form kept in the editor of another kind, that editor emptied: its values still the draft, leaving '
        'asks first', (tester) async {
      await keptThenEmptied(tester);
      final stored = await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7')));
      expect(stored, isNotNull, reason: 'the values of the form are not in the editor, nor gone with what it held');
      expect(stored!.body, '');
      expect(stored.formPost?['tpl'], 1);
      expect(stored.formPost?['values'], {'title': '留著的標題', 'intro': '留著的介紹'});
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('leave-edit-discard')), findsOneWidget);
      // Kept on this device when leaving: the draft holds the values.
      expect(find.byKey(const ValueKey('leave-edit-keep-draft')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('leave-edit-keep')));
      await tester.pumpAndSettle();
      expect(page(tester).threadKind, ThreadKind.reward);
      await _unpump(tester);
    });

    testWidgets('the form kept in the editor of another kind, that editor emptied: back in the form, its values as '
        'they were', (tester) async {
      await keptThenEmptied(tester);
      await switchKind(tester, '普通帖子');
      expect(page(tester).threadKind, ThreadKind.normal);
      expect(formText(tester, '标题'), '留著的標題');
      expect(formText(tester, '介绍'), '留著的介紹');
      expect(find.byKey(const ValueKey('draft-offer-banner')), findsNothing);
      await _unpump(tester);
    });

    /// The music form whose template allows the forum's editor.
    Map<String, dynamic> editorAllowed() {
      final json = _musicForm();
      ((json['templates'] as List).single as Map<String, dynamic>)['allow_editor'] = 1;
      return json;
    }

    /// The music form written in, switched to the reward editor (no form there: the form kept with the draft), all of
    /// that editor's post replaced by [post], and its draft written.
    Future<void> keptThenWritten(WidgetTester tester, String post) async {
      FormPostRepository.resetAbsence();
      forum.form = editorAllowed();
      await pump(tester, kind: 'normal');
      await tester.enterText(_formField('标题'), '留著的標題');
      await tester.enterText(_formField('介绍'), '留著的介紹');
      await tester.pump();
      await switchKind(tester, '懸賞');
      final written = editor(tester);
      written.replaceText(0, written.document.length - 1, post, TextSelection.collapsed(offset: post.length));
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
    }

    testWidgets('the form kept in the editor of another kind, that editor emptied, back where the template allows the '
        "forum's editor: the form with its values, not that editor empty", (tester) async {
      await keptThenWritten(tester, '');
      final stored = await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7')));
      expect(stored?.formPost?['values'], {'title': '留著的標題', 'intro': '留著的介紹'});
      expect(stored?.formPost?['bypass'], isNull, reason: 'nothing written in the editor emptied');
      await switchKind(tester, '普通帖子');
      expect(page(tester).threadKind, ThreadKind.normal);
      expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
      expect(formText(tester, '标题'), '留著的標題');
      expect(formText(tester, '介绍'), '留著的介紹');
      await _unpump(tester);
    });

    testWidgets('a draft of a kept form written with that editor emptied (marked written by an older version), '
        "restored, back where the template allows the forum's editor: the form with its values", (tester) async {
      FormPostRepository.resetAbsence();
      forum.form = editorAllowed();
      drafts.save(
        1031,
        LocalDraft(
          key: LocalDraftKey.newThread('7'),
          subject: '',
          body: '',
          updatedAt: DateTime(2026, 11, 7),
          threadKind: 'reward',
          formPost: const {
            'tpl': 1,
            'values': {'title': '留著的標題', 'intro': '留著的介紹'},
            'bypass': true,
          },
        ),
      );
      await _wait(tester, drafts.pendingWrites);
      await pump(tester, kind: 'reward');
      await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
      await _settle(tester);
      expect(page(tester).threadKind, ThreadKind.reward);
      await switchKind(tester, '普通帖子');
      expect(page(tester).threadKind, ThreadKind.normal);
      expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
      expect(formText(tester, '标题'), '留著的標題');
      expect(formText(tester, '介绍'), '留著的介紹');
      await _unpump(tester);
    });

    testWidgets('the form kept in the editor of another kind, a post written there, back where the template allows the '
        "forum's editor: in that editor, with what was written", (tester) async {
      await keptThenWritten(tester, '懸賞頁寫的內文');
      final stored = await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7')));
      expect(stored?.formPost?['bypass'], isTrue);
      await switchKind(tester, '普通帖子');
      expect(page(tester).threadKind, ThreadKind.normal);
      expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
      expect(editor(tester).toForumBBCode(), '懸賞頁寫的內文');
      await _unpump(tester);
    });

    testWidgets('the form kept in the editor of another kind, its post emptied and a title written there, back where '
        "the template allows the forum's editor: in that editor, with the title", (tester) async {
      await keptThenWritten(tester, '');
      await tester.enterText(_titleField, '懸賞頁寫的標題');
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      final stored = await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7')));
      expect((stored?.subject, stored?.body, stored?.formPost?['bypass']), ('懸賞頁寫的標題', '', true));
      await switchKind(tester, '普通帖子');
      expect(page(tester).threadKind, ThreadKind.normal);
      expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
      expect(tester.widget<TextField>(_titleField).controller!.text, '懸賞頁寫的標題');
      expect(editor(tester).toForumBBCode(), '');
      await _unpump(tester);
    });

    testWidgets("to the poll editor and back with its post emptied there, where the template allows the forum's "
        'editor: the form with its values, not that editor empty', (tester) async {
      FormPostRepository.resetAbsence();
      forum.form = editorAllowed();
      await pump(tester, kind: 'normal', pollEditor: true);
      await tester.enterText(_formField('标题'), '投票前的標題');
      await tester.enterText(_formField('介绍'), '投票前的介紹');
      await tester.pump();
      await tester.tap(find.byTooltip('改為發起投票'));
      await _settle(tester);
      expect(find.byType(PollCreatePage), findsOneWidget);
      expect(
        tester.widget<TextField>(find.widgetWithText(TextField, '內文（選填）')).controller!.text,
        '标题：投票前的標題\n介绍：\n投票前的介紹',
      );
      await tester.enterText(find.widgetWithText(TextField, '內文（選填）'), '');
      await tester.pump();
      await tester.tap(find.byTooltip('改為一般主題'));
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(find.byType(PostEditPage), findsOneWidget);
      expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
      expect(find.byType(RichEditor), findsNothing);
      expect(formText(tester, '标题'), '投票前的標題');
      expect(formText(tester, '介绍'), '投票前的介紹');
      await _unpump(tester);
    });

    // A value typed and cleared again is kept as blank: no more written than none.
    for (final (what, values) in [
      ('without values', <String, Object>{}),
      ('with blank values', <String, Object>{'title': ' ', 'intro': ''}),
    ]) {
      testWidgets('a form kept $what in the editor of another kind, that editor emptied: the draft goes, leaving asks '
          'nothing', (tester) async {
        // Written with the forum's editor in a form not written in (`bypass`): its title and post are all there is.
        await pump(
          tester,
          kind: 'reward',
          transfer: ThreadModeTransfer(
            uid: 1031,
            fid: '7',
            subject: '帶過來的標題',
            body: '帶過來的內文',
            formPost: {'tpl': 1, 'values': values, 'bypass': true},
          ),
        );
        await tester.pump(const Duration(seconds: 3));
        await _io(tester);
        expect((await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7'))))?.subject, '帶過來的標題');
        await tester.enterText(_titleField, '');
        final written = editor(tester);
        written.replaceText(0, written.document.length - 1, '', const TextSelection.collapsed(offset: 0));
        await tester.pump(const Duration(seconds: 3));
        await _io(tester);
        expect(await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7'))), isNull);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('leave-edit-discard')), findsNothing);
        expect(find.byType(PostEditPage), findsNothing, reason: 'left at once');
        expect(find.text('below the editor'), findsOneWidget);
        await _unpump(tester);
      });
    }

    testWidgets('a form kept with its tags alone in the editor of another kind, nothing else written: still the draft, '
        'leaving asks first', (tester) async {
      // Only the tags typed in the form: no value, so no summary as the post.
      await pump(
        tester,
        kind: 'reward',
        transfer: const ThreadModeTransfer(
          uid: 1031,
          fid: '7',
          subject: '',
          body: '',
          formPost: {
            'tpl': 1,
            'values': <String, Object>{},
            'tags': ['某书', ''],
          },
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      expect((await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7'))))?.formPost?['tags'], ['某书', '']);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('leave-edit-discard')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('leave-edit-keep')));
      await tester.pumpAndSettle();
      await _unpump(tester);
    });

    testWidgets('written in the editor of another kind: back in the form required, into its first multi-line field', (
      tester,
    ) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal');
      await tester.enterText(_formField('标题'), '帶過去的標題');
      await tester.pump();
      await tester.tap(find.byType(PopupMenuButton<ThreadKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('懸賞').last);
      await _settle(tester);
      await tester.enterText(_titleField, '懸賞頁寫的標題');
      await tester.pump();
      await tester.tap(find.byType(PopupMenuButton<ThreadKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('普通帖子').last);
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(_formField('标题')).controller!.text, '帶過去的標題');
      // The post there was the summary of the form's values, which are back: the title alone goes in.
      expect(tester.widget<TextField>(_formField('介绍')).controller!.text, '懸賞頁寫的標題');
      await _unpump(tester);
    });

    testWidgets('written in the editor of another kind without the form, to the form required: into the form, not '
        'offered besides as a draft', (tester) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'reward');
      expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
      await tester.enterText(_titleField, '懸賞頁的標題');
      editor(tester)
        ..moveCursorToEnd()
        ..insertTextAtCursor('懸賞頁的內文');
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      expect((await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7'))))?.subject, '懸賞頁的標題');
      await switchKind(tester, '普通帖子');
      expect(page(tester).threadKind, ThreadKind.normal);
      expect(formText(tester, '介绍'), '懸賞頁的標題\n懸賞頁的內文');
      // The draft stored is what the reward editor wrote last: the same title and post, put into the form.
      expect(find.byKey(const ValueKey('draft-offer-restore')), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      final stored = await _wait(tester, drafts.list(1031));
      expect(stored.map((e) => e.key), [LocalDraftKey.newThread('7')], reason: 'none kept aside');
      expect(stored.single.formPost?['values'], {'intro': '懸賞頁的標題\n懸賞頁的內文'});
      await _unpump(tester);
    });

    // A draft of the tags alone has no title nor post either: still not what was switched in with.
    for (final (what, stored) in [
      ('a title and a post', (subject: '舊草稿標題', body: '舊草稿內文', form: null)),
      (
        'the tags alone',
        (
          subject: null,
          body: '',
          form: {
            'tpl': 1,
            'values': <String, Object>{},
            'tags': ['舊書', ''],
          },
        ),
      ),
    ]) {
      testWidgets('switched in with nothing written, to the form required: the draft stored before, of $what, is '
          'offered', (tester) async {
        FormPostRepository.resetAbsence();
        forum.form = _musicForm();
        drafts.save(
          1031,
          LocalDraft(
            key: LocalDraftKey.newThread('7'),
            subject: stored.subject,
            body: stored.body,
            updatedAt: DateTime(2026, 11, 7),
            threadKind: 'normal',
            formPost: stored.form,
          ),
        );
        await _wait(tester, drafts.pendingWrites);
        await pump(
          tester,
          kind: 'normal',
          transfer: const ThreadModeTransfer(uid: 1031, fid: '7', subject: '', body: ''),
        );
        expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
        expect(find.byKey(const ValueKey('draft-offer-restore')), findsOneWidget);
        await _unpump(tester);
      });
    }

    testWidgets('written in the editor of another kind, the forum giving no form: emptied in the next editor before it '
        'wrote anything, the draft goes', (tester) async {
      await pump(tester, kind: 'reward');
      await tester.enterText(_titleField, '懸賞頁的標題');
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      await switchKind(tester, '普通帖子');
      expect(tester.widget<TextField>(_titleField).controller!.text, '懸賞頁的標題');
      // The draft stored holds what the editor took: it is this editor's, deleted once emptied.
      await tester.enterText(_titleField, '');
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      expect(await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7'))), isNull);
      await _unpump(tester);
    });

    testWidgets('a title written in the editor of another kind: on a line of its own after what the field holds, the '
        'summary of the values not put in again', (tester) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal');
      await tester.enterText(_formField('标题'), '帶過去的標題');
      await tester.enterText(_formField('介绍'), '帶過去的介紹');
      await tester.pump();
      await switchKind(tester, '懸賞');
      expect(editor(tester).toForumBBCode(), '标题：帶過去的標題\n介绍：\n帶過去的介紹');
      await tester.enterText(_titleField, '懸賞頁寫的標題');
      await tester.pump();
      await switchKind(tester, '普通帖子');
      expect(formText(tester, '标题'), '帶過去的標題');
      expect(formText(tester, '介绍'), '帶過去的介紹\n懸賞頁寫的標題');
      await _unpump(tester);
    });

    testWidgets('lines added after the summary in the editor of another kind: those lines alone go into the form', (
      tester,
    ) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal');
      await tester.enterText(_formField('标题'), '帶過去的標題');
      await tester.enterText(_formField('介绍'), '帶過去的介紹');
      await tester.pump();
      await switchKind(tester, '懸賞');
      editor(tester)
        ..moveCursorToEnd()
        ..insertTextAtCursor('\n\n  懸賞頁加的一行\n第二行');
      await tester.pump();
      await switchKind(tester, '普通帖子');
      expect(formText(tester, '标题'), '帶過去的標題');
      // The empty line before them dropped, the indentation of the first kept.
      expect(formText(tester, '介绍'), '帶過去的介紹\n  懸賞頁加的一行\n第二行');
      await _unpump(tester);
    });

    /// The drafts kept aside (a copy that could not be put into the form): their titles and posts.
    Future<List<(String?, String)>> keptAside(WidgetTester tester) async => [
      for (final e in await _wait(tester, drafts.list(1031)))
        if (e.key.isBackup) (e.subject, e.body),
    ];

    // The summary changed there: what is new in it cannot be told, and it holds the values of the parts only
    // moderators or buyers see. None of it goes into the free intro: the values back, the post kept aside, told.
    testWidgets(
      'the summary changed in the editor of another kind, a proof only moderators see in it: the values back, '
      'the post kept aside, none of it in the form',
      (tester) async {
        FormPostRepository.resetAbsence();
        forum.form = _musicForm();
        await pump(tester, kind: 'normal');
        await tester.enterText(_formField('标题'), '帶過去的標題');
        await tester.enterText(_formField('介绍'), '帶過去的介紹');
        await tester.ensureVisible(find.widgetWithText(ChoiceChip, '是'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ChoiceChip, '是'));
        await tester.pumpAndSettle();
        await tester.enterText(_formField('自购证明'), '[attachimg]2001[/attachimg]');
        await tester.pump();
        await switchKind(tester, '懸賞');
        final written = editor(tester);
        written.replaceText(written.document.toPlainText().indexOf('帶過去的介紹'), 6, '懸賞頁改的介紹', null);
        await tester.pump();
        final post = written.toForumBBCode();
        expect(post, contains('[attachimg]2001[/attachimg]'));
        await switchKind(tester, '普通帖子');
        expect(formText(tester, '标题'), '帶過去的標題');
        expect(formText(tester, '介绍'), '帶過去的介紹');
        expect(formText(tester, '自购证明'), '[attachimg]2001[/attachimg]');
        expect(find.text(tester.element(find.byType(PostEditPage)).t.formPost.draftNotPlaced), findsOneWidget);
        expect(await keptAside(tester), [('', post)]);
        await _unpump(tester);
      },
    );

    testWidgets('the last line of the summary written on in the editor of another kind (the password of an archive, '
        'for buyers alone): the values back, the post kept aside, none of it in the form', (tester) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal');
      await tester.enterText(_formField('介绍'), '帶過去的介紹');
      await tester.enterText(_formField('解压密码'), 'abc');
      await tester.pump();
      await switchKind(tester, '懸賞');
      // The password, the last line, written on: not a line of its own after the summary.
      editor(tester)
        ..moveCursorToEnd()
        ..insertTextAtCursor('d');
      await tester.pump();
      await switchKind(tester, '普通帖子');
      expect(formText(tester, '解压密码'), 'abc');
      expect(formText(tester, '介绍'), '帶過去的介紹');
      expect(await keptAside(tester), [('', '介绍：\n帶過去的介紹\n解压密码：abcd')]);
      await _unpump(tester);
    });

    testWidgets('the summary emptied in the editor of another kind, a title written there: the title alone goes into '
        'the form', (tester) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal');
      await tester.enterText(_formField('介绍'), '帶過去的介紹');
      await tester.pump();
      await switchKind(tester, '懸賞');
      await tester.enterText(_titleField, '懸賞頁寫的標題');
      final written = editor(tester);
      written.replaceText(0, written.document.length - 1, '', const TextSelection.collapsed(offset: 0));
      await tester.pump();
      await switchKind(tester, '普通帖子');
      expect(formText(tester, '介绍'), '帶過去的介紹\n懸賞頁寫的標題');
      expect(find.text(tester.element(find.byType(PostEditPage)).t.formPost.draftNotPlaced), findsNothing);
      expect(await keptAside(tester), isEmpty);
      await _unpump(tester);
    });

    testWidgets('the BBCode of the summary written another way by the editor of another kind: still the summary', (
      tester,
    ) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal');
      await tester.enterText(_formField('介绍'), '[color=red]紅字[/color]\n[quote]引用[/quote]\n');
      await tester.pump();
      await switchKind(tester, '懸賞');
      // The editor's parser writes the color's name and the quote's line break its own way, the last line break goes.
      expect(editor(tester).toForumBBCode(), isNot(startsWith('介绍：\n[color=red]紅字[/color]\n[quote]引用[/quote]')));
      await tester.enterText(_titleField, '懸賞頁寫的標題');
      await tester.pump();
      await switchKind(tester, '普通帖子');
      // Already on a line of its own after the line break the field ends with.
      expect(formText(tester, '介绍'), '[color=red]紅字[/color]\n[quote]引用[/quote]\n懸賞頁寫的標題');
      await _unpump(tester);
    });

    testWidgets('a style around a block marker in a value, repaired by the editor of another kind: still the summary', (
      tester,
    ) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal');
      const intro = '[color=red][spoiler=x][/color]內容[color=red][/spoiler][/color]';
      await tester.enterText(_formField('标题'), 'T');
      await tester.enterText(_formField('介绍'), intro);
      await tester.pump();
      await switchKind(tester, '懸賞');
      // The nesting repaired as the editor takes a post in.
      expect(editor(tester).toForumBBCode(), isNot(contains(intro)));
      await tester.enterText(_titleField, 'RT');
      await tester.pump();
      await switchKind(tester, '普通帖子');
      expect(formText(tester, '介绍'), '$intro\nRT');
      await _unpump(tester);
    });

    testWidgets('lines added after a summary whose last value ends in a space: those lines alone go into the form', (
      tester,
    ) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal');
      await tester.enterText(_formField('介绍'), '帶過去的介紹');
      await tester.enterText(_formField('解压密码'), 'abc ');
      await tester.pump();
      await switchKind(tester, '懸賞');
      expect(editor(tester).toForumBBCode(), '介绍：\n帶過去的介紹\n解压密码：abc ');
      editor(tester)
        ..moveCursorToEnd()
        ..insertTextAtCursor('\n懸賞頁加的一行');
      await tester.pump();
      await switchKind(tester, '普通帖子');
      expect(formText(tester, '解压密码'), 'abc ');
      expect(formText(tester, '介绍'), '帶過去的介紹\n懸賞頁加的一行');
      await _unpump(tester);
    });

    testWidgets('to the poll editor and back with a title written there: the title alone goes into the form', (
      tester,
    ) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal', pollEditor: true);
      await tester.enterText(_formField('标题'), '投票前的標題');
      await tester.enterText(_formField('介绍'), '投票前的介紹');
      await tester.pump();
      await tester.tap(find.byTooltip('改為發起投票'));
      await _settle(tester);
      expect(find.byType(PollCreatePage), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, '主題'), '投票頁寫的標題');
      await tester.pump();
      await tester.tap(find.byTooltip('改為一般主題'));
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(find.byType(PostEditPage), findsOneWidget);
      expect(formText(tester, '标题'), '投票前的標題');
      expect(formText(tester, '介绍'), '投票前的介紹\n投票頁寫的標題');
      await _unpump(tester);
    });

    testWidgets('to the poll editor and back with a title written there, a value of BBCode in the form: the title alone '
        'goes into the form', (tester) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal', pollEditor: true);
      await tester.enterText(_formField('标题'), '投票前的標題');
      await tester.enterText(_formField('介绍'), '[color=red]紅字[/color]');
      await tester.pump();
      await tester.tap(find.byTooltip('改為發起投票'));
      await _settle(tester);
      expect(find.byType(PollCreatePage), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, '主題'), '投票頁寫的標題');
      await tester.pump();
      await tester.tap(find.byTooltip('改為一般主題'));
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(find.byType(PostEditPage), findsOneWidget);
      // The poll editor holds the post as plain text: the summary as it was made, not as the forum's editor writes it.
      expect(formText(tester, '标题'), '投票前的標題');
      expect(formText(tester, '介绍'), '[color=red]紅字[/color]\n投票頁寫的標題');
      await _unpump(tester);
    });

    testWidgets('to the poll editor and back with a title written there, a value the editor cannot write back (an '
        'image left open after a block): the title alone goes into the form', (tester) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal', pollEditor: true);
      await tester.enterText(_formField('标题'), '投票前的標題');
      await tester.enterText(_formField('介绍'), '[free][img]');
      await tester.pump();
      await tester.tap(find.byTooltip('改為發起投票'));
      await _settle(tester);
      expect(find.byType(PollCreatePage), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, '主題'), '投票頁寫的標題');
      await tester.pump();
      await tester.tap(find.byTooltip('改為一般主題'));
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(formText(tester, '标题'), '投票前的標題');
      expect(formText(tester, '介绍'), '[free][img]\n投票頁寫的標題');
      await _unpump(tester);
    });

    for (final value in ['[free][img]', '[spoiler=x][img]']) {
      testWidgets('a value "$value" the parser of the editor of another kind cannot write back: the summary there as '
          'typed, the values back after', (tester) async {
        FormPostRepository.resetAbsence();
        forum.form = _musicForm();
        await pump(tester, kind: 'normal');
        await tester.enterText(_formField('标题'), 'T');
        await tester.enterText(_formField('介绍'), value);
        await tester.pump();
        await switchKind(tester, '懸賞');
        expect(tester.takeException(), isNull);
        expect(page(tester).threadKind, ThreadKind.reward);
        expect(editor(tester).toForumBBCode(), '标题：T\n介绍：\n$value');
        await switchKind(tester, '普通帖子');
        expect(tester.takeException(), isNull);
        expect(page(tester).threadKind, ThreadKind.normal);
        expect(formText(tester, '标题'), 'T');
        expect(formText(tester, '介绍'), value);
        await _unpump(tester);
      });
    }

    testWidgets('to the poll editor from the form: its summary as the post, the form along', (tester) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(tester, kind: 'normal');
      await tester.enterText(_formField('标题'), '投票前的標題');
      await tester.pump();
      await tester.tap(find.byTooltip('改為發起投票'));
      await _settle(tester);
      final transfer = toPoll! as ThreadModeTransfer;
      expect(transfer.subject, isEmpty);
      expect(transfer.body, contains('投票前的標題'));
      expect(transfer.delta, isNull);
      expect((transfer.formPost?['values'] as Map?)?['title'], '投票前的標題');
      await _unpump(tester);
    });

    testWidgets('a form not written in, its defaults shown: nothing goes along, not the summary of its defaults', (
      tester,
    ) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm(defaults: {'format': 'FLAC', 'drive': 'MEGA'});
      await pump(tester, kind: 'normal');
      expect(tester.widget<TextField>(_formField('文件格式')).controller!.text, 'FLAC');
      await tester.tap(find.byTooltip('改為發起投票'));
      await _settle(tester);
      final transfer = toPoll! as ThreadModeTransfer;
      expect((transfer.subject, transfer.body, transfer.formPost), ('', '', null));
      await _unpump(tester);
    });

    testWidgets('a form not written in, to another kind and back: no draft there, the form as it was', (tester) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm(defaults: {'format': 'FLAC'});
      await pump(tester, kind: 'normal');
      await tester.tap(find.byType(PopupMenuButton<ThreadKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('懸賞').last);
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(page(tester).threadKind, ThreadKind.reward);
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      expect(await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7'))), isNull, reason: 'nothing written');

      await tester.tap(find.byType(PopupMenuButton<ThreadKind>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('普通帖子').last);
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('form-post-view')), findsOneWidget);
      expect(tester.widget<TextField>(_formField('文件格式')).controller!.text, 'FLAC');
      expect(tester.widget<TextField>(_formField('介绍')).controller!.text, isEmpty);
      await _unpump(tester);
    });

    testWidgets('the form carried where the forum gives the tags alone: to the poll editor with the tags typed here', (
      tester,
    ) async {
      FormPostRepository.resetAbsence();
      forum.form = {..._musicForm(), 'templates': <Object>[]};
      await pump(
        tester,
        kind: 'normal',
        transfer: const ThreadModeTransfer(
          uid: 1031,
          fid: '7',
          subject: '',
          body: '标题：帶過來的標題',
          formPost: {
            'tpl': 1,
            'values': {'title': '帶過來的標題'},
          },
        ),
      );
      expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
      await tester.enterText(_formField('书名'), '某书');
      await tester.pump();
      await tester.tap(find.byTooltip('改為發起投票'));
      await _settle(tester);
      final transfer = toPoll! as ThreadModeTransfer;
      expect(transfer.body, '标题：帶過來的標題');
      expect(transfer.formPost, {
        'tpl': 1,
        'values': {'title': '帶過來的標題'},
        'tags': ['某书', ''],
      });
      await _unpump(tester);
    });

    testWidgets('to the poll editor from the form: the uploads go along, the poll editor hands them back', (
      tester,
    ) async {
      FormPostRepository.resetAbsence();
      forum.form = _musicForm();
      await pump(
        tester,
        kind: 'normal',
        transfer: const ThreadModeTransfer(
          uid: 1031,
          fid: '7',
          subject: '',
          body: '介绍：[attachimg]301[/attachimg]',
          attachNew: [301],
          formPost: {
            'tpl': 1,
            'values': {'intro': '[attachimg]301[/attachimg]'},
          },
        ),
      );
      expect(tester.widget<TextField>(_formField('介绍')).controller!.text, '[attachimg]301[/attachimg]');
      await tester.tap(find.byTooltip('改為發起投票'));
      await _settle(tester);
      final transfer = toPoll! as ThreadModeTransfer;
      expect(transfer.attachNew, [301]);
      expect((transfer.formPost?['values'] as Map?)?['intro'], '[attachimg]301[/attachimg]');
      await _unpump(tester);
    });

    testWidgets('an image going up: the kind and the poll editor wait for it; it goes along once it is there', (
      tester,
    ) async {
      final tmp = Directory.systemTemp.createTempSync('tsdm_kind_upload_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(channel, (call) async => '${tmp.path}/tmp');
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final image = File('${tmp.path}/shot.png')..writeAsBytesSync(img.encodePng(img.Image(width: 2, height: 2)));
      forum.uploadGate = Completer<void>();
      await pump(tester, kind: 'normal');
      await tester.enterText(_titleField, '有圖的標題');
      tester.widget<ImageDropArea>(find.byType(ImageDropArea)).onImages!([image.path]);
      for (var i = 0; i < 10 && !forum.requests.any((r) => r.method == 'POST'); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(forum.requests.where((r) => r.method == 'POST'), hasLength(1), reason: 'the image going up');
      bool kindsEnabled() =>
          tester.widget<PopupMenuButton<ThreadKind>>(find.byType(PopupMenuButton<ThreadKind>)).enabled;
      IconButton toPollButton() => tester.widget<IconButton>(
        find.ancestor(of: find.byTooltip('改為發起投票'), matching: find.byType(IconButton)),
      );
      // Its answer would reach an editor no longer there: the image in neither post.
      expect(kindsEnabled(), isFalse);
      expect(toPollButton().onPressed, isNull);

      forum.uploadGate!.complete();
      await _settle(tester);
      expect(editor(tester).toForumBBCode(), contains('[attachimg]${_Forum.uploadAid}[/attachimg]'));
      expect(kindsEnabled(), isTrue);
      expect(toPollButton().onPressed, isNotNull);
      await switchKind(tester, '懸賞');
      expect(page(tester).threadKind, ThreadKind.reward);
      expect(editor(tester).toForumBBCode(), contains('[attachimg]${_Forum.uploadAid}[/attachimg]'));
      await tester.tap(find.byTooltip('改為發起投票'));
      await _settle(tester);
      expect((toPoll! as ThreadModeTransfer).attachNew, [_Forum.uploadAid]);
      await _unpump(tester);
    });

    testWidgets('a kind chosen in the menu opened before an image began going up, or a tap on the poll editor before '
        'the bar was built again: the page stays until the image is there', (tester) async {
      final tmp = Directory.systemTemp.createTempSync('tsdm_kind_upload_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(channel, (call) async => '${tmp.path}/tmp');
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final image = File('${tmp.path}/shot.png')..writeAsBytesSync(img.encodePng(img.Image(width: 2, height: 2)));
      forum.uploadGate = Completer<void>();
      toPoll = null;
      await pump(tester, kind: 'normal');
      await tester.enterText(_titleField, '有圖的標題');
      await tester.pump();
      // Taken while the button was on: a tap handled before the bar is built again calls it.
      final tapToPoll = tester
          .widget<IconButton>(find.ancestor(of: find.byTooltip('改為發起投票'), matching: find.byType(IconButton)))
          .onPressed!;
      // The menu open (a desktop drop is not behind it) when the image begins going up.
      await tester.tap(find.byType(PopupMenuButton<ThreadKind>));
      await tester.pumpAndSettle();
      tester.widget<ImageDropArea>(find.byType(ImageDropArea)).onImages!([image.path]);
      for (var i = 0; i < 10 && !forum.requests.any((r) => r.method == 'POST'); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(forum.requests.where((r) => r.method == 'POST'), hasLength(1), reason: 'the image going up');
      await tester.tap(find.text('懸賞').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      tapToPoll();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(page(tester).threadKind, ThreadKind.normal);
      expect(toPoll, isNull, reason: 'not left for the poll editor');

      forum.uploadGate!.complete();
      await _settle(tester);
      expect(page(tester).threadKind, ThreadKind.normal);
      expect(editor(tester).toForumBBCode(), contains('[attachimg]${_Forum.uploadAid}[/attachimg]'));
      await _unpump(tester);
    });

    testWidgets('a draft written as a reward thread is restored in the reward editor, with its price', (tester) async {
      drafts.save(
        1031,
        LocalDraft(
          key: LocalDraftKey.newThread('7'),
          body: '懸賞草稿內文',
          subject: '懸賞草稿標題',
          updatedAt: DateTime(2026, 11, 7),
          threadKind: 'reward',
          rewardPrice: 60,
          typeId: '5',
          delta: jsonEncode([
            {'insert': '從文件來的內文\n'},
          ]),
        ),
      );
      await _wait(tester, drafts.pendingWrites);
      await pump(tester, kind: 'normal');
      expect(page(tester).threadKind, ThreadKind.normal);
      expect(find.byKey(const ValueKey('draft-offer-banner')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
      await _settle(tester);
      await _io(tester);
      await tester.pumpAndSettle();
      expect(page(tester).threadKind, ThreadKind.reward);
      expect(find.text('懸賞草稿標題'), findsWidgets);
      expect(find.text('60'), findsOneWidget);
      // The draft is the reward editor's own now: not offered again, kept as written.
      expect(find.byKey(const ValueKey('draft-offer-banner')), findsNothing);
      final stored = await _wait(tester, drafts.list(1031));
      expect(stored, hasLength(1));
      expect(stored.single.threadKind, 'reward');
      expect(stored.single.rewardPrice, 60);
      expect(forum.requests.where((r) => r.uri.queryParameters['special'] == '3'), isNotEmpty);
      // The thread type and the editor's own document came along.
      expect(find.text('其他'), findsWidgets);
      await _unpump(tester);
      final kept = await _wait(tester, drafts.load(1031, LocalDraftKey.newThread('7')));
      expect(kept?.body, '從文件來的內文');
      expect(kept?.typeId, '5');
    });

    // Restored in the editor of another kind (the form is the ordinary thread's), through the switch to its kind as in
    // place: the form's own draft (no title, its summary made with a label renamed since) brings its values alone; a
    // copy written on in the forum's editor with its older form (the editor's empty title kept) has its post kept
    // aside, told.
    for (final (what, subject, body, aside) in [
      ("the form's own, a label of its template renamed since", null, '标题：留著的標題\n簡介：\n留著的介紹', false),
      ("written on in the forum's editor with its older form", '', '在編輯器寫的內文', true),
    ]) {
      testWidgets('a draft of the form, $what, restored in the reward editor: the form of an ordinary thread with its '
          'values', (tester) async {
        FormPostRepository.resetAbsence();
        forum.form = _musicForm();
        drafts.save(
          1031,
          LocalDraft(
            key: LocalDraftKey.newThread('7'),
            subject: subject,
            body: body,
            updatedAt: DateTime(2026, 11, 7),
            threadKind: 'normal',
            formPost: const {
              'tpl': 1,
              'values': {'title': '留著的標題', 'intro': '留著的介紹'},
            },
          ),
        );
        await _wait(tester, drafts.pendingWrites);
        await pump(tester, kind: 'reward');
        await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
        await _settle(tester);
        await _io(tester);
        await tester.pumpAndSettle();
        expect(page(tester).threadKind, ThreadKind.normal);
        expect([formText(tester, '标题'), formText(tester, '介绍')], ['留著的標題', '留著的介紹']);
        expect(
          find.text(tester.element(find.byType(PostEditPage)).t.formPost.draftNotPlaced),
          aside ? findsOneWidget : findsNothing,
        );
        expect(await keptAside(tester), [if (aside) (subject, body)]);
        await _unpump(tester);
      });
    }
  });
}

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

/// [future], once the frames let it complete.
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

Future<void> _unpump(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await _io(tester);
  await tester.pump(const Duration(seconds: 3));
}
