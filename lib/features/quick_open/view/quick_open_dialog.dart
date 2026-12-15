import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/quick_open/models/quick_open_candidate.dart';
import 'package:tsdm_client/features/quick_open/repository/quick_open_sources_loader.dart';
import 'package:tsdm_client/features/quick_open/utils/quick_open_search.dart';
import 'package:tsdm_client/features/root/view/root_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/utils/local_filter.dart';

/// Opens the quick open box over [context] (a context under the root navigator).
Future<void> showQuickOpenDialog(BuildContext context) => showDialog<void>(
  context: context,
  barrierLabel: context.t.keyboardShortcutsPage.commands.quickOpen,
  builder: (_) => const RootPage(DialogPaths.quickOpen, QuickOpenDialog()),
);

/// The icon of a kind of candidate.
IconData quickOpenIconOf(QuickOpenKind kind) => switch (kind) {
  QuickOpenKind.typedThread => Icons.article_outlined,
  QuickOpenKind.typedLink => Icons.link,
  QuickOpenKind.forum => Icons.forum_outlined,
  QuickOpenKind.thread => Icons.history,
  QuickOpenKind.readLater => Icons.watch_later_outlined,
  QuickOpenKind.bookmark => Icons.turned_in_not_outlined,
  QuickOpenKind.user => Icons.person_outline,
  QuickOpenKind.search => Icons.search,
};

/// Box to jump anywhere by typing: a thread id or link, or part of the name of a forum, a thread visited recently or a
/// user. Up and down move the selection, Enter opens it (the first line at first), Esc closes the box.
class QuickOpenDialog extends StatefulWidget {
  /// Constructor.
  const QuickOpenDialog({this.sources, this.loader, super.key});

  /// Fixed sources instead of loading them from the app, for tests.
  @visibleForTesting
  final QuickOpenSources? sources;

  /// Loads the sources instead of the app's own, for tests; with [sources] given and no loader, nothing is loaded.
  @visibleForTesting
  final Future<void> Function(BuildContext context, {QuickOpenSourcesArrived onLoaded, bool Function() isActive})?
  loader;

  @override
  State<QuickOpenDialog> createState() => _QuickOpenDialogState();
}

class _QuickOpenDialogState extends State<QuickOpenDialog> {
  static const double _itemExtent = 48;

  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  late QuickOpenSources _sources = widget.sources ?? const QuickOpenSources();
  List<QuickOpenCandidate> _candidates = const [];
  int _selected = 0;

  /// Whether the arrows moved the selection since the text last changed.
  bool _userMoved = false;

  /// The text the candidates were built for.
  String _lastText = '';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_refresh);
    // Simplified and traditional characters find each other once the dictionary is there: loaded on the way, the
    // lines are matched again when it arrives.
    unawaited(
      ensureSearchFolding().then((_) {
        if (mounted) {
          _rebuildCandidates(keepSelection: true);
        }
      }),
    );
    final load = widget.loader ?? (widget.sources == null ? loadQuickOpenSources : null);
    if (load != null) {
      unawaited(
        load(
          context,
          isActive: () => mounted,
          onLoaded: ({forums, threads, users, readLater, bookmarks}) {
            _sources = QuickOpenSources(
              forums: forums ?? _sources.forums,
              threads: threads ?? _sources.threads,
              users: users ?? _sources.users,
              readLater: readLater ?? _sources.readLater,
              bookmarks: bookmarks ?? _sources.bookmarks,
            );
            _rebuildCandidates(keepSelection: true);
          },
        ),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Typing starts the list over; a source arriving late only adds to it, and the line selected stays the selected.
  ///
  /// The controller also notifies when only the cursor moves; that changes nothing of the list.
  void _refresh() {
    if (_controller.text == _lastText) {
      return;
    }
    _lastText = _controller.text;
    _rebuildCandidates(keepSelection: false);
  }

  void _rebuildCandidates({required bool keepSelection}) {
    // Only a selection the user moved is kept: else the first line stays the one Enter opens.
    final keep = keepSelection && _userMoved;
    final previous = _candidates.isEmpty ? null : _candidates[_selected];
    final candidates = buildQuickOpenCandidates(_controller.text, _sources);
    var selected = 0;
    if (keep && previous != null) {
      final index = candidates.indexWhere(
        (e) => e.kind == previous.kind && e.title == previous.title && _sameRoute(e.route, previous.route),
      );
      selected = index < 0 ? 0 : index;
    }
    setState(() {
      _candidates = candidates;
      _selected = selected;
      if (!keepSelection) {
        _userMoved = false;
      }
    });
    if (!keep && _scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    if (keep) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureSelectedVisible());
    }
  }

  bool _sameRoute(RecognizedRoute a, RecognizedRoute b) =>
      a.screenPath == b.screenPath &&
      mapEquals(a.pathParameters, b.pathParameters) &&
      mapEquals(a.queryParameters, b.queryParameters);

  void _move(int delta) {
    if (_candidates.isEmpty) {
      return;
    }
    setState(() {
      _selected = (_selected + delta) % _candidates.length;
      _userMoved = true;
    });
    _ensureSelectedVisible();
  }

  void _ensureSelectedVisible() {
    if (!mounted || !_scrollController.hasClients) {
      return;
    }
    final top = _selected * _itemExtent;
    final position = _scrollController.position;
    if (top < position.pixels) {
      _scrollController.jumpTo(top);
    } else if (top + _itemExtent > position.pixels + position.viewportDimension) {
      _scrollController.jumpTo(top + _itemExtent - position.viewportDimension);
    }
  }

  void _open(QuickOpenCandidate? candidate) {
    if (candidate == null) {
      return;
    }
    final router = GoRouter.of(context);
    final route = candidate.route;
    Navigator.of(context).pop();
    unawaited(
      router.pushNamed<void>(
        route.screenPath,
        pathParameters: route.pathParameters,
        queryParameters: route.queryParameters,
      ),
    );
  }

  String _titleOf(QuickOpenCandidate candidate) =>
      candidate.kind == QuickOpenKind.search ? context.t.quickOpen.search(text: candidate.title) : candidate.title;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Align(
      alignment: const Alignment(0, -0.5),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Dialog(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
                    const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
                  },
                  child: TextField(
                    key: const Key('quickOpenField'),
                    controller: _controller,
                    autofocus: true,
                    textInputAction: TextInputAction.go,
                    // The label names the box (the dialog has no title) for a screen reader as well; the hint tells
                    // what it takes. A phone 320 dp wide leaves the hint about 148 dp: it fits one line at the
                    // default text size and takes a second one with large text rather than being cut.
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.bolt),
                      labelText: context.t.quickOpen.title,
                      hintText: context.t.quickOpen.hint,
                      hintMaxLines: 2,
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _open(_candidates.isEmpty ? null : _candidates[_selected]),
                  ),
                ),
                if (_candidates.isNotEmpty)
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: _itemExtent * 8),
                        child: ListView.builder(
                          controller: _scrollController,
                          shrinkWrap: true,
                          itemExtent: _itemExtent,
                          itemCount: _candidates.length,
                          itemBuilder: (context, index) {
                            final candidate = _candidates[index];
                            return ListTile(
                              key: ValueKey('quickOpenItem$index'),
                              selected: index == _selected,
                              selectedTileColor: colorScheme.secondaryContainer,
                              leading: Icon(quickOpenIconOf(candidate.kind)),
                              title: Text(_titleOf(candidate), maxLines: 1, overflow: TextOverflow.ellipsis),
                              onTap: () => _open(candidate),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
