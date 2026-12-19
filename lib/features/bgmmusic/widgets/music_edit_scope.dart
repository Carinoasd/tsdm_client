import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';

/// The tabs of the music index's editor, in the order of the web page (`mod.js` `TABS`): the five lists of threads,
/// then the log.
enum BgmMusicEditTab {
  /// No match found.
  unmatched(BgmMusicTab.unmatched),

  /// Automatic matches the plugin doubts.
  doubt(BgmMusicTab.doubt),

  /// Waiting for the plugin's matching.
  pending(BgmMusicTab.pending),

  /// Matched.
  matched(BgmMusicTab.matched),

  /// Skipped by the plugin or excluded by an editor.
  excluded(BgmMusicTab.excluded),

  /// The log of operations.
  log(null)
  ;

  const BgmMusicEditTab(this.list);

  /// The list of the plugin this tab shows, null for the log.
  final BgmMusicTab? list;

  /// The tab named [name] (the route's `tab`, the plugin's names), null for any other: the page then starts on the
  /// first one, as the web page does (`mod.js` `L.tab`).
  static BgmMusicEditTab? byName(String? name) => values.where((e) => e.name == name).firstOrNull;
}

/// The state of the music editor's page: the editor's configuration, the tab, board, search and page shown, what was
/// read for them, and the threads selected.
///
/// Every load bumps a generation: an answer to an older load (the member switched tabs meanwhile) is dropped. A load
/// refused because the account changed ([IdentityChangedException]) is a failure: the page is built afresh for the
/// new account, and meanwhile (a page under another one) it shows no endless spinner.
final class BgmMusicEditScope extends ChangeNotifier {
  /// Constructor.
  BgmMusicEditScope({required this.repository, required this.tab, required int? fid, this.keyword = ''})
    : _routeFid = fid;

  /// The plugin's editor.
  final BgmMusicModRepository repository;

  final int? _routeFid;

  /// The configuration, null until read (and when there is none: see [noEditor]).
  BgmMusicEditorConf? conf;

  /// Whether the editor's page had no configuration: the member edits no music board, is not logged in, or the forum
  /// has not finished updating the plugin (the three cannot be told apart).
  bool noEditor = false;

  /// Why the last load failed (a `BgmMusicException` or another exception), null when it did not.
  Object? failure;

  /// Whether a load is on its way.
  bool loading = false;

  /// The tab shown.
  BgmMusicEditTab tab;

  /// The board shown, 0 for every board the member may edit.
  int fid = 0;

  /// The search submitted, empty for none.
  String keyword;

  /// The page shown, from 1.
  int page = 1;

  /// The threads of the tab's page, null before it is read and on the log tab.
  BgmMusicModList? list;

  /// The log's page, null before it is read and on the other tabs.
  BgmMusicModLog? log;

  /// The threads of each tab, by the plugin's names. `doubt` is known only from an answer of the doubt tab, as the
  /// web page does (`mod.js` `L.load`): the plugin does not count it with the others.
  Map<String, int> counts = const {};

  /// The board and the search words the doubt count in [counts] was read for; null when there is none.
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

  /// Whether there is more than one board: the rows name their board then, and the selector offers all of them.
  bool get severalForums => (conf?.forums.length ?? 0) > 1;

  /// Whether what is shown is older than the last load, which failed: the list stays with a note ([failure]).
  bool get stale => failure != null && (tab == BgmMusicEditTab.log ? log : list) != null;

  /// The pages of the shown tab.
  int get pages {
    final (total, per) = switch ((list, log)) {
      (final BgmMusicModList l, _) when tab != BgmMusicEditTab.log => (l.total, l.perPage),
      (_, final BgmMusicModLog l) when tab == BgmMusicEditTab.log => (l.total, l.perPage),
      _ => (0, 30),
    };
    return _lastPage(total, per);
  }

