import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_choices_store.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/logger.dart';

/// What the member chose on the walls: the order, whether R18 covers show, and the manage mode of an editor.
///
/// The order and the manage mode are the account's: kept on this device across runs ([store], as the plugin's page
/// keeps them in the browser), brought back when a wall opens for the account ([restore]), and set back to the
/// defaults when a wall opens for another account. R18 covers start blurred at every run, whatever the account (the
/// spec: blurred by default, a switch to show them).
abstract final class BgmIndexWallMemory {
  /// Where the choices of each account are kept: [BgmIndexWallChoicesStore.app], set by the tests. Null when no store
  /// is registered: the choices then last for the run only.
  static BgmIndexWallChoicesStore? get store => BgmIndexWallChoicesStore.app;

  @visibleForTesting
  static set store(BgmIndexWallChoicesStore? value) => BgmIndexWallChoicesStore.app = value;

  static BgmIndexSort _sort = BgmIndexSort.recent;
  static bool _manage = false;

  /// The account the order and the manage mode are of, null before a wall opened (a choice made then is adopted by
  /// the first account a wall opens for; the tests set them so).
  static int? _owner;

  /// Counts the choices made, so that a file read after the member chose does not undo the choice.
  static int _changes = 0;

  /// The order of the walls.
  static BgmIndexSort get sort => _sort;

  static set sort(BgmIndexSort value) {
    _sort = value;
    _changed();
  }

  /// Whether the covers of works for adults show unblurred (app.js `r18`): off at the start of every run.
  static bool showNsfw = false;

  /// Whether an editor's manage mode is on (app.js `editing`).
  static bool get manage => _manage;

  static set manage(bool value) {
    _manage = value;
    _changed();
  }

  static void _changed() {
    _changes++;
    if ((_owner, store) case (final uid?, final kept?) when uid > 0) {
      unawaited(kept.save(uid, BgmIndexWallChoices(sort: _sort, manage: _manage)));
    }
  }

  /// A wall opens for account [uid] (0 for a guest, who keeps the choices for the run only): the choices of another
  /// account are set back to the defaults, then those kept for [uid] are read, unless the choices are [uid]'s already.
  /// True when the choices changed after the read, for the wall to show them.
  static Future<bool> restore(int uid) async {
    if (_owner == uid) {
      return false;
    }
    final before = _owner;
    _owner = uid;
    if (before != null) {
      _sort = BgmIndexSort.recent;
      _manage = false;
    }
    final changes = _changes;
    final kept = await store?.load(uid);
    // Another account since, or a choice made meanwhile: newer than what was kept.
    if (kept == null || _owner != uid || _changes != changes) {
      return false;
    }
    if (kept.sort == _sort && kept.manage == _manage) {
      return false;
    }
    _sort = kept.sort;
    _manage = kept.manage;
    return true;
  }

  /// Forget the choices of the run (not those kept in [store]), for the tests.
  @visibleForTesting
  static void reset() {
    _sort = BgmIndexSort.recent;
    _manage = false;
    showNsfw = false;
    _owner = null;
    _changes = 0;
  }
}

/// What a work page needs from the wall it was opened from (the route's extra): the wall, its index, the thread type
/// chosen there and when the wall was read; the wall's route, and where to give back the walls it reads itself.
final class BgmIndexWorkData {
  /// Constructor.
  const BgmIndexWorkData({required this.index, this.type = 0, this.readAt, this.wallRoute, this.onRead});

  /// The wall, indexed.
  final BgmIndexWallIndex index;

  /// The thread type chosen on the wall, 0 for all.
  final int type;

  /// [BgmIndexRepository.changes] when the wall was asked for, null for its value now: the work page reads the wall
  /// again once the index changed after that.
  final int? readAt;

  /// The route of the wall: an editor opened from the work page goes back down to it (`BgmIndexFromWall.route`).
  final Route<dynamic>? wallRoute;

  /// Told every wall the work page starts to read, whatever started it (an edit made from it, a change made elsewhere,
  /// a refresh, a start over for another account): the wall it was opened from keeps only the answer to its own
  /// question, and shows it once back rather than downloading the whole wall a second time
  /// ([BgmIndexWallController.offer]).
  final ValueChanged<BgmIndexWallRead>? onRead;
}

/// A wall a work page reads, as it gives it to the wall it was opened from ([BgmIndexWorkData.onRead]) when it starts
/// to read it: the question (account, forum, thread type), when it was asked, and the answer indexed once it came.
final class BgmIndexWallRead {
  /// Constructor.
  const BgmIndexWallRead({
    required this.uid,
    required this.fid,
    required this.typeId,
    required this.askedAt,
    required this.index,
  });

