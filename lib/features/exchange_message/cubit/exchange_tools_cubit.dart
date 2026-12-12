import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/exchange_message/cubit/exchange_message_cubit.dart';
import 'package:tsdm_client/features/exchange_message/models/exchange_message.dart';
import 'package:tsdm_client/features/exchange_message/repository/exchange_message_repository.dart';
import 'package:tsdm_client/utils/drop_emit_after_close.dart';
import 'package:tsdm_client/utils/load_failure.dart';

/// State of a list of the exchange tools read page by page ([ExchangePagedCubit]): the rows of type [R] loaded so far
/// and the last answer [A] (its totals, tabs and forms).
@immutable
final class ExchangePagedState<A, R> {
  /// Constructor.
  const ExchangePagedState({
    this.status = ExchangeLoadStatus.initial,
    this.answer,
    this.rows = const [],
    this.page = 1,
    this.firstPageRows = 0,
    this.hasMore = false,
    this.refreshing = false,
    this.loadingMore = false,
    this.loadMoreFailed = false,
    this.notFoundMessage = '',
    this.notFoundKey = '',
    this.failure,
  });

  /// Status.
  final ExchangeLoadStatus status;

  /// How many of [rows] came with the first page.
  final int firstPageRows;

  /// The last answer, once one was read.
  final A? answer;

  /// The rows loaded so far.
  final List<R> rows;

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

  /// The forum's words when the account may not open the page ([ExchangeLoadStatus.notFound]).
  final String notFoundMessage;

  /// The plugin's `message_key` of [notFoundMessage].
  final String notFoundKey;

  /// Why the last load failed; null once one succeeded.
  final LoadFailure? failure;

  /// A copy with the given fields replaced; [failure] is replaced whatever its value.
  ExchangePagedState<A, R> copyWith({
    required LoadFailure? failure,
    ExchangeLoadStatus? status,
    A? answer,
    List<R>? rows,
    int? page,
    bool? hasMore,
    bool? refreshing,
    bool? loadingMore,
    bool? loadMoreFailed,
  }) => ExchangePagedState(
    status: status ?? this.status,
    answer: answer ?? this.answer,
    rows: rows ?? this.rows,
    page: page ?? this.page,
    firstPageRows: firstPageRows,
    hasMore: hasMore ?? this.hasMore,
    refreshing: refreshing ?? this.refreshing,
    loadingMore: loadingMore ?? this.loadingMore,
    loadMoreFailed: loadMoreFailed ?? this.loadMoreFailed,
    notFoundMessage: notFoundMessage,
    notFoundKey: notFoundKey,
    failure: failure,
  );
}

/// A list of the exchange tools of the account in use (its mirrors, the dead-link reports it received, a tab of the
/// moderators' management), page by page: `fetch` reads a page, `rowsOf`, `pageOf` and `hasMoreOf` read an answer,
/// `idOf` tells a row seen on the page before (the rows move while a page is read).
final class ExchangePagedCubit<A, R> extends Cubit<ExchangePagedState<A, R>> with DropEmitAfterClose {
  /// Constructor.
  ExchangePagedCubit({
    required Future<A> Function(int page) fetch,
    required List<R> Function(A answer) rowsOf,
    required int Function(A answer) pageOf,
    required bool Function(A answer) hasMoreOf,
    required int Function(R row) idOf,
  }) : _fetch = fetch,
       _rowsOf = rowsOf,
       _pageOf = pageOf,
       _hasMoreOf = hasMoreOf,
       _idOf = idOf,
       super(ExchangePagedState<A, R>());

  final Future<A> Function(int page) _fetch;
  final List<R> Function(A answer) _rowsOf;
  final int Function(A answer) _pageOf;
  final bool Function(A answer) _hasMoreOf;
  final int Function(R row) _idOf;

