import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/authentication/widgets/account_reload_scope.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart' show bgmIndexDataSaver;
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_index_source.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_shared.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

/// What every page of the music index (the wall, a release, an artist, a work, the unsorted threads) is built in: it
/// brings the index the page shows and keeps it right, so that no page does that work by itself.
///
/// - The index comes from the page that opened this one when it handed its [BgmMusicIndexSource] over ([initialData], the
///   route's extra); opened from a link, the scope reads the index of [fid] itself.
/// - The index is read again once the page is on top after it changed through the app ([bgmMusicChanges]).
/// - The page starts over for another account (a login, a switch, a cookie changed under it): nothing of the account
///   before stays, and the index is read for the new one.
/// - The view, the order and the manage mode of the account are brought back ([BgmMusicMemory.restore]).
///
/// [builder] builds the whole page with a [BgmMusicSession]; it runs again whenever the index or its loading state
/// changes.
class BgmMusicScope extends StatefulWidget {
  /// Constructor.
  const BgmMusicScope({
    required this.fid,
    required this.builder,
    this.initialData,
    this.repository,
    this.dataSaver,
    this.currentUid,
    this.wall = false,
    super.key,
  });

  /// The board (or the category or parent of boards) whose index is shown; null or 0 for every music board.
  final int? fid;

  /// Whether the page is the music wall: the editor's pages opened from it, or from a page opened from it, come back
  /// to it ([bgmMusicBackToWall]).
  final bool wall;

  /// The route's extra: the [BgmMusicIndexSource] of the page that opened this one. Anything else is ignored.
  final Object? initialData;

  /// Injected for tests: makes the repository of the account logged in, called again when the page starts over for
  /// another account. The account's network client otherwise.
  final BgmMusicRepository Function()? repository;

  /// Injected for tests; the setting otherwise.
  final DataSaverMode? dataSaver;

  /// Injected for tests: the account whose choices are brought back; the account logged in otherwise.
  final int Function()? currentUid;

  /// Builds the page.
  final Widget Function(BuildContext context, BgmMusicSession session) builder;

  @override
  State<BgmMusicScope> createState() => _BgmMusicScopeState();
}

class _BgmMusicScopeState extends State<BgmMusicScope> {
  /// The times the page started over because its repository found another account logged in (the account stream of
  /// [AccountReloadScope] may not have told yet, or not at all for a cookie changed under it).
  int _starts = 0;

  /// The source the page was opened with, while a session may still use it: it is of the board asked, a page still
  /// shows it, and it belongs to the account logged in now (after an account change the page reads its own).
  BgmMusicIndexSource? _takeHandedOver() {
    final source = widget.initialData;
    final fid = widget.fid ?? 0;
    return source is BgmMusicIndexSource &&
            !source.disposed &&
            !source.accountChanged &&
            source.repository.isCurrent &&
            source.fid == (fid > 0 ? fid : 0)
        ? source
        : null;
  }

  @override
  Widget build(BuildContext context) => AccountReloadScope(
    child: _Session(
      key: ValueKey(_starts),
      scope: widget,
      takeHandedOver: _takeHandedOver,
      onAccountChanged: () {
        if (mounted) setState(() => _starts++);
      },
    ),
  );
}

class _Session extends StatefulWidget {
  const _Session({required this.scope, required this.takeHandedOver, required this.onAccountChanged, super.key});

  final BgmMusicScope scope;

  /// The source the page was opened with, null when there is none or it cannot be used (any more).
  final BgmMusicIndexSource? Function() takeHandedOver;

  /// Told when the source found another account logged in.
  final VoidCallback onAccountChanged;

  @override
  State<_Session> createState() => BgmMusicSession._();
}

/// A page of the music index for the account logged in when it was made: its index and what the page does with it.
/// Made by [BgmMusicScope], which makes another when the account changes.
class BgmMusicSession extends State<_Session> {
  BgmMusicSession._();

  /// The index the page shows, shared with the page that opened it and with those it opens.
  late final BgmMusicIndexSource source;

  /// When the covers are held back.
  late final DataSaverMode dataSaver = widget.scope.dataSaver ?? bgmIndexDataSaver();

