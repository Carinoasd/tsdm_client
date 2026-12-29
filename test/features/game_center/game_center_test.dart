import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/game_center/cubit/game_center_cubit.dart';
import 'package:tsdm_client/features/game_center/cubit/game_rank_cubit.dart';
import 'package:tsdm_client/features/game_center/models/models.dart';
import 'package:tsdm_client/features/game_center/repository/game_center_repository.dart';
import 'package:tsdm_client/features/game_center/utils/game_center_url.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:universal_html/parsing.dart';

const _sampleLobbyHtml = '''
<div id="ct" class="wp cl"><div class="gc">
  <div class="gc-hero">
    <div>
      <h1>游戏中心</h1>
      <p>用论坛账号直接玩，成绩进排行榜。<a href="member.php?mod=logging&amp;action=login">登录</a>后成绩才会记录</p>
    </div>
  </div>
  <div class="gc-cats">
    <a href="plugin.php?id=gamecenter" class="on">全部</a>
    <a href="plugin.php?id=gamecenter&amp;cat=2">休闲</a>
    <a href="plugin.php?id=gamecenter&amp;cat=6">多人</a>
  </div>
  <div class="gc-grid">
    <div class="gc-card">
      <a class="gc-card-head" href="plugin.php?id=gamecenter&amp;mod=play&amp;game=snake">
        <img class="gc-icon" src="source/plugin/gamecenter/games/snake/icon.svg" alt="">
        <div><h3>贪食蛇</h3><div class="gc-muted">已玩 891 局 · 成绩服务器校验</div></div>
      </a>
      <p class="gc-intro">30×30 大地图，吃到食物变长加分。</p>
      <ul class="gc-facts">
        <li>本周第一：<span class="gc-muted">虚位以待</span></li>
        <li class="gc-daily">📅 每日挑战：本宮大輔 <b>200</b> 领先</li>
      </ul>
      <div class="gc-card-btns">
        <a class="gc-btn" href="plugin.php?id=gamecenter&amp;mod=play&amp;game=snake">开始游戏</a>
        <a class="gc-btn gc-btn-daily" href="plugin.php?id=gamecenter&amp;mod=play&amp;game=snake&amp;mode=daily">每日挑战</a>
        <a class="gc-btn gc-ghost" href="plugin.php?id=gamecenter&amp;mod=rank&amp;game=snake">排行榜</a>
      </div>
    </div>
    <div class="gc-card">
      <a class="gc-card-head" href="plugin.php?id=gamecenter&amp;mod=play&amp;game=aquarium">
        <img class="gc-icon" src="source/plugin/gamecenter/games/aquarium/icon.png" alt="">
        <div><h3>天使水族馆</h3><div class="gc-muted">放置养成 · 服务端存档</div></div>
      </a>
      <p class="gc-intro">自动钓鱼放置游戏。</p>
      <ul class="gc-facts"><li>独立存档</li></ul>
      <div class="gc-card-btns">
        <a class="gc-btn" href="plugin.php?id=gamecenter&amp;mod=play&amp;game=aquarium">开始游戏</a>
      </div>
    </div>
  </div>
</div></div>
''';

