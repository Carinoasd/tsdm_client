import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_labels.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

/// The name of the source release [r] was taken from when Bangumi does not have it (music.js `releaseView`'s `SRC`):
/// [brand] when every language writes it the same, the app's words for the others, and the plugin's own key for a
/// source the app does not know.
String bgmMusicReleaseSourceName(BuildContext context, BgmMusicRelease r, String brand) {
  if (brand.isNotEmpty) {
    return brand;
  }
  final tr = context.t.bgmMusic.release.sources;
  return switch (r.source) {
    'sonyselect' => tr.sonyselect,
    'asobistore' => tr.asobistore,
    'shop' => tr.shop,
    'manual' => tr.manual,
    final other => other,
  };
}

/// The head of a release's page (music.js `hero` as `releaseView` fills it): the cover, the name and the other names,
/// the date, what the release is (its roles and its kind), the link to Bangumi or to the source the plugin took it
/// from, and its artists and works, each opening its page.
///
/// The cover sits beside the text where the text keeps room to read, above it otherwise (a small phone with large
/// text); the chips of artists and works take the whole width on a phone, so that none is squeezed beside the cover.
class BgmMusicReleaseHead extends StatelessWidget {
  /// Constructor.
  const BgmMusicReleaseHead({
    required this.index,
    required this.entry,
    required this.dataSaver,
    required this.onArtist,
    required this.onWork,
    required this.onLink,
    this.onFix,
    super.key,
  });

  /// The index the release is of.
  final BgmMusicIndex index;

  /// The release.
  final BgmMusicEntry entry;

  /// When the cover is held back.
  final DataSaverMode dataSaver;

  /// Open an artist.
  final void Function(BgmMusicArtist artist) onArtist;

  /// Open a work.
  final void Function(BgmMusicWork work) onWork;

  /// Open the page of the release outside the forum.
  final void Function(String url) onLink;

  /// Edit the release (its names, moving its threads); null for no button.
  final VoidCallback? onFix;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic;
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final colorScheme = theme.colorScheme;
    final r = entry.release;
    final title = bgmMusicReleaseTitle(context, r);
    final link = bgmMusicReleaseLink(r);
    // What it is: its roles in the plugin's order, then its kind unless a role says the same (a single tagged
    // "Single" is 单曲 twice).
    final tags = <String>[for (final role in entry.rolesInOrder) bgmMusicRoleLabel(context, role)];
    final kind = bgmMusicKindLabel(context, r.kind);
    if (kind.isNotEmpty && !tags.contains(kind)) {
      tags.add(kind);
    }

    Widget tag(String text) => DecoratedBox(
      decoration: BoxDecoration(color: colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(6)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Text(text, style: textTheme.labelMedium?.copyWith(color: colorScheme.onSecondaryContainer)),
      ),
    );

    final artists = index.artistsOf(entry);
    final works = index.worksOf(entry);
    final chips = <Widget>[
      if (artists.isNotEmpty)
        Wrap(
          key: const ValueKey('bgmmusic-release-artists'),
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final a in artists)
              ActionChip(
                key: ValueKey('bgmmusic-release-artist-${a.id}'),
                avatar: const Icon(Icons.person_outline, size: 18),
                label: Text(bgmMusicArtistName(a), overflow: TextOverflow.ellipsis),
                tooltip: tr.release.artist,
                onPressed: () => onArtist(a),
              ),
          ],
        ),
      if (works.isNotEmpty)
        Wrap(
          key: const ValueKey('bgmmusic-release-works'),
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (:work, :role) in works)
              ActionChip(
                key: ValueKey('bgmmusic-release-work-${work.id}'),
                avatar: const Icon(Icons.movie_outlined, size: 18),
                label: Text(
                  [
                    if (role != null) bgmMusicRoleLabel(context, role),
                    bgmMusicWorkTitle(context, work),
                  ].join(tr.labels.separator),
                  overflow: TextOverflow.ellipsis,
                ),
                tooltip: tr.release.work,
                onPressed: () => onWork(work),
              ),
          ],
        ),
    ];

    final info = <Widget>[
      SelectableText(
        title,
        key: const ValueKey('bgmmusic-release-name'),
        style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
      for (final name in bgmMusicReleaseAltTitles(context, r))
        Text(name, style: textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant)),
      if (r.date.isNotEmpty || tags.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(
          key: const ValueKey('bgmmusic-release-tags'),
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (r.date.isNotEmpty)
              Text(r.date, key: const ValueKey('bgmmusic-release-date'), style: textTheme.bodyMedium),
            for (final t in tags) tag(t),
          ],
        ),
      ],
      if (link != null || onFix != null) ...[
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (link case (:final url, :final bangumi, :final brand)) ...[
              if (!bangumi)
                Text(
                  tr.release.notOnBangumi,
                  key: const ValueKey('bgmmusic-release-source-note'),
                  style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              TextButton.icon(
                key: const ValueKey('bgmmusic-release-link'),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(bangumi ? tr.release.bangumi : bgmMusicReleaseSourceName(context, r, brand)),
                onPressed: () => onLink(url),
              ),
            ],
            if (onFix case final onFix?)
              OutlinedButton.icon(
                key: const ValueKey('bgmmusic-release-fix'),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(tr.release.fix),
                onPressed: onFix,
              ),
          ],
        ),
      ],
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final wide = width >= 720;
          final coverWidth = wide ? 200.0 : 120.0;
          // Beside the cover the text needs some twenty letters of its own size a line, or a long name breaks into
          // a column of syllables: under that, the cover goes above.
          final beside = width - coverWidth - 16 >= MediaQuery.textScalerOf(context).scale(200);
          final cover = SizedBox(
            width: beside ? coverWidth : 160,
            child: BgmMusicCover(
              key: const ValueKey('bgmmusic-release-cover'),
              url: r.image,
              // The name stands beside or under the cover: drawn again behind the load button of a cover held back,
              // it would show as two cut pieces at the button's sides. Without a picture it stands in for it.
              placeholder: r.image.isEmpty ? title : '',
              dataSaver: dataSaver,
              tapToLoad: true,
            ),
          );
          Widget column(List<Widget> children) =>
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
          final spacedChips = [
            for (final c in chips) ...[const SizedBox(height: 12), c],
          ];
          if (!beside) {
            return column([Center(child: cover), const SizedBox(height: 12), ...info, ...spacedChips]);
          }
          return column([
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                cover,
                const SizedBox(width: 16),
                Expanded(child: column([...info, if (wide) ...spacedChips])),
              ],
            ),
            if (!wide) ...spacedChips,
          ]);
        },
      ),
    );
  }
}
