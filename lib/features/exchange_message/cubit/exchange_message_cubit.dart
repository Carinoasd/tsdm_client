import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/exchange_message/models/exchange_message.dart';
import 'package:tsdm_client/features/exchange_message/repository/exchange_message_repository.dart';
import 'package:tsdm_client/utils/load_failure.dart';

/// Where a page of the exchange messages stands.
enum ExchangeLoadStatus {
  /// Nothing asked yet.
  initial,

  /// The first answer is loading.
  loading,

  /// The forum asked to log in.
  needLogin,

  /// The plugin gave no usable answer: the page offers the forum's web page.
  web,

  /// The message is none of the account's (the detail only).
  notFound,

  /// Shown.
  success,

  /// The request failed.
  failure,
}

LoadFailure _failureOf(Object e) => switch (e) {
  IdentityChangedException() => LoadFailure(LoadFailureKind.accountChanged),
  ExchangeLoginRequired() => LoadFailure(LoadFailureKind.needLogin),
  // What the request ran into, as the app's last failed request tells it (no network, a timeout, the site's check).
  _ => LoadFailure.lastRequest(),
};

/// State of the exchange message list ([ExchangeMessageListCubit]).
@immutable
final class ExchangeMessageListState {
  /// Constructor.
  const ExchangeMessageListState({
    this.status = ExchangeLoadStatus.initial,
    this.messages = const [],
    this.cancelNotices = const [],
    this.page = 1,
    this.hasMore = false,
    this.refreshing = false,
    this.loadingMore = false,
    this.loadMoreFailed = false,
    this.failure,
  });

  /// Status.
  final ExchangeLoadStatus status;

  /// The rows loaded so far, the latest first.
  final List<ExchangeMessageSummary> messages;

  /// The unread notices of cancelled mirrors (of the first page's answer).
  final List<ExchangeCancelNotice> cancelNotices;

  /// The last page loaded.
  final int page;

  /// There is a next page.
  final bool hasMore;

  /// Reloading the first page with the list shown.
  final bool refreshing;

  /// Loading the next page.
  final bool loadingMore;

  /// The next page failed: what was loaded stays, the end of the list retries.
  final bool loadMoreFailed;

  /// Why the last load failed; null once one succeeded.
  final LoadFailure? failure;

  /// A copy with the given fields replaced; [failure] is replaced whatever its value.
  ExchangeMessageListState copyWith({
    required LoadFailure? failure,
    ExchangeLoadStatus? status,
    List<ExchangeMessageSummary>? messages,
    List<ExchangeCancelNotice>? cancelNotices,
    int? page,
    bool? hasMore,
    bool? refreshing,
    bool? loadingMore,
    bool? loadMoreFailed,
  }) => ExchangeMessageListState(
    status: status ?? this.status,
    messages: messages ?? this.messages,
    cancelNotices: cancelNotices ?? this.cancelNotices,
    page: page ?? this.page,
    hasMore: hasMore ?? this.hasMore,
    refreshing: refreshing ?? this.refreshing,
    loadingMore: loadingMore ?? this.loadingMore,
    loadMoreFailed: loadMoreFailed ?? this.loadMoreFailed,
    failure: failure,
  );
}

/// The list of the exchange messages of the account in use, page by page.
final class ExchangeMessageListCubit extends Cubit<ExchangeMessageListState> {
  /// Constructor.
  ExchangeMessageListCubit(this._repository) : super(const ExchangeMessageListState());

  final ExchangeMessageRepository _repository;

