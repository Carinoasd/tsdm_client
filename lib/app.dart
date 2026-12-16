import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:rxdart/rxdart.dart' show Rx;
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/app_lock/cubit/app_lock_cubit.dart';
import 'package:tsdm_client/features/app_lock/widgets/app_lock_gate.dart';
import 'package:tsdm_client/features/audio_player/widgets/audio_mini_player.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/background_sync/background_sync_bridge_cubit.dart';
import 'package:tsdm_client/features/background_sync/background_sync_events.dart';
import 'package:tsdm_client/features/background_sync/other_accounts_auto_sync.dart';
import 'package:tsdm_client/features/blocking/cubit/user_block_cubit.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/blocking/widgets/user_block_failure_listener.dart';
import 'package:tsdm_client/features/cache/bloc/image_cache_trigger_cubit.dart';
import 'package:tsdm_client/features/cache/repository/image_cache_repository.dart';
import 'package:tsdm_client/features/checkin/bloc/auto_checkin_bloc.dart';
import 'package:tsdm_client/features/checkin/bloc/checkin_bloc.dart';
import 'package:tsdm_client/features/checkin/repository/auto_checkin_repository.dart';
import 'package:tsdm_client/features/checkin/repository/checkin_repository.dart';
import 'package:tsdm_client/features/checkin/utils/auto_checkin_summary.dart';
import 'package:tsdm_client/features/checkin/widgets/checkin_day_watcher.dart';
import 'package:tsdm_client/features/favorite/repository/favorite_repository.dart';
import 'package:tsdm_client/features/floor_bookmark/cubit/floor_bookmark_cubit.dart';
import 'package:tsdm_client/features/forum/repository/forum_repository.dart';
import 'package:tsdm_client/features/forum_watch/cubit/forum_watch_cubit.dart';
import 'package:tsdm_client/features/forum_watch/repository/forum_watch_store.dart';
import 'package:tsdm_client/features/forum_watch/utils/forum_watch_fetch.dart';
import 'package:tsdm_client/features/forum_watch/utils/forum_watch_notice.dart';
import 'package:tsdm_client/features/home/cubit/init_cubit.dart';
import 'package:tsdm_client/features/home_widget/bloc/home_widget_sync_cubit.dart';
import 'package:tsdm_client/features/home_widget/repository/home_widget_channel.dart';
import 'package:tsdm_client/features/homepage/repository/guide_feed.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/features/local_notice/opt_in_notifications.dart';
import 'package:tsdm_client/features/local_notice/show.dart';
import 'package:tsdm_client/features/login_device/login_device_coordinator.dart';
import 'package:tsdm_client/features/login_device/widgets/login_device_revoked_watcher.dart';
import 'package:tsdm_client/features/multi_user/cubit/current_account_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/auto_notification_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_auto_sync_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/notification_sync_all_cubit.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/notification/repository/notification_sync_all_repository.dart';
import 'package:tsdm_client/features/open_in_app/clipboard_link_prompt.dart';
import 'package:tsdm_client/features/profile/bloc/current_title_cubit.dart';
import 'package:tsdm_client/features/profile/repository/profile_repository.dart';
import 'package:tsdm_client/features/quick_open/view/quick_open_dialog.dart';
import 'package:tsdm_client/features/read_later/cubit/read_later_cubit.dart';
import 'package:tsdm_client/features/reading_progress/cubit/reading_progress_cubit.dart';
import 'package:tsdm_client/features/reading_progress/repository/reading_progress_store.dart';
import 'package:tsdm_client/features/replied_thread/cubit/replied_thread_cubit.dart';
import 'package:tsdm_client/features/root/bloc/points_changes_cubit.dart';
import 'package:tsdm_client/features/root/bloc/root_location_cubit.dart';
import 'package:tsdm_client/features/root/view/singleton.dart';
import 'package:tsdm_client/features/session_expiry/cubit/session_expiry_cubit.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/share_receive/models/shared_content.dart';
import 'package:tsdm_client/features/share_receive/share_dispatcher.dart';
import 'package:tsdm_client/features/share_receive/share_receiver.dart';
import 'package:tsdm_client/features/shortcuts/widgets/app_shortcuts_watcher.dart';
import 'package:tsdm_client/features/site_check/site_check_coordinator.dart';
import 'package:tsdm_client/features/sync/sync_coordinator.dart';
import 'package:tsdm_client/features/theme/cubit/theme_cubit.dart';
import 'package:tsdm_client/features/theme/dark_schedule.dart';
import 'package:tsdm_client/features/thread/v1/bbcode/smilies.dart';
import 'package:tsdm_client/features/thread_follow/cubit/followed_threads_cubit.dart';
import 'package:tsdm_client/features/thread_follow/repository/followed_thread_store.dart';
import 'package:tsdm_client/features/thread_follow/utils/followed_thread_fetch.dart';
import 'package:tsdm_client/features/thread_follow/utils/followed_thread_notice.dart';
import 'package:tsdm_client/features/thread_visit_history/bloc/thread_visit_history_bloc.dart';
import 'package:tsdm_client/features/thread_visit_history/repository/thread_visit_history_repository.dart';
import 'package:tsdm_client/features/update/cubit/update_cubit.dart';
import 'package:tsdm_client/features/update/models/update_channel.dart';
import 'package:tsdm_client/features/update/widgets/forced_update_gate.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/app_routes.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_trim.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/forum_home_repository/forum_home_repository.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/themes/app_themes.dart';
import 'package:tsdm_client/utils/app_icon.dart';
import 'package:tsdm_client/utils/app_text_scale.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/high_refresh_rate.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/platform.dart';
import 'package:tsdm_client/utils/show_dialog.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/utils/tray_helper.dart';
import 'package:tsdm_client/utils/window_events.dart';
import 'package:tsdm_client/widgets/desktop_back_handler.dart';
import 'package:window_manager/window_manager.dart';

