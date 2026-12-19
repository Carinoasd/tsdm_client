import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

/// The gap between two cards of the wall's grid.
const double bgmMusicWallSpacing = 12;

const double _titleSize = 13;
const double _subtitleSize = 12;
const double _lineHeight = 1.4;
const double _coverGap = 6;
const double _lineGap = 2;

/// How many columns the wall's grid has in [width] (the grid's own) of a window [windowWidth] wide at the text
/// scale [scaler].
///
/// A phone (a window under 600) shows three columns while a card stays at least 104 wide, and two when it would not
/// or when the text is large (a scale of 1.3 or more: a name of two lines needs the room); a wider window as many
/// columns of at least 150 as fit.
int bgmMusicWallColumns({required double width, required double windowWidth, required TextScaler scaler}) {
  if (windowWidth >= 600) {
    return ((width + bgmMusicWallSpacing) / (150 + bgmMusicWallSpacing)).floor().clamp(2, 12);
  }
  final large = scaler.scale(10) >= 13;
  return !large && (width - bgmMusicWallSpacing * 2) / 3 >= 104 ? 3 : 2;
}

/// The room under a card's cover for the longest it may say: a name of two lines and one line under it, at the text
/// scale [scaler]. Every card of the grid gets it, so that the covers of a row are of one height whatever the names.
double bgmMusicWallTextHeight(TextScaler scaler) =>
    _coverGap +
    (scaler.scale(_titleSize) * _lineHeight).ceilToDouble() * 2 +
    _lineGap +
    (scaler.scale(_subtitleSize) * _lineHeight).ceilToDouble() +
    2;

/// A card of the music wall (music.js `card`): the cover in its [shape] with the number of threads and a tag on it,
/// the name and one line under it. A tap opens it; [onEdit] adds an edit button on its corner (the manage mode).
///
/// A screen reader reads one label for the card ([semanticsLabel]), then the edit button on its own.
class BgmMusicWallCard extends StatelessWidget {
  /// Constructor.
  const BgmMusicWallCard({
    required this.title,
    required this.subtitle,
    required this.count,
    required this.semanticsLabel,
    required this.cover,
    required this.placeholder,
    required this.dataSaver,
    required this.onTap,
    this.shape = BgmMusicCoverShape.square,
    this.tag,
    this.onEdit,
    this.editTooltip,
    super.key,
  });

  /// The name.
  final String title;

  /// The line under it.
  final String subtitle;

  /// The threads shown for it.
  final int count;

  /// What a screen reader says of it.
  final String semanticsLabel;

  /// The cover's url, empty for none.
  final String cover;

  /// What shows without the cover.
  final String placeholder;

  /// When the cover is held back.
  final DataSaverMode dataSaver;

  /// Open it.
  final VoidCallback onTap;

  /// The shape of the cover.
  final BgmMusicCoverShape shape;

  /// The tag along the cover's foot, null or empty for none.
  final String? tag;

  /// Edit it; null for no edit button.
  final VoidCallback? onEdit;

  /// The edit button's tooltip.
  final String? editTooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    // An artist's name sits under the middle of its round picture.
    final align = shape == BgmMusicCoverShape.round ? TextAlign.center : TextAlign.start;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // As tall as its shape makes it for the card's width, whatever is written under it.
        BgmMusicCover(
          url: cover,
          placeholder: placeholder,
          dataSaver: dataSaver,
          shape: shape,
          badge: count,
          tag: tag,
        ),
        const SizedBox(height: _coverGap),
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: _titleSize,
            height: _lineHeight,
          ),
        ),
        const SizedBox(height: _lineGap),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontSize: _subtitleSize,
            height: _lineHeight,
          ),
        ),
      ],
    );
    return Stack(
      children: [
        Positioned.fill(
          child: Semantics(
            label: semanticsLabel,
            button: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: onTap,
              // The grid gives every card the height of the longest one; a shorter one keeps to the top.
              child: ExcludeSemantics(
                child: Align(alignment: Alignment.topCenter, child: body),
              ),
            ),
          ),
        ),
        if (onEdit case final onEdit?)
          // Opposite the number of threads, which is on the cover's other top corner.
          PositionedDirectional(
            top: 0,
            start: 0,
            child: IconButton.filledTonal(
              key: const ValueKey('edit'),
              tooltip: editTooltip,
              icon: const Icon(Icons.edit_outlined, size: 18),
              onPressed: onEdit,
            ),
          ),
      ],
    );
  }
}
