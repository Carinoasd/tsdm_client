import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_labels.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_scope.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_wall_card.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_wall_filter_sheet.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_wall_state.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/local_filter.dart';

/// The music wall of the forum plugin 音乐索引 (`bgmmusic`): the releases, artists and works of the music boards with
/// the threads filed under them. [fid] is a music board, or a category or parent of music boards; null for every music
/// board the member may view.
///
/// A port of the plugin's own page (`static/music.js`): the same three views, cards, search, filters with their
/// counts and orders, with the filters in a bottom sheet and those in effect as chips to remove. The view and the
/// order are the account's (`BgmMusicMemory`); the filters and the search are the page's and stay when it starts
/// over for another account. An editor may turn the manage mode on, which shows the way to the editor's pages.
class BgmMusicWallPage extends StatefulWidget {
  /// Constructor.
  const BgmMusicWallPage({
    this.fid,
    this.typeId,
    this.initialData,
    this.repository,
    this.dataSaver,
    this.currentUid,
    super.key,
  });

  /// The board (or a board above music boards) whose index is shown; null for every music board.
  final int? fid;

  /// The thread type the wall's thread-type filter starts on; null for all.
  final int? typeId;

  /// The route's extra: the `BgmMusicIndexSource` of the page that opened this one, so that the page shows without asking
  /// again. Anything else, or nothing (a link), makes the page read the index itself.
  final Object? initialData;

  /// Injected for tests: makes the repository of the account logged in, called again when the page starts over for
  /// another account. The account's network client otherwise.
  final BgmMusicRepository Function()? repository;

  /// Injected for tests; the setting otherwise.
  final DataSaverMode? dataSaver;

  /// Injected for tests: the account whose choices are brought back; the account logged in otherwise.
  final int Function()? currentUid;

  @override
  State<BgmMusicWallPage> createState() => _BgmMusicWallPageState();
}

class _BgmMusicWallPageState extends State<BgmMusicWallPage> {
  /// The filters and the search: above the scope, which starts everything under it over for another account.
  late final BgmMusicWallState _state = BgmMusicWallState(typeId: widget.typeId);

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => BgmMusicScope(
    fid: widget.fid,
    initialData: widget.initialData,
    repository: widget.repository,
    dataSaver: widget.dataSaver,
    currentUid: widget.currentUid,
    wall: true,
    builder: (context, session) => _Wall(session: session, state: _state),
  );
}

/// The wall of [session]'s account.
class _Wall extends StatefulWidget {
  const _Wall({required this.session, required this.state});

  final BgmMusicSession session;

  final BgmMusicWallState state;

  @override
  State<_Wall> createState() => _WallState();
}

/// A filter in effect: what its chip is called in the keys, its label, and the filters without it.
typedef _Active = ({String id, String label, BgmMusicFilter rest});

class _WallState extends State<_Wall> {
  BgmMusicSession get session => widget.session;

  BgmMusicWallState get state => widget.state;

  late final _search = TextEditingController(text: state.filter.query);
  final _searchFocus = FocusNode(debugLabel: 'bgmmusic search');
  final _filtersFocus = FocusNode(debugLabel: 'bgmmusic filters');
  final _clearAllFocus = FocusNode(debugLabel: 'bgmmusic clear filters');

  /// Has the focus while a chip of the filters in effect has it.
  final _chipsFocus = FocusNode(debugLabel: 'bgmmusic active filters', canRequestFocus: false, skipTraversal: true);
  final _scroll = ScrollController();
  Timer? _searchTimer;

  /// Whether the dictionary the search folds Simplified and Traditional with was asked for.
  bool _foldingAsked = false;

  @override
  void initState() {
    super.initState();
    state.addListener(_onFilter);
    _searchFocus.addListener(_onSearchFocus);
  }