  /// The account it was read for ([BgmIndexRepository.ownerUid]).
  final int uid;

  /// The forum asked.
  final int fid;

  /// The thread type asked, null for all.
  final int? typeId;

  /// [BgmIndexRepository.changes] when it was asked for.
  final int askedAt;

  /// The wall indexed, once read: null when no wall came (an answer that is no wall, no answer, another account).
  /// Never fails.
  final Future<BgmIndexWallIndex?> index;
}

/// What a work page gives back to the wall when it is closed with a tag (its tag chips): the wall adds the tag to
/// its filters.
final class BgmIndexTagPick {
  /// Constructor.
  const BgmIndexTagPick(this.tag);

  /// The tag, as Bangumi names it.
  final String tag;
}

/// The state of the poster wall of a forum: its answer, the filters and the order, the R18 and manage switches.
final class BgmIndexWallController extends ChangeNotifier with LoggerMixin {
  /// Constructor.
  BgmIndexWallController({
    required this.repository,
    required this.fid,
    required this.dataSaver,
    int? typeId,
    this.onAccountChanged,
  }) : typeId = typeId == null || typeId <= 0 ? null : typeId;

  /// Told when [repository] refused a load because another account is logged in now (it belongs to the account
  /// that opened the page): the page starts over for the new account, rather than spinning or showing the wall of the
  /// account before for good.
  final VoidCallback? onAccountChanged;

  /// The plugin.
  final BgmIndexRepository repository;

  /// The forum.
  final int fid;

  /// The thread type asked of the plugin, null for all.
  final int? typeId;

  /// When the covers are held back.
  final DataSaverMode dataSaver;

  bool _disposed = false;

  /// Whether a load is going on.
  bool get loading => _loading;
  bool _loading = false;

  /// The wall indexed, null before the first one came.
  BgmIndexWallIndex? get index => _index;
  BgmIndexWallIndex? _index;

  /// Why there is no wall, null when there is one or none was asked yet.
  BgmIndexAccess? get unavailable => _unavailable;
  BgmIndexAccess? _unavailable;

  /// The loads started so far: an answer of an older one is dropped.
  int _loads = 0;

  /// [BgmIndexRepository.changes] when the latest load started, null before the first.
  int? _askedAt;

  /// [BgmIndexRepository.changes] when the load of the wall shown started, null before the first wall.
  int? get readAt => _readAt;
  int? _readAt;

  /// A wall a work page opened from here is reading, or read, since the latest load ([offer]), until this wall shows
  /// again.
  BgmIndexWallRead? _offered;

  /// The filters. [typeId] is not one of them: the plugin sends the threads of that type only, so a type filter set
  /// from it could not be removed to show more (the plugin's page instead asks for every type and starts its filter
  /// on this one).
  BgmIndexFilter get filter => _filter;
  BgmIndexFilter _filter = const BgmIndexFilter();

  /// The order.
  BgmIndexSort get sort => BgmIndexWallMemory.sort;

  /// Whether the R18 covers show.
  bool get showNsfw => BgmIndexWallMemory.showNsfw;

  /// Whether the member may edit the index of one of the forums of the wall.
  bool get canEdit => _index?.wall.info.canEdit ?? false;

  /// Whether the manage mode is on: only for an editor.
  bool get manage => canEdit && BgmIndexWallMemory.manage;

  Object? _memoKey;
  List<BgmIndexCard>? _cards;
  BgmIndexFacets? _facets;

  @override
  void dispose() {
    _disposed = true;
    _offered = null;
    super.dispose();
  }

