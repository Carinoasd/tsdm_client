import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/widgets/edit_log.dart';
import 'package:tsdm_client/features/bgmindex/widgets/edit_row.dart';
import 'package:tsdm_client/features/bgmindex/widgets/edit_scope.dart';
import 'package:tsdm_client/features/keyboard/utils/focus_through_reload.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

/// How long the message of a write stays with its undo button (the web page's toast: 9 seconds).
const Duration bgmIndexUndoShown = Duration(seconds: 9);

/// The writes of the editor's list.
enum _Write { best, exclude, requeue, confirm }

/// The words of [e] for the member, in [t] (taken before the request was sent: the page may be gone by the answer).
/// [write] whether it failed a write: an answer that could not be read leaves its outcome unknown then.
String bgmIndexFailureText(Translations t, BgmIndexException e, {bool write = false}) {
  final tr = t.bgmIndex.errors;
  final text = switch (e.kind) {
    BgmIndexFailure.busy => tr.busy,
    // The errors' words are those of reading (「no permission to view」, 「failed to load」); a refused write has its
    // own, as the web page's fail() says them.
    BgmIndexFailure.noPermission when write => t.bgmIndex.edit.writeNoPermission,
    BgmIndexFailure.noPermission => tr.noPermission,
    BgmIndexFailure.noThread => tr.noThread,
    BgmIndexFailure.noSubject => tr.noSubject,
    BgmIndexFailure.badSubject => tr.badSubject,
    BgmIndexFailure.notEditor => tr.notEditor,
    BgmIndexFailure.outcomeUnknown => tr.unknownOutcome,
    BgmIndexFailure.unreadable when write => tr.unknownOutcome,
    _ when write => t.bgmIndex.edit.writeFailed,
    _ => tr.failed,
  };
  return e.limited ? t.general.withNote(text: text, note: tr.limited) : text;
}

/// Fixing the index of the forum plugin 番剧索引 (`bgmindex`): the threads by state (unmatched, to confirm, queued,
/// matched, excluded) and the log of changes, with batch actions and undo; the web page's editor (`mod.js`) made for
/// touch: a long press selects, a swipe excludes (restores on the excluded tab), and a bar at the bottom acts on the
/// selection. With a keyboard the web page's keys work too: j/k or the arrows move, space selects, e assigns, Enter
/// takes the best candidate, x excludes or restores.
class BgmIndexEditPage extends StatefulWidget {
  /// Constructor.
  const BgmIndexEditPage({this.fid, this.tab, this.repository, super.key});

  /// One forum; null for every forum the member may edit.
  final int? fid;

  /// The tab to open: unmatched, doubt, pending (or queued), matched, excluded or log; null for the first.
  final String? tab;

  /// Injected for tests; the account's network client otherwise.
  final BgmIndexRepository? repository;

  @override
  State<BgmIndexEditPage> createState() => _BgmIndexEditPageState();
}

class _BgmIndexEditPageState extends State<BgmIndexEditPage> with SingleTickerProviderStateMixin {
  late final BgmIndexEditScope _scope = BgmIndexEditScope(
    repository:
        widget.repository ?? BgmIndexRepository.network(getIt.get<NetClientProvider>(), currentUid: currentLoginUid),
    tab: BgmIndexEditTab.byName(widget.tab) ?? BgmIndexEditTab.unmatched,
    fid: widget.fid,
  );
  late final TabController _tabs = TabController(
    length: BgmIndexEditTab.values.length,
    initialIndex: _scope.tab.index,
    vsync: this,
  );
  final TextEditingController _search = TextEditingController();
  final FocusNode _keys = FocusNode(debugLabel: 'BgmIndexEditPage.keys');
  final FocusNode _previous = FocusNode(debugLabel: 'BgmIndexEditPage.previous');
  final FocusNode _next = FocusNode(debugLabel: 'BgmIndexEditPage.next');
  final Map<int, GlobalKey> _rowKeys = {};

