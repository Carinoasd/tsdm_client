import 'package:tsdm_client/features/game_center/utils/game_center_url.dart';
import 'package:universal_html/html.dart' as uh;

/// A category filter tab in the game center lobby (`全部`, `休闲`, `益智`, ...).
final class GameCenterCategory {
  /// Constructor.
  const GameCenterCategory({required this.id, required this.label, required this.active});

  /// Category query parameter (`''` for all games, `'2'`..`'6'` for specific categories).
  final String id;

  /// Display label from the forum page.
  final String label;

  /// Whether this category is currently selected on the page.
  final bool active;
}

/// A summary fact bullet shown on a game card (weekly leader, daily challenge leader, save mode, etc.).
final class GameCenterFact {
  /// Constructor.
  const GameCenterFact({required this.text, this.isDaily = false});

  /// Visible text of the fact row.
  final String text;

  /// Whether this fact highlights today's daily challenge (`.gc-daily`).
  final bool isDaily;
}

/// A single game listed in the game center lobby.
final class GameCenterGame {
  /// Constructor.
  const GameCenterGame({
    required this.key,
    required this.title,
    required this.meta,
    required this.intro,
    this.iconUrl,
    this.facts = const [],
    this.hasDaily = false,
    this.hasRank = false,
    this.playLabel = '',
    this.rankLabel = '',
  });

  /// Unique game identifier (`snake`, `tetris`, `gomoku`, ...).
  final String key;

  /// Localized game title supplied by the forum.
  final String title;

  /// Absolute URL of the game's icon (`.svg`, `.png`, or `.webp`), if any.
  final String? iconUrl;

  /// Subtitle metadata (play count, server verification, multiplayer/idle badge).
  final String meta;

  /// Short game introduction.
  final String intro;

  /// Bullet facts shown beneath the introduction.
  final List<GameCenterFact> facts;

  /// Whether the game offers a daily challenge button (`mode=daily`).
  final bool hasDaily;

  /// Whether the game has a leaderboard page (`mod=rank`).
  final bool hasRank;

  /// Button label for starting the game (e.g. `开始游戏` or `开始对战`).
  final String playLabel;

  /// Button label for the leaderboard (e.g. `排行榜` or `等级分榜`).
  final String rankLabel;
}

/// Parsed content of the game center lobby page (`plugin.php?id=gamecenter`).
final class GameCenterLobbyData {
  /// Constructor.
  const GameCenterLobbyData({
    required this.title,
    this.subtitle = '',
    this.categories = const [],
    this.games = const [],
    this.isGuest = false,
    this.message = '',
  });

  /// Page heading (`游戏中心`).
  final String title;

  /// Subtitle text beneath the heading.
  final String subtitle;

  /// Available category filters.
  final List<GameCenterCategory> categories;

  /// Games listed in the current category.
  final List<GameCenterGame> games;

  /// Whether the lobby page indicates the viewer is a guest (login link present in hero).
  final bool isGuest;

  /// Forum error or notice message when the lobby could not be parsed.
  final String message;

  /// Whether the page contained a recognized game center lobby structure.
  bool get recognized => title.isNotEmpty || games.isNotEmpty || categories.isNotEmpty;
}

/// A leaderboard period tab (`d` daily, `w` weekly, `a` all-time, `c` daily challenge).
final class GameRankPeriodTab {
  /// Constructor.
  const GameRankPeriodTab({required this.period, required this.label, required this.active});

  /// Query value for `period`.
  final String period;

  /// Display label (`日榜`, `周榜`, `总榜`, `每日挑战`).
  final String label;

  /// Whether this tab is currently active.
  final bool active;
}

/// A historical period option in the leaderboard dropdown (`select[name="pkey"]`).
final class GameRankPkeyOption {
  /// Constructor.
  const GameRankPkeyOption({required this.value, required this.label, required this.selected});

  /// Query value for `pkey` (e.g. `202653` or `20261229`).
  final String value;

  /// Display label (e.g. `本周 · 2026 年第 53 周（12/28～1/3）`).
  final String label;

  /// Whether this option is currently selected.
  final bool selected;
}

/// A single ranked player row in a game's leaderboard.
final class GameRankEntry {
  /// Constructor.
  const GameRankEntry({
    required this.rank,
    required this.username,
    required this.score,
    this.uid,
    this.avatarUrl,
    this.time = '',
    this.ghostId,
  });

  /// Displayed rank number (`1`, `2`, ...).
  final int rank;

