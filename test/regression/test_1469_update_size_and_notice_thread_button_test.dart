/// Two small display fixes.
///
/// * account-8: the progress of the app's own update download reads in sizes, `22.4 MB / 58.4 MB (38%)`, as the
///   attachment downloads do, instead of byte counts, `23482931 字节 / 61238544 字节 (38%)`.
/// * notify-8: the button of the app bar of a notice's reply page says what it does, opening the thread at the floor of
///   the notice in the app; it was labelled "open in browser", with the icon of an external link. It does so also when
///   the page of the floor is not known (the forum's redirect named none, or the notice is loading or did not load),
///   through the notice's findpost link, where it did nothing.
///
/// Synthetic pages only: no network.
library;

import 'dart:async';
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
import 'package:tsdm_client/features/blocking/cubit/user_block_cubit.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/blocking/utils/thread_author_cache.dart';
import 'package:tsdm_client/features/favorite/repository/favorite_repository.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/notification/view/notification_detail_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread_visit_history/bloc/thread_visit_history_bloc.dart';
import 'package:tsdm_client/features/thread_visit_history/repository/thread_visit_history_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/features/update/cubit/update_download_cubit.dart';
import 'package:tsdm_client/features/update/models/latest_version_info.dart';
import 'package:tsdm_client/features/update/widgets/update_download_card.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/widgets/card/post_card/post_card.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/indicator.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

/// The update download, in the state the test shows.
final class _Download extends UpdateDownloadCubit {
  _Download() : super(supported: true);

  void show(UpdateDownloadState value) => emit(value);
}

const _release = LatestVersionInfo(version: '99.0.0', versionCode: 999999, changelog: 'Release notes for testing');

/// A run of digits as long as a byte count of an update.
final _byteCount = RegExp(r'\d{4,}');

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);

const _tid = '9600001';
const _pid = '9700002';

/// The link of a reply notice: the forum's findpost redirect to the floor, as the notice card opens the reply page.
const _noticeUrl = '$baseUrl/forum.php?mod=redirect&goto=findpost&pid=$_pid&ptid=$_tid';

/// A floor of a thread page, as the Discuz templates print it.
String _floor(String pid) =>
    '''
<div id="post_$pid"><table><tbody><tr>
<td class="pls"></td>
<td class="plc"><div class="pi"><strong><a href="forum.php?mod=redirect&goto=findpost&pid=$pid"><em>2</em></a>
</strong><div class="authi"><a href="home.php?mod=space&amp;uid=1001" class="xi2">Bob</a></div></div>
<div class="pct"><div class="pcb"><div class="t_f" id="postmessage_$pid">A reply to Alice.</div></div></div></td>
</tr></tbody></table></div>''';

/// The web page of thread [_tid] holding the floors [pids].
String _threadPage(List<String> pids) =>
    '''
<html><head><link rel="canonical" href="forum.php?mod=viewthread&tid=$_tid" /></head><body>
<div id="postlist"><h1 class="ts"><span id="thread_subject">Thread title</span></h1><div class="bm">
${pids.map(_floor).join('\n')}
</div></div>
</body></html>''';

/// The forum: the findpost redirect of the notice answers [page], having landed on [landing] when one is set (the
/// url the reply page reads the page number of the floor from), once [gate] (when set) is open; anything else is
/// offline.
final class _Forum implements HttpClientAdapter {
  String page = '';
  Uri? landing;
  Completer<void>? gate;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final query = options.uri.queryParameters;
    if (query['mod'] != 'redirect' || query['goto'] != 'findpost') {
      throw DioException.connectionError(requestOptions: options, reason: 'offline');
    }
    await gate?.future;
    final body = ResponseBody.fromString(
      page,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
    if (landing case final uri?) {
      body.redirects = [RedirectRecord(302, options.method, uri)];
    }
    return body;
  }

  @override
  void close({bool force = false}) {}
}

/// Every image request fails at once.
final class _Offline implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// The notices, loaded; nothing is asked of them.
final class _Notifications extends Fake implements NotificationBloc {
  @override
  NotificationState get state => const NotificationState(status: NotificationStatus.success);

  @override
  Stream<NotificationState> get stream => const Stream.empty();

  @override
  void add(NotificationEvent event) {}

  @override
  bool get isClosed => false;

  @override
  Future<void> close() async {}
}

