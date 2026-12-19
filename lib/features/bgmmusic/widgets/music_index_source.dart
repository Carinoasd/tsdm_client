import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/utils/logger.dart';

/// The music index of one question, read once and shown by every page that asks it: the account of [repository],
/// and one board (or a category of boards) [fid], or every music board the account may see (0).
///
/// The wall makes one and hands it to the pages it opens (a release, an artist, a work, the unsorted threads), and
/// they to the pages they open in turn: all of them show the same answer. So an edit made from any of them is read
/// once, by the page on top ([reloadIfChanged]), and every page under it shows that read when it comes back, instead
/// of each downloading the whole wall again (the wall of the anime index needed a hand-over of its own for that).
///
/// It lives as long as a page uses it ([retain], [release]): the page that made it may be gone before a page it
/// opened (a link opened from it replaced the wall).
final class BgmMusicIndexSource extends ChangeNotifier with LoggerMixin {
  /// Constructor. A [fid] that is no forum (null, zero or below) asks for every music board.
  BgmMusicIndexSource({required this.repository, int? fid}) : fid = fid == null || fid <= 0 ? 0 : fid;

  /// The plugin, bound to the account this source is of.
  final BgmMusicRepository repository;

  /// The board (or the category or parent of boards) asked, 0 for every music board.
  final int fid;

  int _users = 0;
  bool _disposed = false;

  /// Whether no page uses it any more: it then shows nothing new and must not be handed on.
  bool get disposed => _disposed;

  /// A page starts to use it.
  void retain() => _users++;

  /// A page that used it is gone: disposed with its last user.
  void release() {
    if (--_users <= 0 && !_disposed) {
      dispose();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Whether a load is going on.
  bool get loading => _loading;
  bool _loading = false;

  /// The answer prepared for showing, null before the first one came or when the latest could not be shown.
  BgmMusicIndex? get index => _index;
  BgmMusicIndex? _index;

  /// Why there is no index, null when there is one or none was asked yet.
  BgmMusicAccess? get unavailable => _unavailable;
  BgmMusicAccess? _unavailable;

  /// Whether a load found another account logged in: nothing of this account is shown any more, and every page
  /// showing this source starts over with a source of the new account.
  bool get accountChanged => _accountChanged;
  bool _accountChanged = false;

  /// The loads started so far: an answer of an older one is dropped.
  int _loads = 0;

  /// [bgmMusicChanges] when the latest load started, null before the first.
  int? _askedAt;

  /// Whether the member may edit the index of one of the boards shown.
  bool get canEdit => _index?.wall.info.canEdit ?? false;

  /// The route of the music wall that shows this source, null when none does (a page opened from a link): a page of
  /// the editor opened from the wall, or from a page opened from it, goes back down to that wall by its route
  /// rather than opening another wall over itself (`bgmMusicBackToWall`). Set by the wall's page while it is there.
  Route<dynamic>? wallRoute;

  /// Read the index, keeping what is shown until the answer comes. The answer of a load older than the last is
  /// dropped. False when no answer came and what was shown before stays (a refresh without a network): the page that
  /// asked says so.
  Future<bool> load() async {
    if (_disposed || _accountChanged) {
      return true;
    }
    final load = ++_loads;
    final askedBefore = _askedAt;
    _askedAt = bgmMusicChanges.value;
    _loading = true;
    _notify();
    var answered = true;
    try {
      final result = await repository.wall(fid: fid == 0 ? null : fid);
      if (_disposed || load != _loads) {
        return true;
      }
      switch (result) {
        case BgmMusicWallLoaded(:final wall):
          final index = await bgmMusicIndexOf(wall);
          if (_disposed || load != _loads) {
            return true;
          }
          _index = index;
          _unavailable = null;
        case BgmMusicWallUnavailable(:final access):
          if (_index != null && access is BgmMusicUnanswered) {
            // An index already shown stays when only the answer is missing this time (a refresh offline). The read
            // does not count as made after the latest change: an edit whose read got no answer (no network, a
            // maintenance page) is read again by the next page that comes on top, instead of every page of the
            // chain staying stale until a manual refresh.
            answered = false;
            _askedAt = askedBefore;
          } else {
            _index = null;
            _unavailable = access;
          }
      }
    } on IdentityChangedException {
      // Another account now: nothing of the one before is shown, the pages start over for the new one.
      if (load == _loads) {
        _index = null;
        _unavailable = null;
        _accountChanged = true;
      }
    } finally {
      if (load == _loads) {
        _loading = false;
        _notify();
      }
    }
    return answered;
  }

  /// Start [load] without waiting for it.
  void reload() => unawaited(load());

  /// Read again when the index changed through this app ([bgmMusicChanges]) since the latest load started: a write
  /// or an undo from a page opened from one that shows this source, or from a message left by a page closed since.
  /// Called by a page when it is the one on top; a page under another one does not read (the page on top may be an
  /// editor making one change after another), it shows the read of the page above once back, or reads then.
  ///
  /// [onUnanswered] is called when that read got no answer and the index shown before stays, so that the page can
  /// say it shows what it showed before the change; the next call reads again.
  void reloadIfChanged({VoidCallback? onUnanswered}) {
    if (_askedAt != null && _askedAt != bgmMusicChanges.value) {
      unawaited(
        load().then((answered) {
          if (!answered) onUnanswered?.call();
        }),
      );
    }
  }
}