  /// Forum user id, when linked.
  final String? uid;

  /// Forum username.
  final String username;

  /// Absolute avatar URL, if present.
  final String? avatarUrl;

  /// Timestamp string of the record, if present.
  final String time;

  /// Formatted score or rating string.
  final String score;

  /// Ghost challenge record id (`ghost=<id>`), when the row supports ghost challenge (`⚔`).
  final String? ghostId;
}

/// Parsed content of a game leaderboard page (`plugin.php?id=gamecenter&mod=rank&game=...`).
final class GameRankData {
  /// Constructor.
  const GameRankData({
    required this.gameKey,
    required this.title,
    this.iconUrl,
    this.periods = const [],
    this.pkeyOptions = const [],
    this.entries = const [],
    this.emptyMessage = '',
    this.footnote = '',
    this.message = '',
  });

  /// Game key this leaderboard belongs to.
  final String gameKey;

  /// Page heading (e.g. `贪食蛇 · 排行榜`).
  final String title;

  /// Absolute icon URL of the game.
  final String? iconUrl;

  /// Period tabs (`d`, `w`, `a`, `c`). Empty for Elo boards without period tabs.
  final List<GameRankPeriodTab> periods;

  /// Historical period selector options (`pkey`).
  final List<GameRankPkeyOption> pkeyOptions;

  /// Ranked entries.
  final List<GameRankEntry> entries;

  /// Server-supplied empty state text when [entries] is empty.
  final String emptyMessage;

  /// Optional footnote (e.g. Elo rating rules).
  final String footnote;

  /// Forum error message when the leaderboard page was not recognized.
  final String message;

  /// Currently active period value, if any.
  String? get activePeriod => periods.where((e) => e.active).firstOrNull?.period;

  /// Currently selected `pkey` value, if any.
  String? get selectedPkey => pkeyOptions.where((e) => e.selected).firstOrNull?.value;
}

