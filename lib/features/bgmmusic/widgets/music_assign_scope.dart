import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';

/// The web page's default search limit (`mod.js`: 25 selected), one of [BgmMusicModRepository.searchLimits].
const int musicAssignDefaultLimit = 25;

/// The source a search starts with (`mod.js`: the first option of the select, Bangumi).
const String musicAssignDefaultSource = 'bgm';

/// What is offered for picking (the tabs of the web page's dialog, `mod.js` `D.tab`).
enum MusicAssignTab {
  /// The plugin's candidates of the thread (自动候选).
  candidates,

  /// A search of one of the plugin's sources (搜索).
  search,

  /// The music of the works of a release (同作品).
  related,

  /// The form of a release typed in by hand (手动录入); nothing is listed.
  manual,
}

/// Why a release cannot be picked.
enum MusicPickRefusal {
  /// Known only by an address the plugin would drop without a word ([BgmMusicModRepository.importable]).
  notImportable,

  /// One more release known only by its address than the plugin imports in one save
  /// ([BgmMusicModRepository.maxUrls]).
  tooManyUrls,

  /// The release the picks are for (the one whose threads are moved).
  leftOut,
}

/// What the assign page and the pick page show and ask: the editor's configuration (the search sources), the thread,
/// the releases picked, and the list offered. Every answer that comes after a newer question of the same kind, after
/// the tab or the source changed, or after the page closed, is dropped; a question refused because the account
/// changed fails as any other, so no spinner is left (the page is built afresh for the new account).
///
/// [picked] keeps the order the releases were picked in, as the web page's dialog does. A release is known by
/// [BgmMusicItem.key]: its id, or its address when an outside source found it and the index has not imported it yet.
final class MusicAssignScope extends ChangeNotifier {
  /// For thread [tid] (0: no thread is read, several threads or none), with the configuration [conf] when the opener
  /// has it already, searching [source] first, and never offering [leaveOut] for picking.
  MusicAssignScope({
    required this.repository,
    this.tid = 0,
    this.conf,
    this.source = musicAssignDefaultSource,
    this.leaveOut,
  });

  /// The plugin.
  final BgmMusicModRepository repository;

  /// The thread; 0 for none.
  final int tid;

  /// The release that cannot be picked (the release being moved); the music of its works is offered while nothing
  /// picked has an id.
  final BgmMusicItem? leaveOut;

  /// The editor's configuration: the sources of the search and their hints. Null until read.
  BgmMusicEditorConf? conf;

  /// The thread as the editor matches it; null until loaded.
  BgmMusicModThread? thread;

  /// Why loading [thread] (or [conf]) failed; null when it did not. With a [thread] shown, it stays while the thread
  /// is read again ([loading]), so the note with its retry keeps its place until the answer.
  Object? loadError;

  /// The thread or the configuration is being read.
  bool loading = false;

  /// The releases picked, in the order picked.
  final List<BgmMusicItem> picked = [];

  /// What is offered.
  MusicAssignTab tab = MusicAssignTab.search;

  /// The releases offered.
  List<BgmMusicItem> items = const [];

  /// Whether an outside site limited the plugin while [items] were fetched.
  bool itemsLimited = false;

  /// [items] are being fetched.
  bool itemsLoading = false;

  /// Why fetching [items] failed; null when it did not.
  Object? itemsError;

  /// The release whose works' music [items] are, for [MusicAssignTab.related]; null when none could be asked.
  BgmMusicItem? relatedOf;

  /// The source searched, a key of [BgmMusicEditorConf.sources].
  String source;

  /// The search limit.
  int limit = musicAssignDefaultLimit;

  /// The last search sent; empty before any.
  String searched = '';

  /// A write is on its way: every button that writes is off.
  bool writing = false;

  /// Something was written: the page closes with a result.
  bool changed = false;

  bool _disposed = false;
  int _threadSeq = 0;
  int _itemsSeq = 0;

  /// Whether [item] is picked.
  bool isPicked(BgmMusicItem item) => picked.any((e) => e.key == item.key);

  /// The hint of the source searched, empty for none.
  String get hint => conf?.hints[source] ?? '';

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Read the configuration when the opener did not have it; a member without an editor fails as the `op`s do.
  Future<void> _ensureConf() async {
    if (conf != null) return;
    final value = await repository.editorConf();
    if (value == null) throw const BgmMusicException(BgmMusicFailure.notEditor);
    conf = value;
    _adoptSource();
  }

  /// A source the plugin does not offer cannot be shown in the select: the first one it offers is searched instead.
  void _adoptSource() {
    final keys = [
      for (final group in conf?.sources ?? const <BgmMusicSourceGroup>[])
        for (final s in group.sources) s.key,
    ];
    if (keys.isNotEmpty && !keys.contains(source)) source = keys.first;
  }

