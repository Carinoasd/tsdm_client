import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_shared.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';

/// The name of [item] as shown (`mod.js` `title()`): its Chinese name in the member's script, else its own name as
/// it is (a Japanese name is never run through the Simplified/Traditional conversion).
String musicAssignItemTitle(BuildContext context, BgmMusicItem item) =>
    item.cn.isNotEmpty ? context.displayText(item.cn) : item.name;

/// The pill of a picked [item] (`mod.js` `pillsDraw`): its name and the year in brackets.
String musicAssignPillText(BuildContext context, BgmMusicItem item) => [
  musicAssignItemTitle(context, item),
  if (bgmMusicYear(item.date) case final year when year.isNotEmpty) '($year)',
].join(' ');

/// The line under the artist of [item] (`mod.js` `meta()`): what the plugin says of it (its source and kind, the
/// plugin's own Simplified Chinese words) and its date.
String musicAssignMetaOf(BuildContext context, BgmMusicItem item) => [
  if (item.platform.isNotEmpty) context.displayText(item.platform),
  if (item.date.isNotEmpty) item.date,
].join(' · ');

/// A note above a list or a thread: an outside site limited the plugin, so something may be missing.
Widget musicAssignNote(BuildContext context, String text, {required String key}) {
  final theme = Theme.of(context);
  return Card(
    key: ValueKey(key),
    color: theme.colorScheme.tertiaryContainer,
    margin: const EdgeInsets.only(bottom: 8),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Icon(Icons.hourglass_top_outlined, color: theme.colorScheme.onTertiaryContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: TextStyle(color: theme.colorScheme.onTertiaryContainer)),
          ),
        ],
      ),
    ),
  );
}

/// The note above a thread that is shown but could not be read again ([error]): [text] says it may be out of date,
/// with why, and a retry ([onRetry]). The page keeps what it showed.
///
/// The note stays while the retry is on its way ([busy]: a spinner instead of the icon), so the focus on its button
/// is not lost; it goes when the thread was read.
Widget musicAssignReloadFailed(
  BuildContext context,
  Object error,
  String text,
  VoidCallback onRetry, {
  bool busy = false,
}) {
  final t = context.t;
  final theme = Theme.of(context);
  final why = error is BgmMusicException ? bgmMusicFailureText(t, error) : t.bgmMusic.errors.failed;
  return Card(
    key: const ValueKey('bgmmusic-assign-reload-failed'),
    color: theme.colorScheme.errorContainer,
    margin: const EdgeInsets.only(bottom: 8),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Row(
        children: [
          if (busy)
            SizedBox.square(
              dimension: 24,
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.onErrorContainer),
              ),
            )
          else
            Icon(Icons.sync_problem_outlined, color: theme.colorScheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              t.general.withNote(text: text, note: why),
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
          ),
          TextButton(
            key: const ValueKey('bgmmusic-assign-reload-retry'),
            onPressed: onRetry,
            child: Text(t.general.retry),
          ),
        ],
      ),
    ),
  );
}

/// The small square cover of a release in a list of the editor: its picture, or a plain box with a disc when it has
/// none, when it fails, or while the data saver holds it back (the name stands right beside it, so the box does not
/// repeat it in letters too small to read).
class MusicAssignCover extends StatelessWidget {
  /// Constructor.
  const MusicAssignCover({required this.url, required this.dataSaver, this.size = 64, super.key});

  /// The picture, empty for none.
  final String url;

  /// When the picture is held back.
  final DataSaverMode dataSaver;

  /// Its width and height.
  final double size;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final box = ColoredBox(
      color: colorScheme.surfaceContainerHighest,
      child: SizedBox.square(
        dimension: size,
        child: Icon(Icons.album_outlined, color: colorScheme.onSurfaceVariant),
      ),
    );
    final held = url.isEmpty || (DataSaver.holdsBack(context, dataSaver) ?? true);
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: held
            ? box
            : CachedImage(
                url,
                width: size,
                height: size,
                fit: BoxFit.cover,
                enableAnimation: false,
                errorBuilder: (_, _, _) => box,
                placeholderBuilder: (_, _) => box,
              ),
      ),
    );
  }
}

