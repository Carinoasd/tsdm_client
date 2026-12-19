import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/blocking/utils/block_filter.dart';
import 'package:tsdm_client/features/blocking/utils/notice_block_filter.dart';
import 'package:tsdm_client/features/exchange_message/repository/exchange_message_repository.dart';
import 'package:tsdm_client/features/home/cubit/home_cubit.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/local_notice/notification_permission_prompt.dart';
import 'package:tsdm_client/features/local_notice/take_back.dart';
import 'package:tsdm_client/features/multi_user/widgets/current_account_avatar.dart';
import 'package:tsdm_client/features/notification/bloc/auto_notification_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/notification_sync_all_cubit.dart';
import 'package:tsdm_client/features/notification/utils/notice_info.dart';
import 'package:tsdm_client/features/notification/utils/notice_page_tab.dart';
import 'package:tsdm_client/features/notification/utils/relative_time.dart';
import 'package:tsdm_client/features/notification/widgets/sync_notice_take_back.dart';
import 'package:tsdm_client/features/root/stream/scroll_to_top_stream.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/routes/search_focus_observer.dart';
import 'package:tsdm_client/shared/models/notification_type.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/retry_button.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/back_to_home_button.dart';
import 'package:tsdm_client/widgets/card/notice_card_v2.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/indicator.dart';
import 'package:universal_html/parsing.dart';

enum _Actions { markAllNoticeAsRead, markAllPersonalMessageAsRead, markAllBroadcastMessageAsRead, syncAllAccounts }

/// Notice page, shows Notice and PrivateMessage of current user.
///
/// The notifications tab of the home shell ([asTab]), and the same page opened above other pages when those cannot be
/// closed to show the tab (`ScreenPaths.rootNotice`). Without an account it says the notifications need a login and
/// offers one.
class NotificationPage extends StatefulWidget {
  /// Constructor.
  const NotificationPage({this.asTab = false, this.tab, super.key});

  /// The page opened above other pages (`ScreenPaths.rootNotice`) on the tab its [query] names ([noticePageTabKey]),
  /// the first tab for none or an unknown one.
  factory NotificationPage.fromQuery(Map<String, String> query) =>
      NotificationPage(tab: NoticePageTab.named(query[noticePageTabKey]));

  /// Shown as the notifications tab of the home shell: the navigation is under it, the page has no "back to the
  /// homepage" button, and a double tap on its tab scrolls the list in view to top.
  final bool asTab;

  /// The tab to open on, asked for by the route of a page opened above other pages (`ScreenPaths.rootNotice`, its
  /// [noticePageTabKey]); null for the one asked for through [noticePageTabRequest], else the first.
  final NoticePageTab? tab;

  @override
  State<NotificationPage> createState() => _NotificationPageState();
}

class _NotificationPageState extends State<NotificationPage> with SingleTickerProviderStateMixin, LoggerMixin {
  late final EasyRefreshController _noticeRefreshController;
  late final EasyRefreshController _personalMessageRefreshController;
  late final EasyRefreshController _broadcastMessageRefreshController;
  late final TabController _tabController;

  /// Scroll controllers of the three tabs, for the double tap on the notifications tab of the navigation.
  final _noticeScrollController = ScrollController();
  final _personalMessageScrollController = ScrollController();
  final _broadcastMessageScrollController = ScrollController();

  /// Double taps on the notifications tab of the navigation, while this page is that tab.
  StreamSubscription<ScrollToTopEvent>? _scrollToTopSub;

  /// Flag indicating only show unread messages or not
  bool onlyShowUnread = false;

  /// What the forum says in place of the private messages when it has them switched off, null while not known or when
  /// they are on.
  String? _pmClosedMessage;
  bool _pmClosedAsked = false;

  /// Ask the private message page once when the list is empty: a forum with private messages off answers it with its own
  /// words ("私信功能尚未开启"), which says more than "no private messages yet".
  ///
  /// Only an extra over the empty list: whatever goes wrong while asking leaves the list as it is. The answer is the
  /// account's that was in use when asked: one coming back after a switch is dropped ([_onAccountChanged]).
  Future<void> _askPmClosedMessage() async {
    final uid = _accountUid;
    try {
      final answer = await getIt.get<NetClientProvider>().get(withTsdmAppJson(personalMessageUrl)).run();
      // The forum often answers JSON as text/html, which arrives as a string.
      final message = switch (tsdmAppAnswerJson(answer.toNullable()?.data)) {
        {'error': 'message', 'message': final String text} when text.trim().isNotEmpty => text.trim(),
        _ => null,
      };
      if (message != null && mounted && uid == _accountUid) {
        setState(() => _pmClosedMessage = message);
      }
    } on Object catch (e, st) {
      warning('failed to ask whether private messages are switched off', e, st);
    }
  }

