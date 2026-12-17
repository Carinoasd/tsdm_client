part of 'homepage_bloc.dart';

/// Data status of the homepage of the app (the first tab in home).
enum HomepageStatus {
  /// Initial state.
  initial,

  /// Need to login.
  ///
  /// This state should be check first before loading data.
  needLogin,

  /// Loading the page.
  loading,

  /// Load data finished.
  success,

  /// Failed to load data.
  failure
  ;

  /// Is [initial]?
  bool get isInitial => this == HomepageStatus.initial;

  /// Is [needLogin]?
  bool get isNeedLogin => this == HomepageStatus.needLogin;

  /// Is [loading]?
  bool get isLoading => this == HomepageStatus.loading;

  /// Is [success]?
  bool get isSuccess => this == HomepageStatus.success;

  /// Is [failure]?
  bool get isFailed => this == HomepageStatus.failure;
}

/// State of homepage.
@MappableClass()
final class HomepageState with HomepageStateMappable {
  /// Constructor.
  const HomepageState({
    this.status = HomepageStatus.initial,
    this.forumStatus = const ForumStatus.empty(),
    this.loggedUserInfo,
    this.pinnedThreadGroupList = const [],
    this.swiperUrlList = const [],
    this.scrollSwiper = true,
    this.unreadNoticeCount = 0,
    this.hasUnreadMessage = false,
    this.dailyRedPacket,
    this.formHash,
    this.checkingDailyRedPacket = false,
    this.dailyRedPacketCheckFailure,
    this.failure,
    this.savedAt,
    this.refreshFailed = false,
    this.onlineSummary = const [],
    this.online,
  });

  /// Why the homepage failed to load ([HomepageStatus.failure]).
  final LoadFailure? failure;

  /// Loading status.
  final HomepageStatus status;

  /// Forum statistics status.
  final ForumStatus forumStatus;

  /// Current logged user info.
  ///
  /// Be null if no user logged.
  final LoggedUserInfo? loggedUserInfo;

  /// All pinned threads in groups.
  final List<PinnedThreadGroup> pinnedThreadGroupList;

  /// Swiper urls in the homepage.
  final List<SwiperUrl> swiperUrlList;

  /// Flag indicating should let swiper scrolls or not.
  ///
  /// Should only scroll when current screen is home tab.
  final bool scrollSwiper;

  /// Unread notice count shown in the header of the fetched homepage (`提醒(N)`).
  ///
  /// Server side truth at the time the page was fetched, used as a hint for the notification badge.
  final int unreadNoticeCount;

  /// Whether the header of the fetched homepage marks unread personal messages.
  final bool hasUnreadMessage;

  /// Today's daily red packet offered by the forum footer, null when there is none or it was already claimed.
  final DailyRedPacketConfig? dailyRedPacket;

  /// Form hash of the current session found in the homepage, required to claim the daily red packet.
  final String? formHash;

  /// A check of the daily red packet alone ([HomepageDailyRedPacketCheckRequested]) is running; the rest of the page
  /// stays as it is.
  final bool checkingDailyRedPacket;

  /// Why the last check of the daily red packet alone ([HomepageDailyRedPacketCheckRequested]) failed (offline, a
  /// timeout, a rate limit), null while none failed: the page tells the member with a retry, so "no packet now" after
  /// a failed check is not taken for the forum offering none. A new instance per failure; cleared when a check starts.
  final LoadFailure? dailyRedPacketCheckFailure;

  /// When the page shown was saved, null when it is the page fetched now: the homepage saved for the account at the
  /// last start shows at once while the page is asked again (stale-while-revalidate), with nothing to act on that
  /// needs a fresh page (the daily red packet, the form hash).
  final DateTime? savedAt;

  /// Asking the page again failed while the saved page ([savedAt]) shows: it stays, with a retry.
  final bool refreshFailed;

  /// The "在线会员" line of the web page ([parseOnlineSummary]), empty when the page has none and for the structured
  /// answer of the forum's app API, which gives the numbers instead ([online]).
  final List<String> onlineSummary;

  /// The numbers of the "在线会员" line as the structured answer of the forum's app API gives them (plugin 3.8.0,
  /// `online`); null for an older answer, a forum that prints no such line, and the web page ([onlineSummary]). The
  /// homepage asks nothing more for it.
  final HomeOnline? online;
}
