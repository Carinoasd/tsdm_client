/// The private message list showed a letter in a circle for every conversation, while the notice list next to it and
/// the conversation page show avatars: the card of a conversation gave its avatar no address.
///
/// The stored conversation carries the uid of the other person (both data paths), which the address is built from
/// as on the notice cards. A uid that is no member's gives no address and keeps the letter, as does a member without
/// an uploaded avatar (the forum answers 404 for it).
library;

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
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/widgets/card/notice_card_v2.dart';
import 'package:tsdm_client/widgets/heroes.dart';

/// No network in tests: the avatar is asked from a client that never answers.
final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

PersonalMessageV2 _conversation(int peerUid, String peerUsername) => PersonalMessageV2(
  timestamp: 1700000000,
  data: 'hello',
  peerUid: peerUid,
  peerUsername: peerUsername,
  sender: false,
  alreadyRead: true,
);

void main() {
  late AppDatabase db;
  late SettingsRepository settings;

  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineAdapter())),
      );
    await settings.init();
  });
  tearDown(() async {
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  /// The avatar of the card of [data] in the private message list.
  Future<HeroUserAvatar> avatarOf(WidgetTester tester, PersonalMessageV2 data) async {
    final auth = AuthenticationRepository();
    addTearDown(auth.dispose);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(body: PersonalMessageCardV2(data)),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      TranslationProvider(
        child: RepositoryProvider<AuthenticationRepository>.value(
          value: auth,
          child: MaterialApp.router(routerConfig: router),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.widget<HeroUserAvatar>(find.byType(HeroUserAvatar));
  }

  testWidgets('the card of a conversation asks the avatar of the other person', (tester) async {
    final avatar = await avatarOf(tester, _conversation(1001, 'Bob'));
    expect(avatar.avatarUrl, isNotNull);
    expect(avatar.avatarUrl, avatarUrlOfUid('1001'));
    expect(avatar.username, 'Bob');
    expect(avatar.disableHero, isTrue);
  });

  testWidgets('a uid that is no member gives no address: the letter stays', (tester) async {
    final avatar = await avatarOf(tester, _conversation(0, 'Carol'));
    expect(avatar.avatarUrl, isNull);
    expect(avatar.username, 'Carol');
  });
}
