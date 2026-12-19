import 'package:system_network_proxy/system_network_proxy.dart';
import 'package:tsdm_client/features/attachment_download/repository/attachment_download_manager.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/custom_emoji/repository/custom_emoji_store.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/floor_bookmark/repository/floor_bookmark_store.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_last_values_store.dart';
import 'package:tsdm_client/features/forum_watch/repository/forum_watch_store.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/offline_thread/repository/offline_thread_repository.dart';
import 'package:tsdm_client/features/pokemon/repository/adventure_cache.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread_follow/repository/followed_thread_store.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/proxy_provider/proxy_provider.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/connection/connection.dart' as conn;
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/saved_answer_store.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/platform.dart';

/// Instance names can be used.
abstract final class ServiceKeys {
  /// Net client without cookie.
  static const noCookie = 'normal';

  /// Cookie provider empty user info and cookie.
  static const empty = 'empty';
}

/// 3. All providers **MUST NOT** be directly used by blocs or elsewhere.
///
/// This rule is to ensure clear and lightweight dependencies.
Future<void> initProviders() async {
  if (!isWeb) {
    // Only init cache directories on native platforms.
    await initCache();
  }

  // For `ProxyProvider`.
  // system_network_proxy is only available on desktop platforms.
  if (isDesktop) {
    SystemNetworkProxy.init();
  }

  // TODO: These separated init steps make it not testable.

  /// Dart analyzer does not work on conditional export.
  // ignore: undefined_function
  final db = AppDatabase(conn.connect());
  final preloadedCookie = await preloadCookie(db);
  // The image cache table is not read here any more: rows are looked up by their url when an image is shown. Read
  // whole before the first frame, a large table (150 000 rows) doubled the time to it.
  final storageProvider = StorageProvider.forApp(db, preloadedCookie);

  final settingsRepo = SettingsRepository(storageProvider);
  await settingsRepo.init();

  getIt
    ..registerSingleton(ProxyProvider())
    ..registerSingleton(db)
    ..registerSingleton(storageProvider)
    ..registerSingleton(settingsRepo, dispose: (s) async => s.dispose())
    ..registerSingleton(CookieProvider.build())
    ..registerFactory(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
    ..registerFactory(NetClientProvider.build)
    ..registerFactory(NetClientProvider.buildNoCookie, instanceName: ServiceKeys.noCookie)
    ..registerSingleton(NetErrorSaver())
    ..registerSingleton(AdventureCache())
    // The last homepage and guide of each account, shown at the next start while they are asked again.
    ..registerSingleton(SavedAnswerStore())
    // One write queue for every thread page, the settings and the cache sheet.
    ..registerSingleton(OfflineThreadRepository())
    // The drafts the editors did not send, a file per account; the emojis used lately.
    ..registerSingleton(LocalDraftStore())
    // What each account sent last in each forum with the form of the forms plugin, a file per account.
    ..registerSingleton(FormPostLastValuesStore())
    ..registerSingleton(BgmIndexWallChoicesStore())
    // The view, order and manage mode each account chose on the music walls, a file per account.
    ..registerSingleton(BgmMusicChoicesStore())
    // The attachment downloads of every account.
    ..registerSingleton(AttachmentDownloadManager())
    // The floor bookmarks of every account.
    ..registerSingleton(FloorBookmarkStore())
    // What every account watches for new threads: one store for the page, the check and the cross-device sync.
    ..registerSingleton(ForumWatchStore(storageProvider), dispose: (s) async => s.dispose())
    // The threads every account follows: one store for the list, its check and the cross-device sync.
    ..registerSingleton(FollowedThreadStore(storageProvider), dispose: (s) async => s.dispose())
    ..registerSingleton(RecentEmojiStore())
    // The custom emoji packs and the uploads made of their images.
    ..registerSingleton(CustomEmojiStore());
  await getIt.allReady();

  getIt.registerSingleton(
    ImageCacheProvider(
      getIt.get<NetClientProvider>(instanceName: ServiceKeys.noCookie),
      sessionClientOf: currentAccountImageClient,
    ),
    dispose: (s) async => s.dispose(),
  );
  await getIt.allReady();
}
