import 'dart:convert';
import 'dart:io';

import 'package:fpdart/fpdart.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/game_center/models/models.dart';
import 'package:tsdm_client/features/game_center/utils/game_center_url.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:universal_html/parsing.dart';

/// Persisted local preferences for the game center: recently played games and favorited games.
final class GameCenterLocalPrefs {
  /// Constructor.
  const GameCenterLocalPrefs({this.recentKeys = const [], this.favoriteKeys = const []});

  /// Recently played game keys, most recent first.
  final List<String> recentKeys;

  /// Favorited game keys, in insertion order.
  final List<String> favoriteKeys;
}

/// Repository for the forum's game center plugin (`plugin.php?id=gamecenter`).
class GameCenterRepository {
  /// Constructor; [fetchText] replaces the network client and [prefsFile] overrides disk storage in tests.
  GameCenterRepository({
    AsyncEither<String> Function(String url)? fetchText,
    Future<File> Function()? prefsFile,
  }) : _fetchText = fetchText ?? _fetchNetwork,
       _prefsFile = prefsFile ?? _defaultPrefsFile;

  final AsyncEither<String> Function(String url) _fetchText;
  final Future<File> Function() _prefsFile;

  static const _maxRecentGames = 6;

  /// In-memory fallback cache used when disk storage is unavailable.
  GameCenterLocalPrefs _memoryPrefs = const GameCenterLocalPrefs();

  static AsyncEither<String> _fetchNetwork(String url) =>
      getIt.get<NetClientProvider>().get(url).mapHttp((resp) => '${resp.data}');

  static Future<File> _defaultPrefsFile() async {
    final sep = Platform.pathSeparator;
    final support = await getApplicationSupportDirectory();
    return File('${support.path}${sep}game_center${sep}prefs.json');
  }

  /// Fetch and parse the game center lobby for optional category [cat].
  AsyncEither<GameCenterLobbyData> fetchLobby({String? cat}) => _fetchText(gameCenterLobbyUrl(cat: cat)).flatMap((
    html,
  ) {
    final data = parseGameCenterLobby(parseHtmlDocument(html));
    if (!data.recognized && data.message.isNotEmpty) {
      return TaskEither.left(ServerRespondedErrorException(data.message));
    }
    return TaskEither.right(data);
  });

  /// Fetch and parse the leaderboard page for [game], optionally selecting [period] and [pkey].
  AsyncEither<GameRankData> fetchRank({required String game, String? period, String? pkey}) =>
      _fetchText(gameCenterRankUrl(game: game, period: period, pkey: pkey)).flatMap((html) {
        final data = parseGameCenterRank(parseHtmlDocument(html), gameKey: game);
        if (data.title.isEmpty && data.entries.isEmpty && data.message.isNotEmpty) {
          return TaskEither.left(ServerRespondedErrorException(data.message));
        }
        return TaskEither.right(data);
      });

  /// Load persisted recent and favorite game keys from disk (falling back to memory on I/O errors).
  Future<GameCenterLocalPrefs> loadLocalPrefs() async {
    try {
      final file = await _prefsFile();
      if (!file.existsSync()) {
        return _memoryPrefs;
      }
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map<String, dynamic>) {
        return _memoryPrefs;
      }
      final recent = _parseKeyList(raw['recent']).take(_maxRecentGames).toList();
      final favorites = _parseKeyList(raw['favorites']);
      return _memoryPrefs = GameCenterLocalPrefs(recentKeys: recent, favoriteKeys: favorites);
    } on Object {
      return _memoryPrefs;
    }
  }

  /// Record [gameKey] as the most recently played game and persist to disk.
  Future<GameCenterLocalPrefs> recordRecentGame(String gameKey) async {
    final current = await loadLocalPrefs();
    if (!isValidGameKey(gameKey)) {
      return current;
    }
    final updatedRecent = <String>[
      gameKey,
      ...current.recentKeys.where((k) => k != gameKey),
    ].take(_maxRecentGames).toList();
    final next = GameCenterLocalPrefs(recentKeys: updatedRecent, favoriteKeys: current.favoriteKeys);
    await _saveLocalPrefs(next);
    return next;
  }

  /// Toggle [gameKey] in the user's favorite games list and persist to disk.
  Future<GameCenterLocalPrefs> toggleFavoriteGame(String gameKey) async {
    final current = await loadLocalPrefs();
    if (!isValidGameKey(gameKey)) {
      return current;
    }
    final exists = current.favoriteKeys.contains(gameKey);
    final updatedFavorites = exists
        ? current.favoriteKeys.where((k) => k != gameKey).toList()
        : <String>[gameKey, ...current.favoriteKeys];
    final next = GameCenterLocalPrefs(recentKeys: current.recentKeys, favoriteKeys: updatedFavorites);
    await _saveLocalPrefs(next);
    return next;
  }

  Future<void> _saveLocalPrefs(GameCenterLocalPrefs prefs) async {
    _memoryPrefs = prefs;
    try {
      final file = await _prefsFile();
      await file.parent.create(recursive: true);
      final encoded = jsonEncode({
        'recent': prefs.recentKeys,
        'favorites': prefs.favoriteKeys,
      });
      await file.writeAsString(encoded, flush: true);
    } on Object {
      // Keep in-memory state when disk write is unavailable.
    }
  }

  static List<String> _parseKeyList(Object? raw) {
    if (raw is! List) {
      return const [];
    }
    final seen = <String>{};
    final result = <String>[];
    for (final item in raw) {
      if (item is String && isValidGameKey(item) && seen.add(item)) {
        result.add(item);
      }
    }
    return result;
  }
}