  /// Text of the search box, empty when not searching.
  String _query = '';

  /// Whether the search box replaces the title.
  bool _searching = false;

  late final TextEditingController _searchController;

  /// Plain text of the notification html bodies already searched, by body.
  final _plainTexts = <String, String>{};

  String _plainTextOf(String html, {bool notice = false}) => _plainTexts.putIfAbsent(
    html,
    () => notice
        ? noticePlainTextOfHtml(html)
        : (parseHtmlDocument('<html><body>$html</body></html>').body?.text ?? html),
  );

  /// Whether one of [texts] contains the search text, ignoring case; the texts are only built while searching.
  bool _matches(Iterable<String?> Function() texts) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) {
      return true;
    }
    return texts().any((e) => e != null && e.toLowerCase().contains(q));
  }

  /// [list] newest first by [timeOf], the order among the same time kept: the day groups need it, and a broadcast
  /// message carries the time it was written, not when it came (#154).
  static List<T> _newestFirst<T>(Iterable<T> list, int Function(T) timeOf) {
    final sorted = list.toList();
    mergeSort<T>(sorted, compare: (a, b) => timeOf(b).compareTo(timeOf(a)));
    return sorted;
  }

  /// One tab of the page: a centered list of the cards built by [itemBuilder] for the notifications at [timestamps]
  /// (seconds, newest first), grouped under "today", "yesterday" and "earlier"; or the empty state saying [empty].
  /// Both keep the pull to refresh.
  Widget _buildTab(
    BuildContext context, {
    required EasyRefreshController controller,
    required ScrollController scrollController,
    required List<int> timestamps,
    required IconData emptyIcon,
    required String empty,
    required IndexedWidgetBuilder itemBuilder,
  }) {
    final tr = context.t;
    // The member's wall clock, like the stored times (see [NotificationTimeOffsets]).
    final uid = context.readOrNull<AuthenticationRepository>()?.currentUser?.uid;
    final now = memberNowOf(notificationCardClock(), NotificationTimeOffsets.of(uid));
    // Rows of the list: a group title (the day) or the index of a card.
    final rows = <Object>[];
    NotificationDay? day;
    for (final (index, timestamp) in timestamps.indexed) {
      final d = notificationDayOf(DateTime.fromMillisecondsSinceEpoch(timestamp * 1000), now);
      if (d != day) {
        rows.add(d);
        day = d;
      }
      rows.add(index);
    }
    return EasyRefresh.builder(
      controller: controller,
      scrollController: scrollController,
      header: const MaterialHeader(),
      onRefresh: _refresh,
      childBuilder: (context, physics) => timestamps.isEmpty
          ? AppScrollableStateView(
              physics: physics,
              child: AppStateView(icon: emptyIcon, message: empty, scrollable: false),
            )
          : AppCenteredList(
              builder: (context, side, _) => ListView.builder(
                controller: scrollController,
                physics: physics,
                padding: side.copyWith(top: 4, bottom: 12).add(context.safePadding()),
                itemCount: rows.length,
                itemBuilder: (context, i) => switch (rows[i]) {
                  final NotificationDay d => AppSectionHeader(
                    notificationDayLabel(tr, d),
                    key: ValueKey('notice-day-${d.name}'),
                    padding: EdgeInsets.only(top: i == 0 ? 4 : 12, bottom: 6, left: 4),
                  ),
                  final int index => Padding(
                    padding: i + 1 < rows.length && rows[i + 1] is int
                        ? const EdgeInsets.only(bottom: appSurfaceGapCompact)
                        : EdgeInsets.zero,
                    child: itemBuilder(context, index),
                  ),
                  _ => const SizedBox.shrink(),
                },
              ),
            ),
    );
  }

  /// The search box in the app bar, filtering the three tabs by the text of the synced notifications.
  // A notice opens its thread or conversation from inside its card: the field gives its focus up when a page opens
  // (SearchFocusObserver), else the way back hands it the focus again and the keyboard comes up over the notices.
  Widget _buildSearchField(BuildContext context) => PageSearchField(
    child: TextField(
      key: const ValueKey('notice-search-field'),
      controller: _searchController,
      autofocus: true,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(hintText: context.t.noticePage.search.hint, border: InputBorder.none),
      onChanged: (v) => setState(() => _query = v),
    ),
  );

  void _toggleSearch() => setState(() {
    _searching = !_searching;
    if (!_searching) {
      _searchController.clear();
      _query = '';
    }
  });

  /// "Unread only" toggle in the app bar, applied to all three tabs.
  ///
  /// It used to take a row of its own above the tabs, mostly empty (feedback 110). Selected, it gets a tonal
  /// background and the filled icon; the tooltip and the semantics name it and tell its state.
  Widget _buildUnreadFilterButton(BuildContext context) {
    final tr = context.t.noticePage;
    final colorScheme = Theme.of(context).colorScheme;
    // Merged so the toggled state belongs to the button's own node (its tooltip is the label).
    return MergeSemantics(
      child: Semantics(
        toggled: onlyShowUnread,
        child: IconButton(
          key: const ValueKey('notice-unread-filter'),
          isSelected: onlyShowUnread,
          icon: const Icon(Icons.mark_email_unread_outlined),
          selectedIcon: const Icon(Icons.mark_email_unread),
          tooltip: '${tr.appBar.unread} · ${tr.appBar.unreadDetail}',
          style: onlyShowUnread
              ? IconButton.styleFrom(
                  backgroundColor: colorScheme.secondaryContainer,
                  foregroundColor: colorScheme.onSecondaryContainer,
                )
              : null,
          onPressed: () => setState(() => onlyShowUnread = !onlyShowUnread),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    // The pull to refresh headers end when [_refresh] is done: the lists stay mounted through a sync.
    _noticeRefreshController = EasyRefreshController(controlFinishLoad: true);
    _personalMessageRefreshController = EasyRefreshController(controlFinishLoad: true);
    _broadcastMessageRefreshController = EasyRefreshController(controlFinishLoad: true);
    // The tab the route asked for, else one asked for before this page was built (the private messages entry of the
    // "me" tab, a tap showing the tab of the home shell on its first visit). An older ask is done with either way.
    final requested = widget.tab ?? noticePageTabRequest.value;
    noticePageTabRequest.value = null;
    _tabController = TabController(vsync: this, length: 3, initialIndex: requested?.index ?? 0);
    noticePageTabRequest.addListener(_onTabRequested);
    if (widget.asTab) {
      _scrollToTopSub = scrollToTopStream.stream.listen(_onScrollToTop);
    }
    _searchController = TextEditingController();
    _accountUid = _uidInUse(context, listen: false);
    _setUpForAccount(_accountUid);
  }

  /// The account the page shows, set up by [_setUpForAccount].
  int? _accountUid;

  /// The account in use: the stored one counts before the homepage verified it, as the navigation shows it.
  int? _uidInUse(BuildContext context, {bool listen = true}) {
    final account = watchCurrentAccount(context, listen: listen);
    if (account != null) {
      return account.user?.uid;
    }
    return context.readOrNull<AuthenticationRepository>()?.currentUser?.uid;
  }

  /// What the page reads for the account [uid]: the time offset its last sync stored, for the relative times, and the
  /// card explaining the notification permission on the first visit with an account (asked once).
  void _setUpForAccount(int? uid) {
    if (uid != null && getIt.isRegistered<StorageProvider>()) {
      unawaited(
        NotificationTimeOffsets.load(getIt.get<StorageProvider>(), uid).then((_) {
          if (mounted) {
            setState(() {});
          }
        }),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await askNotificationPermission(
        context,
        trigger: NotificationPermissionTrigger.noticePage,
        loggedIn: uid != null,
      );
    });
  }

  /// Send the mark as read made by [request] and tell how it went, for "mark all read" and the menu's "mark all ... as
  /// read" alike: said once the marks are written, not before, and a write that failed says so. Once written, the
  /// notifications of the auto sync posted before are taken back, as the page being seen takes them back: what was
  /// posted until now announces what the marks cover; what comes later stays.
  Future<void> _markRead(BuildContext context, NotificationEvent Function(Completer<bool> done) request) async {
    final tr = context.t.noticePage;
    final readAt = DateTime.now();
    final uid = _accountUid;
    final done = Completer<bool>();
    context.read<NotificationBloc>().add(request(done));
    final written = await done.future;
    if (written && uid != null && uid == _accountUid) {
      unawaited(takeBackSyncNotificationsInApp(uid, readAt: readAt));
    }
    if (context.mounted) {
      showSnackBar(context: context, message: written ? tr.markAllReadDone : tr.markAllReadFailed);
    }
  }

  /// Another account is in use: the search, the "unread only" filter and what the forum said about the private
  /// messages ([_pmClosedMessage]) were the previous one's.
  ///
  /// The forum's answer is reset right away, not after the frame: the build that saw the switch shows the empty
  /// private message tab of the new account already, and asks for its answer.
  void _onAccountChanged(int? uid) {
    _accountUid = uid;
    _pmClosedMessage = null;
    _pmClosedAsked = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _query = '';
        onlyShowUnread = false;
      });
      _searchController.clear();
      _setUpForAccount(uid);
    });
  }

  /// Whether this page is the notice page in front: its route the current one, and its ticker on (off while a page
  /// covers it, and for the tab of the home shell while another tab is selected or a page covers the shell).
  bool get _inFront => TickerMode.valuesOf(context).enabled && (ModalRoute.of(context)?.isCurrent ?? true);

  /// Show the tab asked for while this page is built ([noticePageTabRequest]), when this page is the one in front; a
  /// hidden one leaves it to the page in front, or takes it once it comes in front ([didChangeDependencies]).
  void _onTabRequested() {
    final requested = noticePageTabRequest.value;
    if (requested == null || !mounted || !_inFront) {
      return;
    }
    noticePageTabRequest.value = null;
    _tabController.animateTo(requested.index);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // In front again (a page above it closed, its tab of the home shell selected) with a tab asked for meanwhile:
    // shown after the frame that brings it in front.
    if (_inFront && noticePageTabRequest.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onTabRequested());
    }
  }

  /// How long [_refresh] waits for the end of the sync it asked for. The bloc skips a request without a new state (no
  /// account in use for it yet, or the sync it waits for still running after its own 30 seconds), and the pull to
  /// refresh header must end all the same.
  static const _refreshTimeout = Duration(seconds: 30);

  /// Ask for a sync the member started: a pull to refresh (the double tap on the tab included), the refresh key, the
  /// retry of a failed one. Its failure is told, with a retry; a failed automatic sync says nothing.
  ///
  /// Done once the sync asked for ended, or after [_refreshTimeout]: the pull to refresh header ends then, the lists
  /// staying on screen either way.
  Future<void> _refresh() async {
    if (!mounted) {
      return;
    }
    final bloc = context.read<NotificationBloc>();
    bool isLoading(NotificationState s) => s.status == NotificationStatus.loading;
    // A sync ends when the bloc leaves loading. Asked while another one runs (the automatic one, the refresh after a
    // message was sent, a kind marked read), the bloc runs this one after it: the end of the running one is not its
    // own. Listened to before the event is added, so the end cannot be missed; a bloc closed meanwhile ends the stream.
    var loading = isLoading(bloc.state);
    var ends = loading ? 2 : 1;
    final ended = bloc.stream.firstWhere((s) {
      final left = loading && !isLoading(s);
      loading = isLoading(s);
      return left && --ends == 0;
    }, orElse: () => bloc.state);
    bloc.add(const NotificationUpdateAllRequested(bypassGate: true));
    try {
      _tellRefreshEnd(await ended.timeout(_refreshTimeout));
    } on TimeoutException catch (_) {
      // Still loading: the end of that sync answers the member. Otherwise the request was skipped, nothing will.
      if (isLoading(bloc.state)) {
        unawaited(bloc.stream.firstWhere((s) => !isLoading(s), orElse: () => bloc.state).then(_tellRefreshEnd));
      }
    }
  }

  /// The end of a sync the member asked for: a failure is told over the lists, with a retry. The page without them
  /// says it itself.
  void _tellRefreshEnd(NotificationState state) {
    if (!mounted || state.status != NotificationStatus.failure) {
      return;
    }
    if (_showsLists(state, watchCurrentAccount(context, listen: false)?.user?.uid)) {
      // The bloc keeps no reason: the request that failed last tells it.
      showRefreshFailedSnackBar(context, LoadFailure.lastRequest(), onRetry: () => unawaited(_refresh()));
    }
  }

  /// A double tap on the notifications tab of the navigation: the list in view goes to top, or is refreshed when it is
  /// there already, like the other tabs (#99).
  void _onScrollToTop(ScrollToTopEvent event) {
    if (event.tabIndex != HomeTab.notice.index || !mounted) {
      return;
    }
    final (scroll, refresh) = switch (_tabController.index) {
      0 => (_noticeScrollController, _noticeRefreshController),
      1 => (_personalMessageScrollController, _personalMessageRefreshController),
      _ => (_broadcastMessageScrollController, _broadcastMessageRefreshController),
    };
    if (scroll.hasClients && scroll.offset > 0) {
      unawaited(scroll.animateTo(0, duration: duration200, curve: Curves.easeInOut));
    } else if (context.read<NotificationBloc>().state.status != NotificationStatus.loading) {
      // Not while a sync runs: the lists stay on screen then, the refresh would only wait for it.
      unawaited(refresh.callRefresh());
    }
  }

  /// Whether an account is in use: the stored one counts before the homepage verified it, as the "me" tab shows it.
  bool _loggedIn(BuildContext context) {
    final account = watchCurrentAccount(context);
    if (account != null) {
      return account.user != null;
    }
    return context.readOrNull<AuthenticationRepository>()?.currentUser != null;
  }

  /// The page without an account: the notifications need a login.
  Widget _buildGuest(BuildContext context) {
    final tr = context.t.noticePage;
    return Scaffold(
      appBar: AppBar(title: Text(tr.title)),
      body: SafeArea(
        bottom: false,
        child: AppStateView(
          key: const ValueKey('notice-page-guest'),
          icon: Icons.notifications_none_outlined,
          message: tr.guestHint,
          action: FilledButton.icon(
            icon: const Icon(Icons.login_outlined),
            label: Text(context.t.loginPage.login),
            onPressed: () async => context.pushNamed(ScreenPaths.login),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    noticePageTabRequest.removeListener(_onTabRequested);
    unawaited(_scrollToTopSub?.cancel());
    _noticeRefreshController.dispose();
    _personalMessageRefreshController.dispose();
    _broadcastMessageRefreshController.dispose();
    _noticeScrollController.dispose();
    _personalMessageScrollController.dispose();
    _broadcastMessageScrollController.dispose();
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uid = _uidInUse(context);
    if (uid != _accountUid) {
      _onAccountChanged(uid);
    }
    if (!_loggedIn(context)) {
      return _buildGuest(context);
    }
    // Back closes the search first, before the tab goes back to the homepage or the page closes.
    return BackButtonListener(
      onBackButtonPressed: () async {
        if (!_searching) {
          return false;
        }
        _toggleSearch();
        return true;
      },
      child: KeyboardPageActions(
        active: TickerMode.valuesOf(context).enabled,
        onRefresh: () => unawaited(_refresh()),
        child: SyncNoticeTakeBack(uid: uid, child: _buildPage(context)),
      ),
    );
  }

  /// Whether the page lists [state] while the account [inUse] is in use.
  ///
  /// The lists of the account in use stay on screen whatever the status: while a sync runs (the automatic one every
  /// few minutes among them) and after one failed, as they were stored. A spinner in their place would scroll every
  /// tab back to top at each sync, and the retry view would hide them offline. Lists of another account (switched,
  /// the new account's not in yet) are never shown; without lists yet (no owner: the first load, its failure) only a
  /// success shows the tabs.
  static bool _showsLists(NotificationState state, int? inUse) => switch (state.ownerUid) {
    null => state.status == NotificationStatus.success,
    final owner => inUse == null || owner == inUse,
  };

  Widget _buildPage(BuildContext context) {
    final tr = context.t.noticePage;
    return BlocListener<NotificationBloc, NotificationState>(
      listener: (context, state) {
        final inUse = watchCurrentAccount(context, listen: false)?.user?.uid;
        if (state.status == NotificationStatus.success &&
            (state.ownerUid == null || inUse == null || state.ownerUid == inUse)) {
          final blocked = currentBlockList(context, listen: false);
          final n = state.noticeList.where((e) => !e.alreadyRead && !isBlockedNoticeAuthor(e.authorId, blocked)).length;
          // Conversations with locally blocked users stay listed below but are muted: they do not count in the badge.
          final pm = state.personalMessageList
              .where((e) => !e.alreadyRead && !isMutedPersonalMessagePeer(e.peerUid, blocked))
              .length;
          final bm = state.broadcastMessageList.where((e) => !e.alreadyRead).length;
          context.read<NotificationStateCubit>().setAll(
            noticeCount: n,
            personalMessageCount: pm,
            broadcastMessageCount: bm,
          );
        }
      },
      child: BlocBuilder<NotificationBloc, NotificationState>(
        builder: (context, state) {
          // Lists of another account than the one in use (switched, the new account's lists not in yet) are never
          // shown: the page waits for them.
          final inUse = watchCurrentAccount(context)?.user?.uid;
          final foreign = state.ownerUid != null && inUse != null && state.ownerUid != inUse;
          final listsShown = _showsLists(state, inUse);
          // Notices of locally blocked users stay stored (and keep their read state) but are not listed.
          final blocked = currentBlockList(context);
          final noticeList = state.noticeList.where((e) => !isBlockedNoticeAuthor(e.authorId, blocked));
          final (n, pm, bm) = switch (onlyShowUnread) {
            true => (
              noticeList.where((e) => !e.alreadyRead),
              state.personalMessageList.where((e) => !e.alreadyRead),
              state.broadcastMessageList.where((e) => !e.alreadyRead),
            ),
            false => (noticeList, state.personalMessageList, state.broadcastMessageList),
          };
          // The search filters by what the cards show: the text of a notice and its author, the peer and the summary
          // of a conversation, the summary of a broadcast message.
          final shownNotices = _newestFirst(
            n.where((e) => _matches(() => [_plainTextOf(e.data, notice: true), e.author])),
            (e) => e.timestamp,
          );
          final shownPms = _newestFirst(
            pm.where((e) => _matches(() => [e.peerUsername, _plainTextOf(e.data)])),
            (e) => e.timestamp,
          );
          final shownBms = _newestFirst(bm.where((e) => _matches(() => [_plainTextOf(e.data)])), (e) => e.timestamp);
          final emptyTr = tr.empty;
          String emptyOf(String all, String unread) =>
              _query.trim().isNotEmpty ? emptyTr.search(keyword: _query.trim()) : (onlyShowUnread ? unread : all);

          // Unread counters on the tabs: same rules as the badge above (muted conversations are not counted), and
          // only for the kinds whose unread badge is enabled in settings.
          // Settings are only read once there is something to count, like the cards do.
          final settings = listsShown ? getIt.get<SettingsRepository>().currentSettings : null;
          final unreadCounts = settings != null
              ? (
                  settings.showUnreadNoticeBadge ? noticeList.where((e) => !e.alreadyRead).length : 0,
                  settings.showUnreadPersonalMessageBadge
                      ? state.personalMessageList
                            .where((e) => !e.alreadyRead && !isMutedPersonalMessagePeer(e.peerUid, blocked))
                            .length
                      : 0,
                  settings.showUnreadBroadcastMessageBadge
                      ? state.broadcastMessageList.where((e) => !e.alreadyRead).length
                      : 0,
                )
              : (0, 0, 0);

          final body = switch (state.status) {
            _ when foreign => const CenteredCircularIndicator(),
            _ when listsShown => TabBarView(
              controller: _tabController,
              children: [
                _buildTab(
                  context,
                  controller: _noticeRefreshController,
                  scrollController: _noticeScrollController,
                  timestamps: shownNotices.map((e) => e.timestamp).toList(),
                  emptyIcon: Icons.notifications_none_outlined,
                  empty: emptyOf(emptyTr.notice, emptyTr.unreadNotice),
                  itemBuilder: (_, idx) =>
                      NoticeCardV2(key: ValueKey('NOTICE_${shownNotices[idx].id}'), shownNotices[idx]),
                ),
                _buildTab(
                  context,
                  controller: _personalMessageRefreshController,
                  scrollController: _personalMessageScrollController,
                  timestamps: shownPms.map((e) => e.timestamp).toList(),
                  emptyIcon: Icons.forum_outlined,
                  empty: () {
                    final text = emptyOf(emptyTr.personalMessage, emptyTr.unreadPersonalMessage);
                    if (shownPms.isNotEmpty || _query.trim().isNotEmpty || onlyShowUnread) {
                      return text;
                    }
                    // Asked once, with the lists of a sync that succeeded: asked offline, while the lists of a failed
                    // sync show, the answer would be lost for good.
                    if (!_pmClosedAsked && state.status == NotificationStatus.success) {
                      _pmClosedAsked = true;
                      unawaited(Future.microtask(_askPmClosedMessage));
                    }
                    return _pmClosedMessage ?? text;
                  }(),
                  itemBuilder: (_, idx) =>
                      PersonalMessageCardV2(key: ValueKey('PM_${shownPms[idx].timestamp}'), shownPms[idx]),
                ),
                _buildTab(
                  context,
                  controller: _broadcastMessageRefreshController,
                  scrollController: _broadcastMessageScrollController,
                  timestamps: shownBms.map((e) => e.timestamp).toList(),
                  emptyIcon: Icons.campaign_outlined,
                  empty: emptyOf(emptyTr.broadcastMessage, emptyTr.unreadBroadcastMessage),
                  itemBuilder: (_, idx) =>
                      BroadcastMessageCardV2(key: ValueKey('BM_${shownBms[idx].pmid}'), shownBms[idx]),
                ),
              ],
            ),
            NotificationStatus.failure => buildRetryButton(
              context,
              () => context.read<NotificationBloc>().add(const NotificationUpdateAllRequested(bypassGate: true)),
            ),
            // No lists yet: the first load.
            _ => const CenteredCircularIndicator(),
          };
          return Scaffold(
            appBar: AppBar(
              title: _searching ? _buildSearchField(context) : Text(tr.title),
              actions: [
                // The exchange messages of the forum's exchange plugin (plugin 4.3.0): their own pages, with the
                // number `notify` told.
                if (listsShown && !_searching)
                  ValueListenableBuilder(
                    valueListenable: TsdmAppApi.pluginInfo,
                    builder: (context, _, _) => !TsdmAppApi.knowsExchangeMessages
                        ? const SizedBox.shrink()
                        : ValueListenableBuilder(
                            valueListenable: ExchangeCountsStore.latest,
                            builder: (context, _, _) {
                              // The number of the forum's navigation bar: the four counts added up.
                              final unread = ExchangeCountsStore.totalOf(inUse);
                              return IconButton(
                                key: const ValueKey('notice-exchange-messages'),
                                icon: Badge(
                                  isLabelVisible: unread > 0,
                                  label: Text('$unread'),
                                  child: const Icon(Icons.swap_horiz_outlined),
                                ),
                                tooltip: context.t.exchangeMessage.title,
                                onPressed: () async => context.pushNamed(ScreenPaths.exchangeMessages),
                              );
                            },
                          ),
                  ),
                if (listsShown)
                  IconButton(
                    key: const ValueKey('notice-search'),
                    icon: Icon(_searching ? Icons.close : Icons.search_outlined),
                    tooltip: _searching ? tr.search.close : tr.search.tooltip,
                    onPressed: _toggleSearch,
                  ),
                if (listsShown && !_searching) _buildUnreadFilterButton(context),
                if (listsShown && !_searching)
                  IconButton(
                    key: const ValueKey('notice-mark-all-read'),
                    icon: const Icon(Icons.done_all_outlined),
                    tooltip: tr.markAllRead,
                    onPressed: () async => _markRead(context, (done) => NotificationMarkAllReadRequested(done: done)),
                  ),
                // The tab has the navigation under it: the homepage is one tap away there.
                if (!_searching && !widget.asTab) const BackToHomeButton(),
                if (!_searching)
                  IconButton(
                    icon: const Icon(Icons.block_outlined),
                    tooltip: context.t.userBlock.manageEntry,
                    onPressed: () async => context.pushNamed(ScreenPaths.userBlock),
                  ),
                PopupMenuButton<_Actions>(
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: _Actions.markAllNoticeAsRead,
                      child: Row(
                        children: [
                          const Icon(Icons.notifications_paused_outlined),
                          sizedBoxPopupMenuItemIconSpacing,
                          Text(tr.cardMenu.markAllNoticeAsRead),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: _Actions.markAllPersonalMessageAsRead,
                      child: Row(
                        children: [
                          const Icon(Icons.notifications_active_outlined),
                          sizedBoxPopupMenuItemIconSpacing,
                          Text(tr.cardMenu.markAllPersonalMessageAsRead),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: _Actions.markAllBroadcastMessageAsRead,
                      child: Row(
                        children: [
                          const Icon(Icons.notification_important_outlined),
                          sizedBoxPopupMenuItemIconSpacing,
                          Text(tr.cardMenu.markAllBroadcastMessageAsRead),
                        ],
                      ),
                    ),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: _Actions.syncAllAccounts,
                      child: Row(
                        children: [
                          const Icon(Icons.sync_outlined),
                          sizedBoxPopupMenuItemIconSpacing,
                          Text(tr.syncAllPage.title),
                        ],
                      ),
                    ),
                  ],
                  onSelected: (value) async {
                    if (value == _Actions.syncAllAccounts) {
                      // Starting while a run is in progress is a no-op, the page then shows that run.
                      unawaited(context.read<NotificationSyncAllCubit>().start());
                      await context.pushNamed(ScreenPaths.notificationSyncAll);
                      return;
                    }
                    final noticeType = switch (value) {
                      _Actions.markAllNoticeAsRead => NotificationType.notice,
                      _Actions.markAllPersonalMessageAsRead => NotificationType.personalMessage,
                      _Actions.markAllBroadcastMessageAsRead => NotificationType.broadcastMessage,
                      _Actions.syncAllAccounts => throw StateError('unreachable'),
                    };

                    await _markRead(
                      context,
                      (done) => NotificationMarkTypeReadRequested(markType: noticeType, markAsRead: true, done: done),
                    );
                  },
                ),
              ],
              bottom: _PreferredSizeComponentBottom(_tabController, unreadCounts),
            ),
            body: SafeArea(bottom: false, child: body),
          );
        },
      ),
    );
  }
}

/// Composition of [TabBar] and [LinearProgressIndicator].
class _PreferredSizeComponentBottom extends StatelessWidget implements PreferredSizeWidget {
  const _PreferredSizeComponentBottom(this.tabController, this.unreadCounts);

  final TabController tabController;

  /// Unread notices, personal messages and broadcast messages shown next to the tab titles, 0 to hide.
  final (int, int, int) unreadCounts;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.noticePage;
    final (n, pm, bm) = unreadCounts;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        BlocBuilder<AutoNotificationCubit, AutoNoticeState>(
          builder: (context, state) {
            return switch (state) {
              AutoNoticeStateStopped() => sizedBoxW2H2,
              AutoNoticeStateTicking(:final total, :final remain) => LinearProgressIndicator(
                value: math.max(1 - remain.inSeconds / total.inSeconds, 0),
                minHeight: 2,
              ),
              AutoNoticeStatePending() => const LinearProgressIndicator(minHeight: 2),
              AutoNoticeStatePaused(:final total, :final remain) => LinearProgressIndicator(
                value: math.max(1 - remain.inSeconds / total.inSeconds, 0),
                minHeight: 2,
                color: Theme.of(context).colorScheme.outline,
              ),
            };
          },
        ),
        TabBar(
          controller: tabController,
          tabs: [
            Tab(child: _TabLabel(tr.noticeTab.title, n)),
            Tab(child: _TabLabel(tr.privateMessageTab.title, pm)),
            Tab(child: _TabLabel(tr.broadcastMessageTab.title, bm)),
          ],
        ),
      ],
    );
  }

  /// Composed of [TabBar] height and [LinearProgressIndicator] height.
  @override
  Size get preferredSize => const Size.fromHeight(46 + 2);
}

/// Title of a tab with the number of unread items, if any.
class _TabLabel extends StatelessWidget {
  const _TabLabel(this.title, this.unread);

  final String title;

  final int unread;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
        if (unread > 0) ...[
          sizedBoxW4H4,
          DecoratedBox(
            decoration: BoxDecoration(color: colorScheme.primary, borderRadius: BorderRadius.circular(appInnerRadius)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              child: Text(
                unread > 99 ? '99+' : '$unread',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colorScheme.onPrimary),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
