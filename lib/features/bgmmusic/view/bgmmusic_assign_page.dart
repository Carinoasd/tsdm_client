import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/widgets/account_reload_scope.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart' show bgmIndexDataSaver;
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_item_tile.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_picker.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_preview.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_scope.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_manual_form.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_shared.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// Assigning thread [tid] to releases of the music index, the web page's assignment dialog (`mod.js` `D`) made for
/// touch: the first floor of the thread to judge by with what the plugin read from its title, the releases it is
/// linked to now, the releases picked with the cards the music wall will show for them, and what is offered: the
/// plugin's candidates, a search of one of the plugin's sources (Bangumi, the index itself, databases and stores; a
/// name, or the address of a release's page), the music of the same work, or a form to type a release in by hand.
///
/// Several releases can be picked: a thread may hold several. A result of an outside source has no id yet, only its
/// address: it is picked like any other and imported when saved. Saving links the thread to the picks (with an undo);
/// when other threads not matched yet read as the same title and artist, the page offers to link them the same way
/// (with an undo of its own). Nothing picked cannot be saved: leaving a thread out of the index is the menu's
/// "exclude", which is its own `op` here. The menu also has the plugin match the thread again. Each write is sent
/// once: a write without an answer is not sent again, the thread is read again instead. That matters most for the
/// hand-typed form, which creates another release every time it is sent.
///
/// Two more ways to open it, both of the editor's list:
///
/// - Several threads at once ([tids]): no thread is read (no first floor, links or candidates), the search starts
///   with [query] (the first selected row's "title artist"), the title says how many threads, and a save, a
///   hand-typed release or an exclude is one `op` with every thread.
/// - From a row of the list ([next], the threads of the rows after it): a Skip action, and after a save or an exclude
///   the next row's thread instead of a return to the list (`mod.js` `D.next`); the page closes after the last one, or
///   after the same-name step, as the web page's dialog does.
///
/// The page closes with `true` after something was written. The pages that show the index read it again by
/// themselves ([bgmMusicChanges]), also after an undo pressed once this page closed.
///
/// Built afresh for another account ([AccountReloadScope]): the thread shown stays, what was picked or typed goes. A
/// write cut short by the change says so.
class BgmMusicAssignPage extends StatefulWidget {
  /// Constructor.
  const BgmMusicAssignPage({
    required this.tid,
    this.fid,
    this.tids = const [],
    this.query,
    this.next = const [],
    this.origin,
    this.repository,
    this.dataSaver,
    this.openLink,
    super.key,
  });

  /// The page of the route [ScreenPaths.bgmMusicAssign] [state] names: the path's `tid`, the query parameters `fid`,
  /// `tids`, `q` and `next` ([routeQuery]), and the extra of the page that opened it. [repository], [dataSaver] and
  /// [openLink] are injected by tests.
  factory BgmMusicAssignPage.fromRoute(
    GoRouterState state, {
    BgmMusicModRepository Function()? repository,
    DataSaverMode? dataSaver,
    void Function(String url)? openLink,
  }) {
    final query = state.uri.queryParameters;
    return BgmMusicAssignPage(
      tid: int.tryParse(state.pathParameters['tid'] ?? '') ?? 0,
      fid: int.tryParse(query['fid'] ?? ''),
      tids: idsOf(query['tids']),
      query: query['q'],
      next: idsOf(query['next']),
      origin: state.extra,
      repository: repository,
      dataSaver: dataSaver,
      openLink: openLink,
    );
  }

  /// The query parameters of [ScreenPaths.bgmMusicAssign] for the board [fid] of the thread, several threads [tids]
  /// assigned together with the search [query] to start with, or the threads [next] of the list after this one (the
  /// same contract as the anime index's assign page).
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

  /// The board of the thread; null when unknown (the plugin finds the board of a thread by itself).
  final int? fid;

  /// The threads assigned together (with [tid] among them); empty, or one, for one thread.
  final List<int> tids;

  /// The search to start with when several threads are assigned together; null for none.
  final String? query;

