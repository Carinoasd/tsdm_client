import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

/// The data saver setting, off without settings (the tests).
DataSaverMode bgmIndexDataSaver() => getIt.isRegistered<SettingsRepository>()
    ? DataSaverMode.fromIndex(getIt.get<SettingsRepository>().currentSettings.dataSaverMode)
    : DataSaverMode.off;

/// A repository of the account logged in now: [inject] (the tests'), else the account's network client.
BgmIndexRepository bgmIndexRepositoryOf(BgmIndexRepository Function()? inject) =>
    inject?.call() ?? BgmIndexRepository.network(getIt.get<NetClientProvider>(), currentUid: currentLoginUid);

/// How long the message of a write stays with its undo button (the web page's toast with an undo: 9 seconds).
const Duration bgmIndexUndoShown = Duration(seconds: 9);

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

/// The route extra the poster wall of forum [fid] passes when it opens the editor, or a work page opened from it: the
/// editor's link back to the wall then pops back to it (the wall reloads when the index changed) instead of stacking
/// another wall, which would download the whole wall again.
final class BgmIndexFromWall {
  /// Constructor.
  const BgmIndexFromWall(this.fid, {this.route});

  /// The forum of the wall the editor was opened from.
  final int fid;

  /// The route of that wall, which the editor goes back to by itself rather than by a count of pages or a route name:
  /// whatever is between them, and however the wall was opened. Null when unknown: a wall is opened instead.
  final Route<dynamic>? route;
}

/// What the editor's page of a work closes with after the work was moved as a whole (整部搬移) to work [sid] (the
/// first target when there were several): the work page that opened it shows that work instead of going back to the
/// wall because the work it showed is gone.
final class BgmIndexMoved {
  /// Constructor.
  const BgmIndexMoved(this.sid);

  /// The work the threads went to.
  final int sid;
}

/// The name the editor shows for [item] (`mod.js` `title()`): the Chinese name in the member's script, else the
/// original name as it is (Japanese: the Chinese script setting must not touch its kanji).
String bgmIndexItemTitle(BuildContext context, BgmIndexItem item) =>
    item.cn.isNotEmpty ? context.displayText(item.cn) : item.name;

/// The kind of [item] in the member's words, as the editor's `meta()` and `chip()` print it: a known kind by its name,
/// any other platform as Bangumi wrote it (empty for none). The poster wall names kinds its own way (`app.js`
/// `pfLabel`).
String bgmIndexKindText(BuildContext context, BgmIndexItem item) {
  final kinds = context.t.bgmIndex.kinds;
  return switch (item.kind) {
    BgmIndexKind.tv => kinds.tv,
    BgmIndexKind.web => kinds.web,
    BgmIndexKind.movie => kinds.movie,
    BgmIndexKind.ova => kinds.ova,
    BgmIndexKind.other => item.platform.isEmpty ? '' : context.displayText(item.platform),
  };
}

/// The view of a load of an editor's page that failed with [error], with a retry ([onRetry]).
Widget bgmIndexFailureView(BuildContext context, Object error, VoidCallback onRetry) => switch (error) {
  // No answer at all: the network's own failure tells best (no network, a timeout).
  BgmIndexException(kind: BgmIndexFailure.noAnswer) => FailureView(
    failure: LoadFailure.lastRequest(),
    onRetry: onRetry,
  ),
  final BgmIndexException e => FailureView(
    failure: LoadFailure(LoadFailureKind.unknown),
    message: Text(bgmIndexFailureText(context.t, e)),
    onRetry: onRetry,
  ),
  final AppException e => FailureView(failure: LoadFailure.of(e), onRetry: onRetry),
  _ => FailureView(failure: LoadFailure(LoadFailureKind.unknown), onRetry: onRetry),
};

/// Show [message] on the app's messenger, which outlives the page: a write's message may come after the page
/// closed. [queue] keeps the bars shown before (a second write's message waits for the first one's undo).
void bgmIndexTell(String message, {SnackBarAction? action, bool queue = false}) {
  final context = snackbarKey.currentContext;
  if (context == null) return;
  showSnackBar(
    context: context,
    message: message,
    action: action,
    clearPrevious: !queue,
    duration: action == null ? null : bgmIndexUndoShown,
  );
}

/// A write was cut short because the account changed ([IdentityChangedException]): say so instead of nothing.
/// [changesBefore] is [BgmIndexRepository.changes] before the write was sent: when it moved, the request went out
/// before the change was noticed and may have been carried out, so its outcome is unknown; otherwise nothing was
/// sent (or the plugin refused it) and the page must be opened again for the new account.
void bgmIndexTellAccountChanged(Translations t, {required int changesBefore}) => bgmIndexTell(
  BgmIndexRepository.changes.value != changesBefore ? t.bgmIndex.errors.unknownOutcome : t.general.accountChangedRetry,
);

/// Undo [batch] through [repository] and tell what it came to, also after the page that did the write closed. [onUndone]
/// runs when the undo may have changed the index (carried out, or without a readable answer): the page reads again
/// what it shows. A refusal changed nothing, and another account's page is not this one's business.
Future<void> bgmIndexUndo({
  required Translations t,
  required BgmIndexRepository repository,
  required int batch,
  VoidCallback? onUndone,
}) async {
  final before = BgmIndexRepository.changes.value;
  try {
    final result = await repository.undo(batch);
    final tr = t.bgmIndex.edit;
    bgmIndexTell(
      result.skipped > 0 ? tr.undoneSkipped(n: result.count, skipped: result.skipped) : tr.undone(n: result.count),
    );
  } on IdentityChangedException {
    // Another account now: the page is built again for it, and this undo is not its business any more.
    bgmIndexTellAccountChanged(t, changesBefore: before);
    return;
  } on BgmIndexException catch (e) {
    bgmIndexTell(bgmIndexFailureText(t, e, write: true));
    if (!bgmIndexOutcomeUnknown(e)) return;
  }
  onUndone?.call();
}

/// Tell [message] of a write with an undo of its [batch] (none for batch 0) for [bgmIndexUndoShown], as the web page's
/// toast does; the undo is [bgmIndexUndo].
///
/// The undo is sent once: a button of a snack bar takes one press, and an undo without an answer is not sent again
/// either (its outcome is told as unknown).
void bgmIndexTellWrite({
  required Translations t,
  required String message,
  required int batch,
  required BgmIndexRepository repository,
  VoidCallback? onUndone,
  bool queue = false,
}) {
  if (batch <= 0) {
    bgmIndexTell(message, queue: queue);
    return;
  }
  bgmIndexTell(
    message,
    queue: queue,
    action: SnackBarAction(
      label: t.bgmIndex.actions.undo,
      onPressed: () => unawaited(bgmIndexUndo(t: t, repository: repository, batch: batch, onUndone: onUndone)),
    ),
  );
}
