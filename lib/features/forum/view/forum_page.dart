import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart' show ListEquality;
import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/extensions/list.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/widgets/account_reload_scope.dart';
import 'package:tsdm_client/features/batch_rate/models/batch_rate.dart';
import 'package:tsdm_client/features/batch_rate/utils/batch_rate_access.dart';
import 'package:tsdm_client/features/batch_rate/view/batch_rate_confirm_page.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_forum_entry.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_forum_entry.dart';
import 'package:tsdm_client/features/blocking/utils/block_filter.dart';
import 'package:tsdm_client/features/favorite/utils/forum_favorite_action.dart';
import 'package:tsdm_client/features/forum/bloc/forum_bloc.dart';
import 'package:tsdm_client/features/forum/models/models.dart';
import 'package:tsdm_client/features/forum/repository/forum_repository.dart';
import 'package:tsdm_client/features/forum/utils/frequent_forums.dart';
import 'package:tsdm_client/features/forum/utils/pinned_fold.dart';
import 'package:tsdm_client/features/forum/widgets/frequent_forums_bar.dart';
import 'package:tsdm_client/features/forum/widgets/pinned_threads_fold.dart';
import 'package:tsdm_client/features/forum/widgets/thread_filter_chip.dart';
import 'package:tsdm_client/features/forum_watch/cubit/forum_watch_cubit.dart';
import 'package:tsdm_client/features/forum_watch/view/forum_watch_page.dart';
import 'package:tsdm_client/features/jump_page/cubit/jump_page_cubit.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_selectable.dart';
import 'package:tsdm_client/features/moderate/repository/moderate_repository.dart';
import 'package:tsdm_client/features/moderate/view/moderate_queue_page.dart';
import 'package:tsdm_client/features/moderate/widgets/moderate_sheet.dart';
import 'package:tsdm_client/features/moderate/widgets/thread_picking.dart';
import 'package:tsdm_client/features/need_login/view/need_login_page.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/share_qr/share_qr_dialog.dart';
import 'package:tsdm_client/features/shortcuts/models/app_shortcut.dart';
import 'package:tsdm_client/features/shortcuts/utils/pin_to_home.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/themes/app_surfaces.dart';
import 'package:tsdm_client/utils/clipboard.dart';
import 'package:tsdm_client/utils/html/html_muncher.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/card/forum_card.dart';
import 'package:tsdm_client/widgets/card/thread_card/thread_card.dart';
import 'package:tsdm_client/widgets/custom_alert_dialog.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/list_app_bar/list_app_bar.dart';
import 'package:tsdm_client/widgets/list_footer.dart';
import 'package:tsdm_client/widgets/list_skeleton.dart';
import 'package:tsdm_client/widgets/post_layout_html.dart';
import 'package:tsdm_client/widgets/scroll_travel.dart';
import 'package:tsdm_client/widgets/two_pane.dart';

const _tabsCount = 3;
const _pinnedTabIndex = 0;
const _threadTabIndex = 1;
const _subredditTabIndex = 2;

/// Whether [state] is a forum without threads, which opens its sub forums tab: not a filter that left none, nor what
/// the forum answered instead of a page (a notice, its login prompt). Such an answer is shown alone and holds no
/// threads, but the tab stays where it was for the list that comes back once it is asked again.
@visibleForTesting
bool opensSubforumsTab(ForumState state) =>
    state.status == ForumStatus.success &&
    state.havePermission &&
    !state.needLogin &&
    state.normalThreadList.isEmpty &&
    !state.filterState.isFiltering();

const Cubic _backToTopCurve = Curves.ease;
const Duration _backToTopAnimationDuration = duration500;

/// Page to show all forum status.
class ForumPage extends StatefulWidget {
  /// Constructor.
  const ForumPage({required this.fid, this.title, this.threadType, super.key})
    : forumUrl = '$baseUrl/forum.php?mod=forumdisplay&fid=$fid';

  /// Forum ID.
  final String fid;

  /// Forum title.
  final String? title;

  /// The url is used to provide features like "open in external browser".
  final String forumUrl;

  /// Optional thread type filter.
  ///
  /// The opened page will apply a "filter=typeid&typeid=$threadType" filter on the page.
  final FilterType? threadType;

  @override
  State<ForumPage> createState() => _ForumPageState();
}

class _ForumPageState extends State<ForumPage> with SingleTickerProviderStateMixin, LoggerMixin {
  final _pinnedScrollController = ScrollController();
  final _pinnedRefreshController = EasyRefreshController(controlFinishRefresh: true);

  final _subredditScrollController = ScrollController();
  final _subredditRefreshController = EasyRefreshController(controlFinishRefresh: true);

  /// Controller of thread tab.
  final _threadScrollController = ScrollController();

  /// Controller of the [EasyRefresh] in thread tab.
  ///
  /// The next page is asked by the end of the list ([ListFooter]), the controller only finishes the pull to refresh.
  final _threadRefreshController = EasyRefreshController(controlFinishRefresh: true);

  /// Controller of current tab: thread, subreddit.
  late TabController tabController;

  /// The thread the keyboard moved to in the thread tab.
  final _keyboardSelection = KeyboardSelection();

  /// Visibility of FAB.
  bool _fabVisible = true;

  /// The post button shows its label; scrolling the list down folds it to its icon, scrolling up unfolds it.
  bool _fabExtended = true;

  /// How far the list scrolled since it last turned, for [_fabExtended].
  final _fabTravel = ScrollTravel();

  /// The bloc of this page, created by the provider in [build]. Created again for another account (see
  /// [AccountReloadScope]); the new one keeps the filter of this one.
  ForumBloc? _forumBloc;

  /// The account and forum [_moderates] was asked for (`uid:fid`), null before.
  String? _moderatorAsked;

  /// The account logged in moderates this forum, as the forum says: its moderation queue is offered, and the threads
  /// can be picked to be managed together.
  bool _moderates = false;

  /// Whether the forum has a poster wall of the Bangumi index plugin, asked once the forum loaded.
  final _bgmIndex = BgmIndexForumEntry();

  /// Whether the forum has a music wall of the music index plugin, asked once the forum loaded.
  final _bgmMusic = BgmMusicForumEntry();

  /// The threads picked in the thread tab (tids), null when not picking.
  Set<String>? _picked;

