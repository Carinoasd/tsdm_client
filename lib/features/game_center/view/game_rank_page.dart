import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/features/game_center/cubit/game_rank_cubit.dart';
import 'package:tsdm_client/features/game_center/models/models.dart';
import 'package:tsdm_client/features/game_center/repository/game_center_repository.dart';
import 'package:tsdm_client/features/game_center/utils/game_center_url.dart';
import 'package:tsdm_client/features/game_center/widgets/game_icon.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/themes/app_themes.dart';
import 'package:tsdm_client/utils/browser_launcher.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/network_indicator_image.dart';

/// Native leaderboard page for a single game (`plugin.php?id=gamecenter&mod=rank&game=...`).
class GameRankPage extends StatefulWidget {
  /// Constructor.
  const GameRankPage({
    required this.gameKey,
    this.gameTitle,
    this.initialPeriod,
    this.initialPkey,
    this.repository,
    super.key,
  });

  /// Game identifier.
  final String gameKey;

  /// Optional game title shown while loading.
  final String? gameTitle;

  /// Optional initial period (`d`, `w`, `a`, `c`).
  final String? initialPeriod;

  /// Optional initial historical period key (`pkey`).
  final String? initialPkey;

  /// Optional repository override for tests.
  final GameCenterRepository? repository;

  @override
  State<GameRankPage> createState() => _GameRankPageState();
}

class _GameRankPageState extends State<GameRankPage> {
  late final GameCenterRepository _repository = widget.repository ?? GameCenterRepository();
  late final GameRankCubit _cubit = GameRankCubit(
    _repository,
    gameKey: widget.gameKey,
    initialPeriod: widget.initialPeriod,
    initialPkey: widget.initialPkey,
  );

  @override
  void initState() {
    super.initState();
    unawaited(_cubit.load());
  }

  @override
  void dispose() {
    unawaited(_cubit.close());
    super.dispose();
  }

  Future<void> _openPlay({String? ghostId}) async {
    unawaited(_repository.recordRecentGame(widget.gameKey));
    final title = widget.gameTitle ?? _cubit.state.data?.title ?? widget.gameKey;
    await context.pushNamed(
      ScreenPaths.gameCenterPlay,
      queryParameters: {
        'game': widget.gameKey,
        'title': title,
        if (ghostId != null && ghostId.isNotEmpty) 'ghost': ghostId,
      },
    );
  }

