/// The settings tab of the new-thread and keyword alerts had no way to add a forum: the forums card listed the
/// watched ones (chips that open or remove one) and nothing else, with none watched only its title and `0/10`. A forum
/// could only be added from its own page, which the tab never said.
///
/// The card has the add button the keywords below it have: it opens the forums of the forum index, the watched ones
/// ticked, and watches the forums picked, in the order picked, up to the limit, which is told once. It only adds: a
/// watched forum unticked in the picker stays watched, its chip removes it. The keyword scope picks from the same
/// index, read once.
library;

import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/forum_watch/cubit/forum_watch_cubit.dart';
import 'package:tsdm_client/features/forum_watch/models/forum_watch_config.dart';
import 'package:tsdm_client/features/forum_watch/repository/forum_watch_store.dart';
import 'package:tsdm_client/features/forum_watch/view/forum_watch_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/forum_home_repository/forum_home_repository.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';

const _uid = 1000;

/// The forums of the index the tests serve.
const _forums = {101: 'Forum A', 102: 'Forum B', 103: 'Forum C', 104: 'Forum D'};

/// A fake X5 expanded forum row (no icon, so no image is fetched).
String _forumRow(int fid, String name) =>
    '<tr class="fl_row"><td class="fl_icn"></td> '
    '<td><h2><a href="forum.php?mod=forumdisplay&amp;fid=$fid">$name</a></h2></td> '
    '<td class="fl_i"><span class="xi2"><span title="10">10</span></span> '
    '<span class="xg1"> / <span title="20">20</span></span></td></tr>';

/// A `forum.php` with one group holding [forums] (fid to name).
String _index(Map<int, String> forums) {
  final rows = forums.entries.map((e) => _forumRow(e.key, e.value)).join();
  return '<html><body><div id="ct"><div class="mn"><div class="fl bm"><div class="bm bmw  cl"> '
      '<div class="bm_h cl"><h2><a href="forum.php?gid=1">Group</a></h2></div> '
      '<div id="category_1" class="bm_c"><table class="fl_tb">$rows<tr class="fl_row"></tr></table></div> '
      '</div></div></div></div></body></html>';
}

