import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/authentication/widgets/account_reload_scope.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_filter_sheet.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_labels.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_poster.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/routes/search_focus_observer.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/local_filter.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

/// The poster wall of the forum plugin 番剧索引 (`bgmindex`) for forum [fid]: one poster per work (a Bangumi
/// subject) with the threads filed under it. A section or a forum above the indexed ones takes in every indexed forum
/// below it.
///
/// A port of the plugin's own page (`static/app.js`): the same posters, titles, filters with their counts and orders,
/// with the filters in a bottom sheet and the active ones as chips to remove. An editor may turn the manage mode on,
/// which opens the app's editor pages from the wall; the wall loads again once it shows after the index changed
/// through the app ([BgmIndexRepository.changes]; an editor's answer is never cached), unless a work page opened from
/// it read the wall since, or is reading it ([BgmIndexWallController.offer]).
///
/// Starts over for another account (a login, a switch): the wall, the rights and the requests of the account before
/// are dropped, the filters stay.
class BgmIndexWallPage extends StatefulWidget {
  /// Constructor.
  const BgmIndexWallPage({
    required this.fid,
    this.typeId,
    this.initialFilter,
    this.repository,
    this.dataSaver,
    this.now,
    this.currentUid,
    super.key,
  });

  /// The forum (or a forum above the indexed ones) whose index is shown.
  final int fid;

  /// Only the threads of this thread type of the forum; null for all.
  final int? typeId;

  /// What to filter by from the start (the route's extra): a [BgmIndexTagPick], a tag tapped on a work page opened
  /// without its wall. Anything else is ignored.
  final Object? initialFilter;

  /// Injected for tests: makes the repository of the account logged in, called again when the page starts over for
  /// another account. The account's network client otherwise.
  final BgmIndexRepository Function()? repository;

  /// Injected for tests; the setting otherwise.
  final DataSaverMode? dataSaver;

  /// Injected for tests: the clock of the years shown ("present").
  final DateTime Function()? now;

  /// Injected for tests: the account whose order and manage mode are brought back ([BgmIndexWallMemory.restore]);
  /// the account logged in otherwise.
  final int Function()? currentUid;

  @override
  State<BgmIndexWallPage> createState() => _BgmIndexWallPageState();
}

class _BgmIndexWallPageState extends State<BgmIndexWallPage> {
  /// The filters, kept when the wall starts over for another account.
  late BgmIndexFilter _filter = switch (widget.initialFilter) {
    BgmIndexTagPick(:final tag) when tag.isNotEmpty => const BgmIndexFilter().withTag(tag),
    _ => const BgmIndexFilter(),
  };

  /// The times the wall started over because its repository found another account logged in (the account stream
  /// of [AccountReloadScope] may not have told yet, or not at all for a cookie changed under it).
  int _starts = 0;

  @override
  Widget build(BuildContext context) => AccountReloadScope(
    child: _BgmIndexWall(
      key: ValueKey(_starts),
      page: widget,
      filter: () => _filter,
      onFilter: (f) => _filter = f,
      onAccountChanged: () {
        if (mounted) setState(() => _starts++);
      },
    ),
  );
}

/// The wall of [page] for the account logged in when it was made.
class _BgmIndexWall extends StatefulWidget {
  const _BgmIndexWall({
    required this.page,
    required this.filter,
    required this.onFilter,
    required this.onAccountChanged,
    super.key,
  });

  final BgmIndexWallPage page;

  /// The filters to start with: read when the wall is made, the widget itself being kept by [AccountReloadScope]
  /// across the account changes it starts the wall over for.
  final BgmIndexFilter Function() filter;

  /// Told the filters at every change, so that a wall started over keeps them.
  final ValueChanged<BgmIndexFilter> onFilter;

  /// Told when the repository found another account logged in.
  final VoidCallback onAccountChanged;

  @override
  State<_BgmIndexWall> createState() => _BgmIndexWallState();
}

class _BgmIndexWallState extends State<_BgmIndexWall> {
  BgmIndexWallPage get page => widget.page;

  late final BgmIndexWallController _controller = BgmIndexWallController(
    repository: bgmIndexRepositoryOf(page.repository),
    fid: page.fid,
    typeId: page.typeId,
    dataSaver: page.dataSaver ?? bgmIndexDataSaver(),
    onAccountChanged: widget.onAccountChanged,
  );
  late final BgmIndexFilter _startFilter = widget.filter();
  late final _search = TextEditingController(text: _startFilter.query);
  final _searchFocus = FocusNode(debugLabel: 'bgmindex search');
  final _filtersFocus = FocusNode(debugLabel: 'bgmindex filters');
  final _clearAllFocus = FocusNode(debugLabel: 'bgmindex clear filters');

