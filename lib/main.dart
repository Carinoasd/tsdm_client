import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path_provider/path_provider.dart';
import 'package:responsive_framework/responsive_framework.dart';
import 'package:system_theme/system_theme.dart';
import 'package:tsdm_client/app.dart';
import 'package:tsdm_client/cmd.dart';
import 'package:tsdm_client/constants/constants.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/color.dart';
import 'package:tsdm_client/features/admin_tools/repository/admin_repository.dart';
import 'package:tsdm_client/features/app_lock/cubit/app_lock_cubit.dart';
import 'package:tsdm_client/features/app_lock/widgets/app_lock_gate.dart';
import 'package:tsdm_client/features/audio_player/audio_player_init.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/background_sync/background_sync_controller.dart';
import 'package:tsdm_client/features/boss_key/boss_key_controller.dart';
import 'package:tsdm_client/features/diagnostics/abnormal_exit.dart';
import 'package:tsdm_client/features/local_notice/callback.dart';
import 'package:tsdm_client/features/local_notice/direct_reply_entry.dart';
import 'package:tsdm_client/features/local_notice/opt_in_notifications.dart';
import 'package:tsdm_client/features/local_notice/show.dart';
import 'package:tsdm_client/features/settings/repositories/backup_repository.dart';
import 'package:tsdm_client/features/settings/repositories/custom_font_store.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/settings/repositories/webdav_backup_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/features/update/repository/whats_new_controller.dart';
import 'package:tsdm_client/features/update/repository/windows_update_installer.dart';
import 'package:tsdm_client/features/update/widgets/forced_update_gate.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/proxy_provider/proxy_provider.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/connection/native.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/android_activity.dart';
import 'package:tsdm_client/utils/app_language.dart';
import 'package:tsdm_client/utils/close_to_tray.dart';
import 'package:tsdm_client/utils/desktop_tray_policy.dart';
import 'package:tsdm_client/utils/error_reporting.dart';
import 'package:tsdm_client/utils/platform.dart';
import 'package:tsdm_client/utils/tray_helper.dart';
import 'package:tsdm_client/utils/window_configs.dart';
import 'package:tsdm_client/utils/window_events.dart';
import 'package:window_manager/window_manager.dart';

Future<void> main(List<String> args) async => runZonedGuarded(() async => _boot(args), _ensureHandled);

