import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_labels.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_wall_state.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/show_bottom_sheet.dart';

/// How many years show before the chip that shows the rest.
const int bgmMusicWallYearsShown = 12;

/// The kinds in the order of the plugin's format chips (music.js `KINDS`).
const List<BgmMusicKind> bgmMusicWallKindOrder = [
  BgmMusicKind.single,
  BgmMusicKind.album,
  BgmMusicKind.ost,
  BgmMusicKind.live,
];

/// The count line of the wall in [view] (music.js `n_rel`, `n_art`, `n_work`): the cards without the unsorted one.
String bgmMusicWallCountText(BuildContext context, BgmMusicView view, List<BgmMusicCard> cards) {
  final tr = context.t.bgmMusic.labels;
  final n = cards.where((card) => !card.unsorted).length;
  return switch (view) {
    BgmMusicView.release => tr.releaseCount(n: n),
    BgmMusicView.artist => tr.artistCount(n: n),
    BgmMusicView.work => tr.workCount(n: n),
  };
}

/// The name of the thread type [typeId] as a filter of [index]'s wall: its name, or its number for a type the
/// boards do not have (a filter kept from another account's wall), so that it can still be seen and removed.
String bgmMusicWallTypeLabel(BuildContext context, BgmMusicIndex index, int typeId) =>
    bgmMusicTypeName(context, index, typeId) ?? context.t.bgmMusic.wall.unknownType(id: typeId);

/// Show the filters of the music wall in a bottom sheet (music.js `renderFilters`): the media, kinds, roles,
/// sources, thread types and years as chips with the number of releases each would show. Every change applies at
/// once; the grid under the sheet follows. [index] gives the index the wall shows now.
Future<void> showBgmMusicWallFilterSheet(
  BuildContext context, {
  required BgmMusicWallState state,
  required BgmMusicIndex? Function() index,
}) => showCustomBottomSheet<void>(
  context: context,
  title: context.t.bgmMusic.wall.filters,
  builder: (_) => BgmMusicWallFilterSheet(state: state, index: index),
);

/// The content of [showBgmMusicWallFilterSheet].
class BgmMusicWallFilterSheet extends StatefulWidget {
  /// Constructor.
  const BgmMusicWallFilterSheet({required this.state, required this.index, super.key});

  /// The wall's filters.
  final BgmMusicWallState state;

  /// The index the wall shows now, null for none.
  final BgmMusicIndex? Function() index;

  @override
  State<BgmMusicWallFilterSheet> createState() => _BgmMusicWallFilterSheetState();
}

