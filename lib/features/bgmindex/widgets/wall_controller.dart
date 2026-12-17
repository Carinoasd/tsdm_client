import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/logger.dart';

/// What the member chose on the walls in this run, as the plugin's page keeps it in the browser (`localStorage`): the
/// order, whether R18 covers show, and the manage mode of an editor.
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
/// chosen there, whether the manage mode was on, and what to call once something was edited, so the wall loads again.
final class BgmIndexWorkData {
  /// Constructor.
  const BgmIndexWorkData({required this.index, this.type = 0, this.onEdited});

  /// The wall, indexed.
  final BgmIndexWallIndex index;

  /// The thread type chosen on the wall, 0 for all.
  final int type;

  /// Told once an edit page was opened from the work page: the wall loads again when shown again.
  final VoidCallback? onEdited;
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
  }) : typeId = typeId == null || typeId <= 0 ? null : typeId;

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

  /// Whether the member may edit the threads of forum [fid] of the wall in the manage mode (app.js `canEdit`).
  bool editsForum(int fid) => manage && (_index?.wall.info.edit?.fids.contains(fid) ?? false);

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

  /// Load the wall, keeping what is shown until the answer comes. An answer of another account is dropped quietly,
  /// as is the answer of a load an older one than the last.
  Future<void> load() async {
    final load = ++_loads;
    _loading = true;
    if (!_disposed) notifyListeners();
    try {
      final result = await repository.wall(fid, typeId: typeId);
      if (_disposed || load != _loads) {
        return;
      }
      switch (result) {
        case BgmIndexWallLoaded(:final wall):
          _index = BgmIndexWallIndex(wall);
          _unavailable = null;
        case BgmIndexWallUnavailable(:final access):
          // A wall already shown stays when only the answer is missing this time (a refresh offline).
          if (_index == null || access is! BgmIndexUnanswered) {
            _index = null;
            _unavailable = access;
          }
      }
    } on IdentityChangedException {
      // The account changed meanwhile: the answer belongs to the other one.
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
    _cards = index.cards(_filter, sort, titleOf: titleOf, nameKey: nameKey);
    _facets = index.facets(_filter, titleOf: titleOf);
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
}