/// Serves the forum index while [index] is set, a 404 otherwise, and records every request.
final class _Forum implements HttpClientAdapter {
  String? index;
  final requests = <Uri>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options.uri);
    final body = index;
    if (options.uri.path != '/forum.php' || body == null) {
      return ResponseBody.fromString('not found', 404);
    }
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;
  late ForumWatchStore store;
  late ForumWatchCubit cubit;
  late ForumHomeRepository forumHome;
  late _Forum forum;

  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));
  setUp(() async {
    await LocaleSettings.setLocale(AppLocale.zhCn);
    db = AppDatabase(NativeDatabase.memory());
    storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    forum = _Forum();
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<NetClientProvider>(
        () => NetClientProvider.build(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
      );
    await settings.init();
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
    store = ForumWatchStore(storage);
    cubit = ForumWatchCubit(store: store, storage: storage, uid: _uid);
    forumHome = ForumHomeRepository();
  });

  tearDown(() async {
    await forumHome.dispose();
    await cubit.close();
    await settingsBloc.close();
    await store.dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
    await LocaleSettings.setLocale(AppLocale.en);
  });

  /// The account watches [fids] (none by default), with [keywords] looked for in [scope]. Written in real time: a
  /// database write does not complete in the fake time of a widget test without frames.
  Future<void> watching(
    WidgetTester tester, {
    List<int> fids = const [],
    List<String> keywords = const [],
    KeywordScope scope = const KeywordScope(),
  }) async {
    await tester.runAsync(() async {
      await store.updateConfig(
        _uid,
        (_) => ForumWatchConfig(
          forums: [for (final f in fids) WatchedForum(fid: f, name: 'Watched $f', updated: 1)],
          keywords: [for (final k in keywords) AlertKeyword(text: k, updated: 1)],
          scope: scope,
        ),
      );
      await cubit.reload();
    });
  }

  /// Let the requests, the database writes and the reloads after them run until [done], a frame between each step.
  Future<void> settleUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  bool shown(Finder finder) => finder.evaluate().isNotEmpty;

  /// The settings tab of the page.
  Future<void> pumpSettings(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(800, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepositoryProvider<ForumHomeRepository>.value(
        value: forumHome,
        child: MultiBlocProvider(
          providers: [
            BlocProvider<SettingsBloc>.value(value: settingsBloc),
            BlocProvider<ForumWatchCubit>.value(value: cubit),
          ],
          child: TranslationProvider(
            child: MaterialApp(scaffoldMessengerKey: snackbarKey, home: const ForumWatchPage()),
          ),
        ),
      ),
    );
    await settleUntil(tester, () => shown(find.byKey(const ValueKey('forum-watch-tab-settings'))));
    await tester.tap(find.byKey(const ValueKey('forum-watch-tab-settings')));
    await tester.pumpAndSettle();
  }

  final add = find.byKey(const ValueKey('forum-watch-forum-add'));
  final picker = find.byType(AlertDialog);
  Finder row(int fid) => find.byKey(ValueKey('search-forum-$fid'));
  Finder chip(int fid) => find.byKey(ValueKey('forum-watch-forum-$fid'));
  bool? ticked(WidgetTester tester, int fid) => tester.widget<CheckboxListTile>(row(fid)).value;

  Future<void> pick(WidgetTester tester, List<int> fids) async {
    for (final fid in fids) {
      await tester.tap(row(fid));
      await tester.pump();
    }
    await tester.tap(find.widgetWithText(FilledButton, 'OK'));
  }

  Future<List<(int, String)>> stored(WidgetTester tester) async =>
      (await tester.runAsync(() => store.loadConfig(_uid)))!.forums.map((f) => (f.fid, f.name)).toList();

  testWidgets('with no forum watched, add opens the forums of the index and watches the ones picked', (tester) async {
    await watching(tester);
    await pumpSettings(tester);
    expect(find.text('0/$forumWatchForumMax'), findsOneWidget);
    expect(add, findsOneWidget);
    expect(
      tester.widget<Tooltip>(find.ancestor(of: add, matching: find.byType(Tooltip))).message,
      t.forumWatch.pickForums,
    );

    // The index can not be read: told, no picker.
    await tester.tap(add);
    await settleUntil(tester, () => shown(find.text(t.general.failedToLoad)));
    expect(find.text(t.general.failedToLoad), findsOneWidget);
    expect(picker, findsNothing);

    forum.index = _index(_forums);
    await tester.tap(add);
    await settleUntil(tester, () => shown(picker));
    for (final fid in _forums.keys) {
      expect(ticked(tester, fid), isFalse);
    }
    await pick(tester, [103, 101]);
    await settleUntil(tester, () => shown(chip(101)) && shown(chip(103)));

    expect(chip(101), findsOneWidget);
    expect(chip(103), findsOneWidget);
    expect(find.text('Forum C'), findsOneWidget);
    expect(find.text('2/$forumWatchForumMax'), findsOneWidget);
    // Added in the order picked, each in front of the forums watched before it.
    expect(await stored(tester), [(101, 'Forum A'), (103, 'Forum C')]);
    expect(forum.requests.map((u) => u.path), everyElement('/forum.php'));
  });

  testWidgets('a screen reader hears the tooltip on the add button, not on the header beside it', (tester) async {
    final handle = tester.ensureSemantics();
    await watching(tester);
    await pumpSettings(tester);

    final button = tester.getSemantics(add);
    expect(
      button,
      isSemantics(isButton: true, hasTapAction: true, label: t.forumWatch.add, tooltip: t.forumWatch.pickForums),
    );
    final told = find.semantics.byPredicate((node) => node.tooltip == t.forumWatch.pickForums);
    expect(told, findsOne);
    expect(told.evaluate().single, same(button));
    handle.dispose();
  });

  testWidgets('past the limit, the forums picked first are watched up to it and the limit is told once', (
    tester,
  ) async {
    forum.index = _index(_forums);
    final before = [for (var fid = 1; fid <= forumWatchForumMax - 2; fid++) fid];
    await watching(tester, fids: before);
    await pumpSettings(tester);
    expect(find.text('${before.length}/$forumWatchForumMax'), findsOneWidget);

    await tester.tap(add);
    await settleUntil(tester, () => shown(picker));
    // The watched forums the index does not list are not offered.
    expect(row(1), findsNothing);
    final limit = t.forumWatch.limitReached(forums: forumWatchForumMax, keywords: forumWatchKeywordMax);
    final full = find.text('$forumWatchForumMax/$forumWatchForumMax');
    await pick(tester, [104, 101, 103]);
    // The bar may come before the page has read the second forum back.
    await settleUntil(tester, () => shown(find.text(limit)) && shown(full));

    expect(find.text(limit), findsOneWidget);
    expect(full, findsOneWidget);
    expect(chip(104), findsOneWidget);
    expect(chip(101), findsOneWidget);
    expect(chip(103), findsNothing);
    expect((await stored(tester)).map((e) => e.$1), [101, 104, ...before]);

    // Nothing queued behind the bar.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('unticking a watched forum in the picker keeps it; its chip removes it', (tester) async {
    forum.index = _index(_forums);
    await watching(tester, fids: const [102]);
    await pumpSettings(tester);

    await tester.tap(add);
    await settleUntil(tester, () => shown(picker));
    expect(ticked(tester, 102), isTrue);
    expect(ticked(tester, 104), isFalse);
    await pick(tester, [102, 104]);
    await settleUntil(tester, () => shown(chip(104)));

    expect(chip(102), findsOneWidget);
    expect(find.text('2/$forumWatchForumMax'), findsOneWidget);
    expect(await stored(tester), [(104, 'Forum D'), (102, 'Watched 102')]);

    tester.widget<InputChip>(chip(102)).onDeleted!();
    await settleUntil(tester, () => !shown(chip(102)));
    expect(await stored(tester), [(104, 'Forum D')]);
  });

  testWidgets('the keyword scope picks from the same index, read once', (tester) async {
    forum.index = _index(_forums);
    await watching(tester, keywords: const ['keyword'], scope: const KeywordScope(custom: true));
    await pumpSettings(tester);

    await tester.tap(add);
    await settleUntil(tester, () => shown(picker));
    await pick(tester, [101]);
    await settleUntil(tester, () => shown(chip(101)));

    await tester.tap(find.byKey(const ValueKey('forum-watch-scope-pick')));
    await settleUntil(tester, () => shown(picker));
    expect(ticked(tester, 101), isFalse);
    await pick(tester, [102]);
    await settleUntil(tester, () => shown(find.byKey(const ValueKey('forum-watch-scope-forum-102'))));

    final config = (await tester.runAsync(() => store.loadConfig(_uid)))!;
    expect(config.forums.map((f) => f.fid), [101]);
    expect(config.scope.forums.map((f) => (f.fid, f.name)), [(102, 'Forum B')]);
    expect(forum.requests.where((u) => u.path == '/forum.php'), hasLength(1));
  });
}
