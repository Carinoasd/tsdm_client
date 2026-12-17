import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';

/// The tabs of the index editor, in the order of the web page (`mod.js` `TABS`): the five lists of threads, then the
/// log.
enum BgmIndexEditTab {
  /// No match found.
  unmatched(BgmIndexTab.unmatched),

  /// Automatic matches the plugin doubts.
  doubt(BgmIndexTab.doubt),

  /// Waiting for the plugin's matching.
  pending(BgmIndexTab.pending),

  /// Matched.
  matched(BgmIndexTab.matched),

  /// Excluded.
  excluded(BgmIndexTab.excluded),

  /// The log of operations.
  log(null)
  ;

  const BgmIndexEditTab(this.list);

  /// The list of the plugin this tab shows, null for the log.
  final BgmIndexTab? list;

  /// The tab named [name] (the route's `tab`, the plugin's names; `queued` is taken for [pending], the name the
  /// skeleton documented), null for any other.
  static BgmIndexEditTab? byName(String? name) => switch (name) {
    null => null,
    'queued' => pending,
    _ => values.where((e) => e.name == name).firstOrNull,
  };
}

/// The state of the index editor's page: the editor's configuration, the tab, forum, search and page shown, what was
/// read for them, and the threads selected.
///
/// Every load bumps a generation: an answer to an older load (the member switched tabs meanwhile) is dropped. An
/// answer that came for another account ([IdentityChangedException]) is dropped quietly.
final class BgmIndexEditScope extends ChangeNotifier {
  /// Constructor.
  BgmIndexEditScope({required this.repository, required this.tab, required int? fid}) : _routeFid = fid;

  /// The plugin.
  final BgmIndexRepository repository;

  final int? _routeFid;

  /// The configuration, null until read (and when the member is no editor: see [notEditor]).
  BgmIndexEditorConf? conf;

  /// Whether the editor's page said the member may edit nothing.
  bool notEditor = false;

  /// Why the last load failed (a [BgmIndexException] or another exception), null when it did not.
  Object? failure;

  /// Whether a load is on its way.
  bool loading = false;

  /// The tab shown.
  BgmIndexEditTab tab;

  /// The forum shown, 0 for every forum the member may edit.
  int fid = 0;

  /// The search submitted, empty for none.
  String keyword = '';

  /// The page shown, from 1.
  int page = 1;

  /// The threads of the tab's page, null before it is read and on the log tab.
  BgmIndexModList? list;

  /// The log's page, null before it is read and on the other tabs.
  BgmIndexModLog? log;

  /// The threads of each tab, by the plugin's names. `doubt` is known only from an answer of the doubt tab, as the
  /// web page does: the plugin does not count it with the others.
  Map<String, int> counts = const {};

  /// The forum and the search words the doubt count in [counts] was read for; null when there is none.
  (int, String)? _doubtOf;

  /// The threads selected (on this tab and page).
  final Set<int> selected = {};

  /// Whether the rows show their check boxes (started with a long press).
  bool selecting = false;

  /// The row the keyboard points at, -1 for none.
  int cursor = -1;

  /// A write is on its way: a second one is ignored meanwhile (buttons stay on, so a focused one keeps its focus), and
  /// the page shows it is busy.
  bool get writing => _writing;
  set writing(bool value) {
    if (_writing == value) return;
    _writing = value;
    _notify();
  }

  bool _writing = false;

  int _generation = 0;

  bool _disposed = false;

  /// Whether the page was closed.
  bool get disposed => _disposed;

  /// Whether there is more than one forum: the rows name their forum then, and the selector offers all of them.
  bool get severalForums => (conf?.forums.length ?? 0) > 1;

  /// The pages of the shown tab.
  int get pages {
    final (total, per) = switch ((list, log)) {
      (final BgmIndexModList l, _) when tab != BgmIndexEditTab.log => (l.total, l.perPage),
      (_, final BgmIndexModLog l) when tab == BgmIndexEditTab.log => (l.total, l.perPage),
      _ => (0, 30),
    };
    return per <= 0 ? 1 : (total + per - 1) ~/ per;
  }

  /// The rows of the shown list, empty on the log tab or before it is read.
  List<BgmIndexModRow> get rows => tab == BgmIndexEditTab.log ? const [] : list?.rows ?? const [];

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Read the configuration, then the tab.
  Future<void> start() async {
    final generation = ++_generation;
    loading = true;
    failure = null;
    notEditor = false;
    _notify();
    try {
      final read = await repository.editorConf();
      if (_disposed || generation != _generation) return;
      if (read == null) {
        notEditor = true;
        loading = false;
        _notify();
        return;
      }
      conf = read;
      final forums = read.forums.map((e) => e.fid).toSet();
      // The route's forum when the member may edit it; else all of them, or the only one there is.
      fid = switch (_routeFid) {
        final f? when forums.contains(f) => f,
        _ when forums.length == 1 => forums.first,
        _ => 0,
      };
    } on IdentityChangedException {
      // Another account's answer: dropped without a word (the page belongs to the account that opened it).
      if (!_disposed && generation == _generation) {
        loading = false;
        _notify();
      }
      return;
    } on Exception catch (e) {
      if (_disposed || generation != _generation) return;
      failure = e;
      loading = false;
      _notify();
      return;
    }
    await load();
  }

