import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_sections.dart' show WorkSectionTitle;
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart' show BgmMusicEditorConf;
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_artist_summary.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_hero.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_labels.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_scope.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

/// One artist of the music wall, with the releases that have threads.
class BgmMusicArtistPage extends StatelessWidget {
  /// Constructor.
  const BgmMusicArtistPage({
    required this.aid,
    this.fid,
    this.initialData,
    this.repository,
    this.dataSaver,
    this.currentUid,
    super.key,
  });

  /// The artist.
  final int aid;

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
      final artist = session.index?.wall.artists[aid];
      return Scaffold(
        appBar: AppBar(
          title: Text(artist == null ? tr.artist.title : bgmMusicArtistName(artist)),
          bottom: session.progress,
          actions: [
            // The threads listed here get their edit buttons in the manage mode, as on the wall's pages.
            if (session.canEdit && artist != null)
              IconButton(
                key: const ValueKey('bgmmusic-artist-manage'),
                tooltip: tr.wall.manage,
                isSelected: session.manage,
                // The app bar's icon colour hides the selected colour, and the two icons are nearly one drawing: a
                // tonal background says the mode is on, where the edit buttons of the threads may be off the screen.
                style: session.manage
                    ? IconButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
                        foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
                      )
                    : null,
                icon: const Icon(Icons.edit_note_outlined),
                selectedIcon: const Icon(Icons.edit_note),
                onPressed: () => session.manage = !session.manage,
              ),
          ],
        ),
        // The app's page keys: F5 and Ctrl+R read the index again.
        body: KeyboardPageActions(
          onRefresh: session.refresh,
          child: session.body(
            (index) => switch (index.wall.artists[aid]) {
              final artist? => _ArtistBody(session: session, index: index, artist: artist),
              // No failure: the index answered, it only has no such artist (a link to one whose threads are gone).
              null => BgmMusicNothingHere(
                key: const ValueKey('bgmmusic-artist-not-found'),
                message: tr.artist.notFound,
                wallLabel: tr.artist.toWall,
                icon: Icons.person_off_outlined,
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

/// Whether artist [aid] is one of Bangumi's: the plugin gives its own ids, from [BgmMusicEditorConf.defaultIdBase]
/// up, to the artists of releases imported from a store, and those have no page on Bangumi.
bool bgmMusicArtistOnBangumi(int aid) => aid > 0 && aid < BgmMusicEditorConf.defaultIdBase;

/// The page of [artist] (music.js `artistView`): the head, the summary, the releases that have threads and every
/// thread of those releases, as one list built as it scrolls.
class _ArtistBody extends StatelessWidget {
  const _ArtistBody({required this.session, required this.index, required this.artist});

  final BgmMusicSession session;
  final BgmMusicIndex index;
  final BgmMusicArtist artist;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic;
    final name = bgmMusicArtistName(artist);
    final releases = index.artistReleases(artist.id);
    final threads = index.artistThreads(artist.id);
    final info = index.wall.info;
    return RefreshIndicator(
      onRefresh: session.refresh,
      child: CustomScrollView(
        key: const ValueKey('bgmmusic-artist-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: BgmMusicHero(
              cover: BgmMusicCover(
                key: const ValueKey('bgmmusic-artist-cover'),
                url: artist.image,
                placeholder: name,
                dataSaver: session.dataSaver,
                shape: BgmMusicCoverShape.round,
                tapToLoad: true,
              ),
              title: name,
              altTitles: [bgmMusicArtistAltTitle(context, artist)],
              meta: [
                // The web page links every artist to Bangumi's person page, which does not exist for an artist the
                // plugin made up for an imported release: no link then, rather than a dead one.
                if (bgmMusicArtistOnBangumi(artist.id))
                  BgmMusicHeroLink(
                    key: const ValueKey('bgmmusic-artist-bangumi'),
                    label: tr.artist.bangumi,
                    url: bgmMusicArtistUrl(artist.id),
                  ),
              ],
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: BgmMusicArtistSummary(aid: artist.id, repository: session.source.repository),
            ),
          ),
          if (releases.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: WorkSectionTitle(
                tr.artist.releases(n: releases.length),
                key: const ValueKey('bgmmusic-artist-releases-title'),
              ),
            ),
            SliverToBoxAdapter(
              child: BgmMusicReleaseStrip(
                key: const ValueKey('bgmmusic-artist-releases'),
                releases: releases,
                // The year first (the plugin puts it last): the line is cut to the tile's width, and a long role name
                // ("Character song") would otherwise push the year out.
                subtitleOf: (e) => [
                  bgmMusicYear(e.release.date),
                  if (e.firstRole case final role?) bgmMusicRoleLabel(context, role),
                ].where((s) => s.isNotEmpty).join(tr.labels.separator),
                dataSaver: session.dataSaver,
                onOpen: (e) => unawaited(
                  session.open<void>(ScreenPaths.bgmMusicRelease, pathParameters: {'sid': '${e.id}'}),
                ),
              ),
            ),
          ],
          SliverToBoxAdapter(
            child: WorkSectionTitle(
              tr.threads.title(n: threads.length),
              key: const ValueKey('bgmmusic-artist-threads-title'),
            ),
          ),
          if (threads.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(tr.threads.empty, key: const ValueKey('bgmmusic-artist-no-threads')),
              ),
            )
          else
            BgmMusicThreadsSliver(
              index: index,
              threads: threads,
              onOpen: (t) {
                // A field that kept the focus would bring the keyboard back on return.
                FocusManager.instance.primaryFocus?.unfocus();
                unawaited(context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': '${t.tid}'}));
              },
              onEdit: (t) => session.manage && bgmMusicEditsForum(info, t.fid)
                  ? () => unawaited(
                      session.openEditor<void>(
                        ScreenPaths.bgmMusicAssign,
                        pathParameters: {'tid': '${t.tid}'},
                        threadFid: t.fid,
                      ),
                    )
                  : null,
            ),
          SliverToBoxAdapter(child: SizedBox(height: 16 + MediaQuery.paddingOf(context).bottom)),
        ],
      ),
    );
  }
}