  /// The threads of the list after [tid], in order, to go on with after a save, an exclude or a skip; empty when the
  /// page was not opened from a row of the list.
  final List<int> next;

  /// The route's extra: the `BgmMusicIndexSource` of the page that opened this one, when a page of the index did.
  final Object? origin;

  /// Injected for tests (called again for another account); the account's network client otherwise.
  final BgmMusicModRepository Function()? repository;

  /// When the pictures are held back; the app's setting when null (tests set it).
  final DataSaverMode? dataSaver;

  /// Opens the page of a release; the app's link handling when null (tests record it).
  final void Function(String url)? openLink;

  @override
  State<BgmMusicAssignPage> createState() => _BgmMusicAssignPageState();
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

class _BgmMusicAssignPageState extends State<BgmMusicAssignPage> {
  late final _AssignShown _shown = _AssignShown(tid: widget.tid, next: [...widget.next]);

  // Built afresh for another account: what the old one read, picked or typed is dropped, the thread shown stays.
  @override
  Widget build(BuildContext context) => AccountReloadScope(
    child: _BgmMusicAssignBody(page: widget, shown: _shown),
  );
}

class _BgmMusicAssignBody extends StatefulWidget {
  const _BgmMusicAssignBody({required this.page, required this.shown});

  final BgmMusicAssignPage page;

  final _AssignShown shown;

  @override
  State<_BgmMusicAssignBody> createState() => _BgmMusicAssignBodyState();
}

class _BgmMusicAssignBodyState extends State<_BgmMusicAssignBody> {
  /// The threads assigned together, [BgmMusicAssignPage.tid] first; one for one thread.
  late final List<int> _tids = {widget.page.tid, ...widget.page.tids}.toList();

  /// Several threads at once: no thread is read.
  bool get _batch => _tids.length > 1;

  /// The thread shown (one thread): [BgmMusicAssignPage.tid], then the next ones of the list.
  late int _tid = widget.shown.tid;

  /// The threads of the list still to come.
  late final List<int> _next = [...widget.shown.next];

  late MusicAssignScope _scope = MusicAssignScope(
    repository: bgmMusicModRepositoryOf(widget.page.repository),
    tid: _batch ? 0 : _tid,
  );
  final TextEditingController _query = TextEditingController();

  /// The page itself, focused when it opens: Enter saves while it has the focus (`mod.js`: Enter outside the inputs and
  /// buttons), Escape leaves. A scope, so a control letting the focus go (the search box on a phone, a button turned
  /// off) leaves it here, where the keys still work, rather than on the route.
  final FocusScopeNode _keys = FocusScopeNode(debugLabel: 'BgmMusicAssignPage.keys');

  /// Something was written for a thread shown before this one (the page went on through the list).
  bool _changedBefore = false;

  BgmMusicModRepository get _repository => _scope.repository;

  /// The threads a write is for.
  List<int> get _targets => _batch ? _tids : [_tid];

  /// Whether something was written on this page: it closes with a result then.
  bool get _changed => _changedBefore || _scope.changed;

  DataSaverMode get _dataSaver => widget.page.dataSaver ?? bgmIndexDataSaver();