  /// Load the first page; with the list shown already it is a refresh that keeps it on failure ([fresh] false), or a
  /// load from nothing ([fresh] true: another order of the rows).
  Future<void> load({bool fresh = false}) async {
    final shown = !fresh && state.status == ExchangeLoadStatus.success;
    emit(
      shown
          ? state.copyWith(refreshing: true, failure: state.failure)
          : ExchangePagedState<A, R>(status: ExchangeLoadStatus.loading),
    );
    try {
      final answer = await _fetch(1);
      if (isClosed) return;
      emit(
        ExchangePagedState<A, R>(
          status: ExchangeLoadStatus.success,
          answer: answer,
          rows: _rowsOf(answer),
          page: _pageOf(answer),
          firstPageRows: _rowsOf(answer).length,
          hasMore: _hasMoreOf(answer),
        ),
      );
    } on Object catch (e) {
      if (isClosed) return;
      emit(switch (e) {
        ExchangeLoginRequired() => ExchangePagedState<A, R>(status: ExchangeLoadStatus.needLogin),
        ExchangeNotAnswered() when !shown => ExchangePagedState<A, R>(status: ExchangeLoadStatus.web),
        ExchangeMessageNotFound(:final message, :final key) => ExchangePagedState<A, R>(
          status: ExchangeLoadStatus.notFound,
          notFoundMessage: message,
          notFoundKey: key,
        ),
        // The account changed meanwhile: the rows shown are another account's, never kept on screen.
        IdentityChangedException() => ExchangePagedState<A, R>(
          status: ExchangeLoadStatus.failure,
          failure: exchangeLoadFailureOf(e),
        ),
        _ when !shown => ExchangePagedState<A, R>(
          status: ExchangeLoadStatus.failure,
          failure: exchangeLoadFailureOf(e),
        ),
        // A refresh that failed keeps the list on screen and says so.
        _ => state.copyWith(refreshing: false, failure: exchangeLoadFailureOf(e)),
      });
    }
  }

  /// Load the next page.
  Future<void> loadMore() async {
    if (!state.hasMore || state.loadingMore || state.refreshing || state.status != ExchangeLoadStatus.success) {
      return;
    }
    emit(state.copyWith(loadingMore: true, loadMoreFailed: false, failure: state.failure));
    try {
      final answer = await _fetch(state.page + 1);
      if (isClosed) return;
      final seen = {for (final r in state.rows) _idOf(r)};
      emit(
        state.copyWith(
          answer: answer,
          rows: [...state.rows, ..._rowsOf(answer).where((r) => seen.add(_idOf(r)))],
          page: _pageOf(answer),
          hasMore: _hasMoreOf(answer),
          loadingMore: false,
          failure: null,
        ),
      );
    } on IdentityChangedException catch (e) {
      if (!isClosed) {
        emit(ExchangePagedState<A, R>(status: ExchangeLoadStatus.failure, failure: exchangeLoadFailureOf(e)));
      }
    } on Object catch (e) {
      if (isClosed) return;
      emit(state.copyWith(loadingMore: false, loadMoreFailed: true, failure: exchangeLoadFailureOf(e)));
    }
  }

  /// Read the first page again with the list shown (after a write the member sent), the answer read or null when it
  /// could not be. The list shown is replaced when read, kept when not, dropped when the account changed. Never
  /// throws: it runs from button callbacks.
  Future<A?> reread() async {
    try {
      final answer = await _fetch(1);
      if (isClosed) return null;
      emit(
        ExchangePagedState<A, R>(
          status: ExchangeLoadStatus.success,
          answer: answer,
          rows: _rowsOf(answer),
          page: _pageOf(answer),
          firstPageRows: _rowsOf(answer).length,
          hasMore: _hasMoreOf(answer),
        ),
      );
      return answer;
    } on IdentityChangedException catch (e) {
      if (!isClosed) {
        emit(ExchangePagedState<A, R>(status: ExchangeLoadStatus.failure, failure: exchangeLoadFailureOf(e)));
      }
      return null;
    } on Exception {
      return null;
    }
  }
}

/// State of a page of the exchange tools read at once ([ExchangeViewCubit]).
@immutable
final class ExchangeViewState<T> {
  /// Constructor.
  const ExchangeViewState({
    this.status = ExchangeLoadStatus.initial,
    this.value,
    this.notFoundMessage = '',
    this.notFoundKey = '',
    this.failure,
  });

  /// Status.
  final ExchangeLoadStatus status;

  /// The page, once loaded.
  final T? value;

  /// The forum's words when the page is none of the account's.
  final String notFoundMessage;

  /// The plugin's `message_key` of [notFoundMessage].
  final String notFoundKey;

