/// All app routes.
class ScreenPaths {
  ScreenPaths._();

  /// Root page to load `RootSingleton` page.
  static const String root = '/';

  /// App about page.
  static const String about = '/about';

  /// Page to write a problem down and send it: the diagnostics bundle, or a reply to the feedback thread.
  static const String feedback = '/feedback';

  /// App license page.
  static const String license = '/license';

  /// Detail page of license of a package.
  static const String licenseDetail = '/license_detail/:package/:license';

  /// Sub form page.
  ///
  /// Need to specify forum id (fid).
  static const String forum = '/forum/:fid';

  /// Forum group page.
  ///
  /// Show the group specified by group id `gid`.
  static const String forumGroup = '/forumGroup/:gid';

  /// Cloud of the forum's tags.
  static const String tagCloud = '/tags';

  /// The forum's collections (淘专辑): forum.php?mod=collection. Query parameter `tab`: a `CollectionListTab` name.
  static const String collections = '/collections';

  /// A collection: forum.php?mod=collection&action=view&ctid=N.
  static const String collectionDetail = '/collections/:ctid';

  /// The comments of a collection: forum.php?mod=collection&action=view&op=comment&ctid=N.
  static const String collectionComments = '/collections/:ctid/comments';

  /// Homepage: "https://www.tsdm39.com/forum.php"
  ///
  /// Only the very first part of page.
  static const String homepage = '/homepage';

  /// Activities published on the forum homepage.
  static const String activities = '/activities';

  /// Homepage: "https://www.tsdm39.com/forum.php"
  ///
  /// Rest part of homepage, including all topics.
  /// Contains groups of sub-forums.
  static const String topic = '/topic';

  /// App login page.
  ///
  static const String login = '/login';

  /// Sign up in the app, with the forum's own sign up form.
  static const String register = '/register';

  /// A notice page that show the user need to login to see this page.
  static const String needLogin = '/needLogin';

  /// Another login page, uses when website requires to login.
  ///
  /// Redirect to former page when successfully login,
  /// need to specify the former page.
  static const String loginRedirect = '/login/redirect';

  /// Logged user profile page.
  static const String loggedUserProfile = '/myProfile';

  /// Current account's read-only achievements.
  static const String achievements = '/achievements';

  /// Other not logged user profile page.
  ///
  ///
  /// User identity MUST be provided in **queryParameters** because we need to
  ///  accept both uid and username.
  /// When both are available, use uid in advance.
  static const String profile = '/profile';

  /// Edit user avatar.
  static const String editAvatar = '/editAvatar';

  /// Page to switch current user's user group.
  static const String switchUserGroup = '/switchUserGroup';

  /// Credits table of the user groups and the progress of the current account towards the next one.
  static const String userGroupProgress = '/userGroupProgress';

  /// Page to switch current user's title.
  static const String switchTitle = '/switchTitle';

  /// Native secondary title shop.
  static const String titleShop = '/titleShop';

  /// The forum's magic shop and the account's magic items.
  static const String magicCenter = '/magicCenter';

  /// The account's magic item log: used, bought, given and received.
  static const String magicLog = '/magicCenter/log';

  /// Local block list and server notice ignore rules of the current account.
  static const String userBlock = '/userBlock';

  /// Website blacklist (the forum's `blockuser` plugin) of the current account.
  static const String websiteBlocklist = '/websiteBlocklist';

  /// Read-only medal catalogue.
  static const String medalCenter = '/medalCenter';

  /// The forum's rankings.
  static const String ranklist = '/ranklist';

  /// The forum's statistics (`misc.php?mod=stat`).
  ///
  /// Query parameters: `url`, the absolute url of the page to show; the first one (基本概况) without it.
  static const String siteStats = '/siteStats';

  /// Common entry of the medal centre, the current account's titles and the title shop.
  static const String medalTitleHub = '/medalTitleHub';

  /// Titles got with medals (app API).
  static const String titleExchange = '/titleExchange';

  /// The current account's medals: shown in posts or hidden, and the medal record (app API).
  static const String myMedals = '/myMedals';

  /// Sending medals to members, for the medal centre's sending list (app API).
  static const String medalGrant = '/medalGrant';

