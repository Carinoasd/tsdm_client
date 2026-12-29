import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/features/game_center/cubit/game_center_cubit.dart';
import 'package:tsdm_client/features/game_center/models/models.dart';
import 'package:tsdm_client/features/game_center/repository/game_center_repository.dart';
import 'package:tsdm_client/features/game_center/utils/game_center_url.dart';
import 'package:tsdm_client/features/game_center/widgets/game_icon.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/utils/browser_launcher.dart';
import 'package:tsdm_client/utils/show_toast.dart';

/// Native lobby page of the forum's game center (`plugin.php?id=gamecenter`).
class GameCenterPage extends StatefulWidget {
  /// Constructor.
  const GameCenterPage({this.initialCat = '', this.repository, super.key});

  /// Optional initial category id (`'2'`..`'6'`, or `''` for all games).
  final String initialCat;

  /// Optional repository override for tests.
  final GameCenterRepository? repository;

  @override
  State<GameCenterPage> createState() => _GameCenterPageState();
}

class _GameCenterPageState extends State<GameCenterPage> {
  late final GameCenterRepository _repository = widget.repository ?? GameCenterRepository();
  late final GameCenterCubit _cubit = GameCenterCubit(_repository, initialCat: widget.initialCat);
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(_cubit.load());
  }

  @override
  void dispose() {
    _searchController.dispose();
    unawaited(_cubit.close());
    super.dispose();
  }

  Future<void> _openPlay(GameCenterGame game, {String? mode}) async {
    unawaited(_cubit.recordRecentGame(game.key));
    await context.pushNamed(
      ScreenPaths.gameCenterPlay,
      queryParameters: {
        'game': game.key,
        'title': game.title,
        if (mode != null && mode.isNotEmpty) 'mode': mode,
      },
    );
  }

  Future<void> _openRank(GameCenterGame game) async {
    await context.pushNamed(
      ScreenPaths.gameCenterRank,
      queryParameters: {
        'game': game.key,
        'title': game.title,
      },
    );
  }

  Future<void> _openExternalLobby(String cat) async {
    final url = gameCenterLobbyUrl(cat: cat.isEmpty ? null : cat);
    final launched = await openInExternalBrowser(Uri.parse(url));
    if (!launched && mounted) {
      showSnackBar(context: context, message: context.t.openInAppPage.browserLaunchFailed, clearPrevious: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.gameCenter;
    return BlocProvider.value(
      value: _cubit,
      child: BlocBuilder<GameCenterCubit, GameCenterState>(
        builder: (context, state) => Scaffold(
          appBar: AppBar(
            title: Text(tr.title),
            actions: [
              IconButton(
                icon: const Icon(Symbols.refresh_rounded),
                tooltip: tr.refresh,
                onPressed: state.loading ? null : () => unawaited(_cubit.load()),
              ),
              IconButton(
                icon: const Icon(Symbols.open_in_browser_rounded),
                tooltip: tr.openExternal,
                onPressed: () => unawaited(_openExternalLobby(state.selectedCat)),
              ),
            ],
          ),
          body: _buildBody(context, state),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, GameCenterState state) {
    final tr = context.t.gameCenter;
    if (state.loading && state.data == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.errorMessage != null && state.data == null) {
      return Center(
        child: Padding(
          padding: edgeInsetsL24T24R24B24,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Symbols.error_outline_rounded, size: 48, color: Theme.of(context).colorScheme.error),
              sizedBoxW12H12,
              Text(tr.loadFailed, style: Theme.of(context).textTheme.titleMedium),
              sizedBoxW8H8,
              Text(
                state.errorMessage!,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              sizedBoxW16H16,
              FilledButton.icon(
                onPressed: () => unawaited(_cubit.load()),
                icon: const Icon(Symbols.refresh_rounded),
                label: Text(tr.retry),
              ),
            ],
          ),
        ),
      );
    }

    final data = state.data;
    final filtered = state.filteredGames;
    final favorites = state.favoriteGames;
    final recent = state.recentGames;
    final favoriteSet = state.favoriteKeys.toSet();

    return RefreshIndicator(
      onRefresh: () => _cubit.load(),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (state.loading) const SliverToBoxAdapter(child: LinearProgressIndicator(minHeight: 2)),
          if (data != null && data.isGuest)
            SliverToBoxAdapter(
              child: _GuestBanner(
                onLogin: () => unawaited(
                  context.pushNamed(ScreenPaths.login).then((_) {
                    if (mounted) {
                      unawaited(_cubit.load());
                    }
                  }),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: TextField(
                controller: _searchController,
                onChanged: _cubit.setSearchQuery,
                decoration: InputDecoration(
                  hintText: tr.searchHint,
                  prefixIcon: const Icon(Symbols.search_rounded),
                  suffixIcon: state.searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Symbols.close_rounded),
                          tooltip: MaterialLocalizations.of(context).cancelButtonLabel,
                          onPressed: () {
                            _searchController.clear();
                            _cubit.setSearchQuery('');
                          },
                        )
                      : null,
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
                ),
              ),
            ),
          ),
          if (data != null && data.categories.isNotEmpty)
            SliverToBoxAdapter(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    for (final cat in data.categories)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(cat.label),
                          selected: state.selectedCat == cat.id,
                          onSelected: (_) {
                            if (state.selectedCat != cat.id) {
                              unawaited(_cubit.selectCategory(cat.id));
                            }
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          if (favorites.isNotEmpty && state.searchQuery.trim().isEmpty)
            SliverToBoxAdapter(
              child: _QuickGameStrip(
                label: tr.favorites,
                games: favorites,
                onTapGame: (game) => unawaited(_openPlay(game)),
              ),
            ),
          if (recent.isNotEmpty && state.searchQuery.trim().isEmpty)
            SliverToBoxAdapter(
              child: _QuickGameStrip(
                label: tr.recentPlayed,
                games: recent,
                onTapGame: (game) => unawaited(_openPlay(game)),
              ),
            ),
          if (filtered.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: edgeInsetsL24T24R24B24,
                  child: Text(
                    tr.emptyGames,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  final crossAxisCount = constraints.crossAxisExtent >= 900
                      ? 3
                      : constraints.crossAxisExtent >= 600
                      ? 2
                      : 1;
                  if (crossAxisCount == 1) {
                    return SliverList.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => sizedBoxW8H8,
                      itemBuilder: (context, index) => _GameCard(
                        game: filtered[index],
                        isFavorite: favoriteSet.contains(filtered[index].key),
                        onToggleFavorite: () => unawaited(_cubit.toggleFavorite(filtered[index].key)),
                        onPlay: () => unawaited(_openPlay(filtered[index])),
                        onDaily: filtered[index].hasDaily
                            ? () => unawaited(_openPlay(filtered[index], mode: 'daily'))
                            : null,
                        onRank: filtered[index].hasRank ? () => unawaited(_openRank(filtered[index])) : null,
                      ),
                    );
                  }
                  return SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      mainAxisExtent: 224,
                    ),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) => _GameCard(
                      game: filtered[index],
                      compact: true,
                      isFavorite: favoriteSet.contains(filtered[index].key),
                      onToggleFavorite: () => unawaited(_cubit.toggleFavorite(filtered[index].key)),
                      onPlay: () => unawaited(_openPlay(filtered[index])),
                      onDaily: filtered[index].hasDaily
                          ? () => unawaited(_openPlay(filtered[index], mode: 'daily'))
                          : null,
                      onRank: filtered[index].hasRank ? () => unawaited(_openRank(filtered[index])) : null,
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _GuestBanner extends StatelessWidget {
  const _GuestBanner({required this.onLogin});

  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.gameCenter;
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Symbols.info_rounded, size: 18, color: colorScheme.onSecondaryContainer),
          sizedBoxW8H8,
          Expanded(
            child: Text(
              tr.guestHint,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colorScheme.onSecondaryContainer),
            ),
          ),
          TextButton(onPressed: onLogin, child: Text(tr.loginNow)),
        ],
      ),
    );
  }
}