  /// The pinned threads folded above the thread list are shown ([SettingsKeys.collapsePinnedThreads]): as the user
  /// left them in this forum, or expanded this time for one not seen before. Null until the forum's saved section was
  /// read.
  bool? _pinnedExpanded;

  /// The pinned threads this page saved as seen last ([_notePinnedSeen]), null before: what the next list is told
  /// apart from, the save may still be on its way.
  Set<int>? _pinnedSeen;

  /// The setting folding the pinned threads above the thread list is on; off without the settings (widget tests of the
  /// page alone). [watch] rebuilds the caller when it changes, only in a build.
  bool _foldsPinned(BuildContext context, {bool watch = false}) {
    if (context.readOrNull<SettingsBloc>() == null) {
      return false;
    }
    return watch
        ? context.select<SettingsBloc, bool>((bloc) => bloc.state.settingsMap.collapsePinnedThreads)
        : context.read<SettingsBloc>().state.settingsMap.collapsePinnedThreads;
  }

  /// [_pinnedExpanded], read from the forum's saved section the first time.
  bool _pinnedOpen() => _pinnedExpanded ??= switch (int.tryParse(widget.fid)) {
    final fid? => savedPinnedFold(fid)?.open ?? false,
    null => false,
  };

  /// The pinned threads folded above the thread list that show there: those the setting folds there and the list's
  /// cards show (not hidden as blocked or filtered out). None when the list has no other thread: it shows that it is
  /// empty, the pinned ones stay in the pinned tab. [watch] (only in a build) rebuilds the caller when they change.
  List<StickThread> _shownPinned(BuildContext context, ForumState state, {bool watch = false}) {
    if (state.normalThreadList.isEmpty || !_foldsPinned(context, watch: watch)) {
      return const [];
    }
    final blocks = currentBlockList(context, listen: watch);
    return state.listStickThreadList
        .where((e) => !blocks.hidesString(e.author.uid) && !blocks.hidesThread(title: e.title, byForum: false))
        .toList();
  }

  /// The threads of the thread tab in their order: the pinned ones above the list when they are folded there and
  /// expanded ([_shownPinned]), then the others.
  List<NormalThread> _threadTabThreads(BuildContext context, ForumState state, {bool watch = false}) {
    final pinned = _shownPinned(context, state, watch: watch);
    return [if (pinned.isNotEmpty && _pinnedOpen()) ...pinned, ...state.normalThreadList];
  }

  /// Expand or collapse the pinned threads folded above the thread list, as the forum's section from now on. The
  /// pinned threads picked are left once they are collapsed.
  void _togglePinned(ForumState state) {
    final open = !_pinnedOpen();
    // The threads the keyboard moves through moved.
    _keyboardSelection.clear();
    setState(() {
      _pinnedExpanded = open;
      if (!open && _picked != null) {
        final pinned = {for (final e in state.listStickThreadList) e.threadID};
        final picked = _picked!.difference(pinned);
        _picked = picked.isEmpty ? null : picked;
      }
    });
    if (int.tryParse(widget.fid) case final fid?) {
      unawaited(savePinnedFoldOpen(fid, open: open));
    }
  }

  /// The pinned threads above the list of [state] were seen: one not seen before expands them this time, and what was
  /// seen is saved ([pinnedFoldSeen]). Nothing while they are not folded.
  void _notePinnedSeen(BuildContext context, ForumState state) {
    final fid = int.tryParse(widget.fid);
    if (fid == null || !_foldsPinned(context)) {
      return;
    }
    final open = _pinnedOpen();
    final saved = savedPinnedFold(fid);
    // What this page saved last (the save may still be on its way) and what is saved (another page of the forum may
    // have seen more).
    final known = _pinnedSeen == null && saved?.seen == null ? null : {...?_pinnedSeen, ...?saved?.seen};
    final seen = pinnedFoldSeen(
      PinnedFold(open: saved?.open ?? false, seen: known),
      state.listStickThreadList.map((e) => int.tryParse(e.threadID)).nonNulls,
      filtered: state.filterState.isFiltering(),
    );
    // Expanded for a fresh one the list shows: one hidden (blocked, filtered out) has nothing new to show.
    final freshShown =
        seen.fresh &&
        known != null &&
        _shownPinned(context, state).any((e) => !known.contains(int.tryParse(e.threadID)));
    if (freshShown && !open) {
      _keyboardSelection.clear();
      setState(() => _pinnedExpanded = true);
    }
    if (seen.save case final save?) {
      _pinnedSeen = save.seen;
      unawaited(savePinnedFoldSeen(fid, save.seen));
    }
  }

  /// The setting folding the pinned threads was on at the last build of the thread list, null before the first.
  bool? _foldedAtLastBuild;

