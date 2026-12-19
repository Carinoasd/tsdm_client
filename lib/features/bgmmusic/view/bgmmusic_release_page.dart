import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_sections.dart' show WorkSectionTitle;
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_labels.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_release_details.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_release_head.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_release_sections.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_scope.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_shared.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// One release (a single, an album, a soundtrack, a concert) of the music wall: the plugin's pop-up of a release
/// (music.js `releaseView`, `releaseExtra`). What it is, its artists and works, its editions, the other releases of
/// its name and the albums that hold it come from the index; its credits, tracks, stores and summary are asked of the
/// plugin once the page shows; then the threads that share it.
///
/// A release the index does not have (a link to one that is gone, or of another board) is said so, with a way to the
/// wall. After an editor moved every thread of the release away on its edit page, or gave its only thread another
/// release on the assign page, the page shows the release they went to.
class BgmMusicReleasePage extends StatefulWidget {
  /// Constructor.
  const BgmMusicReleasePage({
    required this.sid,
    this.fid,
    this.initialData,
    this.repository,
    this.dataSaver,
    this.currentUid,
    super.key,
  });

  /// The release.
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
  State<BgmMusicReleasePage> createState() => _BgmMusicReleasePageState();
}

class _BgmMusicReleasePageState extends State<BgmMusicReleasePage> {
  /// The release shown: the one asked for, or the one its threads were moved to. Kept above the scope, so that a
  /// page started over for another account shows it again.
  late int _sid = widget.sid;

  /// The release shown before its threads were all moved to [_sid]: when an index read after a later change of the
  /// index (the move undone from its message, which outlives the editor's page) holds it again, the page goes back to
  /// it, whose threads are back, rather than staying on the target or saying it is gone.
  int? _movedFrom;

  /// [bgmMusicChanges] when the move was told (the move's own change included), and the latest index read for no
  /// change since: only an index read after another change can tell that the threads came back.
  int _movedChanges = 0;
  BgmMusicIndex? _movedIndex;

  /// The thread of [_sid] whose releases were just changed on the assign page opened from this one, and the index
  /// shown when that page closed: the first index read after it decides whether the page follows the thread
  /// ([_followIfLeft]).
  int? _assignedTid;
  BgmMusicIndex? _assignedIndex;

  @override
  void didUpdateWidget(BgmMusicReleasePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sid != widget.sid) {
      _sid = widget.sid;
      _movedFrom = null;
      _movedIndex = null;
      _assignedTid = null;
      _assignedIndex = null;
    }
  }

  void _onAssigned(int tid, BgmMusicIndex? shown) {
    _assignedTid = tid;
    _assignedIndex = shown;
  }

  /// After a thread of the release was given other releases on the assign page (it was filed under the wrong one),
  /// the first index read since tells whether the release is still there. When it left the index (that thread was its
  /// only one: the plugin lists only releases with threads), the page shows the first release the thread is in now,
  /// as after a move of the whole release ([_onMoved]), rather than saying the release the editor just fixed is
  /// gone; an undo then brings it back ([_backIfUndone]). Derived from the index this build shows: no setState.
  void _followIfLeft(BgmMusicIndex? index) {
    final tid = _assignedTid;
    if (tid == null || index == null || identical(index, _assignedIndex)) return;
    _assignedTid = null;
    _assignedIndex = null;
    if (index.entry(_sid) != null) return;
    final thread = index.wall.threads.firstWhereOrNull((t) => t.tid == tid);
    final to = thread?.sids.firstWhereOrNull((sid) => index.entry(sid) != null);
    if (to == null) return;
    _movedFrom = _sid;
    _movedChanges = bgmMusicChanges.value;
    _movedIndex = index;
    _sid = to;
  }

  void _onMoved(int from, int to, BgmMusicIndex? shown) => setState(() {
    _movedFrom = from;
    _movedChanges = bgmMusicChanges.value;
    _movedIndex = shown;
    _sid = to;
  });

  /// Back to the release the threads were moved from once an index read after a later change holds it again. A full
  /// move leaves it without a thread, which the plugin then leaves out of the index (api.inc.php lists only releases
  /// with threads), so finding it means the threads came back. Reads for the move itself do not count: they may
  /// predate it, or come from a cache that still lists it.
  void _backIfUndone(BgmMusicIndex? index) {
    final from = _movedFrom;
    if (from == null || index == null || identical(index, _movedIndex)) return;
    if (bgmMusicChanges.value == _movedChanges) {
      _movedIndex = index;
      return;
    }
    if (index.entry(from) == null) return;
    // Derived from the index this build shows: no setState, this build already uses it.
    _sid = from;
    _movedFrom = null;
    _movedIndex = null;
  }

  @override
  Widget build(BuildContext context) => BgmMusicScope(
    fid: widget.fid,
    initialData: widget.initialData,
    repository: widget.repository,
    dataSaver: widget.dataSaver,
    currentUid: widget.currentUid,
    builder: (context, session) {
      final tr = context.t.bgmMusic;
      _backIfUndone(session.index);
      _followIfLeft(session.index);
      final entry = session.index?.entry(_sid);
      return Scaffold(
        appBar: AppBar(
          title: Text(entry == null ? tr.release.title : bgmMusicReleaseTitle(context, entry.release)),
          bottom: session.progress,
          actions: [
            if (session.canEdit)
              IconButton(
                key: const ValueKey('bgmmusic-release-manage'),
                tooltip: tr.wall.manage,
                isSelected: session.manage,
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
            (index) => switch (entry) {
              // The release may come with the read going on (the one its threads were just moved to, on another
              // board's wall until now): no "not found" before that read answered.
              null when session.loading => const Center(child: CircularProgressIndicator()),
              null => _Missing(session: session),
              final entry => _Release(
                // Another release: the page starts at its top, with its own details.
                key: ValueKey('bgmmusic-release-$_sid'),
                session: session,
                index: index,
                entry: entry,
                onMoved: (sid) => _onMoved(entry.id, sid, session.index),
                onAssigned: (tid) => _onAssigned(tid, session.index),
              ),
            },
          ),
        ),
      );
    },
  );
}

