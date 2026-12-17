import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_shared.dart';

/// Where the works offered for choosing come from (the web page's three tabs of its dialog).
enum AssignSource {
  /// The plugin's candidates of the thread (自动候选).
  candidates,

  /// A search of Bangumi (搜索).
  search,

  /// The series of a work and the works related to it (同系列).
  related,
}

/// What an assignment page shows and asks: the thread, the works chosen, the list offered, and the season row of the
/// first chosen work. Every answer that comes after a newer question of the same kind, after the page closed, or for
/// another account, is dropped.
///
/// The list is a search's, the candidates' or a related list's ([source]); [chosen] keeps the order the works were
/// chosen in, as the web page's dialog does: the first one is the poster whose season row is previewed.
final class AssignScope extends ChangeNotifier {
  /// Constructor.
  AssignScope({required this.repository, required this.tid});

  /// The plugin.
  final BgmIndexRepository repository;

  /// The thread.
  final int tid;

  /// The thread as the editor matches it; null until loaded.
  BgmIndexModThread? thread;

  /// Why loading [thread] failed; null when it did not. With a [thread] shown, it stays while the thread is read
  /// again ([loading]), so the note with its retry keeps its place (and the focus) until the answer.
  Object? loadError;

  /// The thread is being read.
  bool loading = false;

  /// The works chosen, in the order chosen.
  final List<BgmIndexItem> chosen = [];

  /// Where [items] come from.
  AssignSource source = AssignSource.candidates;

  /// The works offered.
  List<BgmIndexItem> items = const [];

  /// Whether Bangumi limited the plugin while [items] were fetched.
  bool itemsLimited = false;

  /// [items] are being fetched.
  bool itemsLoading = false;

  /// Why fetching [items] failed; null when it did not.
  Object? itemsError;

  /// The work whose related works [items] are, for [AssignSource.related].
  BgmIndexItem? relatedOf;

  /// The search limit.
  int limit = assignDefaultLimit;

  /// The last search sent; empty before any.
  String searched = '';

  /// The season rows fetched, by the first work chosen (`op=series`).
  final Map<int, List<BgmIndexItem>> series = {};

  /// A write is on its way: the write buttons ignore presses (they stay where they are, focus and all).
  bool writing = false;

  /// Something was written: the page closes with a result, so the page that opened it reads its list again.
  bool changed = false;

  bool _disposed = false;
  int _threadSeq = 0;
  int _itemsSeq = 0;
  final Set<int> _seriesAsked = {};

  /// Whether [sid] is chosen.
  bool isChosen(int sid) => chosen.any((e) => e.sid == sid);

  /// The ids of the works chosen, in order.
  List<int> get chosenIds => [for (final e in chosen) e.sid];

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Read the thread; its links become the works chosen (as the web page's dialog starts), [onQuery] gets its first
  /// parsed name for the search, and the list shows its candidates, or a search of that name when it has none.
  Future<void> load({required void Function(String query) onQuery}) async {
    final seq = ++_threadSeq;
    if (thread == null) loadError = null;
    loading = true;
    _notify();
    try {
      final value = await repository.thread(tid);
      if (_disposed || seq != _threadSeq) return;
      thread = value;
      loadError = null;
      chosen
        ..clear()
        ..addAll(value.links);
      // The search starts with the first parsed name, as the web page's search box does.
      if (value.names.isNotEmpty) onQuery(value.names.first);
      if (value.candidates.isNotEmpty) {
        showCandidates();
      } else if (value.names.isNotEmpty) {
        unawaited(search(value.names.first));
      } else {
        source = AssignSource.search;
        items = const [];
      }
      unawaited(_fetchSeries());
    } on IdentityChangedException {
      // Another account: what this one asked is dropped quietly.
      return;
    } on Exception catch (e) {
      if (_disposed || seq != _threadSeq) return;
      loadError = e;
    }
    loading = false;
    _notify();
  }

  /// Show the candidates of the thread.
  void showCandidates() {
    _itemsSeq++;
    source = AssignSource.candidates;
    items = thread?.candidates ?? const [];
    itemsLimited = false;
    itemsLoading = false;
    itemsError = null;
    _notify();
  }

  /// Search Bangumi for [query] (a title, a subject id or a link of one), [limit] results.
  Future<void> search(String query) => _fetchItems(AssignSource.search, () {
    searched = query.trim();
    return searched.isEmpty ? null : repository.search(searched, limit: limit);
  });

  /// List the series of [item] and the works related to it.
  Future<void> related(BgmIndexItem item) => _fetchItems(AssignSource.related, () {
    relatedOf = item;
    return repository.related(item.sid);
  });

  /// Show the related works of the first work chosen, or ask to choose one when none is.
  Future<void> showRelated() async {
    if (chosen.isEmpty) {
      _itemsSeq++;
      source = AssignSource.related;
      relatedOf = null;
      items = const [];
      itemsLimited = false;
      itemsLoading = false;
      itemsError = null;
      _notify();
      return;
    }
    await related(chosen.first);
  }

  Future<void> _fetchItems(AssignSource to, Future<BgmIndexItems>? Function() ask) async {
    final seq = ++_itemsSeq;
    source = to;
    itemsError = null;
    itemsLimited = false;
    final request = ask();
    if (request == null) {
      items = const [];
      itemsLoading = false;
      _notify();
      return;
    }
    itemsLoading = true;
    _notify();
    try {
      final value = await request;
      if (_disposed || seq != _itemsSeq) return;
      items = value.items;
      itemsLimited = value.limited;
    } on IdentityChangedException {
      return;
    } on Exception catch (e) {
      if (_disposed || seq != _itemsSeq) return;
      items = const [];
      itemsError = e;
    }
    itemsLoading = false;
    _notify();
  }

  /// Choose [item], or not any more.
  void toggle(BgmIndexItem item) {
    if (isChosen(item.sid)) {
      chosen.removeWhere((e) => e.sid == item.sid);
    } else {
      chosen.add(item);
    }
    _notify();
    unawaited(_fetchSeries());
  }

  /// The season row of the first work chosen, fetched once per work; a failure leaves the row out (it is only a
  /// preview: the save does not depend on it).
  Future<void> _fetchSeries() async {
    final first = chosen.firstOrNull?.sid;
    if (first == null || series.containsKey(first) || !_seriesAsked.add(first)) return;
    try {
      final value = await repository.series([first]);
      if (_disposed) return;
      series[first] = value.series[first] ?? const [];
      _notify();
    } on IdentityChangedException {
      return;
    } on Exception {
      // Asked again when this work comes first again.
      _seriesAsked.remove(first);
    }
  }

  /// Mark a write on its way ([value] true), or over.
  void markWriting({required bool value}) {
    writing = value;
    _notify();
  }
}
