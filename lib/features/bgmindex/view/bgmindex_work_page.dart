import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/widgets/account_reload_scope.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_cover.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_labels.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_sections.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_summary.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

/// One work of a poster wall: a Bangumi subject [sid] with its names, summary, seasons, music and the threads filed
/// under it (the plugin's dialog, app.js `open`). Subject 0 is the card of the threads matched to no subject yet.
///
/// Shown from the wall that opened it ([initialData], a [BgmIndexWorkData] or a [BgmIndexWall]); opened from a link,
/// it loads the wall of forum [fid] first. Another season is shown in place, as the plugin's dialog does. A tag tapped
/// goes back to the wall with the tag added to its filters. The wall is read again once the page shows after the
/// index changed through the app ([BgmIndexRepository.changes]), and given to the wall that opened the page
/// ([BgmIndexWorkData.onRead]), which then need not read it again.
///
/// Starts over for another account (a login, a switch): what the wall of the account before showed (its unsorted
/// threads, its edit buttons) is dropped and the wall is read for the new one.
class BgmIndexWorkPage extends StatefulWidget {
  /// Constructor.
  const BgmIndexWorkPage({
    required this.sid,
    this.fid,
    this.initialData,
    this.repository,
    this.dataSaver,
    this.currentUid,
    super.key,
  });

  /// The Bangumi subject.
  final int sid;

  /// The forum of the wall it was opened from; null when unknown.
  final int? fid;

  /// What the wall already loaded (passed as the route's extra), so the page need not ask again.
  final Object? initialData;

  /// Injected for tests: makes the repository of the account logged in, called again when the page starts over for
  /// another account. The account's network client otherwise.
  final BgmIndexRepository Function()? repository;

  /// Injected for tests; the setting otherwise.
  final DataSaverMode? dataSaver;

  /// Injected for tests: the account whose manage mode is brought back ([BgmIndexWallMemory.restore]); the account
  /// logged in otherwise.
  final int Function()? currentUid;

  @override
  State<BgmIndexWorkPage> createState() => _BgmIndexWorkPageState();
}

class _BgmIndexWorkPageState extends State<BgmIndexWorkPage> {
  /// The season shown, kept when the page starts over.
  late int _sid = widget.sid;

  /// The times the page started over because its repository found another account logged in.
  int _starts = 0;

  /// Whether [BgmIndexWorkPage.initialData]'s wall was used: only the first start uses it, it belongs to the account
  /// that opened the page.
  bool _wallTaken = false;

  BgmIndexWallIndex? _takeWall() {
    if (_wallTaken) return null;
    _wallTaken = true;
    return switch (widget.initialData) {
      BgmIndexWorkData(:final index) => index,
      final BgmIndexWall wall => BgmIndexWallIndex(wall),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) => AccountReloadScope(
    child: _BgmIndexWork(
      key: ValueKey(_starts),
      page: widget,
      sid: () => _sid,
      onSid: (sid) => _sid = sid,
      takeWall: _takeWall,
      onAccountChanged: () {
        if (mounted) setState(() => _starts++);
      },
    ),
  );
}

/// The work page of [page] for the account logged in when it was made.
class _BgmIndexWork extends StatefulWidget {
  const _BgmIndexWork({
    required this.page,
    required this.sid,
    required this.onSid,
    required this.takeWall,
    required this.onAccountChanged,
    super.key,
  });

  final BgmIndexWorkPage page;

  /// The season to show first: read when the page is made, the widget itself being kept by [AccountReloadScope]
  /// across the account changes it starts the page over for.
  final int Function() sid;

  /// Told the season shown, so that a page started over shows it again.
  final ValueChanged<int> onSid;

  /// The wall the page was opened with, null when there is none or it was used by a start before.
  final BgmIndexWallIndex? Function() takeWall;

  /// Told when the repository found another account logged in.
  final VoidCallback onAccountChanged;

  @override
  State<_BgmIndexWork> createState() => _BgmIndexWorkState();
}

class _BgmIndexWorkState extends State<_BgmIndexWork> {
  BgmIndexWorkPage get page => widget.page;

  late final BgmIndexRepository _repository = bgmIndexRepositoryOf(page.repository);
  late final DataSaverMode _dataSaver = page.dataSaver ?? bgmIndexDataSaver();
  final _scroll = ScrollController();

