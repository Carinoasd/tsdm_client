import 'package:bloc/bloc.dart';
import 'package:tsdm_client/features/game_center/models/models.dart';
import 'package:tsdm_client/features/game_center/repository/game_center_repository.dart';
import 'package:tsdm_client/utils/drop_emit_after_close.dart';

/// State of a game's leaderboard page.
final class GameRankState {
  /// Constructor.
  const GameRankState({
    required this.gameKey,
    this.data,
    this.loading = false,
    this.errorMessage,
    this.period,
    this.pkey,
  });

  /// Game identifier.
  final String gameKey;

  /// Loaded leaderboard data, if any.
  final GameRankData? data;

  /// Whether a fetch is currently running.
  final bool loading;

  /// Error message from the last failed load, if any.
  final String? errorMessage;

  /// Requested period tab (`d`, `w`, `a`, `c`), or null for server default.
  final String? period;

  /// Requested historical period key (`pkey`), or null for latest.
  final String? pkey;

  /// Return a copy with selected fields replaced.
  GameRankState copyWith({
    GameRankData? data,
    bool? loading,
    String? errorMessage,
    bool clearError = false,
    String? period,
    bool clearPeriod = false,
    String? pkey,
    bool clearPkey = false,
  }) => GameRankState(
    gameKey: gameKey,
    data: data ?? this.data,
    loading: loading ?? this.loading,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    period: clearPeriod ? null : (period ?? this.period),
    pkey: clearPkey ? null : (pkey ?? this.pkey),
  );
}

/// Cubit managing leaderboard loading, period tab switching, and historical `pkey` selection.
class GameRankCubit extends Cubit<GameRankState> with DropEmitAfterClose {
  /// Constructor.
  GameRankCubit(
    this._repository, {
    required String gameKey,
    String? initialPeriod,
    String? initialPkey,
  }) : super(GameRankState(gameKey: gameKey, period: initialPeriod, pkey: initialPkey));

  final GameCenterRepository _repository;
  int _generation = 0;

  /// Fetch the leaderboard with current or overridden [period] and [pkey].
  Future<void> load({String? period, String? pkey, bool resetPkey = false}) async {
    final targetPeriod = period ?? state.period;
    final targetPkey = resetPkey ? null : (pkey ?? state.pkey);
    final generation = ++_generation;

    emit(
      state.copyWith(
        loading: true,
        clearError: true,
        period: targetPeriod,
        pkey: targetPkey,
        clearPkey: targetPkey == null,
      ),
    );

    final result = await _repository.fetchRank(game: state.gameKey, period: targetPeriod, pkey: targetPkey).run();
    if (isClosed || generation != _generation) {
      return;
    }

    result.match(
      (err) => emit(state.copyWith(loading: false, errorMessage: err.toString())),
      (data) => emit(
        state.copyWith(
          data: data,
          loading: false,
          clearError: true,
          period: data.activePeriod ?? targetPeriod,
          pkey: data.selectedPkey ?? targetPkey,
          clearPkey: (data.selectedPkey ?? targetPkey) == null,
        ),
      ),
    );
  }

  /// Switch leaderboard period tab and reset historical `pkey` to the default for that period.
  Future<void> selectPeriod(String period) => load(period: period, resetPkey: true);

  /// Switch historical period key within the active period tab.
  Future<void> selectPkey(String pkey) => load(pkey: pkey);
}
