import 'package:collection/collection.dart';
import 'package:tsdm_client/features/thread/v1/bloc/thread_bloc.dart';
import 'package:tsdm_client/shared/models/models.dart';

/// Where the thread page goes once a reply was stored: the floor to bring into view (`pid`, null when none is known)
/// on the page loaded for it (`page`; null loads the thread again as a refresh does).
typedef ReplyLanding = ({String? pid, int? page});

/// Where the page showing [thread] lands once the forum stored a reply of the account as the post [postedPid] on page
/// [postedPage] of its default order (empty and 0 when it did not tell).
///
/// A floor on screen with a part hidden until the account replies ([hasReplyLock]) is what the reply opens: its page
/// is loaded again and the list starts on that floor, as the forum's own page reloads such floors in place after a
/// quick reply. The new reply is on the last page of the thread: loading that page takes the floor that just opened
/// off the screen. Of several such floors, the first in the order shown (not every floor of a web page tells its
/// number). The copy of a hot reply on the first page is passed over (the floor it copies tells, where it is), and so
/// is a floor [hidden] says is not shown (a blocked member's: its hidden part was never on screen). A reply held for
/// moderation opens nothing: the floor is then shown as it was.
///
/// Without such a floor, the new reply: at the top of the first page when the floors were asked newest first, which a
/// refresh loads; else on [postedPage], or on the last page known when the forum did not tell (stale when the reply
/// opened a new page), loaded unless it is the first.
ReplyLanding replyLandingOf(
  ThreadState thread, {
  required String postedPid,
  required int postedPage,
  bool Function(Post post)? hidden,
}) {
  final opened = thread.postList.firstWhereOrNull(
    (e) => !e.hot && !(hidden?.call(e) ?? false) && hasReplyLock(e.data),
  );
  if (opened != null) {
    return (pid: opened.postID, page: opened.page);
  }
  final newestFirst = thread.exactOrder == 1 || (thread.exactOrder == null && (thread.reverseOrder ?? false));
  final page = postedPage > 0 ? postedPage : thread.totalPages;
  return (pid: postedPid.isEmpty ? null : postedPid, page: !newestFirst && page > 1 ? page : null);
}
