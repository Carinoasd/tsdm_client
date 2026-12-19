import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_item_tile.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

/// What the release on the editor's page of a release is (`mod.js` `S.open`, its head): the cover, the name shown
/// (its Chinese name in the member's script, else its own name as it is), its own name below when that differs, the
/// artists, what the plugin says of its source and the date, how many threads of the music boards are linked to it,
/// and a mark when it was typed in by hand (it is edited with the hand-typed form then, and has nothing to fetch).
///
/// [item] is null when the plugin answered without one: only the id is known then.
class MusicReleaseEditHead extends StatelessWidget {
  /// Constructor.
  const MusicReleaseEditHead({
    required this.sid,
    required this.item,
    required this.threads,
    required this.manual,
    required this.dataSaver,
    super.key,
  });

  /// The release.
  final int sid;

  /// The release as the editor lists it; null when the answer had none.
  final BgmMusicItem? item;

  /// The threads of the music boards linked to it.
  final int threads;

  /// Whether it was typed in by hand.
  final bool manual;

  /// When the cover is held back.
  final DataSaverMode dataSaver;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.releaseEdit;
    final theme = Theme.of(context);
    final item = this.item;
    final small = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final meta = item == null ? '' : musicAssignMetaOf(context, item);
    return Row(
      key: const ValueKey('bgmmusic-release-edit-head'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MusicAssignCover(url: item?.image ?? '', dataSaver: dataSaver, size: 96),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: SelectableText(
                  item == null ? '#$sid' : musicAssignItemTitle(context, item),
                  key: const ValueKey('bgmmusic-release-edit-name'),
                  style: theme.textTheme.titleMedium,
                ),
              ),
              // The release's own name (often Japanese) is shown as it is: it is what the field "original name"
              // overrides.
              if (item != null && item.cn.isNotEmpty && item.cn != item.name)
                SelectableText(
                  item.name,
                  key: const ValueKey('bgmmusic-release-edit-own-name'),
                  style: theme.textTheme.bodyMedium,
                ),
              if (item != null && item.artist.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(item.artist, style: theme.textTheme.bodyMedium),
                ),
              if (meta.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(meta, key: const ValueKey('bgmmusic-release-edit-meta'), style: small),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  tr.threads(n: threads),
                  key: const ValueKey('bgmmusic-release-edit-threads'),
                  style: small,
                ),
              ),
              if (manual)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Chip(
                    key: const ValueKey('bgmmusic-release-edit-manual-mark'),
                    avatar: const Icon(Icons.edit_note_outlined, size: 18),
                    label: Text(tr.manualSource),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
