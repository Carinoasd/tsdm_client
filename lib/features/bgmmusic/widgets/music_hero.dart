import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_scope.dart';
import 'package:tsdm_client/routes/screen_paths.dart';

/// The head of the page of an artist or of a work of the music index (music.js `hero`): the picture, the name with
/// the other names under it, a line of facts and links ([meta]), and what follows them ([extra]).
///
/// The picture stands beside the text at every width: on a narrow phone it is smaller, so that the names beside it
/// keep enough room with large text.
class BgmMusicHero extends StatelessWidget {
  /// Constructor.
  const BgmMusicHero({
    required this.cover,
    required this.title,
    this.altTitles = const [],
    this.meta = const [],
    this.extra = const [],
    super.key,
  });

  /// The picture (a `BgmMusicCover` in the shape of what the page is about); it gets its width here.
  final Widget cover;

  /// The name, as shown.
  final String title;

  /// The other names, as shown; empty ones are left out.
  final List<String> altTitles;

  /// The facts and links on one wrapping line.
  final List<Widget> meta;

  /// What comes under [meta] beside the picture (a button).
  final List<Widget> extra;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final muted = textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: constraints.maxWidth < 360 ? 96 : 120, child: cover),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: SelectableText(
                      title,
                      key: const ValueKey('bgmmusic-hero-title'),
                      style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  for (final (i, name) in altTitles.where((n) => n.isNotEmpty).indexed)
                    Text(name, key: ValueKey('bgmmusic-hero-alt-$i'), style: muted),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: meta,
                    ),
                  ],
                  ...extra,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A link of a head to a page outside the forum (Bangumi's page of a person or of a work), opened in the browser.
/// Only a web address is ever opened ([bgmMusicSafeUrl]).
class BgmMusicHeroLink extends StatelessWidget {
  /// Constructor.
  const BgmMusicHeroLink({required this.label, required this.url, super.key});

  /// The name of the site.
  final String label;

  /// The page.
  final String url;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    // Less padding than a text button's own: the link lines up with the texts it stands under.
    style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
    icon: const Icon(Icons.open_in_new, size: 18),
    label: Text(label),
    onPressed: bgmMusicSafeUrl(url) ? () async => context.dispatchAsUrl(url, external: true) : null,
  );
}

/// What a page of the music index shows when it has nothing of its own to show (an artist or a work the index does
/// not have, no thread left to sort): a plain line and a way to the music wall. No failure: nothing went wrong, and
/// asking again would not change it.
class BgmMusicNothingHere extends StatelessWidget {
  /// Constructor.
  const BgmMusicNothingHere({
    required this.message,
    required this.wallLabel,
    required this.onWall,
    this.onRefresh,
    this.icon = Icons.library_music_outlined,
    super.key,
  });

  /// What there is not.
  final String message;

  /// The text of the button to the wall.
  final String wallLabel;

  /// Go to the wall.
  final VoidCallback onWall;

  /// Read the index again on a pull, as the page with content does: an artist just matched, or threads to sort that
  /// came in meanwhile, show without leaving the page. Null for no pull.
  final Future<void> Function()? onRefresh;

  /// The picture above the line.
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Scrolls, also when it fits (to be pulled): a short window with large text must not overflow. Centred in the
    // whole height while it fits.
    final view = LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: constraints.hasBoundedHeight ? (constraints.maxHeight - 48).clamp(0, double.infinity) : 0,
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 48, color: theme.colorScheme.outline),
                const SizedBox(height: 12),
                Text(message, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
                const SizedBox(height: 16),
                FilledButton.tonal(onPressed: onWall, child: Text(wallLabel)),
              ],
            ),
          ),
        ),
      ),
    );
    return switch (onRefresh) {
      final onRefresh? => RefreshIndicator(onRefresh: onRefresh, child: view),
      null => view,
    };
  }
}

/// Go to the music wall from a page of the index: back down to the wall the page was opened from when there is one,
/// rather than a second wall over it; a wall of the page's board otherwise (the page was opened from a link).
void bgmMusicGoToWall(BuildContext context, BgmMusicSession session) {
  if (!bgmMusicBackToWall(context, session.source)) {
    unawaited(session.open<void>(ScreenPaths.bgmMusicWall));
  }
}
