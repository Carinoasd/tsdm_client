import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_edit_scope.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_labels.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';

/// The name of [item] as the editor shows it (`mod.js` `title`: the Chinese name when there is one): the Chinese name
/// for a Chinese reader, in the member's script, else the original name, which is never converted (its kanji are not
/// Chinese text). The same choice as the names of the music wall (`bgmMusicReleaseName`).
String bgmMusicEditItemTitle(BuildContext context, BgmMusicItem item) {
  if (item.cn.isNotEmpty && (bgmMusicLocaleOf(context) != AppLocale.en || item.name.isEmpty)) {
    return context.displayText(item.cn);
  }
  return item.name;
}

/// A release as the web page's `chip()` shows it: the cover, the name, the artists and the year; a candidate
/// ([ghost]) is drawn fainter with its score. Without [onOpen] it is plain text (the web page's chip without a link).
class BgmMusicEditReleaseChip extends StatelessWidget {
  /// Constructor.
  const BgmMusicEditReleaseChip({
    required this.item,
    required this.dataSaver,
    required this.onOpen,
    required this.openLabel,
    this.ghost = false,
    super.key,
  });

  /// The release.
  final BgmMusicItem item;

  /// When the cover is held back.
  final DataSaverMode dataSaver;

  /// Open it; null when there is nothing to open.
  final VoidCallback? onOpen;

  /// What opening it does, for a screen reader and as the tooltip: the chip itself only names the release.
  final String openLabel;

  /// A candidate, not a link: drawn fainter, with its score.
  final bool ghost;