  /// Whether the route of the page is the one on top.
  bool _onTop = true;

  @override
  void initState() {
    super.initState();
    final handedOver = widget.takeHandedOver();
    source = handedOver ?? BgmMusicIndexSource(repository: bgmMusicRepositoryOf(widget.scope.repository), fid: fid);
    source
      ..retain()
      ..addListener(_onSource);
    if (handedOver == null) {
      source.reload();
    }
    bgmMusicChanges.addListener(_onIndexChanged);
    // The choices are the account's: after an account change a page under this one starts over only once it shows
    // again, so every page brings back the choices of the account it is made for (once per account: the choices are
    // kept for the run). Those of the account before are set back at once, before the first frame.
    unawaited(
      BgmMusicMemory.restore(widget.scope.currentUid?.call() ?? currentLoginUid()).then((changed) {
        if (changed && mounted) setState(() {});
      }),
    );
  }

  /// The route of this page when it is the wall of [source], to take it back when the page goes.
  Route<dynamic>? _wallRoute;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onTop = ModalRoute.isCurrentOf(context) ?? true;
    if (widget.scope.wall) {
      source.wallRoute = _wallRoute = ModalRoute.of(context);
    }
    // Shown again (an edit page closed): read the index again when it changed meanwhile. After the frame: a read tells
    // every page sharing the source at once, and the pages going away above this one (the editor's list and the
    // unsorted threads, popped together on the way back down to the wall) cannot be rebuilt in the middle of a build.
    if (_onTop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _onTop) _readIfChanged();
      });
    }
  }

  @override
  void dispose() {
    bgmMusicChanges.removeListener(_onIndexChanged);
    // Only its own: another wall may show the source by now.
    if (_wallRoute != null && identical(source.wallRoute, _wallRoute)) {
      source.wallRoute = null;
    }
    source
      ..removeListener(_onSource)
      ..release();
    super.dispose();
  }

  void _onSource() {
    if (!mounted) return;
    if (source.accountChanged) {
      widget.onAccountChanged();
      return;
    }
    setState(() {});
  }

  /// The index changed through the app (an undo pressed after its page closed): read again now when on top, else
  /// once shown again.
  void _onIndexChanged() {
    if (mounted && _onTop) _readIfChanged();
  }

  /// Read the index again when it changed through the app; a read that got no answer says so, as [refresh] does, since
  /// the page then still shows the index from before the change (the next page on top reads again).
  void _readIfChanged() => source.reloadIfChanged(
    onUnanswered: () {
      if (mounted) showSnackBar(context: context, message: context.t.bgmMusic.errors.failed);
    },
  );

  /// The board the page was opened for, null for every music board.
  int? get fid => switch (widget.scope.fid) {
    final fid? when fid > 0 => fid,
    _ => null,
  };

  /// The index, null before the first answer or when there is none to show ([body] shows why).
  BgmMusicIndex? get index => source.index;

  /// Whether a read is going on.
  bool get loading => source.loading;

  /// Whether the member may edit the index of one of the boards shown.
  bool get canEdit => source.canEdit;

  /// Whether the manage mode is on: only for an editor.
  bool get manage => canEdit && BgmMusicMemory.manage;

  /// Turn the manage mode on or off, kept for the account ([BgmMusicMemory]).
  set manage(bool value) {
    BgmMusicMemory.manage = value;
    if (mounted) setState(() {});
  }

  /// Read the index again because the member asked (a refresh button, a pull, F5): a press while a read is going on
  /// does nothing; a read that got no answer says so, what was shown stays.
  Future<void> refresh() async {
    if (source.loading) {
      return;
    }
    final tr = context.t.bgmMusic.errors;
    final answered = await source.load();
    if (!answered && mounted) {
      showSnackBar(context: context, message: tr.failed);
    }
  }

  /// The query of a page of the music index opened from this one: its board.
  Map<String, String> get boardQuery => {if (fid case final fid?) 'fid': '$fid'};

  /// Open the page [name] of the music index from this one, handing the index over (the route's extra), so that it
  /// shows without asking again and both pages show the same read after an edit.
  ///
  /// The focus is released first: a search field that kept it would bring the on-screen keyboard back when the
  /// member returns.
  ///
  /// The page opened is of this page's board ([boardQuery]) unless [queryParameters] names another, or
  /// [withBoard] is false: a page of the editor, whose `fid` is a board the member edits or none (every board they
  /// edit), never a category above the boards shown.
  Future<T?> open<T extends Object?>(
    String name, {
    Map<String, String> pathParameters = const {},
    Map<String, String> queryParameters = const {},
    bool withBoard = true,
  }) {
    FocusManager.instance.primaryFocus?.unfocus();
    return context.pushNamed<T>(
      name,
      pathParameters: pathParameters,
      queryParameters: {if (withBoard) ...boardQuery, ...queryParameters},
      extra: source,
    );
  }

  /// Open the page [name] of the editor from this one (the editor's list, a thread's releases, a release's names):
  /// for the board of [threadFid] when it is about a thread, else for this page's board when the member edits it,
  /// else for every board they edit (music.js `editUrl`).
  Future<T?> openEditor<T extends Object?>(
    String name, {
    Map<String, String> pathParameters = const {},
    Map<String, String> queryParameters = const {},
    int? threadFid,
  }) => open<T>(
    name,
    pathParameters: pathParameters,
    queryParameters: {
      ...bgmMusicEditQuery(index?.wall.info, threadFid: threadFid, wallFid: fid),
      ...queryParameters,
    },
    withBoard: false,
  );

  /// The 2-pixel line under the page's app bar: moving while an index already shown is read again.
  PreferredSizeWidget get progress => PreferredSize(
    preferredSize: const Size.fromHeight(2),
    child: loading && index != null ? const LinearProgressIndicator(minHeight: 2) : const SizedBox(height: 2),
  );

  /// The body of the page: [content] once there is an index; before, the wait, or why there is none (with a retry
  /// when asking again may help).
  Widget body(Widget Function(BgmMusicIndex index) content) {
    if (index case final index?) {
      return content(index);
    }
    if (source.unavailable case final access?) {
      return FailureView(
        key: ValueKey(access.runtimeType),
        failure: bgmMusicAccessFailure(context, access),
        onRetry: bgmMusicAccessRetries(access) ? source.reload : null,
      );
    }
    return const Center(child: CircularProgressIndicator());
  }

  @override
  Widget build(BuildContext context) => widget.scope.builder(context, this);
}