  /// Why the load failed.
  final LoadFailure? failure;
}

/// A page of the exchange tools read at once (the rankings, a dead-link report): `fetch` reads it.
final class ExchangeViewCubit<T> extends Cubit<ExchangeViewState<T>> with DropEmitAfterClose {
  /// Constructor.
  ExchangeViewCubit(this._fetch) : super(ExchangeViewState<T>());

  final Future<T> Function() _fetch;

  /// Load the page.
  Future<void> load() async {
    emit(ExchangeViewState<T>(status: ExchangeLoadStatus.loading));
    try {
      final value = await _fetch();
      if (isClosed) return;
      emit(ExchangeViewState<T>(status: ExchangeLoadStatus.success, value: value));
    } on Object catch (e) {
      if (isClosed) return;
      emit(switch (e) {
        ExchangeLoginRequired() => ExchangeViewState<T>(status: ExchangeLoadStatus.needLogin),
        ExchangeNotAnswered() => ExchangeViewState<T>(status: ExchangeLoadStatus.web),
        ExchangeMessageNotFound(:final message, :final key) => ExchangeViewState<T>(
          status: ExchangeLoadStatus.notFound,
          notFoundMessage: message,
          notFoundKey: key,
        ),
        _ => ExchangeViewState<T>(status: ExchangeLoadStatus.failure, failure: exchangeLoadFailureOf(e)),
      });
    }
  }

  /// Read the page again with it shown (after a write the member sent): shown when read, kept as it was when not, the
  /// account-changed failure when the account changed meanwhile. The page read, null when it could not be. Never
  /// throws: it runs from button callbacks.
  Future<T?> refresh() async {
    if (state.status != ExchangeLoadStatus.success) {
      await load();
      return state.value;
    }
    try {
      final value = await _fetch();
      if (isClosed) return null;
      emit(ExchangeViewState<T>(status: ExchangeLoadStatus.success, value: value));
      return value;
    } on IdentityChangedException catch (e) {
      // The account changed meanwhile: the page shown is another account's, never kept on screen.
      if (!isClosed) emit(ExchangeViewState<T>(status: ExchangeLoadStatus.failure, failure: exchangeLoadFailureOf(e)));
      return null;
    } on Exception {
      return null;
    }
  }
}

/// State of the history of an exchanged content ([ExchangeHistoryCubit]).
@immutable
final class ExchangeHistoryState {
  /// Constructor.
  const ExchangeHistoryState({
    this.status = ExchangeLoadStatus.initial,
    this.history,
    this.versions = const [],
    this.page = 1,
    this.hasMore = false,
    this.selecting,
    this.loadingMore = false,
    this.loadMoreFailed = false,
    this.notFoundMessage = '',
    this.notFoundKey = '',
    this.failure,
  });

  /// Status.
  final ExchangeLoadStatus status;

  /// The last answer: the version shown and its text.
  final ExchangeHistory? history;

  /// The versions loaded so far.
  final List<ExchangeHistoryVersion> versions;

  /// The last page of versions loaded.
  final int page;

  /// There is a next page of versions.
  final bool hasMore;

  /// The version being read, null when none is.
  final int? selecting;

  /// Loading the next page of versions.
  final bool loadingMore;

  /// The next page of versions failed.
  final bool loadMoreFailed;

  /// The forum's words when it shows no history.
  final String notFoundMessage;

  /// The plugin's `message_key` of [notFoundMessage].
  final String notFoundKey;

  /// Why the last read failed: the page's when nothing is shown, a version's or a page's of versions otherwise.
  final LoadFailure? failure;

  /// A copy with the given fields replaced; [failure] and [selecting] are replaced whatever their value.
  ExchangeHistoryState copyWith({
    required LoadFailure? failure,
    required int? selecting,
    ExchangeHistory? history,
    List<ExchangeHistoryVersion>? versions,
    int? page,
    bool? hasMore,
    bool? loadingMore,
    bool? loadMoreFailed,
  }) => ExchangeHistoryState(
    status: status,
    history: history ?? this.history,
    versions: versions ?? this.versions,
    page: page ?? this.page,
    hasMore: hasMore ?? this.hasMore,
    selecting: selecting,
    loadingMore: loadingMore ?? this.loadingMore,
    loadMoreFailed: loadMoreFailed ?? this.loadMoreFailed,
    failure: failure,
  );
}

