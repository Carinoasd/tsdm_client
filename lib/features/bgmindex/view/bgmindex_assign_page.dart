import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_wall_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_item_tile.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_preview.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_scope.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_shared.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// Assigning thread [tid] to works, the web page's assignment dialog (`mod.js` `D`) made for touch: the first floor
/// of the thread to judge by, the works it is linked to now, the names the plugin parsed from its title (a tap
/// searches one), the works chosen with the season row the first one will sit in on the poster wall, and the works
/// offered: the plugin's candidates, a search of Bangumi (a title, an id or a link; 10 to 100 results), or the series
/// of a work and the works related to it.
///
/// Several works can be chosen: a thread may cover several seasons. Saving links the thread to them (with an undo);
/// when other threads not matched yet parse to the same name, the page offers to link them the same way (with an undo
/// of its own). The menu excludes the thread (an assignment to no work, as the web page does) or has the plugin match
/// it again. Each write is sent once: a write without an answer is not sent again, the thread is read again instead.
///
/// The page closes with `true` after something was written, so the page that opened it reads its list again; an undo
/// pressed after it closed ticks [BgmIndexAssignPage.undoneAfterClose].
class BgmIndexAssignPage extends StatefulWidget {
  /// Constructor.
  const BgmIndexAssignPage({required this.tid, this.fid, this.repository, this.dataSaver, super.key});

  /// The thread.
  final int tid;

  /// The forum of the thread; null when unknown. The plugin finds the forum of a thread by itself: kept for the
  /// route.
  final int? fid;

  /// Injected for tests; the account's network client otherwise.
  final BgmIndexRepository? repository;

  /// When the picture of the first floor is held back; the app's setting when null (tests set it).
  final DataSaverMode? dataSaver;

  /// Ticks when an undo of a write of this page was sent after the page closed, whatever it came to: a page showing
  /// the index may read it again.
  static final ValueNotifier<int> undoneAfterClose = ValueNotifier(0);

  @override
  State<BgmIndexAssignPage> createState() => _BgmIndexAssignPageState();
}

/// The writes of the menu.
enum _MenuAction { rematch, exclude }

class _BgmIndexAssignPageState extends State<BgmIndexAssignPage> {
  late final AssignScope _scope = AssignScope(
    repository:
        widget.repository ?? BgmIndexRepository.network(getIt.get<NetClientProvider>(), currentUid: currentLoginUid),
    tid: widget.tid,
  );
  final TextEditingController _query = TextEditingController();