  /// Issuing titles to members, for administrators and the title plugin's list (app API).
  static const String titleIssue = '/titleIssue';

  /// Rewarding and penalizing members' credits, for administrators (app API admin actions).
  static const String adminCredit = '/adminCredit';

  /// Changing a member's user groups, for administrators (app API admin actions).
  static const String adminGroup = '/adminGroup';

  /// Banning a spammer and clearing their posts, for administrators (app API admin actions).
  static const String adminBan = '/adminBan';

  /// Sending backgrounds of the background shop plugin (app API `bggrant`).
  ///
  /// Query parameters: `uid`, the member the list starts with.
  static const String backgroundGrant = '/backgroundGrant';

  /// The member's background shop (app API `bgmine`, `bgstore`, `bgslot`, `bgexchange`, plugin 4.1.0).
  static const String backgroundShop = '/backgroundShop';

  /// The poster wall of the forum plugin 番剧索引 (`bgmindex`) for forum `fid`. Query parameter `typeid`: a thread type of
  /// the forum.
  static const String bgmIndexWall = '/bgmIndexWall/:fid';

  /// One work (a Bangumi subject `sid`) of a poster wall. Query parameter `fid`: the forum of the wall; the route's
  /// extra: what the wall already loaded.
  static const String bgmIndexWork = '/bgmIndexWork/:sid';

  /// Community bank balances, records and current-account transactions.
  static const String bank = '/bank';

  /// Fixing the index of the forum plugin 番剧索引 (`bgmindex`). Query parameters `fid` (one forum; none for every
  /// forum the member may edit) and `tab` (unmatched, doubt, pending, matched, excluded or log). The route extra
  /// `BgmIndexFromWall` of a poster wall that opens it (or of a work page opened from one): its link back to the wall
  /// pops back to that wall.
  static const String bgmIndexEdit = '/bgmIndexEdit';

  /// Assigning thread `tid` to works in the 番剧索引 index. Query parameters (built and read by
  /// `BgmIndexAssignPage.routeQuery` and `BgmIndexAssignPage.fromRoute`):
  ///
  /// - `fid`: the forum of the thread.
  /// - `tids`: several threads assigned together, comma separated (`tid` the first of them): no thread is read, and
  ///   one assignment is sent for all of them. `q`: the search to start with then.
  /// - `next`: the threads of the editor's list after `tid`, comma separated: the page goes on with them after a
  ///   save, an exclude or a skip, and closes after the last one.
  static const String bgmIndexAssign = '/bgmIndexAssign/:tid';

  /// An editor's page of one work `sid` of the 番剧索引 index. Query parameter `fid`: the forum it was opened from.
  static const String bgmIndexWorkEdit = '/bgmIndexWorkEdit/:sid';

  /// The music wall of the forum plugin 音乐索引 (`bgmmusic`). Query parameters `fid` (a music board, or a category or
  /// parent of music boards; none for every music board) and `typeid` (the thread type its filter starts on).
  static const String bgmMusicWall = '/bgmMusicWall';

  /// One release `sid` of the music wall. Query parameter `fid`: the board of the wall; the route's extra: what the
  /// wall already loaded.
  static const String bgmMusicRelease = '/bgmMusicRelease/:sid';

  /// One artist `aid` of the music wall. Query parameter `fid` and the route's extra as [bgmMusicRelease].
  static const String bgmMusicArtist = '/bgmMusicArtist/:aid';

  /// One work `sid` of the music wall (an anime, a game, a drama, a film). Query parameter `fid` and the route's extra
  /// as [bgmMusicRelease].
  static const String bgmMusicWork = '/bgmMusicWork/:sid';

  /// The threads of the music boards linked to no release yet (editors). Query parameter `fid` and the route's extra
  /// as [bgmMusicRelease].
  static const String bgmMusicUnsorted = '/bgmMusicUnsorted';

  /// Fixing the index of the forum plugin 音乐索引. Query parameters `fid` (one board; none for every board the member
  /// may edit) and `tab` (unmatched, doubt, pending, matched, excluded or log); the route's extra of a music wall that
  /// opens it.
  static const String bgmMusicEdit = '/bgmMusicEdit';