/// A release of a list of the assignment (a candidate, a search result, the music of the same work; `mod.js`
/// `gridDraw`): its cover, names, artist, source and date, match and summary, and whether it is picked. A tap on it
/// or on its check box picks it or not; [onRelated] lists the music of its works, [onOpen] opens its page.
///
/// [blockedNote], when given, tells why it cannot be picked: nothing picks it then.
class MusicAssignItemTile extends StatelessWidget {
  /// Constructor.
  const MusicAssignItemTile({
    required this.item,
    required this.picked,
    required this.onToggle,
    required this.dataSaver,
    this.onRelated,
    this.onOpen,
    this.blockedNote,
    super.key,
  });

  /// The release.
  final BgmMusicItem item;

  /// Whether it is picked.
  final bool picked;

  /// Pick it, or not any more.
  final VoidCallback onToggle;

  /// When its cover is held back.
  final DataSaverMode dataSaver;

  /// List the music of its works; no button when null (a release known only by its address cannot be asked).
  final VoidCallback? onRelated;

  /// Open its page; no button when null (no page, or an address that is not http(s)).
  final VoidCallback? onOpen;

  /// Why it cannot be picked; null when it can.
  final String? blockedNote;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.assign;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final name = musicAssignItemTitle(context, item);
    final blocked = blockedNote != null && !picked;
    final meta = musicAssignMetaOf(context, item);
    final score = item.score;
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, style: theme.textTheme.titleSmall),
        if (item.cn.isNotEmpty && item.cn != item.name) Text(item.name, style: muted),
        if (item.artist.isNotEmpty) Text(item.artist, style: theme.textTheme.bodySmall),
        if (meta.isNotEmpty) Text(meta, style: muted),
        if (score != null)
          Text(
            tr.score(score: score.toStringAsFixed(2)),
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
              style: muted,
            ),
          ),
      ],
    );
    return Card(
      key: ValueKey('bgmmusic-assign-item-${item.key}'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: picked ? theme.colorScheme.secondaryContainer : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 0, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The text and the cover pick too: a large target on a phone. The check box carries the state for a
            // screen reader and the keyboard, so this part is read as text only and takes no focus of its own.
            InkWell(
              onTap: blocked ? null : onToggle,
              excludeFromSemantics: true,
              canRequestFocus: false,
              borderRadius: BorderRadius.circular(8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MusicAssignCover(url: item.image, dataSaver: dataSaver),
                  const SizedBox(width: 12),
                  Expanded(child: texts),
                  Checkbox(
                    key: ValueKey('bgmmusic-assign-check-${item.key}'),
                    value: picked,
                    semanticLabel: name,
                    onChanged: blocked ? null : (_) => onToggle(),
                  ),
                ],
              ),
            ),
            if (onRelated != null || onOpen != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 68),
                child: Wrap(
                  children: [
                    if (onRelated != null)
                      TextButton.icon(
                        key: ValueKey('bgmmusic-assign-related-${item.key}'),
                        onPressed: onRelated,
                        icon: const Icon(Icons.account_tree_outlined, size: 18),
                        label: Semantics(
                          label: tr.showRelated(name: name),
                          excludeSemantics: true,
                          child: Text(tr.tabs.related),
                        ),
                      ),
                    if (onOpen != null)
                      TextButton.icon(
                        key: ValueKey('bgmmusic-assign-open-${item.key}'),
                        onPressed: onOpen,
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: Semantics(
                          label: tr.openLink(name: name),
                          excludeSemantics: true,
                          child: Text(tr.view),
                        ),
                      ),
                  ],
                ),
              )
            else
              const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}
