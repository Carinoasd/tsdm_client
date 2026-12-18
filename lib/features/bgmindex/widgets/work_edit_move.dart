import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_item_tile.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_preview.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_scope.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/themes/app_themes.dart';

/// Choosing where every thread of work [item] moves (the web page's dialog in its move mode, `D.open({move})`): a
/// search of Bangumi, started with the work's own name, and the series of a work; the work itself is listed but
/// cannot be chosen. Closes with the works chosen, in order (null when left); nothing is written here.
class WorkEditMovePage extends StatefulWidget {
  /// Constructor.
  const WorkEditMovePage({required this.repository, required this.item, super.key});

  /// The plugin.
  final BgmIndexRepository repository;

  /// The work moved.
  final BgmIndexItem item;

  @override
  State<WorkEditMovePage> createState() => _WorkEditMovePageState();
}

class _WorkEditMovePageState extends State<WorkEditMovePage> {
  // The assignment's lists without a thread: the search, the related works and the choice are the same.
  late final AssignScope _scope = AssignScope(repository: widget.repository, tid: 0)..source = AssignSource.search;
  late final TextEditingController _query = TextEditingController(
    // The stored name, not the one in the member's script: Bangumi is searched as it names the work.
    text: widget.item.cn.isNotEmpty ? widget.item.cn : widget.item.name,
  );

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _query.dispose();
    _scope.dispose();
    super.dispose();
  }

  void _search() => unawaited(_scope.search(_query.text));

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final tr = t.bgmIndex.workEdit;
    final atr = t.bgmIndex.assign;
    return ListenableBuilder(
      listenable: _scope,
      builder: (context, _) {
        final scope = _scope;
        final targets = [
          for (final c in scope.chosen)
            if (c.sid != widget.item.sid) c,
        ];
        return Scaffold(
          appBar: AppBar(title: Text(tr.moveTitle)),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: ListView(
                key: const ValueKey('bgm-move-list'),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: AssignCover(url: widget.item.image, width: 40, height: 56),
                    title: Text(bgmIndexItemTitle(context, widget.item)),
                    subtitle: Text(tr.moveHint),
                  ),
                  Text(tr.moveChoose, style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final c in targets)
                        InputChip(
                          key: ValueKey('bgm-move-chosen-${c.sid}'),
                          label: Text(bgmIndexItemTitle(context, c)),
                          deleteButtonTooltipMessage: atr.remove(name: bgmIndexItemTitle(context, c)),
                          onDeleted: () => scope.toggle(c),
                        ),
                    ],
                  ),
                  if (targets.isNotEmpty)
                    AssignSeasonRow(seasons: scope.series[targets.first.sid] ?? const [], isChosen: scope.isChosen),
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('bgm-move-query'),
                            controller: _query,
                            textInputAction: TextInputAction.search,
                            decoration: InputDecoration(
                              hintText: atr.searchHint,
                              isDense: true,
                              border: const OutlineInputBorder(),
                            ),
                            onSubmitted: (_) => _search(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Semantics(
                          label: atr.limit,
                          child: DropdownButton<int>(
                            style: AppTheme.dropdownStyle(context),
                            value: scope.limit,
                            underline: const SizedBox.shrink(),
                            items: [
                              for (final n in BgmIndexRepository.searchLimits)
                                DropdownMenuItem(
                                  value: n,
                                  child: Text(atr.limitValue(n: n)),
                                ),
                            ],
                            onChanged: (n) {
                              if (n == null || n == scope.limit) return;
                              scope.limit = n;
                              _search();
                            },
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('bgm-move-search'),
                          tooltip: atr.search,
                          icon: const Icon(Icons.search),
                          onPressed: _search,
                        ),
                      ],
                    ),
                  ),
                  if (scope.source == AssignSource.related && scope.relatedOf != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(atr.relatedOf(name: bgmIndexItemTitle(context, scope.relatedOf!))),
                    ),
                  if (scope.itemsLimited)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(t.bgmIndex.errors.limited, key: const ValueKey('bgm-move-limited')),
                    ),
                  if (scope.itemsLoading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (scope.itemsError case final error?)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        error is BgmIndexException ? bgmIndexFailureText(t, error) : t.bgmIndex.errors.failed,
                        key: const ValueKey('bgm-move-error'),
                      ),
                    )
                  else if (scope.items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(scope.searched.isEmpty ? atr.searchEmpty : atr.noResults),
                    )
                  else
                    for (final item in scope.items)
                      AssignItemTile(
                        item: item,
                        chosen: scope.isChosen(item.sid),
                        onToggle: () => scope.toggle(item),
                        onRelated: () => unawaited(scope.related(item)),
                        // The plugin drops the work itself from the targets: it would unlink every thread.
                        blockedNote: item.sid == widget.item.sid ? tr.moveSelf : null,
                      ),
                ],
              ),
            ),
          ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Align(
                // One line high: the bar takes what it is given otherwise, and the list gets nothing.
                heightFactor: 1,
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton.icon(
                  key: const ValueKey('bgm-move-next'),
                  onPressed: targets.isEmpty ? null : () => Navigator.of(context).pop(targets),
                  icon: const Icon(Icons.arrow_forward),
                  label: Text(tr.moveNext(n: targets.length)),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
