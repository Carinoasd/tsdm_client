import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/friend/bloc/friend_bloc.dart';
import 'package:tsdm_client/features/friend/repository/friend_repository.dart';
import 'package:tsdm_client/features/friend/widgets/friend_card.dart';
import 'package:tsdm_client/features/need_login/view/need_login_page.dart';
import 'package:tsdm_client/features/online/repository/online_repository.dart';
import 'package:tsdm_client/features/online/view/online_members_page.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/list_footer.dart';
import 'package:tsdm_client/widgets/list_skeleton.dart';

/// Page listing the friends of a user.
///
/// The user is located by [uid] (preferred) or [username]; when both are null the current user's list is shown.
/// With [visitor] it lists the recent visitors of the current user instead, with [online] the members online now: from
/// the forum's app API when its plugin has the online lists ([OnlineMembersGate]), else from the forum's own page.
/// The own list marks the friends online now, when the plugin tells them.
class FriendPage extends StatefulWidget {
  /// Constructor.
  const FriendPage({this.uid, this.username, this.visitor = false, this.online = false, super.key});

  /// Show the recent visitors of the current user.
  final bool visitor;

  /// Show the members online now (`view=online&type=member`).
  final bool online;

  /// Uid of the user whose friends are listed.
  final String? uid;

  /// Username of the user whose friends are listed.
  final String? username;

  @override
  State<FriendPage> createState() => _FriendPageState();
}

class _FriendPageState extends State<FriendPage> {
  final _refreshController = EasyRefreshController(controlFinishRefresh: true);
  final _scrollController = ScrollController();

  /// Uids of the friends online now, on the own list; empty until the plugin told them.
  Set<int> _onlineFriends = const {};

  @override
  void initState() {
    super.initState();
    if (!widget.visitor && !widget.online) {
      unawaited(_loadOnlineFriends());
    }
  }

  /// Whether the list is the one of the account in use: no member named, or the account's own uid.
  bool _isOwnList(BuildContext context) {
    final selfUid = context.read<AuthenticationRepository>().currentUser?.uid;
    return (widget.uid == null && widget.username == null) || (selfUid != null && widget.uid == '$selfUid');
  }

  Future<void> _loadOnlineFriends() async {
    if (!_isOwnList(context) || context.read<AuthenticationRepository>().currentUser?.uid == null) {
      return;
    }
    if (!TsdmAppApi.knowsOnline) {
      await TsdmAppApi.ensureStatus(getIt.get<NetClientProvider>());
      if (!TsdmAppApi.knowsOnline) {
        return;
      }
    }
    final online = await OnlineRepository().onlineFriends();
    if (mounted) {
      setState(() => _onlineFriends = online);
    }
  }

