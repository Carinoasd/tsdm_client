import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_labels.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/show_bottom_sheet.dart';

/// How many genres show before "more" (app.js shows 12).
const int wallGenresShown = 12;

/// How many years show before "more": the latest ones. The plugin's page lists the years in a drop-down of one line;
/// as chips, the forty-odd years of a big board fill a whole screen and push the sources, audiences and genres out
/// of sight under it.
const int wallYearsShown = 12;

/// The kinds in the order of the plugin's format chips.
const List<BgmIndexKind> wallKindOrder = [
  BgmIndexKind.tv,
  BgmIndexKind.movie,
  BgmIndexKind.ova,
  BgmIndexKind.web,
  BgmIndexKind.other,
];

/// Show the filters of [controller]'s wall in a bottom sheet (app.js's filter bar): the thread types, kinds, years,
/// sources, audiences and genres as chips with the number of works each would show, and the R18 switch. Every change
/// applies at once; the grid under the sheet follows.
Future<void> showWallFilterSheet(BuildContext context, BgmIndexWallController controller, WallLabels labels) =>
    showCustomBottomSheet<void>(
      context: context,
      title: context.t.bgmIndex.wall.filters,
      builder: (_) => WallFilterSheet(controller: controller, labels: labels),
    );

/// The content of [showWallFilterSheet].
class WallFilterSheet extends StatefulWidget {
  /// Constructor.
  const WallFilterSheet({required this.controller, required this.labels, super.key});

  /// The wall.
  final BgmIndexWallController controller;

  /// The texts.
  final WallLabels labels;

  @override
  State<WallFilterSheet> createState() => _WallFilterSheetState();
}

class _WallFilterSheetState extends State<WallFilterSheet> {
  bool _allGenres = false;
  bool _allYears = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final l = widget.labels;
      final index = c.index;
      final facets = c.facets(l.key, titleOf: l.titleOf, nameKey: l.nameKey);
      if (index == null || facets == null) {
        return const SizedBox.shrink();
      }
      final tr = context.t.bgmIndex.wall;
      final f = c.filter;
      final cards = c.cards(l.key, titleOf: l.titleOf, nameKey: l.nameKey);
      final works = cards.where((e) => !e.unsorted).length;

      Widget chip({
        required String id,
        required String label,
        required bool selected,
        required VoidCallback onTap,
        int? count,
        bool multi = false,
      }) {
        final text = Text(
          count == null ? label : '$label  $count',
          semanticsLabel: count == null ? label : tr.option(label: label, n: count),
        );
        return multi
            ? FilterChip(
                key: ValueKey('bgmindex-filter-$id'),
                label: text,
                selected: selected,
                onSelected: (_) => onTap(),
              )
            : ChoiceChip(
                key: ValueKey('bgmindex-filter-$id'),
                label: text,
                selected: selected,
                onSelected: (_) => onTap(),
              );
      }

