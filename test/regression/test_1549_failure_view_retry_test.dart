/// A page that failed tells the failure of the retry it ran ([FailureView]), also when that retry failed before a frame
/// showed the page loading (offline, refused in a few milliseconds: the loading state is never built and the view is
/// only built again): its failure, its details folded, the wait of a rate limit counted again, the view fading back in
/// and its title a new live region for screen readers, so a retry failing the same way is seen and heard to have run.
/// The same goes for a load after the login or the site check, and from the retry beside their buttons. Only a load
/// the view (or the page's keys, below) started is read again: a request failing later does not change what the page
/// says, and a page with no retry starts none when back from the login. A failure the app has no details of does not
/// point at details below.
///
/// A retry pressed from the keyboard, of the view or of a card with the page's words ([buildRetryButton]), hands the
/// focus to the page: while the page loads Enter does nothing, rather than press the button focused before it (open in
/// the browser, Back), and a retry failing before a frame gives the focus back to the retry button. A click leaves the
/// focus on the page, whose keys (F5) still work.
///
/// F5 and Ctrl+R of the page around the view ([KeyboardPageActions]) count as its retry: a reload failing before a
/// frame is told (the last failed request read again, or the page's own failure handed again, the same one), the view
/// fading back in and its title read out again, then kept through later builds. A view outside the page, or in a page
/// with no reload of its own, is left as it was; a view built before a hardware keyboard came (a tablet) answers the
/// keys once it came.
///
/// The refresh button of the app bar marks the reload the same way ([KeyboardPageActions.markReload]), also on a phone
/// with no keys; outside a page, or once its context is gone, it marks nothing. The pages: the conversation (test_1506),
/// the thread's menu (test_1459), the forum's menu (test_244).
library;

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/keyboard/utils/hardware_keyboard_presence.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/site_check.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/utils/retry_button.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:url_launcher/url_launcher.dart';

/// The failure of a request to the forum answered [status] with [headers], as its caller gets it (test_1431's).
AppException _rejected(int status, [Map<String, List<String>> headers = const {}]) {
  final options = RequestOptions(path: '$baseUrl/forum.php');
  return mapException(
    DioException(
      requestOptions: options,
      type: DioExceptionType.badResponse,
      message: 'raw message of the request',
      response: Response<dynamic>(requestOptions: options, statusCode: status, headers: Headers.fromMap(headers)),
    ),
    StackTrace.current,
  );
}

AppException _offline() => HttpHandshakeFailedException('Failed host lookup', connectionFailed: true);

AppException _timeout() => HttpHandshakeFailedException('timeout', timedOut: true);

/// What the web view got from a passed check of the site (test_1432's).
const _clearance = SiteClearance(cookie: 'CfClear.7x-Q_9a1c', userAgent: 'Mozilla/5.0 (Linux; Android 14; wv) Web/1');

/// The channels a generic launch (url_launcher) may use, as test_700 lists them.
const _launcherChannels = [
  MethodChannel('plugins.flutter.io/url_launcher'),
  MethodChannel('plugins.flutter.io/url_launcher_android'),
  MethodChannel('plugins.flutter.io/url_launcher_linux'),
];

/// The loads of [_MedalLikePage]: the first [fails] fail at once, offline; each one after waits for [release].
final class _Loads {
  _Loads({required this.fails});

  final int fails;
  int count = 0;
  Completer<void>? _held;

  Future<void> fetch() async {
    count++;
    if (count <= fails) {
      throw const SocketException('Failed host lookup');
    }
    final held = _held = Completer<void>();
    await held.future;
  }

  void release() => _held?.complete();
}

/// A page like the medal center: in its app bar a refresh button, off while it loads, and one opening it in the
/// browser; its body loading, loaded, or failed with a retry ([buildRetryButton], with the page's words when it has a
/// [message]). F5 loads it again ([KeyboardPageActions]).
class _MedalLikePage extends StatefulWidget {
  const _MedalLikePage({required this.loads, required this.message});

  final _Loads loads;
  final String? message;