  late int _sid = widget.sid();
  BgmIndexWallIndex? _index;
  int _type = 0;

  /// Whether the page came from a wall, which a tag goes back to.
  bool _fromWall = false;

  bool _loading = false;

  /// A load was asked for while one was out (after an edit, while a pull to refresh was still loading): it runs once
  /// that one ends, so that what was edited shows.
  bool _again = false;

  BgmIndexAccess? _unavailable;

  /// [BgmIndexRepository.changes] when the wall shown (or being asked for) was asked for.
  int? _askedAt;

  /// Whether the route of the page is the one on top.
  bool _onTop = true;

  /// The work shown before it was moved as a whole to the work shown now, until another season is picked: when the
  /// move is undone (its snack bar's undo), the work shown now may leave the index (it had no threads of its own) and
  /// the page goes back to this one, whose threads are back, rather than to the wall as for a work gone.
  int? _movedFrom;

  @override
  void initState() {
    super.initState();
    // The manage mode is the account's, as on the wall: after an account change the wall under this page starts over
    // only once it shows again, so this page brings back the new account's choices itself (once per account: the page
    // is made anew for each), or its toggle would be kept for the account before. The account before's are set back
    // at once, before the first frame.
    unawaited(
      BgmIndexWallMemory.restore(page.currentUid?.call() ?? currentLoginUid()).then((changed) {
        if (changed && mounted) setState(() {});
      }),
    );
    final data = page.initialData;
    if (data case BgmIndexWorkData(:final type, :final readAt)) {
      _type = type;
      _askedAt = readAt;
    }
    _fromWall = data is BgmIndexWorkData || data is BgmIndexWall;
    _index = widget.takeWall();
    if (_index == null) {
      unawaited(_load());
    } else {
      _askedAt ??= BgmIndexRepository.changes.value;
    }
    BgmIndexRepository.changes.addListener(_onIndexChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onTop = ModalRoute.isCurrentOf(context) ?? true;
    // Shown again (an edit page closed): read the wall again when the index changed meanwhile.
    _loadIfChanged();
  }

  @override
  void dispose() {
    BgmIndexRepository.changes.removeListener(_onIndexChanged);
    _scroll.dispose();
    super.dispose();
  }

  /// The index changed through the app (an undo pressed after its page closed): read again now when on top, else
  /// once shown again.
  void _onIndexChanged() {
    if (mounted) _loadIfChanged();
  }

  void _loadIfChanged() {
    if (_onTop && _askedAt != null && _askedAt != BgmIndexRepository.changes.value) unawaited(_load());
  }

  /// Load the wall the work belongs to: opened from a link, or again after the index changed.
  Future<void> _load() async {
    final fid = page.fid;
    if (fid == null) {
      return;
    }
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    final asked = _askedAt = BgmIndexRepository.changes.value;
    if (mounted) setState(() {});
    final type = _index?.wall.typeId ?? 0;
    final typeId = type > 0 ? type : null;
    // The work was there: when it is gone after an edit (moved away as a whole), the page goes back to the wall.
    final shown = _sid != 0 && _index?.wall.subjects[_sid] != null;
    // The wall this page was opened from shows this read once back, waiting for it if it is still out, rather than
    // downloading the whole wall again. It takes only its own question's answer: a page started over for another
    // account reads that one's.
    final read = Completer<BgmIndexWallIndex?>();
    final onRead = switch (page.initialData) {
      BgmIndexWorkData(:final onRead) => onRead,
      _ => null,
    };
    onRead?.call(
      BgmIndexWallRead(uid: _repository.ownerUid, fid: fid, typeId: typeId, askedAt: asked, index: read.future),
    );
    try {
      final result = await _repository.wall(fid, typeId: typeId);
      // Indexed even when the page closed meanwhile, if the wall may be waiting for it.
      if (!mounted && onRead == null) return;
      switch (result) {
        case BgmIndexWallLoaded(:final wall):
          final index = await bgmIndexIndexOf(wall);
          read.complete(index);
          if (!mounted) return;
          _index = index;
          _unavailable = null;
          if (shown && !_again && index.wall.subjects[_sid] == null) {
            if (_movedFrom case final from? when index.wall.subjects[from] != null) {
              _movedFrom = null;
              _showSeason(from);
            } else {
              _gone();
            }
          }
        case BgmIndexWallUnavailable(:final access):
          if (!mounted) return;
          if (_index == null || access is! BgmIndexUnanswered) {
            _index = null;
            _unavailable = access;
          }
      }
    } on IdentityChangedException {
      // Another account now: nothing of the one before is shown, the page starts over for the new one.
      if (mounted) widget.onAccountChanged();
    } finally {
      // No wall came (or the account changed): the wall waiting for it reads its own.
      if (!read.isCompleted) read.complete(null);
      _loading = false;
      if (mounted) {
        setState(() {});
        if (_again) {
          _again = false;
          unawaited(_load());
        }
      }
    }
  }

  /// The work shown left the index (moved away as a whole on its edit page): back to the wall, which shows where its
  /// threads went, rather than a failure right after a success. Under another page, the failure view stays.
  void _gone() {
    if (!_onTop) return;
    showSnackBar(context: context, message: context.t.bgmIndex.work.gone);
    if (_fromWall && context.canPop()) {
      context.pop();
    } else if (page.fid case final fid?) {
      context.pushReplacementNamed(ScreenPaths.bgmIndexWall, pathParameters: {'fid': '$fid'});
    }
  }

  bool get _manage => BgmIndexWallMemory.manage && (_index?.wall.info.canEdit ?? false);

  /// The forum of an edit page, as the wall opens them ([fid] of a thread, else the wall's when the member edits it).
  Map<String, String> _editQuery([int? fid]) => bgmIndexEditQuery(_index?.wall.info, threadFid: fid, wallFid: page.fid);

  /// Open an edit page. Nothing is read again when it closes unless the index changed (see [didChangeDependencies]),
  /// here and on the wall under this page.
  Future<void> _edit(
    String path, {
    Map<String, String> pathParameters = const {},
    Map<String, String>? query,
    Object? extra,
  }) => context.pushNamed(path, pathParameters: pathParameters, queryParameters: query ?? _editQuery(), extra: extra);

  void _pickTag(String tag) {
    if (_fromWall && context.canPop()) {
      context.pop(BgmIndexTagPick(tag));
      return;
    }
    // Opened from a link: the wall of the forum takes its place, filtered by the tag.
    if (page.fid case final fid?) {
      context.pushReplacementNamed(
        ScreenPaths.bgmIndexWall,
        pathParameters: {'fid': '$fid'},
        extra: BgmIndexTagPick(tag),
      );
    }
  }

  void _showSeason(int sid) {
    setState(() => _sid = sid);
    widget.onSid(sid);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmIndex;
    final index = _index;
    final labels = wallLabelsOf(context);
    final subject = index?.wall.subjects[_sid];
    final title = switch ((index, subject)) {
      (null, _) => tr.work.title,
      (_, null) when _sid == 0 => tr.wall.unsorted,
      (_, null) => tr.work.title,
      (_, final s?) => labels.titleOf(s),
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: _loading && index != null ? const LinearProgressIndicator(minHeight: 2) : const SizedBox(height: 2),
        ),
        actions: [
          if (index?.wall.info.canEdit ?? false)
            IconButton(
              key: const ValueKey('bgmindex-work-manage'),
              tooltip: tr.wall.manage,
              isSelected: _manage,
              icon: const Icon(Icons.edit_note_outlined),
              selectedIcon: const Icon(Icons.edit_note),
              onPressed: () => setState(() => BgmIndexWallMemory.manage = !BgmIndexWallMemory.manage),
            ),
          if (_manage && subject != null)
            IconButton(
              key: const ValueKey('bgmindex-work-fix-subject'),
              tooltip: tr.wall.fixSubject,
              icon: const Icon(Icons.edit_outlined),
              onPressed: () async {
                final result = await context.pushNamed<Object?>(
                  ScreenPaths.bgmIndexWorkEdit,
                  pathParameters: {'sid': '${subject.id}'},
                  queryParameters: _editQuery(),
                );
                // Moved as a whole (整部搬移): show the work the threads went to, as a tap on a season does, rather than
                // going back to the wall because this one is gone. Runs before the page notices the change (the
                // closed route's result comes before the frame that shows this page again), so the wall is read here
                // with the target shown; a load already out is left to tell what it finds.
                if (!mounted || result is! BgmIndexMoved || _loading) return;
                // On top again already, though not told yet: a work gone found by this load goes back to the wall.
                _onTop = ModalRoute.isCurrentOf(this.context) ?? true;
                final target = result.sid;
                final known = _index?.wall.subjects[target] != null;
                _movedFrom = subject.id;
                _showSeason(target);
                await _load();
                if (!mounted || _index?.wall.subjects[target] != null) return;
                // Not on this wall (another forum's work): back to the wall, as for any work gone. A target the wall
                // held before was checked by the load itself.
                if (!known) _gone();
              },
            ),
          // The unsorted threads each have their edit button here; the editor's unmatched tab is one step away.
          if (_manage && index != null && _sid == 0)
            IconButton(
              key: const ValueKey('bgmindex-work-open-editor'),
              tooltip: tr.work.unmatched,
              icon: const Icon(Icons.fact_check_outlined),
              // Opened from the wall, the editor's link back to the wall goes down to it, past this page.
              onPressed: () async => _edit(
                ScreenPaths.bgmIndexEdit,
                query: {..._editQuery(), 'tab': BgmIndexTab.unmatched.name},
                extra: switch ((page.fid, page.initialData)) {
                  (final fid?, BgmIndexWorkData(:final wallRoute?)) => BgmIndexFromWall(fid, route: wallRoute),
                  _ => null,
                },
              ),
            ),
        ],
      ),
      // The app's page keys: F5 and Ctrl+R read the wall again, as a pull does. Without a forum there is nothing to
      // read: no refresh action at all then (`active` only keeps the page from taking the focus when it is built, the
      // action would still mark a reload that the failure view later takes for a failed one).
      body: KeyboardPageActions(
        onRefresh: page.fid == null ? null : () => unawaited(_load()),
        child: _body(context, labels, index, subject),
      ),
    );
  }

