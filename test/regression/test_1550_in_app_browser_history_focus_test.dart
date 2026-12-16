/// C5: in the in-app browser, Back or Forward pressed from the keyboard to an end of the history leaves the focus on
/// the history buttons.
///
/// What the member met on a desktop: Tab to Back, Enter until the first page. There Back turned off, and a button
/// turned off cannot keep the focus: Flutter handed it to the control focused before (Close, or the page itself), so
/// the next Enter closed the page or did nothing. Forward at the last page the same.
///
/// Now the history button a history update turns off hands the focus to the other one when that one is on, else to
/// Refresh; Back, Forward and Refresh keep the focus while the progress bar of a load comes and goes under the app
/// bar. Only a button that held the keyboard focus hands it on: a click or a tap focuses none of them, and the focus
/// stays where it was then, as it does where the member moved it before the buttons were rebuilt.
///
/// Close and the menu, focused from the keyboard, keep the focus too while the progress bar comes and goes: its slot
/// under the app bar is kept while no page loads, so the bar of buttons above it is not built anew.
///
/// The web view is a fake of the platform (as in test_1432): its history is the test's, told to the page as the
/// platform tells it.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as wv;
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/in_app_browser/view/in_app_browser_page.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';

/// The pages of the tests, on another site than the forum: none of them is taken to a page of the app.
String _page(int n) => 'https://example.com/$n';

/// The web view of the tests, without a platform.
final class _WebViews extends wv.InAppWebViewPlatform {
  @override
  wv.PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    wv.PlatformInAppWebViewWidgetCreationParams params,
  ) => _WebViewWidget(params);

  @override
  wv.PlatformCookieManager createPlatformCookieManager(wv.PlatformCookieManagerCreationParams params) =>
      _CookieStore(params);
}

/// Takes the forum cookies the page removes before its first load; the account is signed out, so none is put back.
final class _CookieStore extends wv.PlatformCookieManager {
  _CookieStore(super.params) : super.implementation();

  @override
  Future<bool> deleteCookies({
    required wv.WebUri url,
    String path = '/',
    String? domain,
    wv.PlatformInAppWebViewController? iosBelow11WebViewController,
    wv.PlatformInAppWebViewController? webViewController,
  }) async => true;
}

/// Made anew at every build of the page, as the platforms' own; the view it builds is created once ([_PlatformView]).
final class _WebViewWidget extends wv.PlatformInAppWebViewWidget {
  _WebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => _PlatformView(params);

  @override
  T controllerFromPlatform<T>(wv.PlatformInAppWebViewController controller) => controller as T;

  @override
  void dispose() {}
}

class _PlatformView extends StatefulWidget {
  const _PlatformView(this.params);

  final wv.PlatformInAppWebViewWidgetCreationParams params;

  @override
  State<_PlatformView> createState() => _PlatformViewState();
}

/// The view of a web view: created once, told to the page once (`onWebViewCreated`), as a platform view is. What its
/// history does is told through the callbacks of the page's last build.
class _PlatformViewState extends State<_PlatformView> {
  late final history = _History(
    wv.PlatformInAppWebViewControllerCreationParams(id: 0, webviewParams: widget.params),
    view: this,
  );

  /// The controller as the page gets it.
  Object? get _handle => widget.params.controllerFromPlatform?.call(history) ?? history;

  /// A page started loading: the progress bar shows under the app bar.
  void loadStarted() => widget.params.onProgressChanged?.call(_handle, 10);

  /// The history moved to [url].
  void historyChanged(wv.WebUri url) => widget.params.onUpdateVisitedHistory?.call(_handle, url, false);

  /// The page [url] loaded: the progress bar goes.
  void loadStopped(wv.WebUri url) {
    widget.params.onProgressChanged?.call(_handle, 100);
    widget.params.onLoadStop?.call(_handle, url);
  }

