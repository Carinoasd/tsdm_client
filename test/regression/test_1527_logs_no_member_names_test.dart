/// Logs do not name other members: what the app writes while it reads a rate log with incomplete items, caches an
/// avatar (one it had as a picture already, one it downloads), drops an incomplete row of a red packet, a
/// conversation of the private messages, a search result or a latest thread, reads a best answer, a reply window or a
/// broadcast message it can not parse, fails to keep the draft of a message or to send an activity application, marks
/// a conversation read, or is opened from a notification of a conversation holds no member's name or uid, nor the text
/// of a post or a message, nor the answers of an application; it still tells what is wrong (the item left out, which
/// field is missing). Where a line names the account's own uid in a sentence (a damaged file of its drafts, floor
/// bookmarks or downloads, a record of it the database does not hold), it is obscured, as everywhere else
/// ([ObsecureStringExt.obscured]); such a damaged file is logged with what is wrong with it, not the text it holds.
/// A file of this device the disk refuses or that holds no text (its drafts, the forum pages saved for it, a reply
/// typed in a notification and kept for the app) is logged with the error of the system, not its path (named after the
/// account) nor what it holds.
///
/// Each line is recorded twice. As the code writes it (the talker's history): a uid is not to be written at all,
/// whatever a rule masks. And as the app's logger writes it to its file ([buildRedactingTalker], [_lines]): there the
/// names and uids that a link, the address of a picture or a request carries (`username=`, `authorid=`, the uid in the
/// path of an avatar) are masked, while the line still tells what it is about. The rate log window, the reply window,
/// the broadcast message, the image host and the forum are fakes; no network.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:responsive_framework/responsive_framework.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/attachment_download/repository/attachment_download_store.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/floor_bookmark/repository/floor_bookmark_store.dart';
import 'package:tsdm_client/features/home/cubit/init_cubit.dart';
import 'package:tsdm_client/features/home/view/home_page.dart';
import 'package:tsdm_client/features/latest_thread/models/latest_thread.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/local_notice/callback.dart';
import 'package:tsdm_client/features/local_notice/direct_reply_drafts.dart';
import 'package:tsdm_client/features/local_notice/keys.dart';
import 'package:tsdm_client/features/local_notice/stream.dart';
import 'package:tsdm_client/features/local_notice/tap.dart';
import 'package:tsdm_client/features/notification/bloc/broadcast_message_detail_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/packet/models/models.dart';
import 'package:tsdm_client/features/rate/repository/rate_repository.dart';
import 'package:tsdm_client/features/root/bloc/root_location_cubit.dart';
import 'package:tsdm_client/features/search/models/models.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/special_thread/repository/special_thread_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/models/models.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/saved_answer_store.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/html/html_muncher.dart';
import 'package:tsdm_client/utils/log_redaction.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/redacting_talker.dart';
import 'package:tsdm_client/widgets/reply_bar/repository/reply_repository.dart';
import 'package:universal_html/parsing.dart';

import 'tsdmapp_v4_fake.dart';

/// The other members of the samples: their names and uids.
const _members = ['Alice', 'Bob', '1000', '1001'];

/// The floor a reply typed in a notification is for.
const _replyTarget = LocalNoticeTarget(nid: 5, tid: 9600001, pid: 9700002);

/// A source of random numbers that always draws [value]: the id of a file of the inbox of unsent replies is known in
/// advance.
final class _Drawn implements Random {
  const _Drawn(this.value);

  final int value;

  @override
  int nextInt(int max) => value;

  @override
  double nextDouble() => 0;

  @override
  bool nextBool() => false;
}

/// The lines the app's logger wrote to its file, handed on by [_Recorder].
final _lines = <String>[];

/// Every line the app's logger wrote to its file.
String _file() => _lines.join();

/// The app's talker in this file: every line kept as the code writes it (its history) and handed on to a logger of the
/// app ([buildRedactingTalker]), whose file lines go to [_lines].
final class _Recorder extends Talker {
  _Recorder() : super(settings: TalkerSettings(useConsoleLogs: false));

  final Talker _app = buildRedactingTalker(console: (_) {}, writeLine: _lines.add);

  @override
  void log(
    dynamic message, {
    LogLevel logLevel = LogLevel.debug,
    Object? exception,
    StackTrace? stackTrace,
    AnsiPen? pen,
  }) {
    super.log(message, logLevel: logLevel, exception: exception, stackTrace: stackTrace, pen: pen);
    _app.log(message, logLevel: logLevel, exception: exception, stackTrace: stackTrace, pen: pen);
  }

  @override
  void logCustom(TalkerLog log) {
    super.logCustom(log);
    _app.logCustom(log);
  }

  @override
  void critical(dynamic msg, [Object? exception, StackTrace? stackTrace]) {
    super.critical(msg, exception, stackTrace);
    _app.critical(msg, exception, stackTrace);
  }

  @override
  void debug(dynamic msg, [Object? exception, StackTrace? stackTrace]) {
    super.debug(msg, exception, stackTrace);
    _app.debug(msg, exception, stackTrace);
  }

  @override
  void error(dynamic msg, [Object? exception, StackTrace? stackTrace]) {
    super.error(msg, exception, stackTrace);
    _app.error(msg, exception, stackTrace);
  }

