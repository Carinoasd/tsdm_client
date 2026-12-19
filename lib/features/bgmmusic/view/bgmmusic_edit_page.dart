import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/widgets/account_reload_scope.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart' show bgmIndexDataSaver;
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_assign_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_edit_log.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_edit_row.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_edit_scope.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_scope.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_shared.dart';
import 'package:tsdm_client/features/keyboard/utils/focus_through_reload.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/themes/app_themes.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/app_surface.dart';

/// The writes of the editor's list.
enum _Write { best, exclude, requeue, confirm, rematch }

/// Fixing the index of the forum plugin 音乐索引 (`bgmmusic`): the threads by state (unmatched, to confirm, queued,
/// matched, excluded) and the log of changes, with batch actions and undo; the web page's editor (`mod.js`) made for
/// touch: a long press selects, a swipe excludes (restores on the excluded tab), and a bar at the bottom acts on the
/// selection. With a keyboard the web page's keys work too: j/k or the arrows move, space selects, e assigns, Enter
/// takes the best candidate, x excludes or restores.
///
/// Opened from a music wall or a page over it ([fromWall]), its link to the wall goes back down to that wall rather
/// than stacking another one. Built afresh for another account ([AccountReloadScope]): the tab, board and search
/// shown stay; the new account's configuration decides what it may edit. It reads its tab again after its own writes,
/// and whenever the index changed through the app ([bgmMusicChanges]: the assignment page, a release's page, an undo
/// pressed later), at once when it shows, else once it shows again.
class BgmMusicEditPage extends StatefulWidget {
  /// Constructor.
  const BgmMusicEditPage({this.fid, this.tab, this.fromWall, this.repository, this.dataSaver, super.key});

  /// The page of the route [ScreenPaths.bgmMusicEdit] [state] names: the query parameters `fid` and `tab`, and the
  /// extra of a page of the music index that opened it; [repository] and [dataSaver] injected for tests.
  factory BgmMusicEditPage.fromRoute(
    GoRouterState state, {
    BgmMusicModRepository Function()? repository,
    DataSaverMode? dataSaver,
  }) => BgmMusicEditPage(
    fid: int.tryParse(state.uri.queryParameters['fid'] ?? ''),
    tab: state.uri.queryParameters['tab'],
    fromWall: state.extra,
    repository: repository,
    dataSaver: dataSaver,
  );

  /// One board; null for every board the member may edit.
  final int? fid;

  /// The tab to start on (unmatched, doubt, pending, matched, excluded or log); the first for any other.
  final String? tab;

  /// The route's extra: the `BgmMusicIndexSource` of the page that opened the editor, so that its link to the music
  /// wall goes back to the wall it came from ([bgmMusicBackToWall]). Anything else, or nothing: a wall is opened.
  /// Handed on to the pages the editor opens.
  final Object? fromWall;

  /// Injected for tests (called again for another account); the account's network client otherwise.
  final BgmMusicModRepository Function()? repository;

  /// When the covers are held back; the member's setting when null.
  final DataSaverMode? dataSaver;

  @override
  State<BgmMusicEditPage> createState() => _BgmMusicEditPageState();
}

/// What the page shows that stays when it is built afresh for another account.
final class _EditShown {
  _EditShown({required this.tab, required this.fid});

  String? tab;
  int? fid;
  String keyword = '';
}

class _BgmMusicEditPageState extends State<BgmMusicEditPage> {
  late final _EditShown _shown = _EditShown(tab: widget.tab, fid: widget.fid);

  @override
  Widget build(BuildContext context) => AccountReloadScope(
    child: _BgmMusicEditBody(page: widget, shown: _shown),
  );
}

class _BgmMusicEditBody extends StatefulWidget {
  const _BgmMusicEditBody({required this.page, required this.shown});

  final BgmMusicEditPage page;

  final _EditShown shown;

  @override
  State<_BgmMusicEditBody> createState() => _BgmMusicEditBodyState();
}