  /// Read the thread (and the configuration before it, once); its links become the releases picked (as the web
  /// page's dialog starts), [onQuery] gets "title artist" as the plugin read them for the search box, and the list
  /// shows its candidates, or a search of that when it has none.
  ///
  /// Reading again while the hand-typed form shows keeps the form: what was typed there is not lost to a reload.
  /// Reading again while the search shows searches [typed] (the search box as it is now) again, not the parsed
  /// words: the results then match the keyword the member sees in the box.
  Future<void> load({required void Function(String query) onQuery, String Function()? typed}) async {
    final seq = ++_threadSeq;
    final again = thread != null;
    if (!again) loadError = null;
    loading = true;
    _notify();
    try {
      await _ensureConf();
      final value = await repository.thread(tid);
      if (_disposed || seq != _threadSeq) return;
      thread = value;
      loadError = null;
      picked.clear();
      for (final link in value.links) {
        if (!isPicked(link)) picked.add(link);
      }
      // A reload (after a write without an answer, an undo, a rematch) leaves the hand-typed form and the music of
      // the same work where they are: the member is in the middle of them.
      if (again && tab == MusicAssignTab.search) {
        // The box keeps the member's own words (onQuery only fills it when empty); searched again, the list shows
        // what a write may have changed (a release just imported).
        onQuery(value.query);
        unawaited(search(typed?.call() ?? value.query));
      } else if (!(again && (tab == MusicAssignTab.related || tab == MusicAssignTab.manual))) {
        onQuery(value.query);
        if (value.candidates.isNotEmpty) {
          showCandidates();
        } else {
          unawaited(search(value.query));
        }
      }
    } on Exception catch (e) {
      if (_disposed || seq != _threadSeq) return;
      loadError = e;
    }
    loading = false;
    _notify();
  }

  /// Without a thread (several threads, or picks for a move): read the configuration when needed, then search
  /// [query].
  Future<void> start(String query) async {
    final seq = ++_threadSeq;
    loadError = null;
    if (conf == null) {
      loading = true;
      _notify();
      try {
        await _ensureConf();
      } on Exception catch (e) {
        if (_disposed || seq != _threadSeq) return;
        loadError = e;
        loading = false;
        _notify();
        return;
      }
      if (_disposed || seq != _threadSeq) return;
      loading = false;
    } else {
      _adoptSource();
    }
    await search(query);
  }

  void _show(MusicAssignTab to, {List<BgmMusicItem> list = const []}) {
    _itemsSeq++;
    tab = to;
    items = list;
    itemsLimited = false;
    itemsLoading = false;
    itemsError = null;
    _notify();
  }

  /// Show the candidates of the thread.
  void showCandidates() => _show(MusicAssignTab.candidates, list: thread?.candidates ?? const []);

  /// Show the hand-typed form; an answer of a list still on its way is dropped.
  void showManual() => _show(MusicAssignTab.manual);

  /// Search [source] for [query] (a name, or the address of a release's page), [limit] results. An empty [query]
  /// asks nothing.
  Future<void> search(String query) => _fetchItems(MusicAssignTab.search, () {
    searched = query.trim();
    return searched.isEmpty ? null : repository.search(searched, source: source, limit: limit);
  });

  /// Search source [key] from now on, [query] again at once (`mod.js`: the select's `onchange`). The answer of the
  /// source before is dropped.
  Future<void> setSource(String key, String query) {
    source = key;
    return search(query);
  }

  /// List the music of the works of [item], which has an id.
  Future<void> related(BgmMusicItem item) => _fetchItems(MusicAssignTab.related, () {
    relatedOf = item;
    return repository.related(item.sid);
  });

  /// The release whose works' music the tab 同作品 lists: the first picked one that has an id, else [leaveOut].
  ///
  /// `mod.js` asks for the first pick only, so a first pick known only by its address hides the tab's list even when
  /// a later pick has an id; the app looks further, which only ever shows more.
  BgmMusicItem? get relatedSubject {
    for (final item in picked) {
      if (item.hasId) return item;
    }
    return leaveOut?.hasId ?? false ? leaveOut : null;
  }

  /// Show the music of the works of [relatedSubject], or the note to pick a release first.
  Future<void> showRelated() async {
    final of = relatedSubject;
    if (of == null) {
      relatedOf = null;
      _show(MusicAssignTab.related);
      return;
    }
    await related(of);
  }

  /// Ask the list shown again (the retry of a failure).
  Future<void> retry(String query) => switch (tab) {
    MusicAssignTab.related when relatedOf != null => related(relatedOf!),
    MusicAssignTab.related => showRelated(),
    _ => search(query),
  };

  Future<void> _fetchItems(MusicAssignTab to, Future<BgmMusicItems>? Function() ask) async {
    final seq = ++_itemsSeq;
    tab = to;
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
    } on Exception catch (e) {
      if (_disposed || seq != _itemsSeq) return;
      items = const [];
      itemsError = e;
    }
    itemsLoading = false;
    _notify();
  }

  /// Why [item] cannot be picked now; null when it can (or is picked already: taking it back is always allowed).
  ///
  /// The plugin drops an address it does not take, and every address after the tenth, without a word and without
  /// `partial`; the repository refuses such a save. Checked here, so that the member is told when picking and a
  /// save never fails for it.
  MusicPickRefusal? refusalOf(BgmMusicItem item) {
    if (isPicked(item)) return null;
    if (item.hasId) return leaveOut != null && item.sid == leaveOut!.sid ? MusicPickRefusal.leftOut : null;
    if (!BgmMusicModRepository.importable(item.url)) return MusicPickRefusal.notImportable;
    if (bgmMusicTargets(picked).urls.length >= BgmMusicModRepository.maxUrls) return MusicPickRefusal.tooManyUrls;
    return null;
  }

  /// Pick [item], or not any more. When it cannot be picked nothing changes and the reason is returned.
  MusicPickRefusal? toggle(BgmMusicItem item) {
    if (isPicked(item)) {
      picked.removeWhere((e) => e.key == item.key);
    } else {
      final refusal = refusalOf(item);
      if (refusal != null) return refusal;
      picked.add(item);
    }
    _notify();
    return null;
  }

  /// Mark a write on its way ([value] true), or over.
  void markWriting({required bool value}) {
    writing = value;
    _notify();
  }
}
