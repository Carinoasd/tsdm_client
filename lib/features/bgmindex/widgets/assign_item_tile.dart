import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_shared.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';

/// A cover of the editor, [width] by [height]: Bangumi's picture (the app sends no Referer, which Bangumi's image
/// server refuses from other sites), or a plain box when there is none or it fails.
class AssignCover extends StatelessWidget {
  /// Constructor.
  const AssignCover({required this.url, this.width = 56, this.height = 80, super.key});

  /// The picture, empty for none.
  final String url;

  /// The width.
  final double width;

  /// The height.
  final double height;

  @override
  Widget build(BuildContext context) {
    final box = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: SizedBox(
        width: width,
        height: height,
        child: Icon(Icons.movie_outlined, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
    final image = assignImageUrl(url);
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: image.isEmpty
            ? box
            : CachedImage(
                image,
                width: width,
                height: height,
                fit: BoxFit.cover,
                enableAnimation: false,
                errorBuilder: (_, _, _) => box,
                placeholderBuilder: (_, _) => box,
              ),
      ),
    );
  }
}

/// A subject of a list of the assignment (a candidate, a search result, a related work): its cover, names, kind,
/// date, episodes, match and summary, and whether it is chosen. A tap on it or on its check box chooses it or not;
/// [onRelated] lists the works of its series, and a button opens it on Bangumi.
///
/// [blockedNote], when given, tells why it cannot be chosen (the work being moved itself): nothing chooses it then.
class AssignItemTile extends StatelessWidget {
  /// Constructor.
  const AssignItemTile({
    required this.item,
    required this.chosen,
    required this.onToggle,
    this.onRelated,
    this.blockedNote,
    super.key,
  });

  /// The subject.
  final BgmIndexItem item;

  /// Whether it is chosen.
  final bool chosen;

  /// Choose it, or not any more.
  final VoidCallback onToggle;

  /// List the works of its series; no button when null.
  final VoidCallback? onRelated;

  /// Why it cannot be chosen; null when it can.
  final String? blockedNote;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmIndex.assign;
    final theme = Theme.of(context);
    final name = bgmIndexItemTitle(context, item);
    final blocked = blockedNote != null;
    final meta = assignMetaOf(context, item);
    final score = item.score;
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, style: theme.textTheme.titleSmall),
        if (item.cn.isNotEmpty && item.cn != item.name)
          Text(item.name, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        if (meta.isNotEmpty) Text(meta, style: theme.textTheme.bodySmall),
        if (score != null)
          Text(
            context.t.bgmIndex.edit.score(score: score.toStringAsFixed(2)),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary),
          ),
        if (blockedNote case final note?)
          Text(note, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
        if (item.summary.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              context.displayText(item.summary.replaceAll(RegExp(r'\s+'), ' ')),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
      ],
    );
    return Card(
      key: ValueKey('bgm-assign-item-${item.sid}'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: chosen ? theme.colorScheme.secondaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 0, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The text and the cover choose too: a large target on a phone. The check box carries the state for a
            // screen reader and the keyboard, so this part is read as text only and takes no focus of its own.
            InkWell(
              onTap: blocked ? null : onToggle,
              excludeFromSemantics: true,
              canRequestFocus: false,
              borderRadius: BorderRadius.circular(8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AssignCover(url: item.image),
                  const SizedBox(width: 12),
                  Expanded(child: texts),
                  Checkbox(
                    key: ValueKey('bgm-assign-check-${item.sid}'),
                    value: chosen,
                    semanticLabel: name,
                    onChanged: blocked ? null : (_) => onToggle(),
                  ),
                ],
              ),
            ),
            Row(
              children: [
                const SizedBox(width: 60),
                if (onRelated != null)
                  TextButton.icon(
                    key: ValueKey('bgm-assign-related-${item.sid}'),
                    onPressed: onRelated,
                    icon: const Icon(Icons.account_tree_outlined, size: 18),
                    label: Semantics(
                      label: tr.showRelated(name: name),
                      excludeSemantics: true,
                      child: Text(tr.sources.related),
                    ),
                  ),
                const Spacer(),
                IconButton(
                  tooltip: tr.openBangumi(name: name),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  onPressed: () => unawaited(context.dispatchAsUrl(bgmIndexBangumiUrl(item.sid), external: true)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
