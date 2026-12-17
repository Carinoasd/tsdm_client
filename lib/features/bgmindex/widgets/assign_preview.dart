import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_item_tile.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_shared.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';

/// The first floor of a thread to judge it by (`op=thread`'s `preview`, the web page's `D.threadDraw`): its title,
/// author, date, replies and views, its first picture and the start of its text, which folds after a few lines.
///
/// The picture is an attachment of the post, like the pictures of a thread: the data saver ([dataSaver]) holds it back
/// behind a button that loads it.
class AssignThreadCard extends StatefulWidget {
  /// Constructor.
  const AssignThreadCard({required this.preview, required this.dataSaver, super.key});

  /// The first floor.
  final BgmIndexThreadPreview preview;

  /// When the picture is held back.
  final DataSaverMode dataSaver;

  @override
  State<AssignThreadCard> createState() => _AssignThreadCardState();
}

class _AssignThreadCardState extends State<AssignThreadCard> {
  bool _open = false;

  /// The member asked for the picture the data saver held back.
  bool _asked = false;

  /// Takes the focus of the load button, which goes once pressed; skipped by the traversal.
  final _imageFocus = FocusNode(debugLabel: 'bgmindex thread picture');

  @override
  void dispose() {
    _imageFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmIndex.assign;
    final theme = Theme.of(context);
    final p = widget.preview;
    final image = assignImageUrl(p.image);
    final meta = [
      if (p.author.isNotEmpty) p.author,
      if (p.date.isNotEmpty) p.date,
      tr.stats(replies: p.replies, views: p.views),
    ].join(' · ');
    final text = context.displayText(p.text);
    return Card(
      key: const ValueKey('bgm-assign-thread'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(context.displayText(p.subject), style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(meta, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            if (image.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Focus(
                  focusNode: _imageFocus,
                  skipTraversal: true,
                  child: !_asked && (DataSaver.holdsBack(context, widget.dataSaver) ?? true)
                      ? OutlinedButton.icon(
                          key: const ValueKey('bgm-assign-thread-image-load'),
                          icon: const Icon(Icons.image_outlined),
                          label: Text(context.t.imageGallery.tapToLoad),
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
                    key: const ValueKey('bgm-assign-thread-more'),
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

/// The season row the first chosen work will sit in on the poster wall (`op=series`, the web page's `D.wallDraw`):
/// each season with its cover, name, year and kind, and its threads; the chosen ones are marked, and counted with the
/// thread being assigned ("n+"). A row of fewer than two seasons is no row: nothing shows then.
class AssignSeasonRow extends StatelessWidget {
  /// Constructor.
  const AssignSeasonRow({required this.seasons, required this.isChosen, super.key});

  /// The seasons, oldest first.
  final List<BgmIndexItem> seasons;

  /// Whether a season is chosen.
  final bool Function(int sid) isChosen;

  @override
  Widget build(BuildContext context) {
    if (seasons.length < 2) return const SizedBox.shrink();
    final tr = context.t.bgmIndex.assign;
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('bgm-assign-seasons'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 4),
          child: Text(tr.seasons, style: theme.textTheme.labelLarge),
        ),
        SizedBox(
          height: 150,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: seasons.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final s = seasons[i];
              final on = isChosen(s.sid);
              final name = bgmIndexItemTitle(context, s);
              final badge = on ? '${s.threads}+' : '${s.threads}';
              return Semantics(
                key: ValueKey('bgm-assign-season-${s.sid}'),
                label: on ? tr.seasonChosen(name: name, n: s.threads) : tr.seasonThreads(name: name, n: s.threads),
                excludeSemantics: true,
                child: Opacity(
                  // The web page fades a season with no thread that is not chosen either.
                  opacity: on || s.threads > 0 ? 1 : 0.5,
                  child: SizedBox(
                    width: 72,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        DecoratedBox(
                          position: DecorationPosition.foreground,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            border: on ? Border.all(color: theme.colorScheme.primary, width: 2) : null,
                          ),
                          child: Stack(
                            children: [
                              AssignCover(key: const ValueKey('cover'), url: s.image, width: 72, height: 96),
                              if (on || s.threads > 0)
                                Positioned(
                                  key: const ValueKey('badge'),
                                  right: 2,
                                  top: 2,
                                  child: Badge(
                                    label: Text(badge),
                                    backgroundColor: on ? theme.colorScheme.primary : theme.colorScheme.secondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                        Text(
                          [
                            bgmIndexYear(s.date),
                            if (bgmIndexKindText(context, s) case final kind when kind.isNotEmpty) kind,
                          ].where((e) => e.isNotEmpty).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