  @override
  void initState() {
    super.initState();
    if (_batch) {
      // `mod.js` D.open for several threads: no `op=thread`; the search box holds the first row's words, searched.
      _query.text = widget.page.query ?? '';
      unawaited(_scope.start(_query.text));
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
    onQuery: (words) {
      // A reload keeps what the member typed since.
      if (_query.text.trim().isEmpty) _query.text = words;
    },
    typed: () => _query.text,
  );

  void _retryLoad() => unawaited(_batch ? _scope.start(_query.text) : _load());

  /// What runs after an undo of a write made while [scope] showed: the thread is read again while it is still the
  /// one shown (several threads show no thread). Once the page went on to the next thread of the list, the undo
  /// concerns a thread no longer shown: reading the one shown would only drop what the member picked for it. Once the
  /// page closed, the pages showing the index hear of it themselves ([bgmMusicChanges]).
  VoidCallback _undoneOf(MusicAssignScope scope) => () {
    if (mounted && !_batch && identical(scope, _scope)) unawaited(_load());
  };

  /// A write failed with [e]: tell why; when it may have been carried out all the same, read the thread again (never
  /// send it again) and let the page close with a result.
  void _writeFailed(Translations t, BgmMusicException e) {
    bgmMusicTell(bgmMusicFailureText(t, e, write: true));
    if (bgmMusicOutcomeUnknown(e)) {
      _scope.changed = true;
      if (mounted && !_batch) unawaited(_load());
    }
  }

  void _close() {
    if (mounted) Navigator.of(context).pop(_changed ? true : null);
  }

  /// Go on with the next thread of the list (`mod.js` `D.next`), or close after the last one. The page stays, its
  /// save bar too: only what is shown of the thread changes.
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
      // The configuration is the account's, not the thread's: read once.
      _scope = MusicAssignScope(repository: old.repository, tid: _tid, conf: old.conf);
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

  String _savedText(Translations t, BgmMusicWriteResult result) {
    final text = t.bgmMusic.assign.saved(n: result.count);
    return result.partial ? t.general.withNote(text: text, note: t.bgmMusic.assign.partial) : text;
  }

  /// A save or a hand-typed release was carried out ([result], told as [message]); the releases the threads are
  /// linked to now are [sids]. Offers the threads of the same title and artist, then closes or goes on.
  Future<void> _saved(
    Translations t,
    MusicAssignScope scope,
    BgmMusicWriteResult result,
    String message,
    List<int> sids,
  ) async {
    scope.changed = true;
    // Without an id to link them to there is nothing to offer.
    final same = sids.isEmpty ? const <BgmMusicSameThread>[] : result.same;
    // The web page offers the other threads before it closes; its toast with the undo shows meanwhile. A snack bar
    // would be under the dialog here, so the dialog tells the save itself, and the toast comes after it.
    List<int>? sameTids;
    if (same.isNotEmpty && mounted) {
      // The dialog waits for the member: nothing is on its way meanwhile.
      scope.markWriting(value: false);
      sameTids = await _askSame(message, same);
      scope.markWriting(value: true);
    }
    bgmMusicTellWrite(
      t: t,
      message: message,
      batch: result.batch,
      repository: _repository,
      onUndone: _undoneOf(scope),
    );
    if (sameTids != null && sameTids.isNotEmpty) {
      await _assignSame(t, scope, sameTids, sids);
    }
    // After the same-name step the web page's dialog closes and the list is read again, even when opened from a
    // row: those threads may be among the rows still to come. Otherwise it goes on with the next row.
    if (same.isNotEmpty) {
      _close();
    } else {
      _advance();
    }
  }

  Future<void> _save() async {
    final scope = _scope;
    if (scope.writing || scope.picked.isEmpty) return;
    final t = context.t;
    // The picks by id and the picks known only by their address, which the plugin imports first (`mod.js`
    // `saveWith`). Every pick was checked when made ([MusicAssignScope.refusalOf]): the repository refuses nothing.
    final picks = bgmMusicTargets(scope.picked);
    scope.markWriting(value: true);
    final changesBefore = bgmMusicChanges.value;
    try {
      final BgmMusicWriteResult result;
      try {
        result = await _repository.assign(_targets, sids: picks.sids, urls: picks.urls);
      } on IdentityChangedException {
        bgmMusicTellAccountChanged(t, changesBefore: changesBefore);
        return;
      } on BgmMusicException catch (e) {
        _writeFailed(t, e);
        return;
      }
      // The releases the plugin linked: those just imported have their ids there. Never the addresses again.
      await _saved(t, scope, result, _savedText(t, result), result.sids.isEmpty ? picks.sids : result.sids);
    } finally {
      scope.markWriting(value: false);
    }
  }

  /// Create the release typed in by hand and link the threads to it. Sent once: every send creates another release.
  Future<BgmMusicManualSent> _saveManual(BgmMusicManual form) async {
    final scope = _scope;
    if (scope.writing) return BgmMusicManualSent.refused;
    final t = context.t;
    scope.markWriting(value: true);
    final changesBefore = bgmMusicChanges.value;
    try {
      final BgmMusicWriteResult result;
      try {
        result = await _repository.manualAssign(_targets, form);
      } on IdentityChangedException {
        bgmMusicTellAccountChanged(t, changesBefore: changesBefore);
        return bgmMusicChanges.value != changesBefore ? BgmMusicManualSent.unknown : BgmMusicManualSent.refused;
      } on BgmMusicException catch (e) {
        _writeFailed(t, e);
        return bgmMusicOutcomeUnknown(e) ? BgmMusicManualSent.unknown : BgmMusicManualSent.refused;
      }
      await _saved(
        t,
        scope,
        result,
        t.bgmMusic.manual.saved(n: result.count),
        result.sid > 0 ? [result.sid] : result.sids,
      );
      return BgmMusicManualSent.done;
    } finally {
      scope.markWriting(value: false);
    }
  }

  /// Ask whether threads [same] get the releases too; the threads ticked (all at first), null when skipped.
  Future<List<int>?> _askSame(String saved, List<BgmMusicSameThread> same) async {
    final tr = context.t.bgmMusic.assign;
    final ticked = {for (final s in same) s.tid};
    musicAssignReleaseFocus();
    return showDialog<List<int>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          key: const ValueKey('bgmmusic-assign-same'),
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
                    key: ValueKey('bgmmusic-assign-same-${s.tid}'),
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
              key: const ValueKey('bgmmusic-assign-same-skip'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr.sameSkip),
            ),
            FilledButton(
              key: const ValueKey('bgmmusic-assign-same-apply'),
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

  /// Link threads [tids] to [sids] as well, with an undo of its own told after the first one's; the save was made
  /// while [scope] showed.
  Future<void> _assignSame(Translations t, MusicAssignScope scope, List<int> tids, List<int> sids) async {
    final changesBefore = bgmMusicChanges.value;
    try {
      final result = await _repository.assign(tids, sids: sids);
      bgmMusicTellWrite(
        t: t,
        message: _savedText(t, result),
        batch: result.batch,
        repository: _repository,
        onUndone: _undoneOf(scope),
        queue: true,
      );
    } on IdentityChangedException {
      bgmMusicTellAccountChanged(t, changesBefore: changesBefore);
      return;
    } on BgmMusicException catch (e) {
      // The page closes anyway; the page under it reads its list again and shows what happened.
      bgmMusicTell(bgmMusicFailureText(t, e, write: true), queue: true);
    }
  }

  /// Exclude the threads (`op=exclude`; an assignment to nothing is refused by this plugin).
  Future<void> _exclude() async {
    final scope = _scope;
    if (scope.writing) return;
    final t = context.t;
    scope.markWriting(value: true);
    final changesBefore = bgmMusicChanges.value;
    try {
      final result = await _repository.exclude(_targets);
      scope.changed = true;
      bgmMusicTellWrite(
        t: t,
        message: t.bgmMusic.assign.excluded(n: result.count),
        batch: result.batch,
        repository: _repository,
        onUndone: _undoneOf(scope),
      );
      _advance();
    } on IdentityChangedException {
      bgmMusicTellAccountChanged(t, changesBefore: changesBefore);
      return;
    } on BgmMusicException catch (e) {
      _writeFailed(t, e);
    } finally {
      scope.markWriting(value: false);
    }
  }

  /// Have the plugin match the thread again; what it found shows once the thread is read again.
  Future<void> _rematch() async {
    final scope = _scope;
    if (scope.writing || _batch) return;
    final t = context.t;
    final tr = t.bgmMusic.assign;
    scope.markWriting(value: true);
    final changesBefore = bgmMusicChanges.value;
    try {
      final result = await _repository.rematch(_tid);
      scope.changed = true;
      final text = result.sids.isEmpty ? tr.rematchNone : tr.rematchFound;
      bgmMusicTellWrite(
        t: t,
        message: result.limited ? t.general.withNote(text: text, note: t.bgmMusic.errors.limited) : text,
        batch: result.batch,
        repository: _repository,
        onUndone: _undoneOf(scope),
      );
      if (mounted) unawaited(_load());
    } on IdentityChangedException {
      bgmMusicTellAccountChanged(t, changesBefore: changesBefore);
      return;
    } on BgmMusicException catch (e) {
      _writeFailed(t, e);
    } finally {
      scope.markWriting(value: false);
    }
  }

  /// The web page dialog's keys: Escape leaves (as Back does), Enter saves while no input or button has the focus
  /// (the page itself has it: as opened, or after the focused control went).
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || !keyboardShortcutsEnabled) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      unawaited(Navigator.of(context).maybePop());
      return KeyEventResult.handled;
    }
    // Not beside the hand-typed form: Enter would link the picks, not save what was typed.
    if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) &&
        _keys.hasPrimaryFocus &&
        _scope.tab != MusicAssignTab.manual) {
      unawaited(_save());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Whether the page has something to show under its bar: the configuration, and the thread unless several are
  /// assigned.
  bool get _ready => _scope.conf != null && (_batch || _scope.thread != null);

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final tr = t.bgmMusic.assign;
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
                    key: const ValueKey('bgmmusic-assign-open-thread'),
                    tooltip: tr.openThread,
                    icon: const Icon(Icons.article_outlined),
                    onPressed: () async {
                      // Else the search box would bring the keyboard back on the return.
                      musicAssignReleaseFocus();
                      await context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': '$_tid'});
                    },
                  ),
                PopupMenuButton<_MenuAction>(
                  key: const ValueKey('bgmmusic-assign-menu'),
                  tooltip: tr.more,
                  // Off while a write is on its way: nothing else is sent meanwhile.
                  enabled: !_scope.writing,
                  onOpened: musicAssignReleaseFocus,
                  onSelected: (action) => unawaited(switch (action) {
                    _MenuAction.rematch => _rematch(),
                    _MenuAction.exclude => _exclude(),
                  }),
                  itemBuilder: (context) => [
                    if (!_batch)
                      PopupMenuItem(
                        key: const ValueKey('bgmmusic-assign-rematch'),
                        value: _MenuAction.rematch,
                        child: ListTile(
                          leading: const Icon(Icons.auto_fix_high_outlined),
                          title: Text(t.bgmMusic.actions.rematch),
                        ),
                      ),
                    PopupMenuItem(
                      key: const ValueKey('bgmmusic-assign-exclude'),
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
            // Not before the first thread is shown; going on through the list it stays where it is.
            bottomNavigationBar: !_ready && _tid == widget.page.tid ? null : _saveBar(context),
          ),
        ),
      ),
    );
  }

  /// The bar under the page: why the save is off, Skip, and the save of the picks. Beside the hand-typed form the
  /// save of the picks is left out unless a write is on its way: the form has its own button, and the bar's (lifted
  /// above the keyboard, the one in view while typing) would link the thread to the picks again and drop what was
  /// typed. Null when nothing is left to show.
  Widget? _saveBar(BuildContext context) {
    final tr = context.t.bgmMusic.assign;
    final theme = Theme.of(context);
    final scope = _scope;
    final none = scope.picked.isEmpty;
    final manual = scope.tab == MusicAssignTab.manual;
    final skip = widget.page.next.isNotEmpty && !_batch;
    if (manual && !skip && !scope.writing) return null;
    return Padding(
      // A Scaffold leaves its bottom bar under the on-screen keyboard: lifted here, the save stays in reach while
      // the member types a search or the hand-typed form.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              if (scope.writing) ...[
                const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 12),
              ],
              Expanded(
                // Why the save is off. Not beside the hand-typed form, whose own button needs no pick.
                child: none && !scope.writing && !manual
                    ? Text(
                        tr.saveHint,
                        key: const ValueKey('bgmmusic-assign-save-hint'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      )
                    : const SizedBox.shrink(),
              ),
              // Opened from a row of the list: leave this thread as it is and go on (closes after the last one).
              if (skip)
                TextButton(
                  key: const ValueKey('bgmmusic-assign-skip'),
                  onPressed: scope.writing ? null : _skip,
                  child: Text(tr.skip),
                ),
              // Off with nothing picked (the plugin refuses an assignment to nothing; excluding is in the menu) and
              // while a write is on its way.
              // Beside the form only while a write is on its way: off, it says so.
              if (!manual || scope.writing) ...[
                if (skip) const SizedBox(width: 8),
                FilledButton.icon(
                  key: const ValueKey('bgmmusic-assign-save'),
                  onPressed: none || scope.writing ? null : () => unawaited(_save()),
                  icon: const Icon(Icons.check),
                  label: Text(scope.writing ? tr.saving : tr.save(n: scope.picked.length)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final scope = _scope;
    final thread = scope.thread;
    if (!_ready) {
      if (scope.loadError case final error?) return bgmMusicFailureView(context, error, _retryLoad);
      return const Center(child: CircularProgressIndicator());
    }
    final t = context.t;
    final tr = t.bgmMusic.assign;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: ListView(
          key: const ValueKey('bgmmusic-assign-list'),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          children: [
            if (thread == null)
              // Several threads: the web page's dialog shows how many instead of a first floor.
              Text(tr.batchBody(n: _tids.length), key: const ValueKey('bgmmusic-assign-batch'))
            else ...[
              // Reading the thread again failed (after a write without an answer, most likely the same network
              // trouble): what shows is the thread as it was, so say so and offer to read it again.
              if (scope.loadError case final error?)
                musicAssignReloadFailed(
                  context,
                  error,
                  tr.reloadFailed,
                  () => scope.loading ? null : _retryLoad(),
                  busy: scope.loading,
                ),
              if (thread.limited) musicAssignNote(context, t.bgmMusic.errors.limited, key: 'bgmmusic-assign-limited'),
              MusicAssignThreadCard(
                preview: thread.preview,
                parsed: [thread.title, thread.artist].where((e) => e.isNotEmpty).join(' · '),
                dataSaver: _dataSaver,
              ),
              musicAssignLabel(context, tr.current),
              if (thread.links.isEmpty)
                Text(tr.currentNone, key: const ValueKey('bgmmusic-assign-current-none'))
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final l in thread.links)
                      Chip(
                        key: ValueKey('bgmmusic-assign-link-${l.key}'),
                        label: Text(musicAssignPillText(context, l)),
                      ),
                  ],
                ),
            ],
            MusicAssignPickedSection(
              scope: scope,
              threads: _targets.length,
              dataSaver: _dataSaver,
              noneText: _batch ? tr.nonePickedBatch : tr.nonePicked,
            ),
            const SizedBox(height: 16),
            MusicAssignOffered(
              scope: scope,
              query: _query,
              tabs: [
                // Several threads have no candidates of their own.
                if (!_batch) MusicAssignTab.candidates,
                MusicAssignTab.search,
                MusicAssignTab.related,
                MusicAssignTab.manual,
              ],
              dataSaver: _dataSaver,
              openLink: widget.page.openLink,
              manual: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // When to use it: the form creates a release, which a search result would not need.
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      t.bgmMusic.manual.intro,
                      key: const ValueKey('bgmmusic-manual-intro'),
                      style: Theme.of(
                        context,
                      ).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ),
                  BgmMusicManualForm(
                    // Another thread, another form: what was typed for the thread before is not carried over.
                    key: ValueKey('bgmmusic-manual-of-$_tid'),
                    // Prefilled from the title as the plugin read it; several threads start from an empty form.
                    initial: thread?.manual ?? const BgmMusicManual(),
                    saveLabel: _batch ? t.bgmMusic.manual.saveMany : t.bgmMusic.manual.saveOne,
                    enabled: !scope.writing,
                    onSave: _saveManual,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
