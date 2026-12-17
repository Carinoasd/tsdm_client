/// Plugin 4.2.0: the notification poll asks through the plugin's quiet entry, and the online lists.
///
/// 1. A poll (a fetch with a bound, not a refresh the user asked for) asks `status`, `notify`, `pmlist` and `seen`
///    through `source/plugin/tsdmapp/poll.php`, which starts the forum without its session: the member does not look
///    online or active for a check on a timer. A refresh the user asked for goes the usual way.
/// 2. A forum whose plugin has no quiet entry (a 404, a page that is not JSON) is asked the usual way at once, and the
///    entry is not tried again for a while; that never counts as a forum without the plugin. An entry that leaves an
///    action to the usual way (`error: action`) is used again next time. "Too soon" is waited for on the entry itself,
///    and the site's browser check is no sign of a missing entry.
/// 3. `seen` is posted to the entry too; refused before any script of the plugin ran, it is posted the usual way once.
/// 4. `status` of 4.2.0 names the online lists (`online: 1`); an older `status` says no, another action tells nothing.
/// 5. The online lists (`action=online`, `schema` 79): the members page by page and the friends online; invisible
///    members only as the plugin lists them (to administrators and super moderators), marked as such; the members
///    online page falls back to the forum's own page without the lists; the own friends list marks those online.
///
/// Synthetic answers and names only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/friend/models/models.dart';
import 'package:tsdm_client/features/friend/widgets/friend_card.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/online/cubit/online_list_cubit.dart';
import 'package:tsdm_client/features/online/models/online_members.dart';
import 'package:tsdm_client/features/online/repository/online_repository.dart';
import 'package:tsdm_client/features/online/view/online_members_page.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/load_failure.dart';

const _uid = 1000;
const _formhash = 'XXXXXXXX';
final int _now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
final int _since = (_now - 600) - (_now - 600) % 60;

/// An answer of the fake forum.
final class _Answer {
  const _Answer(this.body, {this.status = 200, this.type = 'text/html', this.headers = const {}});

  _Answer.json(Object? json, {int status = 200, Map<String, List<String>> headers = const {}})
    : this(jsonEncode(json), status: status, type: 'application/json', headers: headers);

  final String body;
  final int status;
  final String type;
  final Map<String, List<String>> headers;
}

/// What a server answers for a script it does not have.
const _missing = _Answer('<html><body>404 - File or directory not found.</body></html>', status: 404);

/// The site in front of the forum asking for a browser check.
const _challenge = _Answer(
  '<html><head><title>Just a moment...</title></head><body></body></html>',
  status: 403,
  headers: {
    'cf-mitigated': ['challenge'],
  },
);

Map<String, Object?> _notify({List<Map<String, Object?>> notices = const [], String version = '3.5.0'}) => {
  'ok': 1,
  'api': 1,
  'version': version,
  'time': _now,
  'uid': _uid,
  'formhash': _formhash,
  'timeoffset': 8,
  'counts': {'notice': notices.where((e) => e['new'] == 1).length, 'pm': 0, 'announce': 0},
  'pm_last': 0,
  'notices': notices,
  'pms': const <Object>[],
  'announces': const <Object>[],
};

/// An unread notice older than the bound: `notify` says nothing arrived since, but lists it unread (an earlier `seen`
/// failed): the poll posts `seen` for it.
Map<String, Object?> _oldUnread() => {
  'id': 7,
  'new': 1,
  'type': 'post',
  'category': 1,
  'authorid': 1001,
  'author': 'Bob',
  'note': '<a href="home.php?mod=space&uid=1001">Bob</a> 回复了您的帖子',
  'text': 'Bob 回复了您的帖子',
  'dateline': _since - 3600,
  'from_id': 5,
  'from_idtype': 'post',
  'from_num': 0,
};

final _seenOk = _Answer.json({'ok': 1, 'api': 1, 'time': _now, 'uid': _uid, 'notice': 1, 'newer': 0, 'pm': 0});

