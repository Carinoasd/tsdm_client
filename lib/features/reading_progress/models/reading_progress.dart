import 'package:flutter/foundation.dart';

/// Where an account stopped reading a thread, kept with the thread's visit record (`ThreadVisitHistory`); the place
/// inside the floor ([permille]) is kept beside it (`reading_places.dart`).
@immutable
final class ReadingProgress {
  /// Constructor.
  const ReadingProgress({this.page, this.pid, this.floor, this.seenReplies, this.permille});

  /// The page (oldest floor first) of the floor at the top of the screen, null when not known.
  final int? page;

  /// Post id of that floor; null while at the start of the thread.
  final int? pid;

  /// Number of that floor as the thread prints it; null when not known, 1 at the start of the thread.
  final int? floor;

  /// The thread's replies when it was read (as the lists count them): the lists tell the replies posted since.
  final int? seenReplies;

  /// How far the reading went into that floor, in thousandths of its height, for a floor taller than the screen (a
  /// novel chapter, a long guide); null at its top, for a shorter floor (shown whole from its top) and while at the
  /// start of the thread.
  ///
  /// Approximate: the floor's height changes as its pictures load, so the same share of it is not always the same
  /// line of text.
  final int? permille;

  /// Whether the reading went past the first screen of the thread: only then is it worth going on with. A first floor
  /// read into past its first screen counts: it has a place inside it ([permille]).
  bool get pastFirstScreen => (floor ?? 1) > 1 || (page ?? 1) > 1 || (permille ?? 0) > 0;

  /// Whether [other] is the same visit record: the same page, floor and replies seen, the place inside the floor
  /// aside.
  bool sameRecordAs(ReadingProgress other) =>
      other.page == page && other.pid == pid && other.floor == floor && other.seenReplies == seenReplies;

  /// Whether the reading is here again, at the top of [floor] or [permille] into it: on a later floor, or on this one
  /// at or past the place inside it.
  bool isReachedAt({required int? floor, required int? permille}) {
    final at = floor ?? 0;
    final here = this.floor ?? 0;
    return at > here || (at == here && (permille ?? 0) >= (this.permille ?? 0));
  }

  /// Replies posted since the thread was read, out of the [replies] a list counts now; 0 when not known.
  int newRepliesOf(int? replies) {
    final seen = seenReplies;
    if (seen == null || replies == null || replies <= seen) {
      return 0;
    }
    return replies - seen;
  }

  @override
  bool operator ==(Object other) => other is ReadingProgress && sameRecordAs(other) && other.permille == permille;

  @override
  int get hashCode => Object.hash(page, pid, floor, seenReplies, permille);

  @override
  String toString() =>
      'ReadingProgress(page: $page, pid: $pid, floor: $floor, seenReplies: $seenReplies, permille: $permille)';
}
