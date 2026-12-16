/// The place inside a long floor where the reading stopped is gone on with (read-5).
///
/// Where the reading stopped was the floor at the top of the list only. A long first floor (a novel chapter, a guide)
/// read half way was kept as the start of the thread: opened again it showed its top, with nothing offered. Going on
/// with any other floor landed on the floor's top, however far into it the reading went.
///
/// The list now tells how far its top is into a floor taller than itself, in thousandths of the floor's height; the
/// thread page keeps that place with the reading position (beside the visit record, in the settings: the records and
/// the cross-device sync stay as they are). A first floor read into past its first screen is offered ("上次看到第 1 樓約
/// N% 處"), and going on with a floor lands at the place inside it, held there while the list settles. A reading
/// position the sync takes in resets the place.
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
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart' show AuthStatus, AuthStatusAuthed;
import 'package:tsdm_client/features/blocking/cubit/user_block_cubit.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/blocking/utils/thread_author_cache.dart';
import 'package:tsdm_client/features/favorite/repository/favorite_repository.dart';
import 'package:tsdm_client/features/jump_page/cubit/jump_page_cubit.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/reading_progress/cubit/reading_progress_cubit.dart';
import 'package:tsdm_client/features/reading_progress/models/reading_progress.dart';
import 'package:tsdm_client/features/reading_progress/repository/reading_places.dart';
import 'package:tsdm_client/features/reading_progress/repository/reading_progress_store.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/sync/repository/sync_local_store.dart';
import 'package:tsdm_client/features/thread/v1/bloc/thread_bloc.dart';
import 'package:tsdm_client/features/thread/v1/view/thread_page.dart';
import 'package:tsdm_client/features/thread/v1/widgets/floor_place.dart';
import 'package:tsdm_client/features/thread/v1/widgets/post_list.dart';
import 'package:tsdm_client/features/thread_visit_history/repository/thread_visit_history_repository.dart';
import 'package:tsdm_client/features/thread_visit_history/widgets/thread_visit_history_card.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/models/thread_open_position.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);
const _bob = UserLoginInfo(username: 'Bob', uid: 1001);
const _tid = 7531;

// ---------------------------------------------------------------------------------------------------------------------
// The list of floors alone.

Post _post(int floor) => Post(
  postID: '${80000 + floor}',
  postFloor: floor,
  author: const User(name: 'Bob', url: 'u'),
  publishTime: DateTime(2026, 12, 13),
  data: 'floor $floor',
  replyAction: null,
  rateAction: null,
  lastEditUsername: null,
  lastEditTime: null,
  shareLink: null,
  page: 1,
  isDraft: false,
  packetAllTaken: false,
);

/// The floors 1 to 20 of a thread, as tall as [heights] says (200 by default), opened at the start, or at
/// [initialFloor] with [initialPermille] as the place inside the floor scrolled to.
class _Floors extends StatefulWidget {
  const _Floors({
    required this.controller,
    required this.listKey,
    required this.heights,
    this.initialFloor,
    this.initialPermille,
    super.key,
  });

  final ScrollController controller;
  final GlobalKey<PostListState> listKey;
  final Map<int, double> heights;
  final int? initialFloor;
  final int? initialPermille;

  @override
  State<_Floors> createState() => _FloorsState();
}

class _FloorsState extends State<_Floors> {
  final List<Post> posts = List.generate(20, (i) => _post(i + 1));
  late final Map<int, double> heights = Map.of(widget.heights);
  String? target;
  int serial = 0;
  late int? permille = widget.initialPermille;
  final tops = <({int floor, bool atThreadTop, int? permille})>[];

  /// Bring floor [floor] into view, [permille] into it.
  void scrollTo(int floor, {int? permille}) => setState(() {
    target = '${80000 + floor}';
    this.permille = permille;
    serial++;
  });

  /// Floor [floor] laid out [height] tall (its pictures loaded).
  void grow(int floor, double height) => setState(() => heights[floor] = height);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: PostList(
      key: widget.listKey,
      threadID: '$_tid',
      title: 'Thread title',
      postList: posts,
      canLoadMore: false,
      scrollController: widget.controller,
      latestModAct: null,
      useDivider: true,
      initialPostID: switch (widget.initialFloor) {
        final floor? => 80000 + floor,
        null => null,
      },
      scrollTargetPid: target,
      scrollTargetSerial: serial,
      scrollTargetPermille: permille,
      widgetBuilder: (_, post) => SizedBox(
        height: heights[post.postFloor] ?? 200,
        child: Text('floor ${post.postFloor}', key: ValueKey('floor-${post.postFloor}')),
      ),
      onTopFloorChanged: (post, {required atThreadTop, permille}) =>
          tops.add((floor: post.postFloor!, atThreadTop: atThreadTop, permille: permille)),
    ),
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// The thread page on a fake forum.

int _pidOf(int floor) => 9800000 + floor;

/// The forum: thread pages of 10 floors (3 pages, 29 replies) as web pages; records the pages asked.
final class _Forum implements HttpClientAdapter {
  final pages = <int>[];

  /// Pages that fail to load (no network) while they are in it.
  final failing = <int>{};

  /// Floors far taller than the screen: the first one (a novel chapter) and one on the last page, unless a test says
  /// otherwise.
  final long = {1, 25};

  /// Floors the thread does not have any more (deleted).
  final missing = <int>{};

  /// The first page shows a copy of floor 25 as a hot reply, right after the first floor.
  bool hotOnFirstPage = false;

  /// How long the forum takes to answer: at once unless a test says otherwise.
  Duration latency = Duration.zero;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final page = int.tryParse(options.uri.queryParameters['page'] ?? '') ?? 1;
    pages.add(page);
    if (latency > Duration.zero) {
      await Future<void>.delayed(latency);
    }
    if (failing.contains(page)) {
      throw DioException.connectionError(requestOptions: options, reason: 'offline');
    }
    return ResponseBody.fromString(
      _threadPage(page),
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}

  /// Floor [floor], or its copy as a hot reply ([hot]: the forum numbers it -1).
  String _floor(int floor, {bool hot = false}) {
    final pid = _pidOf(floor);
    final lines = long.contains(floor) ? 150 : 6;
    return '''
<div id="post_$pid"><table><tbody><tr>
<td class="pls"></td>
<td class="plc"><div class="pi"><strong><a href="forum.php?mod=redirect&goto=findpost&pid=$pid"><em>${hot ? -1 : floor}</em></a>
</strong><div class="authi"><a href="home.php?mod=space&amp;uid=1001" class="xi2">Bob</a></div></div>
<div class="pct"><div class="pcb"><div class="t_f" id="postmessage_$pid">floor $floor text<br />${'line<br />' * lines}
</div></div></div></td>
</tr></tbody></table></div>''';
  }

  /// Page [page] of 3, 10 floors each (30 floors, 29 replies).
  String _threadPage(int page) {
    final pager =
        '<div class="pg">${[
          for (var i = 1; i <= 3; i++) i == page ? '<strong>$i</strong>' : '<a href="forum.php?mod=viewthread&tid=$_tid&page=$i">$i</a>',
        ].join()}<label><input type="text" name="custompage"/><span title="共 3 页"> / 3 页</span></label></div>';
    final floors = [
      for (var f = (page - 1) * 10 + 1; f <= page * 10; f++) ...[
        if (!missing.contains(f)) _floor(f),
        if (f == 1 && hotOnFirstPage) _floor(25, hot: true),
      ],
    ];
    return '''
<html><head><link rel="canonical" href="forum.php?mod=viewthread&tid=$_tid" /></head><body>
$pager
<div id="postlist"><table><tr><td><span class="xi1">100</span><span class="xi1">29</span></td></tr></table>
<h1 class="ts"><span id="thread_subject">Thread title</span></h1><div class="bm">
${floors.join('\n')}
</div></div>
</body></html>''';
  }
}