  @override
  void info(dynamic msg, [Object? exception, StackTrace? stackTrace]) {
    super.info(msg, exception, stackTrace);
    _app.info(msg, exception, stackTrace);
  }

  @override
  void verbose(dynamic msg, [Object? exception, StackTrace? stackTrace]) {
    super.verbose(msg, exception, stackTrace);
    _app.verbose(msg, exception, stackTrace);
  }

  @override
  void warning(dynamic msg, [Object? exception, StackTrace? stackTrace]) {
    super.warning(msg, exception, stackTrace);
    _app.warning(msg, exception, stackTrace);
  }

  @override
  void handle(Object exception, [StackTrace? stackTrace, dynamic msg]) {
    super.handle(exception, stackTrace, msg);
    _app.handle(exception, stackTrace, msg);
  }
}

/// Every line recorded as the code wrote it, with the text of the exceptions handled.
String _written() => [
  for (final e in talker.history) '${e.generateTextMessage()} ${e.exception ?? ''} ${e.error ?? ''}',
].join('\n');

/// Expect the lines recorded to tell [what], and none of the members.
void _expectNamesNobody(String what) {
  final written = _written();
  expect(written, contains(what));
  for (final member in _members) {
    expect(written, isNot(contains(member)), reason: 'names $member:\n$written');
  }
}

/// The rate log window of a floor: Alice's rate whose score is unreadable, Bob's without its time, Bob's whole one.
const _rateWindow =
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '''
<root><![CDATA[
<div class="c floatwrap">
<table class="list" cellspacing="0" cellpadding="0">
<thead>
<tr><td>积分</td><td>用户名</td><td>时间</td><td>理由</td></tr>
</thead><tr>
<td>威望 many </td>
<td><a href="home.php?mod=space&amp;uid=1000">Alice</a></td>
<td>2026-12-01 10:00</td>
<td>Nice</td>
</tr>
<tr>
<td>天使币 +5 </td>
<td><a href="home.php?mod=space&amp;uid=1001">Bob</a></td>
<td></td>
<td>Thanks</td>
</tr>
<tr>
<td>威望 +2 </td>
<td><a href="home.php?mod=space&amp;uid=1001">Bob</a></td>
<td>2026-12-01 10:02</td>
<td>Good</td>
</tr>
</table>
</div>
]]></root>''';

/// The reply window of a floor without its form fields, but the text of the floor replied to and its author, encrypted
/// by the forum.
const _replyWindow =
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '''
<root><![CDATA[
<form method="post" id="postform" action="forum.php?mod=post&amp;action=reply&amp;fid=2&amp;tid=5">
<input type="hidden" name="noticeauthor" value="Code-9z8y">
<input type="hidden" name="noticeauthormsg" value="Quote-1a2b of Bob">
</form>
]]></root>''';

/// The page of a broadcast message in a layout the app does not know: no time it reads, no summary of the text, so the
/// whole entry is the message, with the link and the name of its sender.
const _broadcastPage = '''
<html><body>
<div id="pm_ul" class="xld xlda mbm pml">
<dl class="cl">
<dd class="m avt"><a href="home.php?mod=space&amp;uid=1001"><img src="static/image/common/systempm.png" /></a></dd>
<dd class="ptm">
<a href="home.php?mod=space&amp;uid=1001" class="xw1">Bob</a>
<p>Words-5c6d for Alice</p>
</dd></dl></div>
</body></html>''';

/// A forum that has no picture of the avatars asked for (404) and fails every other request (500).
final class _Failing implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString('', options.uri.path.contains('/data/avatar/') ? 404 : 500);

  @override
  void close({bool force = false}) {}
}

/// A route like the app's `AppRoute`: the page name is the path.
GoRoute _appRoute(String path, Widget Function(GoRouterState state) builder) => GoRoute(
  path: path,
  name: path,
  pageBuilder: (_, state) => MaterialPage<void>(
    name: path,
    child: Scaffold(body: builder(state)),
  ),
);

/// The account in use: Alice's (1000).
final class _Auth extends Fake implements AuthenticationRepository {
  @override
  int? get effectiveCurrentUid => 1000;
}

