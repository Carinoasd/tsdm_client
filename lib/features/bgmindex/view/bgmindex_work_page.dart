import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_wall_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_cover.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_labels.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_sections.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_summary.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

/// One work of a poster wall: a Bangumi subject [sid] with its names, summary, seasons, music and the threads filed
/// under it (the plugin's dialog, app.js `open`). Subject 0 is the card of the threads matched to no subject yet.
///
/// Shown from the wall that opened it ([initialData], a [BgmIndexWorkData] or a [BgmIndexWall]); opened from a link,
/// it loads the wall of forum [fid] first. Another season is shown in place, as the plugin's dialog does. A tag tapped
/// goes back to the wall with the tag added to its filters.
class BgmIndexWorkPage extends StatefulWidget {
  /// Constructor.
  const BgmIndexWorkPage({
    required this.sid,
    this.fid,
    this.initialData,
    this.repository,
    this.dataSaver,
    super.key,
  });

  /// The Bangumi subject.
  final int sid;

  /// The forum of the wall it was opened from; null when unknown.
  final int? fid;

  /// What the wall already loaded (passed as the route's extra), so the page need not ask again.
  final Object? initialData;

  /// Injected for tests; the account's network client otherwise.
  final BgmIndexRepository? repository;

  /// Injected for tests; the setting otherwise.
  final DataSaverMode? dataSaver;

  @override
  State<BgmIndexWorkPage> createState() => _BgmIndexWorkPageState();
}

class _BgmIndexWorkPageState extends State<BgmIndexWorkPage> {
  late final BgmIndexRepository _repository =
      widget.repository ?? BgmIndexRepository.network(getIt.get<NetClientProvider>(), currentUid: currentLoginUid);
  late final DataSaverMode _dataSaver = widget.dataSaver ?? bgmIndexDataSaver();
  final _scroll = ScrollController();

  late int _sid = widget.sid;
  BgmIndexWallIndex? _index;
  int _type = 0;
  VoidCallback? _onEdited;

  /// Whether the page came from a wall, which a tag goes back to.
  bool _fromWall = false;

  bool _loading = false;
  BgmIndexAccess? _unavailable;

  @override
  void initState() {
    super.initState();
    switch (widget.initialData) {
      case final BgmIndexWorkData data:
        _index = data.index;
        _type = data.type;
        _onEdited = data.onEdited;
        _fromWall = true;
      case final BgmIndexWall wall:
        _index = BgmIndexWallIndex(wall);
        _fromWall = true;
      case _:
        unawaited(_load());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Load the wall the work belongs to: opened from a link, or again after an edit.
  Future<void> _load() async {
    final fid = widget.fid;
    if (fid == null || _loading) {
      return;
    }
    _loading = true;
    if (mounted) setState(() {});
    final typeId = _index?.wall.typeId ?? 0;
    try {
      final result = await _repository.wall(fid, typeId: typeId > 0 ? typeId : null);
      if (!mounted) return;
      switch (result) {
        case BgmIndexWallLoaded(:final wall):
          _index = BgmIndexWallIndex(wall);
          _unavailable = null;
        case BgmIndexWallUnavailable(:final access):
          if (_index == null || access is! BgmIndexUnanswered) {
            _index = null;
            _unavailable = access;
          }
      }
    } on IdentityChangedException {
      // The answer belongs to the account before: nothing is shown of it.
    } finally {
      _loading = false;
      if (mounted) setState(() {});
    }
  }

  bool get _manage => BgmIndexWallMemory.manage && (_index?.wall.info.canEdit ?? false);

  /// The forum of an edit page, as the wall opens them ([fid] of a thread, else the wall's when the member edits it).
  Map<String, String> _editQuery([int? fid]) {
    final edits = _index?.wall.info.edit?.fids ?? const [];
    final f = fid ?? (widget.fid != null && edits.contains(widget.fid) ? widget.fid : null);
    return {'fid': ?f?.toString()};
  }

  /// Open an edit page, then load the wall again, here and on the wall under this page.
  Future<void> _edit(Future<void> Function() push) async {
    _onEdited?.call();
    await push();
    if (mounted) await _load();
  }

  void _pickTag(String tag) {
    if (_fromWall && context.canPop()) {
      context.pop(BgmIndexTagPick(tag));
      return;
    }
    // Opened from a link: the wall of the forum takes its place, filtered by the tag.
    if (widget.fid case final fid?) {
      context.pushReplacementNamed(
        ScreenPaths.bgmIndexWall,
        pathParameters: {'fid': '$fid'},
        extra: BgmIndexTagPick(tag),
      );
    }
  }

  void _showSeason(int sid) {
    setState(() => _sid = sid);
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
              onPressed: () async => _edit(
                () => context.pushNamed(
                  ScreenPaths.bgmIndexWorkEdit,
                  pathParameters: {'sid': '${subject.id}'},
                  queryParameters: _editQuery(),
                ),
              ),
            ),
        ],
      ),
      body: _body(context, labels, index, subject),
    );
  }

  Widget _body(BuildContext context, WallLabels labels, BgmIndexWallIndex? index, BgmIndexSubject? subject) {
    final tr = context.t.bgmIndex;
    if (index == null) {
      // A link without its forum: there is no wall to find the work in.
      if (widget.fid == null) {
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
        onEdit: (t) => _manage && (wall.info.edit?.fids.contains(t.fid) ?? false)
            ? () async => _edit(
                () => context.pushNamed(
                  ScreenPaths.bgmIndexAssign,
                  pathParameters: {'tid': '${t.tid}'},
                  queryParameters: _editQuery(t.fid),
                ),
              )
            : null,
      ),
      SizedBox(height: 16 + MediaQuery.paddingOf(context).bottom),
    ];
    return RefreshIndicator(
      onRefresh: widget.fid == null ? () async {} : _load,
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
                onTap: m.id == s.id ? () {} : () => _showSeason(m.id),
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
