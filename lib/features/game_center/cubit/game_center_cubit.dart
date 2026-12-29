import 'package:bloc/bloc.dart';
import 'package:tsdm_client/features/game_center/models/models.dart';
import 'package:tsdm_client/features/game_center/repository/game_center_repository.dart';
import 'package:tsdm_client/utils/drop_emit_after_close.dart';

/// State of the game center lobby page.
final class GameCenterState {
  /// Constructor.
  const GameCenterState({
    this.data,
    this.loading = false,
    this.errorMessage,
    this.selectedCat = '',
    this.searchQuery = '',
    this.recentKeys = const [],
    this.favoriteKeys = const [],
  });

  /// Loaded lobby data, if any.
  final GameCenterLobbyData? data;

  /// Whether a lobby fetch is in progress.
  final bool loading;

  /// Error message from the last failed load, if any.
  final String? errorMessage;

  /// Active category id (`''` for all games).
  final String selectedCat;

  /// Current local search keyword.
  final String searchQuery;

  /// Recently played game keys stored on this device.
  final List<String> recentKeys;

  /// Favorited game keys stored on this device.
  final List<String> favoriteKeys;

  /// Games filtered by [searchQuery].
  List<GameCenterGame> get filteredGames {
    final games = data?.games ?? const <GameCenterGame>[];
    final q = searchQuery.trim().toLowerCase();
    if (q.isEmpty) {
      return games;
    }
    return games
        .where(
          (g) =>
              g.title.toLowerCase().contains(q) ||
              g.intro.toLowerCase().contains(q) ||
              g.meta.toLowerCase().contains(q) ||
              g.key.toLowerCase().contains(q),
        )
        .toList();
  }

  /// Recently played games found in the current loaded lobby list, ordered by recency.
  List<GameCenterGame> get recentGames => _resolveKeys(recentKeys);

  /// Favorited games found in the current loaded lobby list.
  List<GameCenterGame> get favoriteGames => _resolveKeys(favoriteKeys);

  List<GameCenterGame> _resolveKeys(List<String> keys) {
    final games = data?.games ?? const <GameCenterGame>[];
    if (keys.isEmpty || games.isEmpty) {
      return const [];
    }
    final byKey = {for (final g in games) g.key: g};
    return [for (final key in keys) ?byKey[key]];
  }

  /// Return a copy with selected fields replaced.
  GameCenterState copyWith({
    GameCenterLobbyData? data,
    bool? loading,
    String? errorMessage,
    bool clearError = false,
    String? selectedCat,
    String? searchQuery,
    List<String>? recentKeys,
    List<String>? favoriteKeys,
  }) => GameCenterState(
    data: data ?? this.data,
    loading: loading ?? this.loading,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    selectedCat: selectedCat ?? this.selectedCat,
    searchQuery: searchQuery ?? this.searchQuery,
    recentKeys: recentKeys ?? this.recentKeys,
    favoriteKeys: favoriteKeys ?? this.favoriteKeys,
  );
}

/// Cubit managing the game center lobby, category tabs, search filter, favorites, and recent games.
class GameCenterCubit extends Cubit<GameCenterState> with DropEmitAfterClose {
  /// Constructor.
  GameCenterCubit(this._repository, {String initialCat = ''}) : super(GameCenterState(selectedCat: initialCat));

  final GameCenterRepository _repository;
  int _generation = 0;

  /// Load the lobby for [cat] (defaults to current [GameCenterState.selectedCat]) and local preferences.
  Future<void> load({String? cat}) async {
    final targetCat = cat ?? state.selectedCat;
    final generation = ++_generation;
    emit(state.copyWith(loading: true, clearError: true, selectedCat: targetCat));

    final prefs = await _repository.loadLocalPrefs();
    if (isClosed || generation != _generation) {
      return;
    }

    final result = await _repository.fetchLobby(cat: targetCat.isEmpty ? null : targetCat).run();
    if (isClosed || generation != _generation) {
      return;
    }

    result.match(
      (err) => emit(
        state.copyWith(
          loading: false,
          errorMessage: err.toString(),
          recentKeys: prefs.recentKeys,
          favoriteKeys: prefs.favoriteKeys,
        ),
      ),
      (data) => emit(
        state.copyWith(
          data: data,
          loading: false,
          clearError: true,
          recentKeys: prefs.recentKeys,
          favoriteKeys: prefs.favoriteKeys,
        ),
      ),
    );
  }

  /// Switch category filter to [cat] and reload from the forum.
  Future<void> selectCategory(String cat) => load(cat: cat);

  /// Update the local search filter without making a network request.
  void setSearchQuery(String query) {
    emit(state.copyWith(searchQuery: query));
  }

  /// Record [gameKey] as recently played and update state immediately.
  Future<void> recordRecentGame(String gameKey) async {
    final updated = await _repository.recordRecentGame(gameKey);
    if (!isClosed) {
      emit(state.copyWith(recentKeys: updated.recentKeys, favoriteKeys: updated.favoriteKeys));
    }
  }

  /// Toggle [gameKey] in the favorites list and update state immediately.
  Future<void> toggleFavorite(String gameKey) async {
    final updated = await _repository.toggleFavoriteGame(gameKey);
    if (!isClosed) {
      emit(state.copyWith(recentKeys: updated.recentKeys, favoriteKeys: updated.favoriteKeys));
    }
  }
}
