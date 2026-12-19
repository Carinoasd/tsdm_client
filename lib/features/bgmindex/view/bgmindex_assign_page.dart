import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/widgets/account_reload_scope.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_item_tile.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_preview.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_scope.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_shared.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/themes/app_themes.dart';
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
/// Two more ways to open it, both of the web page's editor list:
///
/// - Several threads at once ([tids], `mod.js` 「指定条目…」 on a selection): no thread is read (no first floor, links or
///   candidates), the search starts with [query] (the first selected row's first parsed name), the title says how many
///   threads (「批量指定 · N 帖」), and saving or excluding sends one `op=assign` with every thread.
/// - From a row of the list ([next], the threads of the rows after it): a Skip action, and after a save or an exclude
///   the next row's thread instead of a return to the list (`mod.js` `D.next`); the page closes after the last one, or
///   after the same-name step, as the web page's dialog does.
///
/// The page closes with `true` after something was written. The pages that show the index read it again when it
/// changed ([BgmIndexRepository.changes]), also after an undo pressed once this page closed.
///
/// Built afresh for another account ([AccountReloadScope]): the thread shown stays, what was chosen goes. A write cut
/// short by the change says so.
class BgmIndexAssignPage extends StatefulWidget {
  /// Constructor.
  const BgmIndexAssignPage({
    required this.tid,
    this.fid,
    this.tids = const [],
    this.query,
    this.next = const [],
    this.repository,
    this.dataSaver,
    super.key,
  });

  /// The page of the route [ScreenPaths.bgmIndexAssign] [state] names, with [repository] injected for tests: the path's
  /// `tid`, and the query parameters `fid`, `tids`, `q` and `next` ([routeQuery]).
  factory BgmIndexAssignPage.fromRoute(GoRouterState state, {BgmIndexRepository Function()? repository}) {
    final query = state.uri.queryParameters;
    return BgmIndexAssignPage(
      tid: int.tryParse(state.pathParameters['tid'] ?? '') ?? 0,
      fid: int.tryParse(query['fid'] ?? ''),
      tids: idsOf(query['tids']),
      query: query['q'],
      next: idsOf(query['next']),
      repository: repository,
    );
  }

  /// The query parameters of [ScreenPaths.bgmIndexAssign] for the forum [fid] of the thread, several threads [tids]
  /// assigned together with the search [query] to start with, or the threads [next] of the list after this one.
  static Map<String, String> routeQuery({
    int? fid,
    List<int> tids = const [],
    String? query,
    List<int> next = const [],
  }) => {
    'fid': ?(fid != null && fid > 0 ? '$fid' : null),
    if (tids.length > 1) 'tids': tids.join(','),
    if (tids.length > 1 && query != null && query.isNotEmpty) 'q': query,
    if (next.isNotEmpty) 'next': next.join(','),
  };

  /// The thread ids of a list `1,2,3` of the route; anything else is left out.
  static List<int> idsOf(String? text) => [
    for (final id in (text ?? '').split(',').map((e) => int.tryParse(e.trim()) ?? 0))
      if (id > 0) id,
  ];

  /// The thread, the first of [tids] when several are assigned together.
  final int tid;

  /// The forum of the thread; null when unknown. The plugin finds the forum of a thread by itself: kept for the
  /// route.
  final int? fid;

  /// The threads assigned together (with [tid] among them); empty, or one, for one thread.
  final List<int> tids;

  /// The search to start with when several threads are assigned together; null for none.
  final String? query;

  /// The threads of the list after [tid], in order, to go on with after a save, an exclude or a skip; empty when the
  /// page was not opened from a row of the list.
  final List<int> next;

  /// Injected for tests (called again for another account); the account's network client otherwise.
  final BgmIndexRepository Function()? repository;

  /// When the picture of the first floor is held back; the app's setting when null (tests set it).
  final DataSaverMode? dataSaver;

  @override
  State<BgmIndexAssignPage> createState() => _BgmIndexAssignPageState();
}

