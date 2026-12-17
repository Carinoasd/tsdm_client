import 'dart:async';
import 'dart:io' if (dart.libaray.js) 'package:web/web.dart';
import 'dart:ui';

import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:rxdart/rxdart.dart';
import 'package:tsdm_client/features/sync/models/sync_settings.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/models/thread_floor_interaction_mode.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/client_marker.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider_android.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/request_sign.dart';
import 'package:tsdm_client/shared/providers/proxy_provider/proxy_provider.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/platform.dart';

typedef _SK<T> = SettingsKeys<T>;

extension _ExtractExt on List<SettingsEntity> {
  T extract<T>(SettingsKeys<T> settings) {
    assert(
      T == settings.type,
      'Settings value type and expected extract type MUST equal\n'
      'expected ${settings.type}, but got $T',
    );

    final v = firstWhereOrNull((e) => e.name == settings.name);
    if (v == null) {
      return settings.defaultValue;
    }
    final Object? value;
    if (T == int) {
      value = v.intValue;
    } else if (T == double) {
      value = v.doubleValue;
    } else if (T == String) {
      value = v.stringValue;
    } else if (T == bool) {
      value = v.boolValue;
    } else if (T == DateTime) {
      value = v.dateTimeValue;
    } else if (T == Offset) {
      value = v.offsetValue;
    } else if (T == Size) {
      value = v.sizeValue;
    } else if (T == List<String>) {
      value = v.stringListValue;
    } else if (T == List<int>) {
      value = v.intListValue;
    } else if (T == ThreadFloorInteractionMode) {
      value = ThreadFloorInteractionMode.values[v.intValue ?? 0];
    } else {
      talker.error('failed to extract settings: unsupported settings type $T');
      value = null;
    }
    return (value ?? settings.defaultValue) as T;
  }
}

/// Settings repository of this app.
///
/// **Need to call dispose** before dispose.
final class SettingsRepository with LoggerMixin {
  /// Constructor.
  SettingsRepository(this._storage);

  final StorageProvider _storage;

  /// Controller of [SettingsMap] stream.
  final _controller = BehaviorSubject<SettingsMap>();

  /// Stream of [SettingsMap].
  ///
  /// Current settings stream.
  Stream<SettingsMap> get settings async* {
    yield* _controller.asBroadcastStream();
  }

  /// Get current [SettingsMap].
  SettingsMap get currentSettings => _state;

  /// Current settings.
  late SettingsMap _state;

  /// Stored name of the mark that [resetFormerDefaultsOnce] ran on this device.
  static const formerDefaultsResetKey = 'settings.formerDefaultsReset';

  /// Once on a device: settings stored at a group of former defaults ([syncedSettingsFormerDefaults], the post
  /// typography of 1.62.0) are deleted, so they read as today's defaults.
  ///
  /// Such values were seldom chosen: a version before 1.62.0 stored the 1.62.0 defaults another device synced (it
  /// applied whatever differed from its own), and 1.62.0 stored them when the layout dialog was confirmed unchanged.
  /// Kept they would stay for good, and go to the other devices with each sync. Values set after it are left alone.
  ///
  /// Called by the app once the settings are loaded ([init]) and it read whether anything was stored before this start
  /// (the mark is stored here: a new install would look like an update).
  Future<void> resetFormerDefaultsOnce() async {
    try {
      if (await _storage.getBool(formerDefaultsResetKey) ?? false) {
        return;
      }
      final values = syncedSettingsValues(_state);
      var reset = false;
      for (final group in syncedSettingsFormerDefaults) {
        if (group.entries.every((e) => values[e.key] == e.value)) {
          for (final name in group.keys) {
            await _storage.deleteKey(name);
          }
          reset = true;
          info('settings at the former defaults ${group.keys.join(', ')} reset to the defaults');
        }
      }
      if (reset) {
        // Read again: what was deleted reads as its default.
        _state = await _initMap();
        _controller.add(_state);
      }
      await _storage.saveBool(formerDefaultsResetKey, value: true);
    } on Object catch (e, st) {
      error('failed to reset the former defaults: $e');
      handleRaw(e, st);
    }
  }