/// The button of the app bar of the reply page beside its home button, found whatever it is labelled.
Finder _threadButton() => find.descendant(
  of: find.byType(AppBar),
  matching: find.byWidgetPredicate((w) => w is IconButton && w.tooltip != tr.noticePage.appBar.backToHome),
);

/// Let the request of the page (a real future of the client) and its frames finish.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

/// Take the page down and let the timers of its indicators run out.
Future<void> _unpump(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });

  group('account-8. the progress of the update download', () {
    late _Download download;

    setUp(() => download = _Download());
    tearDown(() => download.close());

    /// The card of the update page while [received] bytes of [total] are in, [total] 0 for a size not known.
    Future<void> pumpCard(WidgetTester tester, AppLocale locale, {required int received, int total = 0}) async {
      // The Chinese translations are deferred: loading them needs real time.
      await tester.runAsync(() => LocaleSettings.setLocale(locale));
      download.show(
        UpdateDownloadState(
          status: UpdateDownloadStatus.downloading,
          version: _release.version,
          received: received,
          total: total,
        ),
      );
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: UpdateDownloadCard(cubit: download, latest: _release),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('a known size reads as the attachment downloads read it', (tester) async {
      await pumpCard(tester, AppLocale.en, received: 23482931, total: 61238544);
      expect(find.text('22.4 MB / 58.4 MB (38%)'), findsOneWidget);
      expect(find.textContaining(_byteCount), findsNothing);
      expect(find.textContaining('bytes'), findsNothing);

      await pumpCard(tester, AppLocale.zhCn, received: 23482931, total: 61238544);
      expect(find.text('22.4 MB / 58.4 MB（38%）'), findsOneWidget);
      expect(find.textContaining(_byteCount), findsNothing);
      expect(find.textContaining('字节'), findsNothing);
    });

    testWidgets('a size not known yet: what is in, in megabytes', (tester) async {
      await pumpCard(tester, AppLocale.en, received: 23482931);
      expect(find.text('22.4 MB downloaded'), findsOneWidget);
      expect(find.textContaining(_byteCount), findsNothing);

      await pumpCard(tester, AppLocale.zhCn, received: 23482931);
      expect(find.text('已下载 22.4 MB'), findsOneWidget);
      expect(find.textContaining('字节'), findsNothing);
    });

    testWidgets('every language: the sizes go into its own line', (tester) async {
      for (final locale in AppLocale.values) {
        await pumpCard(tester, locale, received: 1536, total: 61238544);
        final texts = tr.updatePage.download;
        expect(
          find.text(texts.progress(received: '1.5 KB', total: '58.4 MB', percent: '0')),
          findsOneWidget,
          reason: '$locale',
        );
        expect(find.textContaining(_byteCount), findsNothing, reason: '$locale');
      }
    });
  });

  group('notify-8. the thread button of the reply page of a notice', () {
    late AppDatabase db;
    late StorageProvider storage;
    late SettingsRepository settings;
    late SettingsBloc settingsBloc;
    late _Forum forum;
    Map<String, String>? opened;

    setUp(() async {
      await LocaleSettings.setLocale(AppLocale.zhCn);
      TsdmAppApi.reset();
      db = AppDatabase(NativeDatabase.memory());
      storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      forum = _Forum();
      opened = null;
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
          ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _Offline())),
        );
      await settings.init();
      settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
      ThreadAuthorCache.clear();
    });

    tearDown(() async {
      await settingsBloc.close();
      await getIt.get<ImageCacheProvider>().dispose();
      await getIt.reset();
      await settings.dispose();
      await db.close();
    });

    /// The reply page of the notice about floor [_pid] under the providers of the app, loaded unless [settle] is false
    /// (its first frame only: a page still loading never settles); the thread page keeps in [opened] what it was
    /// opened with.
    Future<void> pumpNotice(WidgetTester tester, {bool settle = true}) async {
      final auth = AuthenticationRepository(user: _alice);
      final blocks = UserBlockRepository(storage);
      final info = NotificationInfoRepository();
      final counts = NotificationStateCubit(info);
      final blockCubit = UserBlockCubit(repository: blocks, currentUid: () => _alice.uid, authStatus: auth.status);
      final history = ThreadVisitHistoryBloc(ThreadVisitHistoryRepo(storage));
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const NoticeDetailPage(url: _noticeUrl, noticeType: NoticeType.reply),
          ),
          GoRoute(
            path: ScreenPaths.threadV1,
            name: ScreenPaths.threadV1,
            builder: (_, state) {
              opened = state.uri.queryParameters;
              return const Scaffold(body: Text('thread page'));
            },
          ),
        ],
      );
      addTearDown(() async {
        router.dispose();
        await blockCubit.close();
        await history.close();
        await info.dispose();
        await counts.close();
        await blocks.dispose();
        await auth.dispose();
      });
      await tester.pumpWidget(
        TranslationProvider(
          child: MultiRepositoryProvider(
            providers: [
              RepositoryProvider<AuthenticationRepository>.value(value: auth),
              RepositoryProvider<FavoriteRepository>(create: (_) => FavoriteRepository()),
            ],
            child: MultiBlocProvider(
              providers: [
                BlocProvider<SettingsBloc>.value(value: settingsBloc),
                BlocProvider<UserBlockCubit>.value(value: blockCubit),
                BlocProvider<ThreadVisitHistoryBloc>.value(value: history),
                BlocProvider<NotificationBloc>.value(value: _Notifications()),
                BlocProvider<NotificationStateCubit>.value(value: counts),
              ],
              child: MaterialApp.router(routerConfig: router),
            ),
          ),
        ),
      );
      if (settle) {
        await _settle(tester);
      } else {
        await tester.pump();
      }
    }

    /// Tap the thread button and let the page it opens come up.
    Future<void> tapThreadButton(WidgetTester tester) async {
      await tester.tap(_threadButton());
      await tester.pumpAndSettle();
    }

    testWidgets('it is labelled as what it does: open the thread in the app', (tester) async {
      forum.page = _threadPage([_pid]);
      await pumpNotice(tester);
      final button = tester.widget<IconButton>(_threadButton());
      expect(button.tooltip, tr.noticePage.noticeDetailPage.openThread);
      expect(find.byTooltip(tr.general.openInBrowser), findsNothing);
      expect((button.icon as Icon).icon, isNot(Icons.open_in_new_outlined), reason: 'the icon of an external link');
      await _unpump(tester);
    });

    testWidgets('a floor the forum named the page of: that page of the thread, as before', (tester) async {
      forum
        ..page = _threadPage([_pid])
        ..landing = Uri.parse('$baseUrl/forum.php?mod=viewthread&tid=$_tid&page=3#pid$_pid');
      await pumpNotice(tester);
      expect(find.byType(PostCard), findsOneWidget, reason: 'the floor is shown');
      await tapThreadButton(tester);
      expect(opened, {'tid': _tid, 'pageNumber': '3', 'pid': _pid, 'overrideReverseOrder': 'false'});
      expect(find.text('thread page'), findsOneWidget);
      await _unpump(tester);
    });

    testWidgets('a floor the forum did not name the page of: the thread at the floor, by the findpost link', (
      tester,
    ) async {
      // The web page of the redirect, landed on a url without `page`.
      forum.page = _threadPage([_pid]);
      await pumpNotice(tester);
      expect(find.byType(PostCard), findsOneWidget, reason: 'the floor is shown');
      await tapThreadButton(tester);
      expect(opened, {'pid': _pid, 'overrideReverseOrder': 'false'}, reason: 'the button did nothing');
      expect(find.text('thread page'), findsOneWidget);
      await _unpump(tester);
    });

    testWidgets('a notice still loading: the thread at the floor, by the findpost link', (tester) async {
      // The forum has not answered the redirect yet.
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      forum
        ..page = _threadPage([_pid])
        ..gate = gate;
      await pumpNotice(tester, settle: false);
      expect(find.byType(CenteredCircularIndicator), findsOneWidget, reason: 'the notice is loading');
      // Frames of a fixed time: the indicator of the page still loading never settles while the page is on top.
      await tester.tap(_threadButton());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(opened, {'pid': _pid, 'overrideReverseOrder': 'false'}, reason: 'the button did nothing');
      expect(find.text('thread page'), findsOneWidget);
      gate.complete();
      await _settle(tester);
      await _unpump(tester);
    });

    testWidgets('a notice that did not load: the thread at the floor, by the findpost link', (tester) async {
      // The floor is not on the page the redirect answered.
      forum.page = _threadPage(['9700001']);
      await pumpNotice(tester);
      expect(find.byType(PostCard), findsNothing);
      expect(find.byType(FailureView), findsOneWidget);
      await tapThreadButton(tester);
      expect(opened, {'pid': _pid, 'overrideReverseOrder': 'false'}, reason: 'the button did nothing');
      expect(find.text('thread page'), findsOneWidget);
      await _unpump(tester);
    });
  });
}
