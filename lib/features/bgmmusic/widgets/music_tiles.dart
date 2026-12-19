import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart' show bgmIndexDate;
import 'package:tsdm_client/features/bgmindex/widgets/wall_cover.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_labels.dart';
import 'package:tsdm_client/features/reading_progress/cubit/reading_progress_cubit.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/card/thread_card/thread_card.dart' show visitedTitleStyle;
import 'package:tsdm_client/widgets/scroll_behavior.dart';

/// The shape of a cover of the music index: a release is square, an artist round, a work a portrait poster (music.js
/// `cover`'s classes `sq`, `round` and none).
enum BgmMusicCoverShape {
  /// A release: a record sleeve.
  square(1),

  /// An artist: a round picture.
  round(1),

  /// A work: a poster, as on the anime index.
  portrait(1.4)
  ;

  const BgmMusicCoverShape(this.ratio);

  /// Height over width.
  final double ratio;
}

/// A cover of the music index in its [shape], with a number on its top corner ([badge], the threads) and a tag
/// along its foot ([tag], what a release is) when given. The picture is loaded as the covers of the anime index are ([WallCover]: cached,
/// held back by the data saver, the name instead of a missing picture).
class BgmMusicCover extends StatelessWidget {
  /// Constructor.
  const BgmMusicCover({
    required this.url,
    required this.placeholder,
    required this.dataSaver,
    this.shape = BgmMusicCoverShape.square,
    this.badge,
    this.tag,
    this.tapToLoad = false,
    super.key,
  });

  /// The picture, empty for none.
  final String url;

  /// What shows without the picture: the name.
  final String placeholder;

  /// When the picture is held back.
  final DataSaverMode dataSaver;

  /// Its shape.
  final BgmMusicCoverShape shape;

  /// The number on its top corner, null for none.
  final int? badge;

  /// The tag along its foot, null or empty for none.
  final String? tag;

  /// Offer a button loading a picture the data saver held back (the head of a page); a card only shows [placeholder].
  final bool tapToLoad;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final style = theme.textTheme.labelSmall?.copyWith(color: colorScheme.onSecondaryContainer);
    Widget mark(String text) => DecoratedBox(
      decoration: BoxDecoration(color: colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(6)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
    final picture = WallCover(
      key: const ValueKey('cover'),
      url: url,
      placeholder: placeholder,
      dataSaver: dataSaver,
      tapToLoad: tapToLoad,
    );
    final round = shape == BgmMusicCoverShape.round;
    final hasTag = tag != null && tag!.isNotEmpty;
    return AspectRatio(
      aspectRatio: 1 / shape.ratio,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (round) ClipOval(child: picture) else ClipRRect(borderRadius: BorderRadius.circular(10), child: picture),
          // The number in the top corner and the tag along the foot, as on the plugin's page: neither takes room
          // from the other, so the tag of a narrow card ("片头曲 · 单曲") is not cut short.
          if (badge case final n?)
            PositionedDirectional(key: const ValueKey('badge'), top: 6, end: 6, child: mark('$n')),
          if (hasTag)
            PositionedDirectional(
              key: const ValueKey('tag'),
              start: 6,
              end: 6,
              bottom: 6,
              child: Align(alignment: AlignmentDirectional.centerStart, child: mark(tag!)),
            ),
        ],
      ),
    );
  }
}

/// One cover with two lines under it in a row of a page of the music index (music.js `miniGrid`): a release of an
/// artist or of a work, another version of a release, an album holding a song.
class BgmMusicStripTile extends StatelessWidget {
  /// Constructor.
  const BgmMusicStripTile({
    required this.title,
    required this.subtitle,
    required this.cover,
    required this.dataSaver,
    required this.onTap,
    this.shape = BgmMusicCoverShape.square,
    this.badge,
    this.subtitleLines = 1,
    super.key,
  });

  /// The name.
  final String title;

  /// The line under it.
  final String subtitle;