  @override
  void dispose() {
    state.removeListener(_onFilter);
    // Typed within the last moment before the page starts over for another account: kept with the other filters.
    if (_searchTimer?.isActive ?? false) {
      state.keepQuery(_search.text);
    }
    _searchTimer?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    _filtersFocus.dispose();
    _clearAllFocus.dispose();
    _chipsFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onFilter() {
    if (!mounted) return;
    setState(() {});
    _toTop();
  }

  /// What is listed changed (a filter, the search, the view, the order): the grid shows it from its top, not from
  /// wherever the list before was scrolled to.
  void _toTop() {
    if (_scroll.hasClients && _scroll.offset != 0) {
      _scroll.jumpTo(0);
    }
  }

  /// The search field is used: load the dictionary that lets either script find the other, without waiting; what is
  /// shown is compared again once it is there.
  void _onSearchFocus() {
    if (!_searchFocus.hasFocus || _foldingAsked) return;
    _foldingAsked = true;
    unawaited(
      ensureSearchFolding().then((_) {
        if (mounted) setState(() {});
      }),
    );
  }

  void _onSearch(String text) {
    _searchTimer?.cancel();
    // As the plugin's page: the grid follows the typing after a short pause, not at every key.
    _searchTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted) state.filter = state.filter.copyWith(query: text);
    });
  }

  /// Empty the search at once. [fromField] is the field's own clear button: it goes away with the text, so the focus
  /// moves to the field first. The chip of the search does not do that, which would bring up the on-screen keyboard
  /// over the grid when only the search was to go; [_keepChipFocus] places the focus there.
  void _clearSearch({bool fromField = false}) {
    if (fromField) _searchFocus.requestFocus();
    // A wait for the typing to pause that is still running would filter the grid again by the text just cleared.
    _searchTimer?.cancel();
    _search.clear();
    state.filter = state.filter.copyWith(query: '');
  }

  void _clearAll() {
    _searchTimer?.cancel();
    _search.clear();
    state.filter = const BgmMusicFilter();
  }

  /// Before a chip of the filters in effect goes away with the focus on it: move the focus to "clear all" while other
  /// chips stay ([last] false), else, the row going away, to the filters button; not to the page.
  void _keepChipFocus({required bool last}) {
    if (!_chipsFocus.hasFocus) return;
    (last ? _filtersFocus : _clearAllFocus).requestFocus();
  }

  void _setView(BgmMusicView view) {
    if (view == BgmMusicMemory.view) return;
    BgmMusicMemory.view = view;
    setState(() {});
    _toTop();
  }

  void _setSort(BgmMusicSort sort) {
    if (sort == BgmMusicMemory.sort) return;
    BgmMusicMemory.sort = sort;
    setState(() {});
    _toTop();
  }

  /// Before a sheet or a menu opens over the page: a search field that kept the focus would bring the on-screen
  /// keyboard back over it, and again when it closes, over the grid that was just reordered or filtered.
  void _releaseFocus() => FocusManager.instance.primaryFocus?.unfocus();

  Future<void> _openFilters() async {
    if (session.index == null) return;
    _releaseFocus();
    await showBgmMusicWallFilterSheet(context, state: state, index: () => mounted ? session.index : null);
  }

  void _openEditor() => unawaited(session.openEditor<void>(ScreenPaths.bgmMusicEdit));

  String _sortLabel(BuildContext context, BgmMusicSort sort) {
    final tr = context.t.bgmMusic.wall;
    return switch (sort) {
      BgmMusicSort.recent => tr.sortRecent,
      BgmMusicSort.date => tr.sortDate,
      BgmMusicSort.name => tr.sortName,
      BgmMusicSort.count => tr.sortCount,
    };
  }

  PopupMenuEntry<T> _sortItem<T extends Object>(BuildContext context, BgmMusicSort sort) => CheckedPopupMenuItem<T>(
    key: ValueKey('bgmmusic-wall-sort-${sort.name}'),
    value: sort as T,
    checked: sort == BgmMusicMemory.sort,
    child: Text(_sortLabel(context, sort)),
  );

  Widget _sortMenu(BuildContext context) => PopupMenuButton<BgmMusicSort>(
    key: const ValueKey('bgmmusic-wall-sort'),
    tooltip: context.t.bgmMusic.wall.sort,
    icon: const Icon(Icons.sort_outlined),
    initialValue: BgmMusicMemory.sort,
    onOpened: _releaseFocus,
    onSelected: _setSort,
    itemBuilder: (context) => [for (final sort in BgmMusicSort.values) _sortItem<BgmMusicSort>(context, sort)],
  );

  /// The order, the refresh and the editor in one menu, for a narrow screen.
  Widget _moreMenu(BuildContext context) {
    final tr = context.t.bgmMusic.wall;
    return PopupMenuButton<Object>(
      key: const ValueKey('bgmmusic-wall-more'),
      tooltip: tr.more,
      icon: const Icon(Icons.more_vert),
      onOpened: _releaseFocus,
      onSelected: (value) {
        switch (value) {
          case final BgmMusicSort sort:
            _setSort(sort);
          case _WallAction.refresh:
            unawaited(session.refresh());
          case _WallAction.editor:
            _openEditor();
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(enabled: false, height: 32, child: Text(tr.sort)),
        for (final sort in BgmMusicSort.values) _sortItem<Object>(context, sort),
        const PopupMenuDivider(),
        PopupMenuItem(
          key: const ValueKey('bgmmusic-wall-refresh'),
          value: _WallAction.refresh,
          child: ListTile(leading: const Icon(Icons.refresh_outlined), title: Text(tr.refresh)),
        ),
        if (session.manage)
          PopupMenuItem(
            key: const ValueKey('bgmmusic-wall-editor'),
            value: _WallAction.editor,
            child: ListTile(leading: const Icon(Icons.fact_check_outlined), title: Text(tr.editor)),
          ),
      ],
    );
  }

  /// The filters in effect, in the order of the filter sheet, the search last.
  List<_Active> _activeFilters(BuildContext context, BgmMusicIndex? index) {
    final tr = context.t.bgmMusic;
    final f = state.filter;
    return [
      if (f.media case final media?)
        (id: 'media', label: bgmMusicMediaLabel(context, media), rest: f.copyWith(clearMedia: true)),
      if (f.kind case final kind? when kind != BgmMusicKind.none)
        (id: 'kind', label: bgmMusicKindLabel(context, kind), rest: f.copyWith(clearKind: true)),
      if (f.role case final role?)
        (id: 'role', label: bgmMusicRoleLabel(context, role), rest: f.copyWith(clearRole: true)),
      if (f.source case final source?)
        (id: 'source', label: bgmMusicFamilyLabel(context, source), rest: f.copyWith(clearSource: true)),
      if (f.type != 0)
        (
          id: 'type',
          label: index == null ? tr.wall.unknownType(id: f.type) : bgmMusicWallTypeLabel(context, index, f.type),
          rest: f.copyWith(type: 0),
        ),
      if (f.year.isNotEmpty) (id: 'year', label: tr.labels.year(y: f.year), rest: f.copyWith(year: '')),
      if (f.query.trim().isNotEmpty)
        (id: 'query', label: tr.wall.searchFilter(text: f.query.trim()), rest: f.copyWith(query: '')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic;
    final index = session.index;
    if (index != null) {
      state.adopt(index);
    }
    final forum = index?.wall.info.name ?? '';
    final active = _activeFilters(context, index);
    final compact = MediaQuery.sizeOf(context).width < 600;
    return Scaffold(
      appBar: AppBar(
        title: Text(forum.isEmpty ? tr.title : tr.wall.forumTitle(forum: context.displayText(forum))),
        bottom: session.progress,
        actions: [
          IconButton(
            key: const ValueKey('bgmmusic-wall-filters'),
            focusNode: _filtersFocus,
            tooltip: active.isEmpty ? tr.wall.filters : tr.wall.filtersOn(n: active.length),
            icon: Badge(
              isLabelVisible: active.isNotEmpty,
              label: Text('${active.length}'),
              child: const Icon(Icons.filter_list_outlined),
            ),
            onPressed: _openFilters,
          ),
          // A phone leaves the board's name a glyph or two beside five buttons (and the back button): the order, the
          // refresh and the editor go into one menu there.
          if (compact)
            _moreMenu(context)
          else ...[
            _sortMenu(context),
            IconButton(
              key: const ValueKey('bgmmusic-wall-refresh'),
              tooltip: tr.wall.refresh,
              icon: const Icon(Icons.refresh_outlined),
              // Kept enabled while loading (a focused button must not turn off): a press meanwhile does nothing.
              onPressed: session.refresh,
            ),
          ],
          if (session.canEdit)
            IconButton(
              key: const ValueKey('bgmmusic-wall-manage'),
              tooltip: tr.wall.manage,
              isSelected: session.manage,
              icon: const Icon(Icons.edit_note_outlined),
              selectedIcon: const Icon(Icons.edit_note),
              onPressed: () => session.manage = !session.manage,
            ),
          if (session.manage && !compact)
            IconButton(
              key: const ValueKey('bgmmusic-wall-editor'),
              tooltip: tr.wall.editor,
              icon: const Icon(Icons.fact_check_outlined),
              onPressed: _openEditor,
            ),
        ],
      ),
      // The app's page keys: F5 and Ctrl+R read the index again, as the refresh button does.
      body: KeyboardPageActions(
        onRefresh: session.refresh,
        child: session.body((index) => _content(context, index, active)),
      ),
    );
  }

  Widget _content(BuildContext context, BgmMusicIndex index, List<_Active> active) {
    final tr = context.t.bgmMusic;
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final view = BgmMusicMemory.view;
    final cards = state.cards(index, view, BgmMusicMemory.sort, bgmMusicLocaleOf(context), bgmMusicNamesKey(context));
    final scaler = MediaQuery.textScalerOf(context);
    final windowWidth = MediaQuery.sizeOf(context).width;
    return RefreshIndicator(
      onRefresh: session.refresh,
      child: CustomScrollView(
        controller: _scroll,
        // A wall of a few cards can still be pulled to read it again.
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: ListenableBuilder(
                listenable: _search,
                builder: (context, _) => TextField(
                  key: const ValueKey('bgmmusic-wall-search'),
                  controller: _search,
                  focusNode: _searchFocus,
                  onChanged: _onSearch,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: tr.wall.search,
                    prefixIcon: const Icon(Icons.search_outlined),
                    isDense: true,
                    border: const OutlineInputBorder(),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            key: const ValueKey('bgmmusic-wall-search-clear'),
                            tooltip: tr.wall.clearSearch,
                            icon: const Icon(Icons.clear),
                            onPressed: () => _clearSearch(fromField: true),
                          ),
                  ),
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              // The count beside the views where both fit, under them on a narrow screen.
              child: Wrap(
                spacing: 12,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<BgmMusicView>(
                    showSelectedIcon: false,
                    segments: [
                      for (final v in BgmMusicView.values)
                        ButtonSegment(
                          value: v,
                          label: Text(
                            bgmMusicViewLabel(context, v),
                            key: ValueKey('bgmmusic-wall-view-${v.name}'),
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                    ],
                    selected: {view},
                    onSelectionChanged: (chosen) => _setView(chosen.first),
                  ),
                  Text(
                    bgmMusicWallCountText(context, view, cards),
                    key: const ValueKey('bgmmusic-wall-count'),
                    style: textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ),
          if (active.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Focus(
                  focusNode: _chipsFocus,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final (:id, :label, :rest) in active)
                        InputChip(
                          key: ValueKey('bgmmusic-wall-active-$id'),
                          label: Text(label),
                          deleteButtonTooltipMessage: tr.wall.removeFilter(label: label),
                          onDeleted: () {
                            _keepChipFocus(last: active.length == 1);
                            if (id == 'query') {
                              _clearSearch();
                            } else {
                              state.filter = rest;
                            }
                          },
                        ),
                      ActionChip(
                        key: const ValueKey('bgmmusic-wall-clear'),
                        focusNode: _clearAllFocus,
                        label: Text(tr.wall.clearAll),
                        onPressed: () {
                          _keepChipFocus(last: true);
                          _clearAll();
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (index.wall.pending > 0)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  tr.wall.pending(n: index.wall.pending),
                  key: const ValueKey('bgmmusic-wall-pending'),
                  style: textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ),
          if (cards.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tr.wall.empty,
                        key: const ValueKey('bgmmusic-wall-empty'),
                        style: textTheme.bodyLarge,
                        textAlign: TextAlign.center,
                      ),
                      if (active.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        OutlinedButton(
                          key: const ValueKey('bgmmusic-wall-empty-clear'),
                          onPressed: _clearAll,
                          child: Text(tr.wall.clearAll),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(12, 12, 12, 16 + MediaQuery.paddingOf(context).bottom),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.crossAxisExtent;
                  final columns = bgmMusicWallColumns(width: width, windowWidth: windowWidth, scaler: scaler);
                  final cardWidth = (width - bgmMusicWallSpacing * (columns - 1)) / columns;
                  final shape = switch (view) {
                    BgmMusicView.release => BgmMusicCoverShape.square,
                    BgmMusicView.artist => BgmMusicCoverShape.round,
                    BgmMusicView.work => BgmMusicCoverShape.portrait,
                  };
                  // Built as they scroll into view: a wall has thousands of cards.
                  return SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: bgmMusicWallSpacing,
                      mainAxisSpacing: 14,
                      // The cover in the view's shape and the room of the longest text: one height for every card,
                      // so the covers of a row line up whatever the names.
                      mainAxisExtent: cardWidth * shape.ratio + bgmMusicWallTextHeight(scaler),
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) => _card(context, index, cards[i], shape),
                      childCount: cards.length,
                      findChildIndexCallback: (key) => key is ValueKey<String> ? state.positionOf(key.value) : null,
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, BgmMusicIndex index, BgmMusicCard card, BgmMusicCoverShape shape) {
    final tr = context.t.bgmMusic;
    final key = ValueKey(bgmMusicWallCardKey(card));
    final threads = tr.threads.count(n: card.count);
    String joined(Iterable<String> parts, String separator) => parts.where((e) => e.isNotEmpty).join(separator);
    String said(Iterable<String> parts) => joined(parts, tr.labels.listSeparator);
    switch (card) {
      case BgmMusicCard(release: final e?):
        final title = bgmMusicReleaseTitle(context, e.release);
        final tag = bgmMusicReleaseTag(context, e);
        final subtitle = joined([
          index.artistLine(e),
          bgmMusicYear(e.release.date),
          bgmMusicEditionsText(context, e.release),
        ], tr.labels.separator);
        return BgmMusicWallCard(
          key: key,
          title: title,
          subtitle: subtitle,
          count: card.count,
          tag: tag,
          semanticsLabel: said([title, tag, subtitle, threads]),
          cover: e.release.image,
          placeholder: title,
          dataSaver: session.dataSaver,
          onTap: () => unawaited(session.open<void>(ScreenPaths.bgmMusicRelease, pathParameters: {'sid': '${e.id}'})),
          editTooltip: tr.wall.fixRelease(title: title),
          // Only where the member edits: a release with a thread in one of their boards.
          onEdit: session.manage && bgmMusicEditsRelease(index.wall.info, e)
              ? () => unawaited(
                  session.openEditor<void>(ScreenPaths.bgmMusicReleaseEdit, pathParameters: {'sid': '${e.id}'}),
                )
              : null,
        );
      case BgmMusicCard(artist: final a?):
        final title = bgmMusicArtistName(a);
        final subtitle = tr.labels.releaseCount(n: card.releaseCount);
        return BgmMusicWallCard(
          key: key,
          title: title,
          subtitle: subtitle,
          count: card.count,
          shape: shape,
          semanticsLabel: said([title, subtitle, threads]),
          cover: a.image,
          placeholder: title,
          dataSaver: session.dataSaver,
          onTap: () => unawaited(session.open<void>(ScreenPaths.bgmMusicArtist, pathParameters: {'aid': '${a.id}'})),
        );
      case BgmMusicCard(work: final w?):
        final title = bgmMusicWorkTitle(context, w);
        final tag = bgmMusicFamilyLabel(context, index.familyOf(w.id));
        final subtitle = joined([
          tr.labels.releaseCount(n: card.releaseCount),
          bgmMusicYear(w.date),
        ], tr.labels.separator);
        return BgmMusicWallCard(
          key: key,
          title: title,
          subtitle: subtitle,
          count: card.count,
          shape: shape,
          tag: tag,
          semanticsLabel: said([title, tag, subtitle, threads]),
          cover: w.image,
          placeholder: title,
          dataSaver: session.dataSaver,
          onTap: () => unawaited(session.open<void>(ScreenPaths.bgmMusicWork, pathParameters: {'sid': '${w.id}'})),
        );
      default:
        // The threads no release was found for (music.js `card`'s `unsorted`): no picture, what it is in its place.
        return BgmMusicWallCard(
          key: key,
          title: tr.wall.unsorted,
          subtitle: tr.wall.adminOnly,
          count: card.count,
          semanticsLabel: said([tr.wall.unsorted, tr.wall.unsortedSub, tr.wall.adminOnly, threads]),
          cover: '',
          placeholder: tr.wall.unsortedSub,
          dataSaver: session.dataSaver,
          onTap: () => unawaited(session.open<void>(ScreenPaths.bgmMusicUnsorted)),
        );
    }
  }
}

/// The actions of the wall's menu on a narrow screen besides the orders.
enum _WallAction { refresh, editor }
