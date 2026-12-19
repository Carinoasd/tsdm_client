import 'dart:async';
import 'dart:math' as math;

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/blocking/utils/block_filter.dart';
import 'package:tsdm_client/features/checkin/bloc/checkin_bloc.dart';
import 'package:tsdm_client/features/checkin/widgets/checkin_button.dart';
import 'package:tsdm_client/features/forum/widgets/frequent_forums_bar.dart';
import 'package:tsdm_client/features/home/cubit/home_cubit.dart';
import 'package:tsdm_client/features/homepage/bloc/homepage_bloc.dart';
import 'package:tsdm_client/features/homepage/models/home_block.dart';
import 'package:tsdm_client/features/homepage/models/models.dart';
import 'package:tsdm_client/features/homepage/repository/guide_feed.dart';
import 'package:tsdm_client/features/homepage/widgets/guest_home.dart';
import 'package:tsdm_client/features/homepage/widgets/guide_section.dart';
import 'package:tsdm_client/features/homepage/widgets/home_dashboard.dart';
import 'package:tsdm_client/features/homepage/widgets/user_operation_dialog.dart';
import 'package:tsdm_client/features/homepage/widgets/widgets.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/profile/bloc/current_title_cubit.dart';
import 'package:tsdm_client/features/profile/repository/profile_repository.dart';
import 'package:tsdm_client/features/quick_open/view/quick_open_dialog.dart';
import 'package:tsdm_client/features/root/stream/scroll_to_top_stream.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/widgets/support_development_dialog.dart';
import 'package:tsdm_client/features/update/widgets/whats_new_banner.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/repositories/forum_home_repository/forum_home_repository.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/widgets/card/forum_card.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/heroes.dart';
import 'package:tsdm_client/widgets/scroll_travel.dart';

const _showFabOffset = 100;

/// Widest the homepage content grows; wider windows center it.
const _maxContentWidth = 1320.0;

/// Content width from which the side column appears.
const _wideLayoutWidth = 960.0;

/// Content width from which statistics and support sit side by side.
const _mediumLayoutWidth = 600.0;

/// Width of the side column in the wide layout.
const _railWidth = 320.0;

/// Width an app bar action takes at most: an [IconButton] with its padding.
const _appBarActionWidth = 48.0;

/// Room the app bar keeps for its title at text scale 1: the spacing on both sides of it and a short title.
const _appBarTitleRoom = 96.0;

/// Gap after the last app bar action.
const _appBarEndGap = 4.0;

/// An app bar entry of the homepage that goes into the overflow menu when the bar is too narrow for it.
typedef _BarEntry = ({IconData icon, String label, Future<void> Function() onPressed});

/// Arrangement of the homepage cards.
enum HomeLayout {
  /// One column, phone cards.
  compact,

  /// One column, statistics and support side by side.
  medium,

  /// Threads with a side column.
  wide,
}

/// Arrangement of the homepage in a content area [width] wide on [platform] (`Theme.of(context).platform`).
///
/// Phones keep the compact layout at any width: a landscape phone (feedback 111) is not a wide window, its greeting
/// card would grow a huge title badge and stack the day's actions oddly. Like the forum lists
/// ([forumCardListIsDesktop]), only desktop platforms get the medium and wide layouts.
HomeLayout homeLayoutFor(double width, TargetPlatform platform) {
  if (!forumCardListIsDesktop(platform)) {
    return HomeLayout.compact;
  }
  return width >= _wideLayoutWidth
      ? HomeLayout.wide
      : width >= _mediumLayoutWidth
      ? HomeLayout.medium
      : HomeLayout.compact;
}

/// Homepage page.
///
/// Be stateful because scrollable.
///
/// This page is in the Homepage of the app, already wrapped in a [Scaffold].
class HomepagePage extends StatefulWidget {
  /// Constructor.
  const HomepagePage({super.key});

  @override
  State<HomepagePage> createState() => _HomepagePageState();
}

class _HomepagePageState extends State<HomepagePage> {
  final _scrollController = ScrollController();
  final _refreshController = EasyRefreshController(controlFinishRefresh: true);
  late final StreamSubscription<ScrollToTopEvent> _scrollToTopSub;

