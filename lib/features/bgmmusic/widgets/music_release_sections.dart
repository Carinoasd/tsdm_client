import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_labels.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// The name of store [site] as shown: its own where every language writes it the same, the app's words otherwise.
String bgmMusicStoreName(BuildContext context, BgmMusicStoreSite site) =>
    site.brand.isNotEmpty ? site.brand : context.t.bgmMusic.release.sources.sonyselect;

/// The known editions of a release (music.js `editionBox`): for each, whether it is a CD or a download, its date, its
/// number of tracks and what it comes in beyond a plain CD.
class BgmMusicReleaseEditions extends StatelessWidget {
  /// Constructor.
  const BgmMusicReleaseEditions({required this.release, super.key});

  /// The release.
  final BgmMusicRelease release;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.labels;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final style = theme.textTheme.bodyMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (i, e) in release.editions.indexed)
            DecoratedBox(
              key: ValueKey('bgmmusic-release-edition-$i'),
              // A download in the colour its threads' "配信版" tag has (the thread rows), a CD plain.
              decoration: BoxDecoration(
                color: e.download ? colorScheme.tertiaryContainer : colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: bgmMusicEditionLabel(context, download: e.download),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if ([
                            if (e.date.isNotEmpty) e.date,
                            if (e.tracks != 0) tr.tracks(n: e.tracks),
                            if (bgmMusicEditionQuality(e) case final q when q.isNotEmpty) q,
                          ]
                          case final parts when parts.isNotEmpty)
                        TextSpan(text: '  ${parts.join(tr.separator)}'),
                    ],
                  ),
                  style: style?.copyWith(color: e.download ? colorScheme.onTertiaryContainer : colorScheme.onSurface),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The info box of a release's details (music.js `releaseExtra`'s `dl`): who made it, role by role, a person who is
/// an artist of the index opening the artist's page ([onArtist]); then the label, the edition's features, the price,
/// the playing time, the venue, and MusicBrainz's catalogue number and barcode.
class BgmMusicReleaseInfoLines extends StatelessWidget {
  /// Constructor.
  const BgmMusicReleaseInfoLines({required this.lines, required this.onArtist, super.key});

  /// The lines, in order ([BgmMusicIndex.infoLines]).
  final List<BgmMusicInfoLine> lines;

  /// Open the artist of id.
  final void Function(int aid) onArtist;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.release;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final style = theme.textTheme.bodyMedium;
    final titleStyle = style?.copyWith(color: colorScheme.onSurfaceVariant);
    final separator = tr.nameSeparator;
    // Every cell of a line has the padding of its cells: a line with a linked name has the taller one, so that the
    // name is a target of 44 to tap and its title still sits on its line; the other lines stay compact.
    const plainCell = EdgeInsets.symmetric(vertical: 8);
    const linkCell = EdgeInsets.symmetric(vertical: 12);
    return LayoutBuilder(
      builder: (context, constraints) {
        // The titles are a few letters (作曲, 版本特性, Cat. No.): a column of their size, at most a third of the line.
        final titleWidth = math.min(MediaQuery.textScalerOf(context).scale(84), constraints.maxWidth / 3);
        return Column(
          children: [
            for (final (i, line) in lines.indexed)
              if (line.people.any((p) => p.artist) ? linkCell : plainCell case final cell)
                Row(
                  key: ValueKey('bgmmusic-release-info-$i'),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: titleWidth,
                      child: Padding(
                        padding: cell,
                        child: Text(
                          switch (line.kind) {
                            // Bangumi's own words: forum text, in the member's script.
                            BgmMusicInfoKind.credit || BgmMusicInfoKind.info => context.displayText(line.title),
                            BgmMusicInfoKind.label => tr.label,
                            BgmMusicInfoKind.catalogNo => tr.catalogNo,
                            BgmMusicInfoKind.barcode => tr.barcode,
                          },
                          style: titleStyle,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: line.kind == BgmMusicInfoKind.credit
                          ? Wrap(
                              children: [
                                for (final (j, (:credit, :artist)) in line.people.indexed)
                                  // The mark after a name stays with it at a line's end.
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: artist
                                            ? InkWell(
                                                key: ValueKey('bgmmusic-release-credit-$i-${credit.id}'),
                                                borderRadius: BorderRadius.circular(4),
                                                onTap: () => onArtist(credit.id),
                                                child: Padding(
                                                  padding: cell,
                                                  child: Text(
                                                    bgmMusicCreditName(credit),
                                                    style: style?.copyWith(color: colorScheme.primary),
                                                  ),
                                                ),
                                              )
                                            : Padding(
                                                padding: cell,
                                                child: Text(bgmMusicCreditName(credit), style: style),
                                              ),
                                      ),
                                      if (j < line.people.length - 1) Text(separator, style: style),
                                    ],
                                  ),
                              ],
                            )
                          : Padding(
                              padding: cell,
                              // As the plugin writes them: mostly proper names (a label, a venue, often Japanese), which
                              // are never converted, as a person's name is not (紅蓮華 is no 红莲华).
                              child: SelectableText(line.values.join(separator), style: style),
                            ),
                    ),
                  ],
                ),
          ],
        );
      },
    );
  }
}

