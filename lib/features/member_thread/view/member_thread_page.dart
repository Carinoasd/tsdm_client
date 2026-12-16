import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/blocking/utils/block_filter.dart';
import 'package:tsdm_client/features/member_thread/cubit/member_thread_cubit.dart';
import 'package:tsdm_client/features/member_thread/utils/member_thread_url.dart';
import 'package:tsdm_client/features/moderate/repository/moderate_repository.dart';
import 'package:tsdm_client/features/moderate/widgets/thread_picking.dart';
import 'package:tsdm_client/features/my_thread/models/models.dart';
import 'package:tsdm_client/features/my_thread/repository/my_thread_repository.dart';
import 'package:tsdm_client/features/need_login/view/need_login_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/card/thread_card/thread_card.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/list_footer.dart';
import 'package:tsdm_client/widgets/list_skeleton.dart';
import 'package:tsdm_client/widgets/two_pane.dart';

/// The threads and the replies of another member ("TA的主题"), in the two tabs the forum's page has.
///
/// The member is located by [uid] and/or [username] as the link named them ([memberThreadUrl]); the account's own
/// lists open the "my threads" page instead (the route's redirect, [memberThreadRedirect]). The rows look as on the
/// "my threads" page. A member blocked on this device has their lists hidden, as their threads are everywhere else.
///
/// Opened from a thread ([fid], its forum), both lists can be limited to that forum or show all of it again.
class MemberThreadPage extends StatefulWidget {
  /// Constructor.
  const MemberThreadPage({
    this.uid,
    this.username,
    this.fid,
    this.initialTab = MemberThreadTab.thread,
    this.cubit,
    this.moderateRepository,
    super.key,
  });

  /// Uid of the member.
  final String? uid;

  /// Name of the member.
  final String? username;

  /// The forum the lists can be limited to, null to offer none.
  final int? fid;

  /// The tab shown first: the replies for a link to them (`type=reply`).
  final MemberThreadTab initialTab;

  /// Test seam: a cubit owned by the caller.
  final MemberThreadCubit? cubit;

  /// Where the management of the threads picked goes (tests); the app's client when null.
  final ModerateRepository? moderateRepository;

  @override
  State<MemberThreadPage> createState() => _MemberThreadPageState();
}

class _MemberThreadPageState extends State<MemberThreadPage> with SingleTickerProviderStateMixin, ListThreadPicking {
  late final TabController _tabController;

  @override
  late final ModerateRepository pickingRepository = widget.moderateRepository ?? ModerateRepository.network();

  /// [thread], a row of the threads tab, as a moderator may pick it.
  static ListPickableThread _pickable(MyThread thread) => (
    tid: thread.threadID,
    title: thread.title,
    fid: fidOfForumUrl(thread.forumUrl),
    authorUid: null,
    filtered: false,
  );

