import 'package:flutter/widgets.dart';

/// Marks the search field of a page that lists what the field filters (the poster wall, the lists kept on the device,
/// the notices): the member types, then reads the results and opens one while the field still has the focus.
///
/// Left focused under a page, a sheet or a menu opened over it, the field takes the focus back when the member
/// returns, and the on-screen keyboard comes up over the list they came back to read. [SearchFocusObserver] takes the
/// focus off the marked field the moment something opens over its page.
class PageSearchField extends StatefulWidget {
  /// Constructor.
  const PageSearchField({required this.child, super.key});

  /// The field.
  final Widget child;

  @override
  State<PageSearchField> createState() => _PageSearchFieldState();
}

/// The mark in the focus tree: [SearchFocusObserver] finds it among the ancestors of the focused node. Not looked up
/// through the widget tree: a navigator built anew (another app root, a route restored) tells its observers while the
/// field that had the focus may already be deactivated, and an ancestor lookup from it is unsafe then.
final class _PageSearchFocusNode extends FocusNode {
  _PageSearchFocusNode() : super(debugLabel: 'page search field', canRequestFocus: false, skipTraversal: true);
}

class _PageSearchFieldState extends State<PageSearchField> {
  final _mark = _PageSearchFocusNode();

  @override
  void dispose() {
    _mark.dispose();
    super.dispose();
  }

  @override
  // No semantics of its own: the field's node stays what a screen reader knows as a text field, with its hint.
  Widget build(BuildContext context) => Focus(focusNode: _mark, includeSemantics: false, child: widget.child);
}

/// Takes the focus off a [PageSearchField] when a route is pushed on the navigator observed.
///
/// Done here and not by the pages: a row of a list opens its page from deep inside its own widgets, and the field has
/// to let go while it still holds the focus. Once the new route holds it, [FocusNode.unfocus] on the field does
/// nothing, and the scope of the page below still hands the focus back to the field on the way back.
///
/// Anything else that has the focus (a row reached with the keyboard) keeps it and is found again on the way back.
///
/// One instance on the app's root router is enough: go_router hands its root observers to the navigators of its shell
/// branches too (while a shell route's `notifyRootObserver` is true, the default), so observers added per branch
/// would see each push twice. A navigator outside go_router needs one of its own.
class SearchFocusObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    final focused = FocusManager.instance.primaryFocus;
    if (focused != null && focused.ancestors.any((node) => node is _PageSearchFocusNode)) {
      focused.unfocus();
    }
  }
}
