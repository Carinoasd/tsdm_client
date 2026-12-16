import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/date_time.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/utils/draft_autosaver.dart';
import 'package:tsdm_client/features/local_draft/utils/draft_text.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/show_dialog.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';

/// A draft kept on this device offered to the editor of its target: "有未送出的草稿（時間）", what it says in a few words,
/// and the choice to restore or discard it.
class DraftOfferBanner extends StatelessWidget {
  /// Constructor.
  const DraftOfferBanner({required this.draft, required this.onRestore, required this.onDiscard, super.key});

  /// The draft offered.
  final LocalDraft draft;

  /// Put the draft into the editor; null while the editor may not take it (a request of the editor going on): the
  /// button is off.
  final VoidCallback? onRestore;

  /// Delete the draft.
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.localDraft;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final foreground = colorScheme.onTertiaryContainer;
    final subject = draft.subject?.trim() ?? '';
    final snippet = draftSnippet(draft.body, emoji: tr.emoji, max: 60);
    final hint = draft.key.kind == LocalDraftKind.floorReply ? draft.hint : null;
    return AppInsetBlock(
      key: const ValueKey('draft-offer-banner'),
      color: colorScheme.tertiaryContainer,
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      child: Row(
        children: [
          Icon(Icons.history_edu_outlined, size: 20, color: foreground),
          sizedBoxW12H12,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // The banner comes once the store was read, after the editor took the focus: a screen reader
                // would not tell that a draft can be restored. The title is a live region, read out as it appears.
                Semantics(
                  liveRegion: true,
                  child: Text(
                    draft.maybeSent
                        ? tr.offerMaybeSent(time: draft.updatedAt.yyyyMMDDHHMM())
                        : tr.offer(time: draft.updatedAt.yyyyMMDDHHMM()),
                    style: textTheme.labelLarge?.copyWith(color: foreground, fontWeight: FontWeight.bold),
                  ),
                ),
                if (hint != null && hint.isNotEmpty)
                  Text(
                    hint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(color: foreground),
                  ),
                if (subject.isNotEmpty || snippet.isNotEmpty)
                  Text(
                    [subject, snippet].where((e) => e.isNotEmpty).join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(color: foreground.withValues(alpha: 0.8)),
                  ),
              ],
            ),
          ),
          TextButton(
            key: const ValueKey('draft-offer-restore'),
            style: TextButton.styleFrom(foregroundColor: foreground, visualDensity: VisualDensity.compact),
            onPressed: onRestore,
            child: Text(tr.restore),
          ),
          TextButton(
            key: const ValueKey('draft-offer-discard'),
            style: TextButton.styleFrom(foregroundColor: foreground, visualDensity: VisualDensity.compact),
            onPressed: onDiscard,
            child: Text(tr.discard),
          ),
        ],
      ),
    );
  }
}

/// Discard the draft [saver] offers ([DraftAutosaver.discardOffer]) from its [DraftOfferBanner], and say so with the
/// choice to take it back: the discard button sits right beside the restore button.
///
/// The message is lifted above the keyboard, which the pages of the editors do not resize for. The draft is put back
/// through [saver] and its store ([DraftAutosaver.undoDiscard]), never this context: the message may outlive the page.
///
/// A message already shown is not cleared, this one waits behind it: the banner stays while something else is written
/// and sent, and that message may tell the send failed, with the only way on (look before sending again, go on in the
/// browser).
void discardOfferedDraft(BuildContext context, DraftAutosaver saver) {
  final discarded = saver.discardOffer();
  if (discarded == null) {
    return;
  }
  final tr = context.t.localDraft;
  showSnackBar(
    context: context,
    message: tr.deleted,
    bottomInset: MediaQuery.viewInsetsOf(context).bottom,
    action: SnackBarAction(label: tr.undo, onPressed: () => unawaited(saver.undoDiscard(discarded))),
  );
}

/// Tell the user each time the drafts of the editor of [saver] could not be written to the device
/// ([DraftAutosaver.writeFailures]): what the editor holds stays only in memory, lost when the app is closed. Cancel
/// the subscription with the editor.
///
/// The message is lifted above the keyboard, as [discardOfferedDraft]'s. While something covers the editor's page (the
/// emoji, colour or mention sheet, a dialog) it is told on a dialog over it instead: a bar is drawn in the page under
/// the sheet and times out unseen, and the editor tells a failure once until a write goes through again.
StreamSubscription<void> tellDraftWriteFailures(BuildContext context, DraftAutosaver saver) =>
    saver.writeFailures.listen((_) {
      if (!context.mounted) {
        return;
      }
      final tr = context.t.localDraft;
      if (ModalRoute.of(context)?.isCurrent == false) {
        unawaited(showMessageSingleButtonDialog(context: context, title: tr.title, message: tr.writeFailed));
        return;
      }
      showSnackBar(
        context: context,
        message: tr.writeFailed,
        bottomInset: MediaQuery.viewInsetsOf(context).bottom,
        showCloseIcon: true,
        duration: const Duration(seconds: 8),
      );
    });