/// The heading of disc [disc] in the track list of a release of several discs.
class BgmMusicReleaseDiscTitle extends StatelessWidget {
  /// Constructor.
  const BgmMusicReleaseDiscTitle({required this.disc, super.key});

  /// The disc.
  final int disc;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
    child: Semantics(
      container: true,
      header: true,
      child: Text(
        context.t.bgmMusic.release.disc(n: disc),
        style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}

/// A track of a release's track list (music.js `releaseExtra`): its number, its name with the Chinese one in brackets
/// for a Chinese reader, its duration. A track that is a single of the index opens that release ([onOpen]); one
/// without a name is named by its number.
class BgmMusicReleaseTrackRow extends StatelessWidget {
  /// Constructor.
  const BgmMusicReleaseTrackRow({required this.row, this.onOpen, super.key});

  /// The track.
  final BgmMusicTrackRow row;

  /// Open the single the track is; null when it is none.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.release;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final t = row.track;
    final alt = bgmMusicTrackAlt(t, bgmMusicLocaleOf(context));
    // The name is the song's own (never converted); the Chinese one follows the member's script.
    final name = t.name.isEmpty
        ? tr.trackNumber(n: t.number)
        : alt.isEmpty || alt == t.name
        ? t.name
        : tr.trackWithAlt(name: t.name, alt: context.displayText(alt));
    final muted = textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant);
    final content = Padding(
      // A track that opens its single is tall enough to tap.
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: onOpen == null ? 6 : 12),
      child: Row(
        // On the first line of a name that takes several.
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(28),
            child: Text('${t.number}', style: textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant)),
          ),
          Expanded(
            child: onOpen == null
                ? Text(name, style: textTheme.bodyMedium)
                // The mark of a link right after the name, on its line (the plugin's "›").
                : Text.rich(
                    TextSpan(
                      text: name,
                      children: [
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Icon(Icons.chevron_right, size: 20, color: colorScheme.primary),
                        ),
                      ],
                    ),
                    style: textTheme.bodyMedium?.copyWith(color: colorScheme.primary),
                  ),
          ),
          if (t.duration.isNotEmpty) ...[
            const SizedBox(width: 8),
            Text(t.duration, style: muted),
          ],
        ],
      ),
    );
    if (onOpen == null) {
      return content;
    }
    return Semantics(
      // A node of its own: the row of a list would else be read together with the disc's heading above it.
      container: true,
      button: true,
      label: tr.openSingle(name: name),
      // One button with one label for a screen reader, not a number, a name and a duration.
      excludeSemantics: true,
      onTap: onOpen,
      child: InkWell(onTap: onOpen, child: content),
    );
  }
}

/// The links of a release to the stores and databases (music.js `releaseExtra`'s `stores`): the release's own page
/// where the plugin found it, a search there otherwise. The two are told apart by their icon and their fill, and by
/// what a screen reader is told ("open on" or "search").
class BgmMusicReleaseStores extends StatelessWidget {
  /// Constructor.
  const BgmMusicReleaseStores({required this.links, required this.onOpen, super.key});

  /// The links, in the plugin's order ([BgmMusicIndex.storeLinks]).
  final List<BgmMusicStoreLink> links;

  /// Open one.
  final void Function(BgmMusicStoreLink link) onOpen;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.release;
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final link in links)
            if (bgmMusicStoreName(context, link.site) case final name)
              if (link.direct ? tr.openOn(s: name) : tr.searchOn(s: name) case final label)
                Semantics(
                  button: true,
                  label: label,
                  excludeSemantics: true,
                  onTap: () => onOpen(link),
                  child: ActionChip(
                    key: ValueKey('bgmmusic-release-store-${link.site.name}'),
                    avatar: Icon(link.direct ? Icons.open_in_new : Icons.search, size: 18),
                    label: Text(name),
                    tooltip: label,
                    backgroundColor: link.direct ? colorScheme.secondaryContainer : null,
                    onPressed: () => onOpen(link),
                  ),
                ),
        ],
      ),
    );
  }
}

/// What the download stores sell of a release (music.js `releaseExtra`'s `offers`): per store its qualities, prices,
/// formats, number of tracks and date.
class BgmMusicReleaseOffers extends StatelessWidget {
  /// Constructor.
  const BgmMusicReleaseOffers({required this.offers, super.key});

  /// The lines ([bgmMusicOffers]).
  final List<BgmMusicOfferLine> offers;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.labels;
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in offers)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text.rich(
                key: ValueKey('bgmmusic-release-offer-${line.site.name}'),
                TextSpan(
                  children: [
                    TextSpan(
                      text: bgmMusicStoreName(context, line.site),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(
                      text: '  ${line.parts(tracksText: (n) => tr.tracks(n: n)).join(tr.separator)}',
                    ),
                  ],
                ),
                style: style,
              ),
            ),
        ],
      ),
    );
  }
}