/// Main app for tsdm_client.
class App extends StatefulWidget {
  /// Constructor.
  const App(
    this.color,
    this.themeModeIndex, {
    required this.autoCheckin,
    required this.autoSyncNoticeSeconds,
    required this.fontFamily,
    required this.checkUpdate,
    super.key,
  });

  /// Initial color value.
  final int color;

  /// Initial theme mode index.
  final int themeModeIndex;

  /// Run auto checkin at startup or not.
  final bool autoCheckin;

  /// Duration to sync notice from server.
  final int autoSyncNoticeSeconds;

  /// Font family.
  final String fontFamily;

  /// Check update on app startup.
  final bool checkUpdate;

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> with WindowListener, WidgetsBindingObserver, LoggerMixin {
  /// Duration used to debounce the frequency to save window attributes into
  /// storage.
  ///
  /// Only save the latest value to storage if in recent duration no more attr
  /// changes triggered.
  static const _syncDebounceDuration = Duration(milliseconds: 80);

  /// Temporary store of current window position value.
  Offset _windowPosition = Offset.zero;

  /// Temporary store of current window size value.
  Size _windowSize = Size.zero;

  /// Timer to debounce the saving progress of window position.
  ///
  /// Save [_windowPosition] to storage when timer timeout.
  Timer? windowPositionTimer;

  /// Timer to debounce the saving progress of window size.
  ///
  /// Save [_windowSize] to storage when timer timeout.
  Timer? windowSizeTimer;

  /// Which metrics changes get a log line (GitHub #28).
  final _viewMetricsLogGate = ViewMetricsLogGate();

  /// Applies the high refresh rate setting on Android (GitHub #182).
  HighRefreshRateFollower? _highRefreshRate;

  /// Applies the app icon setting (Android and iOS).
  AppIconFollower? _appIcon;

  /// Text, links and images other apps share to this one (Android).
  ShareReceiver? _shareReceiver;

  Future<void> _saveWindowPosition() async {
    final settings = getIt.get<SettingsRepository>().currentSettings;
    if (settings.windowRememberPosition && !settings.windowInCenter && await _hasNormalWindowBounds()) {
      talker.debug('save window position $_windowPosition');
      // FIXME: Access provider in top-level components is anti-pattern.
      await getIt.get<StorageProvider>().saveOffset(SettingsKeys.windowPosition.name, _windowPosition);
    }
  }

  Future<void> _saveWindowSize() async {
    final settings = getIt.get<SettingsRepository>().currentSettings;
    if (settings.windowRememberSize && await _hasNormalWindowBounds()) {
      talker.debug('save window size $_windowSize');
      // FIXME: Access provider in top-level components is anti-pattern.
      await getIt.get<StorageProvider>().saveSize(SettingsKeys.windowSize.name, _windowSize);
    }
  }

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    WidgetsBinding.instance.addObserver(this);

    if (isAndroid) {
      _highRefreshRate = HighRefreshRateFollower(getIt.get<SettingsRepository>().settings);
    }

    if (isAndroid || isIOS) {
      _appIcon = AppIconFollower(getIt.get<SettingsRepository>().settings);
    }

    // 【新增】监听 Deep Link，将链接通过 pushNamed 压入路由栈（仅 Android）
    if (isAndroid) {
      const deepLinkChannel = MethodChannel('kzs.th000.tsdm_client/deepLink');

      // 获取冷启动链接，加异常捕获
      unawaited(
        deepLinkChannel
            .invokeMethod<String>('getInitialLink')
            .then((link) {
              if (link != null && mounted) {
                // 【修复点】补上 autoOpen=true，让 OpenInAppPage 自动解析并跳转
                unawaited(
                  router.pushNamed(
                    ScreenPaths.openInApp,
                    queryParameters: {'url': link, 'autoOpen': 'true'},
                  ),
                );
              }
            })
            .catchError((Object e, StackTrace st) {
              // 忽略非 Android 平台或插件未实现导致的 MissingPluginException
              talker.error('Failed to get initial deep link: $e');
            }),
      );

      // 监听热启动链接
      deepLinkChannel.setMethodCallHandler((call) async {
        if (call.method == 'onDeepLink') {
          final link = call.arguments as String?;
          if (link != null && mounted) {
            // 【修复点】补上 autoOpen=true，让 OpenInAppPage 自动解析并跳转
            unawaited(
              router.pushNamed(
                ScreenPaths.openInApp,
                queryParameters: {'url': link, 'autoOpen': 'true'},
              ),
            );
          }
        }
      });

      // What other apps share to this one: a forum link opens its page, anything else starts a new thread. The share
      // the app was launched with arrives before the first frame: the dispatcher waits for the app to be built.
      final dispatcher = ShareDispatcher.app();
      _shareReceiver = ShareReceiver(
        onShare: (content) async {
          if (await waitForRootNavigatorContext() == null || !mounted) {
            discardSharedFiles(content.imagePaths);
            return;
          }
          await dispatcher.dispatch(content);
        },
      );
      unawaited(_shareReceiver!.start());
    }
  }

