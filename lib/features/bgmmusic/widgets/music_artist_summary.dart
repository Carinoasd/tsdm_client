import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// The details of the artists asked in this run, by account and artist: an artist page opened again shows its
/// summary at once (music.js `details`). By account too, since what the plugin answers depends on who asks (a
/// member refused the boards gets nothing).
final Map<(int uid, int aid), BgmMusicArtistDetail?> _details = {};

/// [bgmMusicChanges] when each entry of [_details] was asked for: one asked before the index changed through the app
/// is asked again when shown, as the web page does with the page load that follows its editor.
final Map<(int uid, int aid), int> _askedAt = {};

/// Forget the summaries kept, for the tests.
@visibleForTesting
void resetBgmMusicArtistSummaries() {
  _details.clear();
  _askedAt.clear();
}

/// The summary of artist [aid] (music.js `artistView`): asked of the plugin when first shown, cut to a few lines
/// with a button showing all of it.
///
/// A text while it loads; nothing when the plugin has no such artist or no summary; a failure says so with a retry.
/// An answer that came for another account is dropped (the page then starts over for the new one). Asked again when
/// shown after the index changed through the app, the summary of before staying until the answer comes.
class BgmMusicArtistSummary extends StatefulWidget {
  /// Constructor.
  const BgmMusicArtistSummary({required this.aid, required this.repository, super.key});

  /// The artist.
  final int aid;

  /// The plugin, bound to the account of the page.
  final BgmMusicRepository repository;

  @override
  State<BgmMusicArtistSummary> createState() => _BgmMusicArtistSummaryState();
}

class _BgmMusicArtistSummaryState extends State<BgmMusicArtistSummary> {
  bool _loading = false;
  bool _failed = false;

  /// The answer came for another account and was dropped: nothing is shown, rather than a loading text for good.
  bool _dropped = false;

  /// [bgmMusicChanges] when the artist shown was last asked for, whatever came of it. A rebuild of the page asks
  /// again only when the index changed since: a failure is asked again by its retry button, not by every rebuild.
  int? _triedAt;

  (int, int) get _key => (widget.repository.ownerUid, widget.aid);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(BgmMusicArtistSummary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.aid != widget.aid || oldWidget.repository.ownerUid != widget.repository.ownerUid) {
      _failed = false;
      _dropped = false;
      _triedAt = null;
      unawaited(_load());
    } else if (_askedAt[_key] != bgmMusicChanges.value && _triedAt != bgmMusicChanges.value) {
      // The page read the index again after a change (a refresh of the artist from Bangumi): the summary may have
      // changed with it. Once for a change: a request that failed is not sent again by the rebuilds that follow.
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final key = _key;
    final repository = widget.repository;
    final at = bgmMusicChanges.value;
    if ((_details.containsKey(key) && _askedAt[key] == at) || _loading) {
      return;
    }
    // Set without a rebuild: called while building (another artist) or followed by one (the retry). A failure stays
    // shown with its retry button until the answer comes, so that the focused button does not vanish meanwhile.
    _loading = true;
    _triedAt = at;
    var failed = false;
    var dropped = false;
    try {
      final detail = await repository.artist(key.$2);
      // Kept even when the page is gone by now: the answer is the account's and the artist's whoever waits for it.
      _details[key] = detail;
      _askedAt[key] = at;
    } on IdentityChangedException {
      // Another account now: nothing of the one before is shown, and asking again would not help (this repository
      // belongs to the account before). The scope starts the page over.
      dropped = true;
    } on BgmMusicException {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = failed;
      _dropped = dropped;
    });
    // Another artist, or another change of the index, may have come while the answer was out: what was asked then
    // is not what is wanted now. Not after a dropped answer: this repository is of the account before, and the
    // scope starts the page over for the new one.
    if (_key != key || (!dropped && at != bgmMusicChanges.value)) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t;
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    if (!_details.containsKey(_key)) {
      if (_dropped) {
        return const SizedBox.shrink();
      }
      if (_failed) {
        return Row(
          key: const ValueKey('bgmmusic-artist-summary-failed'),
          children: [
            Expanded(child: Text(tr.bgmMusic.errors.failed, style: textTheme.bodyMedium)),
            TextButton(
              key: const ValueKey('bgmmusic-artist-summary-retry'),
              // Kept as it is while loading: a press then does nothing.
              onPressed: () {
                unawaited(_load());
                setState(() {});
              },
              child: Text(tr.general.retry),
            ),
          ],
        );
      }
      return Text(
        tr.bgmMusic.artist.summaryLoading,
        key: const ValueKey('bgmmusic-artist-summary-loading'),
        style: textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      );
    }
    final summary = _details[_key]?.summary.trim() ?? '';
    if (summary.isEmpty) {
      return const SizedBox.shrink();
    }
    // Bangumi's text: shown in the member's script, as the summaries of the anime index.
    return BgmMusicFoldedText(context.displayText(summary), key: const ValueKey('bgmmusic-artist-summary'));
  }
}
