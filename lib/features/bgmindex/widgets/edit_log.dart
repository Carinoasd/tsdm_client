import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// The items of an operation the log shows; the rest is counted (the web page's `L.drawLog`).
const int bgmIndexLogShown = 8;

/// The name of the log's action [action] (the plugin's `ACT`), the plugin's own word for one the app does not know.
String bgmIndexActionText(BuildContext context, String action) {
  final tr = context.t.bgmIndex.actions;
  return switch (action) {
    'assign' => tr.assign,
    'best' => tr.best,
    'exclude' => tr.exclude,
    'requeue' => tr.requeue,
    'confirm' => tr.confirm,
    'rematch' => tr.rematch,
    'move' => tr.move,
    'override' => tr.kOverride,
    'cleanup' => tr.cleanup,
    _ => action,
  };
}

/// Whether [entry] may be undone from the log: not once undone, and a cleanup of misfiled threads only by an
/// administrator (the plugin skips every row of it for anyone else, `bgmindex_manage::undo`). Another member's
/// batches are never listed for a member who is no administrator.
bool bgmIndexLogUndoable(BgmIndexLogEntry entry, {required bool admin}) =>
    !entry.undone && (entry.action != 'cleanup' || admin);

/// An operation of the log: what, who, when, how many items, whether it was undone (else an undo button where
/// [bgmIndexLogUndoable]), and its first items: a thread's title with its state before and after, or a subject's name.
class BgmIndexEditLogEntry extends StatelessWidget {
  /// Constructor.
  const BgmIndexEditLogEntry({
    required this.entry,
    required this.admin,
    required this.onUndo,
    required this.onOpenThread,
    super.key,
  });

  /// The operation.
  final BgmIndexLogEntry entry;

  /// The member is an administrator.
  final bool admin;

  /// Undo it.
  final VoidCallback onUndo;

  /// Open the thread of the id given.
  final void Function(int tid) onOpenThread;

  @override
  Widget build(BuildContext context) {
    final t = context.t.bgmIndex;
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
                    bgmIndexActionText(context, entry.action),
                    style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  if (entry.user.isNotEmpty) Text(entry.user, style: muted),
                  if (entry.time.isNotEmpty) Text(entry.time, style: muted),
                  Text(tr.logItems(n: entry.items.length), style: muted),
                  if (entry.undone)
                    DecoratedBox(
                      key: ValueKey('bgm-edit-log-undone-${entry.batch}'),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        child: Text(tr.logUndone, style: textTheme.labelSmall),
                      ),
                    )
                  else if (bgmIndexLogUndoable(entry, admin: admin))
                    TextButton.icon(
                      key: ValueKey('bgm-edit-log-undo-${entry.batch}'),
                      icon: const Icon(Icons.undo_outlined, size: 18),
                      label: Text(t.actions.undo),
                      onPressed: onUndo,
                    ),
                ],
              ),
              for (final item in entry.items.take(bgmIndexLogShown)) _item(context, item, muted),
              if (entry.items.length > bgmIndexLogShown) Text(tr.logMore(n: entry.items.length), style: muted),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(BuildContext context, BgmIndexLogItem item, TextStyle? muted) {
    // An operation on a subject (a change of names): its name.
    if (item.tid == 0) {
      final name = item.subjectName.isNotEmpty ? context.displayText(item.subjectName) : '#${item.sid}';
      return Padding(padding: const EdgeInsets.only(top: 4), child: Text(name));
    }
    final colorScheme = Theme.of(context).colorScheme;
    final title = item.subject.isNotEmpty ? context.displayText(item.subject) : '#${item.tid}';
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        spacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(
            link: true,
            child: InkWell(
              onTap: () => onOpenThread(item.tid),
              child: Text(title, style: TextStyle(color: colorScheme.primary)),
            ),
          ),
          if (item.from.isNotEmpty || item.to.isNotEmpty)
            Text('${context.displayText(item.from)} → ${context.displayText(item.to)}', style: muted),
        ],
      ),
    );
  }
}