  /// Read the shown tab's page again, keeping what is shown until the answer comes. [changed] after a write: a doubt
  /// count read before it is dropped then.
  ///
  /// A page past the end (the writes emptied the last page, or another editor shrank the list) is read again as the
  /// last page there is, once: else the tab would say it has no threads while its count says otherwise, with no pager
  /// to leave it (the plugin answers such a page with no rows and the smaller total).
  Future<void> load({bool changed = false}) => _load(changed: changed, clamped: false);

  /// The last page of [total] items by [perPage], from 1.
  static int _lastPage(int total, int perPage) => perPage <= 0 || total <= 0 ? 1 : (total + perPage - 1) ~/ perPage;

  Future<void> _load({required bool changed, required bool clamped}) async {
    if (conf == null) {
      return start();
    }
    final generation = ++_generation;
    loading = true;
    failure = null;
    _notify();
    try {
      if (tab.list case final listTab?) {
        final read = await repository.list(
          listTab,
          fid: fid == 0 ? null : fid,
          page: page,
          kw: keyword.isEmpty ? null : keyword,
        );
        if (_disposed || generation != _generation) return;
        if (read.rows.isEmpty && !clamped && page > _lastPage(read.total, read.perPage)) {
          page = _lastPage(read.total, read.perPage);
          return _load(changed: changed, clamped: true);
        }
        list = read;
        log = null;
        // The plugin does not count the doubtful matches; the doubt tab's total is their number. Elsewhere the last
        // one known is kept while it still counts the same threads: read for this forum and these search words, and
        // no write since (the web page drops it on every other tab).
        final int? doubt;
        if (tab == BgmIndexEditTab.doubt) {
          doubt = read.total;
          _doubtOf = (fid, keyword);
        } else {
          doubt = !changed && _doubtOf == (fid, keyword) ? counts['doubt'] : null;
          if (doubt == null) _doubtOf = null;
        }
        counts = {...read.counts, 'doubt': ?doubt};
        // A selection holds only rows still shown, and ends with none left (as the last one taken off ends it).
        final tids = read.rows.map((e) => e.tid).toSet();
        selected.removeWhere((e) => !tids.contains(e));
        if (selected.isEmpty) selecting = false;
        cursor = cursor >= read.rows.length ? read.rows.length - 1 : cursor;
      } else {
        final read = await repository.log(page: page);
        if (_disposed || generation != _generation) return;
        if (read.rows.isEmpty && !clamped && page > _lastPage(read.total, read.perPage)) {
          page = _lastPage(read.total, read.perPage);
          return _load(changed: changed, clamped: true);
        }
        log = read;
        list = null;
        selected.clear();
        cursor = -1;
      }
    } on IdentityChangedException {
      // Another account's answer: dropped without a word (the page belongs to the account that opened it).
      if (!_disposed && generation == _generation) {
        loading = false;
        _notify();
      }
      return;
    } on Exception catch (e) {
      if (_disposed || generation != _generation) return;
      failure = e;
    }
    loading = false;
    _notify();
  }

  /// Show tab [next] from its first page.
  Future<void> setTab(BgmIndexEditTab next) async {
    if (next == tab) return;
    tab = next;
    page = 1;
    _clearSelection();
    list = null;
    log = null;
    await load();
  }

  /// Show forum [next] (0 for all) from the first page.
  Future<void> setForum(int next) async {
    if (next == fid) return;
    fid = next;
    page = 1;
    _clearSelection();
    await load();
  }

  /// Search [text] (a title, or a thread id), from the first page; empty shows every thread again.
  Future<void> search(String text) async {
    keyword = text.trim();
    page = 1;
    _clearSelection();
    await load();
  }

  /// Show page [next].
  Future<void> setPage(int next) async {
    if (next < 1 || next > pages || next == page) return;
    page = next;
    _clearSelection();
    await load();
  }

  void _clearSelection() {
    selected.clear();
    selecting = false;
    cursor = -1;
  }

  /// Start or end selecting with [tid], or add or take it from the selection; selecting ends with the last one.
  void toggle(int tid) {
    selecting = true;
    if (!selected.remove(tid)) {
      selected.add(tid);
    }
    if (selected.isEmpty) {
      selecting = false;
    }
    _notify();
  }

  /// Select every row of the page, or none when all are.
  void toggleAll() {
    final tids = rows.map((e) => e.tid);
    if (tids.every(selected.contains)) {
      selected.clear();
      selecting = false;
    } else {
      selected.addAll(tids);
      selecting = true;
    }
    _notify();
  }

  /// End selecting.
  void cancelSelection() {
    selected.clear();
    selecting = false;
    _notify();
  }

  /// Point the keyboard's cursor at row [index] (kept within the rows).
  void moveCursor(int index) {
    if (rows.isEmpty) return;
    cursor = index.clamp(0, rows.length - 1);
    _notify();
  }
}
