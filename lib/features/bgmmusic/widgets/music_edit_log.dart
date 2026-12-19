import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_edit_row.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// The items of an operation the log shows; the rest is counted (the web page's `L.drawLog`).
const int bgmMusicLogShown = 8;

/// The name of the log's action [action] (the plugin's `ACT`), the plugin's own word for one the app does not know.
String bgmMusicActionText(BuildContext context, String action) {
  final tr = context.t.bgmMusic.actions;
  return switch (action) {
    'assign' => tr.assign,
    'best' => tr.best,
    'exclude' => tr.exclude,
    'requeue' => tr.requeue,
    'confirm' => tr.confirm,
    'rematch' => tr.rematch,
    'move' => tr.move,
    'override' => tr.kOverride,
    'manual' => tr.manual,
    BgmMusicLogEntry.actionCleanup => tr.cleanup,
    _ => action,
  };
}

/// Whether [entry] may be undone from the log: not once every row of it is undone, and a cleanup of misfiled threads
/// only by a site administrator (the plugin skips every row of it for anyone else; `mod.js` hides the button).
/// Another member's batches are never listed for a member who is no administrator.
bool bgmMusicLogUndoable(BgmMusicLogEntry entry, {required bool admin}) =>
    !entry.undone && (entry.action != BgmMusicLogEntry.actionCleanup || admin);

/// An operation of the log: what, who, when, how many items, whether it was undone (else an undo button where
/// [bgmMusicLogUndoable]), and its first items: a thread's title with its state before and after, or the name of a
/// release that was changed.
class BgmMusicEditLogEntry extends StatelessWidget {
  /// Constructor.
  const BgmMusicEditLogEntry({
    required this.entry,
    required this.admin,
    required this.onUndo,
    required this.onOpenThread,
    this.undoing = false,
    super.key,
  });

  /// The operation.
  final BgmMusicLogEntry entry;

  /// The member is a site administrator.
  final bool admin;

  /// Undo it.
  final VoidCallback onUndo;

  /// Its undo is on its way: the button shows a spinner in place of its icon. It stays enabled so that a keyboard's
  /// focus on it is not dropped; a second press is ignored by the page.
  final bool undoing;

  /// Open the thread of the id given.
  final void Function(int tid) onOpenThread;

  @override
  Widget build(BuildContext context) {
    final t = context.t.bgmMusic;
    final tr = t.edit;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final muted = textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant);
    return Opacity(
      opacity: entry.undone ? 0.6 : 1,
      child: Card.outlined(
        margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    bgmMusicActionText(context, entry.action),
                    style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  if (entry.user.isNotEmpty) Text(entry.user, style: muted),
                  if (entry.time.isNotEmpty) Text(entry.time, style: muted),
                  Text(tr.logItems(n: entry.items.length), style: muted),
                  if (entry.undone)
                    DecoratedBox(
                      key: ValueKey('bgmmusic-edit-log-undone-${entry.batch}'),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        child: Text(tr.logUndone, style: textTheme.labelSmall),
                      ),
                    )
                  else if (bgmMusicLogUndoable(entry, admin: admin))
                    TextButton.icon(
                      key: ValueKey('bgmmusic-edit-log-undo-${entry.batch}'),
                      icon: undoing
                          ? SizedBox.square(
                              key: ValueKey('bgmmusic-edit-log-undoing-${entry.batch}'),
                              dimension: 18,
                              child: const CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.undo_outlined, size: 18),
                      label: Text(t.actions.undo),
                      onPressed: onUndo,
                    ),
                ],
              ),
              for (final item in entry.items.take(bgmMusicLogShown)) _item(context, item, muted),
              if (entry.items.length > bgmMusicLogShown)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(tr.logMore(n: entry.items.length), style: muted),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(BuildContext context, BgmMusicLogItem item, TextStyle? muted) {
    // A change of a release (its names, its hand-typed data) has no thread: the release's name, as it comes. The log
    // does not say which language that name is in (`sname` is the Chinese name when there is one, else the original),
    // and converting an original Japanese name would rewrite its kanji, so it is never converted (PAGES.md section 2).
    if (item.tid == 0) {
      final name = item.releaseName.isNotEmpty ? item.releaseName : '#${item.sid}';
      return Padding(padding: const EdgeInsets.only(top: 4), child: Text(name));
    }
    final colorScheme = Theme.of(context).colorScheme;
    final title = item.subject.isNotEmpty ? context.displayText(item.subject) : '#${item.tid}';
    // No gap: the link's own height spaces the items.
    return Wrap(
      spacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Semantics(
          link: true,
          child: InkWell(
            key: ValueKey('bgmmusic-edit-log-thread-${entry.batch}-${item.tid}'),
            onTap: () => onOpenThread(item.tid),
            // A finger's target even for a title of one line: the links of the items follow each other closely.
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: bgmMusicEditLinkHeight),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: 1,
                child: Text(title, style: TextStyle(color: colorScheme.primary)),
              ),
            ),
          ),
        ),
        // The plugin's own sentences (a state, then the releases' names), in the member's script.
        if (item.from.isNotEmpty || item.to.isNotEmpty)
          Text(
            context.t.bgmMusic.edit.logChange(from: context.displayText(item.from), to: context.displayText(item.to)),
            style: muted,
          ),
      ],
    );
  }
}
