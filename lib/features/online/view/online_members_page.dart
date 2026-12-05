import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/extensions/date_time.dart';
import 'package:tsdm_client/features/friend/models/models.dart';
import 'package:tsdm_client/features/friend/widgets/friend_card.dart';
import 'package:tsdm_client/features/need_login/view/need_login_page.dart';
import 'package:tsdm_client/features/online/cubit/online_list_cubit.dart';
import 'package:tsdm_client/features/online/models/online_members.dart';
import 'package:tsdm_client/features/online/repository/online_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/list_footer.dart';
import 'package:tsdm_client/widgets/list_skeleton.dart';

/// The members online now, from the forum's app API (plugin 4.2.0, [OnlineRepository]): every member page by page,
/// and the friends of the account in use. The invisible members are listed to the forum's administrators and super
/// moderators only, marked as such.
class OnlineMembersPage extends StatefulWidget {
  /// Constructor.
  const OnlineMembersPage({this.repository, super.key});

  /// Repository of the lists; the forum's when null (tests inject their own).
  final OnlineRepository? repository;

  @override
  State<OnlineMembersPage> createState() => _OnlineMembersPageState();
}

class _OnlineMembersPageState extends State<OnlineMembersPage> with SingleTickerProviderStateMixin {
  late final OnlineRepository _repository = widget.repository ?? OnlineRepository();
  late final TabController _tabs = TabController(length: 2, vsync: this);
  late final OnlineListCubit _members = OnlineListCubit(_repository, OnlineScope.members);
  late final OnlineListCubit _friends = OnlineListCubit(_repository, OnlineScope.friends);

  @override
  void initState() {
    super.initState();
    unawaited(_members.load());
    unawaited(_friends.load());
  }

  @override
  void dispose() {
    _tabs.dispose();
    unawaited(_members.close());
    unawaited(_friends.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.friendPage.online;
    return Scaffold(
      appBar: AppBar(
        title: BlocBuilder<OnlineListCubit, OnlineListState>(
          bloc: _members,
          builder: (context, state) {
            final count = state.memberCount;
            return count == null
                ? Text(tr.title)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(tr.title),
                      Text(tr.subtitle(count: count), style: Theme.of(context).textTheme.bodySmall, maxLines: 1),
                    ],
                  );
          },
        ),
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            Tab(key: const ValueKey('online-tab-all'), text: tr.tabAll),
            Tab(key: const ValueKey('online-tab-friends'), text: tr.tabFriends),
          ],
        ),
      ),
      body: SafeArea(
        bottom: false,
        child: TabBarView(
          controller: _tabs,
          children: [
            _OnlineList(cubit: _members, emptyMessage: tr.empty),
            _OnlineList(cubit: _friends, emptyMessage: tr.emptyFriends),
          ],
        ),
      ),
    );
  }
}

/// One online list: pull to refresh, the next page asked at its end.
class _OnlineList extends StatefulWidget {
  const _OnlineList({required this.cubit, required this.emptyMessage});

  final OnlineListCubit cubit;

  final String emptyMessage;

  @override
  State<_OnlineList> createState() => _OnlineListState();
}

class _OnlineListState extends State<_OnlineList> with AutomaticKeepAliveClientMixin {
  final _refresh = EasyRefreshController(controlFinishRefresh: true);
  final _scroll = ScrollController();

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _refresh.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// [member] as a card of the friends list: the group and how long ago it was last active under the name.
  Friend _friendOf(BuildContext context, OnlineMember member) => Friend(
    uid: '${member.uid}',
    username: member.username,
    avatarUrl: avatarUrlOfUid('${member.uid}'),
    groupName: member.groupTitle,
    visitedText: member.lastActivity?.elapsedTillNow(context),
  );