/// The index has no such release: said plainly, with a way to the wall (the one under this page when there is one).
class _Missing extends StatelessWidget {
  const _Missing({required this.session});

  final BgmMusicSession session;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic;
    final theme = Theme.of(context);
    return Center(
      key: const ValueKey('bgmmusic-release-missing'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.album_outlined, size: 48, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(tr.errors.noSubject, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Text(
              tr.release.notFoundHint,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              key: const ValueKey('bgmmusic-release-to-wall'),
              onPressed: () {
                // Opened from a wall: back to it rather than another wall over this page.
                if (!bgmMusicBackToWall(context, session.source)) {
                  unawaited(session.open<void>(ScreenPaths.bgmMusicWall));
                }
              },
              child: Text(tr.release.toWall),
            ),
          ],
        ),
      ),
    );
  }
}

/// The page of [entry] for the account of [session].
class _Release extends StatefulWidget {
  const _Release({
    required this.session,
    required this.index,
    required this.entry,
    required this.onMoved,
    required this.onAssigned,
    super.key,
  });

  final BgmMusicSession session;
  final BgmMusicIndex index;
  final BgmMusicEntry entry;

  /// Every thread of the release was moved to the release of this id.
  final ValueChanged<int> onMoved;

  /// Something was written on the assign page of the thread of this id, opened from this page.
  final ValueChanged<int> onAssigned;

  @override
  State<_Release> createState() => _ReleaseState();
}

class _ReleaseState extends State<_Release> {
  late final _details = BgmMusicReleaseDetailsLoader(
    repository: widget.session.source.repository,
    sid: widget.entry.id,
    onChanged: () {
      if (mounted) setState(() {});
    },
  );

  /// Whether the route of the page is the one on top: a page under another one asks nothing.
  bool _onTop = true;