  /// Has the focus while a chip of the filters in effect has it.
  final _chipsFocus = FocusNode(debugLabel: 'bgmindex active filters', canRequestFocus: false, skipTraversal: true);
  Timer? _searchTimer;

  /// Whether the route of the wall is the one on top: the index changed meanwhile is read again once it is.
  bool _onTop = true;

  @override
  void initState() {
    super.initState();
    _controller
      ..filter = _startFilter
      ..addListener(_keepFilter)
      ..reload();
    // The order and the manage mode of another account are set back at once (before the first frame); those kept for
    // this one come from a file.
    unawaited(
      BgmIndexWallMemory.restore(page.currentUid?.call() ?? currentLoginUid()).then((changed) {
        if (changed && mounted) _controller.choicesRestored();
      }),
    );
    BgmIndexRepository.changes.addListener(_onIndexChanged);
    _searchFocus.addListener(_onSearchFocus);
    // A search kept from before (the wall started over for another account) is folded too.
    if (_startFilter.query.trim().isNotEmpty) _loadSearchFolding();
  }

  /// The search folds Simplified and Traditional once its dictionary is read: asked for when the field is first
  /// used, not when the wall opens (most visits never search).
  void _onSearchFocus() {
    if (_searchFocus.hasFocus) _loadSearchFolding();
  }

  bool _foldingAsked = false;