Future<void> _boot(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  await initLogger();

  // Android can start the engine with no activity (the audio service made it): nothing below runs before one is
  // there, its channels are needed from the first request on.
  await waitForAndroidActivity();

  // Widget errors never reach the zone handler: the framework catches them itself and, in a release build, shows a
  // box in place of the failing subtree. Record them so a report of "a grey block flashed" carries the widget and the
  // stack (GitHub #55); the box is the error block with its diagnostics export.
  installErrorReporting(debug: kDebugMode);
  await _armAbnormalExitRecorder();

  parseCmdArgs(args);

  talker.debug('------------------- start app $appFullVersion -------------------');
  listenAndroidWindowEvents();
  // A copy of the database an import left (it holds the logins of then), before the database is opened.
  await BackupRepository.deleteLeftovers(await databaseFile);
  await initProviders();
  // Whether anything was stored before this start, read before anything else writes: tells a new install from an update.
  final whatsNew = WhatsNewController.forApp(getIt.get<StorageProvider>());
  final hadPriorData = (await getIt.get<StorageProvider>().getAllSettings()).isNotEmpty;
  // After the read above: it stores a mark of its own.
  await getIt.get<SettingsRepository>().resetFormerDefaultsOnce();
  getIt.registerSingleton(whatsNew, dispose: (c) => c.dispose());
  unawaited(
    whatsNew
        .resolve(hadPriorData: hadPriorData)
        .catchError((Object e, StackTrace st) => talker.handle(e, st, 'failed to check the update news')),
  );
  // Before the first frame, which is the lock screen when the app lock is on; the back guard goes before the router's.
  final appLock = await AppLockCubit.load();
  getIt.registerSingleton(appLock, dispose: (c) async => c.close());
  WidgetsBinding.instance.addObserver(AppLockBackGuard(appLock));
  // After the lock's: the screen of a build the forum no longer takes is under the lock screen.
  WidgetsBinding.instance.addObserver(ForcedUpdateBackGuard());
  // The admin token of the forum's admin actions is ended when the app locks, after a while in the background and
  // before the account in use changes: the password is asked again.
  AdminSessionGuard(logout: () => AdminRepository.network().logout()).start(appLock.stream.map((s) => s.locked));
  AuthenticationRepository.beforeIdentityChange = AdminRepository.logoutBeforeIdentityChange;

  final settings = getIt.get<SettingsRepository>().currentSettings;
  // App-wide, see BackgroundSyncController; registered on every platform so the settings page can look it up.
  getIt.registerSingleton(BackgroundSyncController());
  // WebDAV backup: its settings live in files of their own, the automatic backup checks while the app is open.
  final webdavBackup = WebdavBackupRepository(
    store: await WebdavBackupStore.forApp(),
    databaseFile: () => databaseFile,
  );
  getIt.registerSingleton(webdavBackup);
  WebdavAutoBackupScheduler(webdavBackup).start();

  await applyLanguageSetting(settings.locale);

  if (isWindows) {
    // A report of an in-app update that did not apply then carries what the update script did (GitHub #172).
    unawaited(WindowsUpdateInstaller().reportLastAttempt());
  }

  // Desktop only: init window manager and restore window bounds.
  if (isDesktop) {
    await windowManager.ensureInitialized();
    if (!cmdArgs.noWindowConfigs) {
      await desktopUpdateWindowTitle();
      await desktopRestoreWindowBounds(settings);
    }
  }

  // System tray: always on Windows, behind a switch (off by default) on macOS and Linux. It must never break app
  // startup: any failure is logged and swallowed ([TrayHelper.start]); on macOS and Linux the switch goes back off,
  // the app stays as it was without it.
  if (trayWanted(TrayPlatform.host, trayIconSetting: settings.desktopTrayIcon)) {
    final result = await TrayHelper.instance.start();
    if (turnsTraySwitchOff(TrayPlatform.host, result)) {
      await getIt.get<SettingsRepository>().setValue(SettingsKeys.desktopTrayIcon, false);
    }
  }
  // Windows and macOS: closing the window into the tray, only once turned on; `--no-window-configs` keeps it off.
  // The boss key (off by default) hides the window as well: kept off the same way.
  if (isDesktop && !cmdArgs.noWindowConfigs) {
    CloseToTray.instance.start();
    BossKey.instance.start();
  }

  // System color.
  // Use this color when following system color settings turned on.
  //
  // A not empty value represents currently is using system color and the color
  // value is inside it.
  final useSystemTheme = settings.accentColorFollowSystem;

  final color = switch (useSystemTheme) {
    true => await SystemTheme.accentColor.load().then((_) => SystemTheme.accentColor.accent.valueA),
    false => settings.accentColor,
  };
  final themeModeIndex = settings.themeMode;

  final autoCheckin = settings.autoCheckin;
  final autoSyncNoticeSeconds = settings.autoSyncNoticeSeconds;

  // Initialize flutter_local_notification.
  flnp = FlutterLocalNotificationsPlugin();

  if (isAndroid) {
    await flnp.initialize(
      // Drawable ic_launcher_foreground_no_transform is shrunk when building in CI.
      // The default one is compat but ok.
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_launcher_foreground'),
      ),
      onDidReceiveNotificationResponse: onLocalNotificationOpened,
      // The reply typed in a notification, handled in the plugin's own isolate (`direct_reply_entry.dart`).
      onDidReceiveBackgroundNotificationResponse: onNotificationActionInBackground,
    );
    // The first channel had default importance and Android never lets the app raise it: drop it so the
    // high-importance replacement is the only one left in the system notification settings (#13). Nothing before the
    // first frame needs it gone.
    unawaited(deleteLegacyLocalNoticeChannel());
    // A tap on the notification while the app was not running: park the payload for the home page (#14).
    await rememberNotificationLaunch();
    // The notification permission (Android 13+) is not asked here any more: awaited before `runApp`, a new install
    // showed the system dialog over a blank screen. It is asked with a card explaining it after a login, on the first
    // visit of the notice page, or when the sync is turned on in the settings (askNotificationPermission).
    // Background message service (#80): the same controller the settings page uses, so a change made there queues
    // behind the boot start (the request is queued at once, before anything else can ask). Not waited for: starting
    // the service polls the plugin every 200 ms until it runs, all of it before the first frame. Optional, so a
    // failure here is logged and never stops the boot.
    unawaited(
      getIt
          .get<BackgroundSyncController>()
          .applySettings(getIt.get<SettingsRepository>())
          .then(
            (result) => talker.info('boot background sync service: ${result.name}'),
            onError: (Object e, StackTrace st) => talker.handle(e, st, 'background sync service init failed'),
          ),
    );
  }

  // Windows notification initialization.
  //
  // `appUserModelId` and `guid` identify the app to Windows so that toasts are
  // delivered instead of being silently dropped. The `guid` MUST be a fixed
  // UUID v4 that never changes; generate one and hardcode it here.
  //
  // `iconPath` must be an absolute path to a `.ico` file. `TrayHelper.prepareAppIcon`
  // copies the bundled asset into the temp directory and returns that path, so
  // the toast and the tray icon show the same image. Without it Windows falls
  // back to a blank placeholder icon.
  //
  // Optional feature: like the tray, a failure here (asset, temp directory, toast registration) is logged and must
  // never stop the app from starting.
  if (isWindows) {
    try {
      final iconPath = await TrayHelper.prepareAppIcon();
      await flnp.initialize(
        settings: InitializationSettings(
          windows: WindowsInitializationSettings(
            // Shown as the toast header; same name as the window title.
            appName: LocaleSettings.currentLocale.translations.appName,
            appUserModelId: 'com.tsdm.client',
            guid: '4f8b5f8a-1e9c-4b8e-9d5a-7c3a2b1f8e6d',
            iconPath: iconPath,
          ),
        ),
        onDidReceiveNotificationResponse: onLocalNotificationOpened,
      );
      // Asset loading can throw FlutterError, the plugin PlatformException/StateError.
    } on Object catch (e, st) {
      talker.handle(e, st, 'windows notification init failed');
    }
  }

  // iOS, macOS, Linux: only once the user turned the notifications on in the settings (off by default, the permission
  // asked then). Otherwise the plugin is not initialized at all here, so nothing is asked and nothing posted. With them
  // on it is initialized without asking anything; iOS and macOS turn them off again when the permission was taken back
  // meanwhile.
  if (systemNotificationGate.platform.darwin) {
    await bootAppSystemNotifications();
    if (systemNotificationGate.ready) {
      // A tap on the notification while the app was not running (iOS, macOS): parked for the home page as on Android.
      await rememberNotificationLaunch();
    }
  } else if (systemNotificationGate.platform.optIn) {
    // Linux: not waited for, the probe of the notification service (up to a few seconds on a desktop without one) must
    // not hold the first frame back. No launch details there.
    unawaited(bootAppSystemNotifications());
  }

  await initAudioPlayer();
  // Register the selected font if it is an imported file before the theme is built (the others are registered when the
  // font dialog opens); a font that fails to load falls back to the default.
  try {
    if (settings.fontFamily.isNotEmpty) {
      await (await CustomFontStore.open()).load(settings.fontFamily).timeout(const Duration(seconds: 5));
    }
  } on Object catch (e, st) {
    talker.handle(e, st, 'load imported fonts failed');
  }

  // Load font family.
  final fontFamily = settings.fontFamily;

  // Check update when app startup.
  final checkUpdate = settings.enableUpdateCheckOnStartup;

  // Only record system proxy settings if required to do so.
  if (settings.useDetectedProxyWhenStartup) {
    await getIt.get<ProxyProvider>().updateProxy();
  }

  // The oldest build the forum takes is told by `status` only (`app_required`), which nothing else asks at every
  // start. After the proxy: a status that failed is not asked again for a few minutes.
  unawaited(TsdmAppApi.ensureStatus(getIt.get<NetClientProvider>()));

  runApp(
    TranslationProvider(
      child: ResponsiveBreakpoints.builder(
        breakpoints: WindowSize.values.map((e) => Breakpoint(start: e.start, end: e.end, name: e.name)).toList(),
        child: App(
          color,
          themeModeIndex,
          autoCheckin: autoCheckin,
          autoSyncNoticeSeconds: autoSyncNoticeSeconds,
          fontFamily: fontFamily,
          checkUpdate: checkUpdate,
        ),
      ),
    ),
  );
}

/// Read whether the last run ended abnormally and keep the marks of this one ([AbnormalExitRecorder]). Optional: a
/// failure is logged and the app starts without it.
Future<void> _armAbnormalExitRecorder() async {
  try {
    final support = await getApplicationSupportDirectory();
    final recorder = AbnormalExitRecorder(
      directory: Directory('${support.path}${Platform.pathSeparator}abnormal_exit'),
      appVersion: appFullVersion,
      // A debug run is ended from the IDE in the front all the time.
      trackForeground: isMobile && !kDebugMode,
    )..arm(lifecycle: WidgetsBinding.instance.lifecycleState);
    // Lives as long as the app.
    AppLifecycleListener(onStateChange: recorder.lifecycleChanged);
    if (recorder.previous case final previous?) {
      talker.info('last run ended abnormally: ${previous.kind.name}');
    }
  } on Object catch (e, st) {
    talker.handle(e, st, 'failed to arm the abnormal exit recorder');
  }
}

void _ensureHandled(Object exception, StackTrace? stackTrace) {
  talker.handle(exception, stackTrace);
  recordAbnormalError(exception);
}
