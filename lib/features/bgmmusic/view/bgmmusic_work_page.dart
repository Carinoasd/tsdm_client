import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart' show bgmIndexBangumiUrl;
import 'package:tsdm_client/features/bgmindex/widgets/work_sections.dart' show WorkSectionTitle;
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_hero.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_labels.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_scope.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

/// One work (an anime, a game, a drama, a film) of the music wall, with the music made for it.
class BgmMusicWorkPage extends StatelessWidget {
  /// Constructor.
  const BgmMusicWorkPage({
    required this.sid,
    this.fid,
    this.initialData,
    this.repository,
    this.dataSaver,
    this.currentUid,
    super.key,
  });

  /// The work.
  final int sid;

  /// The board of the wall it was opened from; null for every music board.
  final int? fid;

  /// The route's extra: the `BgmMusicIndexSource` of the page that opened this one, so that the page shows without asking
  /// again. Anything else, or nothing (a link), makes the page read the index itself.
  final Object? initialData;

  /// Injected for tests: makes the repository of the account logged in, called again when the page starts over for
  /// another account. The account's network client otherwise.
  final BgmMusicRepository Function()? repository;

  /// Injected for tests; the setting otherwise.
  final DataSaverMode? dataSaver;

  /// Injected for tests: the account whose choices are brought back; the account logged in otherwise.
  final int Function()? currentUid;

  @override
  Widget build(BuildContext context) => BgmMusicScope(
    fid: fid,
    initialData: initialData,
    repository: repository,
    dataSaver: dataSaver,
    currentUid: currentUid,
    builder: (context, session) {
      final tr = context.t.bgmMusic;
      return Scaffold(
        appBar: AppBar(
          title: Text(switch (session.index?.wall.works[sid]) {
            final w? => bgmMusicWorkTitle(context, w),
            null => tr.work.title,
          }),
          bottom: session.progress,
        ),
        // The app's page keys: F5 and Ctrl+R read the index again.
        body: KeyboardPageActions(
          onRefresh: session.refresh,
          child: session.body(
            (index) => switch (index.wall.works[sid]) {
              final work? => _WorkBody(session: session, index: index, work: work),
              // No failure: the index answered, it only has no such work.
              null => BgmMusicNothingHere(
                key: const ValueKey('bgmmusic-work-not-found'),
                message: tr.work.notFound,
                wallLabel: tr.work.toWall,
                icon: Icons.search_off_outlined,
                onWall: () => bgmMusicGoToWall(context, session),
                onRefresh: session.refresh,
              ),
            },
          ),
        ),
      );
    },
  );
}

/// The page of [work] (music.js `workView`): the head, then its music grouped by what it is to the work. The web
/// page lists no threads here (they are on each release), and neither does this one.
class _WorkBody extends StatelessWidget {
  const _WorkBody({required this.session, required this.index, required this.work});

  final BgmMusicSession session;
  final BgmMusicIndex index;
  final BgmMusicWork work;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic;
    final textTheme = Theme.of(context).textTheme;
    final title = bgmMusicWorkTitle(context, work);
    final groups = index.workGroups(work.id);
    return RefreshIndicator(
      onRefresh: session.refresh,
      child: CustomScrollView(
        key: const ValueKey('bgmmusic-work-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: BgmMusicHero(
              cover: BgmMusicCover(
                key: const ValueKey('bgmmusic-work-cover'),
                url: work.image,
                placeholder: title,
                dataSaver: session.dataSaver,
                shape: BgmMusicCoverShape.portrait,
                tapToLoad: true,
              ),
              title: title,
              altTitles: bgmMusicWorkAltTitles(context, work),
              meta: [
                Text(
                  bgmMusicFamilyLabel(context, index.familyOf(work.id)),
                  key: const ValueKey('bgmmusic-work-family'),
                  style: textTheme.bodyMedium,
                ),
                if (work.date.isNotEmpty)
                  Text(work.date, key: const ValueKey('bgmmusic-work-date'), style: textTheme.bodyMedium),
                BgmMusicHeroLink(
                  key: const ValueKey('bgmmusic-work-bangumi'),
                  label: tr.work.bangumi,
                  url: bgmIndexBangumiUrl(work.id),
                ),
              ],
              extra: [
                // Only a work that an anime index board has threads of (`idx`): its page there.
                if (work.animeFid != 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: FilledButton.tonalIcon(
                      key: const ValueKey('bgmmusic-work-open-anime'),
                      icon: const Icon(Icons.movie_outlined, size: 18),
                      label: Text(tr.work.openAnime),
                      onPressed: () {
                        FocusManager.instance.primaryFocus?.unfocus();
                        unawaited(
                          context.pushNamed(
                            ScreenPaths.bgmIndexWork,
                            pathParameters: {'sid': '${work.id}'},
                            queryParameters: {'fid': '${work.animeFid}'},
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
          if (groups.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                child: Text(tr.work.noMusic, key: const ValueKey('bgmmusic-work-no-music')),
              ),
            ),
          for (final (:role, :releases) in groups) ...[
            SliverToBoxAdapter(
              child: WorkSectionTitle(
                role == null ? tr.work.music : bgmMusicRoleLabel(context, role),
                key: ValueKey('bgmmusic-work-group-${role?.name ?? 'other'}'),
              ),
            ),
            SliverToBoxAdapter(
              child: BgmMusicReleaseStrip(
                key: ValueKey('bgmmusic-work-releases-${role?.name ?? 'other'}'),
                releases: releases,
                // The year first (the plugin puts it last): the line is cut to the tile's width, and the artists'
                // names would otherwise push out the year, which tells apart the releases of a group.
                subtitleOf: (e) => [
                  bgmMusicYear(e.release.date),
                  index.artistLine(e),
                ].where((s) => s.isNotEmpty).join(tr.labels.separator),
                dataSaver: session.dataSaver,
                onOpen: (e) => unawaited(
                  session.open<void>(ScreenPaths.bgmMusicRelease, pathParameters: {'sid': '${e.id}'}),
                ),
              ),
            ),
          ],
          SliverToBoxAdapter(child: SizedBox(height: 16 + MediaQuery.paddingOf(context).bottom)),
        ],
      ),
    );
  }
}
