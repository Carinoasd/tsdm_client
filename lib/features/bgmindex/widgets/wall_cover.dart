import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/network_usage.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';

/// A cover of the index (a poster, a season, an album): Bangumi's picture filling its box, loaded and cached as the
/// pictures of the posts are (the app sends no Referer, which Bangumi's image server refuses from other sites).
///
/// The data saver ([DataSaverMode], [DataSaver]) holds the picture back: [placeholder] shows instead, or, with
/// [tapToLoad], a button that loads it. A work for adults ([blurred]) is blurred with an R18 mark, as the plugin's page
/// does until its visitor shows such covers.
class WallCover extends StatefulWidget {
  /// Constructor.
  const WallCover({
    required this.url,
    required this.placeholder,
    required this.dataSaver,
    this.blurred = false,
    this.tapToLoad = false,
    super.key,
  });

  /// The picture, empty for none.
  final String url;

  /// What shows without the picture: the title, as the plugin's page shows it.
  final String placeholder;

  /// When the picture is held back.
  final DataSaverMode dataSaver;

  /// Blur the picture and mark it R18.
  final bool blurred;

  /// Offer a button loading a picture the data saver held back (the work page); the posters only show [placeholder].
  final bool tapToLoad;

  @override
  State<WallCover> createState() => _WallCoverState();
}

class _WallCoverState extends State<WallCover> {
  bool _asked = false;
  bool _listening = false;

  @override
  void dispose() {
    if (_listening) NetworkUsage.unmetered.removeListener(_onNetwork);
    super.dispose();
  }

  void _onNetwork() {
    if (mounted) setState(() {});
  }

  Widget _placeholder(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colorScheme.surfaceContainerHighest,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            widget.placeholder,
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.dataSaver == DataSaverMode.meteredOnly && !_listening) {
      _listening = true;
      NetworkUsage.unmetered.addListener(_onNetwork);
    }
    final Widget picture;
    if (widget.url.isEmpty) {
      picture = _placeholder(context);
    } else if (!_asked && (DataSaver.holdsBack(context, widget.dataSaver) ?? true)) {
      picture = widget.tapToLoad
          ? Stack(
              fit: StackFit.expand,
              children: [
                _placeholder(context),
                Center(
                  child: IconButton.filledTonal(
                    tooltip: context.t.imageGallery.tapToLoad,
                    icon: const Icon(Icons.image_outlined),
                    onPressed: () => setState(() => _asked = true),
                  ),
                ),
              ],
            )
          : _placeholder(context);
    } else {
      picture = CachedImage(
        widget.url,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        placeholderBuilder: (context, _) => _placeholder(context),
        errorBuilder: (context, _, _) => _placeholder(context),
      );
    }
    if (!widget.blurred || widget.url.isEmpty) {
      return picture;
    }
    final colorScheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        ClipRect(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: picture,
          ),
        ),
        PositionedDirectional(
          key: const ValueKey('r18'),
          start: 6,
          top: 6,
          child: DecoratedBox(
            decoration: BoxDecoration(color: colorScheme.error, borderRadius: BorderRadius.circular(4)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              child: Text(
                context.t.bgmIndex.wall.r18Badge,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colorScheme.onError),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