class _BgmMusicEditBodyState extends State<_BgmMusicEditBody> with SingleTickerProviderStateMixin {
  late final BgmMusicEditScope _scope = BgmMusicEditScope(
    repository: bgmMusicModRepositoryOf(widget.page.repository),
    tab: BgmMusicEditTab.byName(widget.shown.tab) ?? BgmMusicEditTab.unmatched,
    fid: widget.shown.fid,
    keyword: widget.shown.keyword,
  );
  late final TabController _tabs = TabController(
    length: BgmMusicEditTab.values.length,
    initialIndex: _scope.tab.index,
    vsync: this,
  );
  late final TextEditingController _search = TextEditingController(text: widget.shown.keyword);
  late final DataSaverMode _dataSaver = widget.page.dataSaver ?? bgmIndexDataSaver();
  final FocusNode _keys = FocusNode(debugLabel: 'BgmMusicEditPage.keys');

  /// The search field: once it lets the focus go (a search sent, a click elsewhere on a desktop) the page's keys take
  /// it back, as the web page's keys work again as soon as its input is left.
  final FocusNode _searchFocus = FocusNode(debugLabel: 'BgmMusicEditPage.search');
  final FocusNode _previous = FocusNode(debugLabel: 'BgmMusicEditPage.previous');
  final FocusNode _next = FocusNode(debugLabel: 'BgmMusicEditPage.next');

  /// Holds the selection bar: whether one of its buttons has the focus.
  final FocusNode _bar = FocusNode(debugLabel: 'BgmMusicEditPage.bar', canRequestFocus: false, skipTraversal: true);

  /// The list of the tab: another page, board or search starts at its top.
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
    _searchFocus.addListener(_searchFocusChanged);
    bgmMusicChanges.addListener(_onIndexChanged);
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

  /// The index changed through this app ([bgmMusicChanges]): a write of the assignment page or of a release's page,
  /// an undo pressed in a message or in the log, another page's write. The tab is read again now when the page shows,
  /// else once it shows again. The page's own writes read it again themselves.
  void _onIndexChanged() {
    if (!mounted || _scope.writing || _scope.conf == null) return;
    if (ModalRoute.isCurrentOf(context) ?? true) {
      unawaited(_reload());
    } else {
      _stale = true;
    }
  }

  @override
  void dispose() {
    bgmMusicChanges.removeListener(_onIndexChanged);
    _scope.removeListener(_remember);
    _tabs
      ..removeListener(_tabChanged)
      ..dispose();
    _search.dispose();
    _keys.dispose();
    _searchFocus
      ..removeListener(_searchFocusChanged)
      ..dispose();
    _previous.dispose();
    _next.dispose();
    _bar.dispose();
    _listScroll.dispose();
    _scope.dispose();
    super.dispose();
  }

  void _tabChanged() {
    final next = BgmMusicEditTab.values[_tabs.index];
    if (next != _scope.tab) {
      unawaited(_scope.setTab(next));
    }
  }

  /// Load the tab again after a change of the index; the focus of a control the new rows may take away falls to the
  /// page's keys. The doubt count read before goes at once: a tab the member opens before the answer comes would keep
  /// it otherwise.
  Future<void> _reload() async {
    if (_scope.disposed) return;
    forgetEarlierFocus();
    _scope.forgetDoubt();
    await _scope.load();
    _keepKeys();
  }