  BgmIndexRepository get _repository => _scope.repository;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _query.dispose();
    _scope.dispose();
    super.dispose();
  }

  Future<void> _load() => _scope.load(
    onQuery: (name) {
      if (_query.text.trim().isEmpty) _query.text = name;
    },
  );

  void _retryLoad() => unawaited(_load());

  /// The undo of a write ran: the thread is read again while the page is open; once it closed, the pages showing the
  /// index are told.
  void _undone() {
    if (mounted) {
      unawaited(_load());
    } else {
      BgmIndexAssignPage.undoneAfterClose.value++;
    }
  }

  /// A write failed with [e]: tell why; when it may have been carried out all the same, read the thread again (never
  /// send it again) and let the page close with a result.
  void _writeFailed(Translations t, BgmIndexException e) {
    bgmIndexTell(bgmIndexFailureText(t, e, write: true));
    if (bgmIndexOutcomeUnknown(e)) {
      _scope.changed = true;
      if (mounted) unawaited(_load());
    }
  }

  void _close() {
    if (mounted) Navigator.of(context).pop(true);
  }

  Future<void> _save() async {
    final scope = _scope;
    if (scope.writing || scope.chosen.isEmpty) return;
    final t = context.t;
    final tr = t.bgmIndex.assign;
    final sids = scope.chosenIds;
    scope.markWriting(value: true);
    try {
      final BgmIndexWriteResult result;
      try {
        result = await _repository.assign([widget.tid], sids);
      } on IdentityChangedException {
        return;
      } on BgmIndexException catch (e) {
        _writeFailed(t, e);
        return;
      }
      scope.changed = true;
      final message = result.partial
          ? t.general.withNote(
              text: tr.assigned(n: result.count),
              note: tr.partial,
            )
          : tr.assigned(n: result.count);
      // The web page offers the other threads before it closes; its toast with the undo shows meanwhile. A snack bar
      // would be under the dialog here, so the dialog tells the save itself, and the toast comes after it.
      final same = result.same;
      List<int>? sameTids;
      if (same.isNotEmpty && mounted) {
        // The dialog waits for the member: nothing is on its way meanwhile.
        scope.markWriting(value: false);
        sameTids = await _askSame(message, same);
        scope.markWriting(value: true);
      }
      bgmIndexTellWrite(
        t: t,
        message: message,
        batch: result.batch,
        repository: _repository,
        onUndone: _undone,
      );
      if (sameTids != null && sameTids.isNotEmpty) {
        await _assignSame(t, sameTids, result.sids.isEmpty ? sids : result.sids);
      }
      _close();
    } finally {
      scope.markWriting(value: false);
    }
  }

  /// Ask whether threads [same] get the works too; the threads ticked (all at first), null when skipped.
  Future<List<int>?> _askSame(String saved, List<BgmIndexSameThread> same) async {
    final tr = context.t.bgmIndex.assign;
    final ticked = {for (final s in same) s.tid};
    return showDialog<List<int>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          key: const ValueKey('bgm-assign-same'),
          title: Text(tr.sameTitle(n: same.length)),
          content: SizedBox(
            width: 480,
            child: ListView(
              shrinkWrap: true,
              children: [
                Text(saved),
                const SizedBox(height: 4),
                Text(tr.sameBody),
                for (final s in same)
                  CheckboxListTile(
                    key: ValueKey('bgm-assign-same-${s.tid}'),
                    value: ticked.contains(s.tid),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.subject.isEmpty ? '#${s.tid}' : context.displayText(s.subject)),
                    onChanged: (on) => setState(() => on ?? false ? ticked.add(s.tid) : ticked.remove(s.tid)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('bgm-assign-same-skip'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr.sameSkip),
            ),
            FilledButton(
              key: const ValueKey('bgm-assign-same-apply'),
              onPressed: () => Navigator.of(context).pop([
                for (final s in same)
                  if (ticked.contains(s.tid)) s.tid,
              ]),
              child: Text(tr.sameApply),
            ),
          ],
        ),
      ),
    );
  }

  /// Link threads [tids] to [sids] as well, with an undo of its own told after the first one's.
  Future<void> _assignSame(Translations t, List<int> tids, List<int> sids) async {
    final tr = t.bgmIndex.assign;
    try {
      final result = await _repository.assign(tids, sids);
      final message = result.partial
          ? t.general.withNote(
              text: tr.assigned(n: result.count),
              note: tr.partial,
            )
          : tr.assigned(n: result.count);
      bgmIndexTellWrite(
        t: t,
        message: message,
        batch: result.batch,
        repository: _repository,
        onUndone: _undone,
        queue: true,
      );
    } on IdentityChangedException {
      return;
    } on BgmIndexException catch (e) {
      // The page closes anyway; the page under it reads its list again and shows what happened.
      bgmIndexTell(bgmIndexFailureText(t, e, write: true), queue: true);
    }
  }

  /// Exclude the thread: an assignment to no work, as the web page's 「排除此帖」 sends it.
  Future<void> _exclude() async {
    final scope = _scope;
    if (scope.writing) return;
    final t = context.t;
    scope.markWriting(value: true);
    try {
      final result = await _repository.assign([widget.tid], const []);
      scope.changed = true;
      bgmIndexTellWrite(
        t: t,
        message: t.bgmIndex.assign.excluded(n: result.count),
        batch: result.batch,
        repository: _repository,
        onUndone: _undone,
      );
      _close();
    } on IdentityChangedException {
      return;
    } on BgmIndexException catch (e) {
      _writeFailed(t, e);
    } finally {
      scope.markWriting(value: false);
    }
  }

  /// Have the plugin match the thread again; its new works show once the thread is read again.
  Future<void> _rematch() async {
    final scope = _scope;
    if (scope.writing) return;
    final t = context.t;
    final tr = t.bgmIndex.assign;
    scope.markWriting(value: true);
    try {
      final result = await _repository.rematch(widget.tid);
      scope.changed = true;
      final text = result.sids.isEmpty
          ? tr.rematchedNone
          : tr.rematched(n: result.sids.length, score: (result.score ?? 0).toStringAsFixed(2));
      bgmIndexTellWrite(
        t: t,
        message: result.limited ? t.general.withNote(text: text, note: t.bgmIndex.errors.limited) : text,
        batch: result.batch,
        repository: _repository,
        onUndone: _undone,
      );
      if (mounted) unawaited(_load());
    } on IdentityChangedException {
      return;
    } on BgmIndexException catch (e) {
      _writeFailed(t, e);
    } finally {
      scope.markWriting(value: false);
    }
  }

  void _search() => unawaited(_scope.search(_query.text));

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final tr = t.bgmIndex.assign;
    return ListenableBuilder(
      listenable: _scope,
      builder: (context, _) => PopScope<Object?>(
        // While a write is on its way the page stays: its outcome decides whether the page under it must read its
        // list again, and a page closed with null before the answer would leave that list stale. The spinner of the
        // save bar shows meanwhile; once the write ends, Back closes with its result.
        canPop: !_scope.changed && !_scope.writing,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_scope.writing) _close();
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(tr.title),
            actions: [
              IconButton(
                key: const ValueKey('bgm-assign-open-thread'),
                tooltip: tr.openThread,
                icon: const Icon(Icons.article_outlined),
                onPressed: () async =>
                    context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': '${widget.tid}'}),
              ),
              PopupMenuButton<_MenuAction>(
                key: const ValueKey('bgm-assign-menu'),
                tooltip: tr.more,
                onSelected: (action) => unawaited(switch (action) {
                  _MenuAction.rematch => _rematch(),
                  _MenuAction.exclude => _exclude(),
                }),
                itemBuilder: (context) => [
                  PopupMenuItem(
                    key: const ValueKey('bgm-assign-rematch'),
                    value: _MenuAction.rematch,
                    child: ListTile(
                      leading: const Icon(Icons.auto_fix_high_outlined),
                      title: Text(t.bgmIndex.actions.rematch),
                    ),
                  ),
                  PopupMenuItem(
                    key: const ValueKey('bgm-assign-exclude'),
                    value: _MenuAction.exclude,
                    child: ListTile(leading: const Icon(Icons.block_outlined), title: Text(tr.excludeThread)),
                  ),
                ],
              ),
            ],
          ),
          body: _body(context),
          bottomNavigationBar: _scope.thread == null ? null : _saveBar(context),
        ),
      ),
    );
  }

  Widget _saveBar(BuildContext context) {
    final tr = context.t.bgmIndex.assign;
    final scope = _scope;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Row(
          children: [
            if (scope.writing) const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            const Spacer(),
            // Stays enabled while saving (a press is ignored then): a disabled button would drop the focus.
            FilledButton.icon(
              key: const ValueKey('bgm-assign-save'),
              onPressed: scope.chosen.isEmpty ? null : () => unawaited(_save()),
              icon: const Icon(Icons.check),
              label: Text(scope.writing ? tr.saving : tr.save(n: scope.chosen.length)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final scope = _scope;
    final thread = scope.thread;
    if (thread == null) {
      if (scope.loadError case final error?) return bgmIndexFailureView(context, error, _retryLoad);
      return const Center(child: CircularProgressIndicator());
    }
    final t = context.t;
    final tr = t.bgmIndex.assign;
    final theme = Theme.of(context);
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6),
      child: Text(text, style: theme.textTheme.titleSmall),
    );
    final first = scope.chosen.firstOrNull;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: ListView(
          key: const ValueKey('bgm-assign-list'),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          children: [
            // Reading the thread again failed (after a write without an answer, most likely the same network
            // trouble): what shows is the thread as it was, so say so and offer to read it again.
            if (scope.loadError case final error?)
              assignReloadFailed(
                context,
                error,
                tr.reloadFailed,
                () => scope.loading ? null : _retryLoad(),
                busy: scope.loading,
              ),
            if (thread.limited) _note(context, t.bgmIndex.errors.limited, key: 'bgm-assign-limited'),
            AssignThreadCard(preview: thread.preview, dataSaver: widget.dataSaver ?? bgmIndexDataSaver()),
            label(tr.current),
            if (thread.links.isEmpty)
              Text(tr.currentNone)
            else
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final l in thread.links)
                    Chip(
                      key: ValueKey('bgm-assign-link-${l.sid}'),
                      label: Text(bgmIndexItemTitle(context, l)),
                    ),
                ],
              ),
            if (thread.names.isNotEmpty) ...[
              label(tr.parsed),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final (i, name) in thread.names.indexed)
                    ActionChip(
                      key: ValueKey('bgm-assign-name-$i'),
                      avatar: const Icon(Icons.search, size: 18),
                      label: Text(context.displayText(name)),
                      onPressed: () {
                        _query.text = name;
                        _search();
                      },
                    ),
                ],
              ),
            ],
            label(tr.chosen(n: scope.chosen.length)),
            if (scope.chosen.isEmpty)
              Text(tr.noneChosen, key: const ValueKey('bgm-assign-none-chosen'))
            else
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final c in scope.chosen)
                    InputChip(
                      key: ValueKey('bgm-assign-chosen-${c.sid}'),
                      label: Text(
                        [
                          bgmIndexItemTitle(context, c),
                          if (c.date.isNotEmpty) '(${bgmIndexYear(c.date)})',
                        ].join(' '),
                      ),
                      deleteButtonTooltipMessage: tr.remove(name: bgmIndexItemTitle(context, c)),
                      onDeleted: () => scope.toggle(c),
                    ),
                ],
              ),
            if (first != null) AssignSeasonRow(seasons: scope.series[first.sid] ?? const [], isChosen: scope.isChosen),
            const SizedBox(height: 16),
            _sources(context),
            if (scope.source == AssignSource.search) _searchBar(context),
            ..._offered(context),
          ],
        ),
      ),
    );
  }

  Widget _note(BuildContext context, String text, {required String key}) {
    final theme = Theme.of(context);
    return Card(
      key: ValueKey(key),
      color: theme.colorScheme.tertiaryContainer,
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(Icons.hourglass_top_outlined, color: theme.colorScheme.onTertiaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(text, style: TextStyle(color: theme.colorScheme.onTertiaryContainer)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sources(BuildContext context) {
    final tr = context.t.bgmIndex.assign.sources;
    final scope = _scope;
    return SegmentedButton<AssignSource>(
      key: const ValueKey('bgm-assign-sources'),
      showSelectedIcon: false,
      segments: [
        ButtonSegment(value: AssignSource.candidates, label: Text(tr.candidates)),
        ButtonSegment(value: AssignSource.search, label: Text(tr.search)),
        ButtonSegment(value: AssignSource.related, label: Text(tr.related)),
      ],
      selected: {scope.source},
      onSelectionChanged: (value) {
        switch (value.single) {
          case AssignSource.candidates:
            scope.showCandidates();
          case AssignSource.search:
            _search();
          case AssignSource.related:
            unawaited(scope.showRelated());
        }
      },
    );
  }

  Widget _searchBar(BuildContext context) {
    final tr = context.t.bgmIndex.assign;
    final scope = _scope;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('bgm-assign-query'),
              controller: _query,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(hintText: tr.searchHint, isDense: true, border: const OutlineInputBorder()),
              onSubmitted: (_) => _search(),
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            label: tr.limit,
            child: DropdownButton<int>(
              key: const ValueKey('bgm-assign-limit'),
              value: scope.limit,
              underline: const SizedBox.shrink(),
              items: [
                for (final n in assignLimits)
                  DropdownMenuItem(
                    value: n,
                    child: Text(tr.limitValue(n: n)),
                  ),
              ],
              onChanged: (n) {
                if (n == null || n == scope.limit) return;
                scope.limit = n;
                _search();
              },
            ),
          ),
          IconButton(
            key: const ValueKey('bgm-assign-search'),
            tooltip: tr.search,
            icon: const Icon(Icons.search),
            onPressed: _search,
          ),
        ],
      ),
    );
  }

  List<Widget> _offered(BuildContext context) {
    final t = context.t;
    final tr = t.bgmIndex.assign;
    final scope = _scope;
    final theme = Theme.of(context);
    Widget line(String text, String key) => Padding(
      key: ValueKey(key),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    );
    final head = <Widget>[
      if (scope.source == AssignSource.related)
        if (scope.relatedOf case final of?)
          line(tr.relatedOf(name: bgmIndexItemTitle(context, of)), 'bgm-assign-related-of')
        else
          line(tr.pickFirst, 'bgm-assign-pick-first'),
      if (scope.itemsLimited) _note(context, t.bgmIndex.errors.limited, key: 'bgm-assign-items-limited'),
    ];
    if (scope.itemsLoading) {
      return [
        ...head,
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (scope.itemsError case final error?) {
      return [
        ...head,
        line(error is BgmIndexException ? bgmIndexFailureText(t, error) : t.bgmIndex.errors.failed, 'bgm-assign-error'),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            key: const ValueKey('bgm-assign-retry'),
            onPressed: () => unawaited(switch (scope.source) {
              AssignSource.related when scope.relatedOf != null => scope.related(scope.relatedOf!),
              _ => scope.search(_query.text),
            }),
            child: Text(t.general.retry),
          ),
        ),
      ];
    }
    if (scope.items.isEmpty) {
      final empty = switch (scope.source) {
        AssignSource.search when scope.searched.isEmpty => tr.searchEmpty,
        AssignSource.related when scope.relatedOf == null => null,
        _ => tr.noResults,
      };
      return [...head, if (empty != null) line(empty, 'bgm-assign-empty')];
    }
    return [
      ...head,
      const SizedBox(height: 8),
      for (final item in scope.items)
        AssignItemTile(
          item: item,
          chosen: scope.isChosen(item.sid),
          onToggle: () => scope.toggle(item),
          onRelated: () => unawaited(scope.related(item)),
        ),
    ];
  }
}