  /// Assigning thread `tid` to releases of the music index. Query parameters as [bgmIndexAssign] (`fid`, `tids`, `q`,
  /// `next`), built and read by `BgmMusicAssignPage.routeQuery` and `BgmMusicAssignPage.fromRoute`.
  static const String bgmMusicAssign = '/bgmMusicAssign/:tid';

  /// An editor's page of one release `sid` of the music index. Query parameter `fid`: the board it was opened for.
  /// It closes with a `BgmMusicMoved` when every thread of the release was moved to another one.
  static const String bgmMusicReleaseEdit = '/bgmMusicReleaseEdit/:sid';

  /// The forum's task center: tasks to apply for, in progress and completed.
  static const String taskCenter = '/taskCenter';

  /// One task of the task center. Need to specify the task id (`taskId`).
  static const String taskDetail = '/taskCenter/task/:taskId';

  /// The pokemon center (宠物中心): my pokemon, healing, inventory and shop.
  static const String pokemon = '/pokemon';

  /// Detail page of a single pokemon; receives the pokemon object via `extra`.
  static const String pokemonDetail = '/pokemon/detail';

  /// The adventure (冒险) map list.
  static const String pokemonAdventure = '/pokemon/adventure';

  /// The battle page; receives a `BattlePageArgs` via `extra`.
  static const String pokemonBattle = '/pokemon/battle';

  /// The pokemon storage (仓库) page: pokemon not carried in the bag.
  static const String pokemonStorage = '/pokemon/storage';

  /// The equipment page of one pokemon; receives the `Pokemon` via `extra`.
  static const String pokemonEquipment = '/pokemon/equipment';

  /// The native game center lobby (`plugin.php?id=gamecenter`).
  static const String gameCenter = '/gameCenter';

  /// Leaderboard page for a single game center game (`plugin.php?id=gamecenter&mod=rank`).
  static const String gameCenterRank = '/gameCenter/rank';

  /// Clean embedded WebView player for a single game center game (`plugin.php?id=gamecenter&mod=play`).
  static const String gameCenterPlay = '/gameCenter/play';

  /// Page to edit current user's profile.
  static const String editUserProfile = '/editUserProfile';

  /// Page to edit current user's signature; pops the signature saved, if any.
  static const String editSignature = '/editSignature';

  /// App settings page.
  ///
  /// A page opened above the home shell (from the "me" tab and the menus of the list pages); it was a tab of the shell
  /// before the "me" tab took its place.
  static const settings = NestedPath._('/settings');

  /// The "me" tab of the home shell: the account in use, its pages, the settings and about the app.
  static const String me = '/me';

  /// The keyboard shortcuts of the desktop app, listed.
  static const String keyboardShortcuts = '/keyboardShortcuts';

  /// Settings page for thread card appearance.
  static const settingsThreadAppearance = NestedPath._('threadAppearance', settings);

  /// Settings page for the order and visibility of the homepage blocks.
  static const settingsHomeLayout = NestedPath._('homeLayout', settings);

  /// Settings page of the cross-device sync: its switch and what it carries.
  static const settingsCrossDeviceSync = NestedPath._('crossDeviceSync', settings);

  /// Settings page of the notification categories and the quiet hours.
  static const settingsNoticeCategories = NestedPath._('noticeCategories', settings);

  /// Thread page.
  ///
  /// Parameters MUST provided within the queryParameters.
  ///
  /// Especially the `tid` or `pid` parameters. Thr former one is used in most
  /// situations to locate and represent  an unique thread and the later one is
  /// used in some situation that we do not know the actual thread ID but we
  /// redirect by finding a post.
  ///
  /// Now the parameter is **implicitly** required by the related UI page, which
  /// is really a bad idea.
  ///
  /// # Parameters
  ///
  /// `tid` or `pid` MUST be provided through query parameter.
  ///
  /// `overrideReverseOrder`: set to "false" keep the original post order in
  /// thread, for some use case user heading to a page contains a certain post.
  ///
  /// `overrideWithExactOrder`: set the exact thread order type, this value
  /// is usually specified by the original source (in url).
  static const String threadV1 = '/thread/v1';

  /// A goods of a trade thread: its page and buying it (pushed by the goods list, no route of its own).
  static const String tradeGoods = '/tradeGoods';