class _BgmMusicWallFilterSheetState extends State<BgmMusicWallFilterSheet> {
  bool _allYears = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.state,
    builder: (context, _) {
      final state = widget.state;
      final index = widget.index();
      if (index == null) {
        return const SizedBox.shrink();
      }
      final tr = context.t.bgmMusic.wall;
      final theme = Theme.of(context);
      final f = state.filter;
      final facets = state.facets(index);
      final view = BgmMusicMemory.view;
      // The same cards as the grid under the sheet asks for: computed once for both.
      final cards = state.cards(index, view, BgmMusicMemory.sort, bgmMusicLocaleOf(context), bgmMusicNamesKey(context));

      Widget chip({
        required String id,
        required String label,
        required bool selected,
        required VoidCallback onTap,
        int? count,
      }) => ChoiceChip(
        key: ValueKey('bgmmusic-filter-$id'),
        label: Text(
          count == null ? label : '$label  $count',
          semanticsLabel: count == null ? label : tr.option(label: label, n: count),
        ),
        selected: selected,
        // As the plugin's chips: a press on the one chosen keeps it; "all" takes it back.
        onSelected: (_) => onTap(),
      );

      Widget section(String title, List<Widget> chips) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(header: true, child: Text(title, style: theme.textTheme.titleSmall)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: chips),
          ],
        ),
      );

      // An option shows when a release would show under it, or when it is the one chosen (music.js: `f.x[k] ||
      // st.x === k`), so that a choice nothing matches any more can still be seen and changed.
      List<K> shown<K>(Iterable<K> options, Map<K, int> counts, K? chosen) => [
        for (final option in options)
          if ((counts[option] ?? 0) > 0 || option == chosen) option,
      ];

      final media = shown(BgmMusicMedia.values, facets.media, f.media);
      final kinds = shown(bgmMusicWallKindOrder, facets.kinds, f.kind);
      final roles = shown(BgmMusicRole.values, facets.roles, f.role);
      final sources = shown(BgmMusicFamily.values, facets.sources, f.source);
      // By ascending id, as the web page lists them (JavaScript walks integer keys in that order).
      final types = shown(index.wall.types.keys.sorted((a, b) => a.compareTo(b)), facets.types, f.type);
      final years = [
        ...facets.yearsLatestFirst,
        if (f.year.isNotEmpty && !facets.years.containsKey(f.year)) f.year,
      ]..sort((a, b) => b.compareTo(a));
      final foldedYears = years.length - bgmMusicWallYearsShown;
      final shownYears = [
        for (final (i, year) in years.indexed)
          if (_allYears || i < bgmMusicWallYearsShown || year == f.year) year,
      ];

      return ListView(
        padding: EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    bgmMusicWallCountText(context, view, cards),
                    key: const ValueKey('bgmmusic-filter-count'),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                TextButton(
                  key: const ValueKey('bgmmusic-filter-clear'),
                  // Kept enabled while nothing filters: a focused button must not turn off under the focus. The
                  // search is the page's field, not the sheet's: it stays.
                  onPressed: () => state.filter = BgmMusicFilter(query: f.query),
                  child: Text(tr.clearAll),
                ),
              ],
            ),
          ),
          section(tr.filterMedia, [
            chip(
              id: 'media-all',
              label: tr.all,
              count: facets.mediaAll,
              selected: f.media == null,
              onTap: () => state.filter = f.copyWith(clearMedia: true),
            ),
            for (final m in media)
              chip(
                id: 'media-${m.name}',
                label: bgmMusicMediaLabel(context, m),
                count: facets.media[m] ?? 0,
                selected: f.media == m,
                onTap: () => state.filter = f.copyWith(media: m),
              ),
          ]),
          if (kinds.isNotEmpty)
            section(tr.filterKind, [
              chip(
                id: 'kind-all',
                label: tr.all,
                selected: f.kind == null,
                onTap: () => state.filter = f.copyWith(clearKind: true),
              ),
              for (final k in kinds)
                chip(
                  id: 'kind-${k.name}',
                  label: bgmMusicKindLabel(context, k),
                  count: facets.kinds[k] ?? 0,
                  selected: f.kind == k,
                  onTap: () => state.filter = f.copyWith(kind: k),
                ),
            ]),
          if (roles.isNotEmpty)
            section(tr.filterRole, [
              chip(
                id: 'role-all',
                label: tr.all,
                selected: f.role == null,
                onTap: () => state.filter = f.copyWith(clearRole: true),
              ),
              for (final r in roles)
                chip(
                  id: 'role-${r.name}',
                  label: bgmMusicRoleLabel(context, r),
                  count: facets.roles[r] ?? 0,
                  selected: f.role == r,
                  onTap: () => state.filter = f.copyWith(role: r),
                ),
            ]),
          if (sources.isNotEmpty)
            section(tr.filterSource, [
              chip(
                id: 'source-all',
                label: tr.all,
                selected: f.source == null,
                onTap: () => state.filter = f.copyWith(clearSource: true),
              ),
              for (final s in sources)
                chip(
                  id: 'source-${s.name}',
                  label: bgmMusicFamilyLabel(context, s),
                  count: facets.sources[s] ?? 0,
                  selected: f.source == s,
                  onTap: () => state.filter = f.copyWith(source: s),
                ),
            ]),
          // Only when the boards have thread types (or a type is filtered by, to take it back).
          if (index.wall.types.isNotEmpty || f.type != 0)
            section(tr.filterType, [
              chip(
                id: 'type-all',
                label: tr.all,
                count: facets.typeAll,
                selected: f.type == 0,
                onTap: () => state.filter = f.copyWith(type: 0),
              ),
              for (final id in [...types, if (f.type != 0 && !types.contains(f.type)) f.type])
                chip(
                  id: 'type-$id',
                  label: bgmMusicWallTypeLabel(context, index, id),
                  count: facets.types[id] ?? 0,
                  selected: f.type == id,
                  onTap: () => state.filter = f.copyWith(type: id),
                ),
            ]),
          if (years.isNotEmpty)
            section(tr.filterYear, [
              chip(
                id: 'year-all',
                label: tr.all,
                selected: f.year.isEmpty,
                onTap: () => state.filter = f.copyWith(year: ''),
              ),
              for (final y in shownYears)
                chip(
                  id: 'year-$y',
                  label: y,
                  count: facets.years[y] ?? 0,
                  selected: f.year == y,
                  onTap: () => state.filter = f.copyWith(year: y),
                ),
              // A wall of decades of music: the latest years, and the rest behind one chip.
              if (foldedYears > 0)
                ActionChip(
                  key: const ValueKey('bgmmusic-filter-year-more'),
                  label: Text(_allYears ? tr.lessYears : tr.moreYears(n: foldedYears)),
                  onPressed: () => setState(() => _allYears = !_allYears),
                ),
            ]),
        ],
      );
    },
  );
}