  /// Batches being undone: a second press of the same undo is ignored.
  final Set<int> _undoing = {};

  @override
  void initState() {
    super.initState();
    _tabs.addListener(_tabChanged);
    unawaited(_scope.start());
  }

  @override
  void dispose() {
    _tabs
      ..removeListener(_tabChanged)
      ..dispose();
    _search.dispose();
    _keys.dispose();
    _previous.dispose();
    _next.dispose();
    _scope.dispose();
    super.dispose();
  }

  void _tabChanged() {
    final next = BgmIndexEditTab.values[_tabs.index];
    if (next != _scope.tab) {
      unawaited(_scope.setTab(next));
    }
  }

  /// Tell [message] on the app's messenger, with an undo of [batch] when given. The messenger's own context is used:
  /// an answer may come after this page closed, and its undo still works then.
  void _tell(Translations t, String message, {int? batch}) {
    final messenger = snackbarKey.currentContext;
    if (messenger == null) return;
    showSnackBar(
      context: messenger,
      message: message,
      clearPrevious: true,
      duration: batch == null ? null : bgmIndexUndoShown,
      action: batch == null
          ? null
          : SnackBarAction(label: t.bgmIndex.actions.undo, onPressed: () => unawaited(_undo(t, batch))),
    );
  }

  /// Load the tab again after a write; the focus of a control the new rows may take away falls to the page.
  Future<void> _reload() async {
    if (_scope.disposed) return;
    forgetEarlierFocus();
    await _scope.load(changed: true);
  }

  /// Send [write] for threads [tids] once, tell what it came to with its undo, and read the tab again.
  Future<void> _write(_Write write, List<int> tids) async {
    final scope = _scope;
    if (scope.writing || tids.isEmpty) return;
    scope.writing = true;
    final t = context.t;
    final label = switch (write) {
      _Write.best => t.bgmIndex.actions.best,
      _Write.exclude => t.bgmIndex.actions.exclude,
      _Write.requeue => t.bgmIndex.actions.requeue,
      _Write.confirm => t.bgmIndex.actions.confirm,
    };
    final repository = scope.repository;
    var reload = true;
    try {
      final result = await switch (write) {
        _Write.best => repository.best(tids),
        _Write.exclude => repository.exclude(tids),
        _Write.requeue => repository.requeue(tids),
        _Write.confirm => repository.confirm(tids),
      };
      if (!scope.disposed) scope.cancelSelection();
      _tell(
        t,
        t.bgmIndex.edit.done(action: label, n: result.count),
        batch: result.batch > 0 ? result.batch : null,
      );
    } on IdentityChangedException {
      reload = false;
    } on BgmIndexException catch (e) {
      _tell(t, bgmIndexFailureText(t, e, write: true));
      // Refused: nothing changed. Without an answer it may have: the list shows what is there now.
      reload = e.kind == BgmIndexFailure.outcomeUnknown || e.kind == BgmIndexFailure.unreadable;
    } finally {
      scope.writing = false;
    }
    if (reload) await _reload();
  }

  /// Undo [batch] once, tell how many items came back and how many were left, and read the tab again.
  Future<void> _undo(Translations t, int batch) async {
    if (!_undoing.add(batch)) return;
    final scope = _scope;
    var reload = true;
    try {
      final result = await scope.repository.undo(batch);
      final tr = t.bgmIndex.edit;
      _tell(
        t,
        result.skipped > 0 ? tr.undoneSkipped(n: result.count, skipped: result.skipped) : tr.undone(n: result.count),
      );
    } on IdentityChangedException {
      reload = false;
    } on BgmIndexException catch (e) {
      _tell(t, bgmIndexFailureText(t, e, write: true));
      reload = e.kind == BgmIndexFailure.outcomeUnknown || e.kind == BgmIndexFailure.unreadable;
    } finally {
      _undoing.remove(batch);
    }
    if (reload) await _reload();
  }