  /// Notice page, the notifications tab of the home shell.
  ///
  /// Show all notice and private messages on current user.
  static const String notice = '/notice';

  /// The notice page opened above a page on top of the home shell (a thread being read, a form): a notification tap or
  /// the bell there pushes it, and back returns to that page. With the shell alone the [notice] tab is shown instead.
  ///
  /// A page of the home shell cannot be pushed (https://github.com/flutter/flutter/issues/140586): this is a copy of
  /// the tab at the root level, the same page without the navigation bar.
  static const String rootNotice = '/rootNotice';

  /// Search notice.
  static const String noticeSearch = '/noticeSearch';

  /// Page showing the progress of syncing the notifications of all accounts.
  static const String notificationSyncAll = '/notice/syncAll';

  /// Reply page.
  ///
  /// Reply to a notice or message.
  /// Currently only reply to a post with given pid in thread.
  static const String reply = '/reply/:target';

  /// Detail page of broadcast message.
  ///
  /// Show full content of broadcast message in this page.
  static const String broadcastMessageDetail = '/notice/broadcast/:pmid';

  /// The exchange messages of the forum's exchange plugin (`home.php?mod=space&do=pm&filter=hhmsg`), from the app API
  /// where the plugin has them, the forum's web page otherwise.
  static const String exchangeMessages = '/exchangeMessages';

  /// One exchange message (`…&filter=hhmsg&hhid=N`).
  static const String exchangeMessageDetail = '/exchangeMessages/:hhid';

  /// The mirrors the account received as a thread author (`…&filter=hhmsg&hhreviews=1`), from the app API where the
  /// plugin has them (4.4.0), the forum's web page otherwise.
  static const String exchangeMirrors = '/exchangeMirrors';

  /// The review of one of them (`…&hhreviews=1&hhsubmission=N`).
  static const String exchangeMirrorReview = '/exchangeMirrors/:hhsubmission';

  /// The mirrors the account submitted (`…&filter=hhmsg&hhmine=1`), from the app API where the plugin has them
  /// (4.5.0), the forum's web page otherwise.
  static const String exchangeMyMirrors = '/exchangeMyMirrors';

  /// The rankings of the mirrors (`…&filter=hhmsg&hhrank=1`, plugin 4.5.0).
  static const String exchangeRanking = '/exchangeRanking';

  /// The dead-link reports the account received (`…&filter=hhmsg&hhalerts=1`, plugin 4.5.0).
  static const String exchangeAlerts = '/exchangeAlerts';

  /// One of them (`…&hhalerts=1&hhalert=N`).
  static const String exchangeAlertDetail = '/exchangeAlerts/:hhalert';

  /// The moderators' management of the mirrors (`…&filter=hhmsg&hhmanage=pending|invalid`, plugin 4.5.0); the tab in
  /// the query parameter `mode`.
  static const String exchangeStaff = '/exchangeStaff';

  /// The history of the exchanged content of a thread (`forum.php?mod=viewthread&tid=N&hhhistory=1`, plugin 4.5.0).
  static const String exchangeHistory = '/exchangeHistory/:tid';

  /// Chat page describes the chat dialog on server side.
  ///
  /// Inside node `<div class="pm">`.
  ///
  /// May contains part of the chat history including recent messages.
  ///
  /// Can enter this page from:
  ///
  /// * Link in user dialog when mouse hover on thread floor brief profile.
  /// * Link in user profile page.
  ///
  /// Two method above both have the following format url:
  ///
  /// ``` bash
  /// ${HOST}/home.php?mod=spacecp&ac=pm&op=showmsg&
  /// handlekey=showmsg_${UID}&touid=${UID}&pmid=0&daterange=2
  /// ```
  static const String chat = '/chat/:uid';

  /// Chat history page mainly describes the chat history with another user.
  ///
  /// Only can enter this page from notification page.
  ///
  /// Have the following format url:
  ///
  /// ``` bash
  /// ${HOST}/home.php?mod=space&do=pm&subop=view&touid=${UID}
  /// ```
  static const String chatHistory = '/chat/history/:uid';

  /// Search page.
  static const String search = '/search';

  /// Page to show "My thread" on web side.
  ///
  /// https://tsdm39.com/home.php?mod=space&do=thread&view=me
  /// The list of a member named by uid or name opens [memberThread], unless the member is the current user.
  static const String myThread = '/myThread';