/// The history of the exchanged content of thread [tid]. Every read keeps a copy of the current content on the forum:
/// [load] runs when the member opens the page, [select] and [loadMore] only when the member asks.
final class ExchangeHistoryCubit extends Cubit<ExchangeHistoryState> with DropEmitAfterClose {
  /// Constructor.
  ExchangeHistoryCubit(this._repository, this.tid) : super(const ExchangeHistoryState());

  final ExchangeMessageRepository _repository;

  /// The thread.
  final int tid;

  /// Load the first page of versions and the current one.
  Future<void> load() async {
    emit(const ExchangeHistoryState(status: ExchangeLoadStatus.loading));
    try {
      final h = await _repository.history(tid);
      if (isClosed) return;
      emit(
        ExchangeHistoryState(
          status: ExchangeLoadStatus.success,
          history: h,
          versions: h.versions,
          page: h.page,
          hasMore: h.hasMore,
        ),
      );
    } on Object catch (e) {
      if (isClosed) return;
      emit(switch (e) {
        ExchangeLoginRequired() => const ExchangeHistoryState(status: ExchangeLoadStatus.needLogin),
        ExchangeNotAnswered() => const ExchangeHistoryState(status: ExchangeLoadStatus.web),
        ExchangeMessageNotFound(:final message, :final key) => ExchangeHistoryState(
          status: ExchangeLoadStatus.notFound,
          notFoundMessage: message,
          notFoundKey: key,
        ),
        _ => ExchangeHistoryState(status: ExchangeLoadStatus.failure, failure: exchangeLoadFailureOf(e)),
      });
    }
  }

  void _lost(Object e) {
    // The account changed (or logged out) meanwhile: what is shown is another account's, never kept on screen.
    emit(switch (e) {
      ExchangeLoginRequired() => const ExchangeHistoryState(status: ExchangeLoadStatus.needLogin),
      _ => ExchangeHistoryState(status: ExchangeLoadStatus.failure, failure: exchangeLoadFailureOf(e)),
    });
  }

  /// Show version [id]: the versions loaded stay, its text replaces the one shown. On failure what is shown stays and
  /// [ExchangeHistoryState.failure] tells why.
  Future<void> select(int id) async {
    if (state.status != ExchangeLoadStatus.success || state.selecting != null || state.history?.selected?.id == id) {
      return;
    }
    emit(state.copyWith(selecting: id, failure: null));
    try {
      final h = await _repository.history(tid, version: id);
      if (isClosed) return;
      emit(state.copyWith(history: h, selecting: null, failure: null));
    } on Object catch (e) {
      if (isClosed) return;
      if (e is IdentityChangedException || e is ExchangeLoginRequired) {
        _lost(e);
        return;
      }
      emit(
        state.copyWith(
          selecting: null,
          failure: e is ExchangeMessageNotFound
              ? LoadFailure(LoadFailureKind.forumMessage, message: e.message)
              : exchangeLoadFailureOf(e),
        ),
      );
    }
  }

  /// Load the next page of versions (the version shown stays).
  Future<void> loadMore() async {
    if (state.status != ExchangeLoadStatus.success || !state.hasMore || state.loadingMore) {
      return;
    }
    emit(state.copyWith(loadingMore: true, loadMoreFailed: false, selecting: state.selecting, failure: null));
    try {
      final h = await _repository.history(tid, version: state.history?.selected?.id, page: state.page + 1);
      if (isClosed) return;
      final seen = {for (final v in state.versions) v.id};
      emit(
        state.copyWith(
          versions: [...state.versions, ...h.versions.where((v) => seen.add(v.id))],
          page: h.page,
          hasMore: h.hasMore,
          loadingMore: false,
          selecting: state.selecting,
          failure: null,
        ),
      );
    } on Object catch (e) {
      if (isClosed) return;
      if (e is IdentityChangedException || e is ExchangeLoginRequired) {
        _lost(e);
        return;
      }
      emit(
        state.copyWith(
          loadingMore: false,
          loadMoreFailed: true,
          selecting: state.selecting,
          failure: exchangeLoadFailureOf(e),
        ),
      );
    }
  }
}