  @override
  void initState() {
    super.initState();
    _History.shown = history;
    widget.params.onWebViewCreated?.call(_handle);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

/// The history of the web view: its pages and the one shown ([at]). A move the page asks for (the first load, Back,
/// Forward) starts a load, told once the call returned as the platform tells it; the test lets it go on ([commit],
/// [finish]).
final class _History extends wv.PlatformInAppWebViewController {
  _History(super.params, {required this.view}) : super.implementation();

  /// The web view on screen.
  static _History? shown;

  final _PlatformViewState view;
  final pages = <wv.WebUri>[];
  int at = -1;
  int reloads = 0;

  /// The page a load started for, until the history moves to it.
  int? _loading;

  void _start(int index) {
    _loading = index;
    scheduleMicrotask(view.loadStarted);
  }

  /// The history moves to the page loading.
  void commit() {
    at = _loading!;
    _loading = null;
    view.historyChanged(pages[at]);
  }

  /// The page loaded.
  void finish() => view.loadStopped(pages[at]);

  /// The history is the pages [numbers], the one at [index] shown, told as once that one loaded.
  void show(List<int> numbers, {required int index}) {
    pages
      ..clear()
      ..addAll(numbers.map((n) => wv.WebUri(_page(n))));
    at = index;
    view
      ..historyChanged(pages[at])
      ..loadStopped(pages[at]);
  }

  @override
  Future<void> loadUrl({
    required wv.URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    wv.WebUri? allowingReadAccessTo,
  }) async {
    pages
      ..removeRange(at + 1, pages.length)
      ..add(urlRequest.url!);
    _start(pages.length - 1);
  }

  @override
  Future<bool> canGoBack() async => at > 0;

  @override
  Future<bool> canGoForward() async => at < pages.length - 1;

  @override
  Future<void> goBack() async {
    if (at > 0) {
      _start(at - 1);
    }
  }

  @override
  Future<void> goForward() async {
    if (at < pages.length - 1) {
      _start(at + 1);
    }
  }

  @override
  Future<void> reload() async => reloads++;

  @override
  void dispose({bool isKeepAlive = false}) {}
}

Finder get _back => find.byTooltip(t.inAppBrowserPage.back);

Finder get _forward => find.byTooltip(t.inAppBrowserPage.forward);

Finder get _refresh => find.byTooltip(t.inAppBrowserPage.refresh);

/// Whether the keyboard focus is on [button]: the focus node of a button is in its subtree.
bool _focusedIn(Finder button) {
  final focused = FocusManager.instance.primaryFocus?.context;
  final target = button.evaluate().singleOrNull;
  if (focused == null || target == null) {
    return false;
  }
  if (focused == target) {
    return true;
  }
  var inside = false;
  focused.visitAncestorElements((element) {
    inside = element == target;
    return !inside;
  });
  return inside;
}

/// Press Tab until the focus is on [button], as a member reaching it from the keyboard.
Future<void> _tabTo(WidgetTester tester, Finder button) async {
  for (var i = 0; i < 20 && !_focusedIn(button); i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(_focusedIn(button), isTrue, reason: 'Tab reaches the button');
}

/// The load the web view started, as the platform tells it, a frame apart: the start (the progress bar shows in the
/// slot kept for it under the app bar), the history moved, the end (the bar goes, its slot stays). With
/// [historyAtEnd] the history is told with the end, in the same frame.
Future<void> _load(WidgetTester tester, {bool historyAtEnd = false}) async {
  await tester.pump();
  expect(find.byType(LinearProgressIndicator), findsOneWidget, reason: 'loading');
  _History.shown!.commit();
  if (!historyAtEnd) {
    await tester.pump();
  }
  _History.shown!.finish();
  await tester.pumpAndSettle();
  expect(find.byType(LinearProgressIndicator), findsNothing, reason: 'loaded');
}

/// Opens the browser on the first page above a home page, with the keys of the desktop app around it, and lets the
/// page load; returns the history of its web view.
Future<_History> _open(WidgetTester tester) async {
  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(
        builder: (context, child) => KeyboardShortcutsHost(onSearch: () {}, onSettings: () {}, child: child!),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute<void>(builder: (_) => InAppBrowserPage(Uri.parse(_page(1))))),
              child: const Text('home'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('home'));
  // The first frame of the route is built offstage, for its heroes; its web view is created there.
  await tester.pump();
  await _load(tester);
  final history = _History.shown!;
  expect(history.pages, [wv.WebUri(_page(1))]);
  return history;
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
    wv.InAppWebViewPlatform.instance = _WebViews();
  });

  setUp(() {
    KeyboardShortcutsHost.enabledOverride = true;
    // Signed out: the web view gets no cookie of an account.
    getIt.registerSingleton<CookieProvider>(CookieProvider.buildEmpty());
  });

  tearDown(() async {
    KeyboardShortcutsHost.enabledOverride = null;
    _History.shown = null;
    await getIt.reset();
  });

  testWidgets('Back pressed from the keyboard to the first page: the focus goes to Forward', (tester) async {
    final history = await _open(tester);
    history.show([1, 2, 3], index: 2);
    await tester.pumpAndSettle();
    await _tabTo(tester, _back);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _load(tester);
    expect(history.at, 1);
    expect(_focusedIn(_back), isTrue, reason: 'Back is still on: the focus stays on it while the page loads');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _load(tester);
    expect(history.at, 0);
    expect(_focusedIn(_forward), isTrue, reason: 'Back is off at the first page: the focus is on Forward');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _load(tester);
    expect(history.at, 1, reason: 'the next Enter goes forward again');
    expect(find.byType(InAppBrowserPage), findsOneWidget, reason: 'and the page stays open');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Forward pressed from the keyboard to the last page: the focus goes to Back', (tester) async {
    final history = await _open(tester);
    history.show([1, 2, 3], index: 0);
    await tester.pumpAndSettle();
    await _tabTo(tester, _forward);

    // The history told with the end of each load: Forward turns off in the frame the bar goes.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _load(tester, historyAtEnd: true);
    expect(history.at, 1);
    expect(_focusedIn(_forward), isTrue, reason: 'Forward is still on: the focus stays on it while the page loads');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _load(tester, historyAtEnd: true);
    expect(history.at, 2);
    expect(_focusedIn(_back), isTrue, reason: 'Forward is off at the last page: the focus is on Back');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _load(tester);
    expect(history.at, 1, reason: 'the next Enter goes back again');
    expect(find.byType(InAppBrowserPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Back turned off by a history update without a load: the focus goes to Forward, not to Close', (
    tester,
  ) async {
    final history = await _open(tester);
    history.show([1, 2], index: 1);
    await tester.pumpAndSettle();
    // Close is the control focused before Back.
    await _tabTo(tester, find.byType(CloseButton));
    await _tabTo(tester, _back);

    // The web page went back in its own history without loading a page (a script of the page).
    history.show([1, 2], index: 0);
    await tester.pumpAndSettle();
    expect(_focusedIn(_forward), isTrue, reason: 'Back is off: the focus is on Forward, not handed back to Close');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _load(tester);
    expect(history.at, 1, reason: 'the next Enter goes forward');
    expect(find.byType(InAppBrowserPage), findsOneWidget, reason: 'and does not close the page');
  });

  testWidgets('Back focused, a history update turns both buttons off: the focus goes to Refresh', (tester) async {
    final history = await _open(tester);
    history.show([1, 2], index: 1);
    await tester.pumpAndSettle();
    await _tabTo(tester, _back);

    // The web view keeps the page shown only: no page before it, none after.
    history.show([2], index: 0);
    await tester.pumpAndSettle();
    expect(_focusedIn(_refresh), isTrue, reason: 'neither history button is on: the focus is on Refresh');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(history.reloads, 1, reason: 'Enter reloads the page');
    expect(find.byType(InAppBrowserPage), findsOneWidget);
  });

  testWidgets('a click or a tap focuses no history button: the focus stays where it was', (tester) async {
    final history = await _open(tester);
    history.show([1, 2], index: 1);
    await tester.pumpAndSettle();
    final before = FocusManager.instance.primaryFocus;
    expect(before, isNotNull);

    await tester.tap(_back, kind: PointerDeviceKind.mouse);
    await _load(tester);
    expect(history.at, 0, reason: 'the click went back to the first page, where Back is off');
    expect(FocusManager.instance.primaryFocus, same(before));

    await tester.tap(_forward);
    await _load(tester);
    expect(history.at, 1, reason: 'the tap went forward to the last page, where Forward is off');
    expect(FocusManager.instance.primaryFocus, same(before));
  });

  testWidgets('the keyboard focus on Refresh: a history update turning Back off leaves it there', (tester) async {
    final history = await _open(tester);
    history.show([1, 2], index: 1);
    await tester.pumpAndSettle();
    await _tabTo(tester, _refresh);

    // The back key goes back in the web view while it has a page to go back to.
    await tester.binding.handlePopRoute();
    await _load(tester);
    expect(history.at, 0);
    expect(_focusedIn(_refresh), isTrue);
  });

  testWidgets('moved by the member before the buttons were rebuilt: the focus is left where it was put', (
    tester,
  ) async {
    final history = await _open(tester);
    history.show([1, 2], index: 1);
    await tester.pumpAndSettle();
    await _tabTo(tester, _back);

    // The web page went back by itself; Tab is pressed after the page took the update, before the frame that turns
    // Back off and Forward on.
    history.show([1, 2], index: 0);
    await tester.idle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(_focusedIn(_refresh), isTrue, reason: 'where Tab put it, not moved on to Forward');
  });

  for (final (name, button) in [
    ('Close', find.byType(CloseButton)),
    ('the menu', find.byWidgetPredicate((widget) => widget is PopupMenuButton)),
  ]) {
    testWidgets('$name focused from the keyboard keeps the focus while the progress bar comes and goes', (
      tester,
    ) async {
      final history = await _open(tester);
      await _tabTo(tester, button);

      // A load the page started by itself: the progress bar shows under the app bar, then goes.
      history.view.loadStarted();
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget, reason: 'loading');
      expect(_focusedIn(button), isTrue, reason: 'the bar showed: the focus stays on $name');

      history.finish();
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing, reason: 'loaded');
      expect(_focusedIn(button), isTrue, reason: 'the bar went: the focus stays on $name');
      expect(find.byType(InAppBrowserPage), findsOneWidget);
    });
  }
}