  /// Load the first page; with the list shown already it is a refresh that keeps it on failure.
  Future<void> load() async {
    final shown = state.status == ExchangeLoadStatus.success;
    emit(
      shown
          ? state.copyWith(refreshing: true, failure: state.failure)
          : state.copyWith(status: ExchangeLoadStatus.loading, failure: null),
    );
    try {
      final answer = await _repository.list();
      if (isClosed) return;
      emit(
        ExchangeMessageListState(
          status: ExchangeLoadStatus.success,
          messages: answer.messages,
          cancelNotices: answer.cancelNotices,
          page: answer.page,
          hasMore: answer.hasMore,
        ),
      );
    } on Object catch (e) {
      if (isClosed) return;
      if (e is ExchangeLoginRequired) {
        emit(state.copyWith(status: ExchangeLoadStatus.needLogin, refreshing: false, failure: null));
        return;
      }
      if (e is ExchangeNotAnswered && !shown) {
        emit(state.copyWith(status: ExchangeLoadStatus.web, refreshing: false, failure: null));
        return;
      }
      final failure = _failureOf(e);
      emit(
        shown
            ? state.copyWith(refreshing: false, failure: failure)
            : state.copyWith(status: ExchangeLoadStatus.failure, refreshing: false, failure: failure),
      );
    }
  }

  /// Load the next page.
  Future<void> loadMore() async {
    if (!state.hasMore || state.loadingMore || state.refreshing) {
      return;
    }
    emit(state.copyWith(loadingMore: true, loadMoreFailed: false, failure: state.failure));
    try {
      final answer = await _repository.list(page: state.page + 1);
      if (isClosed) return;
      // A new message moves the rows down a place: one seen on the page before is listed once.
      final seen = {for (final m in state.messages) m.hhid};
      emit(
        state.copyWith(
          messages: [...state.messages, ...answer.messages.where((m) => seen.add(m.hhid))],
          page: answer.page,
          hasMore: answer.hasMore,
          loadingMore: false,
          failure: null,
        ),
      );
    } on Object catch (e) {
      if (isClosed) return;
      emit(state.copyWith(loadingMore: false, loadMoreFailed: true, failure: _failureOf(e)));
    }
  }

  /// The message [hhid] was opened (which marks it read on the forum): its row read, its cancel notice gone.
  void markOpened(int hhid) {
    if (state.status != ExchangeLoadStatus.success) {
      return;
    }
    emit(
      state.copyWith(
        messages: [for (final m in state.messages) m.hhid == hhid && !m.read ? m.asRead() : m],
        cancelNotices: state.cancelNotices.where((n) => n.hhid != hhid).toList(),
        failure: state.failure,
      ),
    );
  }
}

/// State of an exchange message ([ExchangeMessageDetailCubit]).
@immutable
final class ExchangeMessageDetailState {
  /// Constructor.
  const ExchangeMessageDetailState({
    this.status = ExchangeLoadStatus.initial,
    this.detail,
    this.notFoundMessage = '',
    this.failure,
  });

  /// Status.
  final ExchangeLoadStatus status;

  /// The message, once loaded.
  final ExchangeMessageDetail? detail;

  /// The forum's words when the message is none of the account's.
  final String notFoundMessage;

  /// Why the load failed.
  final LoadFailure? failure;
}

/// One exchange message of the account in use. Loading it marks it read on the forum: [load] runs when the member
/// opens the message, and again only when the member asks for it.
final class ExchangeMessageDetailCubit extends Cubit<ExchangeMessageDetailState> {
  /// Constructor.
  ExchangeMessageDetailCubit(this._repository, this.hhid) : super(const ExchangeMessageDetailState());

  final ExchangeMessageRepository _repository;

  /// The message shown.
  final int hhid;

  /// Load the message.
  Future<void> load() async {
    emit(const ExchangeMessageDetailState(status: ExchangeLoadStatus.loading));
    try {
      final detail = await _repository.detail(hhid);
      if (isClosed) return;
      emit(ExchangeMessageDetailState(status: ExchangeLoadStatus.success, detail: detail));
    } on Object catch (e) {
      if (isClosed) return;
      emit(switch (e) {
        ExchangeLoginRequired() => const ExchangeMessageDetailState(status: ExchangeLoadStatus.needLogin),
        ExchangeNotAnswered() => const ExchangeMessageDetailState(status: ExchangeLoadStatus.web),
        ExchangeMessageNotFound(:final message) => ExchangeMessageDetailState(
          status: ExchangeLoadStatus.notFound,
          notFoundMessage: message,
        ),
        _ => ExchangeMessageDetailState(status: ExchangeLoadStatus.failure, failure: _failureOf(e)),
      });
    }
  }
}