  @override
  void dispose() {
    _refreshController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Widget _buildList(BuildContext context, FriendState state) {
    final tr = context.t.friendPage;
    final visitor = widget.visitor;
    final own = _isOwnList(context);
    if (!state.refreshing) {
      _refreshController.finishRefresh();
    }
    final bloc = context.read<FriendBloc>();
    return EasyRefresh.builder(
      controller: _refreshController,
      scrollController: _scrollController,
      header: const MaterialHeader(),
      onRefresh: () {
        bloc.add(const FriendRefreshRequested());
        if (!visitor && !widget.online) {
          unawaited(_loadOnlineFriends());
        }
      },
      childBuilder: (context, physics) => AppCenteredList(
        builder: (context, side, width) {
          final padding = side.copyWith(top: 12, bottom: 12).add(context.safePadding());
          if (state.items.isEmpty) {
            // The own list says how friends get in it; another member's is just empty.
            final online = widget.online;
            return ListView(
              physics: physics,
              controller: _scrollController,
              padding: padding,
              children: [
                sizedBoxW32H32,
                AppStateView(
                  icon: visitor ? Icons.visibility_outlined : Icons.people_outline,
                  message: online ? tr.online.empty : (visitor ? tr.visitor.empty : (own ? tr.empty : tr.emptyOther)),
                  detail: !visitor && !online && own ? tr.emptyHint : null,
                  scrollable: false,
                ),
              ],
            );
          }
          // Two columns on wide windows; each row holds up to two friend cards.
          final columns = appColumnsFor(width);
          final gap = width < 600 ? appSurfaceGapCompact : appSurfaceGap;
          final rows = appRowCount(state.items.length, columns);
          return ListView.separated(
            physics: physics,
            controller: _scrollController,
            padding: padding,
            // The end of the list is its last row: built when it comes near, it asks the next page.
            itemCount: rows + 1,
            itemBuilder: (context, row) => row == rows
                ? ListFooter(
                    status: listFooterStatus(
                      hasMore: state.nextPageUrl != null,
                      loading: state.loadingMore || state.refreshing,
                      failed: state.loadMoreFailed,
                    ),
                    itemCount: state.items.length,
                    failure: state.failure,
                    onLoadMore: () => bloc.add(const FriendLoadMoreRequested()),
                    onRetry: () => bloc.add(const FriendLoadMoreRequested()),
                  )
                : AppColumnsRow(
                    row: row,
                    columns: columns,
                    count: state.items.length,
                    gap: gap,
                    itemBuilder: (context, index) => FriendCard(
                      state.items[index],
                      visitor: visitor,
                      online: _onlineFriends.contains(int.tryParse(state.items[index].uid)),
                    ),
                  ),
            separatorBuilder: (context, index) => SizedBox(height: gap),
          );
        },
      ),
    );
  }

  Widget _buildBody(BuildContext context, FriendState state) => switch (state.status) {
    // The shape of the friends to come instead of a spinner over the whole page.
    FriendStatus.initial || FriendStatus.loading => const ThreadListSkeleton(),
    FriendStatus.needLogin => NeedLoginPage(
      backUri: GoRouterState.of(context).uri,
      needPop: true,
      popCallback: (context) => context.read<FriendBloc>().add(const FriendLoadRequested()),
    ),
    // The forum's own explanation (privacy settings, no such member), as it wrote it.
    FriendStatus.notice => FailureView(
      failure: LoadFailure.fromMessage(state.message ?? ''),
      onRetry: () => context.read<FriendBloc>().add(const FriendLoadRequested()),
    ),
    FriendStatus.failure => FailureView(
      failure: state.failure,
      onRetry: () => context.read<FriendBloc>().add(const FriendLoadRequested()),
    ),
    FriendStatus.success => _buildList(context, state),
  };

  Widget _buildTitle(BuildContext context, FriendState state) {
    final tr = context.t.friendPage;
    if (widget.visitor) {
      return Text(tr.visitor.title);
    }
    if (widget.online) {
      // The members the forum counts online (`count`, the invisible ones too), as its homepage prints "N 会员".
      final count = state.totalCount;
      return count == null
          ? Text(tr.online.title)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(tr.online.title),
                Text(tr.online.subtitle(count: count), style: Theme.of(context).textTheme.bodySmall, maxLines: 1),
              ],
            );
    }
    final name = state.ownerName ?? widget.username;
    final count = state.totalCount;
    final String? subtitle;
    if (name == null) {
      subtitle = count == null ? null : tr.subtitleCountOnly(count: count);
    } else {
      subtitle = count == null ? name : tr.subtitle(name: name, count: count);
    }
    if (subtitle == null) {
      return Text(tr.title);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(tr.title),
        Text(subtitle, style: Theme.of(context).textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.friendPage;
    // No target given: show the current user's list.
    final selfUid = context.read<AuthenticationRepository>().currentUser?.uid;
    final uid = widget.uid ?? (widget.username == null ? selfUid?.toString() : null);
    if (widget.online && uid != null) {
      return OnlineMembersGate(fallback: (context) => _buildWebPage(context, uid));
    }
    if (uid == null && widget.username == null) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            widget.online
                ? tr.online.title
                : widget.visitor
                ? tr.visitor.title
                : tr.title,
          ),
        ),
        body: NeedLoginPage(backUri: GoRouterState.of(context).uri, needPop: true),
      );
    }
    return _buildWebPage(context, uid);
  }

  /// The list read from the forum's own pages.
  Widget _buildWebPage(BuildContext context, String? uid) {
    return MultiRepositoryProvider(
      providers: [RepositoryProvider(create: (_) => const FriendRepository())],
      child: BlocProvider(
        create: (context) => FriendBloc(
          friendRepository: context.repo(),
          firstPageUrl: widget.online
              ? FriendRepository.onlineListUrl
              : widget.visitor
              ? FriendRepository.visitorListUrl
              : FriendRepository.listUrl(uid: uid, username: widget.username),
        )..add(const FriendLoadRequested()),
        child: BlocListener<FriendBloc, FriendState>(
          // A refresh that failed keeps the friends on screen and says so.
          listenWhen: (prev, curr) =>
              prev.refreshing && !curr.refreshing && curr.status == FriendStatus.success && curr.failure != null,
          listener: (context, state) {
            final bloc = context.read<FriendBloc>();
            showRefreshFailedSnackBar(
              context,
              state.failure,
              onRetry: () {
                if (!bloc.isClosed) {
                  bloc.add(const FriendRefreshRequested());
                }
              },
            );
          },
          child: BlocBuilder<FriendBloc, FriendState>(
            builder: (context, state) => Scaffold(
              appBar: AppBar(title: _buildTitle(context, state)),
              body: SafeArea(bottom: false, child: _buildBody(context, state)),
            ),
          ),
        ),
      ),
    );
  }
}