  /// The rows of the shown list, empty on the log tab or before it is read.
  List<BgmMusicModRow> get rows => tab == BgmMusicEditTab.log ? const [] : list?.rows ?? const [];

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
    noEditor = false;
    _notify();
    try {
      final read = await repository.editorConf();
      if (_disposed || generation != _generation) return;
      if (read == null) {
        noEditor = true;
        loading = false;
        _notify();
        return;
      }
      conf = read;
      final forums = read.forums.map((e) => e.fid).toSet();
      // The route's board when the member may edit it; else all of them, or the only one there is.
      fid = switch (_routeFid) {
        final f? when forums.contains(f) => f,
        _ when forums.length == 1 => forums.first,
        _ => 0,
      };
    } on Exception catch (e) {
      // Another account's answer too: the page belongs to the account that opened it.
      if (_disposed || generation != _generation) return;
      failure = e;
      loading = false;
      _notify();
      return;
    }
    await _load(clamped: false, keep: false);
  }

  /// The index changed (a write, an undo): the doubt count read before no longer counts the same threads. Dropped at
  /// once rather than with the reload's answer, which another tab's load may overtake (its answer would keep it).
  void forgetDoubt() {
    _doubtOf = null;
    if (counts.containsKey('doubt')) counts = {...counts}..remove('doubt');
  }

  /// Read the shown tab's page again, keeping what is shown until the answer comes, and also when none comes: the
  /// list stays then, with a note ([stale]).
  ///
  /// A page past the end (the writes emptied the last page, or another editor shrank the list) is read again as the
  /// last page there is, once: else the tab would say it has no threads while its count says otherwise, with no pager
  /// to leave it (the plugin answers such a page with no rows and the smaller total).
  Future<void> load() => _load(clamped: false, keep: true);

  /// The last page of [total] items by [perPage], from 1.
  static int _lastPage(int total, int perPage) => perPage <= 0 || total <= 0 ? 1 : (total + perPage - 1) ~/ perPage;

  /// [keep] whether what is shown is still what was asked (a reload): it stays when the load fails. After another
  /// board, search or page was asked, the rows shown answer another question and go with the failure.
  Future<void> _load({required bool clamped, required bool keep}) async {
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
          return _load(clamped: true, keep: keep);
        }
        list = read;
        log = null;
        // The plugin does not count the doubtful matches; the doubt tab's total is their number. Elsewhere the last
        // one known is kept while it still counts the same threads: read for this board and these search words, and
        // no change of the index since ([forgetDoubt]; the web page drops it with the next answer of another tab).
        final int? doubt;
        if (tab == BgmMusicEditTab.doubt) {
          doubt = read.total;
          _doubtOf = (fid, keyword);
        } else {
          doubt = _doubtOf == (fid, keyword) ? counts['doubt'] : null;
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
          return _load(clamped: true, keep: keep);
        }
        log = read;
        list = null;
        selected.clear();
        selecting = false;
        cursor = -1;
      }
    } on Exception catch (e) {
      // Another account's answer too ([IdentityChangedException]): the page belongs to the account that opened it.
      if (_disposed || generation != _generation) return;
      failure = e;
      if (!keep) {
        list = null;
        log = null;
      }
    }
    loading = false;
    _notify();
  }

  /// Show tab [next] from its first page.
  Future<void> setTab(BgmMusicEditTab next) async {
    if (next == tab) return;
    tab = next;
    page = 1;
    _clearSelection();
    list = null;
    log = null;
    await _load(clamped: false, keep: false);
  }

  /// Show board [next] (0 for all) from the first page.
  Future<void> setForum(int next) async {
    if (next == fid) return;
    fid = next;
    page = 1;
    _clearSelection();
    await _load(clamped: false, keep: false);
  }

  /// Search [text] (a title, or a thread id), from the first page; empty shows every thread again.
  Future<void> search(String text) async {
    keyword = text.trim();
    page = 1;
    _clearSelection();
    await _load(clamped: false, keep: false);
  }

  /// Show page [next].
  Future<void> setPage(int next) async {
    if (next < 1 || next > pages || next == page) return;
    page = next;
    _clearSelection();
    await _load(clamped: false, keep: false);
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
