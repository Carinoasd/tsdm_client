import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

/// How long the message of a write stays with its undo button (the web page's toast with an undo: 9 seconds).
const Duration assignUndoShown = Duration(seconds: 9);

/// The search limits the web page offers, its default first in [assignDefaultLimit].
const List<int> assignLimits = [10, 25, 50, 100];

/// The web page's default search limit (`mod.js`: 25 selected).
const int assignDefaultLimit = 25;

/// The page of subject [sid] on Bangumi. Bangumi's own site, not the forum's: the same for every forum.
String assignSubjectUrl(int sid) => 'https://bgm.tv/subject/$sid';

/// The name the editor shows for [item] (`mod.js` `title()`): the Chinese name, the original one without it.
String assignTitleOf(BgmIndexItem item) => item.cn.isNotEmpty ? item.cn : item.name;

/// The year of a date `YYYY-MM-DD`, empty for none.
String assignYearOf(String date) => date.length >= 4 ? date.substring(0, 4) : date;

/// The url of a picture the plugin gives: a Bangumi cover is absolute; an attachment of the first post may be a path
/// of the forum (Discuz's `attachurl` is relative by default), read on [baseUrl] then. Empty stays empty.
String assignImageUrl(String image) {
  final url = image.trim();
  if (url.isEmpty || url.startsWith('http://') || url.startsWith('https://')) return url;
  if (url.startsWith('//')) return 'https:$url';
  return '$baseUrl/${url.startsWith('/') ? url.substring(1) : url}';
}

/// The words of [e] for the member, in [t] (taken before the request went out: the page may be gone by the answer).
/// [write] whether a write failed: an answer that could not be read leaves its outcome unknown then. `busy` asks to
/// try again later; a limited Bangumi is added as a note.
String assignFailureText(Translations t, BgmIndexException e, {bool write = false}) {
  final tr = t.bgmIndex.errors;
  final text = switch (e.kind) {
    BgmIndexFailure.busy => tr.busy,
    BgmIndexFailure.noPermission => tr.noPermission,
    BgmIndexFailure.noThread => tr.noThread,
    BgmIndexFailure.noSubject => tr.noSubject,
    BgmIndexFailure.badSubject => tr.badSubject,
    BgmIndexFailure.notEditor => tr.notEditor,
    BgmIndexFailure.outcomeUnknown => tr.unknownOutcome,
    BgmIndexFailure.unreadable when write => tr.unknownOutcome,
    _ => tr.failed,
  };
  return e.limited ? t.general.withNote(text: text, note: tr.limited) : text;
}

/// Whether a write that failed with [e] may have been carried out all the same: what the page shows is read again
/// then, and nothing is sent again.
bool assignOutcomeUnknown(BgmIndexException e) =>
    e.kind == BgmIndexFailure.outcomeUnknown || e.kind == BgmIndexFailure.unreadable;

/// The view of a load that failed with [error], with a retry ([onRetry]).
Widget assignFailureView(BuildContext context, Object error, VoidCallback onRetry) => switch (error) {
  // No answer at all: the network's own failure tells best (no network, a timeout).
  BgmIndexException(kind: BgmIndexFailure.noAnswer) => FailureView(
    failure: LoadFailure.lastRequest(),
    onRetry: onRetry,
  ),
  final BgmIndexException e => FailureView(
    failure: LoadFailure(LoadFailureKind.unknown),
    message: Text(assignFailureText(context.t, e)),
    onRetry: onRetry,
  ),
  final AppException e => FailureView(failure: LoadFailure.of(e), onRetry: onRetry),
  _ => FailureView(failure: LoadFailure(LoadFailureKind.unknown), onRetry: onRetry),
};

/// Show [message] on the app's messenger, which outlives the page: a write's message may come after the page
/// closed. [queue] keeps the bars shown before (a second write's message waits for the first one's undo).
void assignTell(String message, {SnackBarAction? action, bool queue = false}) {
  final context = snackbarKey.currentContext;
  if (context == null) return;
  showSnackBar(
    context: context,
    message: message,
    action: action,
    clearPrevious: !queue,
    duration: action == null ? null : assignUndoShown,
  );
}

/// Tell [message] of a write with an undo of its [batch] (none for batch 0) for [assignUndoShown], as the web page's
/// toast does. The undo goes through [repository] and tells what it came to even after the page closed; [onUndone]
/// runs once it was sent, whatever it came to (the page reads again what it shows), unless the account changed.
///
/// The undo is sent once: a button of a snack bar takes one press, and an undo without an answer is not sent again
/// either (its outcome is told as unknown).
void assignTellWrite({
  required Translations t,
  required String message,
  required int batch,
  required BgmIndexRepository repository,
  required String Function(BgmIndexUndoResult result) undoneText,
  VoidCallback? onUndone,
  bool queue = false,
}) {
  if (batch <= 0) {
    assignTell(message, queue: queue);
    return;
  }
  Future<void> undo() async {
    try {
      final result = await repository.undo(batch);
      assignTell(undoneText(result));
    } on IdentityChangedException {
      // Another account now: what this one did is none of its business.
      return;
    } on BgmIndexException catch (e) {
      assignTell(assignFailureText(t, e, write: true));
    }
    onUndone?.call();
  }

  assignTell(
    message,
    queue: queue,
    action: SnackBarAction(label: t.bgmIndex.actions.undo, onPressed: () => unawaited(undo())),
  );
}

/// The kind of [item] in the member's words: a known kind by its name, any other platform as Bangumi wrote it.
String assignKindText(BuildContext context, BgmIndexItem item) {
  final kinds = context.t.bgmIndex.kinds;
  return switch (item.kind) {
    BgmIndexKind.tv => kinds.tv,
    BgmIndexKind.web => kinds.web,
    BgmIndexKind.movie => kinds.movie,
    BgmIndexKind.ova => kinds.ova,
    BgmIndexKind.other => context.displayText(item.platform),
  };
}

/// The line under the name of [item] (`mod.js` `meta()`): its relation, kind, date and episodes.
String assignMetaOf(BuildContext context, BgmIndexItem item) => [
  if (item.relation.isNotEmpty) context.displayText(item.relation),
  if (item.platform.isNotEmpty) assignKindText(context, item),
  if (item.date.isNotEmpty) item.date,
  if (item.episodes > 1) context.t.bgmIndex.assign.episodes(n: item.episodes),
].join(' · ');