  /// Init initial settings.
  Future<void> init() async {
    _state = await _initMap();
    _controller.add(_state);
    if (!_state.offlineThreads) {
      // Offline thread copies only exist while their setting is on: drop what an imported backup, an older run or any
      // other path left behind while it is off.
      try {
        final dropped = await _storage.clearOfflineThreadsIfAny();
        if (dropped > 0) {
          info('offline threads are off: dropped $dropped saved pages');
        }
      } on Object catch (e, st) {
        error('failed to drop the offline thread pages: $e');
        handleRaw(e, st);
      }
    }
  }

  /// Load settings from storage.
  ///
  /// Some settings use default value directly.
  Future<SettingsMap> _initMap() async {
    final s = await _storage.getAllSettings();

    return SettingsMap(
      netClientAccept: s.extract(_SK.netClientAccept),
      netClientAcceptEncoding: s.extract(_SK.netClientAcceptEncoding),
      netClientAcceptLanguage: s.extract(_SK.netClientAcceptLanguage),
      netClientUserAgent: s.extract(_SK.netClientUserAgent),
      windowRememberSize: s.extract(_SK.windowRememberSize),
      windowSize: s.extract(_SK.windowSize),
      windowMaximized: s.extract(_SK.windowMaximized),
      windowRememberPosition: s.extract(_SK.windowRememberPosition),
      windowPosition: s.extract(_SK.windowPosition),
      windowInCenter: s.extract(_SK.windowInCenter),
      desktopTrayIcon: s.extract(_SK.desktopTrayIcon),
      closeToTray: s.extract(_SK.closeToTray),
      bossKey: s.extract(_SK.bossKey),
      bossKeyCombo: s.extract(_SK.bossKeyCombo),
      loginUsername: s.extract(_SK.loginUsername),
      loginUid: s.extract(_SK.loginUid),
      loginEmail: s.extract(_SK.loginEmail),
      themeMode: s.extract(_SK.themeMode),
      locale: s.extract(_SK.locale),
      checkinFeeling: s.extract(_SK.checkinFeeling),
      checkinMessage: s.extract(_SK.checkinMessage),
      showShortcutInForumCard: s.extract(_SK.showShortcutInForumCard),
      accentColor: s.extract(_SK.accentColor),
      accentColorFollowSystem: s.extract(_SK.accentColorFollowSystem),
      showUnreadInfoHint: s.extract(_SK.showUnreadInfoHint),
      threadReverseOrder: s.extract(_SK.threadReverseOrder),
      threadCardInfoRowAlignCenter: s.extract(_SK.threadCardInfoRowAlignCenter),
      threadCardShowLastReplyAuthor: s.extract(_SK.threadCardShowLastReplyAuthor),
      threadCardHighlightRecentThread: s.extract(_SK.threadCardHighlightRecentThread),
      threadCardHighlightAuthorName: s.extract(_SK.threadCardHighlightAuthorName),
      threadCardHighlightInfoRow: s.extract(_SK.threadCardHighlightInfoRow),
      threadCardShowExcerpt: s.extract(_SK.threadCardShowExcerpt),
      threadCardThumbnailMode: s.extract(_SK.threadCardThumbnailMode),
      chineseDisplayMode: s.extract(_SK.chineseDisplayMode),
      threadCardExternalThumbnails: s.extract(_SK.threadCardExternalThumbnails),
      threadCardMarkVisited: s.extract(_SK.threadCardMarkVisited),
      homeLayout: s.extract(_SK.homeLayout),
      netClientUseProxy: s.extract(_SK.netClientUseProxy),
      netClientProxy: s.extract(_SK.netClientProxy),
      autoCheckin: s.extract(_SK.autoCheckin),
      autoDailyRedPacket: s.extract(_SK.autoDailyRedPacket),
      showUnreadNoticeBadge: s.extract(_SK.showUnreadNoticeBadge),
      showUnreadPersonalMessageBadge: s.extract(_SK.showUnreadPersonalMessageBadge),
      showUnreadBroadcastMessageBadge: s.extract(_SK.showUnreadBroadcastMessageBadge),
      autoSyncNoticeSeconds: s.extract(_SK.autoSyncNoticeSeconds),
      enableBackgroundMessageService: s.extract(_SK.enableBackgroundMessageService),
      backgroundSyncAllAccounts: s.extract(_SK.backgroundSyncAllAccounts),
      notificationHideContent: s.extract(_SK.notificationHideContent),
      notificationDirectReply: s.extract(_SK.notificationDirectReply),
      systemNotificationsOptIn: s.extract(_SK.systemNotificationsOptIn),
      readingTimeStats: s.extract(_SK.readingTimeStats),
      notifyReply: s.extract(_SK.notifyReply),
      notifyMention: s.extract(_SK.notifyMention),
      notifyRate: s.extract(_SK.notifyRate),
      notifyPersonalMessage: s.extract(_SK.notifyPersonalMessage),
      notifySystem: s.extract(_SK.notifySystem),
      notifyFollowedThread: s.extract(_SK.notifyFollowedThread),
      followedThreadCheckMinutes: s.extract(_SK.followedThreadCheckMinutes),
      notifyForumNewThread: s.extract(_SK.notifyForumNewThread),
      notifyKeywordAlert: s.extract(_SK.notifyKeywordAlert),
      forumWatchCheckMinutes: s.extract(_SK.forumWatchCheckMinutes),
      notifyQuietHours: s.extract(_SK.notifyQuietHours),
      notifyQuietStart: s.extract(_SK.notifyQuietStart),
      notifyQuietEnd: s.extract(_SK.notifyQuietEnd),
      enableDebugOperations: s.extract(_SK.enableDebugOperations),
      fontFamily: s.extract(_SK.fontFamily),
      enableEditorBBCodeParser: s.extract(_SK.enableEditorBBCodeParser),
      enableUpdateCheckOnStartup: s.extract(_SK.enableUpdateCheckOnStartup),
      updateChannel: s.extract(_SK.updateChannel),
      editorRecentUsedCustomColors: s.extract(_SK.editorRecentUsedCustomColors),
      useDetectedProxyWhenStartup: s.extract(_SK.useDetectedProxyWhenStartup),
      enableAutoClearImageCache: s.extract(_SK.enableAutoClearImageCache),
      autoClearImageCacheDuration: s.extract(_SK.autoClearImageCacheDuration),
      collapseAppBarWhenScroll: s.extract(_SK.collapseAppBarWhenScroll),
      threadFloorInteractionMode: s.extract(_SK.threadFloorInteractionMode),
      threadOpenPosition: s.extract(_SK.threadOpenPosition),
      threadSwipePaging: s.extract(_SK.threadSwipePaging),
      immersiveForums: s.extract(_SK.immersiveForums),
      immersiveAllForums: s.extract(_SK.immersiveAllForums),
      collapsePinnedThreads: s.extract(_SK.collapsePinnedThreads),
      pinnedThreadsFold: s.extract(_SK.pinnedThreadsFold),
      twoPaneLayout: s.extract(_SK.twoPaneLayout),
      twoPaneListWidth: s.extract(_SK.twoPaneListWidth),
      postMediaPreview: s.extract(_SK.postMediaPreview),
      inAppBrowserForForum: s.extract(_SK.inAppBrowserForForum),
      inAppBrowserForAll: s.extract(_SK.inAppBrowserForAll),
      clipboardLinkPrompt: s.extract(_SK.clipboardLinkPrompt),
      crossDeviceSync: s.extract(_SK.crossDeviceSync),
      crossDeviceSyncRateTemplates: s.extract(_SK.crossDeviceSyncRateTemplates),
      crossDeviceSyncSettings: s.extract(_SK.crossDeviceSyncSettings),
      crossDeviceSyncDrafts: s.extract(_SK.crossDeviceSyncDrafts),
      crossDeviceSyncBookmarks: s.extract(_SK.crossDeviceSyncBookmarks),
      crossDeviceSyncPinnedForums: s.extract(_SK.crossDeviceSyncPinnedForums),
      crossDeviceSyncForumWatch: s.extract(_SK.crossDeviceSyncForumWatch),
      crossDeviceSyncReplyTemplates: s.extract(_SK.crossDeviceSyncReplyTemplates),
      crossDeviceSyncReadLater: s.extract(_SK.crossDeviceSyncReadLater),
      crossDeviceSyncFollowedThreads: s.extract(_SK.crossDeviceSyncFollowedThreads),
      crossDeviceSyncCustomImages: s.extract(_SK.crossDeviceSyncCustomImages),
      themeModeScheduled: s.extract(_SK.themeModeScheduled),
      darkPureBlack: s.extract(_SK.darkPureBlack),
      darkScheduleStart: s.extract(_SK.darkScheduleStart),
      darkScheduleEnd: s.extract(_SK.darkScheduleEnd),
      textScaleFactor: s.extract(_SK.textScaleFactor),
      threadContentScale: s.extract(_SK.threadContentScale),
      threadContentLineHeight: s.extract(_SK.threadContentLineHeight),
      threadContentParagraphSpacing: s.extract(_SK.threadContentParagraphSpacing),
      threadContentSplitLongParagraphs: s.extract(_SK.threadContentSplitLongParagraphs),
      threadLinkCard: s.extract(_SK.threadLinkCard),
      threadContentMaxWidth: s.extract(_SK.threadContentMaxWidth),
      highRefreshRate: s.extract(_SK.highRefreshRate),
      appIcon: s.extract(_SK.appIcon),
      offlineThreads: s.extract(_SK.offlineThreads),
      offlineThreadsLimit: s.extract(_SK.offlineThreadsLimit),
      enableAppPostRenderer: s.extract(_SK.enableAppPostRenderer),
      homepagePinnedGroup: s.extract(_SK.homepagePinnedGroup),
      notificationPermissionPrompted: s.extract(_SK.notificationPermissionPrompted),
      postImageAutoLoad: s.extract(_SK.postImageAutoLoad),
      dataSaverMode: s.extract(_SK.dataSaverMode),
      editorQuickPhrases: s.extract(_SK.editorQuickPhrases),
      editImageBeforeUpload: s.extract(_SK.editImageBeforeUpload),
      uploadImageMaxSide: s.extract(_SK.uploadImageMaxSide),
      uploadImageQuality: s.extract(_SK.uploadImageQuality),
      removeImageLocation: s.extract(_SK.removeImageLocation),
      frequentForums: s.extract(_SK.frequentForums),
      attachmentDownloadDirectory: s.extract(_SK.attachmentDownloadDirectory),
    );
  }