/// No pictures in these tests: the avatars fail to load.
final class _NoImages implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// Answers the quiet entry and the usual way from separate tables; records every request as `quiet <action>` or
/// `usual <action>` (or the url of anything else).
final class _Forum implements HttpClientAdapter {
  _Forum({this.quiet = const {}, this.usual = const {}});

  /// Answers of the quiet entry by action (several in a row for one action: one each time, the last one kept).
  Map<String, List<_Answer>> quiet;

  /// Answers of the usual way by action.
  Map<String, List<_Answer>> usual;

  final names = <String>[];

  static String _nameOf(RequestOptions r) {
    final q = r.uri.queryParameters;
    if (r.uri.path == '/source/plugin/tsdmapp/poll.php') {
      return 'quiet ${q['action']}';
    }
    if (r.uri.path == '/plugin.php' && q['id'] == 'tsdmapp:api') {
      return 'usual ${q['action']}';
    }
    return '${r.method} ${r.uri}';
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (requestStream != null) {
      await requestStream.drain<void>();
    }
    final name = _nameOf(options);
    names.add(name);
    final action = options.uri.queryParameters['action'];
    final table = name.startsWith('quiet ')
        ? quiet
        : (name.startsWith('usual ') ? usual : const <String, List<_Answer>>{});
    final answers = table[action];
    if (answers == null || answers.isEmpty) {
      throw DioException.connectionError(requestOptions: options, reason: 'unexpected request $name');
    }
    final answer = answers.length > 1 ? answers.removeAt(0) : answers.first;
    return ResponseBody.fromString(
      answer.body,
      answer.status,
      headers: {
        Headers.contentTypeHeader: ['${answer.type}; charset=utf-8'],
        ...answer.headers,
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

NetClientProvider _client(_Forum forum) =>
    NetClientProvider.buildNoCookie(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum);

Future<Either<AppException, FetchedNotification>> _poll(_Forum forum, {bool bypassGate = false}) =>
    NotificationRepository().fetchNotificationWith(_client(forum), timestamp: _since, bypassGate: bypassGate).run();

Map<String, Object?> _online({
  String scope = 'members',
  List<Map<String, Object?>> members = const [],
  int seeInvisible = 0,
  Map<String, Object?>? counts,
  int page = 1,
  int? total,
  int hasMore = 0,
  int uid = _uid,
}) => {
  'ok': 1,
  'api': 1,
  'time': _now,
  'uid': uid,
  'type': 'online',
  'schema': 79,
  'scope': scope,
  'onlinehold': 900,
  'see_invisible': seeInvisible,
  'counts': counts ?? {'members': members.length, 'guests': 3},
  'members': members,
  if (scope == 'members') ...{'page': page, 'perpage': 50, 'total': total ?? members.length, 'has_more': hasMore},
};

Map<String, Object?> _member(int uid, String name, {int invisible = 0, String group = 'Member'}) => {
  'uid': uid,
  'username': name,
  'groupid': 10,
  'grouptitle': group,
  'lastactivity': _now - 60,
  'invisible': invisible,
};

void main() {
  late AppDatabase db;
  late SettingsRepository settings;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _NoImages())),
      );
    await settings.init();
  });
  tearDownAll(() async {
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });
  setUp(TsdmAppApi.reset);

  group('the poll asks through the quiet entry', () {
    test('nothing new: one quiet notify, nothing the usual way', () async {
      final forum = _Forum(
        quiet: {
          'notify': [_Answer.json(_notify())],
        },
      );
      final result = await _poll(forum);
      expect(result.isRight(), isTrue);
      expect(forum.names, ['quiet notify']);
      expect(TsdmAppApi.knownQuietMissing, isFalse);
    });

    test('a refresh the user asked for goes the usual way', () async {
      final forum = _Forum(
        usual: {
          'notify': [_Answer.json(_notify())],
          'pmlist': [
            _Answer.json({
              'ok': 1,
              'api': 1,
              'time': _now,
              'uid': _uid,
              'closed': 0,
              'timeoffset': 8,
              'page': 1,
              'perpage': 20,
              'count': 0,
              'pms': const <Object>[],
            }),
          ],
        },
      );
      await _poll(forum, bypassGate: true);
      expect(forum.names.where((e) => e.startsWith('quiet')), isEmpty);
      expect(forum.names, contains('usual notify'));
    });

    test('outside a poll every action goes the usual way', () async {
      final forum = _Forum(
        usual: {
          'notify': [_Answer.json(_notify())],
        },
      );
      expect(await TsdmAppApi.ask(_client(forum), 'notify'), isNotNull);
      expect(forum.names, ['usual notify']);
    });

    test('no quiet entry (404): the usual way at once, remembered; the plugin is not taken for missing', () async {
      final forum = _Forum(
        quiet: {
          'notify': [_missing],
        },
        usual: {
          'notify': [_Answer.json(_notify())],
        },
      );
      expect((await _poll(forum)).isRight(), isTrue);
      expect(forum.names, ['quiet notify', 'usual notify']);
      expect(TsdmAppApi.knownQuietMissing, isTrue);
      expect(TsdmAppApi.knownUnavailable, isFalse);
      forum.names.clear();
      // The notify answer made the plugin known with `status` not asked yet: the next poll asks it once, the usual
      // way too.
      expect((await _poll(forum)).isRight(), isTrue);
      expect(forum.names, ['usual status', 'usual notify'], reason: 'not tried again for a while');
      forum.names.clear();
      expect((await _poll(forum)).isRight(), isTrue);
      expect(forum.names, ['usual notify'], reason: 'not tried again for a while, status asked once');
    });

    test('an answer of the entry that is not JSON is taken as no entry', () async {
      final forum = _Forum(
        quiet: {
          'notify': [const _Answer('<html><body>default page</body></html>')],
        },
        usual: {
          'notify': [_Answer.json(_notify())],
        },
      );
      expect((await _poll(forum)).isRight(), isTrue);
      expect(forum.names, ['quiet notify', 'usual notify']);
      expect(TsdmAppApi.knownQuietMissing, isTrue);
      expect(TsdmAppApi.knownUnavailable, isFalse);
    });

    test('an action the entry leaves to the usual way: that call only', () async {
      final forum = _Forum(
        quiet: {
          'notify': [
            _Answer.json({'ok': 0, 'error': 'action'}),
          ],
        },
        usual: {
          'notify': [_Answer.json(_notify())],
        },
      );
      expect((await _poll(forum)).isRight(), isTrue);
      expect(forum.names, ['quiet notify', 'usual notify']);
      expect(TsdmAppApi.knownQuietMissing, isFalse);
    });

    test('"too soon" on the entry is waited for on the entry', () async {
      final forum = _Forum(
        quiet: {
          'notify': [
            _Answer.json({'ok': 0, 'error': 'busy', 'retry_after': 1}, status: 429),
            _Answer.json(_notify()),
          ],
        },
      );
      expect((await _poll(forum)).isRight(), isTrue);
      expect(forum.names, ['quiet notify', 'quiet notify']);
      expect(TsdmAppApi.knownQuietMissing, isFalse);
    });

    test("the site's browser check on the entry is no sign of a missing entry", () async {
      final forum = _Forum(
        quiet: {
          'notify': [_challenge],
        },
      );
      await _poll(forum);
      expect(forum.names.first, 'quiet notify');
      expect(forum.names.where((e) => e.startsWith('usual')), isEmpty);
      expect(TsdmAppApi.knownQuietMissing, isFalse);
      expect(TsdmAppApi.knownUnavailable, isFalse);
    });

    test('seen goes to the entry as well', () async {
      final forum = _Forum(
        quiet: {
          'notify': [
            _Answer.json(_notify(notices: [_oldUnread()])),
          ],
          'seen': [_seenOk],
        },
      );
      expect((await _poll(forum)).isRight(), isTrue);
      expect(forum.names, ['quiet notify', 'quiet seen']);
    });

    test('seen refused before the plugin ran (404): posted the usual way once', () async {
      final forum = _Forum(
        quiet: {
          'notify': [
            _Answer.json(_notify(notices: [_oldUnread()])),
          ],
          'seen': [_missing],
        },
        usual: {
          'seen': [_seenOk],
        },
      );
      expect((await _poll(forum)).isRight(), isTrue);
      expect(forum.names, ['quiet notify', 'quiet seen', 'usual seen']);
      expect(TsdmAppApi.knownQuietMissing, isTrue);
    });

    test('status inside a poll goes to the entry', () async {
      final forum = _Forum(
        quiet: {
          'status': [
            _Answer.json({
              'ok': 1,
              'api': 1,
              'version': '4.2.0',
              'time': _now,
              'uid': _uid,
              'formhash': _formhash,
              'actions': const ['status', 'notify', 'online'],
              'online': 1,
              'quiet': 1,
            }),
          ],
        },
      );
      await TsdmAppApi.quietly(() => TsdmAppApi.ensureStatus(_client(forum)));
      expect(forum.names, ['quiet status']);
      expect(TsdmAppApi.knowsOnline, isTrue);
    });
  });

  group('status names the online lists', () {
    TsdmAppPluginInfo info(Map<String, Object?> json) => TsdmAppPluginInfo.fromAnswer(json)!;

    test('online: 1 of 4.2.0, none of an older status, nothing from another action', () {
      expect(info({'version': '4.2.0', 'actions': <Object>[], 'online': 1}).online, isTrue);
      expect(info({'version': '4.1.0', 'actions': <Object>[]}).online, isFalse);
      expect(info({'version': '4.2.0', 'ok': 1}).online, isNull);
    });
  });

  group('online answers', () {
    test('a members page: rows, counts, paging', () {
      final answer = OnlineAnswer.fromJson(
        _online(
          members: [
            _member(1001, 'Bob'),
            _member(1002, 'Carol', invisible: 1),
            {'uid': 0, 'username': 'x'},
            {'uid': 1003},
          ],
          seeInvisible: 1,
          counts: {'members': 120, 'guests': 30, 'invisible': 4},
          page: 2,
          total: 124,
          hasMore: 1,
        ),
      )!;
      expect(answer.scope, OnlineScope.members);
      expect(answer.members.map((e) => e.uid), [1001, 1002], reason: 'rows without a member are skipped');
      expect(answer.members[1].invisible, isTrue);
      expect(answer.members[0].groupTitle, 'Member');
      expect(answer.members[0].lastActivity, DateTime.fromMillisecondsSinceEpoch((_now - 60) * 1000));
      expect((answer.memberCount, answer.guestCount, answer.invisibleCount), (120, 30, 4));
      expect((answer.page, answer.total, answer.hasMore, answer.seeInvisible), (2, 124, true, true));
      expect(answer.viewerUid, _uid);
    });

    test('a friends list; guests not kept; no invisible count for a member', () {
      final answer = OnlineAnswer.fromJson(
        _online(
          scope: 'friends',
          members: [_member(1001, 'Bob')],
          counts: {'members': 5, 'guests': null},
        ),
      )!;
      expect(answer.scope, OnlineScope.friends);
      expect((answer.guestCount, answer.invisibleCount, answer.hasMore), (null, null, false));
    });

    test('anything else is no answer', () {
      expect(OnlineAnswer.fromJson(null), isNull);
      expect(OnlineAnswer.fromJson({'ok': 0, 'error': 'login'}), isNull);
      expect(OnlineAnswer.fromJson(_online()..['type'] = 'other'), isNull);
      expect(OnlineAnswer.fromJson(_online()..['scope'] = 'everyone'), isNull);
      expect(OnlineAnswer.fromJson(_online()..remove('members')), isNull);
    });
  });

  group('the online repository', () {
    OnlineRepository repo(
      Map<String, dynamic>? Function(Map<String, String> query) answer, {
      List<Map<String, String>>? asked,
    }) => OnlineRepository(
      ask: (action, query) async {
        expect(action, 'online');
        asked?.add(query);
        return answer(query);
      },
      currentUid: () => _uid,
    );

    test('asks the scope, the page and at most 100 uids', () async {
      final asked = <Map<String, String>>[];
      final r = repo((q) => _online(scope: q['scope']!), asked: asked);
      await r.fetch(OnlineScope.members, page: 3);
      await r.fetch(OnlineScope.friends);
      await r.fetch(OnlineScope.uids, uids: [for (var i = 1; i <= 150; i++) i, -5]);
      expect(asked[0], {'scope': 'members', 'page': '3'});
      expect(asked[1], {'scope': 'friends'});
      expect(asked[2]['uids']!.split(',').length, OnlineRepository.maxUids);
    });

    test('log in, another account, no answer', () async {
      await expectLater(
        repo((_) => {'ok': 0, 'error': 'login'}).fetch(OnlineScope.members),
        throwsA(isA<OnlineLoginRequired>()),
      );
      await expectLater(
        repo((_) => _online(uid: 1001)).fetch(OnlineScope.members),
        throwsA(isA<IdentityChangedException>()),
      );
      await expectLater(repo((_) => null).fetch(OnlineScope.members), throwsA(isA<OnlineNotAnswered>()));
      expect(await repo((_) => null).onlineFriends(), isEmpty);
      expect(
        await repo((_) => _online(scope: 'friends', members: [_member(1001, 'Bob')])).onlineFriends(),
        {1001},
      );
    });

    test('nobody logged in: nothing asked', () async {
      var asked = false;
      final r = OnlineRepository(
        ask: (_, _) async {
          asked = true;
          return null;
        },
        currentUid: () => 0,
      );
      await expectLater(r.fetch(OnlineScope.members), throwsA(isA<OnlineLoginRequired>()));
      expect(asked, isFalse);
    });
  });

  group('the online list cubit', () {
    test('pages are appended, a member moving between pages is listed once', () async {
      final pages = {
        1: _online(members: [_member(1001, 'Bob'), _member(1002, 'Carol')], total: 3, hasMore: 1),
        2: _online(members: [_member(1002, 'Carol'), _member(1003, 'Dave')], page: 2, total: 3),
      };
      final cubit = OnlineListCubit(
        OnlineRepository(ask: (_, q) async => pages[int.parse(q['page'] ?? '1')], currentUid: () => _uid),
        OnlineScope.members,
      );
      await cubit.load();
      expect(cubit.state.members.map((e) => e.uid), [1001, 1002]);
      expect(cubit.state.hasMore, isTrue);
      await cubit.loadMore();
      expect(cubit.state.members.map((e) => e.uid), [1001, 1002, 1003]);
      expect(cubit.state.hasMore, isFalse);
      await cubit.close();
    });

    test('a refresh that failed keeps the list; a first load that failed says so', () async {
      var fail = false;
      final cubit = OnlineListCubit(
        OnlineRepository(
          ask: (_, _) async => fail ? null : _online(members: [_member(1001, 'Bob')]),
          currentUid: () => _uid,
        ),
        OnlineScope.members,
      );
      await cubit.load();
      fail = true;
      await cubit.load();
      expect(cubit.state.status, OnlineListStatus.success);
      expect(cubit.state.members, hasLength(1));
      expect(cubit.state.failure, isNotNull);
      await cubit.close();

      final failing = OnlineListCubit(
        OnlineRepository(ask: (_, _) async => {'ok': 0, 'error': 'login'}, currentUid: () => _uid),
        OnlineScope.friends,
      );
      await failing.load();
      expect(failing.state.status, OnlineListStatus.needLogin);
      await failing.close();
      final broken = OnlineListCubit(
        OnlineRepository(ask: (_, _) async => null, currentUid: () => _uid),
        OnlineScope.members,
      );
      await broken.load();
      expect(broken.state.status, OnlineListStatus.failure);
      expect(broken.state.failure?.kind, isNot(LoadFailureKind.needLogin));
      await broken.close();
    });
  });

  group('pages', () {
    Widget app(Widget child) => TranslationProvider(child: MaterialApp(home: child));

    testWidgets('the members online page: two tabs, invisible members marked', (tester) async {
      final repository = OnlineRepository(
        ask: (_, q) async => q['scope'] == 'friends'
            ? _online(scope: 'friends')
            : _online(
                members: [_member(1001, 'Bob'), _member(1002, 'Carol', invisible: 1)],
                seeInvisible: 1,
                counts: {'members': 2, 'guests': 0, 'invisible': 1},
              ),
        currentUid: () => _uid,
      );
      await tester.pumpWidget(app(OnlineMembersPage(repository: repository)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('online-tab-all')), findsOneWidget);
      expect(find.byKey(const ValueKey('online-tab-friends')), findsOneWidget);
      expect(find.byKey(const ValueKey('online-member-1001')), findsOneWidget);
      expect(find.byKey(const ValueKey('online-member-1002')), findsOneWidget);
      expect(find.byKey(const ValueKey('friend-invisible')), findsOneWidget, reason: 'Carol only');
      await tester.tap(find.byKey(const ValueKey('online-tab-friends')));
      await tester.pumpAndSettle();
      expect(find.text(t.friendPage.online.emptyFriends), findsOneWidget);
    });

    testWidgets('a friend online is marked on its card', (tester) async {
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ListView(
              children: const [
                FriendCard(Friend(uid: '1001', username: 'Bob'), online: true),
                FriendCard(Friend(uid: '1002', username: 'Carol')),
              ],
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('friend-online-dot')), findsOneWidget);
      expect(find.byKey(const ValueKey('friend-invisible')), findsNothing);
    });

    testWidgets('a plugin taken for missing after its status named the lists: the forum page, nothing asked', (
      tester,
    ) async {
      // This run's status said `online: 1`; a later answer was `off` (or not JSON): the plugin is not used for an
      // hour, every action refused, while what the status told is kept for the settings page.
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer({
        'version': '4.5.0',
        'actions': const ['status', 'notify', 'online'],
        'online': 1,
        'hhmsg': 1,
      });
      expect(TsdmAppApi.knowsOnline, isTrue, reason: 'control: the status named them');
      expect(TsdmAppApi.knowsExchangeMessages, isTrue, reason: 'control');
      TsdmAppApi.markUnavailable();
      expect(TsdmAppApi.knowsOnline, isFalse);
      expect(TsdmAppApi.knowsExchangeMessages, isFalse);
      expect(TsdmAppApi.pluginInfo.value?.online, isTrue, reason: 'still shown on the settings page');
      final forum = _Forum();
      getIt.registerFactory<NetClientProvider>(() => _client(forum));
      addTearDown(() => getIt.unregister<NetClientProvider>());
      await tester.pumpWidget(app(OnlineMembersGate(fallback: (_) => const Text('forum page'))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text('forum page'), findsOneWidget);
      expect(forum.names, isEmpty);
      // The hour passed: the lists are read from the plugin again.
      TsdmAppApi.expireUnavailable();
      expect(TsdmAppApi.knowsOnline, isTrue);
    });

    testWidgets('without the online lists the forum page is shown', (tester) async {
      final forum = _Forum(
        usual: {
          'status': [
            _Answer.json({
              'ok': 1,
              'api': 1,
              'version': '4.1.0',
              'time': _now,
              'uid': _uid,
              'actions': const ['status', 'notify'],
            }),
          ],
        },
      );
      getIt.registerFactory<NetClientProvider>(() => _client(forum));
      addTearDown(() => getIt.unregister<NetClientProvider>());
      await tester.pumpWidget(app(OnlineMembersGate(fallback: (_) => const Text('forum page'))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text('forum page'), findsOneWidget);
      expect(forum.names, ['usual status']);
    });
  });
}