  /// The lines [subtitle] may take: two where it is what tells the tiles apart (the other versions of a release,
  /// music.js lets that line wrap).
  final int subtitleLines;

  /// The cover, empty for none.
  final String cover;

  /// When the cover is held back.
  final DataSaverMode dataSaver;

  /// Open it.
  final VoidCallback onTap;

  /// The shape of the cover.
  final BgmMusicCoverShape shape;

  /// The number on the cover (its threads), null for none.
  final int? badge;

  /// The width of a tile.
  static const double width = 104;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final tr = context.t.bgmMusic;
    return SizedBox(
      width: width,
      child: Semantics(
        button: true,
        label: [
          title,
          subtitle,
          if (badge case final n?) tr.threads.count(n: n),
        ].where((e) => e.isNotEmpty).join(tr.labels.listSeparator),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                BgmMusicCover(url: cover, placeholder: title, dataSaver: dataSaver, shape: shape, badge: badge),
                const SizedBox(height: 4),
                Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: textTheme.bodySmall),
                Text(
                  subtitle,
                  maxLines: subtitleLines,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A row of [BgmMusicStripTile]s of one [shape] scrolling sideways. Its height is that of the tallest tile possible
/// (two lines of name), so every cover of the row sits on one line whatever the names.
///
/// A mouse can drag the row, and on a desktop a scrollbar under it shows there is more and can be dragged: the wheel
/// scrolls the page, and the plugin's page has arrows on these rows (music.js `scroller`) for the same reason.
class BgmMusicStrip extends StatefulWidget {
  /// Constructor.
  const BgmMusicStrip({
    required this.children,
    this.shape = BgmMusicCoverShape.square,
    this.subtitleLines = 1,
    super.key,
  });

  /// The tiles.
  final List<Widget> children;

  /// The lines the tiles' second line may take ([BgmMusicStripTile.subtitleLines]).
  final int subtitleLines;

  /// The shape of their covers.
  final BgmMusicCoverShape shape;

  @override
  State<BgmMusicStrip> createState() => _BgmMusicStripState();
}

class _BgmMusicStripState extends State<BgmMusicStrip> {
  // The scrollbar needs the row's own controller: a sideways list is never the primary one.
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final desktop = switch (theme.platform) {
      TargetPlatform.linux || TargetPlatform.macOS || TargetPlatform.windows => true,
      _ => false,
    };
    // Room under the tiles for the scrollbar, so that it never lies over the second lines.
    final bar = desktop ? 12.0 : 0.0;
    final height =
        BgmMusicStripTile.width * widget.shape.ratio +
        4 +
        scaler.scale((textTheme.bodySmall?.fontSize ?? 12) * 1.45) * 2 +
        scaler.scale((textTheme.labelSmall?.fontSize ?? 11) * 1.5) * widget.subtitleLines +
        8 +
        bar;
    return SizedBox(
      height: height,
      child: ScrollConfiguration(
        behavior: AllDraggableScrollBehavior(),
        child: Scrollbar(
          controller: _controller,
          thumbVisibility: desktop,
          child: ListView.separated(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(16, 0, 16, bar),
            itemCount: widget.children.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, i) => widget.children[i],
          ),
        ),
      ),
    );
  }
}

/// The strip of [releases] on a page of the music index: each with its cover, name, [subtitleOf] and its number of
/// threads, opening the release ([onOpen]).
class BgmMusicReleaseStrip extends StatelessWidget {
  /// Constructor.
  const BgmMusicReleaseStrip({
    required this.releases,
    required this.subtitleOf,
    required this.dataSaver,
    required this.onOpen,
    this.subtitleLines = 1,
    super.key,
  });

  /// The releases, in the order shown.
  final List<BgmMusicEntry> releases;

  /// The line under the name of each.
  final String Function(BgmMusicEntry release) subtitleOf;

  /// When the covers are held back.
  final DataSaverMode dataSaver;

  /// Open one.
  final void Function(BgmMusicEntry release) onOpen;

