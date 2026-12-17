/// How the homepage tells and survives the failures around it.
///
/// 1. the avatar request (the profile page) failing does not fail the homepage: the page shows with the avatar the
///    answer names; a refresh asks the page and the profile together, not one after the other;
/// 2. a failed check of the daily red packet alone is told (a one-off failure the page shows with a retry), not taken
///    for the forum offering none.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/homepage/bloc/homepage_bloc.dart';
import 'package:tsdm_client/features/profile/repository/profile_repository.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/forum_home_repository/forum_home_repository.dart';
import 'package:tsdm_client/utils/load_failure.dart';

/// A fixture answer, its member renamed ([_neutral]).
Map<String, dynamic> _json(String name) =>
    _neutral(jsonDecode(File('test/data/tsdmapp/$name').readAsStringSync()))! as Map<String, dynamic>;

/// The member the fixtures were recorded as (read from them, never named here), renamed by [_neutral].
final _fixtureMember =
    (jsonDecode(File('test/data/tsdmapp/index_v5_member.json').readAsStringSync()) as Map<String, dynamic>)['user']
        as Map<String, dynamic>;
final _fixtureUid = _fixtureMember['uid'] as int;
final _fixtureName = _fixtureMember['username'] as String;

/// [value] with the member of the fixtures replaced by Alice (uid 1000).
Object? _neutral(Object? value) => switch (value) {
  final Map<String, dynamic> m => {
    for (final MapEntry(:key, value: v) in m.entries)
      key: (key == 'uid' || key == 'authorid') && '$v' == '$_fixtureUid' ? (v is String ? '1000' : 1000) : _neutral(v),
  },
  final List<dynamic> l => [for (final e in l) _neutral(e)],
  final String s => s.replaceAll(_fixtureName, 'alice').replaceAll(RegExp('uid=$_fixtureUid\\b'), 'uid=1000'),
  _ => value,
};

const _alice = UserLoginInfo(uid: 1000, username: 'alice');
const _answerAvatar = 'https://example.com/avatar/answer.png';
const _profileAvatar = 'https://example.com/avatar/profile.png';

/// The forum: the member's homepage (no daily packet, no daily visit), the profile page failing with HTTP 500 while
/// [profileFails], and either answer held while its completer is pending.
final class _Forum implements HttpClientAdapter {
  bool profileFails = false;
  bool homepageFails = false;
  Completer<void>? holdHomepage;
  Completer<void>? holdProfile;
  final requests = <Uri>[];