  Widget _buildList(BuildContext context, OnlineListState state) {
    final cubit = widget.cubit;
    return EasyRefresh.builder(
      controller: _refresh,
      scrollController: _scroll,
      header: const MaterialHeader(),
      onRefresh: cubit.load,
      childBuilder: (context, physics) => AppCenteredList(
        builder: (context, side, width) {
          final padding = side.copyWith(top: 12, bottom: 12).add(context.safePadding());
          if (state.members.isEmpty) {
            return ListView(
              physics: physics,
              controller: _scroll,
              padding: padding,
              children: [
                const SizedBox(height: 32),
                AppStateView(icon: Icons.people_outline, message: widget.emptyMessage, scrollable: false),
              ],
            );
          }
          final columns = appColumnsFor(width);
          final gap = width < 600 ? appSurfaceGapCompact : appSurfaceGap;
          final rows = appRowCount(state.members.length, columns);
          return ListView.separated(
            physics: physics,
            controller: _scroll,
            padding: padding,
            itemCount: rows + 1,
            itemBuilder: (context, row) => row == rows
                ? ListFooter(
                    status: listFooterStatus(
                      hasMore: state.hasMore,
                      loading: state.loadingMore || state.refreshing,
                      failed: state.loadMoreFailed,
                    ),
                    itemCount: state.members.length,
                    failure: state.failure,
                    onLoadMore: cubit.loadMore,
                    onRetry: cubit.loadMore,
                  )
                : AppColumnsRow(
                    row: row,
                    columns: columns,
                    count: state.members.length,
                    gap: gap,
                    itemBuilder: (context, index) {
                      final member = state.members[index];
                      return FriendCard(
                        _friendOf(context, member),
                        key: ValueKey('online-member-${member.uid}'),
                        invisible: member.invisible,
                      );
                    },
                  ),
            separatorBuilder: (context, index) => SizedBox(height: gap),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return BlocConsumer<OnlineListCubit, OnlineListState>(
      bloc: widget.cubit,
      listenWhen: (prev, curr) => prev.refreshing && !curr.refreshing,
      listener: (context, state) {
        _refresh.finishRefresh();
        // A refresh that failed keeps the list on screen and says so.
        if (state.status == OnlineListStatus.success && state.failure != null && !state.loadMoreFailed) {
          showRefreshFailedSnackBar(context, state.failure, onRetry: widget.cubit.load);
        }
      },
      builder: (context, state) => switch (state.status) {
        OnlineListStatus.initial || OnlineListStatus.loading => const ThreadListSkeleton(),
        OnlineListStatus.needLogin => NeedLoginPage(
          backUri: GoRouterState.of(context).uri,
          needPop: true,
          popCallback: (_) => widget.cubit.load(),
        ),
        OnlineListStatus.failure => FailureView(failure: state.failure, onRetry: widget.cubit.load),
        OnlineListStatus.success => _buildList(context, state),
      },
    );
  }
}

/// The members online page: [OnlineMembersPage] when the forum's plugin has the online lists (`status` says so,
/// asked first when not known yet), the forum's own page ([fallback]) otherwise.
class OnlineMembersGate extends StatefulWidget {
  /// Constructor.
  const OnlineMembersGate({required this.fallback, super.key});

  /// The page read from the forum's own page.
  final WidgetBuilder fallback;

  @override
  State<OnlineMembersGate> createState() => _OnlineMembersGateState();
}

class _OnlineMembersGateState extends State<OnlineMembersGate> {
  /// Whether the plugin has the online lists; null until `status` told.
  bool? _api = TsdmAppApi.knowsOnline ? true : null;

  @override
  void initState() {
    super.initState();
    if (_api == null) {
      unawaited(() async {
        await TsdmAppApi.ensureStatus(getIt.get<NetClientProvider>());
        if (mounted) {
          setState(() => _api = TsdmAppApi.knowsOnline);
        }
      }());
    }
  }

  @override
  Widget build(BuildContext context) => switch (_api) {
    true => const OnlineMembersPage(),
    false => widget.fallback(context),
    null => Scaffold(
      appBar: AppBar(title: Text(context.t.friendPage.online.title)),
      body: const ThreadListSkeleton(),
    ),
  };
}