      Widget section(String title, List<Widget> chips, {String? hint}) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleSmall)),
            if (hint != null)
              Text(
                hint,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: chips),
          ],
        ),
      );

      // An option chosen keeps its chip even when nothing matches it any more, so that it can be changed back.
      List<K> keep<K>(Iterable<K> keys, K chosen, bool Function(K) isChosen) => [
        ...keys,
        if (keys.every((k) => !isChosen(k)) && isChosen(chosen)) chosen,
      ];

      // By ascending id, as the web page lists them (JavaScript walks integer keys in that order) and as the work
      // page does; the answer carries them forum by forum in each forum's own order.
      final types = index.wall.types.entries.sorted((a, b) => a.key.compareTo(b.key));
      final years = keep(facets.years.keys, f.year, (k) => k.isNotEmpty && k == f.year)..sort((a, b) => b.compareTo(a));
      // The latest years, and the year chosen wherever it is, so that it can be seen and taken off.
      final shownYears = [
        for (final (i, y) in years.indexed)
          if (_allYears || i < wallYearsShown || y == f.year) y,
      ];
      List<String> byCount(Map<String, int> counts, String chosen) =>
          keep(counts.keys, chosen, (k) => k.isNotEmpty && k == chosen)
            ..sort((a, b) => (counts[b] ?? 0).compareTo(counts[a] ?? 0));
      final genres =
          [
            ...facets.genres.keys,
            for (final g in f.genres)
              if (!facets.genres.containsKey(g)) g,
          ]..sort((a, b) {
            final n = (facets.genres[b] ?? 0).compareTo(facets.genres[a] ?? 0);
            return n != 0 ? n : a.compareTo(b);
          });
      final shownGenres = [
        for (final (i, g) in genres.indexed)
          if (_allGenres || i < wallGenresShown || f.genres.contains(g)) g,
      ];

      return ListView(
        padding: EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(tr.count(n: works), style: Theme.of(context).textTheme.bodyMedium),
                ),
                TextButton(
                  key: const ValueKey('bgmindex-filter-clear'),
                  // Kept enabled while nothing filters: a focused button must not turn off under the focus.
                  onPressed: () {
                    if (!f.isEmpty) c.filter = BgmIndexFilter(query: f.query);
                  },
                  child: Text(tr.clearAll),
                ),
              ],
            ),
          ),
          SwitchListTile(
            key: const ValueKey('bgmindex-filter-r18'),
            title: Text(tr.r18),
            value: c.showNsfw,
            onChanged: (v) => c.showNsfw = v,
          ),
          if (types.isNotEmpty)
            section(tr.filterType, [
              chip(
                id: 'type-all',
                label: tr.all,
                count: facets.typeAll,
                selected: f.type == 0,
                onTap: () => c.filter = f.copyWith(type: 0),
              ),
              for (final MapEntry(key: id, value: name) in types)
                if ((facets.types[id] ?? 0) > 0 || f.type == id)
                  chip(
                    id: 'type-$id',
                    label: context.displayText(name),
                    count: facets.types[id] ?? 0,
                    selected: f.type == id,
                    onTap: () => c.filter = f.copyWith(type: id),
                  ),
            ]),
          section(tr.filterKind, [
            chip(
              id: 'kind-all',
              label: tr.all,
              count: facets.kindAll,
              selected: f.kind == null,
              onTap: () => c.filter = f.copyWith(clearKind: true),
            ),
            for (final kind in wallKindOrder)
              if ((facets.kinds[kind] ?? 0) > 0 || f.kind == kind)
                chip(
                  id: 'kind-${kind.name}',
                  label: l.kindLabel(kind),
                  count: facets.kinds[kind] ?? 0,
                  selected: f.kind == kind,
                  onTap: () => c.filter = f.copyWith(kind: kind),
                ),
          ]),
          if (years.isNotEmpty)
            section(tr.filterYear, [
              chip(
                id: 'year-all',
                label: tr.all,
                selected: f.year.isEmpty,
                onTap: () => c.filter = f.copyWith(year: ''),
              ),
              for (final y in shownYears)
                chip(
                  id: 'year-$y',
                  label: y,
                  count: facets.years[y] ?? 0,
                  selected: f.year == y,
                  onTap: () => c.filter = f.copyWith(year: y),
                ),
              if (years.length > wallYearsShown)
                ActionChip(
                  key: const ValueKey('bgmindex-filter-year-more'),
                  label: Text(_allYears ? tr.lessGenres : tr.moreGenres(n: years.length - shownYears.length)),
                  onPressed: () => setState(() => _allYears = !_allYears),
                ),
            ]),
          for (final (id, title, counts, chosen, set) in [
            (
              'source',
              tr.filterSource,
              facets.sources,
              f.source,
              (String v) => c.filter = c.filter.copyWith(source: v),
            ),
            (
              'audience',
              tr.filterAudience,
              facets.audiences,
              f.audience,
              (String v) => c.filter = c.filter.copyWith(audience: v),
            ),
          ])
            if (byCount(counts, chosen) case final keys when keys.isNotEmpty)
              section(title, [
                chip(id: '$id-all', label: tr.all, selected: chosen.isEmpty, onTap: () => set('')),
                for (final k in keys)
                  chip(
                    id: '$id-$k',
                    label: l.tagLabel(k),
                    count: counts[k] ?? 0,
                    selected: chosen == k,
                    onTap: () => set(k),
                  ),
              ]),
          if (genres.isNotEmpty)
            section(tr.filterGenre, hint: tr.genreHint, [
              chip(
                id: 'genre-all',
                label: tr.all,
                selected: f.genres.isEmpty,
                onTap: () => c.filter = f.copyWith(genres: const []),
              ),
              for (final g in shownGenres)
                chip(
                  id: 'genre-$g',
                  label: l.tagLabel(g),
                  count: facets.genres[g] ?? 0,
                  selected: f.genres.contains(g),
                  multi: true,
                  onTap: () => c.filter = f.copyWith(
                    genres: f.genres.contains(g) ? [...f.genres.where((x) => x != g)] : [...f.genres, g],
                  ),
                ),
              if (genres.length > wallGenresShown)
                ActionChip(
                  key: const ValueKey('bgmindex-filter-genre-more'),
                  label: Text(_allGenres ? tr.lessGenres : tr.moreGenres(n: genres.length - wallGenresShown)),
                  onPressed: () => setState(() => _allGenres = !_allGenres),
                ),
            ]),
        ],
      );
    },
  );
}