  /// The setting was turned on while the list was shown: its pinned threads are seen now ([_notePinnedSeen]), not
  /// only once the list changes.
  void _noteFoldTurnedOn(BuildContext context, ForumState state) {
    final folds = _foldsPinned(context);
    if (folds && _foldedAtLastBuild == false) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && context.mounted) {
          _notePinnedSeen(context, state);
        }
      });
    }
    _foldedAtLastBuild = folds;
  }

  /// Rating the threads picked in a batch (the batch rate plugin, tsdmapp 3.9.0), asked once picking starts; with the
  /// account and forum it was asked for.
  ({String key, BatchRateInfo info})? _batchRate;

  /// Ask whether the threads picked may be rated in a batch, once per account and forum (kept a while).
  void _askBatchRate(BuildContext context) {
    final uid = context.readOrNull<AuthenticationRepository>()?.effectiveCurrentUid;
    final fid = int.tryParse(widget.fid);
    if (uid == null || fid == null || _batchRate?.key == '$uid:$fid') {
      return;
    }
    final key = '$uid:$fid';
    final auth = context.read<AuthenticationRepository>();
    BatchRateAccess.check(uid, fid: fid, stillCurrent: () => auth.effectiveCurrentUid == uid).then((info) {
      if (mounted && info != null && info.offersList && _moderatorAsked == key) {
        setState(() => _batchRate = (key: key, info: info));
      }
    }).ignore();
  }

  /// Rate the threads picked in a batch: the confirmation.
  Future<void> _batchRatePicked(BuildContext context, ForumState state, BatchRateInfo info) async {
    final picked = _picked;
    if (picked == null) {
      return;
    }
    final tids = [
      for (final thread in _pickable(context, state))
        if (picked.contains(thread.threadID)) ?int.tryParse(thread.threadID),
    ];
    if (tids.isEmpty) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BatchRateConfirmPage(
          info: info,
          selection: BatchRateSelection.threads(fid: info.fid, tids: tids),
        ),
      ),
    );
  }

  void _stopPicking() {
    if (_picked != null) {
      setState(() => _picked = null);
    }
  }

  void _togglePicked(String tid) => setState(() {
    final picked = {...?_picked};
    if (!picked.remove(tid)) {
      picked.add(tid);
    }
    _picked = picked.isEmpty ? null : picked;
  });

  /// The threads of the thread tab a moderator may pick: those shown (not hidden as blocked), the pinned ones above
  /// the list while they are expanded.
  List<NormalThread> _pickable(BuildContext context, ForumState state) =>
      _threadTabThreads(context, state).where((e) => !isBlockedByCurrentUser(context, e.author.uid)).toList();

  /// Manage the threads picked together, then show the forum as it is now.
  Future<void> _moderatePicked(BuildContext context, ForumState state) async {
    final picked = _picked;
    final fid = int.tryParse(widget.fid);
    if (picked == null || fid == null) {
      return;
    }
    final bloc = context.read<ForumBloc>();
    // The threads picked still in the list and shown, in its order.
    final threads = [
      for (final thread in _pickable(context, state))
        if (picked.contains(thread.threadID)) (thread.threadID, thread.title),
    ];
    if (threads.isEmpty) {
      return;
    }
    final uid = context.readOrNull<AuthenticationRepository>()?.effectiveCurrentUid;
    final report = await showBatchModerateSheet(
      context,
      threads: threads,
      fid: fid,
      // What the page told this account it may do with them (plugin 3.8.0); every operation when it did not tell.
      perms: uid != null && state.permsUid == uid ? state.perms : null,
    );
    if (report == null || !mounted) {
      return;
    }
    _stopPicking();
    if (!bloc.isClosed) {
      bloc.add(ForumRefreshRequested());
    }
  }

  /// The app bar while picking threads: how many are picked, all of them, and their management.
  PreferredSizeWidget _buildPickingAppBar(BuildContext context, ForumState state, Set<String> picked) {
    final pickable = _pickable(context, state);
    final count = pickable.where((e) => picked.contains(e.threadID)).length;
    return ThreadPickingAppBar(
      count: count,
      onClose: _stopPicking,
      onSelectAll: pickable.every((e) => picked.contains(e.threadID))
          ? null
          : () => setState(() => _picked = {...picked, for (final e in pickable) e.threadID}),
      onModerate: () async => _moderatePicked(context, state),
      actions: [
        if (_batchRate case (:final key, :final info) when key == _moderatorAsked)
          IconButton(
            key: const ValueKey('forum-batch-rate'),
            icon: const Icon(Icons.thumbs_up_down_outlined),
            tooltip: context.t.batchRate.title,
            onPressed: count == 0 ? null : () async => _batchRatePicked(context, state, info),
          ),
      ],
      bottom: _buildTabBar(context, state),
    );
  }

  /// A thread card of the thread tab: picked or not while picking, starting to pick on a long press for a moderator.
  Widget _buildThreadCard(BuildContext context, NormalThread thread) {
    final picked = _picked;
    if (!_moderates || isBlockedByCurrentUser(context, thread.author.uid)) {
      return NormalThreadCard(thread);
    }
    if (picked == null) {
      return NormalThreadCard(
        thread,
        onStartPicking: () {
          _askBatchRate(context);
          setState(() => _picked = {thread.threadID});
        },
      );
    }
    return PickableThreadRow(
      picked: picked.contains(thread.threadID),
      onToggle: () => _togglePicked(thread.threadID),
      child: NormalThreadCard(thread, onPick: () => _togglePicked(thread.threadID)),
    );
  }

  /// Ask the forum whether the account logged in moderates this forum, once per account.
  void _askModerator(BuildContext context) {
    final uid = context.readOrNull<AuthenticationRepository>()?.effectiveCurrentUid;
    final fid = int.tryParse(widget.fid);
    final key = uid == null || fid == null ? null : '$uid:$fid';
    if (key == _moderatorAsked) {
      return;
    }
    _moderatorAsked = key;
    if (_moderates) {
      setState(() {
        _moderates = false;
        _picked = null;
      });
    }
    if (key == null) {
      return;
    }
    ModerateRepository.network().isModerator(fid!).then((moderates) {
      if (!mounted || _moderatorAsked != key) {
        return;
      }
      if (moderates == null) {
        // The request failed: asked again at the next load.
        _moderatorAsked = null;
      } else if (moderates != _moderates) {
        setState(() {
          _moderates = moderates;
          _picked = null;
        });
      }
    }).ignore();
  }

  void _updateFabVisibilityByTabIndex() {
    if (tabController.index == _threadTabIndex) {
      setState(() {
        _fabVisible = true;
      });
    } else {
      setState(() {
        _fabVisible = false;
        // Threads are picked in the thread tab only.
        _picked = null;
      });
    }
  }

  /// The tabs of the page, none when the forum refused to be shown.
  PreferredSizeWidget? _buildTabBar(BuildContext context, ForumState state) => state.permissionDeniedMessage == null
      ? TabBar(
          controller: tabController,
          tabs: [
            Tab(child: Text(context.t.forumPage.stickThreadTab.title)),
            Tab(child: Text(context.t.forumPage.threadTab.title)),
            Tab(child: Text(context.t.forumPage.subredditTab.title)),
          ],
          onTap: (index) async {
            // Here we want to scroll the current tab to the top.
            // Only scroll to top when user taps on the current
            // tab, which means index is not changing.
            if (tabController.indexIsChanging) {
              // Do nothing because user tapped another index
              // and want to switch to it.
              return;
            }
            const duration = Duration(milliseconds: 300);
            const curve = Curves.ease;
            switch (tabController.index) {
              case _pinnedTabIndex:
                if (_pinnedScrollController.hasClients) {
                  await _pinnedScrollController.animateTo(0, duration: duration, curve: curve);
                }
              case _threadTabIndex:
                if (_threadScrollController.hasClients) {
                  await _threadScrollController.animateTo(0, duration: duration, curve: curve);
                }
              case _subredditTabIndex:
                if (_subredditScrollController.hasClients) {
                  await _subredditScrollController.animateTo(0, duration: duration, curve: curve);
                }
            }
          },
        )
      : null;

  /// Watch this forum for new threads, or stop: the threads after the newest one shown now are announced (after the
  /// newest of the first check when the list shown is filtered or another page than the first).
  Future<void> _toggleWatch(BuildContext context, ForumState state) async {
    final fid = int.tryParse(widget.fid);
    final cubit = context.read<ForumWatchCubit>();
    if (fid == null) {
      return;
    }
    final tr = context.t.forumPage.watch;
    if (cubit.state.config.watches(fid)) {
      final result = await cubit.unwatchForum(fid);
      if (context.mounted) {
        result == ForumWatchChange.ok || result == ForumWatchChange.exists
            ? showSnackBar(context: context, message: tr.unwatched)
            : showForumWatchChange(context, result);
      }
      return;
    }
    // Only the forum's own first page tells its newest thread: a filtered one, or a later page jumped to, may show none
    // of the latest.
    final newest = state.filterState.isFiltering() || state.currentPage != 1
        ? 0
        : state.normalThreadList.map((e) => int.tryParse(e.threadID) ?? 0).fold(0, math.max);
    final result = await cubit.watchForum(
      fid,
      name: widget.title ?? state.title ?? '',
      newestTid: newest > 0 ? newest : null,
    );
    if (context.mounted) {
      // Watched already (on another page meanwhile): what was asked for is the case.
      result == ForumWatchChange.ok || result == ForumWatchChange.exists
          ? showSnackBar(context: context, message: tr.watched)
          : showForumWatchChange(context, result);
    }
  }

  PreferredSizeWidget _buildListAppBar(BuildContext context, ForumState state) {
    return ListAppBar(
      title: widget.title ?? state.title,
      bottom: _buildTabBar(context, state),
      searchHere: MenuCustomItem(
        id: 'forum-search-here',
        icon: Icons.manage_search_outlined,
        description: context.t.forumPage.searchHere,
        onSelected: () async => context.pushNamed(ScreenPaths.search, queryParameters: {'fid': widget.fid}),
      ),
      onJumpPage: (pageNumber) async {
        if (!mounted) {
          return;
        }
        // Mark loading here.
        // Mark state will be removed when
        // loading finishes (next build).
        context.read<JumpPageCubit>().markLoading();
        context.read<ForumBloc>().add(ForumJumpPageRequested(pageNumber));
      },
      // The tabs pull to refresh, showing the pull. Without them (the failure view, the forum's refusal, its login
      // page) no pull is there to show: their controllers would refresh nothing, the page is loaded again as F5 does.
      onRefresh: () async => switch (tabController.index) {
        _ when context.mounted && !_showsTabs(context.read<ForumBloc>().state) => context.read<ForumBloc>().add(
          ForumRefreshRequested(),
        ),
        _pinnedTabIndex => await _pinnedRefreshController.callRefresh(),
        _threadTabIndex => await _threadRefreshController.callRefresh(),
        _subredditTabIndex => await _subredditRefreshController.callRefresh(),
        _ => context.mounted ? context.read<ForumBloc>().add(ForumRefreshRequested()) : null,
      },
      onCopyUrl: () async => copyToClipboard(context, widget.forumUrl),
      onOpenInBrowser: () async => context.dispatchAsUrl(widget.forumUrl, external: true),
      onBackToTop: () async => await switch (tabController.index) {
        _pinnedTabIndex when _pinnedScrollController.hasClients => _pinnedScrollController,
        _threadTabIndex when _threadScrollController.hasClients => _threadScrollController,
        _subredditTabIndex when _subredditScrollController.hasClients => _subredditScrollController,
        _ => null,
      }?.animateTo(0, curve: _backToTopCurve, duration: _backToTopAnimationDuration),
      customMenuItems: [
        MenuCustomItem(
          icon: Icons.qr_code_2_outlined,
          description: context.t.shareQr.title,
          onSelected: () async => showShareQrDialog(
            context,
            url: shareQrForumUrl(widget.fid),
            title: widget.title ?? state.title ?? '',
            fileName: 'tsdm-forum-${widget.fid}',
          ),
        ),
        ?pinToHomeMenuItem(context, PinnedForum.tryParse(widget.fid), state.title ?? widget.title),
        MenuCustomItem(
          icon: isForumFavorited(context, fid: widget.fid)
              ? Icons.bookmark_remove_outlined
              : Icons.bookmark_add_outlined,
          description: isForumFavorited(context, fid: widget.fid)
              ? context.t.forumPage.favorite.remove
              : context.t.forumPage.favorite.add,
          onSelected: () async {
            final changed = await toggleForumFavorite(context, fid: widget.fid);
            if (changed && mounted) {
              // Relabel the menu item.
              setState(() {});
            }
          },
        ),
        if (context.readOrNull<ForumWatchCubit>() != null)
          MenuCustomItem(
            icon: isForumWatched(context, int.tryParse(widget.fid))
                ? Icons.notifications_off_outlined
                : Icons.notifications_active_outlined,
            description: isForumWatched(context, int.tryParse(widget.fid))
                ? context.t.forumPage.watch.off
                : context.t.forumPage.watch.on,
            onSelected: () async => _toggleWatch(context, state),
          ),
        MenuCustomItem(
          icon: Icons.numbers_outlined,
          description: context.t.forumPage.copyFid(fid: widget.fid),
          onSelected: () async => copyToClipboard(context, widget.fid),
        ),
        ?bgmIndexMenuItem(
          context,
          fid: int.tryParse(widget.fid) ?? 0,
          access: _bgmIndex.access,
          typeId: state.filterState.filterType?.typeID,
        ),
        ?bgmMusicMenuItem(
          context,
          fid: int.tryParse(widget.fid) ?? 0,
          access: _bgmMusic.access,
          typeId: state.filterState.filterType?.typeID,
        ),
        if (_moderates)
          MenuCustomItem(
            icon: Icons.fact_check_outlined,
            description: context.t.moderate.queue,
            onSelected: () async =>
                openModerateQueue(context, fid: int.parse(widget.fid), title: widget.title ?? state.title),
          ),
      ],
    );
  }

  /// Filter bar pinned above the threads: opaque with a hairline under it, the chips start at the edge of the
  /// centered column of cards and scroll sideways when they do not fit. Its height follows the chips, so a large font
  /// is not clipped.
  Widget _buildNormalThreadFilterRow(BuildContext context, ForumState state) {
    final colorScheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppSurfaces.of(context).page,
        border: Border(bottom: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.6))),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: appCenteredPadding(constraints.maxWidth).copyWith(top: 4, bottom: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // The poster wall of an indexed forum, before the filters: it is no filter, and the menu hides it.
              if (_bgmIndex.access is BgmIndexAvailable)
                BgmIndexEntryChip(
                  fid: int.tryParse(widget.fid) ?? 0,
                  typeId: state.filterState.filterType?.typeID,
                ),
              // The music wall of a music board, right after the poster wall, likewise.
              if (_bgmMusic.access is BgmMusicAvailable)
                BgmMusicEntryChip(
                  fid: int.tryParse(widget.fid) ?? 0,
                  typeId: state.filterState.filterType?.typeID,
                ),
              // Decorative lead of the bar, every chip carries its own label.
              ExcludeSemantics(child: Icon(Icons.tune_outlined, size: 20, color: colorScheme.primary)),
              if (state.filterTypeList.isNotEmpty) const ThreadTypeChip(),
              if (state.filterSpecialTypeList.isNotEmpty) const ThreadSpecialTypeChip(),
              if (state.filterDatelineList.isNotEmpty) const ThreadDatelineChip(),
              if (state.filterOrderList.isNotEmpty) const ThreadOrderChip(),
              const ThreadDigestChip(),
              const ThreadRecommendedChip(),
            ].insertBetween(sizedBoxW8H8),
          ),
        ),
      ),
    );
  }

  Widget _buildStickThreadTab(BuildContext context, ForumState state) {
    if (state.stickThreadList.isEmpty && state.rulesElement == null) {
      return AppStateView(icon: Icons.push_pin_outlined, message: context.t.forumPage.stickThreadTab.noThread);
    }
    late final Widget content;
    if (state.rulesElement == null) {
      content = AppCenteredList(
        builder: (context, side, _) => ListView.separated(
          controller: _pinnedScrollController,
          padding: side.copyWith(top: 8).add(context.safePadding()),
          itemCount: state.stickThreadList.length,
          itemBuilder: (context, index) => NormalThreadCard(state.stickThreadList[index]),
          separatorBuilder: (context, index) => appListSeparator,
        ),
      );
    } else {
      content = AppCenteredList(
        builder: (context, side, _) => ListView.separated(
          controller: _pinnedScrollController,
          padding: side.copyWith(top: 8).add(context.safePadding()),
          itemCount: state.stickThreadList.length + 1,
          itemBuilder: (context, index) {
            // TODO: Do NOT add leading rules card by checking index value.
            if (index == 0) {
              // Forum rules: a titled surface above the pinned threads, the forum's own markup inside.
              return AppSurface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppSectionHeader(
                      context.t.forumPage.rulesTab.title,
                      icon: Icons.gavel_outlined,
                      padding: const EdgeInsets.only(bottom: 8),
                    ),
                    // Laid out for reading as a post is: the rules are long text.
                    PostLayoutHtml(state.rulesElement!),
                  ],
                ),
              );
            } else {
              return NormalThreadCard(state.stickThreadList[index - 1]);
            }
          },
          separatorBuilder: (context, index) => appListSeparator,
        ),
      );
    }

    return EasyRefresh(
      scrollBehaviorBuilder: (physics) => ERScrollBehavior(physics).copyWith(physics: physics, scrollbars: false),
      header: const MaterialHeader(),
      controller: _pinnedRefreshController,
      scrollController: _pinnedScrollController,
      onRefresh: () async {
        if (!mounted) {
          return;
        }
        context.read<ForumBloc>().add(ForumRefreshRequested());
      },
      child: content,
    );
  }

  Widget _buildNormalThreadTab(BuildContext context, List<NormalThread> normalThreadList, ForumState state) {
    Future<void> refresh() async {
      if (!mounted) {
        return;
      }
      context.read<ForumBloc>().add(ForumRefreshRequested());
    }

    // Use _haveNoThread to ensure we parsed the web page and there really
    // no thread in the forum.
    if (normalThreadList.isEmpty) {
      final filtering = state.filterState.isFiltering();
      final tr = context.t.forumPage.threadTab;
      // "Nothing here" and "nothing left by the filters" are told apart: the latter offers to clear the filters.
      final emptyContentHint = EasyRefresh.builder(
        scrollBehaviorBuilder: (physics) => ERScrollBehavior(physics).copyWith(physics: physics, scrollbars: false),
        header: const MaterialHeader(),
        controller: _threadRefreshController,
        onRefresh: refresh,
        childBuilder: (context, physics) => AppScrollableStateView(
          physics: physics,
          child: AppStateView(
            key: ValueKey(filtering ? 'forum-empty-filtered' : 'forum-empty'),
            icon: filtering ? Icons.filter_alt_off_outlined : Icons.forum_outlined,
            message: filtering ? tr.noFilteredThread : tr.noThread,
            scrollable: false,
            action: filtering
                ? FilledButton.tonalIcon(
                    icon: const Icon(Icons.filter_alt_off_outlined),
                    label: Text(tr.clearFilter),
                    onPressed: () => context.read<ForumBloc>().add(
                      const ForumChangeThreadFilterStateRequested(FilterState()),
                    ),
                  )
                : null,
          ),
        ),
      );
      if (filtering) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildNormalThreadFilterRow(context, state),
            Expanded(child: emptyContentHint),
          ],
        );
      }
      return emptyContentHint;
    }

    final bloc = context.read<ForumBloc>();
    // With the setting, the pinned threads of the list's first page are folded to one row above it, counting those
    // shown; expanded, they are the first threads of the list.
    final pinnedShown = _shownPinned(context, state, watch: true).length;
    final threads = _threadTabThreads(context, state);
    _noteFoldTurnedOn(context, state);
    return EasyRefresh.builder(
      scrollBehaviorBuilder: (physics) => ERScrollBehavior(physics).copyWith(physics: physics, scrollbars: false),
      header: const MaterialHeader(),
      controller: _threadRefreshController,
      scrollController: _threadScrollController,
      onRefresh: refresh,
      childBuilder: (context, physics) => AppCenteredList(
        builder: (context, side, _) => CustomScrollView(
          controller: _threadScrollController,
          physics: physics,
          slivers: [
            PinnedHeaderSliver(child: _buildNormalThreadFilterRow(context, state)),
            const SliverPadding(padding: edgeInsetsT8),
            if (pinnedShown > 0)
              SliverPadding(
                padding: side.copyWith(bottom: appSurfaceGapCompact),
                sliver: SliverToBoxAdapter(
                  child: PinnedThreadsFold(
                    count: pinnedShown,
                    expanded: _pinnedOpen(),
                    onTap: () => _togglePinned(state),
                  ),
                ),
              ),
            // The end of the list is its last item: built when it comes near, it asks the next page.
            SliverList.separated(
              itemCount: threads.length + 1,
              itemBuilder: (context, index) => index < threads.length
                  ? Padding(
                      padding: side,
                      child: KeyboardSelectable(
                        selection: _keyboardSelection,
                        index: index,
                        // A context of its own: the card's lookups (the blocked authors) rebuild the card, not the list.
                        child: Builder(builder: (context) => _buildThreadCard(context, threads[index])),
                      ),
                    )
                  : ListFooter(
                      status: listFooterStatus(
                        hasMore: state.canLoadMore && state.currentPage < state.totalPages,
                        loading: state.loadingMore || state.refreshing,
                        failed: state.loadMoreFailed,
                      ),
                      itemCount: normalThreadList.length,
                      failure: state.failure,
                      onLoadMore: () => bloc.add(ForumLoadMoreRequested(state.currentPage + 1)),
                      onRetry: () => bloc.add(const ForumRetryRequested()),
                    ),
              separatorBuilder: (context, index) => appListSeparator,
            ),
            SliverPadding(padding: context.safePadding()),
          ],
        ),
      ),
    );
  }

  /// Whether the body shows the tabs, each with its pull to refresh ([_buildSuccessContent]).
  static bool _showsTabs(ForumState state) =>
      state.status == ForumStatus.success && !state.needLogin && state.havePermission;

  Widget _buildSuccessContent(BuildContext context, ForumState state) {
    if (state.needLogin) {
      return NeedLoginPage(
        backUri: GoRouterState.of(context).uri,
        needPop: true,
        popCallback: (context) {
          context.read<ForumBloc>().add(ForumRefreshRequested());
        },
      );
    } else if (!state.havePermission) {
      // The forum's own words, as it wrote them, under the sentence telling what they are about.
      return FailureView(
        failure: LoadFailure(LoadFailureKind.noPermission),
        message: state.permissionDeniedMessage == null ? null : munchElement(context, state.permissionDeniedMessage!),
        onRetry: () => context.read<ForumBloc>().add(ForumRefreshRequested()),
      );
    } else {
      return TabBarView(
        controller: tabController,
        // Kept while another tab shows: a tab switched away from keeps where it was scrolled to (GitHub #458).
        children: [
          _KeepAliveTab(child: _buildStickThreadTab(context, state)),
          _KeepAliveTab(child: _buildNormalThreadTab(context, state.normalThreadList, state)),
          _KeepAliveTab(child: _buildSubredditTab(context, state.subredditList)),
        ],
      );
    }
  }

  Widget _buildBody(BuildContext context, ForumState state) {
    if (!state.refreshing) {
      // A refresh keeps the tabs on screen: their pulls end when it does.
      _pinnedRefreshController.finishRefresh();
      _threadRefreshController.finishRefresh();
      _subredditRefreshController.finishRefresh();
    }
    return switch (state.status) {
      // The shape of the threads to come instead of a spinner over the whole page.
      ForumStatus.initial || ForumStatus.loading => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (state.filterState.isFiltering()) _buildNormalThreadFilterRow(context, state),
          const Expanded(child: ThreadListSkeleton()),
        ],
      ),
      ForumStatus.failure => FailureView(
        failure: state.failure,
        onRetry: () => context.read<ForumBloc>().add(const ForumRetryRequested()),
      ),
      ForumStatus.success => _buildSuccessContent(context, state),
    };
  }

  Widget _buildSubredditTab(BuildContext context, List<Forum> subredditList) {
    if (subredditList.isEmpty) {
      return AppStateView(icon: Icons.folder_outlined, message: context.t.forumPage.subredditTab.noSubreddit);
    }

    return EasyRefresh(
      scrollBehaviorBuilder: (physics) => ERScrollBehavior(physics).copyWith(physics: physics, scrollbars: false),
      header: const MaterialHeader(),
      controller: _subredditRefreshController,
      scrollController: _subredditScrollController,
      onRefresh: () async {
        if (!mounted) {
          return;
        }
        context.read<ForumBloc>().add(ForumRefreshRequested());
      },
      // One column on phones, two on wide windows; large cards in a wider area on desktop windows, like the topics
      // page (phones keep the compact cards at any width). The width is measured inside the page's SafeArea, so side
      // insets are already excluded.
      child: AppCenteredList(
        builder: (context, _, width) {
          final layout = forumCardListLayout(width, Theme.of(context).platform);
          return ListView.separated(
            controller: _subredditScrollController,
            padding: layout.side
                .copyWith(top: layout.large ? 16 : 8, bottom: layout.large ? 20 : 0)
                .add(context.safePadding()),
            itemCount: appRowCount(subredditList.length, layout.columns),
            itemBuilder: (context, row) => AppColumnsRow(
              row: row,
              columns: layout.columns,
              count: subredditList.length,
              gap: layout.gap,
              itemBuilder: (_, index) => ForumCard(subredditList[index], large: layout.large),
            ),
            separatorBuilder: (context, index) => layout.separator,
          );
        },
      ),
    );
  }

  Widget? _buildFloatingActionButton(BuildContext context, ForumState state) {
    if (state.status != ForumStatus.success || !_fabVisible || _picked != null) {
      return null;
    }

    // Offer poll creation only when this page linked to it for the account still in use.
    final pollOfferUid = state.pollOfferUid;
    final canCreatePoll =
        pollOfferUid != null && pollOfferUid == context.read<AuthenticationRepository>().effectiveCurrentUid;
    // Wide windows have room for labelled buttons; phones keep the compact round ones over the list.
    final wide = MediaQuery.sizeOf(context).width >= 600;
    Future<void> openNewThread() async {
      // A guest needs an account first. The page saying the account may not post is only a hint (the plugin reads the
      // user group, the forum also has its own permissions): told, with the editor still offered.
      final loggedIn = context.readOrNull<AuthenticationRepository>()?.effectiveCurrentUid != null;
      if (!loggedIn || state.postAllowed == false) {
        final openAnyway = await showNewThreadUnavailableDialog(context, guest: !loggedIn);
        if (!openAnyway || !context.mounted) {
          return;
        }
      }
      await context.pushNamed(
        ScreenPaths.editPost,
        pathParameters: {'editType': '${PostEditType.newThread.index}', 'fid': widget.fid},
        queryParameters: {if (canCreatePoll) 'poll': '1'},
      );
    }

    Future<void> openPoll() async => context.pushNamed(ScreenPaths.createPoll, pathParameters: {'fid': widget.fid});
    // Always labelled, so the way to post is plain to see; folded to its icon while the list is scrolled down (the
    // wide windows keep the label, they have the room).
    final newThread = FloatingActionButton.extended(
      key: const ValueKey('forum-new-thread'),
      onPressed: openNewThread,
      tooltip: context.t.forumPage.tooltip.fab,
      isExtended: wide || _fabExtended,
      icon: const Icon(Icons.edit_outlined),
      label: Text(context.t.forumPage.newThread.label),
    );
    if (!canCreatePoll) return newThread;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (wide)
          FloatingActionButton.extended(
            heroTag: 'forum_create_poll_fab',
            onPressed: openPoll,
            tooltip: context.t.pollCreate.entry,
            backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
            foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
            icon: const Icon(Icons.poll_outlined),
            label: Text(context.t.pollCreate.entry),
          )
        else
          FloatingActionButton.small(
            heroTag: 'forum_create_poll_fab',
            onPressed: openPoll,
            tooltip: context.t.pollCreate.entry,
            backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
            foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
            child: const Icon(Icons.poll_outlined),
          ),
        sizedBoxW12H12,
        newThread,
      ],
    );
  }

  /// Scroll the tabs not shown to their top.
  void _hiddenTabsToTop() {
    for (final (index, controller) in [
      (_pinnedTabIndex, _pinnedScrollController),
      (_threadTabIndex, _threadScrollController),
      (_subredditTabIndex, _subredditScrollController),
    ]) {
      if (index != tabController.index && controller.hasClients) {
        controller.jumpTo(0);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    tabController = TabController(initialIndex: _threadTabIndex, length: _tabsCount, vsync: this)
      ..addListener(_updateFabVisibilityByTabIndex);
  }

  bool _onBodyScrollNotification(ScrollNotification notification) {
    // Fold the post button once the list scrolled down some way, unfold it once scrolled up as far: it stays in reach,
    // and a flaky touch does not fold and unfold it at every turn (ScrollTravel). Nothing to do on the tabs without it.
    if (!_fabVisible) {
      return false;
    }
    switch (_fabTravel.onNotification(notification)) {
      case ScrollTravelDirection.up when !_fabExtended:
        setState(() => _fabExtended = true);
      case ScrollTravelDirection.down when _fabExtended:
        setState(() => _fabExtended = false);
      case _:
        break;
    }
    return false;
  }

  @override
  void dispose() {
    _pinnedScrollController.dispose();
    _pinnedRefreshController.dispose();
    _threadScrollController.dispose();
    _threadRefreshController.dispose();
    _subredditScrollController.dispose();
    _subredditRefreshController.dispose();
    tabController.dispose();
    _keyboardSelection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The threads, sub forums and actions shown are the ones the account in use may see: loaded again for another
    // account. A wide window shows the thread tapped on the right of the list.
    return TwoPaneLayout(list: AccountReloadScope(child: _buildPage(context)));
  }

  /// The thread of the thread tab the keyboard is on, null when none.
  NormalThread? _selectedThread(BuildContext context, ForumState state) {
    final index = _keyboardSelection.index;
    final threads = _threadTabThreads(context, state);
    if (tabController.index != _threadTabIndex || index == null || index >= threads.length) {
      return null;
    }
    return threads[index];
  }

  void _moveSelection(BuildContext context, ForumState state, int delta) {
    if (tabController.index == _threadTabIndex) {
      _keyboardSelection.move(delta, _threadTabThreads(context, state).length);
    }
  }

  void _jumpPage(BuildContext context, ForumState state, int delta) {
    final page = state.currentPage + delta;
    if (state.status != ForumStatus.success || page < 1 || page > state.totalPages) {
      return;
    }
    _keyboardSelection.clear();
    // Another page replaces the threads picked.
    _stopPicking();
    context.read<JumpPageCubit>().markLoading();
    context.read<ForumBloc>().add(ForumJumpPageRequested(page));
  }

  /// The page, under the [AccountReloadScope] of [build].
  Widget _buildPage(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (context) {
            final FilterState? filterState;
            if (_forumBloc case final previous?) {
              // Loaded again for another account: the threads stay filtered as chosen.
              filterState = previous.state.filterState;
            } else if (widget.threadType != null) {
              filterState = FilterState(
                filter: 'typeid',
                filterType: FilterType(
                  // Name now only used in ThreadChip to show available filters, fine to keep empty here.
                  name: widget.threadType!.name,
                  typeID: widget.threadType!.typeID,
                ),
              );
            } else {
              filterState = null;
            }

            return _forumBloc = ForumBloc(
              fid: widget.fid,
              forumRepository: RepositoryProvider.of<ForumRepository>(context),
              filterState: filterState,
            )..add(const ForumLoadMoreRequested(1));
          },
        ),
        BlocProvider(create: (context) => JumpPageCubit()),
      ],
      child: MultiBlocListener(
        listeners: [
          // A forum without threads opens its sub forums tab. Switched from a listener, once per loaded state:
          // switching in the builder notified the tab listener (setState) during the build, and forced the tab back on
          // every rebuild.
          BlocListener<ForumBloc, ForumState>(
            listenWhen: (_, state) => opensSubforumsTab(state),
            listener: (context, state) {
              if (!mounted || tabController.index == _subredditTabIndex) {
                return;
              }
              tabController.animateTo(_subredditTabIndex, duration: const Duration(milliseconds: 500));
            },
          ),
          // The threads were replaced (a refresh, another filter): the one the keyboard was on is another one now.
          BlocListener<ForumBloc, ForumState>(
            listenWhen: (prev, curr) => prev.filterState != curr.filterState || (prev.refreshing && !curr.refreshing),
            listener: (context, state) {
              _keyboardSelection.clear();
              _stopPicking();
            },
          ),
          // A refresh replaced the lists: the tabs not shown open at their top, as they did before they were kept.
          BlocListener<ForumBloc, ForumState>(
            listenWhen: (prev, curr) =>
                prev.refreshing && !curr.refreshing && curr.failure == null && curr.status == ForumStatus.success,
            listener: (context, state) => _hiddenTabsToTop(),
          ),
          // The pinned threads above the list changed (loaded, another filter, another page): folded, one not seen
          // before expands them this time.
          BlocListener<ForumBloc, ForumState>(
            listenWhen: (prev, curr) =>
                curr.status == ForumStatus.success &&
                !const ListEquality<String>().equals(
                  [for (final e in prev.listStickThreadList) e.threadID],
                  [for (final e in curr.listStickThreadList) e.threadID],
                ),
            listener: _notePinnedSeen,
          ),
          // The forum joins the recently visited ones once it loaded.
          BlocListener<ForumBloc, ForumState>(
            listenWhen: (prev, curr) => prev.status != curr.status && curr.status == ForumStatus.success,
            listener: (context, state) {
              final fid = int.tryParse(widget.fid);
              final name = (state.title ?? widget.title ?? '').trim();
              if (fid != null && name.isNotEmpty) {
                unawaited(noteForumVisit(context, FrequentForum(fid: fid, name: name)));
              }
            },
          ),
          // The moderation queue is offered to the forum's moderators.
          BlocListener<ForumBloc, ForumState>(
            listenWhen: (prev, curr) => prev.status != curr.status && curr.status == ForumStatus.success,
            listener: (context, state) => _askModerator(context),
          ),
          // The poster wall is offered when the index plugin answers that the forum is indexed. Not awaited: the page
          // never waits for it.
          BlocListener<ForumBloc, ForumState>(
            listenWhen: (prev, curr) => prev.status != curr.status && curr.status == ForumStatus.success,
            listener: (context, state) => _bgmIndex.ask(widget.fid).then((changed) {
              if (changed && mounted) setState(() {});
            }).ignore(),
          ),
          // The music wall likewise, when the music index plugin answers that the forum is a music board.
          BlocListener<ForumBloc, ForumState>(
            listenWhen: (prev, curr) => prev.status != curr.status && curr.status == ForumStatus.success,
            listener: (context, state) => _bgmMusic.ask(widget.fid).then((changed) {
              if (changed && mounted) setState(() {});
            }).ignore(),
          ),
          // A refresh that failed keeps the threads on screen and says so.
          BlocListener<ForumBloc, ForumState>(
            listenWhen: (prev, curr) => prev.refreshing && !curr.refreshing && curr.failure != null,
            listener: (context, state) {
              final bloc = context.read<ForumBloc>();
              showRefreshFailedSnackBar(
                context,
                state.failure,
                onRetry: () {
                  if (!bloc.isClosed) {
                    bloc.add(ForumRefreshRequested());
                  }
                },
              );
            },
          ),
        ],
        child: BlocBuilder<ForumBloc, ForumState>(
          builder: (context, state) {
            // Update jump page state.
            context.read<JumpPageCubit>().setPageInfo(currentPage: state.currentPage, totalPages: state.totalPages);

            // Reset jump page state when every build.
            if (state.status == ForumStatus.initial || state.status == ForumStatus.loading) {
              context.read<JumpPageCubit>().markLoading();
            } else {
              context.read<JumpPageCubit>().markSuccess();
            }

            return KeyboardPageActions(
              onRefresh: () {
                _keyboardSelection.clear();
                context.read<ForumBloc>().add(ForumRefreshRequested());
              },
              onNextItem: () => _moveSelection(context, state, 1),
              onPreviousItem: () => _moveSelection(context, state, -1),
              canOpenItem: () => _selectedThread(context, state) != null,
              onOpenItem: () {
                if (_selectedThread(context, state) case final thread? when _picked != null) {
                  _togglePicked(thread.threadID);
                } else if (_selectedThread(context, state) case final thread?) {
                  unawaited(
                    openThread(context, threadID: thread.threadID, title: thread.title, threadType: thread.threadType),
                  );
                }
              },
              onNextPage: () => _jumpPage(context, state, 1),
              onPreviousPage: () => _jumpPage(context, state, -1),
              // Back while picking threads stops picking.
              child: PopScope(
                canPop: _picked == null,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop) {
                    _stopPicking();
                  }
                },
                child: Scaffold(
                  appBar: switch (_picked) {
                    final picked? => _buildPickingAppBar(context, state, picked),
                    null => _buildListAppBar(context, state),
                  },
                  body: NotificationListener<ScrollNotification>(
                    onNotification: _onBodyScrollNotification,
                    child: SafeArea(bottom: false, child: _buildBody(context, state)),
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

/// A tab of the forum page kept while another tab shows, with where it was scrolled to.
class _KeepAliveTab extends StatefulWidget {
  const _KeepAliveTab({required this.child});

  final Widget child;

  @override
  State<_KeepAliveTab> createState() => _KeepAliveTabState();
}

class _KeepAliveTabState extends State<_KeepAliveTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// Tell why the post button of a forum may not lead anywhere: a [guest] needs to log in (offered here); otherwise the
/// forum's page said the account may not post in it, which may be wrong (the forum's own permissions of the forum and
/// of the member decide), so the editor is still offered and the forum answers there.
///
/// True when the editor is to be opened anyway.
Future<bool> showNewThreadUnavailableDialog(BuildContext context, {required bool guest}) async {
  final tr = context.t.forumPage.newThread;
  final choice = await showDialog<bool>(
    context: context,
    builder: (context) => CustomAlertDialog.sync(
      title: AppDialogTitle(
        icon: guest ? Icons.login_outlined : Icons.lock_outline,
        title: guest ? tr.guestTitle : tr.noPermissionTitle,
      ),
      content: Text(guest ? tr.guestMessage : tr.noPermissionMessage),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(context.t.general.cancel)),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(guest ? context.t.loginPage.login : tr.openAnyway),
        ),
      ],
    ),
  );
  if (!(choice ?? false) || !context.mounted) {
    return false;
  }
  if (guest) {
    await context.pushNamed(ScreenPaths.login);
    return false;
  }
  return true;
}
