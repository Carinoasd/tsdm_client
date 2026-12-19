import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart' show bgmIndexTell;
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

/// A read repository of the account logged in now: [inject] (the tests'), else the account's network client.
BgmMusicRepository bgmMusicRepositoryOf(BgmMusicRepository Function()? inject) =>
    inject?.call() ?? BgmMusicRepository.network(getIt.get<NetClientProvider>(), currentUid: currentLoginUid);

/// The failure of a music index that could not be shown, for a [FailureView]: the plugin's reason in the index's
/// words. A guest refused a board is asked to log in (the view's login button).
LoadFailure bgmMusicAccessFailure(BuildContext context, BgmMusicAccess access) {
  final tr = context.t.bgmMusic.errors;
  return switch (access) {
    BgmMusicDisabled() => LoadFailure(LoadFailureKind.forumMessage, message: tr.disabled),
    BgmMusicForbidden(:final code, :final login) => LoadFailure(
      login ? LoadFailureKind.needLogin : LoadFailureKind.forumMessage,
      message: code == 'forum_password' ? tr.forumPassword : tr.noPermission,
    ),
    BgmMusicPluginAbsent() => LoadFailure(LoadFailureKind.forumMessage, message: tr.pluginMissing),
    BgmMusicUnanswered() || BgmMusicAvailable() => LoadFailure(LoadFailureKind.forumMessage, message: tr.failed),
  };
}

/// Whether an index refused for [access] is worth asking again from its failure view: no answer came, or a guest may
/// log in.
bool bgmMusicAccessRetries(BgmMusicAccess access) =>
    access is BgmMusicUnanswered || (access is BgmMusicForbidden && access.login);

/// The words of [e], a failure of the plugin's details or of its editor (`bgmmusic:mod`), for the member, in [t]
/// (taken before the request went out: the page may be gone by the answer). [write] whether a write failed: an answer
/// that could not be read leaves its outcome unknown then. A limited outside site is added as a note.
///
/// The words are the web page's own (`mod.js` `fail()`, EDITOR.md section 6). The editor refuses with
/// `no_permission` a member who may edit no music board, or not the release asked: that is about the right to fix
/// the index, not to view the board, so it never says the wall's "no permission to view".
String bgmMusicFailureText(Translations t, BgmMusicException e, {bool write = false}) {
  final tr = t.bgmMusic.errors;
  final text = switch (e.kind) {
    BgmMusicFailure.busy => tr.busy,
    // A refused write says it as the web page does (没有权限); a refused read is the lost right to fix.
    BgmMusicFailure.noPermission when write => t.bgmMusic.writes.noPermission,
    BgmMusicFailure.noPermission || BgmMusicFailure.notEditor => tr.notEditor,
    BgmMusicFailure.notUpgraded => tr.notUpgraded,
    BgmMusicFailure.noThread => tr.noThread,
    BgmMusicFailure.noSubject => tr.noSubject,
    BgmMusicFailure.badSubject => tr.badSubject,
    BgmMusicFailure.noName => tr.noName,
    BgmMusicFailure.tooFast => tr.tooFast,
    BgmMusicFailure.outcomeUnknown => tr.unknownOutcome,
    BgmMusicFailure.unreadable when write => tr.unknownOutcome,
    // Any other failure of a write (`bad_op`, a second `bad_request`, another error or status): nothing changed (the
    // web page says 操作失败).
    _ when write => t.bgmMusic.writes.failed,
    BgmMusicFailure.badOp ||
    BgmMusicFailure.badRequest ||
    BgmMusicFailure.noAnswer ||
    BgmMusicFailure.unreadable ||
    BgmMusicFailure.other => tr.failed,
  };
  return e.limited ? t.general.withNote(text: text, note: tr.limited) : text;
}

/// Whether a write that failed with [e] may have been carried out all the same (no answer, or one that could not be
/// read): what the page shows is read again then, and nothing is sent again.
bool bgmMusicOutcomeUnknown(BgmMusicException e) =>
    e.kind == BgmMusicFailure.outcomeUnknown || e.kind == BgmMusicFailure.unreadable;

/// The view of a load that failed with [error], with a retry ([onRetry]).
///
/// A member who may not edit is told so as the editor's list tells it ([bgmMusicNoEditorView]), on whichever of the
/// editor's pages finds out, rather than as a load failure: the pages of the editor lie over one another, and an
/// account switched under them reaches each of them.
Widget bgmMusicFailureView(BuildContext context, Object error, VoidCallback onRetry) => switch (error) {
  BgmMusicException(kind: BgmMusicFailure.notEditor || BgmMusicFailure.noPermission) => bgmMusicNoEditorView(
    context,
    onRetry: onRetry,
  ),
  // No answer at all: the network's own failure tells best (no network, a timeout).
  BgmMusicException(kind: BgmMusicFailure.noAnswer) => FailureView(
    failure: LoadFailure.lastRequest(),
    onRetry: onRetry,
  ),
  final BgmMusicException e => FailureView(
    failure: LoadFailure(LoadFailureKind.unknown),
    message: Text(bgmMusicFailureText(context.t, e)),
    onRetry: onRetry,
  ),
  final AppException e => FailureView(failure: LoadFailure.of(e), onRetry: onRetry),
  _ => FailureView(failure: LoadFailure(LoadFailureKind.unknown), onRetry: onRetry),
};