  /// The lines [subtitleOf] may take ([BgmMusicStripTile.subtitleLines]).
  final int subtitleLines;

  @override
  Widget build(BuildContext context) => BgmMusicStrip(
    subtitleLines: subtitleLines,
    children: [
      for (final e in releases)
        BgmMusicStripTile(
          key: ValueKey('bgmmusic-strip-${e.id}'),
          title: bgmMusicReleaseTitle(context, e.release),
          subtitle: subtitleOf(e),
          cover: e.release.image,
          dataSaver: dataSaver,
          badge: e.threads.length,
          subtitleLines: subtitleLines,
          onTap: () => onOpen(e),
        ),
    ],
  );
}

/// What the row of thread [t] says first (music.js `threadList`'s badge): a video or a concert recording, else
/// lossless high-resolution audio, else the name of its thread type, else plain audio.
String bgmMusicThreadBadge(BuildContext context, BgmMusicIndex index, BgmMusicThread t) {
  final tr = context.t.bgmMusic.labels;
  return switch (t.media) {
    BgmMusicMedia.mv => tr.media.mv,
    BgmMusicMedia.live => tr.media.live,
    BgmMusicMedia.audio when t.hiRes => tr.hiRes,
    BgmMusicMedia.audio => bgmMusicTypeName(context, index, t.typeId) ?? tr.media.audio,
  };
}

/// A thread of the music index (music.js `threadList`): its badge and title, then the board (when the index covers
/// several), the edition it probably is, its formats, author, date, replies and views, price and read permission.
/// A thread the member opened before is dimmed, as in the app's thread lists.
class BgmMusicThreadRow extends StatelessWidget {
  /// Constructor.
  const BgmMusicThreadRow({
    required this.thread,
    required this.badge,
    required this.onTap,
    this.forum = '',
    this.edition,
    this.onEdit,
    super.key,
  });

  /// The thread.
  final BgmMusicThread thread;

  /// What it is, in a word ([bgmMusicThreadBadge]).
  final String badge;

  /// The name of its board, empty when the index is of one board.
  final String forum;

  /// The edition of the release it probably is, null when not told.
  final BgmMusicEdition? edition;

  /// Open it.
  final VoidCallback onTap;

  /// Edit its match; null for no edit button.
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final t = thread;
    final metaStyle = textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant);
    Widget tag(String text, {Color? color, Color? onColor}) => DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        child: Text(text, style: textTheme.labelSmall?.copyWith(color: onColor)),
      ),
    );
    final meta = <Widget>[
      if (forum.isNotEmpty) tag(context.displayText(forum)),
      if (edition case final e?)
        tag(
          tr.labels.thisEdition(e: bgmMusicEditionLabel(context, download: e.download)),
          color: colorScheme.tertiaryContainer,
          onColor: colorScheme.onTertiaryContainer,
        ),
      for (final format in t.formats) tag(format),
      if (t.author.isNotEmpty) Text(t.author, style: metaStyle),
      if (t.dateline > 0) Text(bgmIndexDate(t.dateline), style: metaStyle),
      Text(
        tr.threads.stats(replies: t.replies, views: t.views),
        style: metaStyle,
      ),
      if (t.price > 0)
        Text(
          tr.threads.price(n: t.price),
          style: metaStyle?.copyWith(color: colorScheme.tertiary),
        ),
      if (t.readPerm > 0)
        Text(
          tr.threads.readPerm(n: t.readPerm),
          style: metaStyle?.copyWith(color: colorScheme.error),
        ),
    ];
    final subject = context.displayText(t.subject);
    final visited = visitMarkOf(context, '${t.tid}') != null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(end: 6),
                            child: tag(
                              badge,
                              color: colorScheme.primaryContainer,
                              onColor: colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                        TextSpan(text: subject),
                      ],
                    ),
                    // The rows lie on the page itself, not on a card.
                    style: visitedTitleStyle(
                      context,
                      textTheme.bodyMedium,
                      visited: visited,
                      background: theme.scaffoldBackgroundColor,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(spacing: 8, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: meta),
                ],
              ),
            ),
          ),
        ),
        if (onEdit case final onEdit?)
          Padding(
            padding: const EdgeInsetsDirectional.only(top: 4, end: 4),
            child: IconButton(
              key: ValueKey('bgmmusic-thread-edit-${t.tid}'),
              tooltip: tr.threads.fixThread(title: subject),
              icon: const Icon(Icons.edit_outlined),
              onPressed: onEdit,
            ),
          ),
      ],
    );
  }
}