  /// Dispose settings repository instance.
  Future<void> dispose() async {
    await _controller.close();
  }

  /// Get settings [key] with value in type [T}.
  Future<T> getValue<T>(SettingsKeys<T> key) async {
    assert(
      T == key.type,
      'Settings value type and expected extract type MUST equal\n'
      'expected ${key.type}, but got $T',
    );

    final name = key.name;
    final Object? v;
    if (T == int) {
      v = await _storage.getInt(name);
    } else if (T == double) {
      v = await _storage.getDouble(name);
    } else if (T == String) {
      v = await _storage.getString(name);
    } else if (T == bool) {
      v = await _storage.getBool(name);
    } else if (T == DateTime) {
      v = await _storage.getDateTime(name);
    } else if (T == Offset) {
      v = await _storage.getOffset(name);
    } else if (T == Size) {
      v = await _storage.getSize(name);
    } else if (T == List<String>) {
      v = await _storage.getStringList(name);
    } else if (T == List<int>) {
      v = await _storage.getIntList(name);
    } else if (T == ThreadFloorInteractionMode) {
      v = ThreadFloorInteractionMode.values[await _storage.getInt(name) ?? 0];
    } else {
      error('failed to getValue for key $key: unsupported type $T');
      v = null;
    }

    return (v ?? key.defaultValue) as T;
  }

