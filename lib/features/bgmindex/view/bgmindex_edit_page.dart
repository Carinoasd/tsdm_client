import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/widgets/account_reload_scope.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/features/bgmindex/widgets/edit_log.dart';
import 'package:tsdm_client/features/bgmindex/widgets/edit_row.dart';
import 'package:tsdm_client/features/bgmindex/widgets/edit_scope.dart';
import 'package:tsdm_client/features/keyboard/utils/focus_through_reload.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/themes/app_themes.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/app_surface.dart';

/// The writes of the editor's list.
enum _Write { best, exclude, requeue, confirm }

/// Fixing the index of the forum plugin 番剧索引 (`bgmindex`): the threads by state (unmatched, to confirm, queued,
/// matched, excluded) and the log of changes, with batch actions and undo; the web page's editor (`mod.js`) made for
/// touch: a long press selects, a swipe excludes (restores on the excluded tab), and a bar at the bottom acts on the
/// selection. With a keyboard the web page's keys work too: j/k or the arrows move, space selects, e assigns, Enter
/// takes the best candidate, x excludes or restores.
///
/// Opened from a poster wall ([fromWall]), its link back to the wall pops back to it rather than stacking another one.
/// Built afresh for another account ([AccountReloadScope]): the tab, forum and search shown stay; the new account's
/// configuration decides what it may edit. Pages above it that write to the index (the assignment page, an undo
/// pressed later) make it read its tab again once it shows ([BgmIndexRepository.changes]).
class BgmIndexEditPage extends StatefulWidget {
  /// Constructor.
  const BgmIndexEditPage({this.fid, this.tab, this.fromWall, this.repository, super.key});

  /// The page of the route [ScreenPaths.bgmIndexEdit] [state] names: the query parameters `fid` and `tab`, and the
  /// route extra [BgmIndexFromWall] of a wall that opened it; [repository] injected for tests.
  factory BgmIndexEditPage.fromRoute(GoRouterState state, {BgmIndexRepository Function()? repository}) =>
      BgmIndexEditPage(
        fid: int.tryParse(state.uri.queryParameters['fid'] ?? ''),
        tab: state.uri.queryParameters['tab'],
        fromWall: switch (state.extra) {
          final BgmIndexFromWall from => from,
          _ => null,
        },
        repository: repository,
      );

  /// One forum; null for every forum the member may edit.
  final int? fid;

  /// The tab to open: unmatched, doubt, pending (or queued), matched, excluded or log; null for the first.
  final String? tab;

  /// The poster wall the page was opened from, directly or from a work page over it; null when not opened from a wall.
  final BgmIndexFromWall? fromWall;

  /// Injected for tests (called again for another account); the account's network client otherwise.
  final BgmIndexRepository Function()? repository;

  @override
  State<BgmIndexEditPage> createState() => _BgmIndexEditPageState();
}

/// What the page shows that stays when it is built afresh for another account.
final class _EditShown {
  _EditShown({required this.tab, required this.fid});

  String? tab;
  int? fid;
  String keyword = '';
}

class _BgmIndexEditPageState extends State<BgmIndexEditPage> {
  late final _EditShown _shown = _EditShown(tab: widget.tab, fid: widget.fid);

  @override
  Widget build(BuildContext context) => AccountReloadScope(
    child: _BgmIndexEditBody(page: widget, shown: _shown),
  );
}

class _BgmIndexEditBody extends StatefulWidget {
  const _BgmIndexEditBody({required this.page, required this.shown});

  final BgmIndexEditPage page;

  final _EditShown shown;

  @override
  State<_BgmIndexEditBody> createState() => _BgmIndexEditBodyState();
}

class _BgmIndexEditBodyState extends State<_BgmIndexEditBody> with SingleTickerProviderStateMixin {
  late final BgmIndexEditScope _scope = BgmIndexEditScope(
    repository: bgmIndexRepositoryOf(widget.page.repository),
    tab: BgmIndexEditTab.byName(widget.shown.tab) ?? BgmIndexEditTab.unmatched,
    fid: widget.shown.fid,
    keyword: widget.shown.keyword,
  );
  late final TabController _tabs = TabController(
    length: BgmIndexEditTab.values.length,
    initialIndex: _scope.tab.index,
    vsync: this,
  );
  late final TextEditingController _search = TextEditingController(text: widget.shown.keyword);
  final FocusNode _keys = FocusNode(debugLabel: 'BgmIndexEditPage.keys');
  final FocusNode _previous = FocusNode(debugLabel: 'BgmIndexEditPage.previous');
  final FocusNode _next = FocusNode(debugLabel: 'BgmIndexEditPage.next');