const _sampleRankHtml = '''
<div id="ct" class="wp cl"><div class="gc">
  <div class="gc-hero gc-hero-sm">
    <img class="gc-icon" src="source/plugin/gamecenter/games/snake/icon.svg" alt="">
    <div><h1>贪食蛇 · 排行榜</h1></div>
  </div>
  <div class="gc-box">
    <div class="gc-tabs gc-tabs-link">
      <a href="plugin.php?id=gamecenter&amp;mod=rank&amp;game=snake&amp;period=d">日榜</a>
      <a href="plugin.php?id=gamecenter&amp;mod=rank&amp;game=snake&amp;period=w" class="on">周榜</a>
      <a href="plugin.php?id=gamecenter&amp;mod=rank&amp;game=snake&amp;period=a">总榜</a>
    </div>
    <form method="get" action="plugin.php" class="gc-pick">
      <select name="pkey">
        <option value="202653" selected>本周 · 2026 年第 53 周</option>
        <option value="202652">上周 · 2026 年第 52 周</option>
      </select>
    </form>
    <ol class="gc-rank">
      <li>
        <span class="gc-no gc-no1">1</span>
        <a href="home.php?mod=space&amp;uid=1445" class="gc-who">
          <img src="./data/avatar/000/00/14/45_avatar_small.jpg" alt="">
          <span>Nym109</span>
        </a>
        <span class="gc-time">2026-10-26 22:28</span>
        <b class="gc-sc">6020</b>
        <a class="gc-vs" href="plugin.php?id=gamecenter&amp;mod=play&amp;game=snake&amp;ghost=10">⚔</a>
      </li>
    </ol>
  </div>
</div></div>
''';