/// The writes of the menu.
enum _MenuAction { rematch, exclude }

/// What the page shows that stays when it is built afresh for another account: the thread shown and the rows still to
/// come, when it went on through the list.
final class _AssignShown {
  _AssignShown({required this.tid, required this.next});

  int tid;
  List<int> next;
}

class _BgmIndexAssignPageState extends State<BgmIndexAssignPage> {
  late final _AssignShown _shown = _AssignShown(tid: widget.tid, next: [...widget.next]);

  // Built afresh for another account: what the old one read or chose is dropped, the thread shown stays.
  @override
  Widget build(BuildContext context) => AccountReloadScope(
    child: _BgmIndexAssignBody(page: widget, shown: _shown),
  );
}

class _BgmIndexAssignBody extends StatefulWidget {
  const _BgmIndexAssignBody({required this.page, required this.shown});

  final BgmIndexAssignPage page;

  final _AssignShown shown;

  @override
  State<_BgmIndexAssignBody> createState() => _BgmIndexAssignBodyState();
}

class _BgmIndexAssignBodyState extends State<_BgmIndexAssignBody> {
  /// The threads assigned together, [BgmIndexAssignPage.tid] first; one for one thread.
  late final List<int> _tids = {widget.page.tid, ...widget.page.tids}.toList();

  /// Several threads at once: no thread is read.
  bool get _batch => _tids.length > 1;

  /// The thread shown (one thread): [BgmIndexAssignPage.tid], then the next ones of the list.
  late int _tid = widget.shown.tid;

  /// The threads of the list still to come.
  late final List<int> _next = [...widget.shown.next];

  late AssignScope _scope = AssignScope(
    repository: bgmIndexRepositoryOf(widget.page.repository),
    tid: _tid,
  );
  final TextEditingController _query = TextEditingController();

  /// The page itself, focused when it opens: Enter saves while it has the focus (`mod.js`: Enter outside the inputs and
  /// buttons), Escape leaves. A scope, so a control letting the focus go (the search box on Escape, a button that
  /// went) leaves it here, where the keys still work, rather than on the route.
  final FocusScopeNode _keys = FocusScopeNode(debugLabel: 'BgmIndexAssignPage.keys');

  /// Something was written for a thread shown before this one (the page went on through the list).
  bool _changedBefore = false;

  BgmIndexRepository get _repository => _scope.repository;

  /// Whether something was written on this page: it closes with a result then.
  bool get _changed => _changedBefore || _scope.changed;