/// The threads of a page of the music index as a sliver (music.js `threadList`): newest first by posting date, each
/// row opening its thread ([onOpen]). Built as they scroll into view: an artist may have hundreds.
///
/// [release] is the release the threads are listed under, for the edition each probably is (a release with two
/// editions only, see `bgmMusicGuessEdition`); null on a page of several releases. [onEdit] gives the action of a
/// row's edit button, null for none (not in the manage mode, or not a board the member edits).
class BgmMusicThreadsSliver extends StatelessWidget {
  /// Constructor. [threads] in any order.
  BgmMusicThreadsSliver({
    required this.index,
    required Iterable<BgmMusicThread> threads,
    required this.onOpen,
    this.release,
    this.onEdit,
    super.key,
  }) : threads = bgmMusicThreadsNewestFirst(threads);

  /// The index the threads are of.
  final BgmMusicIndex index;

  /// The threads, newest first.
  final List<BgmMusicThread> threads;

  /// The release they are listed under, null for none.
  final BgmMusicEntry? release;

  /// Open a thread.
  final void Function(BgmMusicThread thread) onOpen;

  /// The edit action of a thread, null for no button.
  final VoidCallback? Function(BgmMusicThread thread)? onEdit;

  @override
  Widget build(BuildContext context) {
    final forums = index.wall.info.forums;
    return SliverList.builder(
      itemCount: threads.length,
      itemBuilder: (context, i) {
        final t = threads[i];
        return BgmMusicThreadRow(
          key: ValueKey('bgmmusic-thread-${t.tid}'),
          thread: t,
          badge: bgmMusicThreadBadge(context, index, t),
          forum: forums[t.fid] ?? '',
          edition: switch (release) {
            final e? => index.editionOfThread(e, t),
            null => null,
          },
          onTap: () => onOpen(t),
          onEdit: onEdit?.call(t),
        );
      },
    );
  }
}

/// A long text of a page of the music index (the summary of a release or of an artist) cut to a few lines, with a
/// button that shows all of it and one that folds it again (music.js's summary with its more / less button). The
/// button shows only when the text is longer than [maxLines] at the width and text size it gets.
class BgmMusicFoldedText extends StatefulWidget {
  /// Constructor.
  const BgmMusicFoldedText(this.text, {this.maxLines = 6, super.key});

  /// The text, as shown (already in the member's script).
  final String text;

  /// The lines shown while folded.
  final int maxLines;

  @override
  State<BgmMusicFoldedText> createState() => _BgmMusicFoldedTextState();
}

class _BgmMusicFoldedTextState extends State<BgmMusicFoldedText> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.labels;
    final style = Theme.of(context).textTheme.bodyMedium;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: widget.maxLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final clamped = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              widget.text,
              key: const ValueKey('bgmmusic-folded-text'),
              style: style,
              maxLines: clamped && !_open ? widget.maxLines : null,
            ),
            if (clamped)
              TextButton(
                key: const ValueKey('bgmmusic-folded-toggle'),
                onPressed: () {
                  setState(() => _open = !_open);
                  if (_open) return;
                  // Folding a long text read to its end leaves the list scrolled past it, the text and this button
                  // gone from the screen: bring the start of the text back into view (nothing moves when it is).
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted) return;
                    unawaited(
                      Scrollable.ensureVisible(
                        context,
                        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
                      ),
                    );
                  });
                },
                child: Text(_open ? tr.less : tr.more),
              ),
          ],
        );
      },
    );
  }
}
