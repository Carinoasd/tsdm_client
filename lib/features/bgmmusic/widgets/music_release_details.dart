import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';

/// The details of releases asked in this run, by account and release, each with [bgmMusicChanges] when it was asked
/// for: a release page opened again shows them at once (music.js `details`). Null details: the plugin has none.
///
/// Kept by account: the plugin answers everyone the same today, but what one account was told is never shown to
/// another.
final Map<(int uid, int sid), ({BgmMusicReleaseDetail? detail, int askedAt})> _kept = {};

/// The most details kept: a run that opens more forgets the ones asked first (they are asked again when shown).
const _keptMax = 200;

/// Forget the details kept, for the tests.
@visibleForTesting
void resetBgmMusicReleaseDetails() => _kept.clear();

/// The details of release [sid] for the page that shows it (`do=release`): asked of the plugin when first shown, kept
/// for the run, and asked again when shown after the index changed through the app ([bgmMusicChanges]: a name or a
/// summary overridden on the release's edit page, a fresh fetch), the details of before staying until the answer comes.
///
/// A failure is told ([failed]) with nothing kept; an answer that came for another account is dropped ([dropped]).
/// [onChanged] runs when an answer came, never while the page builds.
final class BgmMusicReleaseDetailsLoader {
  /// Constructor.
  BgmMusicReleaseDetailsLoader({required this.repository, required this.sid, required this.onChanged});

  /// The plugin, bound to the account the page is of.
  final BgmMusicRepository repository;

  /// The release.
  final int sid;

  /// Told when [known], [detail], [loading], [failed] or [dropped] changed after a request.
  final VoidCallback onChanged;

  (int, int) get _key => (repository.ownerUid, sid);

  /// Whether an answer is kept ([detail] may still be null: the plugin has no details of the release).
  bool get known => _kept.containsKey(_key);

  /// The details kept, null when none are kept or the plugin has none.
  BgmMusicReleaseDetail? get detail => _kept[_key]?.detail;

  /// Whether a request is out.
  bool get loading => _loading;
  bool _loading = false;

  /// Whether the latest request failed. Stays true while the retry is out, so that its button does not vanish under
  /// the member's finger.
  bool get failed => _failed;
  bool _failed = false;

  /// Whether the latest answer came for another account and was dropped: nothing is shown then (the page starts
  /// over for the new account), rather than a loading text for good.
  bool get dropped => _dropped;
  bool _dropped = false;

  /// [bgmMusicChanges] at the latest request: a request that failed is not sent again by itself for the same state of
  /// the index (every rebuild of the page would send one), only by the member's retry.
  int? _triedAt;

  /// Ask when nothing was asked yet, or when the index changed through the app since. Called whenever the page shows
  /// (built first, rebuilt, on top again).
  void ensure() {
    final at = bgmMusicChanges.value;
    if (_loading || _triedAt == at || _kept[_key]?.askedAt == at) {
      return;
    }
    // The answer is told through [onChanged].
    unawaited(load());
  }

  /// Ask now (the first time, again after a change, the member's retry). A call while a request is out does nothing.
  /// The state is set without telling at the start: the caller is building, or rebuilds itself.
  Future<void> load() async {
    if (_loading) {
      return;
    }
    _loading = true;
    final at = _triedAt = bgmMusicChanges.value;
    var failed = false;
    var dropped = false;
    try {
      final detail = await repository.release(sid);
      _kept.remove(_key);
      if (_kept.length >= _keptMax) {
        _kept.remove(_kept.keys.first);
      }
      _kept[_key] = (detail: detail, askedAt: at);
    } on IdentityChangedException {
      // Another account now: nothing of this one is shown. Asking again would not help, this repository belongs to
      // the account before; the scope starts the page over.
      dropped = true;
    } on BgmMusicException {
      failed = true;
    }
    _loading = false;
    _failed = failed;
    _dropped = dropped;
    onChanged();
  }
}
