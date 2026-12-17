import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/logger.dart';

/// What the member chose on the walls in this run: the order, whether R18 covers show, and the manage mode of an
/// editor.
///
/// Kept for the run only, all three set back at the next start. The plugin's page keeps them in the browser
/// (`localStorage`) across visits; the app does not keep them across runs yet (that needs settings of their own).
/// R18 covers starting blurred at every run is the app's choice either way (the spec: blurred by default, a switch to
/// show them).
abstract final class BgmIndexWallMemory {
  /// The order of the walls.
  static BgmIndexSort sort = BgmIndexSort.recent;

  /// Whether the covers of works for adults show unblurred (app.js `r18`): off at the start of every run.
  static bool showNsfw = false;

  /// Whether an editor's manage mode is on (app.js `editing`).
  static bool manage = false;

  /// Forget the choices, for the tests.
  @visibleForTesting
  static void reset() {
    sort = BgmIndexSort.recent;
    showNsfw = false;
    manage = false;
  }
}

/// What a work page needs from the wall it was opened from (the route's extra): the wall, its index, the thread type
/// chosen there and when the wall was read.
final class BgmIndexWorkData {
  /// Constructor.
  const BgmIndexWorkData({required this.index, this.type = 0, this.readAt});

  /// The wall, indexed.
  final BgmIndexWallIndex index;

  /// The thread type chosen on the wall, 0 for all.
  final int type;

  /// [BgmIndexRepository.changes] when the wall was asked for, null for its value now: the work page reads the wall
  /// again once the index changed after that.
  final int? readAt;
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

  /// Set the order to [sort], kept for the run.
  set sort(BgmIndexSort sort) {
    BgmIndexWallMemory.sort = sort;
    _changed();
  }

  /// Show or blur the R18 covers, kept for the run.
  set showNsfw(bool value) {
    BgmIndexWallMemory.showNsfw = value;
    _changed();
  }

  /// Turn the manage mode on or off, kept for the run.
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

  /// Start [load] without waiting for it.
  void reload() => unawaited(load());

  /// Load again when the index changed through this app ([BgmIndexRepository.changes]) since the latest load started:
  /// a write or an undo from a page opened here, or from a message left by a page closed since.
  void reloadIfChanged() {
    if (_askedAt != null && _askedAt != BgmIndexRepository.changes.value) reload();
  }
}
