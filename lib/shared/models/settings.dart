part of 'models.dart';

/// Keys for all settings.
// ignore_for_file: public_member_api_docs
enum SettingsKeys<T> implements Comparable<SettingsKeys<T>> {
  /// Net client config: Accept.
  netClientAccept<String>(
    name: 'netClientAccept',
    type: String,
    defaultValue:
        'text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7',
  ),

  /// Net client config: Accept-Encoding.
  ///
  /// FormatException happens in some page, current found in 301 request in
  /// redirect
  /// url in notice page.
  /// After debugging like this:
  /// https://github.com/flutter/flutter/issues/32558#issuecomment-886022246
  /// Remove "gzip" encoding in "Accept-Encoding" can fix this.
  ///
  /// See dio interceptor `_GzipEncodingChecker` for more details.
  netClientAcceptEncoding<String>(name: 'netClientAcceptEncoding', type: String, defaultValue: 'gzip, deflate, br'),

  /// Net client config: Accept-Language.
  netClientAcceptLanguage<String>(
    name: 'dioAcceptLanguage',
    type: String,
    defaultValue: 'zh-CN,zh;q=0.9,en;q=0.8,en-GB;q=0.7,en-US;q=0.6,zh-TW;q=0.5',
  ),

  /// Net client config: User-Agent.
  netClientUserAgent<String>(
    name: 'dioUserAgent',
    type: String,
    defaultValue: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:136.0) Gecko/20100101 Firefox/136.0',
  ),

  /// Remember window size after window size changed on desktop platforms.
  ///
  /// Disable this config will never update [windowSize].
  windowRememberSize<bool>(name: 'windowRememberSize', type: bool, defaultValue: true),

  /// Restore maximization when remembering the desktop window size.
  windowMaximized<bool>(name: 'windowMaximized', type: bool, defaultValue: false),

  /// Window size config on desktop platforms.
  windowSize<Size>(name: 'windowSize', type: Size, defaultValue: Size(800, 600)),

  /// Remember window position after window position changed on desktop
  /// platforms.
  ///
  /// Disable this config will never update [windowPosition].
  windowRememberPosition<bool>(name: 'windowRememberPosition', type: bool, defaultValue: true),

  /// Window position config on desktop platforms.
  windowPosition<Offset>(name: 'windowPosition', type: Offset, defaultValue: Offset.zero),

  /// Window whether in the center of screen config on desktop platforms.
  ///
  /// Enable this config will disable [windowPosition] and
  /// [windowRememberPosition].
  windowInCenter<bool>(name: 'windowInCenter', type: bool, defaultValue: false),

  /// macOS and Linux: show the tray (menu bar) icon, as Windows always does. Off by default; Linux turns it back off
  /// when the desktop has no tray (`desktop_tray_policy.dart`). Tied to the device: not synced.
  desktopTrayIcon<bool>(name: 'desktopTrayIcon', type: bool, defaultValue: false),

  /// Windows and macOS: closing the window hides it and the app stays in the tray, still syncing notices. Off by
  /// default (closing the window quits, as it always did); only applied while the tray icon is up. Not synced.
  closeToTray<bool>(name: 'closeToTray', type: bool, defaultValue: false),

  /// Windows, macOS and Linux: a system-wide shortcut ([bossKeyCombo]) hides the window and brings it back (`BossKey`).
  /// Off by default; turned back off when the shortcut can not be bound. Tied to the device: not synced.
  bossKey<bool>(name: 'bossKey', type: bool, defaultValue: false),

  /// The combination of [bossKey] as `encodeBossKey` writes it (`ctrl+alt+h`). Tied to the device: not synced.
  bossKeyCombo<String>(name: 'bossKeyCombo', type: String, defaultValue: 'ctrl+alt+h'),

  /// Login user username.
  loginUsername<String>(name: 'loginUsername', type: String, defaultValue: ''),

  /// Login user uid.
  loginUid<int>(name: 'loginUid', type: int, defaultValue: 0),

  /// Login user email address.
  loginEmail<String>(name: 'loginEmail', type: String, defaultValue: ''),

  /// Default app theme mode.
  ///
  /// 0: [ThemeMode.system]
  /// 1: [ThemeMode.light]
  /// 2: [ThemeMode.dark]
  ///
  /// Set aside while [themeModeScheduled]; kept in 0 to 2 so a backup of this version still opens in an older one.
  themeMode<int>(name: 'ThemeMode', type: int, defaultValue: 0),

  /// The clock decides the theme: dark from [darkScheduleStart] to [darkScheduleEnd], light outside.
  themeModeScheduled<bool>(name: 'themeModeScheduled', type: bool, defaultValue: false),

  /// The dark theme has a pure black page (GitHub #459): an OLED screen lights no pixel for it. Of this device's
  /// screen, so not synced.
  darkPureBlack<bool>(name: 'darkPureBlack', type: bool, defaultValue: false),

  /// Start of the dark hours, minutes after midnight (22:00).
  darkScheduleStart<int>(name: 'darkScheduleStart', type: int, defaultValue: 1320),

  /// End of the dark hours, minutes after midnight (07:00). Before the start it runs over midnight.
  darkScheduleEnd<int>(name: 'darkScheduleEnd', type: int, defaultValue: 420),

  /// Locale
  ///
  /// Empty means follow system locale.
  locale<String>(name: 'locale', type: String, defaultValue: ''),

  /// Default feeling when check in
  checkinFeeling<String>(name: 'checkInFeeling', type: String, defaultValue: 'kx'),

  /// Default check in message when check in
  checkinMessage<String>(name: 'checkInMessage', type: String, defaultValue: '每日签到'),

  /// Show shortcut widget that to redirect to latest thread or subreddit in
  /// forum card.
  showShortcutInForumCard<bool>(name: 'showShortcutInForumCard', type: bool, defaultValue: false),

  /// Default accent color.
  ///
  /// Less than zero represents default color.
  accentColor<int>(
    name: 'accentColor',
    type: int,
    defaultValue: 4280391411, // PrimaryColors.blue
  ),

  /// Using system color (usually wallpaper color) as app accent color.
  accentColorFollowSystem<bool>(name: 'accentColorFollowSystem', type: bool, defaultValue: false),

  /// Show badge or unread notice count on notice button.
  showUnreadInfoHint<bool>(name: 'showUnreadInfoHint', type: bool, defaultValue: true),

  /// View latest posts in thread first, in other words, posts are sorted in
  /// desc order.
  threadReverseOrder<bool>(name: 'threadReverseOrder', type: bool, defaultValue: false),

  /// Center align the info row in thread card.
  threadCardInfoRowAlignCenter<bool>(name: 'threadCardInfoRowAlignCenter', type: bool, defaultValue: false),

  /// Show last replied author's username in info row in `ThreadCard`.
  threadCardShowLastReplyAuthor<bool>(name: 'threadCardShowLastReplyAuthor', type: bool, defaultValue: true),

  /// Highlight recent thread (published in recent 24 hours).
  threadCardHighlightRecentThread<bool>(name: 'threadCardHighlightRecentThread', type: bool, defaultValue: true),

  /// Highlight author's username in thread card.
  threadCardHighlightAuthorName<bool>(name: 'threadCardHighlightAuthorName', type: bool, defaultValue: true),
  threadCardHighlightInfoRow<bool>(name: 'threadCardHighlightInfoRow', type: bool, defaultValue: true),

  /// Show the excerpt of the first floor under the title of a thread in the lists (the forum's app API, plugin 3.1.0).
  threadCardShowExcerpt<bool>(name: 'threadCardShowExcerpt', type: bool, defaultValue: true),

  /// When the thread lists show a thumbnail of the first floor's images (the forum's app API, plugin 3.1.0): the
  /// index of a [ThreadThumbnailMode], 0 always, 1 on Wi-Fi only (the default), 2 never.
  threadCardThumbnailMode<int>(name: 'threadCardThumbnailMode', type: int, defaultValue: 1),

  /// Let the thumbnails of the thread lists load the images of other sites (`[img]` of the first floor), not only the
  /// forum's attachments. Off by default: the site of such an image learns of everyone who scrolls past the thread,
  /// while the web page only loads it once the thread is opened.
  threadCardExternalThumbnails<bool>(name: 'threadCardExternalThumbnails', type: bool, defaultValue: false),

  /// Mark the threads the current account read in the thread lists: their titles dimmed, the replies posted since
  /// ("+N" after the reply count, the title no longer dimmed).
  threadCardMarkVisited<bool>(name: 'threadCardMarkVisited', type: bool, defaultValue: true),

  /// Order and visibility of the homepage blocks, see `HomeBlockLayout`. Empty is the default arrangement.
  homeLayout<String>(name: 'homeLayout', type: String, defaultValue: ''),

  /// Use network proxy config below or not.
  netClientUseProxy<bool>(name: 'netClientUseProxy', type: bool, defaultValue: false),

  /// Network proxy.
  ///
  /// Manually set, in format: $domain:$port where $domain is usually localhost.
  netClientProxy<String>(name: 'netClientProxy', type: String, defaultValue: ''),

  /// Enable auto checkin for all users when app startup.
  autoCheckin<bool>(name: 'autoCheckin', type: bool, defaultValue: true),

  /// Claim the current account's daily red packet when loading the homepage, independently of auto check-in.
  autoDailyRedPacket<bool>(name: 'autoDailyRedPacket', type: bool, defaultValue: false),

  /// Show unread badge on notice card.
  ///
  /// Disabled by default because the read/unread flag is offline.
  showUnreadNoticeBadge<bool>(name: 'showUnreadNoticeBadge', type: bool, defaultValue: true),

  /// Show unread badge on personal message card.
  ///
  /// Enabled by default because the read/unread flag is provided by server.
  showUnreadPersonalMessageBadge<bool>(name: 'showUnreadPersonalMessageBadge', type: bool, defaultValue: true),

  /// Show unread badge on broadcast message card.
  ///
  /// Disabled by default because the read/unread flag is offline.
  showUnreadBroadcastMessageBadge<bool>(name: 'showUnreadBroadcastMessageBadge', type: bool, defaultValue: true),

  /// Duration of automatically fetch notice from server, in seconds.
  ///
  /// Default is 600 seconds.
  autoSyncNoticeSeconds<int>(name: 'autoSyncNoticeSeconds', type: int, defaultValue: 600),

  /// Keep an Android foreground service running that checks for new notifications at the auto sync interval while
  /// the app is in the background or was cleared (#80).
  enableBackgroundMessageService<bool>(name: 'enableBackgroundMessageService', type: bool, defaultValue: false),

  /// Let the auto sync poll every account saved on this device, not only the current one: the in-app auto sync on
  /// Android and Windows (also in the tray) and the Android background message service. Each account with its own
  /// cookie and poll, its notifications naming the account. Off: the current account only, as before.
  backgroundSyncAllAccounts<bool>(name: 'backgroundSyncAllAccounts', type: bool, defaultValue: false),

  /// Keep the content out of the system notifications of the auto sync: only the counts, as before the notification
  /// center showed who did what, and no expanded list of items.
  notificationHideContent<bool>(name: 'notificationHideContent', type: bool, defaultValue: false),

  /// Android: the notifications of a reply, a quote, a mention or a private message offer a reply typed in the
  /// notification itself, sent in the background as the account of the notification (`direct_reply.dart`).
  notificationDirectReply<bool>(name: 'notificationDirectReply', type: bool, defaultValue: true),

  /// iOS, macOS and Linux: post the system notifications of the auto sync, as Android and Windows always do. Off by
  /// default: the plugin is not even initialized (no permission asked) until the user turns it on, which asks the
  /// permission then (`opt_in_notifications.dart`). Ignored on Android and Windows. Tied to the device and its
  /// permission, so never synced across devices.
  systemNotificationsOptIn<bool>(name: 'systemNotificationsOptIn', type: bool, defaultValue: false),

  /// Count the time spent reading threads (the reading statistics of the "me" page), kept on this device only.
  readingTimeStats<bool>(name: 'readingTimeStats', type: bool, defaultValue: true),

  /// Announce replies (and quotes) of the auto sync in system notifications.
  notifyReply<bool>(name: 'notifyReply', type: bool, defaultValue: true),

  /// Announce @ mentions of the auto sync in system notifications.
  notifyMention<bool>(name: 'notifyMention', type: bool, defaultValue: true),

  /// Announce ratings and comments of the auto sync in system notifications.
  notifyRate<bool>(name: 'notifyRate', type: bool, defaultValue: true),

  /// Announce private messages of the auto sync in system notifications.
  notifyPersonalMessage<bool>(name: 'notifyPersonalMessage', type: bool, defaultValue: true),

  /// Announce system notices, broadcast messages and every other notice kind of the auto sync in system notifications.
  notifySystem<bool>(name: 'notifySystem', type: bool, defaultValue: true),

  /// Announce new replies of the threads the account follows (`FollowedThread`) in system notifications.
  notifyFollowedThread<bool>(name: 'notifyFollowedThread', type: bool, defaultValue: true),

  /// Minutes between two checks of the followed threads for new replies: 15, 30 or 60.
  followedThreadCheckMinutes<int>(name: 'followedThreadCheckMinutes', type: int, defaultValue: 30),

  /// Announce new threads of the forums the account watches (`ForumWatchConfig`) in system notifications.
  notifyForumNewThread<bool>(name: 'notifyForumNewThread', type: bool, defaultValue: true),

  /// Announce new threads holding one of the account's alert keywords (`ForumWatchConfig`) in system notifications.
  notifyKeywordAlert<bool>(name: 'notifyKeywordAlert', type: bool, defaultValue: true),

  /// Minutes between two checks of the watched forums and the alert keywords: 15, 30 or 60.
  forumWatchCheckMinutes<int>(name: 'forumWatchCheckMinutes', type: int, defaultValue: 30),

  /// Do not post system notifications between [notifyQuietStart] and [notifyQuietEnd]; what arrives meanwhile is not announced afterwards.
  notifyQuietHours<bool>(name: 'notifyQuietHours', type: bool, defaultValue: false),

  /// Start of the quiet hours, minutes after midnight (default 23:00).
  notifyQuietStart<int>(name: 'notifyQuietStart', type: int, defaultValue: 1380),

  /// End of the quiet hours, minutes after midnight (default 08:00); may be before the start (past midnight).
  notifyQuietEnd<int>(name: 'notifyQuietEnd', type: int, defaultValue: 480),

  /// Enable operations for debugging.
  enableDebugOperations<bool>(name: 'enableDebugOperations', type: bool, defaultValue: false),

  /// APP font family.
  fontFamily<String>(name: 'fontFamily', type: String, defaultValue: ''),

  /// Enable experimental BBCode parser for editor.
  ///
  /// The editor will try to parse raw bbcode text into quill delta and provide WYSIWYG experience, it is not considered
  /// to be stable but... give it a chance.
  enableEditorBBCodeParser<bool>(name: 'enableEditorBBCodeParser', type: bool, defaultValue: true),

  /// Enable the update check when app startup.
  enableUpdateCheckOnStartup<bool>(name: 'enableUpdateCheckOnStartup', type: bool, defaultValue: true),

  /// Where updates are looked for and downloaded from: the index of an `UpdateChannel` (0: both, the default).
  updateChannel<int>(name: 'updateChannel', type: int, defaultValue: 0),

  /// Recent used custom colors in editor.
  ///
  /// The length of the list is determined to .
  editorRecentUsedCustomColors<List<int>>(name: 'editorRecentUsedCustomColors', type: List<int>, defaultValue: []),

  /// Detect system proxy settings when app startup and use the detected value.
  useDetectedProxyWhenStartup<bool>(name: 'useDetectedProxyWhenStartup', type: bool, defaultValue: false),

  /// Auto clear the image cache: the images not shown for [autoClearImageCacheDuration] and the least recently shown
  /// ones beyond the size of the cache (`ImageCacheLimits`), the pictures of the offline thread pages kept.
  ///
  /// On by default: the clean up runs in the background long after the first frame and never holds the homepage
  /// (`InitCubit.scheduleImageCacheTrim`). A value saved before (on or off) stays what it was.
  enableAutoClearImageCache<bool>(name: 'enableAutoClearImageCache', type: bool, defaultValue: true),

  /// Duration of an image cache considered as outdated for auto clear, in seconds.
  ///
  /// Images that have a long duration till last used time will be considered as outdated.
  ///
  /// Default is 7 days = 60 * 60 * 24 * 7.
  autoClearImageCacheDuration<int>(name: 'autoClearImageCacheDuration', type: int, defaultValue: 60 * 60 * 24 * 7),

  /// Hide the app bar and the breadcrumbs of the thread page while scrolling down the floors, show them again when
  /// scrolling up: more room for the floors.
  collapseAppBarWhenScroll<bool>(name: 'collapseAppBarWhenScroll', type: bool, defaultValue: true),

  /// Where a thread read past its first screen opens from a list: its start, its start with a "continue" banner (the
  /// default), or where the reading stopped. The index of a `ThreadOpenPosition`.
  threadOpenPosition<int>(name: 'threadOpenPosition', type: int, defaultValue: 1),

  /// Swipe the floors of the thread page sideways to go to the next page (to the left) or the page before (to the
  /// right).
  threadSwipePaging<bool>(name: 'threadSwipePaging', type: bool, defaultValue: false),

  /// Forums whose threads open in immersive reading (the app bar and the reply bar hidden until a tap): the ids
  /// separated by commas, a `+` after an id taking the subforums along (`12,34+`). Kept as text so the cross-device sync
  /// carries it. See `ImmersiveForums`.
  immersiveForums<String>(name: 'immersiveForums', type: String, defaultValue: ''),

  /// Every thread opens in immersive reading, whatever [immersiveForums] holds.
  immersiveAllForums<bool>(name: 'immersiveAllForums', type: bool, defaultValue: false),

  /// The pinned threads of a forum's first page are folded to one row above its thread list, expanded and collapsed
  /// by a tap (each forum remembers it on the device, [pinnedThreadsFold]). Off: they only show in the pinned tab.
  collapsePinnedThreads<bool>(name: 'collapsePinnedThreads', type: bool, defaultValue: false),

  /// The pinned threads section of each forum ([collapsePinnedThreads]): left expanded or not, and the pinned threads
  /// seen last (a JSON object keyed by fid, the forums saved last), see `decodePinnedFolds`. Tied to the device, not
  /// synced.
  pinnedThreadsFold<String>(name: 'pinnedThreadsFold', type: String, defaultValue: ''),

  /// On windows at least 840dp wide (Material's expanded class), a list page keeps its threads on the left and opens
  /// the thread tapped on the right, instead of leaving the list. Off: one page at a time at any width.
  twoPaneLayout<bool>(name: 'twoPaneLayout', type: bool, defaultValue: true),

  /// Width of the list pane of [twoPaneLayout] the divider was dragged to, in logical pixels; 0 while never dragged
  /// (the list then takes its share of the window, see `twoPaneListWidthFor`). Tied to the screen: not synced.
  twoPaneListWidth<double>(name: 'twoPaneListWidth', type: double, defaultValue: 0),

  /// A video of bilibili or YouTube in a post shows its cover, title, author and length on the card, asked from the
  /// site when the card is shown. Off: the card names the site only and nothing is asked.
  postMediaPreview<bool>(name: 'postMediaPreview', type: bool, defaultValue: true),

  /// Keep the reading progress, the quick phrases and the block list of the account on the forum (plugin 3.4.0) and
  /// take them back on every device the account logs in on; the fast rate templates, the reading settings, the local
  /// drafts, the floor bookmarks, the pinned forums, the watch for new threads, the fast reply templates, the read later
  /// list, the followed threads and the saved images too, each on its own switch below. Off: nothing is read or written there.
  crossDeviceSync<bool>(name: 'crossDeviceSync', type: bool, defaultValue: true),

  /// With [crossDeviceSync], keep the fast rate templates the same on every device too.
  crossDeviceSyncRateTemplates<bool>(name: 'crossDeviceSyncRateTemplates', type: bool, defaultValue: true),

  /// With [crossDeviceSync], keep the reading and display settings the same on every device too (`syncedSettings`).
  crossDeviceSyncSettings<bool>(name: 'crossDeviceSyncSettings', type: bool, defaultValue: true),

  /// With [crossDeviceSync], keep the local drafts of the account on every device too.
  crossDeviceSyncDrafts<bool>(name: 'crossDeviceSyncDrafts', type: bool, defaultValue: true),

  /// Open forum pages the app has no screen for in the in-app browser, signed in with the account in use, instead of
  /// an external browser (platforms with a web view only).
  inAppBrowserForForum<bool>(name: 'inAppBrowserForForum', type: bool, defaultValue: true),

  /// Open every web link in the in-app browser, the links to other sites too (platforms with a web view only).
  inAppBrowserForAll<bool>(name: 'inAppBrowserForAll', type: bool, defaultValue: false),

  /// When the app comes to the front, read the clipboard once and offer to open a forum link just copied. Off by
  /// default: the clipboard is never read while it is off. Tied to the device: not synced.
  clipboardLinkPrompt<bool>(name: 'clipboardLinkPrompt', type: bool, defaultValue: false),

  /// With [crossDeviceSync], keep the floor bookmarks of the account on every device too.
  crossDeviceSyncBookmarks<bool>(name: 'crossDeviceSyncBookmarks', type: bool, defaultValue: true),

  /// With [crossDeviceSync], keep the forums the account pinned to the frequent forums bar on every device too.
  crossDeviceSyncPinnedForums<bool>(name: 'crossDeviceSyncPinnedForums', type: bool, defaultValue: true),

  /// With [crossDeviceSync], keep the forums and keywords the account watches for new threads on every device too.
  crossDeviceSyncForumWatch<bool>(name: 'crossDeviceSyncForumWatch', type: bool, defaultValue: true),

  /// With [crossDeviceSync], keep the fast reply templates the same on every device too.
  crossDeviceSyncReplyTemplates<bool>(name: 'crossDeviceSyncReplyTemplates', type: bool, defaultValue: true),

  /// With [crossDeviceSync], keep the read later list of the account on every device too.
  crossDeviceSyncReadLater<bool>(name: 'crossDeviceSyncReadLater', type: bool, defaultValue: true),

  /// With [crossDeviceSync], keep the threads the account follows on every device too (what each device's check of
  /// them found stays on it).
  crossDeviceSyncFollowedThreads<bool>(name: 'crossDeviceSyncFollowedThreads', type: bool, defaultValue: true),

  /// With [crossDeviceSync], keep the saved images of the emoji pickers ("my images", their addresses and names) on
  /// every device too.
  crossDeviceSyncCustomImages<bool>(name: 'crossDeviceSyncCustomImages', type: bool, defaultValue: true),

  /// Interaction mode on thread floors.
  threadFloorInteractionMode<ThreadFloorInteractionMode>(
    name: 'threadFloorInteractionMode',
    type: ThreadFloorInteractionMode,
    defaultValue: ThreadFloorInteractionMode.adaptiveTapMenu,
  ),

  /// index of a `ChineseDisplayMode`, 0 as the forum sends it (the default), 1 shown as Traditional, 2 as Simplified.
  chineseDisplayMode<int>(name: 'chineseDisplayMode', type: int, defaultValue: 0),

  /// Global text scale factor.
  textScaleFactor<double>(
    name: 'textScaleFactor',
    type: double,
    defaultValue: 1,
  ),

  /// Extra text scale applied on top of [textScaleFactor] to the floors in thread page only.
  ///
  /// Users reading long posts on a large screen asked for post content larger than the global scale allows
  /// (GitHub #137). Ranges from 1.0 (no extra scale) to 2.0 in steps of 0.1.
  threadContentScale<double>(
    name: 'threadContentScale',
    type: double,
    defaultValue: 1,
  ),

  /// Line height of the post content in thread page, a multiple of the font size (1.2 to 2.0).
  ///
  /// Posts written with few line breaks read as a wall of text on a phone at the line height of the body text (1.43).
  threadContentLineHeight<double>(
    name: 'threadContentLineHeight',
    type: double,
    defaultValue: PostTypography.defaultLineHeight,
  ),

  /// Space between the paragraphs of the post content in thread page, in logical pixels (0 to 16).
  threadContentParagraphSpacing<double>(
    name: 'threadContentParagraphSpacing',
    type: double,
    defaultValue: PostTypography.defaultParagraphSpacing,
  ),

  /// Draw the links in the post content that show the url of a thread of the forum as cards of the thread (its title,
  /// author, forum, replies and views, time), asked when the card comes into view.
  threadLinkCard<bool>(name: 'threadLinkCard', type: bool, defaultValue: true),

  /// Widest the floors of the thread page grow, in logical pixels (600 to 1200); 0: as the app lays them out
  /// (`appReadingMaxWidth`, the content at most `htmlContentMaxWidth`). Only a window wider than it shows a difference.
  /// Tied to the screen: not synced.
  threadContentMaxWidth<double>(name: 'threadContentMaxWidth', type: double, defaultValue: 0),

  /// Cut long paragraphs of the post content after the end of a sentence (layout only, the text is not changed).
  threadContentSplitLongParagraphs<bool>(
    name: 'threadContentSplitLongParagraphs',
    type: bool,
    defaultValue: false,
  ),

  /// Ask Android for the highest refresh rate the screen offers at the current resolution.
  ///
  /// Some vendor systems keep apps that do not ask at 60Hz on 90/120Hz screens (GitHub #182). Android only.
  highRefreshRate<bool>(name: 'highRefreshRate', type: bool, defaultValue: true),

  /// The app icon in use: `default`, `dark`, `mono` or `pink` (see `AppIcon`). Android and iOS only.
  appIcon<String>(name: 'appIcon', type: String, defaultValue: 'default'),

  /// Save the thread pages the user loads to read them again without network.
  ///
  /// Off by default: nothing is stored and the thread page behaves as before. Turning it off deletes what was saved.
  offlineThreads<bool>(name: 'offlineThreads', type: bool, defaultValue: false),

  /// How many threads [offlineThreads] keeps, the least recently used ones going first; one thread of one account
  /// counts once whatever number of its pages are saved.
  offlineThreadsLimit<int>(name: 'offlineThreadsLimit', type: int, defaultValue: 50),

  /// Render a floor from its bbcode with the app's own renderer instead of the html the forum printed (experimental).
  ///
  /// Only floors whose bbcode the forum's app API gives (plugin 2.7.0, the account sees the whole content) and whose
  /// tags the app renders faithfully; every other floor keeps the forum's html. Off by default.
  enableAppPostRenderer<bool>(name: 'enableAppPostRenderer', type: bool, defaultValue: false),

  /// Title of the pinned thread group (the tabs of the forum homepage block: 最新活动, 见习天使, ..., 发帖排行) last
  /// selected in the one card of the phone homepage.
  ///
  /// Kept by title, the groups have no other stable key; empty or a title the homepage no longer has selects the first
  /// group. One value for every account.
  homepagePinnedGroup<String>(name: 'homepagePinnedGroup', type: String, defaultValue: ''),

  /// The card explaining the notification permission was shown once (after a login or on the first visit of the
  /// notice page): those never ask again, only turning the auto sync or the background service on in the settings
  /// does.
  notificationPermissionPrompted<bool>(name: 'notificationPermissionPrompted', type: bool, defaultValue: false),

  /// When the pictures of the posts load by themselves, the index of a `PostImageAutoLoad`: always (the default), only
  /// on a network that is not metered, or never (each loads when tapped).
  postImageAutoLoad<int>(name: 'postImageAutoLoad', type: int, defaultValue: 0),

  /// When the data saver holds the large pictures back, the index of a `DataSaverMode`: never (the default), on a
  /// metered network, or always. Tied to the device, not synced.
  dataSaverMode<int>(name: 'dataSaverMode', type: int, defaultValue: 0),

  /// The quick phrases of the editors' toolbar button (a JSON list of strings, the order the user arranged), see
  /// `decodeQuickPhrases`.
  ///
  /// One value for every account; it lives in the settings table, so a backup carries it.
  editorQuickPhrases<String>(name: 'editorQuickPhrases', type: String, defaultValue: ''),

  /// Every image uploaded in the post editor or the reply bar opens the image editor first; off, only when asked for.
  editImageBeforeUpload<bool>(name: 'editImageBeforeUpload', type: bool, defaultValue: false),

  /// The longest side an image is scaled down to before it is uploaded (one of `uploadImageMaxSides`), 0 for its size.
  uploadImageMaxSide<int>(name: 'uploadImageMaxSide', type: int, defaultValue: 0),

  /// The JPEG quality an edited or scaled image is uploaded with.
  uploadImageQuality<int>(name: 'uploadImageQuality', type: int, defaultValue: 90),

  /// A JPEG photo uploaded in the post editor or the reply bar goes without its GPS position (`uploadWithoutLocation`):
  /// a browser uploads the file as it is and the forum keeps it.
  removeImageLocation<bool>(name: 'removeImageLocation', type: bool, defaultValue: true),

  /// The pinned and recently visited forums of every account (a JSON object keyed by uid), see `decodeFrequentForums`.
  ///
  /// It lives in the settings table, so a backup carries it. The pinned forums of the account go with the cross-device
  /// sync through a section of their own (`pinned_forums`), never this value as a whole.
  frequentForums<String>(name: 'frequentForums', type: String, defaultValue: ''),

  /// The folder the attachments are downloaded to on Windows and Linux, empty for the user's downloads folder. Tied to
  /// the device, not synced.
  attachmentDownloadDirectory<String>(name: 'attachmentDownloadDirectory', type: String, defaultValue: ''),
  ;

  const SettingsKeys({required this.name, required this.type, required this.defaultValue});

  final String name;
  final Type type;
  final T defaultValue;

  /// Ignore dynamic generic type here because the function is used to compare
  /// all types of [SettingsKeys].
  @override
  // Intend to have dynamic types.
  // ignore: avoid_dynamic
  int compareTo(SettingsKeys<dynamic> other) => name.compareTo(other.name);
}
