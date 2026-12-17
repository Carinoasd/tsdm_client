import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/features/bgmindex/widgets/edit_scope.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';

/// A Bangumi subject as the web page's `chip()` shows it: the cover, the title (the Chinese one when there is one),
/// the kind and the year; it opens the subject on Bangumi. A candidate's score is shown after it.
class BgmIndexEditSubjectChip extends StatelessWidget {
  /// Constructor.
  const BgmIndexEditSubjectChip({required this.item, required this.onOpen, this.ghost = false, super.key});

  /// The subject.
  final BgmIndexItem item;

  /// Open the subject.
  final VoidCallback onOpen;

  /// A candidate, not a link: drawn fainter, with its score.
  final bool ghost;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmIndex.edit;
    final textTheme = Theme.of(context).textTheme;
    final title = bgmIndexItemTitle(context, item);
    final kind = bgmIndexKindText(context, item);
    final year = bgmIndexYear(item.date);
    final caption = [kind, year].where((e) => e.isNotEmpty).join(' · ');
    final score = item.score;
    return Opacity(
      opacity: ghost ? 0.72 : 1,
      child: Semantics(
        link: true,
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: SizedBox(
                    width: 34,
                    height: 48,
                    child: item.image.isEmpty
                        ? ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest)
                        : CachedImage(
                            item.image,
                            width: 34,
                            height: 48,
                            fit: BoxFit.cover,
                            // A cover that fails to load leaves the empty box, as the web page drops a broken one.
                            errorBuilder: (_, _, _) =>
                                ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest),
                          ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      if (caption.isNotEmpty) Text(caption, style: textTheme.bodySmall),
                      if (ghost && score != null)
                        Text(tr.score(score: score.toStringAsFixed(2)), style: textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// From this width on the rows show their check boxes at all times, as the web page's rows do (a window with a mouse,
/// where a long press is no habit); narrower, selecting starts with a long press.
const double bgmIndexEditAlwaysCheckWidth = 1000;

/// A thread of a tab of the editor, as the web page's `L.row` shows it: its title (opening the thread), id, forum,
/// author and date, the names the plugin read from the title, why the plugin doubts it, its subjects or best
/// candidate, and the actions of its tab.
///
/// A long press starts selecting (its hint says so to a screen reader); while selecting a tap selects. With
/// [alwaysCheck] the check box shows before selecting too, and checking it starts selecting. The row the keyboard
/// points at ([current]) is marked with a bar on its start edge, as the web page's `.m-row.cur`.
class BgmIndexEditRow extends StatelessWidget {
  /// Constructor.
  const BgmIndexEditRow({
    required this.row,
    required this.tab,
    required this.showForum,
    required this.selecting,
    required this.selected,
    required this.current,
    required this.onToggle,
    required this.onOpenThread,
    required this.onOpenSubject,
    required this.onAssign,
    required this.onConfirm,
    required this.onExclude,
    required this.onRequeue,
    this.alwaysCheck = false,
    super.key,
  });

  /// The thread.
  final BgmIndexModRow row;

  /// The tab it is on.
  final BgmIndexEditTab tab;

  /// Name its forum (the member edits several).
  final bool showForum;

  /// Show the check box.
  final bool selecting;

  /// Whether it is selected.
  final bool selected;

  /// The keyboard points at it.
  final bool current;

  /// Show the check box before selecting too (a wide window).
  final bool alwaysCheck;

  /// Select it or not.
  final VoidCallback onToggle;

  /// Open the thread.
  final VoidCallback onOpenThread;

  /// Open the subject of the id given on Bangumi.
  final void Function(int sid) onOpenSubject;

  /// Open the assignment of its subjects.
  final VoidCallback onAssign;

  /// Confirm its match (the doubt tab).
  final VoidCallback onConfirm;

  /// Exclude it.
  final VoidCallback onExclude;

  /// Put it back in the queue (the excluded tab).
  final VoidCallback onRequeue;

  @override
  Widget build(BuildContext context) {
    final t = context.t.bgmIndex;
    final tr = t.edit;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final subject = context.displayText(row.subject);

    final parsed = row.names.isEmpty
        ? null
        : [
            tr.parsed(names: row.names.take(2).map(context.displayText).join(' | ')),
            if (row.seasons case (final from, final to)) tr.season(range: to > 0 ? '$from-$to' : '$from'),
            if (row.movie) t.kinds.movie,
          ].join(' · ');

    final meta = [
      '#${row.tid}',
      if (showForum && row.forum.isNotEmpty) context.displayText(row.forum),
      if (row.author.isNotEmpty) row.author,
      if (row.date.isNotEmpty) row.date,
    ].join(' · ');

    final best = row.best;
    final subjects = row.links.isNotEmpty
        ? [
            for (final link in row.links) BgmIndexEditSubjectChip(item: link, onOpen: () => onOpenSubject(link.sid)),
          ]
        : [
            if (best != null) ...[
              Text(tr.bestCandidate, style: textTheme.labelSmall),
              BgmIndexEditSubjectChip(item: best, ghost: true, onOpen: () => onOpenSubject(best.sid)),
            ],
          ];

    return Material(
      color: selected
          ? colorScheme.secondaryContainer
          : current
          ? colorScheme.surfaceContainerHigh
          : colorScheme.surface,
      child: Semantics(
        onLongPressHint: tr.select,
        child: InkWell(
          onLongPress: onToggle,
          onTap: selecting ? onToggle : null,
          child: _cursorBar(
            context,
            Padding(
              // The cursor's bar takes its width from the start padding: the row does not shift under it.
              padding: EdgeInsetsDirectional.fromSTEB(current && !selected ? 9 : 12, 8, 12, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (selecting || alwaysCheck)
                    Checkbox(
                      key: ValueKey('bgm-edit-check-${row.tid}'),
                      value: selected,
                      semanticLabel: subject,
                      onChanged: (_) => onToggle(),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // While selecting a tap on the title selects: no link to a screen reader then.
                        Semantics(
                          link: !selecting,
                          child: InkWell(
                            key: ValueKey('bgm-edit-title-${row.tid}'),
                            onTap: selecting ? onToggle : onOpenThread,
                            child: Text(subject, style: textTheme.titleSmall?.copyWith(color: colorScheme.primary)),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(meta, style: textTheme.bodySmall),
                        if (parsed != null) Text(parsed, style: textTheme.bodySmall),
                        if (row.doubts.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              for (final doubt in row.doubts)
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: colorScheme.errorContainer,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                    child: Text(
                                      context.displayText(doubt),
                                      style: textTheme.labelSmall?.copyWith(color: colorScheme.onErrorContainer),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                        if (subjects.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: subjects,
                          ),
                        ],
                        // While selecting, the bar at the bottom acts on the selection: the row's own actions step aside.
                        if (!selecting)
                          Wrap(
                            spacing: 4,
                            children: [
                              TextButton(
                                key: ValueKey('bgm-edit-assign-${row.tid}'),
                                onPressed: onAssign,
                                child: Text(tr.assignRow),
                              ),
                              if (tab == BgmIndexEditTab.doubt)
                                TextButton(
                                  key: ValueKey('bgm-edit-confirm-${row.tid}'),
                                  onPressed: onConfirm,
                                  child: Text(tr.confirmRow),
                                ),
                              if (tab == BgmIndexEditTab.excluded)
                                TextButton(
                                  key: ValueKey('bgm-edit-requeue-${row.tid}'),
                                  onPressed: onRequeue,
                                  child: Text(tr.restoreRow),
                                )
                              else
                                TextButton(
                                  key: ValueKey('bgm-edit-exclude-${row.tid}'),
                                  onPressed: onExclude,
                                  child: Text(t.actions.exclude),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// [child] with the bar of the keyboard's cursor on its start edge while the row is [current] (and not selected,
  /// whose own colour says more).
  Widget _cursorBar(BuildContext context, Widget child) {
    if (!current || selected) return child;
    return DecoratedBox(
      key: ValueKey('bgm-edit-cursor-${row.tid}'),
      decoration: BoxDecoration(
        border: BorderDirectional(start: BorderSide(color: Theme.of(context).colorScheme.primary, width: 3)),
      ),
      child: child,
    );
  }
}
