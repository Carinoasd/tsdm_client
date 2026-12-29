import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:tsdm_client/widgets/network_indicator_image.dart';

/// Displays a game center icon from [iconUrl], handling both SVG and raster images with a graceful fallback.
class GameIcon extends StatelessWidget {
  /// Constructor.
  const GameIcon({this.iconUrl, this.size = 44, this.borderRadius = 10, super.key});

  /// Absolute URL of the game icon, or null when unavailable.
  final String? iconUrl;

  /// Square width and height in logical pixels.
  final double size;

  /// Corner radius of the icon frame.
  final double borderRadius;

  bool get _isSvg {
    final url = iconUrl;
    if (url == null) {
      return false;
    }
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
    return path.endsWith('.svg');
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      alignment: Alignment.center,
      child: Icon(Symbols.sports_esports_rounded, size: size * 0.55, color: colorScheme.primary),
    );

    final url = iconUrl;
    if (url == null || url.isEmpty) {
      return placeholder;
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: size,
        height: size,
        child: _isSvg
            ? SvgPicture.network(
                url,
                width: size,
                height: size,
                placeholderBuilder: (_) => placeholder,
                errorBuilder: (_, _, _) => placeholder,
              )
            : NetworkIndicatorImage(
                url,
                width: size,
                height: size,
              ),
      ),
    );
  }
}