  @override
  State<_MedalLikePage> createState() => _MedalLikePageState();
}

class _MedalLikePageState extends State<_MedalLikePage> {
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_fetch());
  }

  void _load() {
    setState(() {
      _loading = true;
      _failed = false;
    });
    unawaited(_fetch());
  }

  Future<void> _fetch() async {
    var failed = false;
    try {
      await widget.loads.fetch();
    } on SocketException {
      failed = true;
    }
    if (mounted) {
      setState(() {
        _loading = false;
        _failed = failed;
      });
    }
  }

  @override
  Widget build(BuildContext context) => KeyboardPageActions(
    onRefresh: _load,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('medals'),
        actions: [
          IconButton(tooltip: 'refresh', icon: const Icon(Icons.refresh), onPressed: _loading ? null : _load),
          IconButton(
            tooltip: 'open in browser',
            icon: const Icon(Icons.open_in_browser_outlined),
            onPressed: () async => launchUrl(Uri.parse('https://example.com/medals')),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _failed
          ? buildRetryButton(context, _load, message: widget.message)
          : const Center(child: Text('medals loaded')),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  setUp(() => getIt.registerSingleton<NetErrorSaver>(NetErrorSaver()));
  tearDown(getIt.reset);

  NetErrorSaver saver() => getIt.get<NetErrorSaver>();

  Widget app(Widget body) => TranslationProvider(
    child: MaterialApp(home: Scaffold(body: body)),
  );

  /// A page whose load failed, built again each time [rebuild] changes (as a bloc builder is): the failure view of the
  /// last failed request. Its retry fails at once with [next], before the page is built again.
  Future<ValueNotifier<int>> pumpPage(WidgetTester tester, AppException Function() next) async {
    final rebuild = ValueNotifier(0);
    addTearDown(rebuild.dispose);
    await tester.pumpWidget(
      app(
        ValueListenableBuilder(
          valueListenable: rebuild,
          builder: (context, _, _) => buildRetryButton(context, () {
            final failure = next();
            saver().save(failure.message, failure: failure);
            rebuild.value++;
          }),
        ),
      ),
    );
    return rebuild;
  }

  /// What makes the view opaque, the one in [of] when given.
  Animation<double> fade(WidgetTester tester, {Finder? of}) => tester
      .widget<FadeTransition>(
        find.descendant(of: of ?? find.byType(FailureView), matching: find.byType(FadeTransition)).first,
      )
      .opacity;

  /// How opaque the view is, the one in [of] when given.
  double opacity(WidgetTester tester, {Finder? of}) => fade(tester, of: of).value;

  /// A router showing [page] first, and the login page a "log in" button opens.
  GoRouter loginRouter(Widget Function() page) {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(body: page()),
        ),
        GoRoute(
          path: ScreenPaths.login,
          name: ScreenPaths.login,
          builder: (_, _) => const Scaffold(body: Text('login')),
        ),
      ],
    );
    addTearDown(router.dispose);
    return router;
  }

  /// A page whose load failed asking for a login, its failure made anew for each failed load as the cubits do: a load
  /// started from the view fails at once the same way.
  Widget needLoginPage(ValueNotifier<LoadFailure> failure) => ValueListenableBuilder(
    valueListenable: failure,
    builder: (_, value, _) =>
        FailureView(failure: value, onRetry: () => failure.value = LoadFailure(LoadFailureKind.needLogin)),
  );

  testWidgets("a retry failing before a frame: the retry's failure, its details folded, the view fading back in", (
    tester,
  ) async {
    saver().save('Failed host lookup', failure: _offline());
    final rebuild = await pumpPage(tester, _timeout);
    expect(opacity(tester), 1, reason: 'shown at once');
    expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget);
    await tester.tap(find.byKey(failureDetailsKey));
    await tester.pump();
    expect(find.text(t.loadState.hideDetails), findsOneWidget);

    await tester.tap(find.byKey(failureRetryKey));
    await tester.pump();
    expect(find.text(t.loadState.failure.timeout.title), findsOneWidget);
    expect(find.text(t.loadState.failure.noNetwork.title), findsNothing);
    expect(find.text(t.loadState.details), findsOneWidget, reason: "the details of the retry's failure, folded");
    expect(opacity(tester), lessThan(1));
    await tester.pump(const Duration(milliseconds: 400));
    expect(opacity(tester), 1);

    // Another page's request fails later and this page is built again: no retry ran, what it says stays.
    saver().save('raw message of the request', failure: _rejected(403));
    rebuild.value++;
    await tester.pump();
    expect(find.text(t.loadState.failure.timeout.title), findsOneWidget);
    expect(opacity(tester), 1);
  });

  testWidgets('a retry failing the same way: the view fades back in, kept for screen readers meanwhile', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    saver().save('Failed host lookup', failure: _offline());
    await pumpPage(tester, _offline);

    await tester.tap(find.byKey(failureRetryKey));
    await tester.pump();
    expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget);
    expect(opacity(tester), 0);
    final read = [for (final node in tester.semantics.simulatedAccessibilityTraversal()) node.label];
    expect(read, containsAll([t.loadState.failure.noNetwork.title, t.general.retry]));
    await tester.pump(const Duration(milliseconds: 400));
    expect(opacity(tester), 1);
    semantics.dispose();
  });

  testWidgets('a retry failing the same way: its title a new live region, read out again; a plain build keeps it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    saver().save('Failed host lookup', failure: _offline());
    final rebuild = await pumpPage(tester, _offline);
    final titleText = t.loadState.failure.noNetwork.title;
    final title = find.text(titleText);
    final first = tester.getSemantics(title);
    expect(first, isSemantics(label: titleText, isLiveRegion: true));

    rebuild.value++;
    await tester.pump();
    expect(tester.getSemantics(title).id, first.id, reason: 'no load ran: nothing to read out');

    await tester.tap(find.byKey(failureRetryKey));
    await tester.pump();
    final retried = tester.getSemantics(title);
    expect(retried, isSemantics(label: titleText, isLiveRegion: true));
    expect(retried.id, isNot(first.id), reason: 'a live region showing up is read out, its words the same or not');
    semantics.dispose();
  });

  testWidgets('a retry refused for too many requests: the wait it asks is counted down again', (tester) async {
    saver().save('Failed host lookup', failure: _offline());
    await pumpPage(
      tester,
      () => _rejected(429, {
        'retry-after': ['3'],
      }),
    );

    await tester.tap(find.byKey(failureRetryKey));
    await tester.pump();
    expect(find.text(t.loadState.failure.rateLimited.title), findsOneWidget);
    expect(find.text(t.loadState.retryIn(seconds: 3)), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(failureRetryKey)).onPressed, isNull, reason: 'not before the wait');
    await tester.pump(const Duration(seconds: 4));
    expect(find.text(t.general.retry), findsOneWidget);
  });

  testWidgets('left right after a retry: nothing of the view outlives it', (tester) async {
    saver().save('Failed host lookup', failure: _offline());
    await pumpPage(
      tester,
      () => _rejected(429, {
        'retry-after': ['3'],
      }),
    );
    await tester.tap(find.byKey(failureRetryKey));
    await tester.pump();
    expect(opacity(tester), lessThan(1));

    // The test fails if a timer of the view is still pending once it is gone.
    await tester.pumpWidget(const SizedBox.shrink());
    expect(find.byType(FailureView), findsNothing);
  });

  testWidgets('a page with no retry, back from the login: built again, the view does not fade in, nothing loaded', (
    tester,
  ) async {
    final rebuild = ValueNotifier(0);
    addTearDown(rebuild.dispose);
    final router = loginRouter(
      () => ValueListenableBuilder(
        valueListenable: rebuild,
        builder: (_, _, _) => FailureView(failure: LoadFailure(LoadFailureKind.needLogin)),
      ),
    );
    await tester.pumpWidget(TranslationProvider(child: MaterialApp.router(routerConfig: router)));
    // Each step of the view's opacity, over every build that follows: the router builds the page again on the way back,
    // and a fade would be over before the page settles.
    final shown = fade(tester);
    final steps = <double>[];
    void record() => steps.add(shown.value);
    shown.addListener(record);

    await tester.tap(find.byKey(failureLoginKey));
    await tester.pumpAndSettle();
    expect(find.text('login'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    rebuild.value++;
    await tester.pump();
    shown.removeListener(record);

    expect(find.byKey(failureLoginKey), findsOneWidget);
    expect(steps, isEmpty, reason: 'nothing was loaded');
    expect(shown.value, 1);
  });

  testWidgets('a page asking for a login, its retry failing the same way at once: the view fades back in', (
    tester,
  ) async {
    final failure = ValueNotifier(LoadFailure(LoadFailureKind.needLogin));
    addTearDown(failure.dispose);
    final first = failure.value;
    await tester.pumpWidget(app(needLoginPage(failure)));
    expect(find.byKey(failureLoginKey), findsOneWidget);

    await tester.tap(find.byKey(failureRetryKey));
    await tester.pump();
    expect(failure.value, isNot(same(first)), reason: 'loaded again');
    expect(find.text(t.loadState.failure.needLogin.title), findsOneWidget);
    expect(opacity(tester), lessThan(1));
  });

  testWidgets('a page asking for a login, back from the login page: loaded again, the view fading back in', (
    tester,
  ) async {
    final failure = ValueNotifier(LoadFailure(LoadFailureKind.needLogin));
    addTearDown(failure.dispose);
    final first = failure.value;
    final router = loginRouter(() => needLoginPage(failure));
    await tester.pumpWidget(TranslationProvider(child: MaterialApp.router(routerConfig: router)));
    // Each step of the view's opacity, as in the test above.
    final shown = fade(tester);
    final steps = <double>[];
    void record() => steps.add(shown.value);
    shown.addListener(record);

    await tester.tap(find.byKey(failureLoginKey));
    await tester.pumpAndSettle();
    expect(find.text('login'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    shown.removeListener(record);

    expect(failure.value, isNot(same(first)), reason: 'loaded again');
    expect(steps, anyElement(lessThan(1)));
    expect(shown.value, 1);
  });

  group('a page refused by the browser check of the site, the check passed in the app', () {
    setUp(() => SiteCheck.solver = (_) async => const SiteCheckOutcome.passed(_clearance));
    tearDown(SiteCheck.reset);

    Future<void> pumpRefused(WidgetTester tester) async {
      saver().save(
        'raw message of the request',
        failure: _rejected(403, {
          'cf-mitigated': ['challenge'],
        }),
      );
      await pumpPage(tester, _offline);
      expect(find.text(t.loadState.failure.challenge.title), findsOneWidget);
    }

    testWidgets('the retry beside the check failing at once: its failure, the view fading back in', (tester) async {
      await pumpRefused(tester);
      await tester.tap(find.byKey(failureRetryKey));
      await tester.pump();
      expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget);
      expect(opacity(tester), lessThan(1));
    });

    testWidgets('the load after the check failing at once: its failure, the view fading back in', (tester) async {
      await pumpRefused(tester);
      await tester.tap(find.byKey(failureSiteCheckKey));
      await tester.pump();
      expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget);
      expect(opacity(tester), lessThan(1));
    });
  });

  testWidgets('nothing the app could read, no details: the hint asks to try again, pointing at nothing below', (
    tester,
  ) async {
    // An answer the app could not read: nothing failed on the way, nothing to report.
    await tester.pumpWidget(app(Builder(builder: (context) => buildRetryButton(context, () {}))));
    expect(find.text(t.loadState.failure.unknown.title), findsOneWidget);
    expect(find.text(t.loadState.failure.unknown.hintNoDetails), findsOneWidget);
    expect(find.text(t.loadState.failure.unknown.hint), findsNothing);
    expect(find.byKey(failureDetailsKey), findsNothing);

    // With details to report, the hint points at them.
    await tester.pumpWidget(
      app(
        FailureView(
          failure: LoadFailure(LoadFailureKind.unknown, details: 'FormatException: bad json'),
          onRetry: () {},
        ),
      ),
    );
    expect(find.text(t.loadState.failure.unknown.hint), findsOneWidget);
    expect(find.byKey(failureDetailsKey), findsOneWidget);
  });

  group('the keyboard focus around a retry', () {
    setUp(() => KeyboardShortcutsHost.enabledOverride = true);
    tearDown(() => KeyboardShortcutsHost.enabledOverride = null);

    /// Opens a [_MedalLikePage] over a home page, so it has a Back button, with the keys of the app on.
    Future<void> pumpMedalPage(WidgetTester tester, _Loads loads, String? message) async {
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            builder: (context, child) => KeyboardShortcutsHost(onSearch: () {}, onSettings: () {}, child: child!),
            home: const Scaffold(body: Text('home')),
          ),
        ),
      );
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .push(
              MaterialPageRoute<void>(
                builder: (_) => _MedalLikePage(loads: loads, message: message),
              ),
            ),
      );
      await tester.pumpAndSettle();
      expect(find.text(t.general.retry), findsOneWidget);
    }

    /// The scope of the page, below its keys.
    FocusScopeNode pageScope(WidgetTester tester) => FocusScope.of(tester.element(find.text('medals')));

    /// Presses Tab until the retry button has the focus, through the buttons before it (Back, open in browser).
    Future<FocusNode> tabToRetry(WidgetTester tester) async {
      for (var i = 0; i < 8; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final retry = Focus.of(tester.element(find.text(t.general.retry)));
        if (retry.hasPrimaryFocus) {
          return retry;
        }
      }
      fail('Tab never reached the retry button');
    }

    /// Records what url_launcher is asked for the rest of the test.
    List<MethodCall> recordLaunches(WidgetTester tester) {
      final calls = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      for (final channel in _launcherChannels) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return true;
        });
      }
      addTearDown(() {
        for (final channel in _launcherChannels) {
          messenger.setMockMethodCallHandler(channel, null);
        }
      });
      return calls;
    }

    for (final (retryOf, message) in [
      ('the failure view', null),
      ("a card with the page's words", 'Failed to load'),
    ]) {
      group(retryOf, () {
        testWidgets('Enter on the retry: one load, the focus on the page; Enter again does nothing', (tester) async {
          final launches = recordLaunches(tester);
          final loads = _Loads(fails: 1);
          await pumpMedalPage(tester, loads, message);
          await tabToRetry(tester);

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(loads.count, 2);
          expect(find.byType(CircularProgressIndicator), findsOneWidget);
          expect(FocusManager.instance.primaryFocus, pageScope(tester));

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(launches, isEmpty, reason: 'not opened in the browser');
          expect(find.byType(_MedalLikePage), findsOneWidget, reason: 'not left');
          expect(loads.count, 2);
          loads.release();
        });

        testWidgets('Enter on a retry failing at once: the focus back on the retry, Enter retries again', (
          tester,
        ) async {
          final loads = _Loads(fails: 2);
          await pumpMedalPage(tester, loads, message);
          final retry = await tabToRetry(tester);

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(loads.count, 2);
          expect(find.text(t.general.retry), findsOneWidget);
          expect(retry.hasPrimaryFocus, isTrue);

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(loads.count, 3);
          loads.release();
        });

        testWidgets('a click on the retry: the focus stays on the page, F5 after the load loads again', (tester) async {
          final loads = _Loads(fails: 1);
          await pumpMedalPage(tester, loads, message);
          expect(FocusManager.instance.primaryFocus, pageScope(tester));

          await tester.tap(find.text(t.general.retry), kind: PointerDeviceKind.mouse);
          await tester.pump();
          expect(loads.count, 2);
          loads.release();
          await tester.pump();
          expect(find.text('medals loaded'), findsOneWidget);

          await tester.sendKeyEvent(LogicalKeyboardKey.f5);
          await tester.pump();
          expect(loads.count, 3);
          loads.release();
        });
      });
    }
  });

  group('F5 and Ctrl+R of the page around the view', () {
    setUp(() => KeyboardShortcutsHost.enabledOverride = true);
    tearDown(() => KeyboardShortcutsHost.enabledOverride = null);

    /// [app] with the keys of the app on: F5 and Ctrl+R reach the page around the focus.
    Widget keysApp(Widget body) => TranslationProvider(
      child: MaterialApp(
        builder: (context, child) => KeyboardShortcutsHost(onSearch: () {}, onSettings: () {}, child: child!),
        home: Scaffold(body: body),
      ),
    );

    Future<void> pressF5(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
    }

    Future<void> pressCtrlR(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    /// Loads the page again: it fails at once with [next], the last failed request, before a frame showed the page
    /// loading (offline), and the page is built again ([rebuild]), as a bloc builder is.
    VoidCallback failingLoad(ValueNotifier<int> rebuild, AppException Function() next) => () {
      final failure = next();
      saver().save(failure.message, failure: failure);
      rebuild.value++;
    };

    /// A page whose load failed, telling the last failed request ([buildRetryButton]), loaded again by its keys
    /// ([KeyboardPageActions]) or its retry with [failingLoad]. The page is built again without a load each time the
    /// notifier returned changes.
    Future<ValueNotifier<int>> pumpKeysPage(WidgetTester tester, AppException Function() next) async {
      final rebuild = ValueNotifier(0);
      addTearDown(rebuild.dispose);
      final load = failingLoad(rebuild, next);
      await tester.pumpWidget(
        keysApp(
          KeyboardPageActions(
            onRefresh: load,
            child: ValueListenableBuilder(
              valueListenable: rebuild,
              builder: (context, _, _) => buildRetryButton(context, load),
            ),
          ),
        ),
      );
      // The page takes the focus once built: its keys work.
      await tester.pump();
      return rebuild;
    }

    for (final (keys, press) in [('F5', pressF5), ('Ctrl+R', pressCtrlR)]) {
      testWidgets('$keys failing before a frame: its failure, the view fading back in; a plain build keeps it', (
        tester,
      ) async {
        saver().save('Failed host lookup', failure: _offline());
        final rebuild = await pumpKeysPage(tester, _timeout);
        expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget);
        final view = tester.element(find.byType(FailureView));

        // Another page's request fails and this page is built again: nothing loaded it, what it says stays.
        saver().save('raw message of the request', failure: _rejected(403));
        rebuild.value++;
        await tester.pump();
        expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget);
        expect(opacity(tester), 1);

        await press(tester);
        expect(tester.element(find.byType(FailureView)), same(view), reason: 'the same view, built again');
        expect(find.text(t.loadState.failure.timeout.title), findsOneWidget);
        expect(find.text(t.loadState.failure.noNetwork.title), findsNothing);
        expect(opacity(tester), lessThan(1));
        await tester.pump(const Duration(milliseconds: 400));
        expect(opacity(tester), 1);

        // Read once, as the reload's: a build after it keeps what it says.
        saver().save('raw message of the request', failure: _rejected(403));
        rebuild.value++;
        await tester.pump();
        expect(find.text(t.loadState.failure.timeout.title), findsOneWidget);
        expect(opacity(tester), 1);
      });
    }

    testWidgets('F5 on a page handing its own failure again, the same one: the view fades back in, read out again', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final failure = LoadFailure(LoadFailureKind.noNetwork);
      final rebuild = ValueNotifier(0);
      addTearDown(rebuild.dispose);
      await tester.pumpWidget(
        keysApp(
          KeyboardPageActions(
            // Loaded again, failing at once the same way: the page keeps its failure.
            onRefresh: () => rebuild.value++,
            child: ValueListenableBuilder(
              valueListenable: rebuild,
              builder: (_, _, _) => FailureView(failure: failure, onRetry: () => rebuild.value++),
            ),
          ),
        ),
      );
      await tester.pump();
      final title = find.text(t.loadState.failure.noNetwork.title);
      final first = tester.getSemantics(title);

      await pressF5(tester);
      expect(title, findsOneWidget);
      expect(opacity(tester), lessThan(1));
      expect(tester.getSemantics(title).id, isNot(first.id), reason: 'a live region showing up is read out');
      await tester.pump(const Duration(milliseconds: 400));
      expect(opacity(tester), 1);
      semantics.dispose();
    });

    testWidgets("a failure view outside the page, built again by the page's reload: F5 leaves it as it was", (
      tester,
    ) async {
      saver().save('Failed host lookup', failure: _offline());
      final rebuild = ValueNotifier(0);
      addTearDown(rebuild.dispose);
      final load = failingLoad(rebuild, _timeout);
      // Both tell the last failed request, both are built again by the reload.
      Widget view(Key key) => KeyedSubtree(
        key: key,
        child: ValueListenableBuilder(
          valueListenable: rebuild,
          builder: (context, _, _) => buildRetryButton(context, load),
        ),
      );
      const inside = Key('inside');
      const outside = Key('outside');
      await tester.pumpWidget(
        keysApp(
          Column(
            children: [
              Expanded(
                child: KeyboardPageActions(onRefresh: load, child: view(inside)),
              ),
              Expanded(child: view(outside)),
            ],
          ),
        ),
      );
      await tester.pump();
      Finder titleIn(Key key, String title) => find.descendant(of: find.byKey(key), matching: find.text(title));

      await pressF5(tester);
      expect(titleIn(inside, t.loadState.failure.timeout.title), findsOneWidget);
      expect(opacity(tester, of: find.byKey(inside)), lessThan(1));
      expect(titleIn(outside, t.loadState.failure.noNetwork.title), findsOneWidget);
      expect(opacity(tester, of: find.byKey(outside)), 1);
    });

    testWidgets('a failure view in a part the page does not load again (an emoji panel): F5 leaves it as it was', (
      tester,
    ) async {
      saver().save('Failed host lookup', failure: _offline());
      final rebuild = ValueNotifier(0);
      addTearDown(rebuild.dispose);
      final load = failingLoad(rebuild, _timeout);
      // Both tell the last failed request and are built again by the reload; the panel's load is not the page's.
      Widget view(Key key) => KeyedSubtree(
        key: key,
        child: ValueListenableBuilder(
          valueListenable: rebuild,
          builder: (context, _, _) => buildRetryButton(context, load),
        ),
      );
      const page = Key('page');
      const panel = Key('panel');
      await tester.pumpWidget(
        keysApp(
          KeyboardPageActions(
            onRefresh: load,
            child: Column(
              children: [
                Expanded(child: view(page)),
                Expanded(child: KeyboardPageActions.outsideReloads(child: view(panel))),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      Finder titleIn(Key key, String title) => find.descendant(of: find.byKey(key), matching: find.text(title));
      expect(KeyboardPageActions.reloadsOf(tester.element(find.byKey(panel))), isNull);
      expect(KeyboardPageActions.reloadsOf(tester.element(find.byKey(page))), isNotNull);

      await pressF5(tester);
      expect(titleIn(page, t.loadState.failure.timeout.title), findsOneWidget);
      expect(opacity(tester, of: find.byKey(page)), lessThan(1));
      expect(titleIn(panel, t.loadState.failure.noNetwork.title), findsOneWidget, reason: 'its own failure, kept');
      expect(opacity(tester, of: find.byKey(panel)), 1);

      // Nothing left over for the panel's next build either.
      await tester.pump(const Duration(milliseconds: 400));
      saver().save('raw message of the request', failure: _rejected(403));
      rebuild.value++;
      await tester.pump();
      expect(titleIn(panel, t.loadState.failure.noNetwork.title), findsOneWidget);
      expect(opacity(tester, of: find.byKey(panel)), 1);
    });

    testWidgets('a page with no reload of its own: F5 loads nothing, a later build keeps what the view says', (
      tester,
    ) async {
      saver().save('Failed host lookup', failure: _offline());
      final rebuild = ValueNotifier(0);
      addTearDown(rebuild.dispose);
      await tester.pumpWidget(
        keysApp(
          KeyboardPageActions(
            child: ValueListenableBuilder(
              valueListenable: rebuild,
              builder: (context, _, _) => buildRetryButton(context, failingLoad(rebuild, _timeout)),
            ),
          ),
        ),
      );
      await tester.pump();

      await pressF5(tester);
      saver().save('raw message of the request', failure: _rejected(403));
      rebuild.value++;
      await tester.pump();
      expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget);
      expect(opacity(tester), 1);
    });

    testWidgets('a view built before a hardware keyboard came (a tablet): F5 once it came reads the reload too', (
      tester,
    ) async {
      // A touch platform: the keys are off until a key of a hardware keyboard is pressed (test_956).
      KeyboardShortcutsHost.enabledOverride = null;
      HardwareKeyboardPresence.reset();
      HardwareKeyboardPresence.touchPlatformOverride = true;
      addTearDown(() {
        HardwareKeyboardPresence.reset();
        HardwareKeyboardPresence.touchPlatformOverride = null;
      });
      saver().save('Failed host lookup', failure: _offline());
      await pumpKeysPage(tester, _timeout);
      expect(keyboardShortcutsEnabled, isFalse);
      final view = tester.element(find.byType(FailureView));

      // The first key turns the keys on: the page moves below them, its state kept.
      await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(keyboardShortcutsEnabled, isTrue);
      expect(tester.element(find.byType(FailureView)), same(view));

      await pressF5(tester);
      expect(find.text(t.loadState.failure.timeout.title), findsOneWidget);
      expect(opacity(tester), lessThan(1));
    });
  });

  group('the refresh of the app bar, marking the reload of the page around it', () {
    testWidgets('on a phone, no keys: a reload failing before a frame is told, the view fading back in', (
      tester,
    ) async {
      KeyboardShortcutsHost.enabledOverride = false;
      addTearDown(() => KeyboardShortcutsHost.enabledOverride = null);
      saver().save('Failed host lookup', failure: _offline());
      final rebuild = ValueNotifier(0);
      addTearDown(rebuild.dispose);
      void load() {
        final failure = _timeout();
        saver().save(failure.message, failure: failure);
        rebuild.value++;
      }

      await tester.pumpWidget(
        app(
          KeyboardPageActions(
            onRefresh: load,
            child: Scaffold(
              appBar: AppBar(
                actions: [
                  // Below the page's actions, as the pages build their buttons.
                  Builder(
                    builder: (context) => IconButton(
                      tooltip: 'refresh',
                      icon: const Icon(Icons.refresh),
                      onPressed: () {
                        KeyboardPageActions.markReload(context);
                        load();
                      },
                    ),
                  ),
                ],
              ),
              body: ValueListenableBuilder(
                valueListenable: rebuild,
                builder: (context, _, _) => buildRetryButton(context, load),
              ),
            ),
          ),
        ),
      );
      expect(keyboardShortcutsEnabled, isFalse);
      expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget);

      await tester.tap(find.byTooltip('refresh'));
      await tester.pump();
      expect(find.text(t.loadState.failure.timeout.title), findsOneWidget);
      expect(opacity(tester), lessThan(1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(opacity(tester), 1);
    });

    testWidgets('outside a page, or once the context is gone: nothing marked, nothing thrown', (tester) async {
      saver().save('Failed host lookup', failure: _offline());
      final rebuild = ValueNotifier(0);
      addTearDown(rebuild.dispose);
      late BuildContext outside;
      await tester.pumpWidget(
        app(
          ValueListenableBuilder(
            valueListenable: rebuild,
            builder: (context, _, _) {
              outside = context;
              return buildRetryButton(context, () {});
            },
          ),
        ),
      );
      KeyboardPageActions.markReload(outside);
      saver().save('raw message of the request', failure: _rejected(403));
      rebuild.value++;
      await tester.pump();
      expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget, reason: 'no reload: what it says stays');

      await tester.pumpWidget(const SizedBox());
      KeyboardPageActions.markReload(outside);
      expect(tester.takeException(), isNull);
    });
  });
}