  /// The side of the square cover.
  static const double coverSize = 40;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.edit;
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final title = bgmMusicEditItemTitle(context, item);
    // An artist's own name is never converted, and a year is a number.
    final caption = [item.artist, bgmMusicYear(item.date)].where((e) => e.isNotEmpty).join(' · ');
    final score = item.score;
    final empty = ColoredBox(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Icon(Icons.album_outlined, size: 20, color: theme.colorScheme.onSurfaceVariant),
    );
    final body = Padding(
      padding: const EdgeInsets.all(4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox.square(
              dimension: coverSize,
              // Held back by the data saver, missing or broken: the empty sleeve, as the web page drops a broken one.
              child: item.image.isEmpty || (DataSaver.holdsBack(context, dataSaver) ?? true)
                  ? empty
                  : CachedImage(
                      item.image,
                      width: coverSize,
                      height: coverSize,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => empty,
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
                if (caption.isNotEmpty)
                  Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.bodySmall),
                if (ghost && score != null) Text(tr.score(score: score.toStringAsFixed(2)), style: textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
    return Opacity(
      opacity: ghost ? 0.72 : 1,
      child: onOpen == null
          ? body
          : Tooltip(
              message: openLabel,
              child: Semantics(
                link: true,
                child: InkWell(onTap: onOpen, borderRadius: BorderRadius.circular(6), child: body),
              ),
            ),
    );
  }
}

/// From this width on the rows show their check boxes at all times, as the web page's rows do (a window with a mouse,
/// where a long press is no habit); narrower, selecting starts with a long press.
const double bgmMusicEditAlwaysCheckWidth = 1000;

/// The least height of a link to a thread in the editor's rows and log: a target a finger hits, not only the line of
/// its text.
const double bgmMusicEditLinkHeight = 40;

/// A thread of a tab of the editor, as the web page's `L.row` shows it: its title (opening the thread), id, board,
/// author and date, on the excluded tab whether the plugin skipped it or an editor excluded it, what the plugin read
/// from the title, why the plugin doubts it, its releases or best candidate, and the actions of its tab.
///
/// A long press starts selecting (its hint says so to a screen reader); while selecting a tap selects. With
/// [alwaysCheck] the check box shows before selecting too, and checking it starts selecting. The row the keyboard
/// points at ([current]) is marked with a bar on its start edge, as the web page's `.m-row.cur`.
class BgmMusicEditRow extends StatelessWidget {
  /// Constructor.
  const BgmMusicEditRow({
    required this.row,
    required this.tab,
    required this.showForum,
    required this.selecting,
    required this.selected,
    required this.current,
    required this.dataSaver,
    required this.onToggle,
    required this.onPoint,
    required this.onOpenThread,
    required this.onOpenRelease,
    required this.onOpenCandidate,
    required this.onAssign,
    required this.onConfirm,
    required this.onExclude,
    required this.onRequeue,
    required this.onRematch,
    this.alwaysCheck = false,
    super.key,
  });

  /// The thread.
  final BgmMusicModRow row;

  /// The tab it is on.
  final BgmMusicEditTab tab;

  /// Name its board (the member edits several).
  final bool showForum;

  /// Show the check box.
  final bool selecting;

  /// Whether it is selected.
  final bool selected;

  /// The keyboard points at it.
  final bool current;

  /// When the covers are held back.
  final DataSaverMode dataSaver;

  /// Show the check box before selecting too (a wide window).
  final bool alwaysCheck;

  /// Select it or not.
  final VoidCallback onToggle;

  /// Put the keyboard's cursor on it (a tap on the row outside its links and buttons, not while selecting).
  final VoidCallback onPoint;

  /// Open the thread.
  final VoidCallback onOpenThread;

  /// Open the editor's page of a release the thread is linked to.
  final void Function(BgmMusicItem item) onOpenRelease;

  /// Open the page of the best candidate (the link the plugin gives for a look).
  final void Function(BgmMusicItem item) onOpenCandidate;

  /// Open the assignment of its releases.
  final VoidCallback onAssign;

  /// Confirm its match (the doubt tab).
  final VoidCallback onConfirm;

  /// Exclude it.
  final VoidCallback onExclude;

  /// Put it back in the queue (the excluded tab, a thread an editor excluded).
  final VoidCallback onRequeue;

  /// Match it again now (the excluded tab, a thread the plugin skipped).
  final VoidCallback onRematch;

  Widget _tag(BuildContext context, String text, {required bool warn}) {
    final colorScheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: warn ? colorScheme.errorContainer : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: warn ? colorScheme.onErrorContainer : colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t.bgmMusic;
    final tr = t.edit;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final subject = context.displayText(row.subject);
    final skipped = row.status == BgmMusicModRow.statusSkipped;
    final excludedTab = tab == BgmMusicEditTab.excluded;

    // What the plugin read from the title: words of the thread, shown in the member's script as its title is.
    final parsedText = [row.title, row.artist].where((e) => e.isNotEmpty).map(context.displayText).join(' · ');

    final meta = [
      '#${row.tid}',
      if (showForum && row.forum.isNotEmpty) context.displayText(row.forum),
      if (row.author.isNotEmpty) row.author,
      if (row.date.isNotEmpty) row.date,
    ].join(' · ');

    final best = row.best;
    final releases = <Widget>[
      if (row.links.isNotEmpty)
        for (final link in row.links)
          BgmMusicEditReleaseChip(
            key: ValueKey('bgmmusic-edit-chip-${row.tid}-${link.sid}'),
            item: link,
            dataSaver: dataSaver,
            openLabel: tr.openRelease(name: bgmMusicEditItemTitle(context, link)),
            // Only a release the index knows by an id has a page of the editor.
            onOpen: link.hasId ? () => onOpenRelease(link) : null,
          )
      else if (best != null) ...[
        Text(tr.bestCandidate, style: textTheme.labelSmall),
        BgmMusicEditReleaseChip(
          key: ValueKey('bgmmusic-edit-best-${row.tid}'),
          item: best,
          dataSaver: dataSaver,
          ghost: true,
          openLabel: tr.openCandidate(name: bgmMusicEditItemTitle(context, best)),
          // A candidate may not be in the index yet: it has no page of the editor, only the plugin's link for a look.
          onOpen: best.openLink.isNotEmpty ? () => onOpenCandidate(best) : null,
        ),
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
          onTap: selecting ? onToggle : onPoint,
          child: _cursorBar(
            context,
            Padding(
              // The cursor's bar takes its width from the start padding: the row does not shift under it. No top
              // padding: the title's own target height spaces it from the row above.
              padding: EdgeInsetsDirectional.fromSTEB(current && !selected ? 9 : 12, 0, 12, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (selecting || alwaysCheck)
                    Checkbox(
                      key: ValueKey('bgmmusic-edit-check-${row.tid}'),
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
                            key: ValueKey('bgmmusic-edit-title-${row.tid}'),
                            onTap: selecting ? onToggle : onOpenThread,
                            // A finger's target even for a title of one line: on a phone it is the only way to the
                            // thread from the row.
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: bgmMusicEditLinkHeight),
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                widthFactor: 1,
                                child: Text(
                                  subject,
                                  style: textTheme.titleSmall?.copyWith(color: colorScheme.primary),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Text(meta, style: textTheme.bodySmall),
                        // What the plugin read from the title and the number of candidates it found: both the
                        // thread's, not a property of a release chip below.
                        if (parsedText.isNotEmpty || row.candidates > 0)
                          Wrap(
                            spacing: 8,
                            children: [
                              if (parsedText.isNotEmpty)
                                Text(
                                  tr.parsed(text: parsedText),
                                  key: ValueKey('bgmmusic-edit-parsed-${row.tid}'),
                                  style: textTheme.bodySmall,
                                ),
                              if (row.candidates > 0)
                                Text(
                                  tr.candidates(n: row.candidates),
                                  key: ValueKey('bgmmusic-edit-ncand-${row.tid}'),
                                  style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                                ),
                            ],
                          ),
                        if (excludedTab || row.doubts.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              if (excludedTab)
                                KeyedSubtree(
                                  key: ValueKey('bgmmusic-edit-kind-${row.tid}'),
                                  child: _tag(context, skipped ? tr.skipped : tr.excludedByEditor, warn: false),
                                ),
                              // The plugin's own sentences, in the member's script.
                              for (final doubt in row.doubts) _tag(context, context.displayText(doubt), warn: true),
                            ],
                          ),
                        ],
                        if (releases.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: releases,
                          ),
                        ],
                        // While selecting, the bar at the bottom acts on the selection: the row's own actions step aside.
                        if (!selecting)
                          Wrap(
                            spacing: 4,
                            children: [
                              TextButton(
                                key: ValueKey('bgmmusic-edit-assign-${row.tid}'),
                                onPressed: onAssign,
                                child: Text(tr.assignRow),
                              ),
                              if (tab == BgmMusicEditTab.doubt)
                                TextButton(
                                  key: ValueKey('bgmmusic-edit-confirm-${row.tid}'),
                                  onPressed: onConfirm,
                                  child: Text(tr.confirmRow),
                                ),
                              // A thread the plugin skipped as "not a release" would be skipped again from the
                              // queue: it is matched again at once instead (`mod.js` `L.row`).
                              if (excludedTab && skipped)
                                TextButton(
                                  key: ValueKey('bgmmusic-edit-rematch-${row.tid}'),
                                  onPressed: onRematch,
                                  child: Text(tr.rematchRow),
                                )
                              else if (excludedTab)
                                TextButton(
                                  key: ValueKey('bgmmusic-edit-requeue-${row.tid}'),
                                  onPressed: onRequeue,
                                  child: Text(tr.restoreRow),
                                )
                              else
                                TextButton(
                                  key: ValueKey('bgmmusic-edit-exclude-${row.tid}'),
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
      key: ValueKey('bgmmusic-edit-cursor-${row.tid}'),
      decoration: BoxDecoration(
        border: BorderDirectional(start: BorderSide(color: Theme.of(context).colorScheme.primary, width: 3)),
      ),
      child: child,
    );
  }
}