  @override
  void initState() {
    super.initState();
    if (_batch) {
      // `mod.js` D.open for several threads: no `op=thread`; the search box holds the first row's name, searched.
      _query.text = widget.page.query ?? '';
      unawaited(_scope.search(_query.text));
    } else {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _keys.dispose();
    _scope.dispose();
    super.dispose();
  }

  Future<void> _load() => _scope.load(
    onQuery: (name) {
      if (_query.text.trim().isEmpty) _query.text = name;
    },
  );

  void _retryLoad() => unawaited(_load());

  /// An undo of a write made for [scope] changed the index: the thread is read again while the page is open and still
  /// shows it (several threads show no thread). Once the page went on to the next thread of the list, the undo
  /// concerns a thread no longer shown: reading the one shown would throw away what the member picked for it and
  /// bring back the candidates tab. Once the page closed, the pages showing the index hear of it themselves
  /// ([BgmIndexRepository.changes]).
  VoidCallback _undoneOf(AssignScope scope) => () {
    if (mounted && !_batch && identical(scope, _scope)) unawaited(_load());
  };

  /// A write failed with [e]: tell why; when it may have been carried out all the same, read the thread again (never
  /// send it again) and let the page close with a result.
  void _writeFailed(Translations t, BgmIndexException e) {
    bgmIndexTell(bgmIndexFailureText(t, e, write: true));
    if (bgmIndexOutcomeUnknown(e)) {
      _scope.changed = true;
      if (mounted && !_batch) unawaited(_load());
    }
  }

  void _close() {
    if (mounted) Navigator.of(context).pop(_changed ? true : null);
  }

  /// Go on with the next thread of the list (`mod.js` `D.next`), or close after the last one. The page stays, its
  /// save bar and the focus on it too: only what is shown of the thread changes.
  void _advance() {
    if (!mounted) return;
    if (_next.isEmpty) {
      _close();
      return;
    }
    final old = _scope;
    setState(() {
      _changedBefore = _changed;
      _tid = _next.removeAt(0);
      widget.shown
        ..tid = _tid
        ..next = [..._next];
      _scope = AssignScope(repository: old.repository, tid: _tid);
      _query.clear();
    });
    old.dispose();
    unawaited(_load());
  }

  /// Leave this thread as it is and go on with the next one.
  void _skip() {
    if (_scope.writing) return;
    _advance();
  }

  Future<void> _save() async {
    final scope = _scope;
    if (scope.writing || scope.chosen.isEmpty) return;
    final t = context.t;
    final tr = t.bgmIndex.assign;
    final sids = scope.chosenIds;
    scope.markWriting(value: true);
    final changesBefore = BgmIndexRepository.changes.value;
    try {
      final BgmIndexWriteResult result;
      try {
        result = await _repository.assign(_batch ? _tids : [_tid], sids);
      } on IdentityChangedException {
        bgmIndexTellAccountChanged(t, changesBefore: changesBefore);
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
        onUndone: _undoneOf(scope),
      );
      if (sameTids != null && sameTids.isNotEmpty) {
        await _assignSame(t, sameTids, result.sids.isEmpty ? sids : result.sids);
      }
      // After the same-name step the web page's dialog closes and the list is read again, even when opened from a
      // row: those threads may be among the rows still to come. Otherwise it goes on with the next row.
      if (same.isNotEmpty) {
        _close();
      } else {
        _advance();
      }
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
    final scope = _scope;
    final tr = t.bgmIndex.assign;
    final changesBefore = BgmIndexRepository.changes.value;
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
        onUndone: _undoneOf(scope),
        queue: true,
      );
    } on IdentityChangedException {
      bgmIndexTellAccountChanged(t, changesBefore: changesBefore);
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
    final changesBefore = BgmIndexRepository.changes.value;
    try {
      final result = await _repository.assign(_batch ? _tids : [_tid], const []);
      scope.changed = true;
      bgmIndexTellWrite(
        t: t,
        message: t.bgmIndex.assign.excluded(n: result.count),
        batch: result.batch,
        repository: _repository,
        onUndone: _undoneOf(scope),
      );
      _advance();
    } on IdentityChangedException {
      bgmIndexTellAccountChanged(t, changesBefore: changesBefore);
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
    final changesBefore = BgmIndexRepository.changes.value;
    try {
      final result = await _repository.rematch(_tid);
      scope.changed = true;
      final text = result.sids.isEmpty
          ? tr.rematchedNone
          : tr.rematched(n: result.sids.length, score: (result.score ?? 0).toStringAsFixed(2));
      bgmIndexTellWrite(
        t: t,
        message: result.limited ? t.general.withNote(text: text, note: t.bgmIndex.errors.limited) : text,
        batch: result.batch,
        repository: _repository,
        onUndone: _undoneOf(scope),
      );
      if (mounted) unawaited(_load());
    } on IdentityChangedException {
      bgmIndexTellAccountChanged(t, changesBefore: changesBefore);
      return;
    } on BgmIndexException catch (e) {
      _writeFailed(t, e);
    } finally {
      scope.markWriting(value: false);
    }
  }

  void _search() => unawaited(_scope.search(_query.text));

  /// The web page dialog's keys: Escape leaves (as Back does), Enter saves while no input or button has the focus
  /// (the page itself has it: as opened, or after the focused control went).
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || !keyboardShortcutsEnabled) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      unawaited(Navigator.of(context).maybePop());
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) && _keys.hasPrimaryFocus) {
      unawaited(_save());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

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
        canPop: !_changed && !_scope.writing,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_scope.writing) _close();
        },
        child: FocusScope(
          node: _keys,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Scaffold(
            appBar: AppBar(
              title: Text(_batch ? tr.batchTitle(n: _tids.length) : tr.title),
              actions: [
                // Several threads: no one thread to open, and the plugin matches one thread again at a time.
                if (!_batch)
                  IconButton(
                    key: const ValueKey('bgm-assign-open-thread'),
                    tooltip: tr.openThread,
                    icon: const Icon(Icons.article_outlined),
                    onPressed: () async => context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': '$_tid'}),
                  ),
                PopupMenuButton<_MenuAction>(
                  key: const ValueKey('bgm-assign-menu'),
                  tooltip: tr.more,
                  onSelected: (action) => unawaited(switch (action) {
                    _MenuAction.rematch => _rematch(),
                    _MenuAction.exclude => _exclude(),
                  }),
                  itemBuilder: (context) => [
                    if (!_batch)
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
                      child: ListTile(
                        leading: const Icon(Icons.block_outlined),
                        title: Text(_batch ? tr.excludeBatch(n: _tids.length) : tr.excludeThread),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            body: _body(context),
            bottomNavigationBar: _scope.thread == null && !_batch && _tid == widget.page.tid ? null : _saveBar(context),
          ),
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
            // Opened from a row of the list: leave this thread as it is and go on (closes after the last one). Shown
            // on the last one too, so a focused button never goes.
            if (widget.page.next.isNotEmpty && !_batch) ...[
              TextButton(key: const ValueKey('bgm-assign-skip'), onPressed: _skip, child: Text(tr.skip)),
              const SizedBox(width: 8),
            ],
            // Stays enabled while saving (a press is ignored then): a disabled button would drop the focus. Going
            // through the list, the next thread starts with nothing chosen until it is read: it stays enabled then
            // too, and a press with nothing chosen is ignored.
            FilledButton.icon(
              key: const ValueKey('bgm-assign-save'),
              onPressed: scope.chosen.isEmpty && widget.page.next.isEmpty ? null : () => unawaited(_save()),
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
    if (thread == null && !_batch) {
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
            if (thread == null)
              // Several threads: the web page's dialog shows how many instead of a first floor.
              Text(tr.batchBody(n: _tids.length), key: const ValueKey('bgm-assign-batch'))
            else ...[
              if (scope.loadError case final error?)
                assignReloadFailed(
                  context,
                  error,
                  tr.reloadFailed,
                  () => scope.loading ? null : _retryLoad(),
                  busy: scope.loading,
                ),
              if (thread.limited) _note(context, t.bgmIndex.errors.limited, key: 'bgm-assign-limited'),
              AssignThreadCard(preview: thread.preview, dataSaver: widget.page.dataSaver ?? bgmIndexDataSaver()),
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
        // Several threads have no candidates of their own (the web page's dialog shows none).
        if (!_batch) ButtonSegment(value: AssignSource.candidates, label: Text(tr.candidates)),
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
              // With a hardware keyboard the box keeps the focus after a search, as the web page's does: the next
              // Enter searches again rather than falling to the page, where it would save. An on-screen keyboard is
              // put away instead: it covers the results and the save bar, and the member had to find the system's
              // own way to close it before they could save.
              onEditingComplete: () {
                if (MediaQuery.viewInsetsOf(context).bottom > 0) {
                  FocusManager.instance.primaryFocus?.unfocus();
                }
              },
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            label: tr.limit,
            child: DropdownButton<int>(
              style: AppTheme.dropdownStyle(context),
              key: const ValueKey('bgm-assign-limit'),
              value: scope.limit,
              underline: const SizedBox.shrink(),
              items: [
                for (final n in BgmIndexRepository.searchLimits)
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
