import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_shared.dart' show assignImageUrl;
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_item_tile.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';

/// The first floor of a thread to judge it by (`op=thread`'s `preview`; the web page's `D.head` and `D.threadDraw`):
/// its title, what the plugin read from the title ([parsed], "title · artist"), author, date, replies and views, its
/// first picture and the start of its text, which folds after a few lines.
///
/// The picture is an attachment of the post, like the pictures of a thread: the data saver ([dataSaver]) holds it back
/// behind a button that loads it.
class MusicAssignThreadCard extends StatefulWidget {
  /// Constructor.
  const MusicAssignThreadCard({required this.preview, required this.parsed, required this.dataSaver, super.key});

  /// The first floor.
  final BgmMusicThreadPreview preview;

  /// What the plugin read from the title; empty for nothing.
  final String parsed;

  /// When the picture is held back.
  final DataSaverMode dataSaver;

  @override
  State<MusicAssignThreadCard> createState() => _MusicAssignThreadCardState();
}

class _MusicAssignThreadCardState extends State<MusicAssignThreadCard> {
  bool _open = false;

  /// The member asked for the picture the data saver held back.
  bool _asked = false;

  /// Takes the focus of the load button, which goes once pressed; skipped by the traversal.
  final _imageFocus = FocusNode(debugLabel: 'bgmmusic thread picture');

  @override
  void dispose() {
    _imageFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.assign;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final p = widget.preview;
    final image = assignImageUrl(p.image);
    final meta = [
      if (p.author.isNotEmpty) p.author,
      if (p.date.isNotEmpty) p.date,
      tr.stats(replies: p.replies, views: p.views),
    ].join(' · ');
    final text = context.displayText(p.text);
    return Card(
      key: const ValueKey('bgmmusic-assign-thread'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              p.subject.isEmpty ? '#${p.tid}' : context.displayText(p.subject),
              style: theme.textTheme.titleMedium,
            ),
            if (widget.parsed.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  tr.parsedLine(text: widget.parsed),
                  key: const ValueKey('bgmmusic-assign-parsed'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary),
                ),
              ),
            const SizedBox(height: 4),
            Text(meta, style: muted),
            if (image.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Focus(
                  focusNode: _imageFocus,
                  skipTraversal: true,
                  child: !_asked && (DataSaver.holdsBack(context, widget.dataSaver) ?? true)
                      ? OutlinedButton.icon(
                          key: const ValueKey('bgmmusic-assign-thread-image-load'),
                          icon: const Icon(Icons.image_outlined),
                          label: Text(tr.loadImage),
                          onPressed: () {
                            _imageFocus.requestFocus();
                            setState(() => _asked = true);
                          },
                        )
                      : ExcludeSemantics(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: CachedImage(
                              image,
                              maxHeight: 220,
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) => const SizedBox.shrink(),
                            ),
                          ),
                        ),
                ),
              ),
            if (text.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(text, maxLines: _open ? null : 5, overflow: _open ? null : TextOverflow.ellipsis),
              // The plugin cuts the text at 360 characters: a few lines hold most of it on a wide screen.
              if (text.length > 120)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    key: const ValueKey('bgmmusic-assign-thread-more'),
                    onPressed: () => setState(() => _open = !_open),
                    child: Text(_open ? tr.showLess : tr.showMore),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// What the music wall will show for the picks (`mod.js` `D.wallDraw`): a card for each of the first
/// [shown] picked releases with its cover, name, artist and year, and on the cover how many threads it gains
/// ([threads], "+N"); the picks beyond are told as a number.
class MusicAssignPickedPreview extends StatelessWidget {
  /// Constructor.
  const MusicAssignPickedPreview({required this.picked, required this.threads, required this.dataSaver, super.key});

  /// How many picks get a card (the web page's six).
  static const shown = 6;

  /// The releases picked, in order.
  final List<BgmMusicItem> picked;

  /// The threads each release gains.
  final int threads;

  /// When the covers are held back.
  final DataSaverMode dataSaver;

  @override
  Widget build(BuildContext context) {
    if (picked.isEmpty) return const SizedBox.shrink();
    final tr = context.t.bgmMusic.assign;
    final theme = Theme.of(context);
    final rest = picked.length - shown;
    // The room of two lines of text under a cover, whatever the text scale: every card of the row has one height.
    final scaler = MediaQuery.textScalerOf(context);
    final nameHeight = scaler.scale(theme.textTheme.bodySmall?.fontSize ?? 12) * 1.5;
    final subHeight = scaler.scale(theme.textTheme.labelSmall?.fontSize ?? 11) * 1.5;
    return SizedBox(
      key: const ValueKey('bgmmusic-assign-preview'),
      height: 96 + nameHeight + subHeight * 2 + 4,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final item in picked.take(shown))
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: Semantics(
                key: ValueKey('bgmmusic-assign-preview-${item.key}'),
                label: tr.previewCard(name: musicAssignItemTitle(context, item), n: threads),
                excludeSemantics: true,
                child: SizedBox(
                  width: 96,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Stack(
                        children: [
                          BgmMusicCover(
                            url: item.image,
                            placeholder: musicAssignItemTitle(context, item),
                            dataSaver: dataSaver,
                          ),
                          PositionedDirectional(
                            top: 4,
                            end: 4,
                            child: Badge(label: Text('+$threads'), backgroundColor: theme.colorScheme.primary),
                          ),
                        ],
                      ),
                      Text(
                        musicAssignItemTitle(context, item),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                      Text(
                        item.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall,
                      ),
                      Text(bgmMusicYear(item.date), maxLines: 1, style: theme.textTheme.labelSmall),
                    ],
                  ),
                ),
              ),
            ),
          if (rest > 0)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Semantics(
                  label: tr.previewMore(n: rest),
                  excludeSemantics: true,
                  child: Text(
                    '+$rest',
                    key: const ValueKey('bgmmusic-assign-preview-more'),
                    style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
