import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/list.dart';
import 'package:tsdm_client/widgets/app_surface.dart';

/// What a page says about its failure, in a card with a [child] to act on it (the retry button).
///
/// The [message] is the page's own: the forum's words, or a sentence of the page. A failed request is told by
/// `FailureView`, which knows what went wrong; this card never guesses it from the last request of the app, which may
/// be another page's.
class ErrorCard extends StatelessWidget {
  /// Constructor.
  const ErrorCard({required this.message, required this.child, super.key});

  /// What failed, as the page tells it.
  final String message;

  /// Child widget to interact.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final windowWidth = MediaQuery.sizeOf(context).width;
    final cardWidth = math.min<double>(windowWidth * 2 / 3, 500);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: cardWidth),
        // The rounded surface and icon block shared with [AppStateView].
        child: AppSurface(
          padding: edgeInsetsL24T24R24B24,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(appSurfaceRadius),
                ),
                child: SizedBox.square(
                  dimension: (cardWidth - 48).clamp(0, 64).toDouble(),
                  child: Icon(
                    Icons.error_outline_outlined,
                    size: 32,
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
              ),
              Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              Center(child: child),
            ].insertBetween(sizedBoxW12H12),
          ),
        ),
      ),
    );
  }
}