  /// The search field lost the focus: a search sent with the keyboard or a click outside it (on a desktop) leaves the
  /// focus on the route, above the page's keys; they take it back. A control that took it keeps it ([_keepKeys]).
  void _searchFocusChanged() {
    if (!_searchFocus.hasFocus) _keepKeys();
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

  /// Bring the list back to its top: what it lists changed (another page, board or search).
  void _toTop() {
    if (mounted && _listScroll.hasClients) _listScroll.jumpTo(0);
  }

  /// Show page [page] of the tab from its top (the web page scrolls to the list's top): the pager sits under the
  /// rows, and the new page's first rows would be out of view. A reload of the same page keeps its place.
  Future<void> _turnPage(int page) async {
    await _scope.setPage(page);
    _toTop();
  }

  Future<void> _setForum(int fid) async {
    await _scope.setForum(fid);
    _toTop();
  }

  Future<void> _searchFor(String text) async {
    await _scope.search(text);
    _toTop();
  }

  /// Send [write] for threads [tids] once, tell what it came to with its undo, and read the tab again.
  Future<void> _write(_Write write, List<int> tids) async {
    final scope = _scope;
    if (tids.isEmpty) return;
    final t = context.t;
    final tr = t.bgmMusic.edit;
    if (scope.writing) {
      // One write at a time: a second swipe or press springs back; say so, or it looks done.
      bgmMusicTell(tr.busyWriting);
      return;
    }
    scope.writing = true;
    final changesBefore = bgmMusicChanges.value;
    final repository = scope.repository;
    var reload = true;
    try {
      final result = await switch (write) {
        _Write.best => repository.best(tids),
        _Write.exclude => repository.exclude(tids),
        _Write.requeue => repository.requeue(tids),
        _Write.confirm => repository.confirm(tids),
        // The plugin matches one thread a call.
        _Write.rematch => repository.rematch(tids.first),
      };
      if (!scope.disposed) {
        // The bar goes with the selection: a focused button of it hands the focus to the page's keys first.
        if (_bar.hasFocus) _keys.requestFocus();
        scope.cancelSelection();
      }
      final actions = t.bgmMusic.actions;
      final message = switch (write) {
        // The answer of a rematch counts no thread: it tells whether releases were found (`mod.js` `act`).
        _Write.rematch => switch ((result.sids.isNotEmpty ? tr.rematchFound : tr.rematchNone, result.limited)) {
          (final text, true) => t.general.withNote(text: text, note: tr.rematchLimited),
          (final text, false) => text,
        },
        // No thread had a candidate the plugin could fetch: nothing changed, which "0 threads" would not say.
        _Write.best when result.count == 0 => tr.bestNone,
        _Write.best => t.bgmMusic.writes.done(action: actions.best, n: result.count),
        _Write.exclude => t.bgmMusic.writes.done(action: actions.exclude, n: result.count),
        _Write.requeue => t.bgmMusic.writes.done(action: actions.requeue, n: result.count),
        _Write.confirm => t.bgmMusic.writes.done(action: actions.confirm, n: result.count),
      };
      bgmMusicTellWrite(
        t: t,
        message: message,
        // Nothing was taken: there is nothing to undo.
        batch: write == _Write.best && result.count == 0 ? 0 : result.batch,
        repository: repository,
        // An undo that changed the index makes the page read the tab again ([_onIndexChanged]), now or once it shows.
      );
    } on IdentityChangedException {
      // The page is built afresh for the new account; say what came of this write rather than nothing.
      bgmMusicTellAccountChanged(t, changesBefore: changesBefore);
      reload = false;
    } on BgmMusicException catch (e) {
      bgmMusicTell(bgmMusicFailureText(t, e, write: true));
      // Refused: nothing changed. Without an answer it may have: the list shows what is there now.
      reload = bgmMusicOutcomeUnknown(e);
    } finally {
      scope.writing = false;
    }
    if (reload) await _reload();
  }

  /// Undo [batch] of the log once (a second press while it is on its way is ignored) and tell what it came to. While
  /// it is on its way (a large batch takes the plugin a while) the page shows it is busy and the button spins.
  Future<void> _undo(Translations t, int batch) async {
    if (_undoing.contains(batch)) return;
    setState(() => _undoing.add(batch));
    try {
      // An undo that changed the index makes the page read the tab again ([_onIndexChanged]); while rows are left the
      // message keeps its undo, which undoes the same batch again.
      await bgmMusicUndo(t: t, repository: _scope.repository, batch: batch);
    } finally {
      if (mounted) {
        setState(() => _undoing.remove(batch));
      } else {
        _undoing.remove(batch);
      }
    }
  }

  /// End selecting from the bar: the bar goes with the button that has the focus, so the page takes it first (else
  /// it falls back to the app bar, where the next Enter would press whatever is there).
  void _endSelection() {
    _keys.requestFocus();
    _scope.cancelSelection();
  }

  /// Leave for another page: a search field that kept the focus would bring the on-screen keyboard back on return.
  void _releaseTyping() {
    final focused = FocusManager.instance.primaryFocus;
    final focusedContext = focused?.context;
    if (focused != null && focusedContext != null && isInTextInput(focusedContext)) _keys.requestFocus();
  }

  /// Assign the thread of [row]; the page goes on with the rows after it (`mod.js` `D.open` with `idx`: Skip, and the
  /// next row after a save or an exclude).
  Future<void> _assign(BgmMusicModRow row) async {
    final rows = _scope.rows;
    final index = rows.indexWhere((r) => r.tid == row.tid);
    _releaseTyping();
    final before = bgmMusicChanges.value;
    final result = await context.pushNamed<Object?>(
      ScreenPaths.bgmMusicAssign,
      pathParameters: {'tid': '${row.tid}'},
      queryParameters: BgmMusicAssignPage.routeQuery(
        fid: row.fid,
        next: [if (index >= 0) ...rows.skip(index + 1).map((r) => r.tid)],
      ),
      extra: widget.page.fromWall,
    );
    await _afterAssign(result, before: before);
  }

  /// Assign the threads selected together (`mod.js` 「指定发行…」 on a selection): the search starts with what the
  /// plugin read from the first selected row's title, "title artist". The selection ends once back after a write (the
  /// page closes with `true`); left without one, it stays, as the web page keeps its selection when its dialog closes.
  Future<void> _assignSelected(List<BgmMusicModRow> selected) async {
    if (selected.isEmpty) return;
    final first = selected.first;
    _releaseTyping();
    final before = bgmMusicChanges.value;
    final result = await context.pushNamed<Object?>(
      ScreenPaths.bgmMusicAssign,
      pathParameters: {'tid': '${first.tid}'},
      queryParameters: BgmMusicAssignPage.routeQuery(
        fid: selected.every((r) => r.fid == first.fid) ? first.fid : null,
        tids: [for (final r in selected) r.tid],
        query: first.query,
      ),
      extra: widget.page.fromWall,
    );
    if (!mounted) return;
    if (result == true) _endSelection();
    await _afterAssign(result, before: before);
  }

  /// Back from the assignment page with [result]: `true` says something was written there. A write that went through
  /// the app's repository moved [bgmMusicChanges] (it stood at [before] when the page was opened) and the tab is read
  /// again for it already ([_onIndexChanged]); a page that only says so is believed too.
  Future<void> _afterAssign(Object? result, {required int before}) async {
    if (!mounted || result != true || bgmMusicChanges.value != before) return;
    await _reload();
  }

  Future<void> _openThread(int tid) async {
    _releaseTyping();
    await context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': '$tid'});
  }

  /// The editor's page of release [item] a row is linked to, for the board shown.
  Future<void> _openRelease(BgmMusicItem item) async {
    _releaseTyping();
    await context.pushNamed<Object?>(
      ScreenPaths.bgmMusicReleaseEdit,
      pathParameters: {'sid': '${item.sid}'},
      queryParameters: {if (_scope.fid != 0) 'fid': '${_scope.fid}'},
      extra: widget.page.fromWall,
    );
    // What was written there makes the page read its tab again once it shows ([_onIndexChanged]).
  }

  /// The page the plugin gives for a look at candidate [item] (Bangumi, a store), outside the app.
  Future<void> _openCandidate(BgmMusicItem item) async {
    final link = item.openLink;
    if (link.isEmpty) return;
    _releaseTyping();
    await context.dispatchAsUrl(link, external: true);
  }

  /// The music wall: back down to the one the editor was opened from, else one of the board shown (every music board
  /// when all the member's boards are shown).
  Future<void> _openWall() async {
    _releaseTyping();
    // Back to the wall it came from (it reads itself again when the index changed), not another wall over this page,
    // which would download the whole index again.
    if (bgmMusicBackToWall(context, widget.page.fromWall)) return;
    await context.pushNamed(
      ScreenPaths.bgmMusicWall,
      queryParameters: {if (_scope.fid != 0) 'fid': '${_scope.fid}'},
    );
  }

  /// The web page's keys (`mod.js` keydown), only while no text input has the focus and not on the log. Space and
  /// Enter and the arrows only while the page itself has the focus: on a button they are the button's own keys.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (!keyboardShortcutsEnabled ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed ||
        _scope.tab == BgmMusicEditTab.log) {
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
      final excluded = _scope.tab == BgmMusicEditTab.excluded;
      // A thread the plugin skipped would be skipped again from the queue: x does nothing on it (`mod.js`), its
      // button matches it again instead.
      if (!(excluded && row.status == BgmMusicModRow.statusSkipped)) {
        unawaited(_write(excluded ? _Write.requeue : _Write.exclude, [row.tid]));
      }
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
      final tr = context.t.bgmMusic.edit;
      final scope = _scope;
      final ready = scope.conf != null && !scope.noEditor;
      return Scaffold(
        appBar: AppBar(
          title: Text(tr.title),
          actions: [
            if (ready)
              IconButton(
                key: const ValueKey('bgmmusic-edit-wall'),
                tooltip: tr.openWall,
                icon: const Icon(Icons.library_music_outlined),
                onPressed: () => unawaited(_openWall()),
              ),
            if (ready)
              IconButton(
                key: const ValueKey('bgmmusic-edit-refresh'),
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
                  tabs: [for (final tab in BgmMusicEditTab.values) _tab(context, tab)],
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
        bottomNavigationBar: ready && scope.selecting && scope.tab != BgmMusicEditTab.log
            ? _selectionBar(context)
            : null,
      );
    },
  );

  Widget _tab(BuildContext context, BgmMusicEditTab tab) {
    final tr = context.t.bgmMusic.edit.tabs;
    final name = switch (tab) {
      BgmMusicEditTab.unmatched => tr.unmatched,
      BgmMusicEditTab.doubt => tr.doubt,
      BgmMusicEditTab.pending => tr.pending,
      BgmMusicEditTab.matched => tr.matched,
      BgmMusicEditTab.excluded => tr.excluded,
      BgmMusicEditTab.log => tr.log,
    };
    final count = tab.list == null ? null : _scope.counts[tab.name];
    if (count == null) {
      return Tab(key: ValueKey('bgmmusic-edit-tab-${tab.name}'), text: name);
    }
    return Tab(
      key: ValueKey('bgmmusic-edit-tab-${tab.name}'),
      child: Semantics(
        label: context.t.bgmMusic.edit.tabCount(tab: name, n: count),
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
    final scope = _scope;
    if (scope.noEditor) {
      return bgmMusicNoEditorView(context, onRetry: scope.loading ? null : () => unawaited(scope.start()));
    }
    if (scope.conf == null) {
      if (scope.failure case final failure?) {
        return bgmMusicFailureView(context, failure, () => unawaited(scope.start()));
      }
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      children: [
        // The log is of every board and takes no search (the plugin reads its page only): controls that would do
        // nothing there are not shown.
        if (scope.tab != BgmMusicEditTab.log) _toolbar(context),
        SizedBox(
          height: 2,
          child: scope.loading || scope.writing || _undoing.isNotEmpty ? const LinearProgressIndicator() : null,
        ),
        if (scope.stale) _staleNote(context, scope.failure!),
        Expanded(child: _content(context)),
      ],
    );
  }

  /// The note over a list that could not be read again: what is shown stays, with why and a retry.
  Widget _staleNote(BuildContext context, Object failure) {
    final t = context.t;
    final colorScheme = Theme.of(context).colorScheme;
    final why = failure is BgmMusicException ? bgmMusicFailureText(t, failure) : null;
    return Material(
      key: const ValueKey('bgmmusic-edit-stale'),
      color: colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                why == null || why == t.bgmMusic.errors.failed
                    ? t.bgmMusic.edit.reloadFailed
                    : t.general.withNote(text: t.bgmMusic.edit.reloadFailed, note: why),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colorScheme.onErrorContainer),
              ),
            ),
            TextButton(
              key: const ValueKey('bgmmusic-edit-stale-retry'),
              onPressed: () => unawaited(_scope.load()),
              child: Text(t.general.retry),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolbar(BuildContext context) {
    final tr = context.t.bgmMusic.edit;
    final scope = _scope;
    final forums = scope.conf?.forums ?? const <BgmMusicForum>[];
    return Container(
      // Over the rows' start edge in a wide window too, not in the middle of it.
      width: double.infinity,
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
                key: const ValueKey('bgmmusic-edit-forum'),
                value: scope.fid,
                onChanged: (value) => unawaited(_setForum(value ?? 0)),
                items: [
                  if (scope.severalForums) DropdownMenuItem(value: 0, child: Text(tr.allForums)),
                  for (final forum in forums)
                    DropdownMenuItem(
                      value: forum.fid,
                      child: ConstrainedBox(
                        // A long board name is cut rather than pushing the selector off a phone's screen.
                        constraints: const BoxConstraints(maxWidth: 240),
                        child: Text(context.displayText(forum.name), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                ],
              ),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: TextField(
              key: const ValueKey('bgmmusic-edit-search'),
              controller: _search,
              focusNode: _searchFocus,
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
                          key: const ValueKey('bgmmusic-edit-clear-search'),
                          tooltip: tr.clearSearch,
                          icon: const Icon(Icons.clear_outlined),
                          onPressed: () {
                            _search.clear();
                            unawaited(_searchFor(''));
                          },
                        ),
                ),
              ),
              onSubmitted: (text) => unawaited(_searchFor(text)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final tr = context.t.bgmMusic.edit;
    final scope = _scope;
    final isLog = scope.tab == BgmMusicEditTab.log;
    if ((isLog ? scope.log : scope.list) == null) {
      if (scope.failure case final failure?) {
        return bgmMusicFailureView(context, failure, () => unawaited(scope.load()));
      }
      return const Center(child: CircularProgressIndicator());
    }
    final children = <Widget>[];
    if (isLog) {
      final admin = scope.conf?.admin ?? false;
      final t = context.t;
      for (final entry in scope.log!.rows) {
        children.add(
          BgmMusicEditLogEntry(
            key: ValueKey('bgmmusic-edit-log-${entry.batch}'),
            entry: entry,
            admin: admin,
            undoing: _undoing.contains(entry.batch),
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
        key: PageStorageKey('bgmmusic-edit-list-${scope.tab.name}'),
        controller: _listScroll,
        physics: const AlwaysScrollableScrollPhysics(),
        children: [...children, ?pager],
      ),
    );
  }

  Widget _row(BuildContext context, BgmMusicModRow row, int index) {
    final scope = _scope;
    final tab = scope.tab;
    final colorScheme = Theme.of(context).colorScheme;
    final restore = tab == BgmMusicEditTab.excluded;
    // A thread the plugin skipped is not put back in the queue (it would be skipped again): no swipe for it, as the
    // web page's x key does nothing there; its button matches it again.
    final swipes = !(restore && row.status == BgmMusicModRow.statusSkipped);
    final write = restore ? _Write.requeue : _Write.exclude;
    final label = restore ? context.t.bgmMusic.edit.restoreRow : context.t.bgmMusic.actions.exclude;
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
      key: ValueKey('bgmmusic-edit-row-${row.tid}'),
      direction: swipes ? DismissDirection.horizontal : DismissDirection.none,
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
            BgmMusicEditRow(
              row: row,
              tab: tab,
              showForum: scope.severalForums,
              selecting: scope.selecting,
              selected: scope.selected.contains(row.tid),
              current: scope.cursor == index,
              dataSaver: _dataSaver,
              alwaysCheck: MediaQuery.sizeOf(context).width >= bgmMusicEditAlwaysCheckWidth,
              onToggle: () => scope.toggle(row.tid),
              // A click on the row (not on a link or a button of it) puts the cursor there (`mod.js` `L.focus(i)`).
              onPoint: () => _moveCursor(index),
              onOpenThread: () => unawaited(_openThread(row.tid)),
              onOpenRelease: (item) => unawaited(_openRelease(item)),
              onOpenCandidate: (item) => unawaited(_openCandidate(item)),
              onAssign: () => unawaited(_assign(row)),
              onConfirm: () => unawaited(_write(_Write.confirm, [row.tid])),
              onExclude: () => unawaited(_write(_Write.exclude, [row.tid])),
              onRequeue: () => unawaited(_write(_Write.requeue, [row.tid])),
              onRematch: () => unawaited(_write(_Write.rematch, [row.tid])),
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
    final tr = context.t.bgmMusic.edit;
    final total = scope.tab == BgmMusicEditTab.log ? null : scope.list?.total;
    if (pages < 2 && total == null) return null;
    // The buttons stay on at the ends (a press there does nothing): one that turned off would drop the focus of a
    // keyboard that just turned the page.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (pages > 1) ...[
            IconButton(
              key: const ValueKey('bgmmusic-edit-previous'),
              focusNode: _previous,
              tooltip: tr.previousPage,
              icon: const Icon(Icons.chevron_left),
              onPressed: () => unawaited(
                turnPageFromPager(pressed: _previous, other: _next, load: () => _turnPage(scope.page - 1)),
              ),
            ),
            Text(
              tr.pageOf(page: scope.page, pages: pages),
              key: const ValueKey('bgmmusic-edit-page'),
            ),
            IconButton(
              key: const ValueKey('bgmmusic-edit-next'),
              focusNode: _next,
              tooltip: tr.nextPage,
              icon: const Icon(Icons.chevron_right),
              onPressed: () => unawaited(
                turnPageFromPager(pressed: _next, other: _previous, load: () => _turnPage(scope.page + 1)),
              ),
            ),
            const SizedBox(width: 12),
          ],
          if (total != null) Text(tr.total(n: total), key: const ValueKey('bgmmusic-edit-total')),
        ],
      ),
    );
  }

  Widget _selectionBar(BuildContext context) {
    final t = context.t.bgmMusic;
    final tr = t.edit;
    final scope = _scope;
    final tab = scope.tab;
    final selected = scope.rows.where((r) => scope.selected.contains(r.tid)).toList();
    final tids = [for (final r in selected) r.tid];
    // Only a thread with a best candidate and no release yet takes its best candidate.
    final bestTids = [
      for (final r in selected)
        if (r.best != null && r.links.isEmpty) r.tid,
    ];
    // Not a BottomAppBar: its fixed height would cut the second line the actions take on a narrow phone.
    return Focus(
      focusNode: _bar,
      child: Material(
        key: const ValueKey('bgmmusic-edit-selection-bar'),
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
                  key: const ValueKey('bgmmusic-edit-cancel-selection'),
                  tooltip: tr.cancelSelection,
                  icon: const Icon(Icons.close),
                  onPressed: _endSelection,
                ),
                Text(tr.selected(n: tids.length), key: const ValueKey('bgmmusic-edit-selected')),
                IconButton(
                  key: const ValueKey('bgmmusic-edit-select-all'),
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
                  key: const ValueKey('bgmmusic-edit-batch-assign'),
                  onPressed: () => unawaited(_assignSelected(selected)),
                  child: Text(tr.assignBatch),
                ),
                if ((tab == BgmMusicEditTab.unmatched || tab == BgmMusicEditTab.pending) && bestTids.isNotEmpty)
                  FilledButton.tonal(
                    key: const ValueKey('bgmmusic-edit-batch-best'),
                    onPressed: () => unawaited(_write(_Write.best, bestTids)),
                    child: Text(t.actions.best),
                  ),
                if (tab == BgmMusicEditTab.doubt)
                  FilledButton.tonal(
                    key: const ValueKey('bgmmusic-edit-batch-confirm'),
                    onPressed: () => unawaited(_write(_Write.confirm, tids)),
                    child: Text(t.actions.confirm),
                  ),
                // On the excluded tab the selection is put back in the queue whatever it holds, a skipped thread
                // too (`mod.js` `L.drawBulk`).
                if (tab == BgmMusicEditTab.excluded)
                  FilledButton.tonal(
                    key: const ValueKey('bgmmusic-edit-batch-requeue'),
                    onPressed: () => unawaited(_write(_Write.requeue, tids)),
                    child: Text(tr.restoreBatch),
                  )
                else
                  FilledButton.tonal(
                    key: const ValueKey('bgmmusic-edit-batch-exclude'),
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
