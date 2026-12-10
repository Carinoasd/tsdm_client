import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/online/models/online_members.dart';
import 'package:tsdm_client/features/online/repository/online_repository.dart';
import 'package:tsdm_client/utils/drop_emit_after_close.dart';
import 'package:tsdm_client/utils/load_failure.dart';

/// Where an online list stands.
enum OnlineListStatus {
  /// Nothing asked yet.
  initial,

  /// The first page is loading.
  loading,

  /// The forum asked to log in.
  needLogin,

  /// The list is there.
  success,

  /// The first page failed.
  failure,
}

/// State of an online list ([OnlineListCubit]).
@immutable
final class OnlineListState {
  /// Constructor.
  const OnlineListState({
    this.status = OnlineListStatus.initial,
    this.members = const [],
    this.page = 1,
    this.hasMore = false,
    this.total,
    this.memberCount,
    this.invisibleCount,
    this.seeInvisible = false,
    this.refreshing = false,
    this.loadingMore = false,
    this.loadMoreFailed = false,
    this.failure,
  });

  /// Status.
  final OnlineListStatus status;

  /// The members loaded so far.
  final List<OnlineMember> members;

  /// The last page loaded.
  final int page;

  /// There is a next page.
  final bool hasMore;

  /// Members there are to list (every page), when told.
  final int? total;

  /// Members online on the whole forum.
  final int? memberCount;

  /// Invisible members online, when the account sees them.
  final int? invisibleCount;

  /// The account sees the invisible members.
  final bool seeInvisible;

  /// Reloading the first page with the list shown.
  final bool refreshing;

  /// Loading the next page.
  final bool loadingMore;

  /// The next page failed: what was loaded stays, the end of the list retries.
  final bool loadMoreFailed;

  /// Why the last load failed; null once one succeeded.
  final LoadFailure? failure;

  /// A copy with the given fields replaced; [failure] is replaced whatever its value.
  OnlineListState copyWith({
    required LoadFailure? failure,
    OnlineListStatus? status,
    List<OnlineMember>? members,
    int? page,
    bool? hasMore,
    int? total,
    int? memberCount,
    int? invisibleCount,
    bool? seeInvisible,
    bool? refreshing,
    bool? loadingMore,
    bool? loadMoreFailed,
  }) => OnlineListState(
    status: status ?? this.status,
    members: members ?? this.members,
    page: page ?? this.page,
    hasMore: hasMore ?? this.hasMore,
    total: total ?? this.total,
    memberCount: memberCount ?? this.memberCount,
    invisibleCount: invisibleCount ?? this.invisibleCount,
    seeInvisible: seeInvisible ?? this.seeInvisible,
    refreshing: refreshing ?? this.refreshing,
    loadingMore: loadingMore ?? this.loadingMore,
    loadMoreFailed: loadMoreFailed ?? this.loadMoreFailed,
    failure: failure,
  );
}

/// One online list of the app API: the members online page by page ([OnlineScope.members]) or the friends online
/// ([OnlineScope.friends], one answer).
final class OnlineListCubit extends Cubit<OnlineListState> with DropEmitAfterClose {
  /// Constructor.
  OnlineListCubit(this._repository, this.scope) : super(const OnlineListState());

  final OnlineRepository _repository;

  /// The list shown.
  final OnlineScope scope;

  static LoadFailure _failureOf(Object e) => switch (e) {
    IdentityChangedException() => LoadFailure(LoadFailureKind.accountChanged),
    OnlineLoginRequired() => LoadFailure(LoadFailureKind.needLogin),
    // What the request ran into, as the app's last failed request tells it (no network, a timeout, the site's check).
    _ => LoadFailure.lastRequest(),
  };

  /// Load the first page; with the list shown already it is a refresh that keeps it on failure.
  Future<void> load() async {
    final shown = state.status == OnlineListStatus.success;
    emit(
      shown
          ? state.copyWith(refreshing: true, failure: state.failure)
          : state.copyWith(status: OnlineListStatus.loading, failure: null),
    );
    try {
      final answer = await _repository.fetch(scope);
      if (isClosed) return;
      emit(
        OnlineListState(
          status: OnlineListStatus.success,
          members: answer.members,
          hasMore: answer.hasMore,
          total: answer.total ?? answer.members.length,
          memberCount: answer.memberCount,
          invisibleCount: answer.invisibleCount,
          seeInvisible: answer.seeInvisible,
        ),
      );
    } on Object catch (e) {
      if (isClosed) return;
      if (e is OnlineLoginRequired) {
        emit(state.copyWith(status: OnlineListStatus.needLogin, refreshing: false, failure: null));
        return;
      }
      final failure = _failureOf(e);
      emit(
        shown
            ? state.copyWith(refreshing: false, failure: failure)
            : state.copyWith(status: OnlineListStatus.failure, refreshing: false, failure: failure),
      );
    }
  }

  /// Load the next page of the members ([OnlineScope.members]).
  Future<void> loadMore() async {
    if (scope != OnlineScope.members || !state.hasMore || state.loadingMore || state.refreshing) {
      return;
    }
    emit(state.copyWith(loadingMore: true, loadMoreFailed: false, failure: state.failure));
    try {
      final answer = await _repository.fetch(scope, page: state.page + 1);
      if (isClosed) return;
      // A member may move from one page to the next as others become active: listed once.
      final seen = {for (final m in state.members) m.uid};
      emit(
        state.copyWith(
          members: [...state.members, ...answer.members.where((m) => seen.add(m.uid))],
          page: answer.page,
          hasMore: answer.hasMore,
          total: answer.total,
          memberCount: answer.memberCount,
          invisibleCount: answer.invisibleCount,
          seeInvisible: answer.seeInvisible,
          loadingMore: false,
          failure: null,
        ),
      );
    } on Object catch (e) {
      if (isClosed) return;
      emit(state.copyWith(loadingMore: false, loadMoreFailed: true, failure: _failureOf(e)));
    }
  }
}
