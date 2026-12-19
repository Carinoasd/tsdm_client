import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_cover.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

/// The height of a poster's cover over its width (Bangumi's covers are portrait).
const double wallPosterCoverRatio = 1.4;

/// The room under a poster's cover for its two lines of title and one of years, at the text scale [scaler].
double wallPosterTextHeight(TextScaler scaler) => 8 + scaler.scale(14) * 1.45 * 2 + 2 + scaler.scale(12) * 1.45 + 4;

/// The narrowest poster of a phone's wall: three of them fit the narrowest phones in use (360 wide), as the plugin's
/// page does on a narrow screen.
const double wallPosterNarrowWidth = 104;

/// The narrowest poster of a wider window.
const double wallPosterWidth = 150;

/// The columns of a wall [width] wide (the grid's own width, its padding taken off) with [spacing] between posters.
///
/// On a phone ([narrow]: the window is under 600 wide) three posters a row, so that a screen shows six works and
/// not two; two when the text is large ([textScale] from 1.3: a title would be cut after three or four characters) or
/// the phone too narrow for three posters of [wallPosterNarrowWidth]. On a wider window as many posters of at least
/// [wallPosterWidth] as fit.
int wallColumns(double width, {required double spacing, required bool narrow, required double textScale}) {
  if (!narrow) {
    return ((width + spacing) / (wallPosterWidth + spacing)).floor().clamp(2, 12);
  }
  final three = (width - spacing * 2) / 3;
  return textScale >= 1.3 || three < wallPosterNarrowWidth - 0.01 ? 2 : 3;
}

/// A poster of the wall (app.js `card`): the cover with the kind on it (not for TV) and the number of threads, the
/// title and the years under it. A tap opens it; in the manage mode, [onEdit] adds an edit button on its corner.
///
/// A screen reader reads one label for the poster ([semanticsLabel]: title, kind, years, threads), then the edit
/// button on its own.
class WallPoster extends StatelessWidget {
  /// Constructor.
  const WallPoster({
    required this.title,
    required this.subtitle,
    required this.count,
    required this.semanticsLabel,
    required this.onTap,
    required this.cover,
    required this.coverPlaceholder,
    required this.dataSaver,
    this.kind,
    this.blurred = false,
    this.onEdit,
    this.editTooltip,
    super.key,
  });

  /// The title.
  final String title;

  /// The line under it (the years; "moderators only" for the unsorted card).
  final String subtitle;

  /// The threads shown for it.
  final int count;

  /// What a screen reader says of it.
  final String semanticsLabel;

  /// Open it.
  final VoidCallback onTap;

  /// The cover's url, empty for none.
  final String cover;

  /// What shows without a cover.
  final String coverPlaceholder;

  /// When the cover is held back.
  final DataSaverMode dataSaver;

  /// The kind written on the cover, null for none (a TV series).
  final String? kind;

  /// Blur the cover (a work for adults).
  final bool blurred;

  /// Edit it (the manage mode); null for no edit button.
  final VoidCallback? onEdit;

  /// The edit button's tooltip.
  final String? editTooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final badgeStyle = textTheme.labelSmall?.copyWith(color: colorScheme.onSecondaryContainer);
    Widget badge(String text) => DecoratedBox(
      decoration: BoxDecoration(color: colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(6)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(text, style: badgeStyle),
      ),
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The cover keeps its shape: were it to take the room a short title leaves, the covers of one row would end
        // at different heights (a title of one line beside one of two).
        AspectRatio(
          aspectRatio: 1 / wallPosterCoverRatio,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              fit: StackFit.expand,
              children: [
                WallCover(
                  key: const ValueKey('cover'),
                  url: cover,
                  placeholder: coverPlaceholder,
                  dataSaver: dataSaver,
                  blurred: blurred,
                ),
                if (kind case final kind?)
                  PositionedDirectional(key: const ValueKey('kind'), start: 6, bottom: 6, child: badge(kind)),
                PositionedDirectional(key: const ValueKey('count'), end: 6, bottom: 6, child: badge('$count')),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700, fontSize: 14, height: 1.45),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant, fontSize: 12, height: 1.45),
        ),
      ],
    );
    return Stack(
      children: [
        Positioned.fill(
          key: const ValueKey('open'),
          child: Semantics(
            label: semanticsLabel,
            button: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: onTap,
              child: ExcludeSemantics(child: body),
            ),
          ),
        ),
        if (onEdit case final onEdit?)
          PositionedDirectional(
            key: const ValueKey('edit'),
            top: 2,
            end: 2,
            child: IconButton.filledTonal(
              tooltip: editTooltip,
              icon: const Icon(Icons.edit_outlined, size: 18),
              onPressed: onEdit,
            ),
          ),
      ],
    );
  }
}
