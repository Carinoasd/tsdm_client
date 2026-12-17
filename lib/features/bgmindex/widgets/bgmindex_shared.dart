import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

/// How long the message of a write stays with its undo button (the web page's toast with an undo: 9 seconds).
const Duration bgmIndexUndoShown = Duration(seconds: 9);

/// The page of subject [sid] on Bangumi. Bangumi's own site, not the forum's: the same for every forum the app is
/// built for.
String bgmIndexSubjectUrl(int sid) => 'https://bgm.tv/subject/$sid';

/// The words of [e], a failure of the editor's endpoint (`bgmindex:mod`), for the member, in [t] (taken before the
/// request went out: the page may be gone by the answer). [write] whether a write failed: an answer that could not be
/// read leaves its outcome unknown then. `busy` asks to try again later; a limited Bangumi is added as a note.
///
/// The editor's endpoint refuses with `no_permission` a member who may edit no forum (or not the one asked): that is
/// about the right to fix the index, not to view the board, so it never says the wall's 「no permission to view」.
String bgmIndexFailureText(Translations t, BgmIndexException e, {bool write = false}) {
  final tr = t.bgmIndex.errors;
  final text = switch (e.kind) {
    BgmIndexFailure.busy => tr.busy,
    // A refused write says it as the web page's fail() does (没有权限); a refused read is the lost right to fix.
    BgmIndexFailure.noPermission when write => t.bgmIndex.edit.writeNoPermission,
    BgmIndexFailure.noPermission => tr.notEditor,
    BgmIndexFailure.noThread => tr.noThread,
    BgmIndexFailure.noSubject => tr.noSubject,
    BgmIndexFailure.badSubject => tr.badSubject,
    BgmIndexFailure.notEditor => tr.notEditor,
    BgmIndexFailure.outcomeUnknown => tr.unknownOutcome,
    BgmIndexFailure.unreadable when write => tr.unknownOutcome,
    // Any other failure of a write (an older plugin's `bad_op`, a second `bad_request`, another error or status):
    // nothing changed (the web page says 操作失败).
    _ when write => t.bgmIndex.edit.writeFailed,
    _ => tr.failed,
  };
  return e.limited ? t.general.withNote(text: text, note: tr.limited) : text;
}

/// Whether a write that failed with [e] may have been carried out all the same (no answer, or one that could not be
/// read): what the page shows is read again then, and nothing is sent again.
bool bgmIndexOutcomeUnknown(BgmIndexException e) =>
    e.kind == BgmIndexFailure.outcomeUnknown || e.kind == BgmIndexFailure.unreadable;

/// The route extra the poster wall of forum [fid] passes when it opens the editor: the editor's link back to the wall
/// then pops back to it (the wall reloads when the index changed) instead of stacking another wall, which would
/// download the whole wall again.
final class BgmIndexFromWall {
  /// Constructor.
  const BgmIndexFromWall(this.fid);

  /// The forum of the wall the editor was opened from.
  final int fid;
}