  @override
  void dispose() {
    _shareReceiver?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    windowManager.removeListener(this);
    windowPositionTimer?.cancel();
    windowSizeTimer?.cancel();
    unawaited(_highRefreshRate?.dispose());
    unawaited(_appIcon?.dispose());
    if (isDesktop) {
      unawaited(TrayHelper.instance.dispose());
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    // Foreground/background moments anchor the notification tap lines in an exported log: a tap the OS delivers
    // arrives before the resume; a resume with no tap line only says the app came to front without a tap reaching
    // it, whatever brought it there (#14).
    debug('app lifecycle: ${state.name}');
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.detached) &&
        getIt.isRegistered<StorageProvider>()) {
      // The times cached images were shown wait in memory for a batch: write them before the app may be killed.
      unawaited(getIt.get<StorageProvider>().flushImageCacheUsedTimes());
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(logActiveLocalNotifications());
      _logViewMetrics('resumed', always: true);
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    _logViewMetrics('metrics changed');
  }

  /// Log the metrics the framework lays out with, and once more after the next frame so an exported log shows
  /// whether a frame followed the change (GitHub #28: a resize that never reaches the screen). [always] logs even
  /// when nothing changed since the last line, for the resume anchor.
  void _logViewMetrics(String reason, {bool always = false}) {
    final view = View.maybeOf(context);
    if (view == null) {
      return;
    }
    final changed = _viewMetricsLogGate.accept(view);
    if (!changed && !always) {
      return;
    }
    debug('$reason: ${describeViewMetrics(view)}');
    if (changed) {
      WidgetsBinding.instance.addPostFrameCallback((_) => debug('frame painted: ${describeViewMetrics(view)}'));
    }
  }

  /// Opens a page for a keyboard shortcut, unless that page is the one in view already.
  void _openFromKeyboard(String path) {
    if (router.routerDelegate.currentConfiguration.uri.path == path) {
      return;
    }
    unawaited(router.pushNamed(path));
  }