  /// The threads and the replies of another member ("TA的主题").
  ///
  /// https://tsdm39.com/home.php?mod=space&uid=xxx&do=thread&view=me[&type=reply]
  ///
  /// Query parameters: `uid` and/or `username` (the member, as the link named them), `tab` (`reply` to show the
  /// replies first), `fid` (a forum the page offers to limit the lists to: the forum of the thread it was opened from).
  /// The current user's own list redirects to [myThread].
  static const String memberThread = '/memberThread';

  /// Page to show the favorites (收藏) of the current user.
  ///
  /// https://tsdm39.com/home.php?mod=space&do=favorite&type=thread
  static const String favorite = '/favorite';

  /// Page listing the floor bookmarks of the current account, by thread.
  static const String floorBookmarks = '/floorBookmarks';

  /// Page listing the threads kept for reading without network ("離線副本"), with the update of all of them.
  static const String offlineThreads = '/offlineThreads';

  /// Page to show the friends list of a user.
  ///
  /// https://tsdm39.com/home.php?mod=space&uid=xxx&do=friend
  ///
  /// Query parameters: `uid` or `username` of the user; none for the current user. `view=visitor` lists the recent
  /// visitors of the current user (`home.php?mod=space&do=friend&view=visitor`) instead, `view=online` the members
  /// online now (`home.php?mod=space&do=friend&view=online&type=member`).
  static const String friend = '/friend';

  /// The blogs, the albums and the wall of a member, a tab each.
  ///
  /// https://tsdm39.com/home.php?mod=space&uid=xxx&do=blog, https://tsdm39.com/home.php?mod=space&uid=xxx&do=wall
  ///
  /// Query parameters: `uid`, the member (none for the account in use); `username` for the title; `tab`, `blog`
  /// (default), `album` or `wall`; `cid`, the one message of the wall to show first.
  static const String space = '/space';

  /// A blog with its comments: https://tsdm39.com/home.php?mod=space&uid=xxx&do=blog&id=yyy
  ///
  /// Query parameters: `uid`, the author; `blogId`; `title`, shown until it loaded.
  static const String spaceBlog = '/space/blog';

  /// The pictures of an album: https://tsdm39.com/home.php?mod=space&uid=xxx&do=album&id=yyy
  ///
  /// Query parameters: `uid`, the owner; `albumId` (-1 the default album); `name`, shown until it loaded.
  static const String spaceAlbum = '/space/album';

  /// Write a new blog (https://tsdm39.com/home.php?mod=spacecp&ac=blog); pops `true` once posted.
  static const String spaceBlogPost = '/space/blogPost';

  /// Upload pictures to an album (https://tsdm39.com/home.php?mod=spacecp&ac=upload); pops `true` once filed.
  ///
  /// Query parameters: `albumId`, the album chosen first.
  static const String spaceAlbumUpload = '/space/albumUpload';

  /// The greetings received: https://tsdm39.com/home.php?mod=spacecp&ac=poke
  static const String spacePokes = '/space/pokes';

  /// The broadcasts: of the members the account follows and of everyone (https://tsdm39.com/home.php?mod=follow), or of
  /// one member (https://tsdm39.com/home.php?mod=follow&uid=xxx&do=view).
  ///
  /// Query parameters: `uid`, the member; `username` for the title.
  static const String followFeed = '/follow/feed';

  /// The members a member follows and their followers: https://tsdm39.com/home.php?mod=follow&do=following
  ///
  /// Query parameters: `uid`, the member (none for the account in use); `username` for the title; `tab`, `following`
  /// (default) or `follower`.
  static const String followMembers = '/follow/members';

  /// The records: https://tsdm39.com/home.php?mod=space&do=doing
  ///
  /// Query parameters: `uid`, the member whose records are shown (the lists of the account in use without one);
  /// `username` for the title; `doid`, the one record to show.
  static const String doing = '/doing';

  /// Page to show "Latest thread" on web side.
  ///
  /// https://tsdm39.com/home.php?mod=forum&searchid=xxx&orderby...
  static const String latestThread = '/latestPage';

  /// Page to rate a post in thread.
  static const String ratePost = '/ratePost/:username/:pid/:floor/:rateAction';

