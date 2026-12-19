import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_item_tile.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_preview.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_scope.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_shared.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/themes/app_themes.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// Whether the keyboard is on the screen (a phone or a tablet): a search sent then lets it go, so that the results
/// and the save bar show. With a real keyboard the search box keeps the focus, as the web page's does: the next
/// Enter searches again.
bool get musicAssignTouchKeyboard =>
    defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// Take the focus from the control that has it (the search box, so that it does not bring the keyboard back when the
/// member returns from a page or a dialog). When no control has it the page itself does, to answer Enter and Escape:
/// that is left alone, since letting it go would hand the keys to the route.
void musicAssignReleaseFocus() {
  final focus = FocusManager.instance.primaryFocus;
  if (focus != null && focus is! FocusScopeNode) focus.unfocus();
}

/// A heading of a part of the assignment.
Widget musicAssignLabel(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.only(top: 16, bottom: 6),
  child: Semantics(
    header: true,
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  ),
);

/// The words of why a release cannot be picked.
String musicAssignRefusalText(Translations t, MusicPickRefusal refusal) => switch (refusal) {
  MusicPickRefusal.notImportable => t.bgmMusic.assign.notImportable,
  MusicPickRefusal.tooManyUrls => t.bgmMusic.assign.tooManyUrls(n: BgmMusicModRepository.maxUrls),
  MusicPickRefusal.leftOut => t.bgmMusic.assign.leftOut,
};

/// The releases picked (`mod.js` `pillsDraw` and `wallDraw`): a pill each, which takes it back, and the cards the
/// music wall will show for them. [threads] is how many threads each gains; [noneText] shows with nothing picked.
class MusicAssignPickedSection extends StatelessWidget {
  /// Constructor.
  const MusicAssignPickedSection({
    required this.scope,
    required this.threads,
    required this.dataSaver,
    required this.noneText,
    super.key,
  });

  /// The picks.
  final MusicAssignScope scope;

  /// The threads each release gains.
  final int threads;

  /// When the covers are held back.
  final DataSaverMode dataSaver;

  /// What shows with nothing picked.
  final String noneText;

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.assign;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        musicAssignLabel(context, tr.picked(n: scope.picked.length)),
        if (scope.picked.isEmpty)
          Text(noneText, key: const ValueKey('bgmmusic-assign-none-picked'))
        else ...[
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final item in scope.picked)
                InputChip(
                  key: ValueKey('bgmmusic-assign-picked-${item.key}'),
                  label: Text(musicAssignPillText(context, item)),
                  deleteButtonTooltipMessage: tr.remove(name: musicAssignItemTitle(context, item)),
                  onDeleted: () => scope.toggle(item),
                ),
            ],
          ),
          const SizedBox(height: 8),
          MusicAssignPickedPreview(picked: scope.picked, threads: threads, dataSaver: dataSaver),
        ],
      ],
    );
  }
}

/// What is offered for picking (`mod.js` `D.tools`, `D.hint`, `D.grid`): the tabs ([tabs], in order), under 搜索 the
/// source, the keyword ([query]), the limit and the hint of the source, then the list of the tab shown, or
/// [manual] under 手动录入.
///
/// A pick that cannot be saved is refused with words ([onRefused]; the plugin would drop it silently at the save).
class MusicAssignOffered extends StatelessWidget {
  /// Constructor.
  const MusicAssignOffered({
    required this.scope,
    required this.query,
    required this.tabs,
    required this.dataSaver,
    this.manual,
    this.openLink,
    this.onRefused,
    super.key,
  });

  /// The lists and the picks.
  final MusicAssignScope scope;

  /// The search box.
  final TextEditingController query;

  /// The tabs offered, in order.
  final List<MusicAssignTab> tabs;

  /// When the covers are held back.
  final DataSaverMode dataSaver;

  /// The hand-typed form, shown under [MusicAssignTab.manual].
  final Widget? manual;

  /// Opens the page of a release; the app's link handling when null (tests record it).
  final void Function(String url)? openLink;

  /// A pick was refused; a message on the app's messenger when null.
  final void Function(MusicPickRefusal refusal)? onRefused;

  void _search() {
    // On a phone the keyboard would stay over the results and, with them, push the save bar up for nothing.
    if (musicAssignTouchKeyboard) musicAssignReleaseFocus();
    unawaited(scope.search(query.text));
  }

  void _toggle(BuildContext context, BgmMusicItem item) {
    final refusal = scope.toggle(item);
    if (refusal == null) return;
    if (onRefused case final tell?) {
      tell(refusal);
    } else {
      bgmMusicTell(musicAssignRefusalText(context.t, refusal));
    }
  }