  void _openQuickOpen() {
    final context = router.routerDelegate.navigatorKey.currentState?.overlay?.context;
    if (context != null && context.mounted) {
      unawaited(showQuickOpenDialog(context));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.globalStatePage;

    // Keep the native menu in the same language as the UI, including device locale changes.
    if (isDesktop) {
      TrayHelper.instance.updateTranslations(context.t);
    }

    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<NotificationInfoRepository>(
          create: (_) => NotificationInfoRepository(),
          dispose: (repo) async => repo.dispose(),
        ),
        RepositoryProvider<NotificationRepository>(
          create: (_) => NotificationRepository(),
          dispose: (repo) async => repo.dispose(),
        ),
        RepositoryProvider<AuthenticationRepository>(
          create: (_) => AuthenticationRepository(),
          dispose: (repo) async => repo.dispose(),
        ),
        RepositoryProvider<UserBlockRepository>(
          create: (_) => UserBlockRepository(getIt.get<StorageProvider>()),
          dispose: (repo) async => repo.dispose(),
        ),
        // The reading progress, the quick phrases and the block list of the account kept on the forum for its other
        // devices (plugin 3.4.0); not lazy, so the start pulls them.
        RepositoryProvider<SyncCoordinator>(
          create: (context) => SyncCoordinator.build(authentication: context.repo(), blocks: context.repo())..start(),
          dispose: (coordinator) async => coordinator.dispose(),
          lazy: false,
        ),
        // The devices the accounts logged in on (plugin 3.6.0): this one registered at every login, its login dropped
        // when another device logged it out. Not lazy, so the start registers it.
        RepositoryProvider<LoginDeviceCoordinator>(
          create: (context) {
            final coordinator = LoginDeviceCoordinator(authentication: context.repo(), storage: getIt());
            unawaited(coordinator.start());
            return coordinator;
          },
          dispose: (coordinator) async => coordinator.dispose(),
          lazy: false,
        ),
        // The browser check of the site in front of the forum: shown in the web view when a request was refused, what
        // the web view got kept for the next start. Not lazy: the requests of the start already send what was kept.
        RepositoryProvider<SiteCheckCoordinator>(
          create: (_) {
            final coordinator = SiteCheckCoordinator(getIt());
            unawaited(coordinator.start());
            return coordinator;
          },
          dispose: (coordinator) => coordinator.dispose(),
          lazy: false,
        ),
        RepositoryProvider<CheckinRepository>(create: (_) => CheckinRepository(storageProvider: getIt())),
        RepositoryProvider<ForumHomeRepository>(
          create: (_) => ForumHomeRepository(),
          dispose: (repo) async => repo.dispose(),
        ),
        // The guide of the homepage, asked together with the homepage and saved per account for the next start.
        RepositoryProvider<GuideFeed>(create: (_) => GuideFeed()),
        RepositoryProvider<FavoriteRepository>(
          create: (_) => FavoriteRepository(),
          dispose: (repo) async => repo.dispose(),
        ),
        RepositoryProvider<ProfileRepository>(create: (_) => ProfileRepository()),
        RepositoryProvider<FragmentsRepository>(create: (_) => FragmentsRepository()),
        RepositoryProvider<ForumRepository>(create: (_) => ForumRepository()),
        RepositoryProvider<ImageCacheRepository>(
          create: (_) => ImageCacheRepository(getIt()),
          dispose: (repo) async => repo.dispose(),
        ),
        RepositoryProvider<ImageCacheTriggerCubit>(create: (context) => ImageCacheTriggerCubit(context.repo())),
        RepositoryProvider<ThreadVisitHistoryRepo>(create: (_) => ThreadVisitHistoryRepo(getIt.get<StorageProvider>())),
        RepositoryProvider<AutoCheckinRepository>(
          create: (_) => AutoCheckinRepository(storageProvider: getIt()),
          dispose: (repo) async => repo.dispose(),
        ),
        RepositoryProvider<NotificationSyncAllRepository>(
          create: (context) =>
              NotificationSyncAllRepository(storageProvider: getIt(), notificationRepository: context.repo()),
          dispose: (repo) async => repo.dispose(),
        ),
        // The other logged-in accounts, polled by the in-app auto sync when asked to; only where it always posted system
        // notifications (Android, Windows).
        if (alwaysPostsNotifications)
          RepositoryProvider<OtherAccountsAutoSync>(
            create: (context) => OtherAccountsAutoSync.forApp(
              storage: getIt(),
              notificationRepository: context.repo(),
              announce: (done) => showLocalNotificationWith(
                plugin: flnp,
                translations: t,
                info: done.latest!,
                account: LocalNoticeAccount(uid: done.uid, username: done.username, named: done.named),
                hideContent: getIt.get<SettingsRepository>().currentSettings.notificationHideContent,
              ),
            ),
            dispose: (others) async => others.dispose(),
          ),
        // Only the experimental app renderer asks it (for a floor showing smilies); it reads its saved table ahead
        // once that renderer is on, and nothing before.
        RepositoryProvider<SmiliesRepository>(
          lazy: false,
          create: (_) => SmiliesRepository(
            store: StorageSmiliesStore(getIt.get<StorageProvider>()),
            preloadWhen: getIt.get<SettingsRepository>().settings.map((e) => e.enableAppPostRenderer),
          ),
          dispose: (repo) => repo.dispose(),
        ),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider(create: (context) => NotificationStateAutoSyncCubit(context.repo())),
          BlocProvider(
            create: (_) => RootLocationCubit(),
            // Set lazy to false to react on first location change.
            lazy: false,
          ),
          BlocProvider(create: (context) => NotificationStateCubit(context.repo())),
          BlocProvider(
            create: (context) {
              final others = alwaysPostsNotifications ? context.repo<OtherAccountsAutoSync>() : null;
              final bloc = AutoNotificationCubit(
                authenticationRepository: context.repo(),
                notificationRepository: context.repo(),
                storageProvider: getIt(),
                afterPoll: others?.afterPoll,
              );
              if (widget.autoSyncNoticeSeconds > 0) {
                bloc.start(Duration(seconds: widget.autoSyncNoticeSeconds));
              }
              return bloc;
            },
          ),
          BlocProvider(
            create: (context) => NotificationBloc(
              notificationRepository: context.repo(),
              infoRepository: context.repo(),
              authRepo: context.repo(),
              storageProvider: getIt(),
            ),
          ),
          // Local block list of the current account. Every change of the known list (including the first one, so a
          // count made before the list was read is redone) reloads the notices from storage and recounts the unread
          // badge; hidden notices stay stored so unblocking shows them again. The callback is owned by the cubit and
          // ends with it.
          BlocProvider(
            create: (context) {
              final auth = context.repo<AuthenticationRepository>();
              final notificationBloc = context.read<NotificationBloc>();
              return UserBlockCubit(
                repository: context.repo(),
                currentUid: () => auth.effectiveCurrentUid,
                authStatus: auth.status,
                onListChanged: () {
                  if (!notificationBloc.isClosed) {
                    notificationBloc.add(NotificationReloadFromStorageRequested());
                  }
                },
              );
            },
            lazy: false,
          ),
          // Secondary title of the current account for the homepage, the own profile and the medal & title hub; read
          // on demand, keyed by account and dropped on every account change.
          BlocProvider(
            create: (context) {
              final auth = context.repo<AuthenticationRepository>();
              return CurrentTitleCubit(currentUid: () => auth.currentUser?.uid, authStatus: auth.status);
            },
          ),
          // The account in use and how many are saved, for the avatar in app bars and the editors (#184).
          BlocProvider(
            create: (context) {
              final auth = context.repo<AuthenticationRepository>();
              return CurrentAccountCubit(
                currentUser: () => auth.effectiveCurrentUser,
                authStatus: auth.status,
                accounts: getIt.get<StorageProvider>().allUsersStream(),
              );
            },
          ),
          // Top level: leaving the progress page must not cancel the run, like the auto checkin.
          BlocProvider(
            create: (context) => NotificationSyncAllCubit(
              repository: context.repo(),
              storageProvider: getIt(),
              authenticationRepository: context.repo(),
              infoRepository: context.repo(),
              autoNotificationCubit: context.read<AutoNotificationCubit>(),
              notificationBloc: context.read<NotificationBloc>(),
            ),
          ),
          if (alwaysPostsNotifications)
            // What the background message service (#80) and the in-app sync of the other accounts stored shows up in
            // the app without waiting for its own sync: the account switched to meanwhile may be the one synced.
            BlocProvider(
              create: (context) {
                final auth = context.repo<AuthenticationRepository>();
                final others = context.repo<OtherAccountsAutoSync>().synced;
                return BackgroundSyncBridgeCubit(
                  events: isAndroid
                      ? Rx.merge([FlutterBackgroundService().on(BackgroundSyncEvents.synced), others])
                      : others,
                  notificationBloc: context.read<NotificationBloc>(),
                  infoRepository: context.repo(),
                  currentUid: () => auth.effectiveCurrentUid,
                )..start();
              },
              lazy: false,
            ),
          BlocProvider(
            create: (context) =>
                SettingsBloc(fragmentsRepository: context.repo(), settingsRepository: getIt.get<SettingsRepository>()),
          ),
          BlocProvider(
            create: (context) =>
                ThreadVisitHistoryBloc(context.repo())..add(const ThreadVisitHistoryFetchAllRequested()),
          ),
          // Become top-level because of background auto-checkin feature.
          BlocProvider(
            create: (context) => CheckinBloc(
              checkinRepository: context.repo(),
              authenticationRepository: context.repo(),
              settingsRepository: getIt(),
            ),
          ),
          BlocProvider(
            create: (context) {
              final bloc = AutoCheckinBloc(
                autoCheckinRepository: context.repo(),
                settingsRepository: getIt(),
                storageProvider: getIt(),
              );
              if (widget.autoCheckin) {
                bloc.add(const AutoCheckinStartRequested());
              }
              return bloc;
            },
          ),
          if (HomeWidgetChannel.platformHasWidget)
            // The home screen widget follows the unread counts, the check-in record and the account in use.
            BlocProvider(
              create: (context) {
                final auth = context.repo<AuthenticationRepository>();
                return HomeWidgetSyncCubit(
                  unread: context.read<NotificationStateCubit>().stream,
                  accounts: getIt.get<StorageProvider>().allAccountsStream(),
                  auth: auth.status,
                  currentUid: () => auth.effectiveCurrentUid,
                )..start();
              },
              lazy: false,
            ),
          BlocProvider(
            create: (context) {
              final settings = getIt.get<SettingsRepository>().currentSettings;
              return ThemeCubit(
                accentColor: widget.color >= 0 ? Color(widget.color) : null,
                themeModeIndex: widget.themeModeIndex,
                fontFamily: widget.fontFamily,
                scheduled: settings.themeModeScheduled,
                schedule: DarkSchedule(start: settings.darkScheduleStart, end: settings.darkScheduleEnd),
              )..observeLifecycle();
            },
          ),
          BlocProvider(
            create: (context) {
              final settings = getIt.get<SettingsRepository>();
              final cubit = UpdateCubit(
                channel: UpdateChannel.of(settings.currentSettings.updateChannel),
                saveChannel: (channel) => settings.setValue(SettingsKeys.updateChannel, channel.index),
              );
              if (widget.checkUpdate) {
                // We intend to spawn the check process asynchronously, so do not wait it.
                unawaited(cubit.checkUpdate(delay: const Duration(seconds: 1), notice: false));
              }
              return cubit;
            },
          ),
          BlocProvider(create: (_) => PointsChangesCubit()),
          // Local "replied" marks of the current account for thread lists and the thread page (issue #21); not lazy
          // so the marks are loaded before the first list shows.
          BlocProvider(
            create: (context) => RepliedThreadCubit(storageProvider: getIt(), authenticationRepository: context.repo()),
            lazy: false,
          ),
          // The threads the current account put aside to read later; not lazy so the lists know them at once.
          BlocProvider(
            create: (context) => ReadLaterCubit(storageProvider: getIt(), authenticationRepository: context.repo()),
            lazy: false,
          ),
          // Where the current account stopped reading the threads it visited: the thread lists mark them, the thread
          // page goes on from there. Not lazy, so the first list shows the marks.
          BlocProvider(
            create: (context) => ReadingProgressCubit(
              store: StorageReadingProgressStore(getIt()),
              authenticationRepository: context.repo(),
            ),
            lazy: false,
          ),
          // The threads the account in use follows, checked for new replies while the app runs (the background
          // message service checks them too on Android). Not lazy: the check runs from the start.
          BlocProvider(
            create: (context) => FollowedThreadsCubit(
              store: FollowedThreadStore.app ?? FollowedThreadStore(getIt()),
              storage: getIt(),
              authenticationRepository: context.repo(),
              fetchFor: followedThreadFetcherOf,
              announce: (uid, thread) async {
                if (!autoSyncPostsNotifications) {
                  // Nothing is posted here: the list shows the new replies.
                  return true;
                }
                await showFollowedThreadNotification(
                  plugin: flnp,
                  translations: t,
                  thread: thread,
                  uid: uid,
                  hideContent: getIt.get<SettingsRepository>().currentSettings.notificationHideContent,
                );
                return true;
              },
              // Asked at each read: on iOS, macOS and Linux the notifications may be turned on or off meanwhile.
              onRead: alwaysPostsNotifications || systemNotificationGate.platform.optIn
                  ? (tid) {
                      if (!autoSyncPostsNotifications) {
                        return;
                      }
                      unawaited(
                        flnp
                            .cancel(id: followedThreadNoticeId(tid))
                            .catchError((Object e) => talker.warning('taking back notification failed: $e')),
                      );
                    }
                  : null,
            )..start(),
            lazy: false,
          ),
          // The forums and keywords the account in use watches for new threads, checked while the app runs (the
          // background message service checks them too on Android). Not lazy: the check runs from the start.
          BlocProvider(
            create: (context) => ForumWatchCubit(
              store: ForumWatchStore.app ?? ForumWatchStore(getIt()),
              storage: getIt(),
              authenticationRepository: context.repo(),
              fetchFor: forumWatchFetcherOf,
              announce: (uid, batch) async {
                if (!autoSyncPostsNotifications) {
                  // Nothing is posted here: the page of the alerts lists them.
                  return true;
                }
                await showForumWatchNotification(
                  plugin: flnp,
                  translations: t,
                  batch: batch,
                  uid: uid,
                  hideContent: getIt.get<SettingsRepository>().currentSettings.notificationHideContent,
                );
                return true;
              },
            )..start(),
            lazy: false,
          ),
          // The floor bookmarks of the current account: the floors mark theirs, the thread page and "my" list them.
          BlocProvider(
            create: (context) => FloorBookmarkCubit(store: getIt(), authenticationRepository: context.repo()),
            lazy: false,
          ),
          // Tells once per run which stored accounts have an expired login, and again when the account in use
          // expires while the app runs (issue #25).
          BlocProvider(
            create: (context) {
              final auth = context.repo<AuthenticationRepository>();
              return SessionExpiryCubit(storageProvider: getIt(), currentUid: () => auth.effectiveCurrentUid)..start();
            },
            lazy: false,
          ),
          BlocProvider(
            create: (context) {
              final cubit = InitCubit();
              // We intend to delete legacy files asynchronously, so do not wait it.
              unawaited(cubit.deleteV0LegacyData());
              // In the background long after the first frame, with the settings of that moment; the homepage no
              // longer waits for it.
              cubit.scheduleImageCacheTrim(() {
                final now = getIt.get<SettingsRepository>().currentSettings;
                if (!now.enableAutoClearImageCache) {
                  return null;
                }
                return ImageCacheLimits(
                  maxAge: now.autoClearImageCacheDuration > 0
                      ? Duration(seconds: now.autoClearImageCacheDuration)
                      : null,
                );
              });
              unawaited(cubit.autoClearFilePickerCache());
              return cubit;
            },
          ),
        ],
        child: Stack(
          alignment: Alignment.topLeft,
          children: [
            MultiBlocListener(
              listeners: [
                BlocListener<AutoCheckinBloc, AutoCheckinState>(
                  listenWhen: (prev, curr) => prev is! AutoCheckinStateFinished && curr is AutoCheckinStateFinished,
                  listener: (context, state) {
                    if (state is AutoCheckinStateFinished) {
                      talker.debug(
                        'auto checkin finished: succeeded=${state.succeeded.length} failed=${state.failed.length}',
                      );
                      // The current account may be one of them: its button shows the recorded check-in.
                      context.read<CheckinBloc>().add(const CheckinStatusRequested());
                      // A run started by the action that checks in the remaining accounts ends on the details page:
                      // no action to open it again on top of itself.
                      final onPage = context.read<RootLocationCubit>().currentPath == ScreenPaths.autoCheckinDetail;
                      showSnackBar(
                        context: context,
                        message: autoCheckinSummary(context.t, state),
                        // Without clearPrevious: the expired login hint of the same start may be showing, and it tells
                        // how to fix a failure told here; this bar waits its turn.
                        // No close icon: with it the bar wrapped onto two rows on small screens (issue #4); swipe,
                        // the action and the timeout still dismiss it.
                        actionOverflowThreshold: 0.6,
                        action: onPage
                            ? null
                            : SnackBarAction(
                                label: tr.viewDetail,
                                onPressed: () async => router.pushNamed(ScreenPaths.autoCheckinDetail),
                              ),
                      );
                    }
                  },
                ),
                BlocListener<NotificationSyncAllCubit, NotificationSyncAllState>(
                  listenWhen: (prev, curr) =>
                      prev is! NotificationSyncAllStateFinished && curr is NotificationSyncAllStateFinished,
                  listener: (context, state) {
                    if (state is NotificationSyncAllStateFinished) {
                      talker.debug('sync all accounts finished: ${state.results.length} account(s)');
                      // The progress page shows the result already: no action to open it again on top of itself.
                      final onPage = context.read<RootLocationCubit>().currentPath == ScreenPaths.notificationSyncAll;
                      showSnackBar(
                        context: context,
                        message: tr.syncAllFinished,
                        clearPrevious: true,
                        actionOverflowThreshold: 0.6,
                        action: onPage
                            ? null
                            : SnackBarAction(
                                label: tr.viewDetail,
                                onPressed: () async => router.pushNamed(ScreenPaths.notificationSyncAll),
                              ),
                      );
                    }
                  },
                ),
                BlocListener<SessionExpiryCubit, SessionExpiryState>(
                  listenWhen: (prev, curr) => prev.noticeSeq != curr.noticeSeq,
                  listener: (context, state) {
                    // The manage accounts page shows the expired accounts already: no action to open it on top of itself.
                    final onPage = context.read<RootLocationCubit>().currentPath == ScreenPaths.manageAccount;
                    showSnackBar(
                      context: context,
                      message: tr.sessionExpired.message(count: state.noticeCount),
                      actionOverflowThreshold: 0.6,
                      action: onPage
                          ? null
                          : SnackBarAction(
                              label: tr.sessionExpired.view,
                              onPressed: () async => router.pushNamed(ScreenPaths.manageAccount),
                            ),
                    );
                  },
                ),
                BlocListener<NotificationBloc, NotificationState>(
                  listener: (context, state) {
                    if (state.status == NotificationStatus.loading) {
                      final autoSyncState = context.read<AutoNotificationCubit>();
                      if (autoSyncState.state is AutoNoticeStateTicking) {
                        // Restart the auto notification sync process.
                        context.read<AutoNotificationCubit>().restart();
                      }
                    } else if (state.status == NotificationStatus.success) {
                      // Update last fetch notification time.
                      // We do it here because it's a global action lives in the entire lifetime of the app, not only when
                      // the notification page is live. This fixes the critical issue where time not updated.
                      if (state.latestTime != null) {
                        context.read<NotificationBloc>().add(NotificationRecordFetchTimeRequested(state.latestTime!));
                      }
                    }
                  },
                ),
                BlocListener<NotificationStateAutoSyncCubit, NotificationAutoSyncInfo?>(
                  listenWhen: (prev, curr) => curr != null && prev != curr,
                  listener: (context, state) async {
                    // The in-app sync announces the account in use; the notification carries it so a tap after a
                    // switch opens it as that account. Named like the other accounts' when every account is polled.
                    final user = context.repo<AuthenticationRepository>().currentUser;
                    final s = getIt.get<SettingsRepository>().currentSettings;
                    await showLocalNotification(
                      context,
                      state!,
                      account: user?.uid == null
                          ? null
                          : LocalNoticeAccount(
                              uid: user!.uid!,
                              username: user.username,
                              // Only where the other accounts are polled too (Android, Windows).
                              named: alwaysPostsNotifications && s.backgroundSyncAllAccounts,
                            ),
                    );
                  },
                ),
                // Content of identified authors is held back while the block list can not be read; say why, with a retry.
                const UserBlockFailureListener(),
                // The theme settings changed under the settings page (the cross-device sync applied another device's):
                // each one on its own, as the page saves them one after the other.
                BlocListener<SettingsBloc, SettingsState>(
                  listenWhen: (prev, curr) => prev.settingsMap.themeMode != curr.settingsMap.themeMode,
                  listener: (context, state) =>
                      context.read<ThemeCubit>().setThemeModeIndex(state.settingsMap.themeMode),
                ),
                BlocListener<SettingsBloc, SettingsState>(
                  listenWhen: (prev, curr) =>
                      prev.settingsMap.darkScheduleStart != curr.settingsMap.darkScheduleStart ||
                      prev.settingsMap.darkScheduleEnd != curr.settingsMap.darkScheduleEnd,
                  listener: (context, state) => context.read<ThemeCubit>().setSchedule(
                    DarkSchedule(start: state.settingsMap.darkScheduleStart, end: state.settingsMap.darkScheduleEnd),
                  ),
                ),
                BlocListener<SettingsBloc, SettingsState>(
                  listenWhen: (prev, curr) =>
                      prev.settingsMap.themeModeScheduled != curr.settingsMap.themeModeScheduled,
                  listener: (context, state) =>
                      context.read<ThemeCubit>().setScheduled(scheduled: state.settingsMap.themeModeScheduled),
                ),
                BlocListener<InitCubit, InitState>(
                  listenWhen: (prev, curr) => prev.v0LegacyDataDeleted != curr.v0LegacyDataDeleted,
                  listener: (context, state) async {
                    if (!state.v0LegacyDataDeleted) {
                      return;
                    }
                    final tr = context.t.init.v1DeleteLegacyData;
                    await showMessageSingleButtonDialog(context: context, title: tr.title, message: tr.detail);
                  },
                ),
              ],
              child: BlocBuilder<ThemeCubit, ThemeState>(
                buildWhen: (prev, curr) => prev != curr,
                builder: (context, state) {
                  final themeState = context.watch<ThemeCubit>().state;
                  final accentColor = themeState.accentColor;
                  final themeMode = themeState.effectiveThemeMode;
                  final fontFamily = themeState.fontFamily;
                  final textScaleFactor = context.select<SettingsBloc, double>(
                    (bloc) => bloc.state.settingsMap.textScaleFactor,
                  );
                  final chineseDisplayMode = ChineseDisplayMode.fromIndex(
                    context.select<SettingsBloc, int>((bloc) => bloc.state.settingsMap.chineseDisplayMode),
                  );

                  final lightTheme = AppTheme.makeLight(context, seedColor: accentColor, fontFamily: fontFamily);
                  final pureBlack = context.select<SettingsBloc, bool>((bloc) => bloc.state.settingsMap.darkPureBlack);
                  final darkTheme = AppTheme.makeDark(
                    context,
                    seedColor: accentColor,
                    fontFamily: fontFamily,
                    pureBlack: pureBlack,
                  );

                  return MaterialApp.router(
                    title: context.t.appName,
                    routerConfig: router,
                    locale: TranslationProvider.of(context).flutterLocale,
                    supportedLocales: AppLocaleUtils.supportedLocales,
                    localizationsDelegates: GlobalMaterialLocalizations.delegates,
                    theme: lightTheme,
                    darkTheme: darkTheme,
                    themeMode: themeMode,
                    scaffoldMessengerKey: snackbarKey,
                    builder: (context, child) {
                      final data = MediaQuery.of(context);
                      return MediaQuery(
                        data: data.copyWith(textScaler: appTextScaler(data.textScaler, textScaleFactor)),
                        child: ChineseDisplayHost(
                          mode: chineseDisplayMode,
                          child: _withAppLock(
                            // Under the lock: a locked app shows the lock first.
                            ForcedUpdateGate(
                              child: KeyboardShortcutsHost(
                                onSearch: () => _openFromKeyboard(ScreenPaths.search),
                                onSettings: () => _openFromKeyboard(ScreenPaths.settings.path),
                                onQuickOpen: _openQuickOpen,
                                // The mini player below every page while something is played.
                                child: DesktopBackHandler(child: AudioMiniPlayerHost(child: child ?? sizedBoxEmpty)),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            const RootSingleton(),
            CheckinDayWatcher(autoCheckinStarted: widget.autoCheckin),
            const SyncResumeWatcher(),
            const ClipboardLinkWatcher(),
            const LoginDeviceRevokedWatcher(),
            const AppShortcutsWatcher(),
          ],
        ),
      ),
    );
  }

  /// The lock screen over [app] while the app lock is locked (missing only in tests that do not register it).
  Widget _withAppLock(Widget app) =>
      getIt.isRegistered<AppLockCubit>() ? AppLockGate(cubit: getIt.get<AppLockCubit>(), child: app) : app;

  Future<bool> _hasNormalWindowBounds() async =>
      !await windowManager.isMaximized() && !await windowManager.isMinimized() && !await windowManager.isFullScreen();

  Future<void> _saveMaximized(bool maximized) async {
    if (!isDesktop || cmdArgs.noWindowChangeRecords) {
      return;
    }
    // Pending drag events must never overwrite the saved normal bounds.
    windowPositionTimer?.cancel();
    windowSizeTimer?.cancel();
    final repository = getIt.get<SettingsRepository>();
    if (repository.currentSettings.windowRememberSize) {
      await repository.setValue(SettingsKeys.windowMaximized, maximized);
    }
  }

  @override
  Future<void> onWindowMaximize() => _saveMaximized(true);

  @override
  Future<void> onWindowUnmaximize() => _saveMaximized(false);

  @override
  Future<void> onWindowMove() => _recordWindowPosition();

  Future<void> _recordWindowPosition({bool immediate = false}) async {
    if (isDesktop && !cmdArgs.noWindowChangeRecords && await _hasNormalWindowBounds()) {
      _windowPosition = await windowManager.getPosition();
      windowPositionTimer?.cancel();
      if (immediate) {
        await _saveWindowPosition();
      } else {
        windowPositionTimer = Timer(_syncDebounceDuration, _saveWindowPosition);
      }
    }
  }

  @override
  Future<void> onWindowResize() => _recordWindowSize();

  Future<void> _recordWindowSize({bool immediate = false}) async {
    if (isDesktop && !cmdArgs.noWindowChangeRecords && await _hasNormalWindowBounds()) {
      _windowSize = await windowManager.getSize();
      windowSizeTimer?.cancel();
      if (immediate) {
        await _saveWindowSize();
      } else {
        windowSizeTimer = Timer(_syncDebounceDuration, _saveWindowSize);
      }
    }
  }

  // Windows sends these after the final bounds have been applied.
  @override
  Future<void> onWindowMoved() => _recordWindowPosition(immediate: true);

  @override
  Future<void> onWindowResized() => _recordWindowSize(immediate: true);
}