  /// Page showing all rate log for a specified post.
  ///
  /// Post id and thread id are required.
  static const String rateLog = '/rateLog/:tid/:pid';

  /// Page rendering one floor to an image to save or share, opened from the floor's menu with the floor as its extra
  /// (`ShareFloorImageArgs`); without one (a link to the path) it goes to the homepage.
  static const String shareFloorImage = '/shareFloorImage';

  /// Page to view and edit fast rate templates.
  static const String fastRateTemplate = '/fastRateTemplate/:pick';

  /// Page to edit fast rate templates.
  static const String fastRateTemplateEdit = '/fastRateTemplateEdit/:editType';

  /// Page to view and edit fast reply templates.
  static const String fastReplyTemplate = '/fastReplyTemplate/:pick';

  /// Page to arrange the quick phrases of the editors.
  static const String quickPhrases = '/quickPhrases';

  /// Page to edit fast reply templates.
  static const String fastReplyTemplateEdit = '/fastReplyTemplateEdit/:editType';

  /// The page to show current logged user's points statistics status
  /// and changelog.
  ///
  /// Need to login before see the content.
  static const String points = '/points';

  /// The page to show the days the current logged user checked in on a calendar.
  ///
  /// Need to login before see the content.
  static const String checkinCalendar = '/checkinCalendar';

  /// The page to show who rated the current logged user's posts the most, from the rate notices.
  ///
  /// Need to login before see the content.
  static const String ratingStats = '/ratingStats';

  /// The moderator's panel: the moderation queue, the recycle bins and the log of the forum's moderation panel.
  ///
  /// Offered to an account of a management group.
  static const String moderatorPanel = '/moderatorPanel';

  /// Page to edit a post or thread.
  ///
  /// Contains:
  ///
  /// * Write a new post.
  /// * Write a new thread (post at the first floor).
  /// * Edit an existing post.
  ///
  /// Index of `PostEditType` is needed to specify the reason.
  static const String editPost = '/editPost/:editType/:fid';

  /// Page to create an ordinary poll thread in forum `fid`.
  ///
  /// The page always fetches and validates the forum's own poll form before offering any input.
  static const String createPoll = '/createPoll/:fid';

  /// Page to show image in full page.
  static const String imageDetail = '/imageDetail/:imageUrl';

  /// Page to view and thread visit history.
  static const String threadVisitHistory = '/threadVisitHistory';

  /// Page listing the threads put aside to read later.
  static const String readLater = '/readLater';

  /// Page of the time spent reading threads.
  static const String readingStats = '/readingStats';

  /// Page listing the drafts kept on this device for the current account.
  static const String localDrafts = '/localDrafts';

  /// Page listing the attachment downloads of the current account.
  static const String attachmentDownloads = '/attachmentDownloads';

  /// Page listing the threads the current account follows.
  static const String followedThreads = '/followedThreads';

  /// Page of the forums watched for new threads, the alert keywords and the threads they found.
  static const String forumWatch = '/forumWatch';

  /// Page managing the custom emoji packs.
  static const String customEmojiPacks = '/customEmojiPacks';

  /// Page of one custom emoji pack: its images.
  static const String customEmojiPack = '/customEmojiPack/:packId';

  /// Page  to show auto checkin detail information.
  static const String autoCheckinDetail = '/autoCheckinDetail';

  /// Page to show logs for debugging.
  static const String debugLog = '/debugLog';

  /// Page to show all historical logs for debugging.
  static const String debugHistoricalLog = '/historicalLog';

  /// Page to show detail of historical log.
  static const String debugHistoricalLogDetail = '/historicalLogDetail';

  /// Page to show packet statistics detail info of a thread.
  static const String packetDetail = '/packetDetail/:tid';

  /// Page to manage user account for multi-user target.
  static const String manageAccount = '/manageAccount';

  /// Page of the devices the account in use logged in on (plugin 3.6.0).
  static const String loginDevices = '/loginDevices';

  /// Page of the password, the security question and the email of the account in use.
  static const String accountSecurity = '/accountSecurity';

  /// Page of the privacy settings of the account in use.
  static const String privacySettings = '/privacySettings';

  /// Page to get app updates.
  static const String update = '/update';