  BgmMusicSession get _session => widget.session;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onTop = ModalRoute.isCurrentOf(context) ?? true;
    // First shown, or shown again (an edit page closed): the details are asked, again when the index changed.
    if (_onTop) _details.ensure();
  }

  @override
  void didUpdateWidget(_Release oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_onTop) {
      return;
    }
    if (!identical(oldWidget.index, widget.index) && _details.failed && !_details.known) {
      // The index was read again (the page pulled down, F5) while the page says the details failed: the member asked
      // for the page afresh, so they are asked again too, rather than the failure staying until its small retry is
      // found. A rebuild with the same index asks nothing, and a failed re-ask behind details still shown is not
      // repeated by every read, so nothing is asked over and over.
      unawaited(_details.load());
    } else {
      // The index was read again after a change told while the page is on top (an undo pressed in a message).
      _details.ensure();
    }
  }

  void _openRelease(int sid) {
    // Its own tile in the list of same-name releases: already here.
    if (sid == widget.entry.id) return;
    unawaited(_session.open<void>(ScreenPaths.bgmMusicRelease, pathParameters: {'sid': '$sid'}));
  }

  void _openArtist(int aid) =>
      unawaited(_session.open<void>(ScreenPaths.bgmMusicArtist, pathParameters: {'aid': '$aid'}));

  /// A page outside the forum (Bangumi, a store): only a web address ([bgmMusicSafeUrl], checked by the logic that
  /// made the link).
  void _openUrl(String url) => unawaited(context.dispatchAsUrl(url));

  Future<void> _fix() async {
    final result = await _session.openEditor<Object?>(
      ScreenPaths.bgmMusicReleaseEdit,
      pathParameters: {'sid': '${widget.entry.id}'},
    );
    // Moved as a whole (整批搬移): this release has no thread left, the page shows the one they went to. The scope
    // reads the index again by itself.
    if (result is BgmMusicMoved && mounted) {
      widget.onMoved(result.sid);
    }
  }

  /// Fix the releases of thread [t] (filed under the wrong one): the page closes with `true` after a write.
  Future<void> _assign(BgmMusicThread t) async {
    final result = await _session.openEditor<Object?>(
      ScreenPaths.bgmMusicAssign,
      pathParameters: {'tid': '${t.tid}'},
      threadFid: t.fid,
    );
    if (result == true && mounted) widget.onAssigned(t.tid);
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic;
    final index = widget.index;
    final entry = widget.entry;
    final info = index.wall.info;
    final separator = tr.labels.separator;
    final versions = index.versionsOf(entry);
    final within = index.withinOf(entry);
    return RefreshIndicator(
      onRefresh: _session.refresh,
      child: CustomScrollView(
        // A short release (a name and one thread) does not fill the window: the pull must still reach the indicator.
        // Said outright, as on the other pages, rather than left to the primary scroll view's default.
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: BgmMusicReleaseHead(
              index: index,
              entry: entry,
              dataSaver: _session.dataSaver,
              onArtist: (a) => _openArtist(a.id),
              onWork: (w) =>
                  unawaited(_session.open<void>(ScreenPaths.bgmMusicWork, pathParameters: {'sid': '${w.id}'})),
              onLink: _openUrl,
              onFix: _session.manage && bgmMusicEditsRelease(info, entry) ? () => unawaited(_fix()) : null,
            ),
          ),
          if (entry.release.editions.isNotEmpty) ...[
            SliverToBoxAdapter(child: WorkSectionTitle(tr.release.editions)),
            SliverToBoxAdapter(child: BgmMusicReleaseEditions(release: entry.release)),
          ],
          if (versions.isNotEmpty) ...[
            SliverToBoxAdapter(child: WorkSectionTitle(tr.release.versions)),
            SliverToBoxAdapter(
              child: BgmMusicReleaseStrip(
                key: const ValueKey('bgmmusic-release-versions'),
                releases: versions,
                // The editions are what tell two releases of one name apart: first, and on two lines, so that large
                // text cuts the date rather than them (music.js puts the date first and lets the line wrap whole).
                subtitleOf: (e) => [
                  if (bgmMusicEditionsText(context, e.release) case final editions when editions.isNotEmpty) editions,
                  if (e.release.date.isNotEmpty) e.release.date,
                ].join(separator),
                subtitleLines: 2,
                dataSaver: _session.dataSaver,
                onOpen: (e) => _openRelease(e.id),
              ),
            ),
          ],
          if (within.isNotEmpty) ...[
            SliverToBoxAdapter(child: WorkSectionTitle(tr.release.appearsOn)),
            SliverToBoxAdapter(
              child: BgmMusicReleaseStrip(
                key: const ValueKey('bgmmusic-release-within'),
                releases: within,
                subtitleOf: (e) => [
                  if (bgmMusicKindLabel(context, e.release.kind) case final kind when kind.isNotEmpty) kind,
                  if (bgmMusicYear(e.release.date) case final year when year.isNotEmpty) year,
                ].join(separator),
                dataSaver: _session.dataSaver,
                onOpen: (e) => _openRelease(e.id),
              ),
            ),
          ],
          ..._detailSlivers(context),
          SliverToBoxAdapter(
            child: WorkSectionTitle(
              tr.threads.title(n: entry.threads.length),
              key: const ValueKey('bgmmusic-release-threads-title'),
            ),
          ),
          if (entry.threads.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(tr.threads.empty),
              ),
            ),
          BgmMusicThreadsSliver(
            index: index,
            threads: entry.threads,
            release: entry,
            onOpen: (t) {
              // A field that kept the focus would bring the keyboard back with the member.
              FocusManager.instance.primaryFocus?.unfocus();
              unawaited(context.pushNamed<void>(ScreenPaths.threadV1, queryParameters: {'tid': '${t.tid}'}));
            },
            onEdit: (t) => _session.manage && bgmMusicEditsForum(info, t.fid) ? () => unawaited(_assign(t)) : null,
          ),
          SliverToBoxAdapter(child: SizedBox(height: 16 + MediaQuery.paddingOf(context).bottom)),
        ],
      ),
    );
  }

  /// The store links ([detail] null: every one a search).
  List<Widget> _stores(BuildContext context, BgmMusicReleaseDetail? detail) => [
    SliverToBoxAdapter(child: WorkSectionTitle(context.t.bgmMusic.release.stores)),
    SliverToBoxAdapter(
      child: BgmMusicReleaseStores(
        key: const ValueKey('bgmmusic-release-stores'),
        links: widget.index.storeLinks(widget.entry, detail),
        onOpen: (link) => _openUrl(link.url),
      ),
    ),
  ];

  /// What the details add to the page.
  ///
  /// While they are asked for the first time, a text only: the store links could be shown at once as searches (they
  /// need no details), but the credits and tracks arriving above would push them down and turn some into direct
  /// links, under a finger about to tap one. So the searches show only once it is known that no details come (a
  /// failure, or the plugin has none); the plugin's page shows no link at all then.
  List<Widget> _detailSlivers(BuildContext context) {
    final tr = context.t.bgmMusic;
    final theme = Theme.of(context);
    if (!_details.known) {
      if (_details.dropped) {
        return const [];
      }
      if (!_details.failed) {
        return [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
              child: Text(
                tr.release.loading,
                key: const ValueKey('bgmmusic-release-loading'),
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        ];
      }
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
            child: Row(
              key: const ValueKey('bgmmusic-release-failed'),
              children: [
                Expanded(child: Text(tr.release.detailsFailed, style: theme.textTheme.bodyMedium)),
                TextButton(
                  key: const ValueKey('bgmmusic-release-retry'),
                  // Kept as it is while the retry is out: a press then does nothing.
                  onPressed: () {
                    unawaited(_details.load());
                    setState(() {});
                  },
                  child: Text(context.t.general.retry),
                ),
              ],
            ),
          ),
        ),
        ..._stores(context, null),
      ];
    }
    final detail = _details.detail;
    if (detail == null) {
      return _stores(context, null);
    }
    final lines = widget.index.infoLines(detail);
    final tracks = widget.index.trackList(widget.entry, detail);
    final offers = bgmMusicOffers(detail);
    final summary = detail.summary.trim();

    final credits = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: BgmMusicReleaseInfoLines(lines: lines, onArtist: _openArtist),
    );
    final tracksTitle = WorkSectionTitle(
      tr.release.tracks(n: tracks.rows.length),
      key: const ValueKey('bgmmusic-release-tracks-title'),
    );
    final ototoyNote = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Text(
        tr.release.tracksFromOtotoy,
        key: const ValueKey('bgmmusic-release-tracks-ototoy'),
        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
    );
    Widget track(int i) {
      final row = tracks.rows[i];
      final tile = BgmMusicReleaseTrackRow(
        key: ValueKey('bgmmusic-release-track-$i'),
        row: row,
        onOpen: switch (row.single) {
          final single? => () => _openRelease(single.id),
          null => null,
        },
      );
      return row.discHeader == 0
          ? tile
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BgmMusicReleaseDiscTitle(disc: row.discHeader),
                tile,
              ],
            );
    }

    // The tracks' heading, the note of a borrowed list, then the tracks.
    final lead = [tracksTitle, if (tracks.fromOtotoy) ototoyNote];
    // Built as they scroll into view: a box of soundtracks has hundreds.
    final trackList = SliverList.builder(
      itemCount: lead.length + tracks.rows.length,
      itemBuilder: (context, i) => i < lead.length ? lead[i] : track(i - lead.length),
    );
    // A wide window: the credits and the tracks side by side, as on the plugin's page, rather than track rows as
    // wide as the window. The tracks stay a lazy list there too.
    final twoColumns = MediaQuery.sizeOf(context).width >= 840 && lines.isNotEmpty && tracks.rows.isNotEmpty;
    return [
      if (twoColumns)
        SliverCrossAxisGroup(
          slivers: [
            SliverCrossAxisExpanded(
              flex: 1,
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [WorkSectionTitle(tr.release.credits), credits],
                ),
              ),
            ),
            SliverCrossAxisExpanded(flex: 1, sliver: trackList),
          ],
        )
      else ...[
        if (lines.isNotEmpty) ...[
          SliverToBoxAdapter(child: WorkSectionTitle(tr.release.credits)),
          SliverToBoxAdapter(child: credits),
        ],
        if (tracks.rows.isNotEmpty) trackList,
      ],
      ..._stores(context, detail),
      if (offers.isNotEmpty)
        SliverToBoxAdapter(
          child: BgmMusicReleaseOffers(key: const ValueKey('bgmmusic-release-offers'), offers: offers),
        ),
      if (summary.isNotEmpty) ...[
        SliverToBoxAdapter(child: WorkSectionTitle(tr.release.summary)),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            // The summary is Bangumi's text in Chinese: in the member's script.
            child: BgmMusicFoldedText(
              context.displayText(summary),
              key: const ValueKey('bgmmusic-release-summary'),
            ),
          ),
        ),
      ],
    ];
  }
}
