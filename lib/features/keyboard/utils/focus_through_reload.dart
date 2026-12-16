import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';

/// Called ahead of a change that may take the focused control away (a reload, another page of a list): the control's
/// scope, the page, forgets the controls focused before it.
///
/// A control that goes away hands the focus to the last control focused before it that is still there, often the app
/// bar's "Open in browser", where the next Enter opens the browser. Unfocusing the control clears its scope's history
/// ([UnfocusDisposition.scope]); focused again at once, the control keeps the focus while it stays, and where it goes,
/// the focus falls to the page, which keeps the keyboard shortcuts. A text input is left alone, with what was typed in
/// it: it is not part of what changes. So is a scope that holds the focus itself (the page): unfocused, it would hand
/// the focus up to the route, out of reach of the page's shortcuts.
void forgetEarlierFocus() {
  final focused = FocusManager.instance.primaryFocus;
  final context = focused?.context;
  if (focused == null || focused is FocusScopeNode || context == null || isInTextInput(context)) {
    return;
  }
  focused
    ..unfocus()
    ..requestFocus();
}

/// Runs [load], another page of a list, asked for with the pager's button [pressed]; [other] is the pager's other
/// button.
///
/// Pressed from the keyboard (the button holds the focus), the focus stays with the pager: on the button while it
/// stays, and where it goes (a spinner while the next page loads, the list built anew), on the same button of the page
/// that arrives, or on [other] at an end of the pages, where [pressed] is turned off. It never falls to a control
/// focused before ([forgetEarlierFocus]), so the next Enter turns the page again. Where the page that arrives does not
/// build its pager (a list too long for it to be built), the focus stays on the page. Pressed with the mouse or by
/// touch, the focus is left where it is.
Future<void> turnPageFromPager({
  required FocusNode pressed,
  required FocusNode other,
  required Future<void> Function() load,
}) async {
  final page = pressed.hasPrimaryFocus ? pressed.enclosingScope : null;
  forgetEarlierFocus();
  await load();
  if (page == null) {
    return;
  }
  // After the frame that shows the page that arrived (its pager is built then or not at all) and the focus changes it
  // asked for: a button turned off or gone hands its focus over in a microtask scheduled during that build, which runs
  // before this one.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    scheduleMicrotask(() {
      // Only where the focus fell to the page with the button: moved elsewhere meanwhile, it is left there.
      if (!page.hasPrimaryFocus) {
        return;
      }
      for (final button in [pressed, other]) {
        // Built (in the focus tree) and on (a button turned off cannot take the focus).
        if (button.parent != null && button.canRequestFocus) {
          button.requestFocus();
          return;
        }
      }
    });
  });
}