class _QuickGameStrip extends StatelessWidget {
  const _QuickGameStrip({
    required this.label,
    required this.games,
    required this.onTapGame,
  });

  final String label;
  final List<GameCenterGame> games;
  final ValueChanged<GameCenterGame> onTapGame;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        sizedBoxW8H8,
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final game in games)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ActionChip(
                    avatar: GameIcon(iconUrl: game.iconUrl, size: 20, borderRadius: 4),
                    label: Text(game.title),
                    onPressed: () => onTapGame(game),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _GameCard extends StatelessWidget {
  const _GameCard({
    required this.game,
    required this.isFavorite,
    required this.onToggleFavorite,
    required this.onPlay,
    this.onDaily,
    this.onRank,
    this.compact = false,
  });

  final GameCenterGame game;
  final bool isFavorite;
  final VoidCallback onToggleFavorite;
  final VoidCallback onPlay;
  final VoidCallback? onDaily;
  final VoidCallback? onRank;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.gameCenter;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPlay,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  GameIcon(iconUrl: game.iconUrl),
                  sizedBoxW12H12,
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          game.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        if (game.meta.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            game.meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.outline),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      isFavorite ? Symbols.star_rounded : Symbols.star_outline_rounded,
                      fill: isFavorite ? 1 : 0,
                      color: isFavorite ? colorScheme.primary : colorScheme.outline,
                      size: 20,
                    ),
                    tooltip: isFavorite ? tr.removeFavorite : tr.addFavorite,
                    onPressed: onToggleFavorite,
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              if (game.intro.isNotEmpty) ...[
                sizedBoxW8H8,
                Text(
                  game.intro,
                  maxLines: compact ? 2 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
              if (game.facts.isNotEmpty) ...[
                const SizedBox(height: 6),
                for (final fact in game.facts.take(compact ? 1 : 2))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      fact.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: fact.isDaily ? colorScheme.primary : colorScheme.outline,
                      ),
                    ),
                  ),
              ],
              if (compact) const Spacer() else sizedBoxW8H8,
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: onPlay,
                    icon: const Icon(Symbols.play_arrow_rounded, size: 18),
                    label: Text(game.playLabel.isNotEmpty ? game.playLabel : tr.play),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                  ),
                  if (onDaily != null)
                    OutlinedButton.icon(
                      onPressed: onDaily,
                      icon: const Icon(Symbols.calendar_today_rounded, size: 16),
                      label: Text(tr.dailyChallenge),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                    ),
                  if (onRank != null)
                    TextButton.icon(
                      onPressed: onRank,
                      icon: const Icon(Symbols.leaderboard_rounded, size: 16),
                      label: Text(game.rankLabel.isNotEmpty ? game.rankLabel : tr.leaderboard),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