/// The editor may not be used: not an editor, not logged in, or a forum still updating the plugin. The words fit all
/// three, and the last two pass: asking again is offered ([onRetry], null while a read is out), and Back.
Widget bgmMusicNoEditorView(BuildContext context, {required VoidCallback? onRetry}) {
  final t = context.t;
  return AppStateView(
    key: const ValueKey('bgmmusic-no-editor'),
    icon: Icons.block_outlined,
    error: true,
    message: t.bgmMusic.edit.noEditor,
    detail: t.bgmMusic.edit.noEditorDetail,
    action: Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.center,
      children: [
        FilledButton.tonal(
          key: const ValueKey('bgmmusic-edit-retry'),
          onPressed: onRetry,
          child: Text(t.general.retry),
        ),
        TextButton(
          key: const ValueKey('bgmmusic-edit-back'),
          onPressed: () async => Navigator.of(context).maybePop(),
          child: Text(t.bgmMusic.edit.back),
        ),
      ],
    ),
  );
}

/// What the editor's page of a release closes with after every thread of the release was moved to release [sid]
/// (the first target when there were several): the release page that opened it shows that release instead of a
/// release that has no thread left.
final class BgmMusicMoved {
  /// Constructor.
  const BgmMusicMoved(this.sid);

  /// The release the threads went to.
  final int sid;
}

/// An editor's repository of the account logged in now: [inject] (the tests'), else the account's network client.
BgmMusicModRepository bgmMusicModRepositoryOf(BgmMusicModRepository Function()? inject) =>
    inject?.call() ?? BgmMusicModRepository.network(getIt.get<NetClientProvider>(), currentUid: currentLoginUid);

/// Show [message] on the app's messenger, which outlives the page: a write's message may come after the page closed
/// (the anime index's editor tells its writes the same way). With [action], for the nine seconds of the web page's
/// toast with an undo; [queue] keeps the bars shown before.
void bgmMusicTell(String message, {SnackBarAction? action, bool queue = false}) =>
    bgmIndexTell(message, action: action, queue: queue);

/// A write was cut short because the account changed ([IdentityChangedException]): say so instead of nothing.
/// [changesBefore] is [bgmMusicChanges] before the write was sent: when it moved, the request went out before the
/// change was noticed and may have been carried out, so its outcome is unknown; otherwise nothing was sent (or the
/// plugin refused it) and the page must be opened again for the new account.
void bgmMusicTellAccountChanged(Translations t, {required int changesBefore}) => bgmMusicTell(
  bgmMusicChanges.value != changesBefore ? t.bgmMusic.errors.unknownOutcome : t.general.accountChangedRetry,
);

/// Undo [batch] through [repository] and tell what it came to, also after the page that did the write closed.
///
/// A large batch is undone in parts (`op=undo` works some twenty seconds a call): while rows are left, the message
/// keeps its undo button, which undoes the same batch again (mod.js keeps the button the same way). [onUndone] runs
/// when the undo may have changed the index (carried out, or without a readable answer): an editor's page reads
/// again what it lists; the pages of the index read by themselves ([bgmMusicChanges]). A refusal changed nothing,
/// and another account's page is not this one's business.
Future<void> bgmMusicUndo({
  required Translations t,
  required BgmMusicModRepository repository,
  required int batch,
  VoidCallback? onUndone,
}) async {
  final before = bgmMusicChanges.value;
  try {
    final result = await repository.undo(batch);
    final tr = t.bgmMusic.writes;
    final n = result.count;
    final message = switch ((result.skipped > 0, result.left > 0)) {
      (false, false) => tr.undone(n: n),
      (true, false) => tr.undoneSkipped(n: n, skipped: result.skipped),
      (false, true) => tr.undoneLeft(n: n, left: result.left),
      (true, true) => tr.undoneSkippedLeft(n: n, skipped: result.skipped, left: result.left),
    };
    bgmMusicTell(
      message,
      action: result.left > 0
          ? SnackBarAction(
              label: t.bgmMusic.actions.undo,
              onPressed: () => unawaited(bgmMusicUndo(t: t, repository: repository, batch: batch, onUndone: onUndone)),
            )
          : null,
    );
  } on IdentityChangedException {
    // Another account now: the page is built again for it, and this undo is not its business any more.
    bgmMusicTellAccountChanged(t, changesBefore: before);
    return;
  } on BgmMusicException catch (e) {
    bgmMusicTell(bgmMusicFailureText(t, e, write: true));
    if (!bgmMusicOutcomeUnknown(e)) return;
  }
  onUndone?.call();
}

/// Tell [message] of a write with an undo of its [batch] (none for batch 0: a refresh cannot be undone) for nine
/// seconds, as the web page's toast does; the undo is [bgmMusicUndo].
///
/// The undo of one message is sent once: a button of a snack bar takes one press, and an undo without an answer is
/// not sent again either (its outcome is told as unknown).
void bgmMusicTellWrite({
  required Translations t,
  required String message,
  required int batch,
  required BgmMusicModRepository repository,
  VoidCallback? onUndone,
  bool queue = false,
}) {
  if (batch <= 0) {
    bgmMusicTell(message, queue: queue);
    return;
  }
  bgmMusicTell(
    message,
    queue: queue,
    action: SnackBarAction(
      label: t.bgmMusic.actions.undo,
      onPressed: () => unawaited(bgmMusicUndo(t: t, repository: repository, batch: batch, onUndone: onUndone)),
    ),
  );
}