/// Every image request fails at once.
final class _NoImages implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

final class _Notifications extends Fake implements NotificationBloc {
  @override
  void add(NotificationEvent event) {}

  @override
  NotificationState get state => const NotificationState(status: NotificationStatus.success);

  @override
  Stream<NotificationState> get stream => const Stream.empty();

  @override
  bool get isClosed => false;

  @override
  Future<void> close() async {}
}

/// A [MemoryReadingProgressStore] that tells what it was asked to keep, and how.
final class _RecordingStore implements ReadingProgressStore {
  final memory = MemoryReadingProgressStore();
  final saves = <({int tid, ReadingProgress progress, bool placeOnly})>[];

  @override
  Stream<Map<int, ReadingProgress>> watch(int uid) => memory.watch(uid);

  @override
  Future<void> save(int uid, int tid, ReadingProgress progress, {bool placeOnly = false}) {
    saves.add((tid: tid, progress: progress, placeOnly: placeOnly));
    return memory.save(uid, tid, progress, placeOnly: placeOnly);
  }
}

/// The account in use, changed by [switchTo] as the quick account switch does (without its cookies and rows).
final class _SwitchableAuth extends AuthenticationRepository {
  _SwitchableAuth(this._user);

  UserLoginInfo _user;
  final _statuses = StreamController<AuthStatus>.broadcast();

  @override
  UserLoginInfo? get currentUser => _user;

  @override
  int? get effectiveCurrentUid => _user.uid;

  @override
  Stream<AuthStatus> get status => _statuses.stream;

  void switchTo(UserLoginInfo user) {
    _user = user;
    _statuses.add(AuthStatusAuthed(user));
  }

  @override
  Future<void> dispose() async {
    await _statuses.close();
    await super.dispose();
  }
}

/// Storage the other side of the database (the Android background service) holds past the retries.
final class _LockedStorage extends StorageProvider {
  _LockedStorage(AppDatabase db) : super(db, {}, {});

  @override
  Future<T> exclusively<T>(Future<T> Function() action) async => throw StateError('database is locked');
}

/// Storage that counts the write locks taken ([StorageProvider.exclusively]).
final class _CountingStorage extends StorageProvider {
  _CountingStorage(AppDatabase db) : super(db, {}, {});

  int locks = 0;

  @override
  Future<T> exclusively<T>(Future<T> Function() action) {
    locks++;
    return super.exclusively(action);
  }
}

/// Storage whose reads of a settings row fail.
final class _UnreadableStorage extends StorageProvider {
  _UnreadableStorage(AppDatabase db) : super(db, {}, {});