void main() {
  test('the player keeps forum pages, and lets no other site or app take its place', () {
    GamePlayNavigation of(String url, {bool initial = false}) => gamePlayNavigationOf(Uri.parse(url), initial: initial);

    expect(of('$baseUrl/plugin.php?id=gamecenter&op=score'), GamePlayNavigation.stay);
    expect(of('$baseUrl/forum.php?mod=viewthread&tid=1'), GamePlayNavigation.openInApp);
    expect(of('$baseUrl/forum.php?mod=viewthread&tid=1', initial: true), GamePlayNavigation.stay);
    expect(of('https://example.com/'), GamePlayNavigation.openExternal);
    expect(of('https://example.com/', initial: true), GamePlayNavigation.openExternal);
    expect(of('http://example.com/plugin.php?id=gamecenter'), GamePlayNavigation.openExternal);
    expect(of('intent://x#Intent;end'), GamePlayNavigation.block);
    expect(of('weixin://dl/scan'), GamePlayNavigation.block);
  });

  group('Game center HTML parsers', () {
    test('parseGameCenterLobby parses categories, games, facts, and guest state', () {
      final data = parseGameCenterLobby(parseHtmlDocument(_sampleLobbyHtml));
      expect(data.recognized, isTrue);
      expect(data.title, '游戏中心');
      expect(data.isGuest, isTrue);
      expect(data.categories, hasLength(3));
      expect(data.categories[0].id, '');
      expect(data.categories[0].active, isTrue);
      expect(data.categories[1].id, '2');
      expect(data.categories[2].id, '6');

      expect(data.games, hasLength(2));
      final snake = data.games[0];
      expect(snake.key, 'snake');
      expect(snake.title, '贪食蛇');
      expect(snake.iconUrl, '$baseUrl/source/plugin/gamecenter/games/snake/icon.svg');
      expect(snake.hasDaily, isTrue);
      expect(snake.hasRank, isTrue);
      expect(snake.facts, hasLength(2));
      expect(snake.facts[1].isDaily, isTrue);

      final aquarium = data.games[1];
      expect(aquarium.key, 'aquarium');
      expect(aquarium.hasDaily, isFalse);
      expect(aquarium.hasRank, isFalse);
    });

    test('parseGameCenterRank parses periods, pkey options, entries, and ghost challenge', () {
      final data = parseGameCenterRank(parseHtmlDocument(_sampleRankHtml), gameKey: 'snake');
      expect(data.title, '贪食蛇 · 排行榜');
      expect(data.activePeriod, 'w');
      expect(data.selectedPkey, '202653');
      expect(data.periods, hasLength(3));
      expect(data.pkeyOptions, hasLength(2));
      expect(data.entries, hasLength(1));

      final entry = data.entries.first;
      expect(entry.rank, 1);
      expect(entry.uid, '1445');
      expect(entry.username, 'Nym109');
      expect(entry.avatarUrl, '$baseUrl/data/avatar/000/00/14/45_avatar_small.jpg');
      expect(entry.score, '6020');
      expect(entry.ghostId, '10');
    });
  });

  group('Game center URL routing', () {
    test('routes lobby, rank, and play links natively while ignoring API ops', () {
      final lobby = '$baseUrl/plugin.php?id=gamecenter&cat=3'.parseUrlToRoute();
      expect(lobby?.screenPath, ScreenPaths.gameCenter);
      expect(lobby?.queryParameters['cat'], '3');

      final rank = '$baseUrl/plugin.php?id=gamecenter&mod=rank&game=snake&period=a&pkey=202652'.parseUrlToRoute();
      expect(rank?.screenPath, ScreenPaths.gameCenterRank);
      expect(rank?.queryParameters['game'], 'snake');
      expect(rank?.queryParameters['period'], 'a');
      expect(rank?.queryParameters['pkey'], '202652');

      final play = '$baseUrl/plugin.php?id=gamecenter&mod=play&game=gomoku&room=ABCDEF123456'.parseUrlToRoute();
      expect(play?.screenPath, ScreenPaths.gameCenterPlay);
      expect(play?.queryParameters['game'], 'gomoku');
      expect(play?.queryParameters['room'], 'ABCDEF123456');

      final apiOp = '$baseUrl/plugin.php?id=gamecenter&op=start&game=snake'.parseUrlToRoute();
      expect(apiOp, isNull);
    });

    test('builds clean WebView injection script', () {
      final script = buildGameCenterCleanScript();
      expect(script, contains('tsdm-app-gc-clean'));
      expect(script, contains('#toptb'));
    });
  });

  group('Game center cubits', () {
    test('GameCenterCubit loads lobby, filters search, and persists recent and favorite games', () async {
      final tmpDir = Directory.systemTemp.createTempSync('gc_prefs_test_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final prefsFile = File('${tmpDir.path}${Platform.pathSeparator}prefs.json');

      final repo = GameCenterRepository(
        fetchText: (_) => TaskEither.right(_sampleLobbyHtml),
        prefsFile: () async => prefsFile,
      );
      final cubit = GameCenterCubit(repo);

      await cubit.load();
      expect(cubit.state.loading, isFalse);
      expect(cubit.state.filteredGames, hasLength(2));

      cubit.setSearchQuery('水族');
      expect(cubit.state.filteredGames.map((e) => e.key), ['aquarium']);

      cubit.setSearchQuery('');
      await cubit.recordRecentGame('snake');
      expect(cubit.state.recentGames.map((e) => e.key), ['snake']);

      await cubit.toggleFavorite('aquarium');
      expect(cubit.state.favoriteGames.map((e) => e.key), ['aquarium']);
      await cubit.close();

      // Verify a fresh repository instance reloads persisted recent and favorite games from disk.
      final repo2 = GameCenterRepository(
        fetchText: (_) => TaskEither.right(_sampleLobbyHtml),
        prefsFile: () async => prefsFile,
      );
      final reloaded = await repo2.loadLocalPrefs();
      expect(reloaded.recentKeys, ['snake']);
      expect(reloaded.favoriteKeys, ['aquarium']);
    });

    test('GameRankCubit loads leaderboard and surfaces server errors', () async {
      final okRepo = GameCenterRepository(fetchText: (_) => TaskEither.right(_sampleRankHtml));
      final cubit = GameRankCubit(okRepo, gameKey: 'snake');
      await cubit.load();
      expect(cubit.state.data?.entries, hasLength(1));
      expect(cubit.state.period, 'w');
      await cubit.close();

      final errRepo = GameCenterRepository(
        fetchText: (_) => TaskEither.left(HttpRequestFailedException(500)),
      );
      final errCubit = GameRankCubit(errRepo, gameKey: 'snake');
      await errCubit.load();
      expect(errCubit.state.errorMessage, isNotNull);
      await errCubit.close();
    });
  });
}