  /// Holds the selection bar: whether one of its buttons has the focus.
  final FocusNode _bar = FocusNode(debugLabel: 'BgmIndexEditPage.bar', canRequestFocus: false, skipTraversal: true);

  /// The list of the tab: another page starts at its top.
  final ScrollController _listScroll = ScrollController();
  final Map<int, GlobalKey> _rowKeys = {};

  /// Batches of the log being undone: a second press of the same undo is ignored.
  final Set<int> _undoing = {};

  /// The index changed while another page or a dialog covered this one: read the tab again once it shows.
  bool _stale = false;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(_tabChanged);
    _scope.addListener(_remember);
    BgmIndexRepository.changes.addListener(_onIndexChanged);
    unawaited(_scope.start());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Depends on whether the route is the one on top: called again when it shows again.
    if ((ModalRoute.isCurrentOf(context) ?? true) && _stale) {
      _stale = false;
      // Not while building: the reload notifies the page at once.
      scheduleMicrotask(() => unawaited(_reload()));
    }
  }

  /// Keep what is shown for a page built afresh for another account.
  void _remember() {
    widget.shown
      ..tab = _scope.tab.name
      ..keyword = _scope.keyword;
    if (_scope.conf != null) widget.shown.fid = _scope.fid;
  }

  /// The index changed through this app ([BgmIndexRepository.changes]): a write of the assignment page, an undo
  /// pressed after its page closed, another page's write. The tab is read again now when the page shows, else once it
  /// shows again. The page's own writes read it again themselves.
  void _onIndexChanged() {
    if (!mounted || _scope.writing) return;
    if (ModalRoute.isCurrentOf(context) ?? true) {
      unawaited(_reload());
    } else {
      _stale = true;
    }
  }

  @override
  void dispose() {
    BgmIndexRepository.changes.removeListener(_onIndexChanged);
    _scope.removeListener(_remember);
    _tabs
      ..removeListener(_tabChanged)
      ..dispose();
    _search.dispose();
    _keys.dispose();
    _previous.dispose();
    _next.dispose();
    _bar.dispose();
    _listScroll.dispose();
    _scope.dispose();
    super.dispose();
  }

  void _tabChanged() {
    final next = BgmIndexEditTab.values[_tabs.index];
    if (next != _scope.tab) {
      unawaited(_scope.setTab(next));
    }
  }

  /// Load the tab again after a write; the focus of a control the new rows may take away falls to the page's keys.
  Future<void> _reload() async {
    if (_scope.disposed) return;
    forgetEarlierFocus();
    await _scope.load(changed: true);
    _keepKeys();
  }

  /// Once the frame is built, give the page's keys the focus if it fell above them: a pressed button that went with
  /// its row, its selection bar or its log entry leaves the focus on the route (or the page's actions), where the web
  /// page's keys (j/k, x, e, …) no longer reach [_onKey] (`mod.js` listens on the document: they always work there).
  void _keepKeys() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => scheduleMicrotask(() {
        if (!mounted) return;
        final focus = FocusManager.instance.primaryFocus;
        if (focus == null || _keys.ancestors.contains(focus)) _keys.requestFocus();
      }),
    );
  }

  /// Show page [page] of the tab from its top (the web page scrolls to the list's top): the pager sits under the
  /// rows, and the new page's first rows would be out of view. A reload of the same page keeps its place.
  Future<void> _turnPage(int page) async {
    await _scope.setPage(page);
    if (mounted && _listScroll.hasClients) _listScroll.jumpTo(0);
  }

  /// Send [write] for threads [tids] once, tell what it came to with its undo, and read the tab again.
  Future<void> _write(_Write write, List<int> tids) async {
    final scope = _scope;
    if (tids.isEmpty) return;
    final t = context.t;
    if (scope.writing) {
      // One write at a time: a second swipe or press springs back; say so, or it looks done.
      bgmIndexTell(t.bgmIndex.edit.busyWriting);
      return;
    }
    scope.writing = true;
    final changesBefore = BgmIndexRepository.changes.value;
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
      if (!scope.disposed) {
        // The bar goes with the selection: a focused button of it hands the focus to the page's keys first.
        if (_bar.hasFocus) _keys.requestFocus();
        scope.cancelSelection();
      }
      bgmIndexTellWrite(
        t: t,
        message: t.bgmIndex.edit.done(action: label, n: result.count),
        batch: result.batch,
        repository: repository,
        // An undo that changed the index makes the page read the tab again ([_onIndexChanged]), now or once it shows.
      );
    } on IdentityChangedException {
      // The page is built afresh for the new account; say what came of this write rather than nothing.
      bgmIndexTellAccountChanged(t, changesBefore: changesBefore);
      reload = false;
    } on BgmIndexException catch (e) {
      bgmIndexTell(bgmIndexFailureText(t, e, write: true));
      // Refused: nothing changed. Without an answer it may have: the list shows what is there now.
      reload = bgmIndexOutcomeUnknown(e);
    } finally {
      scope.writing = false;
    }
    if (reload) await _reload();
  }

  /// Undo [batch] of the log once (a second press while it is on its way is ignored), tell what it came to, and read
  /// the tab again.
  Future<void> _undo(Translations t, int batch) async {
    if (!_undoing.add(batch)) return;
    try {
      // An undo that changed the index makes the page read the tab again ([_onIndexChanged]).
      await bgmIndexUndo(t: t, repository: _scope.repository, batch: batch);
    } finally {
      _undoing.remove(batch);
    }
  }

  /// End selecting from the bar: the bar goes with the button that has the focus, so the page takes it first (else
  /// it falls back to the app bar, where the next Enter would press whatever is there).
  void _endSelection() {
    _keys.requestFocus();
    _scope.cancelSelection();
  }

  /// Assign the thread of [row]; the page goes on with the rows after it (`mod.js` `D.open` with `idx`: Skip, and the
  /// next row after a save or an exclude).
  Future<void> _assign(BgmIndexModRow row) async {
    final rows = _scope.rows;
    final index = rows.indexWhere((r) => r.tid == row.tid);
    await context.pushNamed(
      ScreenPaths.bgmIndexAssign,
      pathParameters: {'tid': '${row.tid}'},
      queryParameters: BgmIndexAssignPage.routeQuery(
        fid: row.fid,
        next: [if (index >= 0) ...rows.skip(index + 1).map((r) => r.tid)],
      ),
    );
    // Whatever was written there makes the page read its tab again once it shows ([_onIndexChanged]); nothing is
    // read again when nothing was.
  }

  /// Assign the threads selected together (`mod.js` 「指定条目…」 on a selection): the search starts with the first
  /// selected row's first parsed name. The selection ends once back after a write (the page closes with `true`); left
  /// without one, it stays, as the web page keeps its selection when its dialog closes (`mod.js` `D.close`).
  Future<void> _assignSelected(List<BgmIndexModRow> selected) async {
    if (selected.isEmpty) return;
    final first = selected.first;
    final result = await context.pushNamed<Object?>(
      ScreenPaths.bgmIndexAssign,
      pathParameters: {'tid': '${first.tid}'},
      queryParameters: BgmIndexAssignPage.routeQuery(
        fid: selected.every((r) => r.fid == first.fid) ? first.fid : null,
        tids: [for (final r in selected) r.tid],
        query: first.names.firstOrNull,
      ),
    );
    if (!mounted) return;
    // The tab is read again when something was written there ([_onIndexChanged]).
    if (result == true) _endSelection();
  }

  Future<void> _openThread(int tid) async => context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': '$tid'});

  Future<void> _openSubject(int sid) async => context.dispatchAsUrl(bgmIndexBangumiUrl(sid), external: true);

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
    final row = rows[_scope.cursor];
    // The focus stays on the page's keys: a screen reader hears which thread the cursor is on from this.
    unawaited(
      SemanticsService.sendAnnouncement(View.of(context), context.displayText(row.subject), Directionality.of(context)),
    );
    final rowContext = _rowKeys[row.tid]?.currentContext;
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
                onPressed: () async {
                  // Opened from this forum's wall: back to it (it reads itself again when the index changed), not
                  // another wall over this page, which would download the whole wall again.
                  if (_backToWall(context, widget.page.fromWall, scope.fid)) return;
                  await context.pushNamed(ScreenPaths.bgmIndexWall, pathParameters: {'fid': '${scope.fid}'});
                },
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
        // The app's page keys: F5 and Ctrl+R read the tab again, N and P turn its page. The web page's own keys (j/k,
        // space, e, Enter, x) are the page's [_onKey], below them, so they come first.
        body: KeyboardPageActions(
          active: ready,
          onRefresh: () => unawaited(scope.load()),
          onNextPage: () => unawaited(_turnPage(scope.page + 1)),
          onPreviousPage: () => unawaited(_turnPage(scope.page - 1)),
          // Focused first, so the keys work from the start; a tap on a control takes the focus from it as usual.
          child: Focus(focusNode: _keys, autofocus: true, onKeyEvent: _onKey, child: _body(context)),
        ),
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
        return bgmIndexFailureView(context, failure, () => unawaited(scope.start()));
      }
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      children: [
        _toolbar(context),
        SizedBox(height: 2, child: scope.loading || scope.writing ? const LinearProgressIndicator() : null),
        Expanded(child: _content(context)),
      ],
    );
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
                style: AppTheme.dropdownStyle(context),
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
      return bgmIndexFailureView(context, failure, () => unawaited(scope.load()));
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
    final pager = _pager(context);
    if (children.isEmpty) {
      return RefreshIndicator(
        onRefresh: scope.load,
        child: pager == null
            ? AppStateView(message: isLog ? tr.emptyLog : tr.empty)
            // An empty page of several (another editor shrank the list meanwhile): the pager stays to leave it.
            : ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  AppStateView(message: isLog ? tr.emptyLog : tr.empty, scrollable: false),
                  pager,
                ],
              ),
      );
    }
    return RefreshIndicator(
      onRefresh: scope.load,
      child: ListView(
        key: PageStorageKey('bgm-edit-list-${scope.tab.name}'),
        controller: _listScroll,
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
              alwaysCheck: MediaQuery.sizeOf(context).width >= bgmIndexEditAlwaysCheckWidth,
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
                turnPageFromPager(pressed: _previous, other: _next, load: () => _turnPage(scope.page - 1)),
              ),
            ),
            Text(tr.pageOf(page: scope.page, pages: pages)),
            IconButton(
              key: const ValueKey('bgm-edit-next'),
              focusNode: _next,
              tooltip: tr.nextPage,
              icon: const Icon(Icons.chevron_right),
              onPressed: () => unawaited(
                turnPageFromPager(pressed: _next, other: _previous, load: () => _turnPage(scope.page + 1)),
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
    return Focus(
      focusNode: _bar,
      child: Material(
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
                // The web page's first action on a selection, on every tab.
                FilledButton(
                  key: const ValueKey('bgm-edit-batch-assign'),
                  onPressed: () => unawaited(_assignSelected(selected)),
                  child: Text(tr.assignBatch),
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
      ),
    );
  }
}

/// Close this editor and the work pages between it and the poster wall [from] below it, when that is the wall of
/// forum [fid]: true when the wall is on top afterwards.
///
/// The wall is found by its route ([BgmIndexFromWall.route]), not by a count of pages or a route name: opened from the
/// wall or from a work page over it, the editor goes down to the same wall, however the wall was opened. Nothing is
/// closed when the wall is no longer below, or when a page between is no work page (one the member may be filling in,
/// not to be closed behind their back): false then, and a wall is opened over the editor instead. `returnToPage` of
/// the app's page stack does not fit: it closes only the pages the app may close on its own, which an editor is not.
bool _backToWall(BuildContext context, BgmIndexFromWall? from, int fid) {
  final wall = from?.route;
  if (from?.fid != fid || wall == null) {
    return false;
  }
  final navigator = Navigator.of(context);
  final pages = navigator.widget.pages;
  // A wall gone (popped or replaced) is no longer among the pages.
  final below = pages.indexWhere((page) => identical(page, wall.settings));
  final at = pages.indexWhere((page) => identical(page, ModalRoute.settingsOf(context)));
  if (below < 0 ||
      at <= below ||
      !pages.sublist(below + 1, at).every((page) => page.name == ScreenPaths.bgmIndexWork)) {
    return false;
  }
  navigator.popUntil((route) => route == wall || route.isFirst);
  return true;
}