  /// Delete the settings record in database.
  Future<void> deleteValue<T>(SettingsKeys<T> key) async {
    await _storage.deleteKey(key.name);
    // `copyWith` keeps a field when given null: the key reads as its default from now on, like after a restart.
    _state = _state.copyWithKey(key, key.defaultValue);
    _controller.add(_state);
  }

  /// Save several values of the type `T` (each a key and its value) and publish the new settings once (see
  /// [setValue]).
  Future<void> setValues<T>(List<(SettingsKeys<T>, T)> values) async {
    for (final (key, value) in values) {
      await _save<T>(key, value);
    }
    _controller.add(_state);
  }

  /// Save several values of different types (each a key and its value: a bool, an int, a double, a string or a
  /// [ThreadFloorInteractionMode]) and publish the new settings once (the cross-device sync applying the settings of
  /// another device).
  Future<void> setMixedValues(List<(SettingsKeys<Object>, Object)> values) async {
    for (final (key, value) in values) {
      switch (value) {
        case final bool v:
          await _save<bool>(key as SettingsKeys<bool>, v);
        case final int v:
          await _save<int>(key as SettingsKeys<int>, v);
        case final double v:
          await _save<double>(key as SettingsKeys<double>, v);
        case final String v:
          await _save<String>(key as SettingsKeys<String>, v);
        case final ThreadFloorInteractionMode v:
          await _save<ThreadFloorInteractionMode>(key as SettingsKeys<ThreadFloorInteractionMode>, v);
        default:
          error('failed to save settings for key $key: unsupported value $value');
      }
    }
    _controller.add(_state);
  }