  bool _fabVisible = false;

  /// How far the page scrolled since it last turned, for [_fabVisible].
  final _fabTravel = ScrollTravel();

  // 状态缓存：initState 里的双击事件监听拿不到 build 中创建的 HomepageBloc，靠 BlocListener 更新
  HomepageStatus _lastStatus = HomepageStatus.initial;

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) {
      return false;
    }
    // Near the top there is nothing to go back to. Farther down the button comes once the page scrolled up some way
    // and goes once scrolled down as far, so a flaky touch does not show and hide it at every turn (ScrollTravel).
    if (notification.metrics.pixels <= _showFabOffset) {
      _fabTravel.reset();
      if (_fabVisible) {
        setState(() => _fabVisible = false);
      }
      return false;
    }
    switch (_fabTravel.onNotification(notification)) {
      case ScrollTravelDirection.up when !_fabVisible:
        setState(() => _fabVisible = true);
      case ScrollTravelDirection.down when _fabVisible:
        setState(() => _fabVisible = false);
      case _:
        break;
    }
    return false;
  }

  Widget? _buildFloatingActionButton(BuildContext context, HomepageState state) {
    // The page of a guest scrolls as well.
    final scrolls = state.status == HomepageStatus.success || state.status == HomepageStatus.needLogin;
    if (!scrolls || !_fabVisible) {
      return null;
    }
    return FloatingActionButton(
      onPressed: () async => _scrollController.animateTo(0, duration: duration200, curve: Curves.easeInOut),
      child: const Icon(Symbols.arrow_upward_rounded),
    );
  }

  /// The stored layout of the homepage blocks; the default without settings (tests). Rebuilds when it changes.
  String _homeLayoutRaw(BuildContext context) => context.readOrNull<SettingsBloc>() == null
      ? ''
      : context.select<SettingsBloc, String>((b) => b.state.settingsMap.homeLayout);

  /// Pull to refresh: the homepage, and the title badge of the current account with it.
  void _refresh(BuildContext context) {
    context.read<HomepageBloc>().add(HomepageRefreshRequested());
    final currentTitle = context.readOrNull<CurrentTitleCubit>();
    if (currentTitle != null) {
      unawaited(currentTitle.ensureLoaded(force: true));
    }
  }

  /// Tell the member the check of the daily red packet alone failed ([failure]), with a retry that checks again.
  void _showDailyRedPacketCheckFailed(BuildContext context, LoadFailure failure) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    final bloc = context.read<HomepageBloc>();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(context.t.homepage.dailyRedPacketCheckFailed(reason: failureReason(context, failure))),
          action: SnackBarAction(
            label: context.t.general.retry,
            // The snack bar may outlive the page (and its bloc).
            onPressed: () {
              if (!bloc.isClosed) {
                bloc.add(const HomepageDailyRedPacketCheckRequested());
              }
            },
          ),
          persist: false,
        ),
      );
  }

  /// The loaded homepage, arranged for the available [width].
  ///
  /// * Wide: threads on the left, statistics, tools and the support entry in a side column.
  /// * Medium: one column, statistics and support side by side above the threads.
  /// * Compact: one column; the greeting carries the day's actions and the today count, the short support entry sits
  ///   right under it, the threads come next (the pinned groups as tabs of one card, [PinTabSection], then the guide)
  ///   and the utility cards follow them, so no tall card pushes the threads down.
  Widget _buildDashboard(BuildContext context, HomepageState state, double width, HomeBlockLayout blockLayout) {
    final layout = homeLayoutFor(width, Theme.of(context).platform);
    final hasStatus = state.forumStatus != const ForumStatus.empty();
    final greeting = HomeGreetingCard(
      username: state.loggedUserInfo?.username ?? '',
      uid: context.read<AuthenticationRepository>().currentUser?.uid,
      forumStatus: state.forumStatus,
      dailyRedPacket: state.dailyRedPacket,
      formHash: state.formHash,
      compact: layout == HomeLayout.compact,
      // The red packet entry checks the packet alone: tapping it used to reload the whole homepage (feedback 110).
      // Pull to refresh stays the way to reload everything.
      onCheckDailyRedPacket: () => context.read<HomepageBloc>().add(const HomepageDailyRedPacketCheckRequested()),
      checkingDailyRedPacket: state.checkingDailyRedPacket,
    );
    // The swiper block of the forum homepage is gone since Discuz! X5; kept in case it comes back.
    final swiper = state.swiperUrlList.isEmpty
        ? null
        : WelcomeSection(
            forumStatus: state.forumStatus,
            loggedUserInfo: state.loggedUserInfo,
            swiperUrlList: state.swiperUrlList,
          );
    // Phones list the pinned groups as tabs of one card instead of one tall card each.
    final pinned = state.pinnedThreadGroupList.isEmpty
        ? null
        : layout == HomeLayout.compact
        ? PinTabSection(state.pinnedThreadGroupList)
        : PinSection(state.pinnedThreadGroupList);
    // The guide owns the fetch of the guide index page. It keeps its place in the tree (first child of the main
    // column's Expanded, found by key among its siblings) in every layout, so a window resize or a rotation moves the
    // loaded guide instead of fetching it again. Keyed by the account too: the page saved for an account shows at once
    // after a switch, and the guide of the previous one must not stay in it.
    final guide = GuideSection(key: ValueKey('homepage-guide-${state.loggedUserInfo?.username}'));
    const support = HomeSupportCard();

    List<Widget> spaced(List<Widget?> children, double gap) => [
      for (final (i, child) in children.whereType<Widget>().indexed) ...[if (i > 0) SizedBox(height: gap), child],
    ];

    final tools = HomeToolsCard(columns: layout == HomeLayout.medium ? 4 : 2);
    final widgets = <HomeBlock, Widget?>{
      HomeBlock.greeting: greeting,
      HomeBlock.support: support,
      // The swiper goes with the pinned threads.
      HomeBlock.pinned: swiper == null || pinned == null
          ? swiper ?? pinned
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: spaced([swiper, pinned], layout == HomeLayout.compact ? 12.0 : 16.0),
            ),
      HomeBlock.guide: guide,
      HomeBlock.stats: hasStatus ? HomeForumStatsCard(state.forumStatus) : null,
      HomeBlock.tools: tools,
      HomeBlock.online: HomeOnlineCard(summary: state.onlineSummary, online: state.online),
    };
    final gap = layout == HomeLayout.compact ? 12.0 : 16.0;

    // Statistics and support side by side when the order puts them next to each other (medium layout).
    List<Widget?> sequence(List<HomeBlock> blocks) {
      final result = <Widget?>[];
      for (var i = 0; i < blocks.length; i++) {
        final block = blocks[i];
        final next = i + 1 < blocks.length ? blocks[i + 1] : null;
        final pair =
            layout == HomeLayout.medium &&
            next != null &&
            {block, next}.containsAll(const [HomeBlock.stats, HomeBlock.support]) &&
            widgets[HomeBlock.stats] != null;
        if (pair) {
          result.add(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: widgets[block] ?? const SizedBox.shrink()),
                const SizedBox(width: 16),
                Expanded(child: widgets[next] ?? const SizedBox.shrink()),
              ],
            ),
          );
          i++;
        } else {
          result.add(widgets[block]);
        }
      }
      return result;
    }

    // Until the blocks are moved, each layout keeps the order it always had; hidden blocks only drop out of it.
    final order = [
      for (final block
          in blockLayout.isDefaultOrder
              ? switch (layout) {
                  HomeLayout.wide => const [
                    HomeBlock.greeting,
                    HomeBlock.pinned,
                    HomeBlock.guide,
                    HomeBlock.stats,
                    HomeBlock.tools,
                    HomeBlock.support,
                    HomeBlock.online,
                  ],
                  HomeLayout.medium => const [
                    HomeBlock.greeting,
                    HomeBlock.stats,
                    HomeBlock.support,
                    HomeBlock.pinned,
                    HomeBlock.guide,
                    HomeBlock.tools,
                    HomeBlock.online,
                  ],
                  HomeLayout.compact => HomeBlock.values,
                }
              : blockLayout.order)
        if (blockLayout.isVisible(block)) block,
    ];
    // The side column of the wide layout takes statistics, tools and the support entry.
    const railBlocks = {HomeBlock.stats, HomeBlock.tools, HomeBlock.support};
    var main = sequence([
      for (final block in order)
        if (layout != HomeLayout.wide || !railBlocks.contains(block)) block,
    ]);
    var rail = layout == HomeLayout.wide
        ? sequence([
            for (final block in order)
              if (railBlocks.contains(block)) block,
          ])
        : null;
    // Nothing left for the main column: the side blocks take its place instead of hugging the right edge.
    if (rail != null && main.whereType<Widget>().isEmpty) {
      (main, rail) = (rail, null);
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(main, gap)),
        ),
        if (rail != null && rail.whereType<Widget>().isNotEmpty) ...[
          const SizedBox(width: 24),
          SizedBox(
            width: _railWidth,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(rail, gap)),
          ),
        ],
      ],
    );
  }

  /// The homepage without an account: what a login adds (with the login), the support entry, the forums and the guide,
  /// all of them public; arranged for [width] like the page of an account ([homeLayoutFor]).
  Widget _buildGuestDashboard(BuildContext context, double width) {
    final layout = homeLayoutFor(width, Theme.of(context).platform);
    final login = HomeGuestCard(compact: layout == HomeLayout.compact);
    const support = HomeSupportCard();
    const forums = HomeForumEntriesCard();
    const guide = GuideSection(key: ValueKey('homepage-guest-guide'));
    final gap = layout == HomeLayout.compact ? 12.0 : 16.0;
    List<Widget> spaced(List<Widget> children) => [
      for (final (i, child) in children.indexed) ...[if (i > 0) SizedBox(height: gap), child],
    ];
    if (layout != HomeLayout.wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: spaced([login, support, forums, guide]),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([login, forums, guide])),
        ),
        const SizedBox(width: 24),
        const SizedBox(width: _railWidth, child: support),
      ],
    );
  }

  /// [_buildGuestDashboard] in the scroll view of the page, with its pull to refresh.
  Widget _buildGuest(BuildContext context) => EasyRefresh.builder(
    key: const ValueKey('guest'),
    scrollController: _scrollController,
    controller: _refreshController,
    header: const MaterialHeader(),
    onRefresh: () => context.read<HomepageBloc>().add(HomepageRefreshRequested()),
    childBuilder: (context, physics) => LayoutBuilder(
      builder: (context, constraints) => ListView(
        physics: physics,
        controller: _scrollController,
        padding: edgeInsetsL12T12R12.add(context.safePadding()),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _maxContentWidth),
              child: const WhatsNewBanner(),
            ),
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _maxContentWidth),
              child: _buildGuestDashboard(context, math.min(constraints.maxWidth - 24, _maxContentWidth)),
            ),
          ),
        ],
      ),
    ),
  );

  /// Actions of the homepage app bar, [width] wide.
  ///
  /// Search, the check-in of a failed load and the account always stay in the bar; the notifications are a tab of the
  /// navigation, with their unread count, and have no button here any more. The pokemon
  /// centre, the activities of a failed load and the support entry go into a "more" menu, in this order, when the bar
  /// would leave its title too little room (a 320dp phone, large text); a 360dp phone keeps them all in the bar. The
  /// menu takes the place of at least two of them, otherwise it saves nothing.
  List<Widget> _buildAppBarActions(BuildContext context, HomepageState state, double width) {
    final username = state.loggedUserInfo?.username;
    final avatarUrl = state.loggedUserInfo?.avatarUrl;

    // Check-in, the daily red packet and activities moved into the greeting card of the loaded page. Only a
    // failed load, which has no greeting card, keeps them reachable here. While the page loads or refreshes
    // the bar stays as it is around it (search, and the account actions once known) instead of flashing the
    // old activity entry for the length of the refresh (feedback 110).
    final showDailyActionsInBar = state.status == HomepageStatus.failure;

    final activities = (
      icon: Symbols.event_rounded,
      label: context.t.activitiesPage.title,
      onPressed: () async => context.pushNamed<void>(ScreenPaths.activities),
    );
    final pokemon = (
      icon: Icons.catching_pokemon,
      label: context.t.pokemon.title,
      onPressed: () async => context.pushNamed<void>(ScreenPaths.pokemon),
    );
    final support = (
      icon: Symbols.favorite_rounded,
      label: context.t.aboutPage.supportDevelopment,
      onPressed: () async => showDialog<void>(context: context, builder: (_) => const SupportDevelopmentDialog()),
    );

    final foldable = [if (username != null) pokemon, if (showDailyActionsInBar) activities, support];
    final fixedCount = 1 + (username == null ? 0 : (showDailyActionsInBar ? 2 : 1));
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final slots = ((width - _appBarTitleRoom * textScale - _appBarEndGap) / _appBarActionWidth).floor();
    final missing = fixedCount + foldable.length - slots;
    final folded = missing > 0 ? foldable.take(math.min(foldable.length, missing + 1)).toList() : const <_BarEntry>[];

    Widget? button(_BarEntry entry) => folded.contains(entry)
        ? null
        : IconButton(icon: Icon(entry.icon), tooltip: entry.label, onPressed: entry.onPressed);

    return [
      if (showDailyActionsInBar) ?button(activities),
      // A tap searches the forum; a long press opens the quick open box (forums, threads read or put aside, floors
      // bookmarked, users), which a phone has no key for. The tooltip is shown on hover only: its own long press
      // would take this one.
      Tooltip(
        message: context.t.searchPage.title,
        triggerMode: TooltipTriggerMode.manual,
        excludeFromSemantics: true,
        // One node for a screen reader: the button, named, with what its long press does.
        child: MergeSemantics(
          child: Semantics(
            label: context.t.searchPage.title,
            onLongPressHint: context.t.quickOpen.title,
            child: IconButton(
              key: const ValueKey('home-search'),
              icon: const Icon(Symbols.search_rounded),
              onPressed: () async => context.pushNamed(ScreenPaths.search),
              onLongPress: () async => showQuickOpenDialog(context),
            ),
          ),
        ),
      ),
      ?button(support),
      if (username != null) ...[
        if (showDailyActionsInBar) const CheckinButton(enableSnackBar: true),
        ?button(pokemon),
        IconButton(
          icon: SizedBox(
            width: 32,
            height: 32,
            child: HeroUserAvatar(username: username, avatarUrl: avatarUrl, heroTag: username),
          ),
          tooltip: context.t.homepage.showMoreUserOperationsTip,
          onPressed: () async => showHeroDialog(
            context,
            (context, _, _) => UserOperationDialog(
              username: username,
              avatarUrl: avatarUrl,
              heroTag: username,
              latestThreadUrl: state.loggedUserInfo?.relatedLinkPairList.lastOrNull?.$2,
            ),
          ),
        ),
      ],
      if (folded.isNotEmpty)
        PopupMenuButton<_BarEntry>(
          key: const ValueKey('homepage-app-bar-more'),
          tooltip: context.t.general.more,
          onSelected: (entry) async => entry.onPressed(),
          itemBuilder: (_) => [
            for (final entry in folded)
              PopupMenuItem(
                value: entry,
                child: Row(
                  children: [
                    Icon(entry.icon),
                    sizedBoxW12H12,
                    Flexible(child: Text(entry.label)),
                  ],
                ),
              ),
          ],
        ),
      const SizedBox(width: _appBarEndGap),
    ];
  }

  @override
  void initState() {
    super.initState();
    _scrollToTopSub = scrollToTopStream.stream.listen((event) {
      if (event.tabIndex != 0 || !mounted || !_scrollController.hasClients) {
        return;
      }
      if (_scrollController.offset > 0) {
        unawaited(_scrollController.animateTo(0, duration: duration200, curve: Curves.easeInOut));
      } else if (_lastStatus == HomepageStatus.success) {
        // 已在顶部时双击：触发下拉刷新 (#99)
        unawaited(_refreshController.callRefresh());
      }
    });
  }

  @override
  void dispose() {
    unawaited(_scrollToTopSub.cancel());
    _scrollController.dispose();
    _refreshController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settingsBloc = context.readOrNull<SettingsBloc>();
    return BlocProvider(
      create: (context) => HomepageBloc(
        authenticationRepository: RepositoryProvider.of<AuthenticationRepository>(context),
        forumHomeRepository: RepositoryProvider.of<ForumHomeRepository>(context),
        profileRepository: RepositoryProvider.of<ProfileRepository>(context),
        guideFeed: context.readOrNull<GuideFeed>(),
        // A hidden guide is not asked for.
        guideWanted: () =>
            settingsBloc == null ||
            HomeBlockLayout.parse(settingsBloc.state.settingsMap.homeLayout).isVisible(HomeBlock.guide),
      )..add(HomepageLoadRequested()),
      child: MultiBlocListener(
        listeners: [
          BlocListener<HomepageBloc, HomepageState>(listener: (context, state) => _lastStatus = state.status),
          BlocListener<HomeCubit, HomeState>(
            listener: (context, state) {
              if (state.inHome ?? false) {
                context.read<HomepageBloc>().add(const HomepageResumeSwiper());
              } else if (state.inHome == false) {
                context.read<HomepageBloc>().add(const HomepagePauseSwiper());
              }
            },
          ),
          BlocListener<HomepageBloc, HomepageState>(
            // A check of the daily red packet that failed: told with a retry, otherwise the entry's "no packet now"
            // after it reads as the forum offering none. Each failure is a new instance, shown once.
            listenWhen: (prev, curr) =>
                curr.dailyRedPacketCheckFailure != null &&
                !identical(prev.dailyRedPacketCheckFailure, curr.dailyRedPacketCheckFailure),
            listener: (context, state) => _showDailyRedPacketCheckFailed(context, state.dailyRedPacketCheckFailure!),
          ),
          BlocListener<HomepageBloc, HomepageState>(
            // A page fetched now, after a load, a refresh or the page saved at the last start; not the saved page.
            listenWhen: (prev, curr) =>
                curr.status == HomepageStatus.success &&
                curr.savedAt == null &&
                (prev.status != HomepageStatus.success || prev.savedAt != null),
            listener: (context, state) {
              // The header notice count is a raw forum total and the personal message flag an aggregate without
              // sender: merge them only while nothing can be hidden or muted locally, otherwise keep the filtered
              // badge until the sync requested below recounts it.
              final allowHint = noticeHintAllowed(
                currentBlockList(context, listen: false),
                currentUid: context.read<AuthenticationRepository>().effectiveCurrentUid,
              );
              context.read<NotificationInfoRepository>().applyServerHint(
                noticeCount: allowHint ? state.unreadNoticeCount : null,
                hasPersonalMessage: allowHint ? state.hasUnreadMessage : null,
              );
              context.read<NotificationBloc>().add(const NotificationUpdateAllRequested());
              // The greeting card shows whether this account checked in today, from the record of this app.
              context.read<CheckinBloc>().add(const CheckinStatusRequested());
            },
          ),
        ],
        child: BlocBuilder<HomepageBloc, HomepageState>(
          builder: (context, state) {
            final homeLayoutRaw = _homeLayoutRaw(context);
            final body = switch (state.status) {
              HomepageStatus.initial || HomepageStatus.loading => EasyRefresh(
                key: const ValueKey('loading'),
                scrollController: _scrollController,
                controller: _refreshController,
                header: const MaterialHeader(),
                onRefresh: () => context.read<HomepageBloc>().add(HomepageRefreshRequested()),
                // The shape of the homepage to come instead of a spinner over the whole page.
                child: const HomepagePlaceholder(),
              ),
              // What the forum shows to everyone instead of a login wall.
              HomepageStatus.needLogin => _buildGuest(context),
              // What went wrong (the failed request of the homepage) and what to do, the details folded away.
              HomepageStatus.failure => FailureView(
                key: const ValueKey('failure'),
                failure: state.failure,
                onRetry: () => context.read<HomepageBloc>().add(HomepageRefreshRequested()),
              ),
              HomepageStatus.success => EasyRefresh.builder(
                key: const ValueKey('success'),
                scrollController: _scrollController,
                controller: _refreshController,
                header: const MaterialHeader(),
                onRefresh: () => _refresh(context),
                childBuilder: (context, physics) => LayoutBuilder(
                  builder: (context, constraints) => ListView(
                    physics: physics,
                    controller: _scrollController,
                    padding: edgeInsetsL12T12R12.add(context.safePadding()),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: _maxContentWidth),
                          child: const WhatsNewBanner(),
                        ),
                      ),
                      if (state.savedAt case final savedAt?)
                        Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: _maxContentWidth),
                            child: _SavedPageNote(
                              savedAt: savedAt,
                              failed: state.refreshFailed,
                              onRetry: () => context.read<HomepageBloc>().add(HomepageLoadRequested()),
                            ),
                          ),
                        ),
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: _maxContentWidth),
                          child: _buildDashboard(
                            context,
                            state,
                            math.min(constraints.maxWidth - 24, _maxContentWidth),
                            HomeBlockLayout.parse(homeLayoutRaw),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            };

            _refreshController.finishRefresh();

            return KeyboardPageActions(
              active: TickerMode.valuesOf(context).enabled,
              onRefresh: () => _refresh(context),
              child: LayoutBuilder(
                builder: (context, constraints) => Scaffold(
                  appBar: AppBar(
                    title: Text(context.t.homepage.title),
                    actions: _buildAppBarActions(context, state, constraints.maxWidth),
                  ),
                  body: SafeArea(
                    left: false,
                    top: false,
                    bottom: false,
                    child: Column(
                      children: [
                        // The forums the member pinned and visited lately, as on the forums tab: the app opens on this
                        // page, and a member's homepage has no forum entries. Shown while the page loads or failed too,
                        // so it does not flash in and out during a refresh. Not for a guest (no uid), whose homepage
                        // lists the forums, nor on that guest homepage served to an account whose stored session
                        // expired (its uid is still known): the page would list forums twice. Nothing without a record.
                        if (frequentForumsUid(context) != null && state.status != HomepageStatus.needLogin)
                          const FrequentForumsBar(),
                        Expanded(
                          child: NotificationListener<ScrollNotification>(
                            onNotification: _handleScrollNotification,
                            child: AnimatedSwitcher(duration: duration200, child: body),
                          ),
                        ),
                      ],
                    ),
                  ),
                  floatingActionButton: _buildFloatingActionButton(context, state),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// What the homepage says while it shows the page saved at the last start ([HomepageState.savedAt]): when that page
/// is from and that it is being updated, or that updating failed, with a retry. A plain line above the cards: the
/// page is usable meanwhile.
class _SavedPageNote extends StatelessWidget {
  const _SavedPageNote({required this.savedAt, required this.failed, required this.onRetry});

  final DateTime savedAt;
  final bool failed;
  final VoidCallback onRetry;

  String _time() {
    final now = DateTime.now();
    String two(int v) => '$v'.padLeft(2, '0');
    final clock = '${two(savedAt.hour)}:${two(savedAt.minute)}';
    return savedAt.year == now.year && savedAt.month == now.month && savedAt.day == now.day
        ? clock
        : '${two(savedAt.month)}-${two(savedAt.day)} $clock';
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.homepage.saved;
    final colorScheme = Theme.of(context).colorScheme;
    final time = _time();
    return Padding(
      key: const ValueKey('homepage-saved-note'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(
            failed ? Symbols.sync_problem_rounded : Symbols.sync_rounded,
            size: 16,
            color: colorScheme.onSurfaceVariant,
          ),
          sizedBoxW8H8,
          Expanded(
            child: Text(
              failed ? tr.failed(time: time) : tr.updating(time: time),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
          ),
          if (failed) TextButton(onPressed: onRetry, child: Text(tr.retry)),
        ],
      ),
    );
  }
}