  /// End selecting from the bar: the bar goes with the button that has the focus, so the page takes it first (else
  /// it falls back to the app bar, where the next Enter would press whatever is there).
  void _endSelection() {
    _keys.requestFocus();
    _scope.cancelSelection();
  }

  Future<void> _assign(BgmIndexModRow row) async {
    await context.pushNamed(
      ScreenPaths.bgmIndexAssign,
      pathParameters: {'tid': '${row.tid}'},
      queryParameters: {if (row.fid > 0) 'fid': '${row.fid}'},
    );
    // Whatever was saved there moved threads between the tabs.
    if (mounted) await _reload();
  }

  Future<void> _openThread(int tid) async => context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': '$tid'});

  Future<void> _openSubject(int sid) async => context.dispatchAsUrl(bgmIndexSubjectUrl(sid), external: true);

  /// The web page's keys (`mod.js` keydown), only while no text input has the focus and not on the log. Space and
  /// Enter and the arrows only while the page itself has the focus: on a button they are the button's own keys.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (!keyboardShortcutsEnabled ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed ||
        _scope.tab == BgmIndexEditTab.log) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null || isInTextInput(focused)) return KeyEventResult.ignored;
    final own = _keys.hasPrimaryFocus;
    final key = event.logicalKey;
    final rows = _scope.rows;
    if (key == LogicalKeyboardKey.keyJ || (own && key == LogicalKeyboardKey.arrowDown)) {
      _moveCursor(_scope.cursor + 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyK || (own && key == LogicalKeyboardKey.arrowUp)) {
      _moveCursor(_scope.cursor < 0 ? 0 : _scope.cursor - 1);
      return KeyEventResult.handled;
    }
    final cursor = _scope.cursor;
    if (cursor < 0 || cursor >= rows.length || event is KeyRepeatEvent) return KeyEventResult.ignored;
    final row = rows[cursor];
    if (own && key == LogicalKeyboardKey.space) {
      _scope.toggle(row.tid);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyE) {
      unawaited(_assign(row));
      return KeyEventResult.handled;
    }
    if (own && (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter)) {
      if (row.best != null && row.links.isEmpty) {
        unawaited(_write(_Write.best, [row.tid]));
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyX) {
      unawaited(_write(_scope.tab == BgmIndexEditTab.excluded ? _Write.requeue : _Write.exclude, [row.tid]));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _moveCursor(int index) {
    _scope.moveCursor(index);
    _keys.requestFocus();
    final rows = _scope.rows;
    if (_scope.cursor < 0 || _scope.cursor >= rows.length) return;
    final rowContext = _rowKeys[rows[_scope.cursor].tid]?.currentContext;
    if (rowContext != null) {
      unawaited(Scrollable.ensureVisible(rowContext, alignment: 0.5, duration: const Duration(milliseconds: 120)));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _scope,
    builder: (context, _) {
      final t = context.t.bgmIndex;
      final tr = t.edit;
      final scope = _scope;
      final ready = scope.conf != null && !scope.notEditor;
      return Scaffold(
        appBar: AppBar(
          title: Text(tr.title),
          actions: [
            if (ready && scope.fid != 0)
              IconButton(
                key: const ValueKey('bgm-edit-wall'),
                tooltip: tr.openWall,
                icon: const Icon(Icons.grid_view_outlined),
                onPressed: () async =>
                    context.pushNamed(ScreenPaths.bgmIndexWall, pathParameters: {'fid': '${scope.fid}'}),
              ),
            if (ready)
              IconButton(
                key: const ValueKey('bgm-edit-refresh'),
                tooltip: tr.refresh,
                icon: const Icon(Icons.refresh_outlined),
                onPressed: () => unawaited(scope.load()),
              ),
          ],
          bottom: ready
              ? TabBar(
                  controller: _tabs,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [for (final tab in BgmIndexEditTab.values) _tab(context, tab)],
                )
              : null,
        ),
        // Focused first, so the keys work from the start; a tap on a control takes the focus from it as usual.
        body: Focus(focusNode: _keys, autofocus: true, onKeyEvent: _onKey, child: _body(context)),
        bottomNavigationBar: ready && scope.selecting && scope.tab != BgmIndexEditTab.log
            ? _selectionBar(context)
            : null,
      );
    },
  );

  Widget _tab(BuildContext context, BgmIndexEditTab tab) {
    final tr = context.t.bgmIndex.edit.tabs;
    final name = switch (tab) {
      BgmIndexEditTab.unmatched => tr.unmatched,
      BgmIndexEditTab.doubt => tr.doubt,
      BgmIndexEditTab.pending => tr.pending,
      BgmIndexEditTab.matched => tr.matched,
      BgmIndexEditTab.excluded => tr.excluded,
      BgmIndexEditTab.log => tr.log,
    };
    final count = tab.list == null ? null : _scope.counts[tab.name];
    if (count == null) {
      return Tab(key: ValueKey('bgm-edit-tab-${tab.name}'), text: name);
    }
    return Tab(
      key: ValueKey('bgm-edit-tab-${tab.name}'),
      child: Semantics(
        label: context.t.bgmIndex.edit.tabCount(tab: name, n: count),
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(name),
            const SizedBox(width: 6),
            Badge(
              label: Text('$count'),
              backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
              textColor: Theme.of(context).colorScheme.onSecondaryContainer,
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final t = context.t;
    final scope = _scope;
    if (scope.notEditor) {
      return AppStateView(
        icon: Icons.block_outlined,
        error: true,
        message: t.bgmIndex.errors.notEditor,
        action: FilledButton.tonal(
          key: const ValueKey('bgm-edit-back'),
          onPressed: () async => Navigator.of(context).maybePop(),
          child: Text(t.bgmIndex.edit.back),
        ),
      );
    }
    if (scope.conf == null) {
      if (scope.failure case final failure?) {
        return _failure(context, failure, scope.start);
      }
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      children: [
        _toolbar(context),
        SizedBox(height: 2, child: scope.loading ? const LinearProgressIndicator() : null),
        Expanded(child: _content(context)),
      ],
    );
  }

  Widget _failure(BuildContext context, Object failure, Future<void> Function() retry) {
    final t = context.t;
    void onRetry() => unawaited(retry());
    return switch (failure) {
      BgmIndexException(kind: BgmIndexFailure.noAnswer) => FailureView(
        failure: LoadFailure.lastRequest(),
        onRetry: onRetry,
      ),
      final BgmIndexException e => FailureView(
        failure: LoadFailure(LoadFailureKind.unknown),
        message: Text(bgmIndexFailureText(t, e)),
        onRetry: onRetry,
      ),
      final AppException e => FailureView(failure: LoadFailure.of(e), onRetry: onRetry),
      _ => FailureView(failure: LoadFailure(LoadFailureKind.unknown), onRetry: onRetry),
    };
  }

  Widget _toolbar(BuildContext context) {
    final tr = context.t.bgmIndex.edit;
    final scope = _scope;
    final forums = scope.conf?.forums ?? const <BgmIndexForum>[];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (forums.isNotEmpty)
            Semantics(
              label: tr.forum,
              child: DropdownButton<int>(
                key: const ValueKey('bgm-edit-forum'),
                value: scope.fid,
                onChanged: (value) => unawaited(scope.setForum(value ?? 0)),
                items: [
                  if (scope.severalForums) DropdownMenuItem(value: 0, child: Text(tr.allForums)),
                  for (final forum in forums)
                    DropdownMenuItem(value: forum.fid, child: Text(context.displayText(forum.name))),
                ],
              ),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: TextField(
              key: const ValueKey('bgm-edit-search'),
              controller: _search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                isDense: true,
                hintText: tr.searchHint,
                prefixIcon: const Icon(Icons.search_outlined),
                suffixIcon: ListenableBuilder(
                  listenable: _search,
                  builder: (context, _) => _search.text.isEmpty && scope.keyword.isEmpty
                      ? const SizedBox.shrink()
                      : IconButton(
                          tooltip: tr.clearSearch,
                          icon: const Icon(Icons.clear_outlined),
                          onPressed: () {
                            _search.clear();
                            unawaited(scope.search(''));
                          },
                        ),
                ),
              ),
              onSubmitted: (text) => unawaited(scope.search(text)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final tr = context.t.bgmIndex.edit;
    final scope = _scope;
    if (scope.failure case final failure?) {
      return _failure(context, failure, scope.load);
    }
    final isLog = scope.tab == BgmIndexEditTab.log;
    if ((isLog ? scope.log : scope.list) == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final children = <Widget>[];
    if (isLog) {
      final admin = scope.conf?.admin ?? false;
      final t = context.t;
      for (final entry in scope.log!.rows) {
        children.add(
          BgmIndexEditLogEntry(
            key: ValueKey('bgm-edit-log-${entry.batch}'),
            entry: entry,
            admin: admin,
            onUndo: () => unawaited(_undo(t, entry.batch)),
            onOpenThread: (tid) => unawaited(_openThread(tid)),
          ),
        );
      }
    } else {
      final rows = scope.rows;
      _rowKeys.removeWhere((tid, _) => !rows.any((r) => r.tid == tid));
      for (final (index, row) in rows.indexed) {
        children.add(_row(context, row, index));
      }
    }
    if (children.isEmpty) {
      return RefreshIndicator(
        onRefresh: scope.load,
        child: AppStateView(message: isLog ? tr.emptyLog : tr.empty),
      );
    }
    final pager = _pager(context);
    return RefreshIndicator(
      onRefresh: scope.load,
      child: ListView(
        key: PageStorageKey('bgm-edit-list-${scope.tab.name}'),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [...children, ?pager],
      ),
    );
  }

  Widget _row(BuildContext context, BgmIndexModRow row, int index) {
    final scope = _scope;
    final tab = scope.tab;
    final colorScheme = Theme.of(context).colorScheme;
    final restore = tab == BgmIndexEditTab.excluded;
    final write = restore ? _Write.requeue : _Write.exclude;
    final label = restore ? context.t.bgmIndex.edit.restoreRow : context.t.bgmIndex.actions.exclude;
    Widget background(Alignment alignment) => ColoredBox(
      color: restore ? colorScheme.tertiaryContainer : colorScheme.errorContainer,
      child: Align(
        alignment: alignment,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                restore ? Icons.restore_outlined : Icons.block_outlined,
                color: restore ? colorScheme.onTertiaryContainer : colorScheme.onErrorContainer,
              ),
              const SizedBox(width: 8),
              Text(label),
            ],
          ),
        ),
      ),
    );
    return Dismissible(
      key: ValueKey('bgm-edit-row-${row.tid}'),
      background: background(Alignment.centerLeft),
      secondaryBackground: background(Alignment.centerRight),
      // The row stays until the tab is read again: it leaves the list then if the write was done, and comes back
      // into place if it was refused.
      confirmDismiss: (_) async {
        unawaited(_write(write, [row.tid]));
        return false;
      },
      child: KeyedSubtree(
        key: _rowKeys.putIfAbsent(row.tid, GlobalKey.new),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BgmIndexEditRow(
              row: row,
              tab: tab,
              showForum: scope.severalForums,
              selecting: scope.selecting,
              selected: scope.selected.contains(row.tid),
              current: scope.cursor == index,
              onToggle: () => scope.toggle(row.tid),
              onOpenThread: () => unawaited(_openThread(row.tid)),
              onOpenSubject: (sid) => unawaited(_openSubject(sid)),
              onAssign: () => unawaited(_assign(row)),
              onConfirm: () => unawaited(_write(_Write.confirm, [row.tid])),
              onExclude: () => unawaited(_write(_Write.exclude, [row.tid])),
              onRequeue: () => unawaited(_write(_Write.requeue, [row.tid])),
            ),
            const Divider(height: 1),
          ],
        ),
      ),
    );
  }

  Widget? _pager(BuildContext context) {
    final scope = _scope;
    final pages = scope.pages;
    final tr = context.t.bgmIndex.edit;
    final total = scope.tab == BgmIndexEditTab.log ? null : scope.list?.total;
    if (pages < 2 && total == null) return null;
    // The buttons stay on at the ends (a press there does nothing): one that turned off would drop the focus of a
    // keyboard that just turned the page.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (pages > 1) ...[
            IconButton(
              key: const ValueKey('bgm-edit-previous'),
              focusNode: _previous,
              tooltip: tr.previousPage,
              icon: const Icon(Icons.chevron_left),
              onPressed: () => unawaited(
                turnPageFromPager(pressed: _previous, other: _next, load: () => scope.setPage(scope.page - 1)),
              ),
            ),
            Text(tr.pageOf(page: scope.page, pages: pages)),
            IconButton(
              key: const ValueKey('bgm-edit-next'),
              focusNode: _next,
              tooltip: tr.nextPage,
              icon: const Icon(Icons.chevron_right),
              onPressed: () => unawaited(
                turnPageFromPager(pressed: _next, other: _previous, load: () => scope.setPage(scope.page + 1)),
              ),
            ),
            const SizedBox(width: 12),
          ],
          if (total != null) Text(tr.total(n: total)),
        ],
      ),
    );
  }

  Widget _selectionBar(BuildContext context) {
    final t = context.t.bgmIndex;
    final tr = t.edit;
    final scope = _scope;
    final tab = scope.tab;
    final selected = scope.rows.where((r) => scope.selected.contains(r.tid)).toList();
    final tids = [for (final r in selected) r.tid];
    // Only a thread with a best candidate and no subject yet takes its best candidate.
    final bestTids = [
      for (final r in selected)
        if (r.best != null && r.links.isEmpty) r.tid,
    ];
    // Not a BottomAppBar: its fixed height would cut the second line the actions take on a narrow phone.
    return Material(
      key: const ValueKey('bgm-edit-selection-bar'),
      elevation: 3,
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                key: const ValueKey('bgm-edit-cancel-selection'),
                tooltip: tr.cancelSelection,
                icon: const Icon(Icons.close),
                onPressed: _endSelection,
              ),
              Text(tr.selected(n: tids.length), key: const ValueKey('bgm-edit-selected')),
              IconButton(
                key: const ValueKey('bgm-edit-select-all'),
                tooltip: tr.selectAll,
                icon: const Icon(Icons.select_all),
                onPressed: () {
                  // Every row already selected: this takes them all off and the bar goes, this button with it.
                  if (scope.rows.every((r) => scope.selected.contains(r.tid))) _keys.requestFocus();
                  scope.toggleAll();
                },
              ),
              if ((tab == BgmIndexEditTab.unmatched || tab == BgmIndexEditTab.pending) && bestTids.isNotEmpty)
                FilledButton.tonal(
                  key: const ValueKey('bgm-edit-batch-best'),
                  onPressed: () => unawaited(_write(_Write.best, bestTids)),
                  child: Text(t.actions.best),
                ),
              if (tab == BgmIndexEditTab.doubt)
                FilledButton.tonal(
                  key: const ValueKey('bgm-edit-batch-confirm'),
                  onPressed: () => unawaited(_write(_Write.confirm, tids)),
                  child: Text(t.actions.confirm),
                ),
              if (tab == BgmIndexEditTab.excluded)
                FilledButton.tonal(
                  key: const ValueKey('bgm-edit-batch-requeue'),
                  onPressed: () => unawaited(_write(_Write.requeue, tids)),
                  child: Text(tr.restoreBatch),
                )
              else
                FilledButton.tonal(
                  key: const ValueKey('bgm-edit-batch-exclude'),
                  onPressed: () => unawaited(_write(_Write.exclude, tids)),
                  child: Text(t.actions.exclude),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