  Widget _body(BuildContext context, WallLabels labels, BgmIndexWallIndex? index, BgmIndexSubject? subject) {
    final tr = context.t.bgmIndex;
    if (index == null) {
      // A link without its forum: there is no wall to find the work in.
      if (page.fid == null) {
        return FailureView(failure: LoadFailure(LoadFailureKind.forumMessage, message: tr.errors.noSubject));
      }
      if (_unavailable case final access?) {
        return FailureView(
          failure: wallFailureOf(context, access),
          onRetry: wallFailureRetries(access) ? () => unawaited(_load()) : null,
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    if (subject == null && _sid != 0) {
      return FailureView(failure: LoadFailure(LoadFailureKind.forumMessage, message: tr.errors.noSubject));
    }
    final wall = index.wall;
    final threads = subject == null ? index.unsorted : index.threadsOf(subject.id);
    final children = <Widget>[
      if (subject == null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Text(tr.wall.unsortedSub, style: Theme.of(context).textTheme.bodyLarge),
        )
      else ...[
        _hero(context, labels, subject),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: WorkSummary(sid: subject.id, repository: _repository),
        ),
        ..._seasons(context, labels, index, subject),
        ..._music(context, index, subject),
      ],
      WorkThreads(
        key: ValueKey('bgmindex-threads-$_sid'),
        threads: threads,
        types: wall.types,
        forums: wall.info.forums,
        initialType: _type,
        onOpen: (t) async => context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': '${t.tid}'}),
        onEdit: (t) => _manage && bgmIndexEditsForum(wall.info, t.fid)
            ? () async =>
                  _edit(ScreenPaths.bgmIndexAssign, pathParameters: {'tid': '${t.tid}'}, query: _editQuery(t.fid))
            : null,
      ),
      SizedBox(height: 16 + MediaQuery.paddingOf(context).bottom),
    ];
    return RefreshIndicator(
      onRefresh: page.fid == null ? () async {} : _load,
      child: ListView(controller: _scroll, children: children),
    );
  }

  Widget _hero(BuildContext context, WallLabels labels, BgmIndexSubject s) {
    final tr = context.t.bgmIndex.work;
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final colorScheme = theme.colorScheme;
    final locale = TranslationProvider.of(context).locale;
    final meta = <String>[
      if (s.platform.isNotEmpty) labels.kindLabel(s.kind),
      if (s.date.isNotEmpty)
        s.dateEnd.isNotEmpty && s.dateEnd != s.date ? tr.dates(start: s.date, end: s.dateEnd) : s.date,
      if (s.episodes > 1) tr.episodes(n: s.episodes),
    ];
    final tags = (_index?.tagsOf(s) ?? bgmIndexTagsOf(s.tags)).all;
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(labels.titleOf(s), style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        for (final name in bgmIndexAltNames(s, locale))
          Text(context.displayText(name), style: textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final m in meta) Text(m, style: textTheme.bodyMedium),
            if (s.score > 0)
              Text(
                [tr.score(score: s.score.toStringAsFixed(1)), if (s.rank > 0) tr.rank(rank: s.rank)].join(' '),
                key: const ValueKey('bgmindex-work-score'),
                style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            TextButton.icon(
              key: const ValueKey('bgmindex-work-bangumi'),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(tr.bangumi),
              onPressed: () async => context.dispatchAsUrl(bgmIndexBangumiUrl(s.id), external: true),
            ),
          ],
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 120,
                child: AspectRatio(
                  aspectRatio: 1 / 1.4,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: WallCover(
                      url: s.image,
                      placeholder: labels.titleOf(s),
                      dataSaver: _dataSaver,
                      blurred: s.nsfw && !BgmIndexWallMemory.showNsfw,
                      tapToLoad: true,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(child: info),
            ],
          ),
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final tag in tags)
                  ActionChip(
                    key: ValueKey('bgmindex-work-tag-$tag'),
                    label: Text(labels.tagLabel(tag)),
                    tooltip: context.t.bgmIndex.wall.filterGenre,
                    onPressed: () => _pickTag(tag),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _seasons(BuildContext context, WallLabels labels, BgmIndexWallIndex index, BgmIndexSubject s) {
    final members = index.seasonsOf(s);
    if (members.length < 2) {
      return const [];
    }
    return [
      WorkSectionTitle(context.t.bgmIndex.work.seasons(n: members.length)),
      WorkStrip(
        key: const ValueKey('bgmindex-seasons'),
        children: [
          for (final m in members)
            if (index.threadsOf(m.id) case final all)
              WorkStripTile(
                key: ValueKey('bgmindex-season-${m.id}'),
                title: labels.titleOf(m),
                subtitle: [bgmIndexYear(m.date), labels.kindLabel(m.kind)].where((e) => e.isNotEmpty).join(' · '),
                cover: m.image,
                dataSaver: _dataSaver,
                blurred: m.nsfw && !BgmIndexWallMemory.showNsfw,
                current: m.id == s.id,
                badge: all.isEmpty
                    ? null
                    : switch (all.where((t) => _type == 0 || t.typeId == _type).length) {
                        0 => all.length,
                        final n => n,
                      },
                // The season shown stays a live button doing nothing: a focused tile that turned disabled when
                // pressed would drop the keyboard focus to the page.
                onTap: m.id == s.id
                    ? () {}
                    : () {
                        // Another work chosen: an undo of the move no longer brings the page back.
                        _movedFrom = null;
                        _showSeason(m.id);
                      },
              ),
        ],
      ),
    ];
  }

  List<Widget> _music(BuildContext context, BgmIndexWallIndex index, BgmIndexSubject s) {
    final items = index.musicOf(s.id);
    if (items.isEmpty) {
      return const [];
    }
    final tr = context.t.bgmIndex.work;
    final musicUrl = index.wall.musicUrl;
    return [
      WorkSectionTitle(
        tr.music(n: items.length),
        trailing: TextButton(
          key: const ValueKey('bgmindex-music-all'),
          onPressed: () async => context.dispatchAsUrl(bgmIndexMusicLink(musicUrl, 'w=${s.id}')),
          child: Text(tr.musicAll),
        ),
      ),
      WorkStrip(
        key: const ValueKey('bgmindex-music'),
        children: [
          for (final m in items)
            WorkStripTile(
              key: ValueKey('bgmindex-music-${m.rsid}'),
              title: context.displayText(m.name),
              subtitle: context.displayText(tr.musicRoles[m.relation] ?? m.relation),
              cover: m.image,
              dataSaver: _dataSaver,
              badge: m.count > 0 ? m.count : null,
              onTap: () async => context.dispatchAsUrl(bgmIndexMusicLink(musicUrl, 'r=${m.rsid}')),
            ),
        ],
      ),
    ];
  }
}