  void _open(BuildContext context, String url) {
    if (openLink case final open?) {
      open(url);
      return;
    }
    musicAssignReleaseFocus();
    unawaited(context.dispatchAsUrl(url, external: true));
  }

  void _select(MusicAssignTab tab) {
    switch (tab) {
      case MusicAssignTab.candidates:
        scope.showCandidates();
      case MusicAssignTab.search:
        unawaited(scope.search(query.text));
      case MusicAssignTab.related:
        unawaited(scope.showRelated());
      case MusicAssignTab.manual:
        scope.showManual();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.assign;
    String label(MusicAssignTab tab) => switch (tab) {
      MusicAssignTab.candidates => tr.tabs.candidates,
      MusicAssignTab.search => tr.tabs.search,
      MusicAssignTab.related => tr.tabs.related,
      MusicAssignTab.manual => tr.tabs.manual,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Chips that wrap: four tabs do not fit one row of a small phone in every language.
        Wrap(
          key: const ValueKey('bgmmusic-assign-tabs'),
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final tab in tabs)
              ChoiceChip(
                key: ValueKey('bgmmusic-assign-tab-${tab.name}'),
                label: Text(label(tab)),
                selected: scope.tab == tab,
                onSelected: (_) => _select(tab),
              ),
          ],
        ),
        if (scope.tab == MusicAssignTab.search) ..._searchRow(context),
        // Kept while another tab shows: what was typed in the form is not lost to a look at the search.
        if (manual case final form?)
          Visibility(
            visible: scope.tab == MusicAssignTab.manual,
            maintainState: true,
            child: Padding(padding: const EdgeInsets.only(top: 16), child: form),
          ),
        if (scope.tab != MusicAssignTab.manual) ..._offered(context),
      ],
    );
  }

  List<Widget> _searchRow(BuildContext context) {
    final tr = context.t.bgmMusic.assign;
    final theme = Theme.of(context);
    final groups = scope.conf?.sources ?? const <BgmMusicSourceGroup>[];
    final known = groups.any((g) => g.sources.any((s) => s.key == scope.source));
    // The labels of the groups and the sources are the plugin's own Simplified Chinese words.
    final source = !known
        ? null
        : Semantics(
            label: tr.source,
            child: DropdownButton<String>(
              style: AppTheme.dropdownStyle(context),
              key: const ValueKey('bgmmusic-assign-source'),
              value: scope.source,
              isExpanded: true,
              underline: const SizedBox.shrink(),
              // Without the group headings in the closed button.
              selectedItemBuilder: (context) => [
                for (final group in groups) ...[
                  const SizedBox.shrink(),
                  for (final s in group.sources)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(context.displayText(s.label), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                ],
              ],
              items: [
                for (final group in groups) ...[
                  DropdownMenuItem(
                    key: ValueKey('bgmmusic-assign-source-group-${group.label}'),
                    // A heading: it cannot be chosen. Its value only has to differ from every source's.
                    value: '\u0000${group.label}',
                    enabled: false,
                    child: Text(
                      context.displayText(group.label),
                      style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ),
                  for (final s in group.sources)
                    DropdownMenuItem(
                      key: ValueKey('bgmmusic-assign-source-${s.key}'),
                      value: s.key,
                      child: Padding(
                        padding: const EdgeInsetsDirectional.only(start: 12),
                        child: Text(context.displayText(s.label), maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                ],
              ],
              onChanged: (key) {
                if (key == null || key == scope.source) return;
                unawaited(scope.setSource(key, query.text));
              },
            ),
          );
    final limit = Semantics(
      label: tr.limit,
      child: DropdownButton<int>(
        style: AppTheme.dropdownStyle(context),
        key: const ValueKey('bgmmusic-assign-limit'),
        value: scope.limit,
        underline: const SizedBox.shrink(),
        items: [
          for (final n in BgmMusicModRepository.searchLimits)
            DropdownMenuItem(
              key: ValueKey('bgmmusic-assign-limit-$n'),
              value: n,
              child: Text(tr.limitValue(n: n)),
            ),
        ],
        onChanged: (n) {
          if (n == null || n == scope.limit) return;
          scope.limit = n;
          unawaited(scope.search(query.text));
        },
      ),
    );
    final keyword = TextField(
      key: const ValueKey('bgmmusic-assign-query'),
      controller: query,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(hintText: tr.searchHint, isDense: true, border: const OutlineInputBorder()),
      onSubmitted: (_) => _search(),
      // The box keeps the focus after a search with a real keyboard, as the web page's does: the next Enter
      // searches again rather than falling to the page, where it would save. (On a phone [_search] lets it go.)
      onEditingComplete: () {},
    );
    final button = IconButton.filledTonal(
      key: const ValueKey('bgmmusic-assign-search'),
      tooltip: tr.search,
      icon: const Icon(Icons.search),
      onPressed: _search,
    );
    final hint = scope.hint;
    return [
      const SizedBox(height: 8),
      LayoutBuilder(
        builder: (context, constraints) {
          // One row in a window, as the web page; on a phone the source and the limit above the keyword, which
          // keeps the whole width for what is typed.
          if (constraints.maxWidth >= 600) {
            return Row(
              children: [
                if (source != null) ...[SizedBox(width: 180, child: source), const SizedBox(width: 8)],
                Expanded(child: keyword),
                const SizedBox(width: 8),
                limit,
                const SizedBox(width: 4),
                button,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (source != null) Expanded(child: source) else const Spacer(),
                  const SizedBox(width: 8),
                  limit,
                ],
              ),
              Row(
                children: [
                  Expanded(child: keyword),
                  const SizedBox(width: 4),
                  button,
                ],
              ),
            ],
          );
        },
      ),
      if (hint.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            context.displayText(hint),
            key: const ValueKey('bgmmusic-assign-hint'),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
    ];
  }

  List<Widget> _offered(BuildContext context) {
    final t = context.t;
    final tr = t.bgmMusic.assign;
    final theme = Theme.of(context);
    Widget line(String text, String key) => Padding(
      key: ValueKey(key),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    );
    final head = <Widget>[
      if (scope.tab == MusicAssignTab.related)
        if (scope.relatedOf case final of?)
          line(tr.relatedOf(name: musicAssignItemTitle(context, of)), 'bgmmusic-assign-related-of')
        else
          line(tr.pickFirst, 'bgmmusic-assign-pick-first'),
      if (scope.itemsLimited) ...[
        const SizedBox(height: 8),
        musicAssignNote(context, t.bgmMusic.errors.limited, key: 'bgmmusic-assign-items-limited'),
      ],
    ];
    if (scope.itemsLoading) {
      return [
        ...head,
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (scope.itemsError case final error?) {
      final tooFast = error is BgmMusicException && error.kind == BgmMusicFailure.tooFast;
      return [
        ...head,
        if (tooFast)
          line(t.bgmMusic.errors.tooFast, 'bgmmusic-assign-too-fast')
        else
          line(_failed(t, error), 'bgmmusic-assign-error'),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            key: const ValueKey('bgmmusic-assign-retry'),
            onPressed: () => unawaited(scope.retry(query.text)),
            child: Text(t.general.retry),
          ),
        ),
      ];
    }
    if (scope.items.isEmpty) {
      final empty = switch (scope.tab) {
        MusicAssignTab.search when scope.searched.isEmpty => tr.searchEmpty,
        MusicAssignTab.related when scope.relatedOf == null => null,
        // The web page shows the limited note alone then.
        _ when scope.itemsLimited => null,
        _ => tr.noResults,
      };
      return [...head, if (empty != null) line(empty, 'bgmmusic-assign-empty')];
    }
    return [
      ...head,
      const SizedBox(height: 8),
      for (final item in scope.items)
        MusicAssignItemTile(
          item: item,
          picked: scope.isPicked(item),
          dataSaver: dataSaver,
          onToggle: () => _toggle(context, item),
          // Only a release with an id can be asked for the music of its works.
          onRelated: item.hasId ? () => unawaited(scope.related(item)) : null,
          onOpen: item.openLink.isEmpty ? null : () => _open(context, item.openLink),
          blockedNote: switch (scope.refusalOf(item)) {
            // Known before a tap; the limit of addresses is told when one more is picked.
            MusicPickRefusal.notImportable => tr.notImportable,
            MusicPickRefusal.leftOut => tr.leftOut,
            MusicPickRefusal.tooManyUrls || null => null,
          },
        ),
    ];
  }

  /// The words of a list that failed: a search simply failed (the web page's 搜索失败) unless the plugin told why.
  String _failed(Translations t, Object error) {
    final told =
        error is BgmMusicException &&
        const {
          BgmMusicFailure.notEditor,
          BgmMusicFailure.noPermission,
          BgmMusicFailure.notUpgraded,
        }.contains(error.kind);
    if (told) return bgmMusicFailureText(t, error);
    return scope.tab == MusicAssignTab.search ? t.bgmMusic.assign.searchFailed : t.bgmMusic.errors.failed;
  }
}