  Iterable<Uri> get homepage => requests.where((e) => e.path == '/forum.php' && e.queryParameters['mod'] == null);
  Iterable<Uri> get profile => requests.where((e) => e.path == '/home.php');

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    requests.add(uri);
    final Object body;
    var status = 200;
    if (uri.path == '/forum.php' && uri.queryParameters['mod'] == null) {
      await holdHomepage?.future;
      if (homepageFails) {
        return ResponseBody.fromString('server error', 500);
      }
      final json = _json('index_v5_member.json')..remove('document');
      body = {
        ...json,
        'user': {...json['user'] as Map<String, dynamic>, 'avatar': _answerAvatar},
        'red_packet': null,
      };
    } else if (uri.path == '/home.php') {
      await holdProfile?.future;
      if (profileFails) {
        status = 500;
        body = 'server error';
      } else {
        final json = _json('profile_v4_self.json');
        body = {
          ...json,
          'user': {...json['user'] as Map<String, dynamic>, 'avatar': _profileAvatar},
        };
      }
    } else {
      body = '';
    }
    return ResponseBody.fromString(
      body is String ? body : jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [if (body is String) 'text/html' else 'application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Authentication with the current account the test sets: a page served to an account verifies it.
final class _Auth extends Fake implements AuthenticationRepository {
  _Auth(this.currentUser);

  @override
  UserLoginInfo? currentUser;

  final _controller = StreamController<AuthStatus>.broadcast(sync: true);

  @override
  Stream<AuthStatus> get status => _controller.stream;

  @override
  AuthStatus? get latestStatus => null;

  @override
  int get identityEpoch => 0;

  @override
  AsyncVoidEither loginWithServedUser(UserLoginInfo? user, {required bool guest, int? fetchedAs, int? epoch}) =>
      AsyncVoidEither(() async {
        currentUser = guest ? null : user;
        return rightVoid();
      });

  Future<void> close() => _controller.close();
}

void main() {
  late AppDatabase db;
  late SettingsRepository settings;
  late _Forum forum;
  late ForumHomeRepository home;
  late _Auth auth;

  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));
  setUp(() async {
    TsdmAppApi.reset();
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    forum = _Forum();
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider(_alice, {}))
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerFactory<NetClientProvider>(
        () => NetClientProvider.build(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
      );
    await settings.init();
    await settings.setValue(SettingsKeys.loginUsername, _alice.username!);
    await settings.setValue(SettingsKeys.loginUid, _alice.uid!);
    home = ForumHomeRepository();
    auth = _Auth(_alice);
  });
  tearDown(() async {
    await auth.close();
    await home.dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  HomepageBloc homepage() {
    final bloc = HomepageBloc(
      forumHomeRepository: home,
      profileRepository: ProfileRepository(),
      authenticationRepository: auth,
    );
    addTearDown(bloc.close);
    return bloc;
  }

  /// The first state of [bloc] that is no longer loading.
  Future<HomepageState> settled(HomepageBloc bloc) =>
      bloc.stream.firstWhere((s) => s.status != HomepageStatus.loading).timeout(const Duration(seconds: 10));

  group('1. the avatar request', () {
    test('a failed profile page does not fail the load: the avatar the answer names shows', () async {
      forum.profileFails = true;
      final bloc = homepage()..add(HomepageLoadRequested());
      final shown = await settled(bloc);
      expect(shown.status, HomepageStatus.success, reason: 'the page came, only the avatar failed');
      expect(shown.loggedUserInfo?.avatarUrl, _answerAvatar);
      expect(forum.profile, isNotEmpty, reason: 'the profile was asked and failed');
    });

    test('a load with both answers shows the profile avatar, as before', () async {
      final bloc = homepage()..add(HomepageLoadRequested());
      final shown = await settled(bloc);
      expect(shown.status, HomepageStatus.success);
      expect(shown.loggedUserInfo?.avatarUrl, _profileAvatar);
    });

    test('a failed profile page does not fail a refresh', () async {
      forum.profileFails = true;
      final bloc = homepage()..add(HomepageRefreshRequested());
      final shown = await settled(bloc);
      expect(shown.status, HomepageStatus.success);
      expect(shown.loggedUserInfo?.avatarUrl, _answerAvatar);
    });

    test('a refresh asks the profile while the page is still on its way', () async {
      forum.holdHomepage = Completer<void>();
      final bloc = homepage()..add(HomepageRefreshRequested());
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (forum.profile.isEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(forum.homepage, hasLength(1));
      expect(forum.profile, isNotEmpty, reason: 'both requests run together, the page still held');
      forum.holdHomepage!.complete();
      final shown = await settled(bloc);
      expect(shown.status, HomepageStatus.success);
      expect(shown.loggedUserInfo?.avatarUrl, _profileAvatar);
    });
  });

  group('2. the daily red packet check', () {
    test('a failed check is told once, a new check clears it', () async {
      final bloc = homepage()..add(HomepageLoadRequested());
      final shown = await settled(bloc);
      expect(shown.status, HomepageStatus.success);
      expect(shown.dailyRedPacketCheckFailure, isNull);

      forum.homepageFails = true;
      bloc.add(const HomepageDailyRedPacketCheckRequested());
      final failed = await bloc.stream
          .firstWhere((s) => !s.checkingDailyRedPacket)
          .timeout(const Duration(seconds: 10));
      expect(failed.status, HomepageStatus.success, reason: 'the page stays');
      expect(failed.dailyRedPacketCheckFailure?.kind, LoadFailureKind.server);
      expect(failed.dailyRedPacketCheckFailure?.statusCode, 500);

      // Checking again starts from no failure; a check that works shows none.
      forum.homepageFails = false;
      bloc.add(const HomepageDailyRedPacketCheckRequested());
      final checking = await bloc.stream.firstWhere((s) => s.checkingDailyRedPacket);
      expect(checking.dailyRedPacketCheckFailure, isNull);
      final done = await bloc.stream.firstWhere((s) => !s.checkingDailyRedPacket).timeout(const Duration(seconds: 10));
      expect(done.dailyRedPacketCheckFailure, isNull);
      expect(done.status, HomepageStatus.success);
    });
  });
}
