import 'package:flutter/foundation.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// What the music wall page keeps of its own: the filters and the search (music.js `state` without the view and the
/// order, which are the account's, see `BgmMusicMemory`), and the cards and counts computed from them.
///
/// It lives above the page's `BgmMusicScope`: the page starting over for another account keeps what the member
/// filtered by. Listeners are told at every change of [filter].
class BgmMusicWallState extends ChangeNotifier {
  /// Constructor. [typeId] is the thread type the page was opened with (music.js reads it from the page's `typeid`).
  BgmMusicWallState({int? typeId}) : _startType = typeId != null && typeId > 0 ? typeId : null;

  /// The thread type to start with, until the first index said whether its boards have it.
  int? _startType;

  BgmMusicFilter _filter = const BgmMusicFilter();

  /// The filters and the search in effect.
  BgmMusicFilter get filter => _filter;

  set filter(BgmMusicFilter value) {
    // The same filters again (the chip chosen pressed once more): nothing to tell, the grid stays where it is.
    if (value.sameAs(_filter)) {
      return;
    }
    _filter = value;
    notifyListeners();
  }

  /// Keep [query] as the search without telling the listeners: what was typed in the last moment before the page
  /// went (it starts over for another account), so that it is not lost with the page.
  void keepQuery(String query) => _filter = _filter.copyWith(query: query);

  /// The first index of the page arrived: the thread type the page was opened with becomes the thread-type filter
  /// when the boards have that type, and is forgotten otherwise (a link to a type since removed shows the whole
  /// wall rather than nothing). Called while building, before the cards are asked: no listener is told.
  void adopt(BgmMusicIndex index) {
    final type = _startType;
    if (type == null) {
      return;
    }
    _startType = null;
    if (index.wall.types.containsKey(type)) {
      _filter = _filter.copyWith(type: type);
    }
  }

  // The cards and the counts are computed again only when what they are made of changed, never at every build: a
  // wall of thousands of threads is rebuilt at every frame of a scroll's overscroll or a progress line.
  (BgmMusicIndex, BgmMusicFilter, BgmMusicView, BgmMusicSort, Object, bool)? _cardsOf;
  List<BgmMusicCard> _cards = const [];
  Map<String, int>? _positions;
  (BgmMusicIndex, BgmMusicFilter, bool)? _facetsOf;
  late BgmMusicFacets _facets;

  /// How often the cards were computed, for the tests.
  @visibleForTesting
  int cardsComputed = 0;

  /// How often the counts were computed, for the tests.
  @visibleForTesting
  int facetsComputed = 0;

  /// Whether the search folds Simplified and Traditional by now: the index folds again by itself once the dictionary
  /// is there, so what was computed without it is out of date.
  static bool get _folding => ChineseDisplay.instance.isReady(ChineseDisplayMode.simplified);

  /// The cards of [index] under [filter] in [view] and [sort], named in [locale]. [namesKey] is what the names
  /// shown depend on (`bgmMusicNamesKey`).
  List<BgmMusicCard> cards(
    BgmMusicIndex index,
    BgmMusicView view,
    BgmMusicSort sort,
    AppLocale locale,
    Object namesKey,
  ) {
    final of = (index, _filter, view, sort, namesKey, _folding);
    if (_cardsOf case final before?
        when identical(before.$1, of.$1) &&
            identical(before.$2, of.$2) &&
            before.$3 == of.$3 &&
            before.$4 == of.$4 &&
            before.$5 == of.$5 &&
            before.$6 == of.$6) {
      return _cards;
    }
    cardsComputed++;
    _cardsOf = of;
    _positions = null;
    return _cards = index.cards(_filter, view, sort, locale);
  }

  /// Where the card with the key [key] ([bgmMusicWallCardKey]) is among the cards last computed, null when it is
  /// not: lets the grid keep the state of a card that moved without looking through thousands of them for each.
  int? positionOf(String key) =>
      (_positions ??= {for (final (i, card) in _cards.indexed) bgmMusicWallCardKey(card): i})[key];

  /// The counts of the filters' options of [index] under [filter] (music.js `facets`).
  BgmMusicFacets facets(BgmMusicIndex index) {
    final of = (index, _filter, _folding);
    if (_facetsOf case final before?
        when identical(before.$1, of.$1) && identical(before.$2, of.$2) && before.$3 == of.$3) {
      return _facets;
    }
    facetsComputed++;
    _facetsOf = of;
    return _facets = index.facets(_filter);
  }
}

/// The key of [card] on the wall: `bgmmusic-wall-card-r<id>` for a release, `-a<id>` for an artist, `-w<id>` for a
/// work (music.js's `#r=`, `#a=`, `#w=`), `-unsorted` for the unsorted threads.
String bgmMusicWallCardKey(BgmMusicCard card) => switch (card) {
  BgmMusicCard(:final release?) => 'bgmmusic-wall-card-r${release.id}',
  BgmMusicCard(:final artist?) => 'bgmmusic-wall-card-a${artist.id}',
  BgmMusicCard(:final work?) => 'bgmmusic-wall-card-w${work.id}',
  _ => 'bgmmusic-wall-card-unsorted',
};

/// Comparing the filters of the wall, which the logic's class leaves to its users.
extension BgmMusicFilterSame on BgmMusicFilter {
  /// Whether [other] filters and searches by the same.
  bool sameAs(BgmMusicFilter other) =>
      media == other.media &&
      (kind ?? BgmMusicKind.none) == (other.kind ?? BgmMusicKind.none) &&
      role == other.role &&
      source == other.source &&
      type == other.type &&
      year == other.year &&
      query == other.query;
}