  @override
  Future<String?> getStringQuietly(String key) async => throw StateError('disk I/O error');
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(useConsoleLogs: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  group('the list of floors', () {
    Future<(ScrollController, GlobalKey<PostListState>, GlobalKey<_FloorsState>)> pump(
      WidgetTester tester, {
      Map<int, double> heights = const {},
      int? initialFloor,
      int? initialPermille,
    }) async {
      final controller = ThreadScrollController();
      addTearDown(controller.dispose);
      final listKey = GlobalKey<PostListState>();
      final key = GlobalKey<_FloorsState>();
      await tester.pumpWidget(
        BlocProvider(
          create: (_) => JumpPageCubit(),
          child: MaterialApp(
            home: _Floors(
              controller: controller,
              listKey: listKey,
              heights: heights,
              initialFloor: initialFloor,
              initialPermille: initialPermille,
              key: key,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      return (controller, listKey, key);
    }

    Future<void> pass(WidgetTester tester, Duration d) async {
      for (var t = Duration.zero; t < d; t += const Duration(milliseconds: 50)) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    /// The top of floor [floor] on screen: above the list (negative) when the list is scrolled into it.
    double topOf(WidgetTester tester, int floor) => tester.getTopLeft(find.byKey(ValueKey('floor-$floor'))).dy;

    testWidgets('tells how far its top is into a floor taller than the list, nothing for a shorter one', (
      tester,
    ) async {
      final (controller, _, key) = await pump(tester, heights: {1: 3000});
      final host = key.currentState!;
      expect(host.tops.last, (floor: 1, atThreadTop: true, permille: null), reason: 'the title above the first floor');

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500), touchSlopY: 0);
      await pass(tester, const Duration(milliseconds: 500));
      // The first floor starts at the zero offset of the list.
      expect(host.tops.last.floor, 1);
      expect(host.tops.last.permille, closeTo(controller.offset / 3000 * 1000, 1));
      expect(host.tops.last.permille, greaterThan(400));

      // Floors of 200 at the top: shown whole from their top, no place inside them.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -2500), touchSlopY: 0);
      await pass(tester, const Duration(milliseconds: 500));
      expect(host.tops.last.floor, greaterThan(1));
      expect(host.tops.last.permille, isNull);
    });

    testWidgets(
      'a floor brought into view with a place inside it lands there at once and is held there while it grows; '
      'brought into view without one, at its top',
      (tester) async {
        final (controller, listKey, key) = await pump(tester, heights: {12: 2400});
        final host = key.currentState!..scrollTo(12, permille: 500);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        expect(topOf(tester, 12), closeTo(-1200, 2), reason: 'half of the floor above the list before the first tick');

        // Its pictures loaded within the hold: the same share of the taller floor.
        host.grow(12, 3200);
        await pass(tester, const Duration(milliseconds: 400));
        expect(topOf(tester, 12), closeTo(-1600, 2));
        expect(host.tops.last, (floor: 12, atThreadTop: false, permille: 500));
        await pass(tester, const Duration(seconds: 3));
        expect(topOf(tester, 12), closeTo(-1600, 2), reason: 'left there once the hold is over');

        // A hit of the search: the top of its floor, as before.
        listKey.currentState!.revealPost('${80000 + 12}');
        await pass(tester, const Duration(milliseconds: 300));
        expect(topOf(tester, 12), closeTo(0, 2));
        await pass(tester, const Duration(seconds: 3));
        expect(controller.offset, greaterThan(0));
      },
    );

    testWidgets('a floor that fits the list now (its pictures not loaded, a wider window) is shown from its top, '
        'whatever place was kept inside it', (tester) async {
      final (_, _, key) = await pump(tester, heights: {12: 400});
      final host = key.currentState!..scrollTo(12, permille: 600);
      await pass(tester, const Duration(milliseconds: 400));
      expect(topOf(tester, 12), closeTo(0, 2), reason: 'not 240 of its 400 above the list of 600');
      expect(host.tops.last, (floor: 12, atThreadTop: false, permille: null));
      await pass(tester, const Duration(seconds: 3));
      expect(topOf(tester, 12), closeTo(0, 2));
    });

    testWidgets('a floor that grows past the list within the hold gets its place then', (tester) async {
      final (_, _, key) = await pump(tester, heights: {12: 400});
      final host = key.currentState!..scrollTo(12, permille: 500);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(topOf(tester, 12), closeTo(0, 2));

      host.grow(12, 2400);
      await pass(tester, const Duration(milliseconds: 400));
      expect(topOf(tester, 12), closeTo(-1200, 2));
      expect(host.tops.last, (floor: 12, atThreadTop: false, permille: 500));
      await pass(tester, const Duration(seconds: 3));
    });

    testWidgets('opened at a floor (a link to it, floors loaded again at it) with no floor scrolled to: at its top, '
        'whatever place is given for a floor scrolled to', (tester) async {
      await pump(tester, heights: {12: 2400}, initialFloor: 12, initialPermille: 500);
      await pass(tester, const Duration(milliseconds: 400));
      expect(topOf(tester, 12), closeTo(0, 2), reason: 'not 1200 of its 2400 above the list');
      await pass(tester, const Duration(seconds: 3));
    });

    testWidgets('a place gone to is told back as itself, to the thousandth', (tester) async {
      final (_, _, key) = await pump(tester, heights: {12: 7000 / 3});
      final host = key.currentState!;
      for (final permille in [137, 501, 613]) {
        host.scrollTo(12, permille: permille);
        await pass(tester, const Duration(milliseconds: 400));
        expect(host.tops.last, (floor: 12, atThreadTop: false, permille: permille));
      }
      await pass(tester, const Duration(seconds: 3));
    });
  });

  group('the thread page', () {
    late AppDatabase db;
    late StorageProvider storage;
    late SettingsRepository settings;
    late SettingsBloc settingsBloc;
    late _Forum forum;
    late _RecordingStore store;

    setUp(() async {
      TsdmAppApi.reset();
      // The keys reach the page whatever machine runs the test.
      KeyboardShortcutsHost.enabledOverride = true;
      db = AppDatabase(NativeDatabase.memory());
      storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      forum = _Forum();
      store = _RecordingStore();
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerFactory<NetClientProvider>(
          () => NetClientProvider.buildNoCookie(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
        )
        ..registerSingleton<ImageCacheProvider>(
          ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _NoImages())),
        );
      await settings.init();
      settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
      ThreadAuthorCache.clear();
    });

    tearDown(() async {
      KeyboardShortcutsHost.enabledOverride = null;
      await settingsBloc.close();
      await getIt.get<ImageCacheProvider>().dispose();
      await getIt.reset();
      await settings.dispose();
      await db.close();
    });

    /// Let the requests (real futures) and the frames they cause finish.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// The thread page as a list opens it (no page, no floor), under the providers of the app; for Alice, or for the
    /// account of [switchable], followed by where the reading stopped as in the app.
    Future<ReadingProgressCubit> pumpThread(WidgetTester tester, {_SwitchableAuth? switchable}) async {
      final auth = switchable ?? AuthenticationRepository(user: _alice);
      final blocks = UserBlockRepository(storage);
      final info = NotificationInfoRepository();
      final counts = NotificationStateCubit(info);
      final cubit = UserBlockCubit(repository: blocks, currentUid: () => _alice.uid, authStatus: auth.status);
      final progress = switchable == null
          ? ReadingProgressCubit(store: store, uid: _alice.uid)
          : ReadingProgressCubit(store: store, authenticationRepository: switchable);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('the list')),
            routes: [
              GoRoute(
                path: 'thread',
                builder: (_, _) => const ThreadPage(
                  threadID: '$_tid',
                  findPostID: null,
                  pageNumber: '1',
                  overrideReverseOrder: true,
                  overrideWithExactOrder: null,
                ),
              ),
            ],
          ),
        ],
      );
      addTearDown(() async {
        router.dispose();
        await cubit.close();
        await progress.close();
        await info.dispose();
        await counts.close();
        await blocks.dispose();
        await auth.dispose();
      });
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpWidget(
        TranslationProvider(
          child: RepositoryProvider<AuthenticationRepository>.value(
            value: auth,
            child: MultiRepositoryProvider(
              providers: [RepositoryProvider<FavoriteRepository>(create: (_) => FavoriteRepository())],
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<SettingsBloc>.value(value: settingsBloc),
                  BlocProvider<UserBlockCubit>.value(value: cubit),
                  BlocProvider<NotificationBloc>.value(value: _Notifications()),
                  BlocProvider<NotificationStateCubit>.value(value: counts),
                  BlocProvider<ReadingProgressCubit>.value(value: progress),
                ],
                child: MaterialApp.router(
                  routerConfig: router,
                  scaffoldMessengerKey: snackbarKey,
                  // The keys of the app (F5, J), as the app has them around its pages.
                  builder: (context, child) => KeyboardShortcutsHost(onSearch: () {}, onSettings: () {}, child: child!),
                ),
              ),
            ),
          ),
        ),
      );
      unawaited(router.push('/thread'));
      await settle(tester);
      return progress;
    }

    Future<void> leave(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await settle(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    }

    /// The top of the text of floor [floor] on screen, from the top of the list: negative when scrolled into it.
    double topOfFloor(WidgetTester tester, int floor) =>
        tester.getTopLeft(find.textContaining('floor $floor text')).dy - tester.getTopLeft(find.byType(PostList)).dy;

    /// The list stays still past the hold of a jump and the second the reading position waits for.
    Future<void> rest(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    Future<void> remember(ReadingProgress progress) => store.memory.save(_alice.uid!, _tid, progress);

    /// Press the next floor key (J) [times] times, each animation run to its end.
    Future<void> nextFloorKey(WidgetTester tester, int times) async {
      for (var i = 0; i < times; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
        // The animation starts with the next frame.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    /// Drag the floors up by [distance] and stop there before letting go (no fling).
    Future<void> scrollBy(WidgetTester tester, double distance) async {
      final gesture = await tester.startGesture(tester.getCenter(find.byType(PostList)));
      // Past the touch slop first: the list follows the finger from there.
      await gesture.moveBy(const Offset(0, -20));
      await gesture.moveBy(Offset(0, -distance));
      await tester.pump(const Duration(milliseconds: 500));
      await gesture.up();
      await tester.pump();
    }

    Finder banner() => find.byKey(const ValueKey('thread-resume-banner'));

    testWidgets('a long first floor read past its first screen is kept with the place inside it; opened again it is '
        'offered with the share, and "continue" goes there', (tester) async {
      var progress = await pumpThread(tester);
      expect(progress.state.of(_tid), isNull);
      await tester.drag(find.byType(PostList), const Offset(0, -1500));
      await tester.pump(const Duration(milliseconds: 200));
      await rest(tester);
      final kept = progress.state.of(_tid)!;
      expect((kept.page, kept.pid, kept.floor, kept.seenReplies), (1, _pidOf(1), 1, 29));
      expect(kept.permille, inInclusiveRange(100, 900));
      expect(kept.pastFirstScreen, isTrue);
      await leave(tester);

      progress = await pumpThread(tester);
      final percent = (kept.permille! / 10).round();
      expect(find.text(t.threadPage.resume.messageInFloor(floor: 1, percent: percent)), findsOneWidget);
      expect(topOfFloor(tester, 1), greaterThan(0), reason: 'opened at the start, the title above the first floor');
      await tester.tap(find.byKey(const ValueKey('thread-resume-go')));
      await settle(tester);
      expect(banner(), findsNothing);
      expect(forum.pages, [1, 1], reason: 'the first floor is on screen: nothing asked');
      expect(topOfFloor(tester, 1), lessThan(-1000), reason: 'not the top of the floor');
      await rest(tester);
      final again = progress.state.of(_tid)!;
      expect((again.pid, again.floor), (_pidOf(1), 1));
      expect(again.permille, closeTo(kept.permille!, 3), reason: 'where the reading stopped inside the floor');
      await leave(tester);
    });

    testWidgets('read on inside the same floor, only the place moves: the record is not written again', (tester) async {
      final progress = await pumpThread(tester);
      await tester.drag(find.byType(PostList), const Offset(0, -1500));
      await tester.pump(const Duration(milliseconds: 200));
      await rest(tester);
      final first = store.saves.last;
      expect((first.progress.pid, first.progress.floor, first.placeOnly), (_pidOf(1), 1, false));

      await tester.drag(find.byType(PostList), const Offset(0, -300));
      await tester.pump(const Duration(milliseconds: 200));
      await rest(tester);
      final second = store.saves.last;
      expect(second.progress.sameRecordAs(first.progress), isTrue);
      expect(second.progress.permille, greaterThan(first.progress.permille!));
      expect(second.placeOnly, isTrue, reason: 'the record and its time stay as they were written');
      expect(progress.state.of(_tid), second.progress);
      await leave(tester);
    });

    testWidgets('with "continue where I stopped" a long first floor opens at the place inside it', (tester) async {
      await tester.runAsync(() => settings.setValue(SettingsKeys.threadOpenPosition, ThreadOpenPosition.resume.index));
      await remember(ReadingProgress(page: 1, pid: _pidOf(1), floor: 1, seenReplies: 29, permille: 600));
      final progress = await pumpThread(tester);
      expect(forum.pages, [1]);
      expect(topOfFloor(tester, 1), lessThan(-1000));
      await rest(tester);
      expect(progress.state.of(_tid)!.permille, closeTo(600, 3));
      await leave(tester);
    });

    testWidgets('a later floor is gone on with at the place inside it, not at its top', (tester) async {
      await remember(ReadingProgress(page: 3, pid: _pidOf(25), floor: 25, seenReplies: 29, permille: 500));
      final progress = await pumpThread(tester);
      expect(find.text(t.threadPage.resume.messageInFloor(floor: 25, percent: 50)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('thread-resume-go')));
      await settle(tester);
      expect(forum.pages, [1, 3]);
      expect(topOfFloor(tester, 25), lessThan(-1000));
      await rest(tester);
      final kept = progress.state.of(_tid)!;
      expect((kept.page, kept.pid, kept.floor), (3, _pidOf(25), 25));
      expect(kept.permille, closeTo(500, 3));
      await leave(tester);
    });

    testWidgets('going on with a floor whose page fails to load leaves nothing behind: loaded again, a later jump to '
        'that floor goes to its top', (tester) async {
      await tester.runAsync(() => settings.setValue(SettingsKeys.threadOpenPosition, ThreadOpenPosition.resume.index));
      await remember(ReadingProgress(page: 3, pid: _pidOf(25), floor: 25, seenReplies: 29, permille: 500));
      forum.failing.add(3);
      final progress = await pumpThread(tester);
      expect(find.byKey(failureRetryKey), findsOneWidget);

      forum.failing.clear();
      await tester.tap(find.byKey(failureRetryKey));
      await settle(tester);
      expect(find.byType(PostList), findsOneWidget);

      // A floor bookmark of that floor.
      tester
          .element(find.byType(PostList))
          .read<ThreadBloc>()
          .add(ThreadJumpToFloorRequested(25, pid: '${_pidOf(25)}'));
      await settle(tester);
      expect(topOfFloor(tester, 25), inInclusiveRange(0, 200), reason: 'the top of the floor, not the place kept');
      await rest(tester);
      expect(progress.state.of(_tid)!.floor, 25);
      expect(progress.state.of(_tid)!.permille, isNull);
      await leave(tester);
    });

    for (final mode in [ThreadOpenPosition.resume, ThreadOpenPosition.ask]) {
      testWidgets(
        '${mode == ThreadOpenPosition.resume ? 'opened where the reading stopped' : '"continue" taken'}, in a '
        'window the floor fits (the list cannot show the place inside it): left without scrolling, the place stays',
        (
          tester,
        ) async {
          tester.view
            ..physicalSize = const Size(800, 4224)
            ..devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.runAsync(() => settings.setValue(SettingsKeys.threadOpenPosition, mode.index));
          final read = ReadingProgress(page: 3, pid: _pidOf(25), floor: 25, seenReplies: 29, permille: 500);
          await remember(read);
          final progress = await pumpThread(tester);
          if (mode == ThreadOpenPosition.ask) {
            await tester.tap(find.byKey(const ValueKey('thread-resume-go')));
            await settle(tester);
          }
          expect(topOfFloor(tester, 25), inInclusiveRange(0, 200), reason: 'the floor shown whole, from its top');
          await rest(tester);
          await leave(tester);
          expect(progress.state.of(_tid), read, reason: 'not the top of the floor');
        },
      );
    }

    testWidgets('opened where the reading stopped, then the next floor key three times: the reading position follows '
        'the floor in view', (tester) async {
      await tester.runAsync(() => settings.setValue(SettingsKeys.threadOpenPosition, ThreadOpenPosition.resume.index));
      await remember(ReadingProgress(page: 3, pid: _pidOf(25), floor: 25, seenReplies: 29, permille: 500));
      final progress = await pumpThread(tester);
      expect(topOfFloor(tester, 25), lessThan(-1000));
      await rest(tester);
      // No floor after it is built yet: each key scrolls most of a screen on into the floor.
      await nextFloorKey(tester, 3);
      expect(topOfFloor(tester, 25), lessThan(-2000));
      await rest(tester);
      final kept = progress.state.of(_tid)!;
      expect((kept.page, kept.pid, kept.floor), (3, _pidOf(25), 25));
      expect(kept.permille, inInclusiveRange(700, 999), reason: 'where the keys went, not the place gone on with');
      await leave(tester);
    });

    testWidgets('a later floor offered, then the next floor key three times: the reading position follows the floor in '
        'view', (tester) async {
      await remember(ReadingProgress(page: 3, pid: _pidOf(25), floor: 25, seenReplies: 29, permille: 500));
      final progress = await pumpThread(tester);
      expect(banner(), findsOneWidget);
      // The top of the first floor, then most of a screen on into it, twice.
      await nextFloorKey(tester, 3);
      expect(topOfFloor(tester, 1), lessThan(-500));
      await rest(tester);
      expect(banner(), findsNothing, reason: 'read on from the start');
      final kept = progress.state.of(_tid)!;
      expect((kept.page, kept.pid, kept.floor), (1, _pidOf(1), 1));
      expect(kept.permille, inInclusiveRange(100, 400), reason: 'where the keys went, not the floor offered');
      await leave(tester);
    });

    testWidgets(
      'a first floor offered, the offer closed, then the floor paged as the scroll keys do: the place follows',
      (
        tester,
      ) async {
        final read = ReadingProgress(page: 1, pid: _pidOf(1), floor: 1, seenReplies: 29, permille: 600);
        await remember(read);
        final progress = await pumpThread(tester);
        expect(banner(), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('thread-resume-close')));
        await tester.pump();
        expect(banner(), findsNothing);
        // What Page Down and the arrow keys do (the framework's ScrollAction): an animation, which tells no direction.
        final position = tester.widget<PostList>(find.byType(PostList)).scrollController.position;
        for (var i = 0; i < 3; i++) {
          unawaited(
            position.moveTo(
              position.pixels + 400,
              duration: const Duration(milliseconds: 100),
              curve: Curves.easeInOut,
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(topOfFloor(tester, 1), lessThan(-1000));
        await rest(tester);
        final kept = progress.state.of(_tid)!;
        expect((kept.page, kept.pid, kept.floor), (1, _pidOf(1), 1));
        expect(
          kept.permille,
          inInclusiveRange(200, 500),
          reason: 'where the floor was paged to, not the place offered',
        );
        await leave(tester);
      },
    );

    testWidgets('going on with a floor the thread lost lands at the top of the closest one: the place inside the lost '
        'floor is not taken there', (tester) async {
      forum
        ..missing.add(25)
        ..long.add(26);
      await tester.runAsync(() => settings.setValue(SettingsKeys.threadOpenPosition, ThreadOpenPosition.resume.index));
      await remember(ReadingProgress(page: 3, pid: _pidOf(25), floor: 25, seenReplies: 29, permille: 500));
      final progress = await pumpThread(tester);
      expect(forum.pages, [3]);
      expect(topOfFloor(tester, 26), inInclusiveRange(0, 200), reason: 'not half of the floor above the list');
      await rest(tester);
      final kept = progress.state.of(_tid)!;
      expect((kept.page, kept.pid, kept.floor, kept.permille), (3, _pidOf(26), 26, null));
      await leave(tester);
    });

    testWidgets('a hot reply at the top, read into: the floor read to is the next one of the thread, with no place', (
      tester,
    ) async {
      forum
        ..long.remove(1)
        ..hotOnFirstPage = true;
      final progress = await pumpThread(tester);
      await scrollBy(tester, 1500);
      await rest(tester);
      expect(topOfFloor(tester, 25), lessThan(-1000), reason: 'the copy of floor 25 at the top, read into');
      final kept = progress.state.of(_tid)!;
      expect((kept.page, kept.pid, kept.floor, kept.permille), (1, _pidOf(2), 2, null));
      await leave(tester);
    });

    for (final latency in [150, 0]) {
      testWidgets(
        'a refresh inside a floor after going on with another (the page back ${latency == 0 ? 'before the next '
                  'frame' : 'after a frame of waiting'}): the floor read on to comes back where it was read, not at its top nor at '
        'the place gone on with',
        (tester) async {
          forum
            ..long.add(27)
            ..latency = Duration(milliseconds: latency);
          await remember(ReadingProgress(page: 3, pid: _pidOf(25), floor: 25, seenReplies: 29, permille: 500));
          final progress = await pumpThread(tester);
          await tester.tap(find.byKey(const ValueKey('thread-resume-go')));
          await settle(tester);
          expect(topOfFloor(tester, 25), lessThan(-1000));
          await rest(tester);
          // Read on into floor 27, about 400 past its top.
          await scrollBy(tester, 2000);
          await scrollBy(tester, topOfFloor(tester, 27) + 400);
          await rest(tester);
          final before = topOfFloor(tester, 27);
          expect(before, inInclusiveRange(-450, -350));
          final read = progress.state.of(_tid)!;
          expect((read.page, read.pid, read.floor), (3, _pidOf(27), 27));
          expect(read.permille, inInclusiveRange(50, 300), reason: 'about 400 into a floor of 150 lines');
          final loaded = forum.pages.length;

          await tester.sendKeyEvent(LogicalKeyboardKey.f5);
          await settle(tester);
          expect(forum.pages.sublist(loaded), [3]);
          expect(
            topOfFloor(tester, 27),
            closeTo(before, 20),
            reason: 'the text at the top of the list again, within a line',
          );
          await rest(tester);
          final kept = progress.state.of(_tid)!;
          expect((kept.page, kept.pid, kept.floor), (3, _pidOf(27), 27));
          expect(kept.permille, closeTo(read.permille!, 3));
          await leave(tester);
        },
      );
    }

    testWidgets('a refresh inside the first floor: the start of the thread is shown, where the reading was is kept and '
        'offered at the next visit', (tester) async {
      forum.latency = const Duration(milliseconds: 150);
      var progress = await pumpThread(tester);
      await scrollBy(tester, 1500);
      await rest(tester);
      final read = progress.state.of(_tid)!;
      expect((read.page, read.pid, read.floor), (1, _pidOf(1), 1));
      expect(read.permille, inInclusiveRange(100, 900));
      final loaded = forum.pages.length;

      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await settle(tester);
      expect(forum.pages.sublist(loaded), [1]);
      expect(topOfFloor(tester, 1), greaterThan(0), reason: 'the start of the thread, the title above the first floor');
      await rest(tester);
      await leave(tester);
      expect(progress.state.of(_tid), read, reason: 'left without scrolling');

      progress = await pumpThread(tester);
      expect(find.text('上次看到第 1 樓約 ${(read.permille! / 10).round()}% 處'), findsOneWidget);
      await leave(tester);
    });

    for (final (permille, percent) in [(3, 1), (998, 99)]) {
      testWidgets('a place $permille thousandths into the floor is offered as about $percent%', (tester) async {
        await remember(ReadingProgress(page: 3, pid: _pidOf(25), floor: 25, seenReplies: 29, permille: permille));
        await pumpThread(tester);
        expect(find.text('上次看到第 25 樓約 $percent% 處'), findsOneWidget, reason: 'neither 0% nor 100%');
        await leave(tester);
      });
    }

    for (final (size, beside) in [(const Size(320, 568), false), (const Size(800, 600), true)]) {
      testWidgets('the floors at their largest text scale: the offer stays within the list of a window '
          '${size.width.toInt()}x${size.height.toInt()}, its message from the first line, the actions '
          '${beside ? 'beside' : 'below'} it', (tester) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.runAsync(() => settings.setValue<double>(SettingsKeys.threadContentScale, 2));
        await remember(ReadingProgress(page: 3, pid: _pidOf(25), floor: 25, seenReplies: 29, permille: 500));
        await pumpThread(tester);
        double scaleAt(Finder finder) => MediaQuery.textScalerOf(tester.element(finder)).scale(1);
        expect(scaleAt(find.textContaining('floor 1 text').first), threadContentMaxTextScale);

        final message = find.text('上次看到第 25 樓約 50% 處');
        expect(message, findsOneWidget);
        expect(scaleAt(message), 1.5, reason: "the app's text scale, not the floors'");
        final list = tester.getRect(find.byType(PostList));
        final shown = tester.getRect(banner());
        expect(shown.top, greaterThanOrEqualTo(list.top));
        expect(shown.bottom, lessThanOrEqualTo(list.bottom));
        final text = tester.getRect(message);
        expect(text.top, greaterThanOrEqualTo(shown.top), reason: 'its first line shown');
        final go = tester.getRect(find.byKey(const ValueKey('thread-resume-go')));
        if (beside) {
          expect(go.top, lessThan(text.bottom));
        } else {
          expect(go.top, greaterThanOrEqualTo(text.bottom), reason: 'the message as wide as the banner');
        }

        await tester.tap(find.byKey(const ValueKey('thread-resume-go')));
        await settle(tester);
        expect(banner(), findsNothing);
        expect(topOfFloor(tester, 25), lessThan(0));
        await leave(tester);
      });
    }

    testWidgets('another account taken while the thread is open: where it stopped reading is offered and kept, not '
        'where the account before did', (tester) async {
      final auth = _SwitchableAuth(_alice);
      final alice = ReadingProgress(page: 3, pid: _pidOf(25), floor: 25, seenReplies: 29, permille: 500);
      final bob = ReadingProgress(page: 2, pid: _pidOf(12), floor: 12, seenReplies: 29);
      await remember(alice);
      await store.memory.save(_bob.uid!, _tid, bob);
      final progress = await pumpThread(tester, switchable: auth);
      expect(find.text('上次看到第 25 樓約 50% 處'), findsOneWidget);

      auth.switchTo(_bob);
      await settle(tester);
      expect(forum.pages, [1, 1], reason: 'loaded again for the account');
      expect(find.text('上次看到第 25 樓約 50% 處'), findsNothing);
      expect(find.text('上次看到第 12 樓'), findsOneWidget);
      await rest(tester);
      await leave(tester);
      expect(progress.state.uid, _bob.uid);
      expect(progress.state.of(_tid), bob, reason: 'left without scrolling');
      expect((await tester.runAsync(() => store.memory.watch(_alice.uid!).first))![_tid], alice);
    });

    testWidgets('another account that never read the thread taken while the offer is shown: nothing is offered, and '
        'the start of the thread on screen is kept for it, not where the account before stopped', (tester) async {
      final auth = _SwitchableAuth(_alice);
      final alice = ReadingProgress(page: 3, pid: _pidOf(25), floor: 25, seenReplies: 29, permille: 500);
      await remember(alice);
      final progress = await pumpThread(tester, switchable: auth);
      expect(banner(), findsOneWidget);

      auth.switchTo(_bob);
      await settle(tester);
      expect(forum.pages, [1, 1], reason: 'loaded again for the account');
      expect(banner(), findsNothing);
      await rest(tester);
      await leave(tester);
      final kept = progress.state.of(_tid)!;
      expect((kept.page, kept.pid, kept.floor, kept.permille), (1, null, 1, null));
      expect((await tester.runAsync(() => store.memory.watch(_alice.uid!).first))![_tid], alice);
    });

    testWidgets('another account that never read the thread taken after going on with a floor the list cannot show the '
        'place of: the floor on screen is kept for it, without the place the account before stopped at', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(800, 4224)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() => settings.setValue(SettingsKeys.threadOpenPosition, ThreadOpenPosition.resume.index));
      final auth = _SwitchableAuth(_alice);
      final alice = ReadingProgress(page: 3, pid: _pidOf(25), floor: 25, seenReplies: 29, permille: 500);
      await remember(alice);
      final progress = await pumpThread(tester, switchable: auth);
      expect(topOfFloor(tester, 25), inInclusiveRange(0, 200));
      await rest(tester);

      auth.switchTo(_bob);
      await settle(tester);
      expect(forum.pages, [3, 3], reason: 'the page being read, loaded again for the account');
      expect(topOfFloor(tester, 25), inInclusiveRange(0, 200));
      await rest(tester);
      await leave(tester);
      final kept = progress.state.of(_tid)!;
      expect((kept.page, kept.pid, kept.floor, kept.permille), (3, _pidOf(25), 25, null));
      expect((await tester.runAsync(() => store.memory.watch(_alice.uid!).first))![_tid], alice);
    });

    testWidgets('"from the start" offers nothing; left without scrolling, the place stays', (tester) async {
      await tester.runAsync(
        () => settings.setValue(SettingsKeys.threadOpenPosition, ThreadOpenPosition.fromStart.index),
      );
      final read = ReadingProgress(page: 1, pid: _pidOf(1), floor: 1, seenReplies: 29, permille: 600);
      await remember(read);
      final progress = await pumpThread(tester);
      expect(banner(), findsNothing);
      await rest(tester);
      await leave(tester);
      expect(progress.state.of(_tid), read);
    });

    testWidgets('a long first floor read within its first screen is the start of the thread: nothing offered', (
      tester,
    ) async {
      var progress = await pumpThread(tester);
      await tester.drag(find.byType(PostList), const Offset(0, -150));
      await tester.pump(const Duration(milliseconds: 200));
      await rest(tester);
      expect(progress.state.of(_tid), const ReadingProgress(page: 1, floor: 1, seenReplies: 29));
      await leave(tester);

      progress = await pumpThread(tester);
      expect(banner(), findsNothing);
      await leave(tester);
    });
  });

  group('kept beside the visit records', () {
    late AppDatabase db;
    late StorageProvider storage;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      storage = StorageProvider(db, {}, {});
    });

    tearDown(() => db.close());

    /// The visit of thread [tid] recorded, for Alice or the account [uid]: a place is kept only with it.
    Future<void> visit(int tid, {int? uid}) => storage.updateThreadVisitHistory(
      uid: uid ?? _alice.uid!,
      tid: tid,
      fid: 2,
      username: 'Alice',
      threadTitle: 'thread $tid',
      forumName: 'forum',
      visitTime: DateTime(2026, 12, 13),
    );

    test('the place is read back with the record of its floor; a move of the place alone leaves the record and its '
        'time as they are', () async {
      final progressStore = StorageReadingProgressStore(storage);
      Future<Map<int, ReadingProgress>> records() => progressStore.watch(_alice.uid!).first;
      await visit(7);
      const read = ReadingProgress(page: 1, pid: 70, floor: 1, seenReplies: 3, permille: 400);
      await progressStore.save(_alice.uid!, 7, read);
      expect((await records())[7], read);
      expect(await readingPlacesOf(storage, _alice.uid!), {7: (pid: 70, permille: 400)});

      await db.customStatement('UPDATE thread_visit_history SET progress_updated = 1000');
      await progressStore.save(
        _alice.uid!,
        7,
        const ReadingProgress(page: 1, pid: 70, floor: 1, seenReplies: 3, permille: 450),
        placeOnly: true,
      );
      expect((await records())[7]!.permille, 450);
      final row = (await storage.fetchThreadVisitHistoryByUid(_alice.uid!).run()).getOrElse((_) => []).single;
      expect(row.progressUpdated!.millisecondsSinceEpoch, 1000 * 1000, reason: 'the record was not written');

      // On to another floor, at its top: the place goes.
      await progressStore.save(_alice.uid!, 7, const ReadingProgress(page: 2, pid: 80, floor: 12, seenReplies: 3));
      expect((await records())[7], const ReadingProgress(page: 2, pid: 80, floor: 12, seenReplies: 3));
      expect(await readingPlacesOf(storage, _alice.uid!), isEmpty);

      // A place of another floor than the record's is not read back.
      await saveReadingPlace(storage, _alice.uid!, 7, pid: 70, permille: 300);
      expect((await records())[7]!.permille, isNull);
    });

    /// The sync's store of the visits, writing through [places] (the group's storage when null).
    Future<StorageSyncLocalStore> syncOn([StorageProvider? places]) async {
      final settings = SettingsRepository(storage);
      await settings.init();
      final blocks = UserBlockRepository(storage);
      final auth = AuthenticationRepository(user: _alice);
      addTearDown(() async {
        await auth.dispose();
        await blocks.dispose();
        await settings.dispose();
      });
      return StorageSyncLocalStore(
        storage: places ?? storage,
        settings: settings,
        blocks: blocks,
        authentication: auth,
      );
    }

    /// Where the reading of thread 7 stopped on another device, written later than anything here.
    SyncVisit synced() => SyncVisit(
      tid: 7,
      title: 'thread 7',
      fid: 2,
      forumName: 'forum',
      updated: DateTime(2026, 12, 13).millisecondsSinceEpoch,
      progressUpdated: DateTime.now().millisecondsSinceEpoch + 60000,
      page: 1,
      pid: 70,
      floor: 1,
      seenReplies: 5,
    );

    test('a reading position the sync takes in resets the place, on the same floor too', () async {
      final progressStore = StorageReadingProgressStore(storage);
      await visit(7);
      await progressStore.save(
        _alice.uid!,
        7,
        const ReadingProgress(page: 1, pid: 70, floor: 1, seenReplies: 3, permille: 400),
      );
      final sync = await syncOn();
      await sync.saveProgress(_alice.uid!, synced());
      expect(
        (await progressStore.watch(_alice.uid!).first)[7],
        const ReadingProgress(page: 1, pid: 70, floor: 1, seenReplies: 5),
      );
      expect(await readingPlacesOf(storage, _alice.uid!), isEmpty);
    });

    test(
      'the threads written last keep their place, at most $readingPlacesKept; an unreadable row reads as none',
      () async {
        for (var tid = 1; tid <= readingPlacesKept + 2; tid++) {
          await visit(tid);
        }
        await visit(7, uid: 1001);
        for (var tid = 1; tid <= readingPlacesKept + 1; tid++) {
          await saveReadingPlace(storage, _alice.uid!, tid, pid: tid, permille: 10);
        }
        var places = await readingPlacesOf(storage, _alice.uid!);
        expect(places.length, readingPlacesKept);
        expect(places.containsKey(1), isFalse, reason: 'the one written first');
        expect(places[readingPlacesKept + 1], (pid: readingPlacesKept + 1, permille: 10));

        // Written again: the one written last.
        await saveReadingPlace(storage, _alice.uid!, 2, pid: 2, permille: 20);
        await saveReadingPlace(storage, _alice.uid!, readingPlacesKept + 2, pid: 1, permille: 10);
        places = await readingPlacesOf(storage, _alice.uid!);
        expect(places[2], (pid: 2, permille: 20));
        expect(places.containsKey(3), isFalse);
        expect(await readingPlacesOf(storage, 1001), isEmpty, reason: "another account's places are its own");

        await storage.saveString(readingPlacesKey(1001), 'not json');
        expect(await readingPlacesOf(storage, 1001), isEmpty);
        // Nothing in it to keep: written over.
        await saveReadingPlace(storage, 1001, 7, pid: 70, permille: 300);
        expect(await readingPlacesOf(storage, 1001), {7: (pid: 70, permille: 300)});
      },
    );

    test('a place written while the row cannot be read leaves the row as it was', () async {
      await visit(7);
      await visit(8);
      await saveReadingPlace(storage, _alice.uid!, 7, pid: 70, permille: 300);
      await saveReadingPlace(storage, _alice.uid!, 8, pid: 80, permille: 400);
      final unreadable = _UnreadableStorage(db);
      await expectLater(
        saveReadingPlace(unreadable, _alice.uid!, 9, pid: 90, permille: 500),
        throwsA(isA<StateError>()),
      );
      expect(await readingPlacesOf(storage, _alice.uid!), {7: (pid: 70, permille: 300), 8: (pid: 80, permille: 400)});
      expect(await readingPlacesOf(unreadable, _alice.uid!), isEmpty, reason: 'to go on with: the top of the floor');
    });

    group('the places go with the visits they belong to (they list the threads read):', () {
      setUp(() async {
        for (final tid in [7, 8]) {
          await visit(tid);
          await saveReadingPlace(storage, _alice.uid!, tid, pid: tid * 10, permille: 300);
        }
        await visit(7, uid: 1001);
        await saveReadingPlace(storage, 1001, 7, pid: 70, permille: 500);
      });

      test('a record deleted from the history', () async {
        await ThreadVisitHistoryRepo(storage).deleteRecord(uid: _alice.uid!, tid: 7).run();
        expect(await readingPlacesOf(storage, _alice.uid!), {8: (pid: 80, permille: 300)});
        expect((await readingPlacesOf(storage, 1001)).keys, [7], reason: "another account's");
      });

      test('a record the sync deletes', () async {
        await (await syncOn()).deleteVisit(_alice.uid!, 8);
        expect(await readingPlacesOf(storage, _alice.uid!), {7: (pid: 70, permille: 300)});
      });

      test('the whole history, of every account', () async {
        await storage.saveString('readingplaces.${_alice.uid}', 'another row');
        await ThreadVisitHistoryRepo(storage).deleteAllRecords().run();
        expect(await storage.getStringQuietly(readingPlacesKey(_alice.uid!)), isNull);
        expect(await storage.getStringQuietly(readingPlacesKey(1001)), isNull);
        expect(await storage.getString('readingplaces.${_alice.uid}'), 'another row', reason: 'not one of them');
      });

      test('the account removed', () async {
        await storage.deleteUserLoginInfo(_alice.uid!);
        expect(await storage.getStringQuietly(readingPlacesKey(_alice.uid!)), isNull);
        expect((await readingPlacesOf(storage, 1001)).keys, [7], reason: "another account's");
      });

      test('a place written after its record was deleted (the thread page still open) is not kept', () async {
        await ThreadVisitHistoryRepo(storage).deleteRecord(uid: _alice.uid!, tid: 7).run();
        await StorageReadingProgressStore(
          storage,
        ).save(_alice.uid!, 7, const ReadingProgress(page: 1, pid: 70, floor: 1, seenReplies: 3, permille: 600));
        await saveReadingPlace(storage, _alice.uid!, 7, pid: 70, permille: 700);
        expect(await readingPlacesOf(storage, _alice.uid!), {8: (pid: 80, permille: 300)});

        await ThreadVisitHistoryRepo(storage).deleteRecord(uid: _alice.uid!, tid: 8).run();
        await saveReadingPlace(storage, _alice.uid!, 8, pid: 80, permille: 400);
        expect(await storage.getStringQuietly(readingPlacesKey(_alice.uid!)), isNull, reason: 'no thread listed');
      });

      test('the history deleted while the database is held by the other side: the record goes all the same', () async {
        final deleted = await ThreadVisitHistoryRepo(_LockedStorage(db)).deleteRecord(uid: _alice.uid!, tid: 7).run();
        expect(deleted.isRight(), isTrue);
        final records = (await storage.fetchThreadVisitHistoryByUid(_alice.uid!).run()).getOrElse((_) => []);
        expect(records.map((e) => e.tid), [8]);
      });
    });

    test('nothing to change takes no lock: a place to forget that is not there, the place kept already', () async {
      final counting = _CountingStorage(db);
      await visit(7);
      await forgetReadingPlace(counting, _alice.uid!, 7);
      await counting.deleteByUidAndTid(uid: _alice.uid!, tid: 9).run();
      expect(counting.locks, 0, reason: 'nothing to forget');

      await saveReadingPlace(counting, _alice.uid!, 7, pid: 70, permille: 300);
      expect(counting.locks, 1);
      await saveReadingPlace(counting, _alice.uid!, 7, pid: 70, permille: 300);
      await StorageReadingProgressStore(
        counting,
      ).save(_alice.uid!, 7, const ReadingProgress(page: 1, pid: 70, floor: 1, seenReplies: 3, permille: 300));
      expect(counting.locks, 1, reason: 'the place kept already');
      expect(await readingPlacesOf(storage, _alice.uid!), {7: (pid: 70, permille: 300)});

      await forgetReadingPlace(counting, _alice.uid!, 7);
      expect(counting.locks, 2);
      expect(await readingPlacesOf(storage, _alice.uid!), isEmpty);
    });

    test('two places written at once are both kept', () async {
      await visit(7);
      await visit(8);
      await Future.wait([
        saveReadingPlace(storage, _alice.uid!, 7, pid: 70, permille: 300),
        saveReadingPlace(storage, _alice.uid!, 8, pid: 80, permille: 400),
      ]);
      expect(await readingPlacesOf(storage, _alice.uid!), {7: (pid: 70, permille: 300), 8: (pid: 80, permille: 400)});
    });

    test(
      'the progress kept while the database is held by the other side: the record is written all the same',
      () async {
        await visit(7);
        const read = ReadingProgress(page: 2, pid: 80, floor: 12, seenReplies: 3, permille: 500);
        await StorageReadingProgressStore(_LockedStorage(db)).save(_alice.uid!, 7, read);
        expect(
          (await StorageReadingProgressStore(storage).watch(_alice.uid!).first)[7],
          const ReadingProgress(page: 2, pid: 80, floor: 12, seenReplies: 3),
          reason: 'the place not kept: the floor is gone on with from its top',
        );
      },
    );

    test('the sync goes on when the place cannot be forgotten (the database held by the other side)', () async {
      final sync = await syncOn(_LockedStorage(db));
      final progressStore = StorageReadingProgressStore(storage);
      await visit(7);
      // A place to forget (on another floor than the one the sync takes in: it is left behind).
      await saveReadingPlace(storage, _alice.uid!, 7, pid: 60, permille: 300);
      await sync.saveProgress(_alice.uid!, synced());
      expect(
        (await progressStore.watch(_alice.uid!).first)[7],
        const ReadingProgress(page: 1, pid: 70, floor: 1, seenReplies: 5),
      );
      await sync.deleteVisit(_alice.uid!, 7);
      expect(await progressStore.watch(_alice.uid!).first, isEmpty);
    });

    test('the places of an account that has none are read without a word in the log', () async {
      Iterable<TalkerData> told() => talker.history.where((e) => '${e.message}'.contains('readingPlaces'));
      talker.cleanHistory();
      final progressStore = StorageReadingProgressStore(storage);
      await visit(7);
      await progressStore.watch(_alice.uid!).first;
      await progressStore.save(_alice.uid!, 7, const ReadingProgress(page: 2, pid: 80, floor: 12, seenReplies: 3));
      await progressStore.watch(_alice.uid!).first;
      expect(await readingPlacesOf(storage, _alice.uid!), isEmpty);
      expect(told(), isEmpty);
    });
  });

  test('the place alone moves while the record held is the one saved; after the sync wrote another one, the record '
      'is written again', () async {
    final store = _RecordingStore();
    final cubit = ReadingProgressCubit(store: store, uid: _alice.uid);
    addTearDown(cubit.close);
    Future<void> settle() => Future<void>.delayed(Duration.zero);
    ReadingProgress readAt(int permille) =>
        ReadingProgress(page: 1, pid: 70, floor: 1, seenReplies: 3, permille: permille);
    await settle();

    await cubit.save(uid: _alice.uid!, tid: 7, progress: readAt(300));
    await settle();
    await cubit.save(uid: _alice.uid!, tid: 7, progress: readAt(400), placeOnly: true);
    expect(store.saves.map((e) => e.placeOnly), [false, true]);

    // The sync takes in where the reading stopped on another device: another floor.
    await store.memory.save(_alice.uid!, 7, const ReadingProgress(page: 2, pid: 80, floor: 12, seenReplies: 5));
    await settle();
    expect(cubit.state.of(7)!.floor, 12);
    await cubit.save(uid: _alice.uid!, tid: 7, progress: readAt(500), placeOnly: true);
    expect(store.saves.last, (tid: 7, progress: readAt(500), placeOnly: false));
    await settle();
    expect(cubit.state.of(7), readAt(500));
  });

  testWidgets('the history tells the floor read to: a later floor read into, not a first floor read into', (
    tester,
  ) async {
    final store = MemoryReadingProgressStore();
    await store.save(_alice.uid!, 7, const ReadingProgress(page: 1, pid: 70, floor: 1, seenReplies: 3, permille: 400));
    await store.save(_alice.uid!, 8, const ReadingProgress(page: 2, pid: 80, floor: 12, seenReplies: 3, permille: 400));
    final cubit = ReadingProgressCubit(store: store, uid: _alice.uid);
    addTearDown(cubit.close);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    Widget card(int tid) => TranslationProvider(
      child: BlocProvider<ReadingProgressCubit>.value(
        value: cubit,
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                ThreadVisitHistoryCard(
                  ThreadVisitHistoryModel(
                    uid: _alice.uid!,
                    username: 'Alice',
                    threadId: tid,
                    threadTitle: 'thread $tid',
                    forumId: 2,
                    forumName: 'forum',
                    visitTime: DateTime(2026, 12, 13),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(card(7));
    await tester.pump();
    expect(find.text('thread 7'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('visit-history-read-to')),
      findsNothing,
      reason:
          'as for the record of another '
          'account, kept without the place',
    );
    await tester.pumpWidget(card(8));
    await tester.pump();
    expect(find.text(t.threadVisitHistoryPage.readTo(floor: 12)), findsOneWidget);
  });

  test('the place in the model: worth going on with, reached again, the same record', () {
    expect(const ReadingProgress(page: 1, floor: 1).pastFirstScreen, isFalse);
    expect(const ReadingProgress(page: 1, pid: 1, floor: 1).pastFirstScreen, isFalse, reason: 'no place inside it');
    expect(const ReadingProgress(page: 1, pid: 1, floor: 1, permille: 300).pastFirstScreen, isTrue);

    const offer = ReadingProgress(page: 1, pid: 1, floor: 1, permille: 300);
    expect(offer.isReachedAt(floor: 1, permille: null), isFalse, reason: 'the start of the floor');
    expect(offer.isReachedAt(floor: 1, permille: 299), isFalse);
    expect(offer.isReachedAt(floor: 1, permille: 300), isTrue);
    expect(offer.isReachedAt(floor: 2, permille: null), isTrue);
    expect(const ReadingProgress(page: 3, floor: 25).isReachedAt(floor: 25, permille: null), isTrue);

    expect(offer.sameRecordAs(const ReadingProgress(page: 1, pid: 1, floor: 1, permille: 600)), isTrue);
    expect(offer == const ReadingProgress(page: 1, pid: 1, floor: 1, permille: 600), isFalse);
    expect(offer.sameRecordAs(const ReadingProgress(page: 1, pid: 1, floor: 1, seenReplies: 2)), isFalse);

    expect(floorPlaceOf(floorTop: 0, floorHeight: 500, scrolled: 250, viewport: 600), isNull, reason: 'fits the list');
    expect(floorPlaceOf(floorTop: 100, floorHeight: 2000, scrolled: 50, viewport: 600), isNull, reason: 'above it');
    expect(floorPlaceOf(floorTop: 100, floorHeight: 2000, scrolled: 1100, viewport: 600), 500);
    expect(floorPlaceOf(floorTop: 100, floorHeight: 2000, scrolled: 2100, viewport: 600), 999, reason: 'its very end');
    expect(floorPlaceOffset(2000, 500, viewport: 600), 1000);
    expect(floorPlaceOffset(2000, null, viewport: 600), 0);
    expect(floorPlaceOffset(500, 500, viewport: 600), 0, reason: 'fits the list: from its top');
  });

  test('a place gone to reads back as itself, whatever the height of the floor and where it is', () {
    for (final height in [7000 / 3, 1234.5, 3001.7, 650.3]) {
      for (final top in [0.0, 1234.5678, 98765.4321]) {
        for (var permille = 1; permille <= 999; permille++) {
          final scrolled = top + floorPlaceOffset(height, permille, viewport: 600);
          expect(
            floorPlaceOf(floorTop: top, floorHeight: height, scrolled: scrolled, viewport: 600),
            permille,
            reason: 'floor of $height at $top',
          );
        }
      }
    }
  });
}