  void _changed() {
    _memoKey = null;
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Load the wall, keeping what is shown until the answer comes. The answer of a load older than the last is
  /// dropped; a load refused for another account tells [onAccountChanged].
  Future<void> load() async {
    final load = ++_loads;
    final asked = _askedAt = BgmIndexRepository.changes.value;
    _offered = null;
    _loading = true;
    if (!_disposed) notifyListeners();
    try {
      final result = await repository.wall(fid, typeId: typeId);
      if (_disposed || load != _loads) {
        return;
      }
      switch (result) {
        case BgmIndexWallLoaded(:final wall):
          final index = await bgmIndexIndexOf(wall);
          if (_disposed || load != _loads) {
            return;
          }
          _index = index;
          _readAt = asked;
          _unavailable = null;
        case BgmIndexWallUnavailable(:final access):
          // A wall already shown stays when only the answer is missing this time (a refresh offline).
          if (_index == null || access is! BgmIndexUnanswered) {
            _index = null;
            _unavailable = access;
          }
      }
    } on IdentityChangedException {
      // Another account now: nothing of the one before is shown, the page starts over for the new one.
      if (!_disposed && load == _loads) onAccountChanged?.call();
      return;
    } finally {
      if (load == _loads) {
        _loading = false;
        _changed();
      }
    }
  }

  /// Set the filters to [filter].
  set filter(BgmIndexFilter filter) {
    _filter = filter;
    _changed();
  }

  /// Set the order to [sort], kept for the account ([BgmIndexWallMemory]).
  set sort(BgmIndexSort sort) {
    BgmIndexWallMemory.sort = sort;
    _changed();
  }

  /// Show or blur the R18 covers, kept for the run.
  set showNsfw(bool value) {
    BgmIndexWallMemory.showNsfw = value;
    _changed();
  }

  /// Turn the manage mode on or off, kept for the account ([BgmIndexWallMemory]).
  set manage(bool value) {
    BgmIndexWallMemory.manage = value;
    _changed();
  }

  void _compute(Object key, String Function(BgmIndexSubject) titleOf, String Function(BgmIndexSubject) nameKey) {
    final index = _index;
    final memo = (key, _filter, sort);
    if (index == null || memo == _memoKey) {
      return;
    }
    _memoKey = memo;
    _cards = index.cards(_filter, sort, titleOf: titleOf, nameKey: nameKey, titleKey: key);
    _facets = index.facets(_filter, titleOf: titleOf, titleKey: key);
  }

  /// The posters shown, computed again only when the filters, the order or [key] (what [titleOf] and [nameKey] depend
  /// on: the language and the script) changed.
  List<BgmIndexCard> cards(
    Object key, {
    required String Function(BgmIndexSubject) titleOf,
    required String Function(BgmIndexSubject) nameKey,
  }) {
    _compute(key, titleOf, nameKey);
    return _cards ?? const [];
  }

  /// The counts of the filters' options, as [cards].
  BgmIndexFacets? facets(
    Object key, {
    required String Function(BgmIndexSubject) titleOf,
    required String Function(BgmIndexSubject) nameKey,
  }) {
    _compute(key, titleOf, nameKey);
    return _facets;
  }

  /// The order and the manage mode were brought back for the account ([BgmIndexWallMemory.restore]): show them.
  void choicesRestored() => _changed();

  /// The dictionary the search folds Simplified and Traditional with was read: what the search typed meanwhile
  /// shows is computed again, with it.
  void searchFoldingReady() {
    if (_filter.query.trim().isNotEmpty) _changed();
  }

  /// Start [load] without waiting for it.
  void reload() => unawaited(load());

  /// Load again when the index changed through this app ([BgmIndexRepository.changes]) since the latest load started:
  /// a write or an undo from a page opened here, or from a message left by a page closed since. A wall a work page
  /// opened from here asked for after the last change ([offer]) is shown instead, waited for while the work page still
  /// reads it: the same answer, without downloading the whole wall a second time.
  void reloadIfChanged() {
    final now = BgmIndexRepository.changes.value;
    if (_askedAt == null || _askedAt == now) {
      return;
    }
    final offered = _offered;
    _offered = null;
    if (offered != null && offered.askedAt == now) {
      unawaited(_take(offered));
    } else {
      reload();
    }
  }

  /// Keep [read], a wall a work page opened from here starts to read (after an edit made from it, mostly: it offers
  /// every read), for [reloadIfChanged] once this wall shows again.
  ///
  /// Only the answer to this wall's own question is kept: the same account (a work page starts over for another
  /// account at once, the wall under it only once shown again, so the new account's wall may come here meanwhile),
  /// forum and thread type. And only one asked for since the last change, which this wall's latest load was asked for
  /// before: any other could never be taken, and is not held.
  void offer(BgmIndexWallRead read) {
    final now = BgmIndexRepository.changes.value;
    if (_disposed ||
        read.uid != repository.ownerUid ||
        read.fid != fid ||
        read.typeId != typeId ||
        read.askedAt != now ||
        read.askedAt == _askedAt) {
      return;
    }
    _offered = read;
  }

  /// Show the wall of [read] as the answer of a load asked for when it was, waited for while the work page still
  /// reads it. A load still out was asked for before it: its answer is dropped. When [read] brings no wall, a load of
  /// its own follows.
  Future<void> _take(BgmIndexWallRead read) async {
    final load = ++_loads;
    _askedAt = read.askedAt;
    _loading = true;
    if (!_disposed) notifyListeners();
    final index = await read.index;
    if (_disposed || load != _loads) {
      return;
    }
    // Not when another account is logged in by now without the account stream telling (a cookie changed): the load
    // finds it out and starts the page over for that account, rather than showing the wall of the account before.
    if (index == null || !repository.isCurrent) {
      reload();
      return;
    }
    _index = index;
    _readAt = read.askedAt;
    _unavailable = null;
    _loading = false;
    _changed();
  }
}