String _cleanText(String? raw) => (raw ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Parse the game center lobby HTML [document].
GameCenterLobbyData parseGameCenterLobby(uh.Document document) {
  final root = document.querySelector('#ct .gc') ?? document.querySelector('.gc');
  if (root == null) {
    final msg = _cleanText(document.querySelector('#messagetext')?.text);
    return GameCenterLobbyData(title: '', message: msg);
  }

  final hero = root.querySelector('.gc-hero');
  final title = _cleanText(hero?.querySelector('h1')?.text);
  final subtitle = _cleanText(hero?.querySelector('p')?.text);
  final isGuest = hero?.querySelector('a[href*="action=login"]') != null;

  final categories = <GameCenterCategory>[];
  for (final link in root.querySelectorAll('.gc-cats a')) {
    final label = _cleanText(link.text);
    if (label.isEmpty) {
      continue;
    }
    final href = link.getAttribute('href') ?? '';
    final uri = Uri.tryParse(href);
    final cat = uri?.queryParameters['cat'] ?? '';
    categories.add(GameCenterCategory(id: cat, label: label, active: link.classes.contains('on')));
  }

  final games = <GameCenterGame>[];
  for (final card in root.querySelectorAll('.gc-grid .gc-card')) {
    final head = card.querySelector('.gc-card-head');
    final headHref = head?.getAttribute('href') ?? '';
    final headUri = Uri.tryParse(headHref);
    final key = headUri?.queryParameters['game'] ?? '';
    if (!isValidGameKey(key)) {
      continue;
    }

    final gameTitle = _cleanText(head?.querySelector('h3')?.text);
    final meta = _cleanText(head?.querySelector('.gc-muted')?.text);
    final iconUrl = resolveGameCenterAssetUrl(head?.querySelector('img.gc-icon')?.getAttribute('src'));
    final intro = _cleanText(card.querySelector('p.gc-intro')?.text);

    final facts = <GameCenterFact>[];
    for (final li in card.querySelectorAll('ul.gc-facts li')) {
      final text = _cleanText(li.text);
      if (text.isNotEmpty) {
        facts.add(GameCenterFact(text: text, isDaily: li.classes.contains('gc-daily')));
      }
    }

    var hasDaily = false;
    var hasRank = false;
    var playLabel = '';
    var rankLabel = '';
    for (final btn in card.querySelectorAll('.gc-card-btns a')) {
      final href = btn.getAttribute('href') ?? '';
      final uri = Uri.tryParse(href);
      final mod = uri?.queryParameters['mod'];
      final mode = uri?.queryParameters['mode'];
      final btnText = _cleanText(btn.text);
      if (mod == 'play' && mode == 'daily') {
        hasDaily = true;
      } else if (mod == 'play' && playLabel.isEmpty) {
        playLabel = btnText;
      } else if (mod == 'rank') {
        hasRank = true;
        if (rankLabel.isEmpty) {
          rankLabel = btnText;
        }
      }
    }

    games.add(
      GameCenterGame(
        key: key,
        title: gameTitle.isEmpty ? key : gameTitle,
        iconUrl: iconUrl,
        meta: meta,
        intro: intro,
        facts: facts,
        hasDaily: hasDaily,
        hasRank: hasRank,
        playLabel: playLabel,
        rankLabel: rankLabel,
      ),
    );
  }

  return GameCenterLobbyData(
    title: title,
    subtitle: subtitle,
    categories: categories,
    games: games,
    isGuest: isGuest,
  );
}

/// Parse a game leaderboard HTML [document] for [gameKey].
GameRankData parseGameCenterRank(uh.Document document, {required String gameKey}) {
  final root = document.querySelector('#ct .gc') ?? document.querySelector('.gc');
  if (root == null) {
    final msg = _cleanText(document.querySelector('#messagetext')?.text);
    return GameRankData(gameKey: gameKey, title: '', message: msg);
  }

  final hero = root.querySelector('.gc-hero');
  final title = _cleanText(hero?.querySelector('h1')?.text);
  final iconUrl = resolveGameCenterAssetUrl(hero?.querySelector('img.gc-icon')?.getAttribute('src'));

  final box = root.querySelector('.gc-box') ?? root;

  final periods = <GameRankPeriodTab>[];
  for (final link in box.querySelectorAll('.gc-tabs-link a')) {
    final label = _cleanText(link.text);
    final uri = Uri.tryParse(link.getAttribute('href') ?? '');
    final period = uri?.queryParameters['period'] ?? '';
    if (label.isNotEmpty && period.isNotEmpty) {
      periods.add(GameRankPeriodTab(period: period, label: label, active: link.classes.contains('on')));
    }
  }

  final pkeyOptions = <GameRankPkeyOption>[];
  for (final option in box.querySelectorAll('form.gc-pick select[name="pkey"] option')) {
    final value = option.getAttribute('value')?.trim() ?? '';
    final label = _cleanText(option.text);
    if (value.isNotEmpty && label.isNotEmpty) {
      pkeyOptions.add(
        GameRankPkeyOption(
          value: value,
          label: label,
          selected: option.hasAttribute('selected'),
        ),
      );
    }
  }

  final entries = <GameRankEntry>[];
  var fallbackRank = 1;
  for (final li in box.querySelectorAll('ol.gc-rank li')) {
    final rankText = _cleanText(li.querySelector('.gc-no')?.text);
    final rank = int.tryParse(rankText) ?? fallbackRank;
    fallbackRank = rank + 1;

    final who = li.querySelector('a.gc-who');
    final whoHref = who?.getAttribute('href') ?? '';
    final uid = Uri.tryParse(whoHref)?.queryParameters['uid'];
    final avatarUrl = resolveGameCenterAssetUrl(who?.querySelector('img')?.getAttribute('src'));
    final username = _cleanText(who?.querySelector('span')?.text ?? who?.text);
    final time = _cleanText(li.querySelector('.gc-time')?.text);
    final score = _cleanText(li.querySelector('.gc-sc')?.text);

    final vsHref = li.querySelector('a.gc-vs')?.getAttribute('href') ?? '';
    final ghostId = Uri.tryParse(vsHref)?.queryParameters['ghost'];

    if (username.isEmpty && score.isEmpty) {
      continue;
    }

    entries.add(
      GameRankEntry(
        rank: rank,
        uid: (uid != null && int.tryParse(uid) != null) ? uid : null,
        username: username,
        avatarUrl: avatarUrl,
        time: time,
        score: score,
        ghostId: isValidGameCenterToken(ghostId) ? ghostId : null,
      ),
    );
  }

  final emptyMessage = _cleanText(box.querySelector('.gc-empty')?.text);
  final footnote = _cleanText(box.querySelector('p.gc-muted')?.text);

  return GameRankData(
    gameKey: gameKey,
    title: title,
    iconUrl: iconUrl,
    periods: periods,
    pkeyOptions: pkeyOptions,
    entries: entries,
    emptyMessage: emptyMessage,
    footnote: footnote,
  );
}
