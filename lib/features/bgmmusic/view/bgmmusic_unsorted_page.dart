import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_sections.dart' show WorkSectionTitle;
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_hero.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_scope.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

/// The threads of the music boards that are linked to no release yet: only an editor gets them.
class BgmMusicUnsortedPage extends StatelessWidget {
  /// Constructor.
  const BgmMusicUnsortedPage({
    this.fid,
    this.initialData,
    this.repository,
    this.dataSaver,
    this.currentUid,
    super.key,
  });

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
          title: Text(tr.wall.unsorted),
          bottom: session.progress,
          actions: [
            // Each thread has its edit button below; the editor's list of unmatched threads (search, several at
            // once) is one step away.
            if (session.canEdit)
              IconButton(
                key: const ValueKey('bgmmusic-unsorted-editor'),
                tooltip: tr.unsorted.openEditor,
                icon: const Icon(Icons.fact_check_outlined),
                onPressed: () => unawaited(
                  session.openEditor<void>(ScreenPaths.bgmMusicEdit, queryParameters: {'tab': 'unmatched'}),
                ),
              ),
          ],
        ),
        // The app's page keys: F5 and Ctrl+R read the index again.
        body: KeyboardPageActions(
          onRefresh: session.refresh,
          child: session.body((index) => _UnsortedBody(session: session, index: index)),
        ),
      );
    },
  );
}

/// The unsorted threads (music.js `open('u')`): what they are in a line, their number, and the list, newest first.
class _UnsortedBody extends StatelessWidget {
  const _UnsortedBody({required this.session, required this.index});

  final BgmMusicSession session;
  final BgmMusicIndex index;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic;
    final threads = index.unsorted;
    // The plugin sends these threads to an editor of their board only: a member who edits nothing has none, and an
    // editor may have sorted them all. Nothing went wrong either way.
    if (threads.isEmpty) {
      return BgmMusicNothingHere(
        key: const ValueKey('bgmmusic-unsorted-empty'),
        message: tr.unsorted.empty,
        wallLabel: tr.unsorted.toWall,
        icon: Icons.task_alt_outlined,
        onWall: () => bgmMusicGoToWall(context, session),
        onRefresh: session.refresh,
      );
    }
    final info = index.wall.info;
    return RefreshIndicator(
      onRefresh: session.refresh,
      child: CustomScrollView(
        key: const ValueKey('bgmmusic-unsorted-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Text(
                tr.wall.unsortedSub,
                key: const ValueKey('bgmmusic-unsorted-sub'),
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: WorkSectionTitle(
              // Not the shared "related threads": these are related to nothing, which is the point of the page.
              tr.unsorted.count(n: threads.length),
              key: const ValueKey('bgmmusic-unsorted-title'),
            ),
          ),
          // The plugin counts here every thread without a release, those still queued for matching too (status 0,
          // api.inc.php); the editor's Unmatched tab, which the app bar's button opens, lists only those the matching
          // gave up on. Said, so that the two numbers do not look like a fault.
          if (index.wall.pending > 0)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  tr.unsorted.pending(n: index.wall.pending),
                  key: const ValueKey('bgmmusic-unsorted-pending'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          BgmMusicThreadsSliver(
            index: index,
            threads: threads,
            onOpen: (t) {
              // A field that kept the focus would bring the keyboard back on return.
              FocusManager.instance.primaryFocus?.unfocus();
              unawaited(context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': '${t.tid}'}));
            },
            // Whatever the manage mode (the web page shows its links only in that mode, music.js `canEdit`): the
            // page exists only to sort these threads, and a list of them without its buttons would be a dead end.
            onEdit: (t) => bgmMusicEditsForum(info, t.fid)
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