  Future<void> _openExternalRank(GameRankState state) async {
    final url = gameCenterRankUrl(game: widget.gameKey, period: state.period, pkey: state.pkey);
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
      child: BlocBuilder<GameRankCubit, GameRankState>(
        builder: (context, state) {
          final appBarTitle = (state.data?.title.isNotEmpty ?? false)
              ? state.data!.title
              : (widget.gameTitle?.isNotEmpty ?? false)
              ? '${widget.gameTitle} · ${tr.leaderboard}'
              : tr.leaderboard;
          return Scaffold(
            appBar: AppBar(
              title: Text(appBarTitle),
              actions: [
                IconButton(
                  icon: const Icon(Symbols.play_arrow_rounded),
                  tooltip: tr.play,
                  onPressed: () => unawaited(_openPlay()),
                ),
                IconButton(
                  icon: const Icon(Symbols.refresh_rounded),
                  tooltip: tr.refresh,
                  onPressed: state.loading ? null : () => unawaited(_cubit.load()),
                ),
                IconButton(
                  icon: const Icon(Symbols.open_in_browser_rounded),
                  tooltip: tr.openExternal,
                  onPressed: () => unawaited(_openExternalRank(state)),
                ),
              ],
            ),
            body: _buildBody(context, state),
          );
        },
      ),
    );
  }

  Widget _buildBody(BuildContext context, GameRankState state) {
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
              Text(state.errorMessage!, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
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
    if (data == null) {
      return const SizedBox.shrink();
    }

    return RefreshIndicator(
      onRefresh: () => _cubit.load(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          if (state.loading) const LinearProgressIndicator(minHeight: 2),
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  GameIcon(iconUrl: data.iconUrl, size: 42),
                  sizedBoxW12H12,
                  Expanded(
                    child: Text(
                      data.title.isNotEmpty ? data.title : widget.gameKey,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => unawaited(_openPlay()),
                    icon: const Icon(Symbols.play_arrow_rounded, size: 18),
                    label: Text(tr.play),
                  ),
                ],
              ),
            ),
          ),
          if (data.periods.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  for (final tab in data.periods)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(tab.label),
                        selected: tab.active || state.period == tab.period,
                        onSelected: (_) {
                          if (!tab.active) {
                            unawaited(_cubit.selectPeriod(tab.period));
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
          if (data.pkeyOptions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: DropdownButtonFormField<String>(
                style: AppTheme.dropdownStyle(context),
                initialValue: data.selectedPkey ?? data.pkeyOptions.first.value,
                isExpanded: true,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: tr.historyPeriod,
                  border: const OutlineInputBorder(),
                ),
                items: [
                  for (final option in data.pkeyOptions)
                    DropdownMenuItem<String>(
                      value: option.value,
                      child: Text(option.label, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (value) {
                  if (value != null && value != state.pkey) {
                    unawaited(_cubit.selectPkey(value));
                  }
                },
              ),
            ),
          if (data.entries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Text(
                  data.emptyMessage.isNotEmpty ? data.emptyMessage : tr.emptyRank,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
            )
          else
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < data.entries.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    _RankRow(
                      entry: data.entries[i],
                      onTapUser: switch (data.entries[i].uid) {
                        final uid? => () => unawaited(
                          context.pushNamed(ScreenPaths.profile, queryParameters: {'uid': uid}),
                        ),
                        null => null,
                      },
                      onGhostChallenge: data.entries[i].ghostId != null
                          ? () => unawaited(_openPlay(ghostId: data.entries[i].ghostId))
                          : null,
                    ),
                  ],
                ],
              ),
            ),
          if (data.footnote.isNotEmpty) ...[
            sizedBoxW12H12,
            Text(
              data.footnote,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.outline,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RankRow extends StatelessWidget {
  const _RankRow({required this.entry, this.onTapUser, this.onGhostChallenge});

  final GameRankEntry entry;
  final VoidCallback? onTapUser;
  final VoidCallback? onGhostChallenge;

  Color _badgeColor(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return switch (entry.rank) {
      1 => const Color(0xFFD99B00),
      2 => const Color(0xFF7B8794),
      3 => const Color(0xFFB56936),
      _ => cs.surfaceContainerHighest,
    };
  }

  Color _badgeTextColor(BuildContext context) =>
      entry.rank <= 3 ? Colors.white : Theme.of(context).colorScheme.onSurfaceVariant;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.gameCenter;
    final theme = Theme.of(context);
    return ListTile(
      onTap: onTapUser,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _badgeColor(context),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Text(
              '${entry.rank}',
              style: theme.textTheme.labelMedium?.copyWith(
                color: _badgeTextColor(context),
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          sizedBoxW8H8,
          ClipOval(
            child: entry.avatarUrl != null
                ? NetworkIndicatorImage(entry.avatarUrl!, width: 32, height: 32, fit: BoxFit.cover)
                : CircleAvatar(
                    radius: 16,
                    child: Text(entry.username.isNotEmpty ? entry.username.characters.first : '?'),
                  ),
          ),
        ],
      ),
      title: Text(entry.username, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: entry.time.isNotEmpty
          ? Text(
              entry.time,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
            )
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            entry.score,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: theme.colorScheme.primary,
            ),
          ),
          if (onGhostChallenge != null) ...[
            const SizedBox(width: 4),
            IconButton(
              icon: const Icon(Symbols.swords_rounded, size: 20),
              tooltip: tr.ghostChallenge,
              onPressed: onGhostChallenge,
              visualDensity: VisualDensity.compact,
            ),
          ],
        ],
      ),
    );
  }
}