  /// Save settings [key] with value [value].
  Future<void> setValue<T>(SettingsKeys<T> key, T value) async {
    await _save<T>(key, value);
    _controller.add(_state);
  }

  /// Save [value] of [key] and keep it in the settings, without publishing them.
  Future<void> _save<T>(SettingsKeys<T> key, T value) async {
    assert(
      T == key.type,
      'Settings value type and expected extract type MUST equal\n'
      'expected ${key.type}, but got $T',
    );

    final name = key.name;
    if (T == int) {
      await _storage.saveInt(name, value as int);
    } else if (T == double) {
      await _storage.saveDouble(name, value as double);
    } else if (T == String) {
      await _storage.saveString(name, value as String);
    } else if (T == bool) {
      await _storage.saveBool(name, value: value as bool);
    } else if (T == DateTime) {
      await _storage.saveDateTime(name, value as DateTime);
    } else if (T == Offset) {
      await _storage.saveOffset(name, value as Offset);
    } else if (T == Size) {
      await _storage.saveSize(name, value as Size);
    } else if (T == List<String>) {
      await _storage.saveStringList(name, value as List<String>);
    } else if (T == List<int>) {
      await _storage.saveIntList(name, value as List<int>);
    } else if (T == ThreadFloorInteractionMode) {
      await _storage.saveInt(name, (value as ThreadFloorInteractionMode).index);
    } else {
      error(
        'failed to save settings for key $key:'
        ' unsupported type in storage: $T',
      );
    }

    _state = _state.copyWithKey(key, value);
  }

  /// Build a default [Dio] instance from current settings.
  /// Build the default dio client.
  ///
  /// [nativeHttp] selects the Kotlin http client on Android. It lives in the activity's method channel, so an isolate
  /// without an activity (the background message service) passes false and gets the dart:io client instead.
  Dio buildDefaultDio({bool? nativeHttp}) {
    final HttpClientAdapter httpClientAdapter;

    if (nativeHttp ?? isAndroid) {
      httpClientAdapter = KotlinHttpClientAdapter(KotlinHttpClient());
    } else {
      httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () {
          // Don't trust any certificate just because their root cert is
          // trusted.
          final settings = getIt.get<SettingsRepository>().currentSettings;
          final useProxy = settings.netClientUseProxy;

          final client = HttpClient();

          if (useProxy) {
            final useDetected = settings.useDetectedProxyWhenStartup;
            final proxy = switch (useDetected) {
              true => getIt.get<ProxyProvider>().proxy,
              false => settings.netClientProxy,
            };

            if (proxy.isNotEmpty && (!useDetected || getIt.get<ProxyProvider>().proxyEnabled)) {
              client.findProxy = (_) => 'PROXY $proxy';
            }
          }
          return client;
        },
      );
    }

    final dio = Dio();
    return dio
      // Every client the app builds signs its requests to the forum as they leave, when this build has the key, see
      // [RequestSignTransport].
      ..httpClientAdapter = RequestSignTransport(httpClientAdapter)
      // And marks them, see [ClientMarkerInterceptor].
      ..interceptors.add(const ClientMarkerInterceptor())
      // A signature refused for the device's clock is sent again once, see [RequestSignInterceptor].
      ..interceptors.add(RequestSignInterceptor(dio))
      ..options = BaseOptions(
        // The dart:io client has no limit of its own: a request the system holds (the device asleep, the network
        // gone) hung for hours in the background message service, and every later sync waited behind it
        // (GitHub #173). The Kotlin client waits 10 s for a page (30 s for the plugins' pages and the images) and, as
        // here, 60 s for the answer to a write, which is sent once; these are wider for the forum's slower pages.
        connectTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(seconds: 60),
        headers: <String, String>{
          HttpHeaders.acceptHeader: _state.netClientAccept,
          HttpHeaders.acceptEncodingHeader: _state.netClientAcceptEncoding,
          HttpHeaders.acceptLanguageHeader: _state.netClientAcceptLanguage,
          HttpHeaders.userAgentHeader: _state.netClientUserAgent,
          // HttpHeaders.hostHeader: baseUrl,
          // HttpHeaders.pragmaHeader: 'no-cache',
        },
      );
  }
}