/// The pages of the index that may lie between a music wall and a page of the editor opened from it: they hold
/// nothing the member typed, so they may be closed on the way back to the wall.
const Set<String> _indexPages = {
  ScreenPaths.bgmMusicRelease,
  ScreenPaths.bgmMusicArtist,
  ScreenPaths.bgmMusicWork,
  ScreenPaths.bgmMusicUnsorted,
};

/// Close the editor's page of [context] and the pages of the index between it and the music wall it was opened from
/// (straight from the wall, or from a release, an artist, a work or the unsorted threads opened from it): true when
/// that wall is on top afterwards. [origin] is the route's extra of the editor's page, the [BgmMusicIndexSource]
/// handed over by the page that opened it.
///
/// The wall is found by its route ([BgmMusicIndexSource.wallRoute]), not by a count of pages or a route name, however
/// it was opened. Nothing is closed when no wall shows that index any more, or when a page between is not one of the
/// index (one the member may be filling in, not to be closed behind their back): false then, and the caller opens a
/// wall instead. The wall reads the index again by itself when it changed ([BgmMusicScope]).
bool bgmMusicBackToWall(BuildContext context, Object? origin) {
  final wall = origin is BgmMusicIndexSource ? origin.wallRoute : null;
  if (wall == null) {
    return false;
  }
  final navigator = Navigator.of(context);
  final pages = navigator.widget.pages;
  // A wall gone (popped or replaced) is no longer among the pages.
  final below = pages.indexWhere((page) => identical(page, wall.settings));
  final at = pages.indexWhere((page) => identical(page, ModalRoute.settingsOf(context)));
  if (below < 0 || at <= below || !pages.sublist(below + 1, at).every((page) => _indexPages.contains(page.name))) {
    return false;
  }
  navigator.popUntil((route) => route == wall || route.isFirst);
  return true;
}