/// The app's home page in a router shaped like the app's (as in test_113): the home shell with its four tabs, the
/// notice page and the page of a conversation opened above it.
Future<GoRouter> _pumpHome(WidgetTester tester) async {
  final router = GoRouter(
    initialLocation: ScreenPaths.homepage,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (_, _, navigator) => HomePage(showNavigationBar: true, child: navigator),
        branches: [
          StatefulShellBranch(routes: [_appRoute(ScreenPaths.homepage, (_) => const Text('home'))]),
          StatefulShellBranch(routes: [_appRoute(ScreenPaths.topic, (_) => const Text('topic'))]),
          StatefulShellBranch(routes: [_appRoute(ScreenPaths.notice, (_) => const Text('notice tab'))]),
          StatefulShellBranch(routes: [_appRoute(ScreenPaths.me, (_) => const Text('me'))]),
        ],
      ),
      _appRoute(ScreenPaths.rootNotice, (_) => const Text('notice')),
      _appRoute(ScreenPaths.chatHistory, (state) => Text('chat ${state.pathParameters['uid']}')),
    ],
  );
  addTearDown(router.dispose);
  final init = InitCubit();
  addTearDown(init.close);
  final location = RootLocationCubit();
  addTearDown(location.close);
  await tester.pumpWidget(
    TranslationProvider(
      child: RepositoryProvider<AuthenticationRepository>.value(
        value: _Auth(),
        child: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: init),
            BlocProvider.value(value: location),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            scaffoldMessengerKey: snackbarKey,
            builder: (_, child) => ResponsiveBreakpoints.builder(
              breakpoints: WindowSize.values.map((e) => Breakpoint(start: e.start, end: e.end, name: e.name)).toList(),
              child: child!,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

/// A PNG of one pixel.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// An image host answering every request with [_png], counting the requests.
final class _Host implements HttpClientAdapter {
  int requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    return ResponseBody.fromBytes(
      _png,
      200,
      headers: {
        Headers.contentTypeHeader: ['image/png'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  // The app's talker is set once: one recording every line for the whole file, emptied for each test.
  setUpAll(() => talker = _Recorder());
  setUp(() {
    talker.cleanHistory();
    _lines.clear();
  });

  group('the rate log', () {
    // What a client of the fake forum needs, as registerV4TestServices registers it but the talker, set above.
    setUpAll(
      () => getIt
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty),
    );
    tearDownAll(resetV4TestServices);
    // No plugin known: the window is read.
    setUp(TsdmAppApi.reset);

    test('an incomplete item is left out and logged without naming its member', () async {
      useV4Forum(V4Forum((o) => o.uri.queryParameters['inajax'] == '1' ? const V4Reply(_rateWindow) : null));

      final items = (await RateRepository(
        currentUid: () => 0,
      ).fetchRateLog(tid: '1', pid: '2').run()).getOrElse((e) => throw e);

      expect(items.map((e) => (e.username, e.attrValue)), [('Bob', 2)]);
      _expectNamesNobody('incomplete rate log item');
    });
  });

  group('the reply window', () {
    // As for the rate log: what a client of the fake forum needs, but the talker.
    setUpAll(
      () => getIt
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty),
    );
    tearDownAll(resetV4TestServices);
    // No plugin known: the window is read.
    setUp(TsdmAppApi.reset);

    test('a window without its form is logged without the text of the floor replied to nor its author', () async {
      useV4Forum(V4Forum((o) => o.uri.queryParameters['inajax'] == '1' ? const V4Reply(_replyWindow) : null));

      final result = await const ReplyRepository()
          .replyToPost(
            replyParameters: const ReplyParameters(
              fid: '2',
              tid: '5',
              postTime: '1700000000',
              formHash: 'XXXXXXXX',
              subject: '',
            ),
            replyAction: 'forum.php?mod=post&action=reply&fid=2&tid=5&reppost=7',
            replyMessage: 'hi',
          )
          .run();

      expect(result.isLeft(), isTrue);
      _expectNamesNobody('hasNoticeAuthorMsg=true');
      _expectNamesNobody('hasNoticeAuthor=true');
      for (final text in ['Quote-1a2b', 'Code-9z8y']) {
        expect(_written(), isNot(contains(text)));
        expect(_file(), isNot(contains(text)));
      }
    });
  });

  group('a broadcast message', () {
    // As for the rate log: what a client of the fake forum needs, but the talker.
    setUpAll(
      () => getIt
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty),
    );
    tearDownAll(resetV4TestServices);
    // No plugin known: the page is read.
    setUp(TsdmAppApi.reset);

    test('a page without its time is logged without the message nor its sender', () async {
      useV4Forum(V4Forum((o) => o.uri.queryParameters['subop'] == 'viewg' ? const V4Reply(_broadcastPage) : null));
      final cubit = BroadcastMessageDetailCubit(NotificationRepository());
      addTearDown(cubit.close);

      await cubit.fetchDetail('5');

      expect(cubit.state.status, BroadcastMessageDetailStatus.failed);
      _expectNamesNobody('datetime=null, hasMessageNode=true');
      expect(_written(), isNot(contains('Words-5c6d')));
      expect(_file(), isNot(contains('Words-5c6d')));
    });
  });

  group('avatar caching', () {
    late Directory tmp;
    late AppDatabase db;
    late _Host host;
    late ImageCacheProvider images;

    setUpAll(() async {
      tmp = Directory.systemTemp.createTempSync('tsdm_1527_');
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => switch (call.method) {
          'getApplicationCachePath' || 'getApplicationCacheDirectory' => '${tmp.path}/cache',
          'getApplicationSupportPath' || 'getApplicationSupportDirectory' => '${tmp.path}/support',
          'getTemporaryPath' || 'getTemporaryDirectory' => '${tmp.path}/tmp',
          'getApplicationDocumentsPath' || 'getApplicationDocumentsDirectory' => '${tmp.path}/docs',
          _ => null,
        },
      );
      await initCache();
    });

    tearDownAll(() => tmp.delete(recursive: true));

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      final storage = StorageProvider(db, {}, {});
      final settings = SettingsRepository(storage);
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty);
      await settings.init();
      host = _Host();
      images = ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = host));
      getIt.registerSingleton<ImageCacheProvider>(images);
    });

    tearDown(() async {
      await images.dispose();
      await getIt.reset();
      await db.close();
    });

    test("an avatar downloaded, and one cached as a picture before, are kept as their member's", () async {
      const alice = 'https://img.example.com/uc_server/data/avatar/000/00/10/00_avatar_middle.jpg';
      const bob = 'https://img.example.com/uc_server/data/avatar/000/00/10/01_avatar_middle.jpg';
      await images.getOrMakeCache(const ImageCacheUserAvatarRequest(username: 'Alice', imageUrl: alice));
      // Shown in a post first: cached as a picture, nobody's avatar yet.
      await images.getOrMakeCache(const ImageCacheGeneralRequest(bob));

      final avatar = await images.getOrMakeCache(const ImageCacheUserAvatarRequest(username: 'Bob', imageUrl: bob));

      expect(avatar.isSome(), isTrue);
      expect(host.requests, 2, reason: "Bob's avatar is read from the cache");
      expect((await images.getUserAvatarCache(username: 'Bob', imageUrl: bob)).isSome(), isTrue);
      expect((await images.getUserAvatarCache(username: 'Alice', imageUrl: alice)).isSome(), isTrue);
      _expectNamesNobody('save unrecorded user avatar');
    });
  });

  group('incomplete rows of other lists', () {
    test('a red packet row without its time', () {
      final row = parseHtmlDocument(
        '<table><tr><td>7</td><td>1001</td><td>Bob</td><td>5</td><td>yesterday</td></tr></table>',
      ).querySelector('tr')!;

      expect(PacketDetailModel.fromTr(row), isNull);
      _expectNamesNobody('failed to build packet detail');
    });

    test('a conversation of the app api without its time', () {
      final row = {
        'type': 1,
        'plid': 9,
        'touid': 1001,
        'tousername': 'Bob',
        'lastdateline': 0,
        'lastsummary_html': 'Hi',
      };

      expect(PersonalMessage.toV2FromApi(row, uid: 1000, timeOffset: 8), isNull);
      _expectNamesNobody('failed to build personal message v2 from the app api');
    });

    test('a search result without its forum', () {
      final li = parseHtmlDocument('''
<ul><li class="pbw">
<h3 class="xs3"><a href="forum.php?mod=viewthread&amp;tid=5">Title</a></h3>
<p class="xg1">1 个回复 - 2 次查看</p>
<p>Excerpt</p>
<p><span>2026-12-01 10:00</span> - <span><a href="home.php?mod=space&amp;uid=1000">Alice</a></span></p>
</li></ul>''').querySelector('li')!;

      expect(SearchedThread.fromLiNode(li), isNull);
      _expectNamesNobody('invalid searched thread');
    });

    test('a latest thread without its forum', () {
      final li = parseHtmlDocument('''
<ul><li>
<h3 class="xs3"><a href="forum.php?mod=viewthread&amp;tid=5">Title</a></h3>
<p class="xg1">1 个回复 - 2 次查看</p>
<p>Excerpt-1a2b of a post</p>
<p><span>2026-12-01 10:00</span> - <span><a href="home.php?mod=space&amp;uid=1000">Alice</a></span></p>
</li></ul>''').querySelector('li')!;

      expect(LatestThread.fromLi(li).isValid, isFalse);
      _expectNamesNobody('hasQuotedMessage=true');
      expect(_written(), isNot(contains('Excerpt-1a2b')));
    });

    testWidgets('a best answer of a bounty without its avatar', (tester) async {
      const html = '''
<div class="rwdbst"><h3 class="psth">最佳答案</h3><div class="pstl"><div class="psti">
<p class="xi2"><a href="home.php?mod=space&amp;uid=1001" class="xw1">Bob</a></p>
<div class="mtn">Answer-1a2b of Bob</div>
</div></div></div>''';
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(builder: (context) => munchElement(context, parseHtmlDocument(html).body!)),
            ),
          ),
        ),
      );

      const flags = '(hasAvatar=false, hasUsername=true, hasUserSpaceUrl=true, hasText=true)';
      _expectNamesNobody('bounty answer not parsed $flags');
      expect(_written(), isNot(contains('Answer-1a2b')));
      // The log file tells as much: no flag is taken for a secret.
      expect(_file(), contains('bounty answer not parsed $flags'));
    });
  });

  group('a special thread action', () {
    test('a failed activity application is logged with the names of its fields, without the answers', () async {
      final activity =
          ThreadSpecial.fromApi(
                {
                  'type': 'activity',
                  'can_apply': 1,
                  'apply': {
                    'action': 'forum.php?mod=misc&action=activityapplies&fid=2&tid=5&pid=7',
                    'method': 'POST',
                    'fields': {'handlekey': 'activityapplies', 'activitysubmit': 'true'},
                    'inputs': [
                      for (final name in ['realname', 'mobile', 'qq', 'message']) {'name': name, 'type': 'text'},
                    ],
                  },
                },
                formHash: 'XXXXXXXX',
                viewerUid: 1000,
              )!
              as ActivitySpecial;
      final request = activity.applyRequest({
        'realname': 'Alice',
        'mobile': '0900000000',
        'qq': '123456',
        'message': 'See you there',
      })!;

      final outcome = await SpecialThreadRepository(
        send: (_) async => throw const SocketException('no answer'),
      ).submit(request);

      expect(outcome, isA<SpecialActionUnknown>());
      _expectNamesNobody('fields: formhash, handlekey, activitysubmit, realname, mobile, qq, message');
      for (final value in ['XXXXXXXX', '0900000000', '123456', 'See you there']) {
        expect(_written(), isNot(contains(value)));
        expect(_file(), isNot(contains(value)));
      }
    });
  });

  group('drafts kept on this device', () {
    test('a draft of a message that can not be written is logged without the member it is for', () async {
      final tmp = Directory.systemTemp.createTempSync('tsdm_1527_drafts_');
      addTearDown(() => tmp.delete(recursive: true));
      // A file where the directory of the drafts would be: nothing can be written below it.
      final blocker = File('${tmp.path}/blocker')..writeAsStringSync('');
      final store = LocalDraftStore(directory: () async => Directory('${blocker.path}/drafts'));
      final key = LocalDraftKey.message('1001');
      final draft = LocalDraft(key: key, body: 'Hello', updatedAt: DateTime(2026, 12));

      store
        ..save(1000, draft)
        ..keepAside(1000, key)
        ..markMaybeSent(1000, key);
      await store.restoreDeleted(1000, LocalDraft(key: key, body: 'Hello again', updatedAt: DateTime(2026, 12)));
      store.delete(1000, key);
      await store.dispose();

      final written = _written();
      for (final what in ['save pm:…', 'keep pm:… aside', 'mark pm:…', 'restore pm:…', 'delete pm:…']) {
        expect(written, contains('local drafts: failed to $what: FileSystemException: '));
      }
      expect(written, isNot(contains('1001')), reason: written);
      expect(written, isNot(contains(tmp.path)), reason: 'the error of the system, not the path: $written');
    });
  });

  group("the account's own uid in a sentence", () {
    test('damaged files of its drafts, floor bookmarks and downloads are logged with the uid obscured', () async {
      final tmp = Directory.systemTemp.createTempSync('tsdm_1527_own_uid_');
      addTearDown(() => tmp.delete(recursive: true));
      final dir = Directory('${tmp.path}/drafts')..createSync();
      File('${dir.path}/1000.json').writeAsStringSync('{damaged');
      // Of another format: kept aside, not read.
      File('${dir.path}/1001.json').writeAsStringSync(jsonEncode({'v': 0, 'uid': 1001, 'drafts': <String, Object?>{}}));
      final drafts = LocalDraftStore(directory: () async => dir);
      expect(await drafts.list(1000), isEmpty);
      expect(await drafts.list(1001), isEmpty);
      await drafts.dispose();
      final bookmarks = FloorBookmarkStore.memory(rows: {FloorBookmarkStore.rowKeyOf(1000): '{damaged'});
      expect(await bookmarks.list(1000), isEmpty);
      final downloads = AttachmentDownloadStore.memory({AttachmentDownloadStore.rowKeyOf(1000): '[damaged'});
      expect(await downloads.load(1000), isEmpty);

      final written = _written().replaceAll(tmp.path, '<tmp>');
      for (final line in [
        'local drafts: file of uid ${'1000'.obscured(4)} unreadable',
        'local drafts: file of uid ${'1001'.obscured(4)} not read (another format or account)',
        'failed to read the floor bookmarks of ${'1000'.obscured(4)}',
        'failed to read the attachment downloads of ${'1000'.obscured(4)}',
      ]) {
        expect(written, contains(line));
      }
      expect(written, isNot(contains('1000')), reason: written);
      expect(written, isNot(contains('1001')), reason: written);
    });

    test('records of its own the database does not hold are logged by name, the uid at their end obscured', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final storage = StorageProvider(db, {}, {});
      // Read with the variant that logs a missing record, as the stores of each account do.
      expect(await storage.getString(FloorBookmarkStore.rowKeyOf(1000)), isNull);
      expect(await storage.getString(AttachmentDownloadStore.rowKeyOf(1001)), isNull);

      final written = _written();
      for (final name in ['floorBookmarks.${'1000'.obscured(4)}', 'attachmentDownloads.${'1001'.obscured(4)}']) {
        expect(written, contains('failed to get value by name "$name": value not exists'));
      }
      expect(written, isNot(contains('1000')), reason: written);
      expect(written, isNot(contains('1001')), reason: written);
    });
  });

  group('files and records of this device that do not parse', () {
    test('drafts, bookmarks and downloads cut short: logged with what is wrong, not the text they hold', () async {
      final tmp = Directory.systemTemp.createTempSync('tsdm_1527_cut_short_');
      addTearDown(() => tmp.delete(recursive: true));
      final dir = Directory('${tmp.path}/drafts')..createSync();
      File('${dir.path}/1000.json').writeAsStringSync('{"v":1,"uid":1000,"drafts":{"pm:1001":{"body":"Words-7e8f');
      final drafts = LocalDraftStore(directory: () async => dir);
      expect(await drafts.list(1000), isEmpty);
      await drafts.dispose();
      final bookmarks = FloorBookmarkStore.memory(
        rows: {FloorBookmarkStore.rowKeyOf(1000): '{"5:7":{"title":"Title-3c4d'},
      );
      expect(await bookmarks.list(1000), isEmpty);
      final downloads = AttachmentDownloadStore.memory({
        AttachmentDownloadStore.rowKeyOf(1000): '[{"uid":1000,"name":"File-5e6f',
      });
      expect(await downloads.load(1000), isEmpty);

      final written = _written().replaceAll(tmp.path, '<tmp>');
      for (final line in [
        'local drafts: file of uid ${'1000'.obscured(4)} unreadable: FormatException: ',
        'failed to read the floor bookmarks of ${'1000'.obscured(4)}: FormatException: ',
        'failed to read the attachment downloads of ${'1000'.obscured(4)}: FormatException: ',
      ]) {
        expect(written, contains(line));
      }
      for (final text in [written, _file()]) {
        for (final held in ['Words-7e8f', 'Title-3c4d', 'File-5e6f', '1000', '1001']) {
          expect(text, isNot(contains(held)), reason: text);
        }
      }
    });
  });

  group('files of this device the disk refuses', () {
    /// The id of the unsent reply of account 1000 an inbox of [inboxIn] keeps: its time and random part known.
    const replyId = '1000-1765000000000-0000abcd';

    DirectReplyDraftInbox inboxIn(Directory dir) => DirectReplyDraftInbox(
      directory: () async => dir,
      now: () => DateTime.fromMillisecondsSinceEpoch(1765000000000),
      random: const _Drawn(0xabcd),
    );

    /// Expect the lines recorded to tell each of [what], and neither a path under [tmp] (the files are named after the
    /// account) nor its uid nor any of [held].
    void expectWithoutPaths(Directory tmp, List<String> what, List<String> held) {
      final written = _written();
      for (final line in what) {
        expect(written, contains(line));
      }
      for (final text in [written, _file()]) {
        for (final quoted in [tmp.path, '1000', ...held]) {
          expect(text, isNot(contains(quoted)), reason: text);
        }
      }
    }

    test('drafts, saved pages and unsent replies that can not be written: logged without their paths', () async {
      final tmp = Directory.systemTemp.createTempSync('tsdm_1527_unwritable_');
      addTearDown(() => tmp.delete(recursive: true));
      // A directory where each temporary file would be written: the write fails on the file itself, by its name.
      final drafts = Directory('${tmp.path}/drafts');
      Directory('${drafts.path}/1000.json.tmp').createSync(recursive: true);
      final answers = Directory('${tmp.path}/answers');
      Directory('${answers.path}/homepage_1000.json.tmp').createSync(recursive: true);
      final inbox = Directory('${tmp.path}/inbox');
      Directory('${inbox.path}/$replyId.json.tmp').createSync(recursive: true);

      final store = LocalDraftStore(directory: () async => drafts)
        ..save(1000, LocalDraft(key: LocalDraftKey.message('1001'), body: 'Hello', updatedAt: DateTime(2026, 12)));
      await store.dispose();
      final saved = SavedAnswerStore(directory: () async => answers)..save(SavedAnswerKind.homepage, {'uid': 1000});
      await saved.pendingWrites;
      expect(
        await inboxIn(inbox).put(uid: 1000, target: _replyTarget, text: 'Reply-3c4d'),
        isNull,
        reason: 'not kept: the notification carries the text alone',
      );

      expectWithoutPaths(
        tmp,
        [
          'local drafts: failed to save pm:…: FileSystemException: ',
          'saved answers: failed to save homepage: FileSystemException: ',
          'direct reply: the text was not kept for the app: FileSystemException: ',
        ],
        ['1001', 'Reply-3c4d'],
      );
    });

    test('a saved page or an unsent reply that can not be read: logged without what it holds or its path', () async {
      final tmp = Directory.systemTemp.createTempSync('tsdm_1527_unreadable_');
      addTearDown(() => tmp.delete(recursive: true));
      final answers = Directory('${tmp.path}/answers')..createSync();
      // Cut short: the error quotes the text that did not parse, the page as the forum served it.
      File(
        '${answers.path}/homepage_1000.json',
      ).writeAsStringSync('{"v":1,"kind":"homepage","uid":1000,"savedAt":1,"answer":{"title":"Page-5e6f');
      // No UTF-8 text: the error names the file.
      File('${answers.path}/guide_1000.json').writeAsBytesSync([0xff, 0xfe, 0xfd]);
      final inbox = Directory('${tmp.path}/inbox')..createSync();
      File('${inbox.path}/$replyId.json').writeAsBytesSync([0xff, 0xfe, 0xfd]);

      final saved = SavedAnswerStore(directory: () async => answers);
      expect(await saved.load(SavedAnswerKind.homepage, uid: 1000), isNull);
      expect(await saved.load(SavedAnswerKind.guide, uid: 1000), isNull);
      await saved.pendingWrites;
      final store = LocalDraftStore(directory: () async => Directory('${tmp.path}/drafts'));
      expect(await inboxIn(inbox).collect(store), isEmpty);
      await store.dispose();

      expectWithoutPaths(
        tmp,
        [
          'saved answers: homepage not used (unreadable: FormatException: ',
          'saved answers: guide not used (unreadable: FileSystemException: ',
          'direct reply: inbox file skipped: FileSystemException: ',
        ],
        ['Page-5e6f'],
      );
    });

    test('a saved page that fails otherwise: logged in full, as it names neither a path nor what it holds', () async {
      final tmp = Directory.systemTemp.createTempSync('tsdm_1527_otherwise_');
      addTearDown(() => tmp.delete(recursive: true));
      // Saved at a time out of range: the error tells that time alone.
      File(
        '${tmp.path}/homepage_1000.json',
      ).writeAsStringSync('{"v":1,"kind":"homepage","uid":1000,"savedAt":99999999999999999,"answer":{"uid":1000}}');
      final saved = SavedAnswerStore(directory: () async => tmp);
      expect(await saved.load(SavedAnswerKind.homepage, uid: 1000), isNull);
      await saved.pendingWrites;
      // No folder to keep the answers in, as path_provider tells it on Linux without a home folder.
      final nowhere = SavedAnswerStore(directory: () async => throw StateError('No home folder'));
      expect(await nowhere.load(SavedAnswerKind.guide, uid: 1000), isNull);

      final written = _written();
      expect(written, contains('saved answers: homepage not used (unreadable: RangeError (millisecondsSinceEpoch): '));
      expect(written, contains('saved answers: no directory for guide: Bad state: No home folder'));
      expect(written, isNot(contains(tmp.path)));
    });

    test('a file that can not be renamed into place: logged without the path it was to have', () async {
      // A quote in the path, as in the name of the user of the device: what the message quotes is cut whole.
      final tmp = Directory.systemTemp.createTempSync("tsdm_1527_it's_");
      addTearDown(() => tmp.delete(recursive: true));
      // A directory where each file would be renamed to: the temporary file is written, the rename fails, and the
      // message of the error names the path it was to have.
      final drafts = Directory('${tmp.path}/drafts');
      File('${drafts.path}/1000.json/kept').createSync(recursive: true);
      final answers = Directory('${tmp.path}/answers');
      File('${answers.path}/homepage_1000.json/kept').createSync(recursive: true);
      final inbox = Directory('${tmp.path}/inbox');
      File('${inbox.path}/$replyId.json/kept').createSync(recursive: true);

      final store = LocalDraftStore(directory: () async => drafts)
        ..save(1000, LocalDraft(key: LocalDraftKey.message('1001'), body: 'Hello', updatedAt: DateTime(2026, 12)));
      await store.dispose();
      final saved = SavedAnswerStore(directory: () async => answers)..save(SavedAnswerKind.homepage, {'uid': 1000});
      await saved.pendingWrites;
      expect(await inboxIn(inbox).put(uid: 1000, target: _replyTarget, text: 'Reply-3c4d'), isNull);

      expectWithoutPaths(
        tmp,
        [
          "local drafts: failed to save pm:…: FileSystemException: Cannot rename file to '…'",
          "saved answers: failed to save homepage: FileSystemException: Cannot rename file to '…'",
          "direct reply: the text was not kept for the app: FileSystemException: Cannot rename file to '…'",
        ],
        ['1001', 'Reply-3c4d', 'tsdm_1527_it', '.json'],
      );
    });

    test('the error of a file: what went wrong, without the paths it names', () {
      const drafts = r"C:\Users\Alice\AppData\Roaming\Alice's apps\tsdm_client\drafts";
      expect(
        errorWithoutQuote(
          const FileSystemException(
            "Cannot rename file to '$drafts\\1000.json'",
            '$drafts\\1000.json.tmp',
            OSError('Access is denied.', 5),
          ),
        ),
        "FileSystemException: Cannot rename file to '…' (OS Error: Access is denied., errno = 5)",
      );
      expect(
        errorWithoutQuote(const FileSystemException("Cannot copy file to '/srv/drafts/1000.json'", '/srv/drafts/x')),
        "FileSystemException: Cannot copy file to '…'",
      );
      // What it quotes that is no path stays.
      expect(
        errorWithoutQuote(const FileSystemException("Failed to decode data using encoding 'utf-8'", '/srv/drafts/x')),
        "FileSystemException: Failed to decode data using encoding 'utf-8'",
      );
      // A path it names unquoted, as a message of the app might.
      expect(
        errorWithoutQuote(const FileSystemException('Cannot open /srv/drafts/1000.json', '/srv/drafts/1000.json')),
        'FileSystemException: Cannot open …',
      );
      // A quote in the path it names unquoted, a quote of its own after it: the path goes whole.
      expect(
        errorWithoutQuote(
          const FileSystemException("Cannot open /srv/it's/1000.json as 'utf-8'", "/srv/it's/1000.json"),
        ),
        "FileSystemException: Cannot open … as 'utf-8'",
      );
      expect(
        errorWithoutQuote(const FormatException('Unexpected character', '{"title":"Page-5e6f', 9)),
        'FormatException: Unexpected character (at 9)',
      );
      expect(errorWithoutQuote(StateError('Page-5e6f')), 'StateError');
    });
  });

  group('the read state of a conversation', () {
    test('marking it read is logged with the account, without the other member', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final bloc = NotificationBloc(
        notificationRepository: NotificationRepository(),
        infoRepository: NotificationInfoRepository(),
        authRepo: AuthenticationRepository(user: const UserLoginInfo(username: 'Alice', uid: 1000)),
        storageProvider: StorageProvider(db, {}, {}),
      );
      addTearDown(bloc.close);

      bloc.add(
        const NotificationMarkReadRequested(RecordMarkPersonalMessage(uid: 1000, peerUid: 1001, alreadyRead: true)),
      );
      List<String> marks() => [
        for (final e in talker.history)
          if (e.generateTextMessage().contains('mark notice')) e.generateTextMessage(),
      ];
      await Future.doWhile(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return marks().isEmpty;
      }).timeout(const Duration(seconds: 5));

      expect(marks(), [contains('mark notice: RecordMarkPersonalMessage(uid: 1000, alreadyRead: true)')]);
      expect(marks().single, isNot(contains('1001')));
    });
  });

  group('links, pictures and requests about another member', () {
    testWidgets("a link to a member's profile by name: not in the log file, the link opens as it is", (tester) async {
      Uri? opened;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Scaffold(
              body: TextButton(
                onPressed: () async => context.dispatchAsUrl('${usernameProfilePage}Alice'),
                child: const Text('open'),
              ),
            ),
          ),
          GoRoute(
            path: ScreenPaths.profile,
            name: ScreenPaths.profile,
            builder: (_, state) {
              opened = state.uri;
              return const Scaffold(body: Text('profile'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(opened?.queryParameters, {'username': 'Alice'});
      final file = _file();
      expect(file, contains('dispatch url: $baseUrl/home.php?mod=space&username=$redactionMask'));
      expect(file, isNot(contains('Alice')), reason: file);
    });

    group('requests', () {
      late NetClientProvider client;

      setUp(() {
        getIt
          ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
          ..registerSingleton<NetErrorSaver>(NetErrorSaver());
        client = NetClientProvider.build(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = _Failing());
      });

      tearDown(getIt.reset);

      test('the avatar of a member the forum has no picture of: its uid is not in the log file', () async {
        expect((await client.getImage(avatarUrlOfUid('1001')!).run()).isLeft(), isTrue);

        final file = _file();
        expect(file, contains('/data/avatar/…_avatar_middle.jpg'));
        expect(file, isNot(contains('000/00/10/01')), reason: file);
      });

      test('a failed request for the floors of one member: the member is not in the log file', () async {
        expect((await client.get('$baseUrl/forum.php?mod=viewthread&tid=5&authorid=1001').run()).isLeft(), isTrue);

        final file = _file();
        expect(file, contains('forum.php?mod=viewthread&tid=5&authorid=$redactionMask'));
        expect(file, isNot(contains('1001')), reason: file);
      });
    });
  });

  group('a notification tap', () {
    // The tests run on a desktop, where a tap also brings the window back (`window_manager`): its channel answers here
    // whichever group ran before.
    const windowChannel = MethodChannel('window_manager');
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        windowChannel,
        (call) async => call.method == 'isMinimized' ? false : null,
      );
      await LocaleSettings.setLocale(AppLocale.en);
    });
    tearDownAll(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        windowChannel,
        null,
      ),
    );
    tearDown(() => rememberLaunchPayload(null));

    test("the payload is logged without the other member of the conversation, with the account's own uid", () async {
      // A reply to Bob typed in a notification of Alice's account and not sent: the payload names Bob, by uid and as
      // the title of the conversation.
      final payload = LocalNoticeKeys.withTarget(
        LocalNoticeKeys.openNotificationOf(1000),
        const LocalNoticeTarget(peerUid: 1001, title: 'Bob', draft: 'Hello'),
      );

      await onLocalNotificationOpened(
        NotificationResponse(
          notificationResponseType: NotificationResponseType.selectedNotification,
          id: 1,
          payload: payload,
        ),
      );

      final written = _written();
      expect(written, contains('local notification tapped'));
      expect(written, isNot(contains('Bob')), reason: written);
      expect(written, isNot(contains('1001')), reason: written);
      expect(written, contains('openNotification:1000#peer=…'), reason: 'the account of the notification stays');
    });

    testWidgets('the page on top is logged as its route, not as the conversation it opened', (tester) async {
      final router = await _pumpHome(tester);

      localNoticeStream.add(
        LocalNoticeKeys.withTarget(
          LocalNoticeKeys.openNotificationOf(1000),
          const LocalNoticeTarget(peerUid: 1001, title: 'Bob'),
        ),
      );
      await tester.pumpAndSettle();

      expect(routerTopLocation(router), '/chat/history/1001', reason: 'the conversation is opened');
      expect(find.text('chat 1001'), findsOneWidget);
      final file = _file();
      expect(file, contains('notification tap: account=current action=openTarget top=/chat/history/:uid'));
      expect(file, isNot(contains('1001')), reason: file);
      expect(file, isNot(contains('Bob')), reason: file);
    });

    testWidgets('the route on top: a page of the home shell, a page opened above it', (tester) async {
      final router = await _pumpHome(tester);
      expect(routerTopPattern(router), ScreenPaths.homepage);
      router.goNamed(ScreenPaths.topic);
      await tester.pumpAndSettle();
      expect(routerTopPattern(router), ScreenPaths.topic);

      unawaited(router.pushNamed(ScreenPaths.chatHistory, pathParameters: {'uid': '1001'}));
      await tester.pumpAndSettle();
      expect(routerTopLocation(router), '/chat/history/1001');
      expect(routerTopPattern(router), ScreenPaths.chatHistory);

      // Gone to rather than pushed: the route of the page all the same.
      router.goNamed(ScreenPaths.chatHistory, pathParameters: {'uid': '1001'});
      await tester.pumpAndSettle();
      expect(routerTopLocation(router), '/chat/history/1001');
      expect(routerTopPattern(router), ScreenPaths.chatHistory);
    });
  });
}