  /// Page to show the changelog bundled with app.
  ///
  /// * `since`: optional, the version seen before an update.
  /// * `new`: optional, `1` marks the releases after `since` up to the running version.
  static const String localChangelog = '/localChangelog';

  /// Page to open any supported forum resources in app.
  static const String openInApp = '/openInApp';

  /// Web page in the in-app browser.
  ///
  /// Query parameters:
  ///
  /// * url: The absolute url of the page, required.
  /// * guest: `1` to open the page signed out (the sign up and the lost password pages, from the login page).
  static const String inAppBrowser = '/inAppBrowser';
}

/// Route paths for all temporary dialogs and bottom sheets in app.
///
/// These paths are used for tracking current locations with dialog routes support.
/// All dialogs shall specify these paths with wrapped `RootPage`.
class DialogPaths {
  const DialogPaths._();

  /// Dialog to select language.
  static const String selectLanguage = '/dialog/selectLanguage';

  /// Dialog to pick image.
  static const String imagePicker = '/dialog/imagePicker';

  /// Dialog to pick url.
  static const String urlPicker = '/dialog/urlPicker';

  /// Dialog to pick username.
  static const String usernamePicker = '/dialog/usernamePicker';

  /// Pick one of the current user's friends (share a thread to a friend).
  static const String friendPicker = '/dialog/friendPicker';

  /// Dialog to show image detail.
  static const String imageDetail = '/dialog/imageDetail';

  /// Dialog to manage logged user.
  static const String manageUser = '/dialog/manageUser';

  /// Dialog to let user input thread price.
  static const String inputPrice = '/dialog/inputThreadPrice';

  /// Dialog to set the reward credits of a new reward thread.
  static const String rewardPrice = '/dialog/rewardPrice';

  /// Dialog to set the red packet of a new red packet thread.
  static const String hongbao = '/dialog/hongbao';

  /// Dialog to set the activity of a new activity thread.
  static const String activity = '/dialog/activity';

  /// Dialog to set the debate of a new debate thread.
  static const String debate = '/dialog/debate';

  /// Dialog to set the poll of the first post of a poll edited.
  static const String pollSettings = '/dialog/pollSettings';

  /// Dialog to set when a new thread is published.
  static const String cronPublish = '/dialog/cronPublish';

  /// Dialog to let user select thread read perm.
  static const String selectPerm = '/dialog/selectPerm';

  /// Dialog to let user select reason why rate the post.
  static const String selectRateReason = '/dialog/selectRateReason';

  /// Dialog to notice user that newer version is available.
  static const String updateNotice = '/dialog/updateNotice';

  /// Dialog to let user select all pages in thread could jump to.
  static const String jumpPage = '/dialog/jumpPage';

  /// Dialog to ask for a floor of the thread to go to.
  static const String jumpToFloor = '/dialog/jumpToFloor';

  /// Dialog to let user picker a font.
  static const String fontPicker = '/dialog/fontPicker';

  /// Dialog to let user picker a text scale factor.
  static const String textScalePicker = '/dialog/textScalePicker';

  /// Dialog to let user pick the extra text scale of thread content.
  static const String threadContentScalePicker = '/dialog/threadContentScalePicker';

  /// Dialog to let user pick the line height and the paragraph spacing of thread content.
  static const String threadContentLayoutPicker = '/dialog/threadContentLayoutPicker';

  /// Dialog to let user select the duration between auto syncing notice events.
  static const String selectAutoSyncDuration = '/dialog/selectAutoSyncDuration';

  /// Dialog to let user select checkin feeling.
  static const String selectCheckinFeeling = '/dialog/selectCheckinFeeling';

  /// Dialog to let user select checkin message.
  static const String selectCheckinMessage = '/dialog/selectCheckinMessage';

  /// Dialog to let user manage proxy settings.
  static const String setupProxy = '/dialog/setupProxy';

  /// Dialog to show thread operation log.
  static const String showOperationLog = '/dialog/showOperationLog';

  /// Dialog to show thread sales history log.
  static const String showThreadSalesHistory = '/dialog/showThreadSalesHistory';

  /// Common dialog to show message with only one button in action.
  static const String messageSingleButton = '/dialog/messageSingleButton';