  late final MemberThreadCubit _cubit;
  final Map<MemberThreadTab, EasyRefreshController> _refreshControllers = {
    for (final tab in MemberThreadTab.values) tab: EasyRefreshController(controlFinishRefresh: true),
  };
  StreamSubscription<AuthStatus>? _authSubscription;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: MemberThreadTab.values.length,
      initialIndex: widget.initialTab.index,
      vsync: this,
    );
    // Threads are picked in the threads tab only.
    _tabController.addListener(() {
      if (_tabController.index != MemberThreadTab.thread.index) {
        stopPicking();
      }
    });
    _cubit =
        widget.cubit ??
        MemberThreadCubit(
          repository: MyThreadRepository(),
          uid: widget.uid,
          username: widget.username,
          fid: widget.fid,
        );
    // What the forum shows of the member depends on who asks: another account coming into use reloads both lists,
    // and so does a login of the account in use again while a list was refused (the forum may have dropped its
    // session, issue #25, and answered as to a guest). The status replayed to a new listener ended before: no login.
    final auth = context.readOrNull<AuthenticationRepository>();
    if (auth != null) {
      final replayed = auth.latestStatus;
      _authSubscription = auth.status.listen((status) {
        if (identical(status, replayed) || status is AuthStatusLoading) {
          return;
        }
        final lists = MemberThreadTab.values.map(_cubit.state.of);
        if (lists.every((e) => e.status == MemberThreadStatus.initial)) {
          return;
        }
        final changed = _cubit.askedUid != auth.effectiveCurrentUid;
        final refused = lists.any(
          (e) => e.status == MemberThreadStatus.needLogin || e.status == MemberThreadStatus.failed,
        );
        if (changed || (status is AuthStatusAuthed && refused)) {
          unawaited(_cubit.reloadAll());
        }
      });
    }
    for (final tab in MemberThreadTab.values) {
      unawaited(_cubit.load(tab));
    }
  }

  @override
  void dispose() {
    unawaited(_authSubscription?.cancel());
    if (widget.cubit == null) {
      unawaited(_cubit.close());
    }
    _tabController.dispose();
    for (final controller in _refreshControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Widget _buildTab(BuildContext context, MemberThreadState state, MemberThreadTab tab) {
    final list = state.of(tab);
    final controller = _refreshControllers[tab]!;
    switch (list.status) {
      case MemberThreadStatus.initial || MemberThreadStatus.loading:
        // The shape of the rows to come instead of a spinner over the whole tab.
        return const ThreadListSkeleton();
      case MemberThreadStatus.needLogin:
        return NeedLoginPage(
          backUri: GoRouterState.of(context).uri,
          needPop: true,
          popCallback: (_) async => _cubit.reloadAll(),
        );
      case MemberThreadStatus.notice:
        // The forum's own explanation (no such member, the forum closed), as it wrote it, or another page than the
        // list.
        final message = list.message;
        if (message == null || message.isEmpty) {
          // The app's own words in the place of the forum's: shown as they are, not converted.
          return ChineseDisplayHost(
            mode: ChineseDisplayMode.off,
            child: FailureView(
              failure: LoadFailure(LoadFailureKind.forumMessage, message: context.t.memberThreadPage.notList),
              onRetry: () => _cubit.load(tab),
            ),
          );
        }
        return FailureView(failure: LoadFailure.fromMessage(message), onRetry: () => _cubit.load(tab));
      case MemberThreadStatus.failed:
        return FailureView(failure: list.failure, onRetry: () => _cubit.load(tab));
      case MemberThreadStatus.success:
        break;
    }
    if (!list.refreshing) {
      controller.finishRefresh();
    }
    final tr = context.t.memberThreadPage;
    return EasyRefresh.builder(
      controller: controller,
      header: const MaterialHeader(),
      onRefresh: () async => _cubit.load(tab),
      childBuilder: (context, physics) => list.items.isEmpty
          ? AppScrollableStateView(
              physics: physics,
              child: AppStateView(
                icon: Icons.article_outlined,
                message: switch (tab) {
                  MemberThreadTab.thread => tr.emptyThread,
                  MemberThreadTab.reply => tr.emptyReply,
                },
                scrollable: false,
              ),
            )
          : AppCenteredList(
              builder: (context, side, _) => ListView.separated(
                // Where the rows were scrolled to is kept in the storage of the route, for each list asked: a tab
                // switched away from is built again once the switch is over, and opens where it was (GitHub #458); the
                // lists of the other choice of forum, or of another account, have their own place (their top at first).
                // Not kept alive as the tabs of a forum are: these lists scroll with the primary controller of the
                // route (the scroll keys of a keyboard, the status bar tap of iOS), meant for one list at a time; kept,
                // the tabs left would stay on it.
                key: PageStorageKey((tab, state.forumOnly, state.viewerUid)),
                physics: physics,
                padding: side.copyWith(top: 8).add(context.safePadding()),
                // The end of the list is its last item: built when it comes near, it asks the next page.
                itemCount: list.items.length + 1,
                itemBuilder: (context, index) => index < list.items.length
                    ? switch (tab) {
                        MemberThreadTab.thread => buildPickableCard(
                          context,
                          _pickable(list.items[index]),
                          (onPick, onStartPicking) =>
                              MyThreadCard(list.items[index], onPick: onPick, onStartPicking: onStartPicking),
                        ),
                        MemberThreadTab.reply => MyThreadCard(list.items[index]),
                      }
                    : ListFooter(
                        status: listFooterStatus(
                          hasMore: list.nextPageUrl != null,
                          loading: list.loadingMore || list.refreshing,
                          failed: list.loadMoreFailed,
                        ),
                        itemCount: list.items.length,
                        failure: list.failure,
                        onLoadMore: () async => _cubit.loadMore(tab),
                        onRetry: () async => _cubit.loadMore(tab),
                      ),
                separatorBuilder: (context, index) => appListSeparator,
              ),
            ),
    );
  }

  /// The lists, or what replaces them for a member blocked on this device: by uid, or by name while the uid is not
  /// known (a link by name answered by the web page, which names no uid on a single page), held back until the block
  /// list is known.
  bool _hidden(BuildContext context, MemberThreadState state) {
    final blockList = currentBlockList(context);
    final name = state.ownerName ?? widget.username;
    return switch (state.ownerUid) {
      final int uid => blockList.hides(uid),
      null when name != null && name.isNotEmpty =>
        !blockList.isKnown || blockList.users.any((e) => forumUsernameKey(e.username) == forumUsernameKey(name)),
      null => false,
    };
  }

  /// Whether the lists can be limited to the forum of the page: one given, the lists not hidden, and another member's
  /// lists of which at least one is a list (not the login prompt or the forum's message in both). Once limited, always
  /// (also when another account came into use and the lists turned out the own ones), to go back to all of it.
  bool _offersForumOnly(BuildContext context, MemberThreadState state, {required bool own}) =>
      (_cubit.fid ?? 0) > 0 &&
      !_hidden(context, state) &&
      (state.forumOnly ||
          (!own &&
              !MemberThreadTab.values.every((tab) {
                final status = state.of(tab).status;
                return status == MemberThreadStatus.needLogin || status == MemberThreadStatus.notice;
              })));

  Widget _buildBody(BuildContext context, MemberThreadState state) {
    final blockList = currentBlockList(context);
    if (_hidden(context, state)) {
      final tr = context.t.userBlock;
      if (!blockList.isKnown) {
        return AppStateView(
          icon: Icons.hourglass_empty_outlined,
          message: blockList.status == UserBlockListStatus.failed ? tr.loadFailedHint : tr.listPending,
        );
      }
      return AppStateView(icon: Icons.block_outlined, message: context.t.memberThreadPage.blocked);
    }
    return TabBarView(
      controller: _tabController,
      children: [for (final tab in MemberThreadTab.values) _buildTab(context, state, tab)],
    );
  }

  @override
  Widget build(BuildContext context) {
    // A wide window shows the thread tapped on the right of the list.
    return TwoPaneLayout(list: _buildPage(context));
  }

  /// The page, under the [TwoPaneLayout] of [build].
  Widget _buildPage(BuildContext context) {
    final tr = context.t.memberThreadPage;
    return BlocProvider.value(
      value: _cubit,
      child: MultiBlocListener(
        listeners: [
          // A refresh that failed keeps the rows on screen and says so; the end of the list tells a next page that
          // failed.
          for (final tab in MemberThreadTab.values)
            BlocListener<MemberThreadCubit, MemberThreadState>(
              listenWhen: (prev, curr) =>
                  prev.of(tab).refreshing &&
                  !curr.of(tab).refreshing &&
                  curr.of(tab).status == MemberThreadStatus.success &&
                  curr.of(tab).failure != null,
              listener: (context, state) => showRefreshFailedSnackBar(
                context,
                state.of(tab).failure,
                onRetry: () {
                  if (!_cubit.isClosed) {
                    unawaited(_cubit.load(tab));
                  }
                },
              ),
            ),
        ],
        child: BlocBuilder<MemberThreadCubit, MemberThreadState>(
          builder: (context, state) {
            final name = state.ownerName ?? widget.username;
            // A link naming the account in use in a way the route could not tell (`uid=00`, a name spelt otherwise):
            // the forum answered the own list.
            final own = state.ownerUid != null && state.ownerUid == state.viewerUid;
            watchPickingAccount(context);
            final tabBar = TabBar(
              controller: _tabController,
              tabs: [
                Tab(child: Text(context.t.myThreadPage.threadTab.title)),
                Tab(child: Text(context.t.myThreadPage.replyTab.title)),
              ],
            );
            return buildPickingPopScope(
              child: Scaffold(
                appBar:
                    buildPickingAppBar(
                      context,
                      [for (final thread in state.thread.items) _pickable(thread)],
                      onDone: () {
                        if (!_cubit.isClosed) {
                          unawaited(_cubit.load(MemberThreadTab.thread));
                        }
                      },
                      bottom: tabBar,
                    ) ??
                    AppBar(
                      title: Text(
                        own
                            ? context.t.myThreadPage.title
                            : (name == null || name.isEmpty ? tr.titleUnknown : tr.title(name: name)),
                      ),
                      actions: [
                        // One chip, narrow enough to leave the title its room on a phone: on, this forum only; off, all.
                        if (_offersForumOnly(context, state, own: own))
                          FilterChip(
                            key: const ValueKey('member-thread-scope'),
                            label: Text(tr.scopeForum),
                            selected: state.forumOnly,
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            onSelected: (v) => unawaited(_cubit.setForumOnly(forumOnly: v)),
                          ),
                        IconButton(
                          icon: const Icon(Icons.person_outline),
                          tooltip: context.t.profilePage.title,
                          onPressed: () async => context.pushNamed(
                            ScreenPaths.profile,
                            queryParameters: {
                              'uid': ?(state.ownerUid?.toString() ?? widget.uid),
                              if (state.ownerUid == null && widget.uid == null) 'username': ?name,
                            },
                          ),
                        ),
                      ],
                      bottom: tabBar,
                    ),
                body: SafeArea(bottom: false, child: _buildBody(context, state)),
              ),
            );
          },
        ),
      ),
    );
  }
}