  void _loadSearchFolding() {
    if (_foldingAsked) return;
    _foldingAsked = true;
    unawaited(
      ensureSearchFolding().then((_) {
        if (mounted) _controller.searchFoldingReady();
      }),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onTop = ModalRoute.isCurrentOf(context) ?? true;
    // Shown again (an edit page or a work page closed): read the wall again when the index changed meanwhile.
    if (_onTop) _controller.reloadIfChanged();
  }

  @override
  void dispose() {
    BgmIndexRepository.changes.removeListener(_onIndexChanged);
    _searchTimer?.cancel();
    _search.dispose();
    _searchFocus
      ..removeListener(_onSearchFocus)
      ..dispose();
    _filtersFocus.dispose();
    _clearAllFocus.dispose();
    _chipsFocus.dispose();
    _scroll.dispose();
    _controller.dispose();
    super.dispose();
  }

  final _scroll = ScrollController();

  /// The filters and the order the grid shows now: when either changes the grid lists other works, and goes back to
  /// its top (kept where it was, the member looked at the middle of another list, or at its end past the last poster).
  late (BgmIndexFilter, BgmIndexSort) _listed = (_controller.filter, _controller.sort);

  void _keepFilter() {
    widget.onFilter(_controller.filter);
    final listed = (_controller.filter, _controller.sort);
    if (listed != _listed) {
      _listed = listed;
      if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    }
  }

  /// The index changed through the app (an undo pressed after its page closed): read again now when on top, else
  /// once shown again ([didChangeDependencies]), so that a change under several pages costs one load.
  void _onIndexChanged() {
    if (mounted && _onTop) _controller.reloadIfChanged();
  }

  void _onSearch(String text) {
    _searchTimer?.cancel();
    // As the plugin's page: the grid follows the typing after a short pause, not at every key.
    _searchTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted) _controller.filter = _controller.filter.copyWith(query: text);
    });
  }

  void _clearSearch() {
    // The clear button goes away with the text: the focus moves to the field first.
    _searchFocus.requestFocus();
    _searchTimer?.cancel();
    _search.clear();
    _controller.filter = _controller.filter.copyWith(query: '');
  }

  /// Before a chip of the filters in effect goes away with the focus on it: move the focus to "clear all" while other
  /// chips stay ([last] false), else, the row going away, to the filters button; not to the page.
  void _keepChipFocus({required bool last}) {
    if (!_chipsFocus.hasFocus) return;
    (last ? _filtersFocus : _clearAllFocus).requestFocus();
  }

  /// The forum an edit page is opened for: the wall's forum when the member edits it, else none (every forum the
  /// member edits), as app.js `editUrl`.
  Map<String, String> _editQuery() => bgmIndexEditQuery(_controller.index?.wall.info, wallFid: page.fid);

  /// The editor; its link back to the wall comes back here ([BgmIndexFromWall]) rather than opening another wall.
  Future<void> _openEditor() {
    return context.pushNamed(
      ScreenPaths.bgmIndexEdit,
      queryParameters: _editQuery(),
      extra: BgmIndexFromWall(page.fid, route: ModalRoute.of(context)),
    );
  }

  Future<void> _openWork(int sid) async {
    final c = _controller;
    final index = c.index;
    if (index == null) return;
    final result = await context.pushNamed<Object?>(
      ScreenPaths.bgmIndexWork,
      pathParameters: {'sid': '$sid'},
      queryParameters: {'fid': '${page.fid}'},
      // What the work page reads after an edit made from it comes here (offer), even while still being read: going
      // back waits for it rather than downloading the whole wall again.
      extra: BgmIndexWorkData(
        index: index,
        type: c.filter.type,
        readAt: c.readAt,
        wallRoute: ModalRoute.of(context),
        onRead: c.offer,
      ),
    );
    if (!mounted) return;
    if (result is BgmIndexTagPick) {
      c.filter = c.filter.withTag(result.tag);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final tr = context.t.bgmIndex.wall;
      final c = _controller;
      final index = c.index;
      final labels = wallLabelsOf(context);
      final forum = index?.wall.info.forum.name ?? '';
      final active = _activeFilters(context, labels);
      final compact = MediaQuery.sizeOf(context).width < 600;
      return Scaffold(
        appBar: AppBar(
          title: Text(forum.isEmpty ? tr.title : tr.forumTitle(forum: context.displayText(forum))),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: c.loading && index != null ? const LinearProgressIndicator(minHeight: 2) : const SizedBox(height: 2),
          ),
          actions: [
            IconButton(
              key: const ValueKey('bgmindex-wall-filters'),
              focusNode: _filtersFocus,
              tooltip: active.isEmpty ? tr.filters : tr.filtersOn(n: active.length),
              icon: Badge(
                isLabelVisible: active.isNotEmpty,
                label: Text('${active.length}'),
                child: const Icon(Icons.filter_list_outlined),
              ),
              onPressed: () async {
                if (c.index == null) return;
                await showWallFilterSheet(context, c, labels);
              },
            ),
            // A phone leaves the forum's name a glyph or two beside five buttons (and the back button): the order,
            // the refresh and the editor go into one menu there.
            if (compact)
              _moreMenu(context)
            else ...[
              _sortMenu(context),
              IconButton(
                key: const ValueKey('bgmindex-wall-refresh'),
                tooltip: tr.refresh,
                icon: const Icon(Icons.refresh_outlined),
                // Kept enabled while loading (a focused button must not turn off): a press meanwhile does nothing.
                onPressed: _refresh,
              ),
            ],
            if (c.canEdit)
              IconButton(
                key: const ValueKey('bgmindex-wall-manage'),
                tooltip: tr.manage,
                isSelected: c.manage,
                icon: const Icon(Icons.edit_note_outlined),
                selectedIcon: const Icon(Icons.edit_note),
                onPressed: () => c.manage = !c.manage,
              ),
            if (c.manage && !compact)
              IconButton(
                key: const ValueKey('bgmindex-wall-editor'),
                tooltip: tr.editor,
                icon: const Icon(Icons.fact_check_outlined),
                onPressed: () async => _openEditor(),
              ),
          ],
        ),
        // The app's page keys: F5 and Ctrl+R read the wall again, as its refresh button does.
        body: KeyboardPageActions(onRefresh: _refresh, child: _body(context, labels, active)),
      );
    },
  );

  void _refresh() {
    if (!_controller.loading) _controller.reload();
  }

  Widget _sortMenu(BuildContext context) {
    final c = _controller;
    return PopupMenuButton<BgmIndexSort>(
      key: const ValueKey('bgmindex-wall-sort'),
      tooltip: context.t.bgmIndex.wall.sort,
      icon: const Icon(Icons.sort_outlined),
      initialValue: c.sort,
      onSelected: (sort) => c.sort = sort,
      itemBuilder: (context) => [for (final sort in BgmIndexSort.values) _sortItem<BgmIndexSort>(context, sort)],
    );
  }

  PopupMenuEntry<T> _sortItem<T extends Object>(BuildContext context, BgmIndexSort sort) => CheckedPopupMenuItem<T>(
    key: ValueKey('bgmindex-sort-${sort.name}'),
    value: sort as T,
    checked: sort == _controller.sort,
    child: Text(_sortLabel(context, sort)),
  );

  /// The order, the refresh and the editor in one menu, for a narrow screen.
  Widget _moreMenu(BuildContext context) {
    final tr = context.t.bgmIndex.wall;
    final c = _controller;
    return PopupMenuButton<Object>(
      key: const ValueKey('bgmindex-wall-more'),
      tooltip: tr.more,
      icon: const Icon(Icons.more_vert),
      onSelected: (value) async {
        switch (value) {
          case final BgmIndexSort sort:
            c.sort = sort;
          case _WallAction.refresh:
            _refresh();
          case _WallAction.editor:
            await _openEditor();
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(enabled: false, height: 32, child: Text(tr.sort)),
        for (final sort in BgmIndexSort.values) _sortItem<Object>(context, sort),
        const PopupMenuDivider(),
        PopupMenuItem(
          key: const ValueKey('bgmindex-wall-refresh'),
          value: _WallAction.refresh,
          child: ListTile(leading: const Icon(Icons.refresh_outlined), title: Text(tr.refresh)),
        ),
        if (c.manage)
          PopupMenuItem(
            key: const ValueKey('bgmindex-wall-editor'),
            value: _WallAction.editor,
            child: ListTile(leading: const Icon(Icons.fact_check_outlined), title: Text(tr.editor)),
          ),
      ],
    );
  }

  String _sortLabel(BuildContext context, BgmIndexSort sort) {
    final tr = context.t.bgmIndex.wall;
    return switch (sort) {
      BgmIndexSort.recent => tr.sortRecent,
      BgmIndexSort.air => tr.sortAir,
      BgmIndexSort.name => tr.sortName,
      BgmIndexSort.score => tr.sortScore,
      BgmIndexSort.count => tr.sortCount,
    };
  }

  /// The filters in effect as removable chips: (key, label, what removing it leaves).
  List<(String, String, BgmIndexFilter)> _activeFilters(BuildContext context, WallLabels labels) {
    final f = _controller.filter;
    final types = _controller.index?.wall.types ?? const {};
    final tr = context.t.bgmIndex.wall;
    return [
      if (f.type != 0) ('type', context.displayText(types[f.type] ?? '${f.type}'), f.copyWith(type: 0)),
      if (f.kind case final kind?) ('kind', labels.kindLabel(kind), f.copyWith(clearKind: true)),
      if (f.year.isNotEmpty) ('year', f.year, f.copyWith(year: '')),
      if (f.source.isNotEmpty) ('source', labels.tagLabel(f.source), f.copyWith(source: '')),
      if (f.audience.isNotEmpty) ('audience', labels.tagLabel(f.audience), f.copyWith(audience: '')),
      for (final g in f.genres)
        ('genre-$g', labels.tagLabel(g), f.copyWith(genres: [...f.genres.where((x) => x != g)])),
      if (f.query.trim().isNotEmpty) ('query', tr.searchFilter(text: f.query.trim()), f.copyWith(query: '')),
    ];
  }

  Widget _body(BuildContext context, WallLabels labels, List<(String, String, BgmIndexFilter)> active) {
    final c = _controller;
    final index = c.index;
    if (index == null) {
      if (c.unavailable case final access?) {
        return FailureView(
          key: ValueKey(access.runtimeType),
          failure: wallFailureOf(context, access),
          onRetry: wallFailureRetries(access) ? c.reload : null,
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    final tr = context.t.bgmIndex.wall;
    final cards = c.cards(labels.key, titleOf: labels.titleOf, nameKey: labels.nameKey);
    final works = cards.where((e) => !e.unsorted).length;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final now = page.now?.call() ?? DateTime.now();
    return RefreshIndicator(
      onRefresh: c.load,
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: ListenableBuilder(
                listenable: _search,
                // Gives its focus up when a page or a sheet opens over the wall (SearchFocusObserver): kept, it would
                // be handed back on the way back and bring the on-screen keyboard up over the wall.
                builder: (context, _) => PageSearchField(
                  child: TextField(
                    key: const ValueKey('bgmindex-wall-search'),
                    controller: _search,
                    focusNode: _searchFocus,
                    onChanged: _onSearch,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: tr.search,
                      prefixIcon: const Icon(Icons.search_outlined),
                      isDense: true,
                      border: const OutlineInputBorder(),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(tooltip: tr.clearSearch, icon: const Icon(Icons.clear), onPressed: _clearSearch),
                    ),
                  ),
                ),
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
                      for (final (key, label, rest) in active)
                        InputChip(
                          key: ValueKey('bgmindex-active-$key'),
                          label: Text(label),
                          deleteButtonTooltipMessage: tr.removeFilter(label: label),
                          onDeleted: () {
                            _keepChipFocus(last: active.length == 1);
                            if (key == 'query') {
                              _clearSearch();
                            } else {
                              c.filter = rest;
                            }
                          },
                        ),
                      ActionChip(
                        key: const ValueKey('bgmindex-active-clear'),
                        focusNode: _clearAllFocus,
                        label: Text(tr.clearAll),
                        onPressed: () {
                          _keepChipFocus(last: true);
                          _searchTimer?.cancel();
                          _search.clear();
                          c.filter = const BgmIndexFilter();
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr.count(n: works),
                    key: const ValueKey('bgmindex-wall-count'),
                    style: textTheme.bodyMedium,
                  ),
                  if (index.wall.pending > 0)
                    Text(
                      tr.pending(n: index.wall.pending),
                      style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                ],
              ),
            ),
          ),
          if (cards.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(tr.empty, key: const ValueKey('bgmindex-wall-empty'), style: textTheme.bodyLarge),
                ),
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, 16 + MediaQuery.paddingOf(context).bottom),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  const spacing = 12.0;
                  final width = constraints.crossAxisExtent;
                  final columns = wallColumns(
                    width,
                    spacing: spacing,
                    narrow: MediaQuery.sizeOf(context).width < 600,
                    textScale: MediaQuery.textScalerOf(context).scale(1),
                  );
                  final itemWidth = (width - spacing * (columns - 1)) / columns;
                  return SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: spacing,
                      mainAxisSpacing: 16,
                      mainAxisExtent:
                          itemWidth * wallPosterCoverRatio + wallPosterTextHeight(MediaQuery.textScalerOf(context)),
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) => _poster(context, labels, cards[i], now),
                      childCount: cards.length,
                      findChildIndexCallback: (key) {
                        final i = cards.indexWhere((e) => ValueKey(_posterKey(e)) == key);
                        return i < 0 ? null : i;
                      },
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  static String _posterKey(BgmIndexCard card) => 'bgmindex-poster-${card.subject?.id ?? 'unsorted'}';

  Widget _poster(BuildContext context, WallLabels labels, BgmIndexCard card, DateTime now) {
    final tr = context.t.bgmIndex.wall;
    final c = _controller;
    final sep = tr.labelSeparator;
    final key = ValueKey(_posterKey(card));
    final subject = card.subject;
    if (subject == null) {
      return WallPoster(
        key: key,
        title: tr.unsorted,
        subtitle: tr.adminOnly,
        count: card.threads.length,
        semanticsLabel: [tr.unsorted, tr.adminOnly, tr.threadsCount(n: card.threads.length)].join(sep),
        cover: '',
        coverPlaceholder: tr.unsortedSub,
        dataSaver: c.dataSaver,
        // Its threads also in the manage mode, each with its edit button (app.js opens the list with a 修改 link per
        // thread): the editor's unmatched tab lists only some of them (not the queued ones, nor those the plugin never
        // recorded), so it is offered on that page instead.
        onTap: () async => _openWork(0),
      );
    }
    final title = labels.titleOf(subject);
    final kind = subject.kind == BgmIndexKind.tv ? null : labels.kindLabel(subject.kind);
    final years = bgmIndexYearLabel(subject, now: now, present: tr.present);
    final blurred = subject.nsfw && !c.showNsfw;
    return WallPoster(
      key: key,
      title: title,
      subtitle: years,
      count: card.threads.length,
      kind: kind,
      semanticsLabel: [
        title,
        labels.kindLabel(subject.kind),
        if (years.isNotEmpty) years,
        tr.threadsCount(n: card.threads.length),
        // The mark drawn on a blurred cover, which is out of the label's reach.
        if (blurred) tr.r18Badge,
      ].join(sep),
      cover: subject.image,
      coverPlaceholder: title,
      dataSaver: c.dataSaver,
      blurred: blurred,
      onTap: () async => _openWork(subject.id),
      editTooltip: tr.fixSubject,
      // Nothing read again when it closes unless the index changed (see didChangeDependencies): a look without a
      // save costs no download of the whole wall.
      onEdit: c.manage
          ? () async {
              await context.pushNamed(
                ScreenPaths.bgmIndexWorkEdit,
                pathParameters: {'sid': '${subject.id}'},
                queryParameters: _editQuery(),
              );
            }
          : null,
    );
  }
}

/// The actions of the wall's menu on a narrow screen besides the orders.
enum _WallAction { refresh, editor }