  /// Common dialog to show question.
  static const String question = '/dialog/question';

  /// The forum's preview of a thread written in the form of the forms plugin.
  static const String formPostPreview = '/dialog/formPostPreview';

  /// Dialog to fill a form of a special thread (the activity's application, its cancel).
  static const String specialThreadForm = '/dialog/specialThreadForm';

  /// Dialog to let user copy contents.
  static const String copyContent = '/dialog/copyContent';

  /// Bottom sheet to let user pick color.
  static const String colorPicker = '/dialog/colorPicker';

  /// Bottom sheet to let user pick emoji.
  static const String emojiPicker = '/dialog/emojiPicker';

  /// Dialog to answer the captcha or the security question the forum asks before taking a post.
  static const String secCheck = '/dialog/secCheck';

  /// Bottom sheet provide options to clear cache.
  static const String clearCache = '/dialog/clearCache';

  /// Dialog to select the duration consider an image cache as outdated.
  static const String autoClearImageCacheDuration = '/dialog/autoClearImageDialogDuration';

  /// Dialog to select how many threads the offline copies are kept for.
  static const String offlineThreadsLimit = '/dialog/offlineThreadsLimit';

  /// Dialog showing the progress of saving the favorites offline or updating the offline copies.
  static const String offlineBatch = '/dialog/offlineBatch';

  /// Box to jump to a thread, forum, user or search by typing (Ctrl+K).
  static const String quickOpen = '/dialog/quickOpen';

  /// Dialog to show help message of thread card.
  static const String threadCardHelp = '/dialog/threadCardHelp';

  /// Dialog to select the app icon.
  static const String selectAppIcon = '/dialog/selectAppIcon';

  /// Dialog to select where the update check asks for the latest version.
  static const String selectUpdateChannel = '/dialog/selectUpdateChannel';

  /// Dialog to select the script Chinese text is shown in.
  static const String selectChineseDisplay = '/dialog/selectChineseDisplay';

  /// Dialog to select when the thread lists show the thumbnails of the threads.
  static const String selectThreadThumbnailMode = '/dialog/selectThreadThumbnailMode';

  /// Dialog to let user select the interaction mode on thread floors.
  static const String selectThreadFloorInteractionMode = '/dialog/selectThreadFloorInteractionMode';

  /// Dialog to select where a thread read before opens from a list.
  static const String selectThreadOpenPosition = '/dialog/selectThreadOpenPosition';

  /// Dialog to edit user profile.
  static const String editUserProfile = '/dialog/editUserProfile';

  /// Dialog asking the optional note of a new favorite.
  static const String favoriteNote = '/dialog/favoriteNote';

  /// Dialog asking the note of a floor bookmark, or removing it.
  static const String floorBookmark = '/dialog/floorBookmark';

  /// Dialog showing a red packet in a thread.
  static const String redPacket = '/dialog/redPacket';

  /// Dialog confirming a pokemon action (release / forget skill / unequip / buy).
  static const String pokemonConfirm = '/dialog/pokemonConfirm';

  /// Dialog inputting pokemon related text (rename or buy quantity).
  static const String pokemonInput = '/dialog/pokemonInput';

  /// Dialog to select when the pictures of the posts load by themselves.
  static const String selectPostImageAutoLoad = '/dialog/selectPostImageAutoLoad';

  /// Dialog to select when the data saver holds the large pictures back.
  static const String selectDataSaverMode = '/dialog/selectDataSaverMode';

  /// Dialog to set the hours of the day the app is dark.
  static const String darkSchedule = '/dialog/darkSchedule';

  /// Dialog to choose the size and the quality images are uploaded with.
  static const String uploadImageOutput = '/dialog/uploadImageOutput';

  /// Dialog to comment on a floor (点评).
  static const String postComment = '/dialog/postComment';

  /// Dialog to delete a comment of a floor.
  static const String postCommentDelete = '/dialog/postCommentDelete';
}

/// Route path for a screen.
final class NestedPath {
  const NestedPath._(this._path, [this._parent]);

  final NestedPath? _parent;

  final String _path;

  /// Page path.
  String get path => _path;

  /// Full path.
  String get fullPath => _parent != null ? '${_parent.fullPath}/$path' : path;
}
