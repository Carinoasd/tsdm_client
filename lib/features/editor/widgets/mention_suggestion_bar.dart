import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/features/editor/utils/mention_suggester.dart';
import 'package:tsdm_client/features/editor/utils/mention_suggestions.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/heroes.dart';

/// Who the editors below can suggest for a typed `@`: the authors of the thread being read.
///
/// The thread page puts it above its scaffold, so the reply bar (a bottom sheet of that scaffold) and the editor it
/// grows into see it; the post editor opened from a floor gets the list through its route. Editors without it (chat,
/// a new thread) suggest nobody.
class MentionSuggestionsScope extends InheritedWidget {
  /// Constructor.
  const MentionSuggestionsScope({required this.suggestions, required super.child, super.key});

  /// The authors, in order of appearance, without the account in use.
  final List<MentionSuggestion> suggestions;

  /// The suggestions of the nearest scope, null without one.
  static List<MentionSuggestion>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MentionSuggestionsScope>()?.suggestions;

  @override
  bool updateShouldNotify(MentionSuggestionsScope oldWidget) => !listEquals(suggestions, oldWidget.suggestions);
}

/// The suggestions of a [MentionSuggester] as a list to tap, over the editor like the candidate row of a keyboard.
///
/// Nothing while the bar is closed. Lays out at most [maxRows] rows, scrolling the rest; the caller sizes it. The row
/// the keyboard would pick ([MentionSuggester.highlighted]) is marked, kept in view and told as selected.
class MentionSuggestionBar extends StatefulWidget {
  /// Constructor.
  const MentionSuggestionBar({required this.suggester, this.maxRows = 4, super.key});

  /// What to show and where a pick goes.
  final MentionSuggester suggester;

  /// Rows shown at most before the list scrolls.
  final int maxRows;

  /// Height of one row.
  static const rowHeight = 44.0;

  /// Radius of the avatar in a row.
  static const _avatarRadius = 14.0;

  @override
  State<MentionSuggestionBar> createState() => _MentionSuggestionBarState();
}

class _MentionSuggestionBarState extends State<MentionSuggestionBar> {
  final _scrollController = ScrollController();

  MentionSuggester get suggester => widget.suggester;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// Scroll the highlighted row into view after the frame; the rows have a fixed height, so its place is known
  /// without it being built.
  void _keepHighlightedInView() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      final position = _scrollController.position;
      const rowHeight = MentionSuggestionBar.rowHeight;
      // The list's top padding (edgeInsetsT4B4) comes before the first row.
      final top = suggester.highlighted * rowHeight + 4;
      final bottom = top + rowHeight;
      final viewTop = position.pixels;
      final viewBottom = viewTop + position.viewportDimension;
      double? target;
      if (top < viewTop) {
        target = top - 4;
      } else if (bottom > viewBottom) {
        target = bottom + 4 - position.viewportDimension;
      }
      if (target != null) {
        _scrollController.jumpTo(target.clamp(position.minScrollExtent, position.maxScrollExtent));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: suggester,
      builder: (context, _) {
        final visible = suggester.visible;
        if (visible.isEmpty) {
          return const SizedBox.shrink();
        }
        _keepHighlightedInView();
        // Taps on the bar are not taps outside the editor: the focus (and the keyboard) stay.
        return TextFieldTapRegion(
          child: Material(
            color: colorScheme.surfaceContainerHigh,
            elevation: 3,
            shadowColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(appInnerRadius),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MentionSuggestionBar.rowHeight * widget.maxRows + 8),
              child: ListView.builder(
                controller: _scrollController,
                shrinkWrap: true,
                padding: edgeInsetsT4B4,
                itemCount: visible.length,
                itemExtent: MentionSuggestionBar.rowHeight,
                itemBuilder: (context, index) =>
                    _row(context, visible[index], highlighted: index == suggester.highlighted),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _row(BuildContext context, MentionSuggestion suggestion, {required bool highlighted}) {
    final avatarUrl = suggestion.avatarUrl;
    return Semantics(
      selected: highlighted,
      // Ink, not a box over the row: the splash of a tap stays visible on the highlighted row.
      child: Ink(
        color: highlighted ? Theme.of(context).colorScheme.secondaryContainer : null,
        child: InkWell(
          key: ValueKey('mention-suggestion-${suggestion.username}'),
          onTap: () => suggester.pick(suggestion),
          child: Padding(
            padding: edgeInsetsL12R12,
            child: Row(
              children: [
                if (avatarUrl != null)
                  HeroUserAvatar(
                    username: suggestion.username,
                    avatarUrl: avatarUrl,
                    minRadius: MentionSuggestionBar._avatarRadius,
                    maxRadius: MentionSuggestionBar._avatarRadius,
                    disableHero: true,
                  )
                else
                  const CircleAvatar(
                    radius: MentionSuggestionBar._avatarRadius,
                    child: Icon(Icons.person_outline, size: 16),
                  ),
                sizedBoxW12H12,
                Expanded(
                  child: Text(
                    suggestion.username,
                    style: Theme.of(context).textTheme.bodyMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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
