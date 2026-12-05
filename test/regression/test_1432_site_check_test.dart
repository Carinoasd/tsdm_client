/// The browser check of the site in front of the forum (Cloudflare) is passed in the app's web view ([SiteCheck]):
///
/// 1. while the site asks for no check nothing changes: no cookie, no other User-Agent, no web view;
/// 2. a request the site refused (`403` with `cf-mitigated: challenge`) shows the check once, waits for it, and is
///    sent again once with what the web view got: the cookie of the site and the User-Agent it was given to. A form
///    too: the refused one never reached the forum;
/// 3. the requests refused at the same time share one check; a picture starts none, and takes the outcome of one;
/// 4. a check that was closed is not shown again on its own for a while, though the user can ask for it; a check
///    that did not let the requests through is not repeated: a request is never sent a third time;
/// 5. what the web view got goes to the forum's hosts only, over https, in place of what an earlier send left; on a
///    redirect it follows to another host of the forum and to no other host;
/// 6. it is kept across the starts of the app, dropped once the site refuses it, left out of every export, and sent
///    as stored by an isolate without a web view, which takes a refusal as a failure;
/// 7. the failure of a refused request offers the check where the app has a web view;
/// 8. the web view is looked at for what it shows: the check, the forum's page with the cookie, or no check at all;
/// 9. the dialog of the check closes by itself with what the web view got once the check gave way to the forum's
///    page, says so when the site asked the web view for no check, and shows nothing but the forum's site. On
///    Windows it asks its own web view for the site's cookie, partitioned for the forum's site.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' as wv;
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/settings/repositories/backup_repository.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/site_check/site_check_coordinator.dart';
import 'package:tsdm_client/features/site_check/utils/site_check_page.dart';
import 'package:tsdm_client/features/site_check/view/site_check_dialog.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/site_check.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

/// What the web view gets by passing the check, and what the site takes then.
const _passed = SiteClearance(cookie: 'CfClear.7x-Q_9a1c', userAgent: 'Mozilla/5.0 (Linux; Android 14; wv) Web/1');

/// What the web view got by an earlier check, which the site takes no more.
const _earlier = SiteClearance(cookie: 'CfClear.old-0', userAgent: 'Mozilla/5.0 (Linux; Android 14; wv) Web/1');

typedef _Seen = ({String method, Uri uri, Map<String, dynamic> headers, String body});

/// The header [name] of a request, null when it has none (the cookie manager leaves a null one without cookies).
String? _header(Map<String, dynamic> headers, String name) =>
    headers.entries.where((e) => e.key.toLowerCase() == name && e.value != null).map((e) => '${e.value}').firstOrNull;

/// The site in front of the forum: answers its browser check (`403`, `cf-mitigated: challenge`) to every request
/// that does not carry the cookie it [takes] with the User-Agent it gave it to, the page otherwise. With [takes] null
/// it asks for no check. Nothing leaves the machine.
final class _Site implements HttpClientAdapter {
  SiteClearance? takes;
  final seen = <_Seen>[];

  /// The `cf-mitigated` header of its check, as the answer names it.
  List<String> mitigated = ['challenge'];

  bool _lets(RequestOptions options) {
    final takes = this.takes;
    if (takes == null) {
      return true;
    }
    final cookies = (_header(options.headers, 'cookie') ?? '').split(';').map((e) => e.trim());
    return cookies.contains('${SiteCheck.cookieName}=${takes.cookie}') &&
        _header(options.headers, 'user-agent') == takes.userAgent;
  }

  ResponseBody answer(RequestOptions options) {
    if (!_lets(options)) {
      return ResponseBody.fromString(
        '<html><title>Just a moment...</title></html>',
        403,
        headers: {
          'cf-mitigated': mitigated,
          Headers.contentTypeHeader: ['text/html'],
        },
      );
    }
    if (options.uri.path.endsWith('.png')) {
      return ResponseBody.fromBytes(
        [0x89, 0x50, 0x4E, 0x47],
        200,
        headers: {
          Headers.contentTypeHeader: ['image/png'],
        },
      );
    }
    return ResponseBody.fromString(
      'page',
      200,
      headers: {
        Headers.contentTypeHeader: ['text/plain'],
      },
    );
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = requestStream == null ? '' : utf8.decode(await requestStream.expand((e) => e).toList());
    seen.add((method: options.method, uri: options.uri, headers: Map.of(options.headers), body: body));
    return answer(options);
  }

  @override
  void close({bool force = false}) {}
}

/// Answers each url with the redirect [redirects] names for it (by scheme, host and path), any other with a page, and
/// keeps what every hop was sent with. An [IOHttpClientAdapter] so the transport of the app follows the redirects
/// itself ([PlainTransportGuard]); nothing leaves the machine.
final class _Hops extends IOHttpClientAdapter {
  _Hops(this.redirects);

  final Map<String, String> redirects;
  final sent = <({Uri uri, Map<String, dynamic> headers})>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    sent.add((uri: options.uri, headers: Map.of(options.headers)));
    final location = redirects['${options.uri.scheme}://${options.uri.host}${options.uri.path}'];
    if (location != null) {
      return ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': [location],
        },
      );
    }
    return ResponseBody.fromString(
      'page',
      200,
      headers: {
        Headers.contentTypeHeader: ['text/plain'],
      },
    );
  }
}

/// The web view of the tests: counts the checks shown, and ends each as [outcome] says once [hold] lets it.
final class _WebView {
  SiteCheckOutcome outcome = const SiteCheckOutcome.passed(_passed);
  Completer<void>? hold;
  final pages = <Uri>[];

  int get shown => pages.length;

  Future<SiteCheckOutcome> solve(Uri page) async {
    pages.add(page);
    await hold?.future;
    return outcome;
  }
}

/// The web view under the dialog of the check, without a platform: the page is what the test says it is ([told],
/// what the page answers the dialog's script) and the cookie store holds [cookies].
final class _WebViews extends wv.InAppWebViewPlatform {
  static String? told;
  static final cookies = <wv.Cookie>[];

  /// What the DevTools protocol of the web view answers (Windows), by method: a method without an answer fails.
  static final devTools = <String, Object?>{};

  /// The methods of the DevTools protocol asked, in order, with their parameters.
  static final devToolsAsked = <(String, Map<String, dynamic>?)>[];

  /// The web view on screen.
  static _PlatformViewState? shown;

  static String page(String href, {bool ready = true, bool challenge = false, String? userAgent}) => jsonEncode({
    'href': href,
    'ready': ready,
    'challenge': challenge,
    'userAgent': userAgent ?? _passed.userAgent,
  });

  @override
  wv.PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    wv.PlatformInAppWebViewWidgetCreationParams params,
  ) => _WebViewWidget(params);

  @override
  wv.PlatformCookieManager createPlatformCookieManager(wv.PlatformCookieManagerCreationParams params) =>
      _CookieStore(params);

  @override
  wv.PlatformWebViewEnvironment createPlatformWebViewEnvironmentStatic() => _NoRuntime();
}

/// What Windows tells of its WebView2 runtime on a machine without one: no version.
final class _NoRuntime extends wv.PlatformWebViewEnvironment {
  _NoRuntime() : super.implementation(const wv.PlatformWebViewEnvironmentCreationParams());

  @override
  Future<String?> getAvailableVersion({String? browserExecutableFolder}) async => null;
}

/// Made anew at every build of the page, as the platforms' own; the view it builds is created once ([_PlatformViewState]).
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

/// The view of a web view: created once, told to the page once (`onWebViewCreated`), as a platform view is.
class _PlatformViewState extends State<_PlatformView> {
  late final controller = _WebViewController(
    wv.PlatformInAppWebViewControllerCreationParams(id: 0, webviewParams: widget.params),
  );

  /// The callbacks of the page as of its last build.
  wv.PlatformInAppWebViewWidgetCreationParams get params => widget.params;

  /// The controller as the page gets it.
  dynamic get handle => params.controllerFromPlatform?.call(controller) ?? controller;

  @override
  void initState() {
    super.initState();
    _WebViews.shown = this;
    params.onWebViewCreated?.call(handle);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

final class _WebViewController extends wv.PlatformInAppWebViewController {
  _WebViewController(super.params) : super.implementation();

  int reloads = 0;

  @override
  Future<dynamic> evaluateJavascript({required String source, wv.ContentWorld? contentWorld}) async => _WebViews.told;

  @override
  Future<void> reload() async => reloads++;

  @override
  Future<dynamic> callDevToolsProtocolMethod({required String methodName, Map<String, dynamic>? parameters}) async {
    _WebViews.devToolsAsked.add((methodName, parameters));
    if (!_WebViews.devTools.containsKey(methodName)) {
      throw StateError('no answer to $methodName');
    }
    return _WebViews.devTools[methodName];
  }

  @override
  void dispose({bool isKeepAlive = false}) {}
}

final class _CookieStore extends wv.PlatformCookieManager {
  _CookieStore(super.params) : super.implementation();

  @override
  Future<List<wv.Cookie>> getCookies({
    required wv.WebUri url,
    wv.PlatformInAppWebViewController? iosBelow11WebViewController,
    wv.PlatformInAppWebViewController? webViewController,
  }) async => List.of(_WebViews.cookies);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Site site;
  late _WebView webView;
  late NetClientProvider client;
  late List<SiteClearance?> stored;
  late AppDatabase db;
  late SettingsRepository settings;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  setUp(() async {
    SiteCheck.reset();
    db = AppDatabase(NativeDatabase.memory());
    settings = SettingsRepository(StorageProvider(db, {}, {}));
    await settings.init();
    getIt.registerSingleton<NetErrorSaver>(NetErrorSaver());
    site = _Site();
    webView = _WebView();
    stored = [];
    SiteCheck.solver = webView.solve;
    SiteCheck.onChanged = stored.add;
    // The client as the app builds it, with the headers of the settings: the User-Agent the user set, and the
    // `Accept` of a browser, which names image types after `text/html`.
    client = NetClientProvider.buildNoCookie(
      dio: settings.buildDefaultDio(nativeHttp: false)..httpClientAdapter = site,
      cookie: CookieProvider.buildEmpty(),
    );
  });

  tearDown(() async {
    SiteCheck.reset();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  LoadFailure failureOf(Object? e) => LoadFailure.of(mapException(e!, StackTrace.current));

  group('1. no check on the site', () {
    test('a request leaves as it always did, and no web view is shown', () async {
      final resp = await client.get('$baseUrl/forum.php?mod=viewthread&tid=1').run();

      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(webView.shown, 0);
      final sent = site.seen.single;
      expect(_header(sent.headers, 'cookie'), isNull);
      expect(_header(sent.headers, 'user-agent'), settings.currentSettings.netClientUserAgent);
      expect(SiteCheck.clearance, isNull);
      expect(stored, isEmpty);
    });

    test('another failure of the forum is no check to pass', () async {
      final forbidden = DioException(
        requestOptions: RequestOptions(path: '$baseUrl/forum.php'),
        type: DioExceptionType.badResponse,
        response: Response<dynamic>(requestOptions: RequestOptions(path: '$baseUrl/forum.php'), statusCode: 403),
      );
      expect(await SiteCheck.retryOf(forbidden), isNull);
      expect(webView.shown, 0);
    });
  });

  group('2. a request the site refused', () {
    setUp(() => site.takes = _passed);

    test('shows the check once and is sent again once with what the web view got', () async {
      final resp = await client.get('$baseUrl/forum.php?mod=viewthread&tid=1').run();

      expect(resp.getOrElse((e) => throw e).data, 'page');
      // Asked as the app asks a page: its `Accept` names image types too, and is no picture's for that.
      expect(_header(site.seen[0].headers, 'accept'), allOf(startsWith('text/html'), contains('image/')));
      expect(_header(site.seen[0].headers, 'user-agent'), settings.currentSettings.netClientUserAgent);
      expect(webView.shown, 1);
      // The path that was refused, without its query: nothing is asked of the forum but the page.
      expect('${webView.pages.single}', '$baseUrl/forum.php');
      expect(site.seen, hasLength(2));
      expect(_header(site.seen[0].headers, 'cookie'), isNull);
      expect(_header(site.seen[1].headers, 'cookie'), '${SiteCheck.cookieName}=${_passed.cookie}');
      expect(_header(site.seen[1].headers, 'user-agent'), _passed.userAgent);
      expect(site.seen[1].uri.queryParameters['tid'], '1');
      expect(SiteCheck.clearance?.cookie, _passed.cookie);
      expect(stored.single?.cookie, _passed.cookie);

      // From now on the requests carry it: no refusal, no check.
      final next = await client.get('$baseUrl/home.php?mod=space').run();
      expect(next.isRight(), isTrue);
      expect(webView.shown, 1);
      expect(site.seen, hasLength(3));
      // A page that loaded leaves nothing to tell.
      expect(getIt.get<NetErrorSaver>().failure(), isNull);
    });

    test('a refusal that names its header twice is the check all the same', () async {
      site.mitigated = ['challenge', 'challenge'];

      final resp = await client.get('$baseUrl/forum.php?mod=viewthread&tid=1').run();

      expect(resp.getOrElse((e) => throw e).data, 'page');
      expect(webView.shown, 1);
      expect(site.seen, hasLength(2));
    });

    test('a form is sent again as it was, once: the refused one never reached the forum', () async {
      final resp = await client
          .postForm('$baseUrl/forum.php?mod=post&action=reply', data: {'message': 'hello'}, tsdmAppJson: false)
          .run();

      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(webView.shown, 1);
      expect(site.seen.map((e) => e.method), ['POST', 'POST']);
      expect(site.seen.map((e) => e.body), ['message=hello', 'message=hello']);
      // The check loads the page of the path, not the address of the form.
      expect('${webView.pages.single}', '$baseUrl/forum.php');
    });

    test('a multipart form is read again for the second send', () async {
      final resp = await client
          .postMultipartForm('$baseUrl/misc.php?mod=upload', data: {'field': 'value'}, tsdmAppJson: false)
          .run();

      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(site.seen, hasLength(2));
      expect(site.seen[1].body, contains('value'));
    });

    test('a body that cannot be read again is not sent again; its check still runs for the next try', () async {
      final options = RequestOptions(
        path: '$baseUrl/misc.php',
        method: 'POST',
        data: Stream<Uint8List>.fromIterable([
          Uint8List.fromList([1, 2, 3]),
        ]),
      );
      final refused = DioException(
        requestOptions: options,
        type: DioExceptionType.badResponse,
        response: Response<dynamic>(
          requestOptions: options,
          statusCode: 403,
          headers: Headers.fromMap({
            'cf-mitigated': ['challenge'],
          }),
        ),
      );

      expect(await SiteCheck.retryOf(refused), isNull);
      expect(webView.shown, 1);
      expect(SiteCheck.clearance?.cookie, _passed.cookie);
    });
  });

  group('3. several requests at once', () {
    setUp(() => site.takes = _passed);

    test('share one check, each sent again once it is passed', () async {
      webView.hold = Completer<void>();
      final requests = [for (var tid = 1; tid <= 5; tid++) client.get('$baseUrl/forum.php?tid=$tid').run()];
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(site.seen, hasLength(5), reason: 'all refused, none sent again yet');
      expect(webView.shown, 1);

      webView.hold!.complete();
      final answers = await Future.wait(requests);

      expect(answers.every((e) => e.isRight()), isTrue);
      expect(webView.shown, 1);
      expect(site.seen, hasLength(10));
    });

    test('a request refused after the check ended is sent again without another check', () async {
      // Refused before the check of another request ended, told after it.
      final options = RequestOptions(path: '$baseUrl/forum.php?tid=9');
      final late = DioException(
        requestOptions: options,
        type: DioExceptionType.badResponse,
        response: Response<dynamic>(
          requestOptions: options,
          statusCode: 403,
          headers: Headers.fromMap({
            'cf-mitigated': ['challenge'],
          }),
        ),
      );
      expect((await client.get('$baseUrl/forum.php?tid=1').run()).isRight(), isTrue);
      expect(webView.shown, 1);

      final again = await SiteCheck.retryOf(late);
      expect(again, isNotNull);
      expect(webView.shown, 1);
    });

    test('a picture starts no check', () async {
      final picture = await client.getImage('$baseUrl/data/attachment/a.png').run();

      expect(picture.isLeft(), isTrue);
      expect(webView.shown, 0);
      expect(site.seen, hasLength(1));
    });

    test('a picture refused while a check runs is loaded once it is passed', () async {
      webView.hold = Completer<void>();
      final page = client.get('$baseUrl/forum.php?tid=1').run();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final picture = client.getImage('$baseUrl/data/attachment/a.png').run();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(webView.shown, 1);

      webView.hold!.complete();
      expect((await page).isRight(), isTrue);
      expect((await picture).isRight(), isTrue);
      expect(webView.shown, 1);
    });
  });

  group('4. a check that did not help', () {
    setUp(() => site.takes = _passed);

    test('closed by the user: the failure is told, and no check is shown on its own for a while', () async {
      var time = DateTime(2026, 12);
      SiteCheck.now = () => time;
      webView.outcome = const SiteCheckOutcome.notPassed();

      final first = await client.get('$baseUrl/forum.php?tid=1').run();
      expect(failureOf(first.getLeft().toNullable()).kind, LoadFailureKind.challenge);
      expect(webView.shown, 1);
      expect(site.seen, hasLength(1), reason: 'not sent again');
      expect(LoadFailure.lastRequest().kind, LoadFailureKind.challenge);

      final second = await client.get('$baseUrl/forum.php?tid=2').run();
      expect(second.isLeft(), isTrue);
      expect(webView.shown, 1, reason: 'the user just closed one');

      // Asked by the user (the button of the failure): shown, and passed this time.
      webView.outcome = const SiteCheckOutcome.passed(_passed);
      expect(await SiteCheck.pass(byUser: true), isTrue);
      expect(webView.shown, 2);
      expect((await client.get('$baseUrl/forum.php?tid=2').run()).isRight(), isTrue);

      // Later, refused again and closed again; once the quiet time is over a refusal shows the check again.
      site.takes = const SiteClearance(cookie: 'CfClear.next-1', userAgent: 'Web/2');
      webView.outcome = const SiteCheckOutcome.notPassed();
      expect((await client.get('$baseUrl/forum.php?tid=3').run()).isLeft(), isTrue);
      expect(webView.shown, 3);
      expect((await client.get('$baseUrl/forum.php?tid=4').run()).isLeft(), isTrue);
      expect(webView.shown, 3);
      time = time.add(SiteCheck.quietTime + const Duration(seconds: 1));
      expect((await client.get('$baseUrl/forum.php?tid=5').run()).isLeft(), isTrue);
      expect(webView.shown, 4);
    });

    test('not shown (the app out of view): nothing was asked of the user, the next refusal asks', () async {
      webView.outcome = const SiteCheckOutcome.notShown();
      expect((await client.get('$baseUrl/forum.php?tid=1').run()).isLeft(), isTrue);
      expect(webView.shown, 1);

      webView.outcome = const SiteCheckOutcome.passed(_passed);
      expect((await client.get('$baseUrl/forum.php?tid=2').run()).isRight(), isTrue);
      expect(webView.shown, 2);
    });

    test(
      'passed, and refused all the same: no third send, no second check, what the web view got is dropped',
      () async {
        // The site does not take from the app what it gave the web view.
        webView.outcome = const SiteCheckOutcome.passed(_earlier);

        final resp = await client.get('$baseUrl/forum.php?tid=1').run();

        expect(failureOf(resp.getLeft().toNullable()).kind, LoadFailureKind.challenge);
        expect(site.seen, hasLength(2));
        expect(webView.shown, 1);
        expect(SiteCheck.clearance, isNull);
        expect(stored, hasLength(2));
        expect(stored.last, isNull);

        expect((await client.get('$baseUrl/forum.php?tid=2').run()).isLeft(), isTrue);
        expect(webView.shown, 1, reason: 'the same check would end the same way');
        expect(site.seen, hasLength(3));

        // Not later in this run either; the user can still ask for it.
        final later = DateTime.now().add(SiteCheck.quietTime * 2);
        SiteCheck.now = () => later;
        expect((await client.get('$baseUrl/forum.php?tid=3').run()).isLeft(), isTrue);
        expect(webView.shown, 1);
        expect(await SiteCheck.pass(byUser: true), isTrue);
        expect(webView.shown, 2);
      },
    );

    test('a web view that fails is a check not shown; the request ends with its failure', () async {
      SiteCheck.solver = (_) => throw StateError('no web view');
      final resp = await client.get('$baseUrl/forum.php?tid=1').run();
      expect(failureOf(resp.getLeft().toNullable()).kind, LoadFailureKind.challenge);
      expect(site.seen, hasLength(1));
    });

    test('a request is never left waiting, whatever fails while its failure is told', () async {
      // Nothing to keep the failure in (an isolate that registered none): telling it throws.
      await getIt.unregister<NetErrorSaver>();
      webView.outcome = const SiteCheckOutcome.notPassed();

      final refused = await client.get('$baseUrl/forum.php?tid=1').run().timeout(const Duration(seconds: 5));
      expect(refused.isLeft(), isTrue);
      expect(webView.shown, 1);

      // Any other answer is handled the way it always was: what throws there ends the request as well.
      site.takes = null;
      final other = await client.get('$baseUrl/forum.php?tid=2').run().timeout(const Duration(seconds: 5));
      expect(other.isLeft(), isTrue);
      getIt.registerSingleton<NetErrorSaver>(NetErrorSaver());
    });

    test('what the web view got must be fit for a header', () async {
      webView.outcome = const SiteCheckOutcome.passed(SiteClearance(cookie: 'a; b=c', userAgent: 'Web/1'));
      expect((await client.get('$baseUrl/forum.php?tid=1').run()).isLeft(), isTrue);
      expect(SiteCheck.clearance, isNull);
      expect(site.seen, hasLength(1));
    });
  });

  group('5. where what the web view got goes', () {
    setUp(() => SiteCheck.restore(_passed.encode()));

    RequestOptions applied(String url, {Map<String, dynamic>? headers}) {
      final options = RequestOptions(path: url, headers: {'user-agent': 'configured agent', ...?headers});
      SiteCheck.apply(options);
      return options;
    }

    test("to the forum and its own hosts over https, next to the request's cookies", () {
      for (final url in ['$baseUrl/forum.php', 'https://$baseHostAlt/home.php', 'https://img.$baseHostAlt/a.gif']) {
        final options = applied(url, headers: {'Cookie': 's_auth=synthetic; s_sid=1'});
        expect(
          _header(options.headers, 'cookie'),
          's_auth=synthetic; s_sid=1; ${SiteCheck.cookieName}=${_passed.cookie}',
          reason: url,
        );
        expect(options.headers.keys.where((k) => k.toLowerCase() == 'cookie'), hasLength(1), reason: url);
        expect(_header(options.headers, 'user-agent'), _passed.userAgent, reason: url);
        expect(options.headers.keys.where((k) => k.toLowerCase() == 'user-agent'), hasLength(1), reason: url);
      }
    });

    test('to no other host, and not over plain http', () {
      for (final url in [
        'https://cdn.example.com/a.zip',
        'https://not$baseHostAlt/a.png',
        'https://$baseHost.example.com/a.png',
        'http://img.$baseHostAlt/a.gif',
      ]) {
        final options = applied(url, headers: {'Cookie': 's_other=1'});
        expect(_header(options.headers, 'cookie'), 's_other=1', reason: url);
        expect(_header(options.headers, 'user-agent'), 'configured agent', reason: url);
      }
    });

    test('in place of what an earlier send left in the request, never twice', () {
      final options = applied('$baseUrl/forum.php', headers: {'cookie': 'a=1; ${SiteCheck.cookieName}=old; b=2'});
      expect(_header(options.headers, 'cookie'), 'a=1; b=2; ${SiteCheck.cookieName}=${_passed.cookie}');
      SiteCheck.apply(options);
      expect(_header(options.headers, 'cookie'), 'a=1; b=2; ${SiteCheck.cookieName}=${_passed.cookie}');

      // Dropped since: the cookie of the earlier send leaves the request, the cookies of the forum stay.
      SiteCheck.restore(null);
      SiteCheck.apply(options);
      expect(_header(options.headers, 'cookie'), 'a=1; b=2');
      final only = RequestOptions(path: '$baseUrl/forum.php', headers: {'cookie': '${SiteCheck.cookieName}=old'});
      SiteCheck.apply(only);
      expect(_header(only.headers, 'cookie'), isNull);
    });

    test('a redirect takes it to another host of the forum, where the session stays behind', () async {
      final hops = _Hops({'$baseUrl/forum.php': 'https://img.$baseHostAlt/data/a.png'});
      final io = NetClientProvider.buildNoCookie(
        dio: Dio()..httpClientAdapter = hops,
        cookie: CookieProvider.buildEmpty(),
      );

      final resp = await io.get('$baseUrl/forum.php', options: Options(headers: {'Cookie': 's_auth=synthetic'})).run();

      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(hops.sent.map((e) => e.uri.host), [baseHost, 'img.$baseHostAlt']);
      expect(_header(hops.sent[0].headers, 'cookie'), 's_auth=synthetic; ${SiteCheck.cookieName}=${_passed.cookie}');
      expect(_header(hops.sent[1].headers, 'cookie'), '${SiteCheck.cookieName}=${_passed.cookie}');
      expect(_header(hops.sent[1].headers, 'user-agent'), _passed.userAgent);
    });

    test('a redirect to another host goes without it', () async {
      final hops = _Hops({'$baseUrl/forum.php': 'https://cdn.example.com/file'});
      final io = NetClientProvider.buildNoCookie(
        dio: Dio()..httpClientAdapter = hops,
        cookie: CookieProvider.buildEmpty(),
      );

      // No session of its own: followed hop by hop all the same, for the cookie of the site.
      final resp = await io.get('$baseUrl/forum.php').run();

      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(hops.sent.map((e) => e.uri.host), [baseHost, 'cdn.example.com']);
      expect(_header(hops.sent[0].headers, 'cookie'), '${SiteCheck.cookieName}=${_passed.cookie}');
      expect(_header(hops.sent[1].headers, 'cookie'), isNull);
    });
  });

  group('6. kept, dropped, never exported', () {
    test('the site refuses what the app held: dropped, the check shown again, sent with what it got now', () async {
      site.takes = _passed;
      SiteCheck.restore(_earlier.encode());

      final resp = await client.get('$baseUrl/forum.php?tid=1').run();

      expect(resp.isRight(), isTrue);
      expect(webView.shown, 1);
      expect(site.seen, hasLength(2));
      expect(_header(site.seen[0].headers, 'cookie'), '${SiteCheck.cookieName}=${_earlier.cookie}');
      expect(_header(site.seen[1].headers, 'cookie'), '${SiteCheck.cookieName}=${_passed.cookie}');
      expect(stored.map((e) => e?.cookie), [null, _passed.cookie]);
    });

    test('stored by the app, taken back at its next start, removed once dropped', () async {
      final kept = AppDatabase(NativeDatabase.memory());
      addTearDown(kept.close);
      final storage = StorageProvider(kept, {}, {});
      Future<void> written() => Future<void>.delayed(const Duration(milliseconds: 50));

      final coordinator = SiteCheckCoordinator(storage);
      await coordinator.start();
      expect(SiteCheck.clearance, isNull);
      // The web view of the tests in place of the app's.
      SiteCheck.solver = webView.solve;
      expect(await SiteCheck.pass(), isTrue);
      await written();
      expect(SiteClearance.tryParse(await storage.getString(SiteCheck.storageKey))?.cookie, _passed.cookie);
      coordinator.dispose();
      expect(SiteCheck.onChanged, isNull);

      // The next start of the app.
      SiteCheck.reset();
      final next = SiteCheckCoordinator(storage);
      await next.start();
      expect(SiteCheck.clearance?.cookie, _passed.cookie);
      expect(SiteCheck.clearance?.userAgent, _passed.userAgent);

      // Refused by the site: gone from the device too.
      site.takes = const SiteClearance(cookie: 'CfClear.next-1', userAgent: 'Web/2');
      SiteCheck.solver = (_) async => const SiteCheckOutcome.notPassed();
      expect((await client.get('$baseUrl/forum.php?tid=1').run()).isLeft(), isTrue);
      await written();
      expect(await storage.getString(SiteCheck.storageKey), isNull);
      next.dispose();
    });

    test('what is stored is read back only as what the app wrote', () {
      expect(SiteClearance.tryParse(_passed.encode())?.userAgent, _passed.userAgent);
      for (final stored in [
        null,
        '',
        'not json',
        '[]',
        '{"cookie": 1, "userAgent": "Web/1"}',
        '{"cookie": "a; b=c", "userAgent": "Web/1"}',
        r'{"cookie": "abc", "userAgent": "Web/1\r\nX-Injected: 1"}',
        // A line break at the end of the value is sent with it: not a value to hold either.
        r'{"cookie": "abc", "userAgent": "Web/1\n"}',
        '{"cookie": "abc"}',
      ]) {
        expect(SiteClearance.tryParse(stored), isNull, reason: '$stored');
      }
    });

    test('a User-Agent the client cannot send is not held: checked as it is sent, not trimmed first', () async {
      // The line break is sent with the value, and the client refuses the header of every request that carries it.
      const unsendable = SiteClearance(cookie: 'CfClear.7x-Q_9a1c', userAgent: 'Web/1\n');
      expect(unsendable.isValid, isFalse);

      site.takes = _passed;
      webView.outcome = const SiteCheckOutcome.passed(unsendable);
      final refused = await client.get('$baseUrl/forum.php?tid=1').run();

      expect(failureOf(refused.getLeft().toNullable()).kind, LoadFailureKind.challenge);
      expect(SiteCheck.clearance, isNull);
      expect(stored, isEmpty);
      expect(site.seen, hasLength(1), reason: 'not sent again with it');
    });

    test('never in an export of the database', () {
      expect(BackupRepository.deviceSettings, contains(SiteCheck.storageKey));
    });

    test('an isolate without a web view sends what the app stored and takes a refusal as a failure', () async {
      SiteCheck.solver = null;
      site.takes = _passed;
      SiteCheck.restore(_passed.encode());
      expect((await client.get('$baseUrl/home.php?mod=space&do=notice').run()).isRight(), isTrue);

      // What the app stored ran out: a failure, no check, no second send.
      site.takes = const SiteClearance(cookie: 'CfClear.next-1', userAgent: 'Web/2');
      final refused = await client.get('$baseUrl/home.php?mod=space&do=notice').run();
      expect(failureOf(refused.getLeft().toNullable()).kind, LoadFailureKind.challenge);
      expect(site.seen, hasLength(2));
      expect(SiteCheck.canPass, isFalse);
    });
  });

  group('7. the failure of a refused request', () {
    Widget app(Widget body) => TranslationProvider(
      child: MaterialApp(home: Scaffold(body: body)),
    );

    testWidgets('offers the check where the app has a web view; passed, the page is loaded again', (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        app(FailureView(failure: LoadFailure(LoadFailureKind.challenge), onRetry: () => retried++)),
      );

      expect(find.text(t.loadState.failure.challenge.title), findsOneWidget);
      expect(find.text(t.loadState.failure.challenge.hintVerify), findsOneWidget);
      expect(find.byKey(failureRetryKey), findsOneWidget, reason: 'the plain retry stays');
      await tester.tap(find.byKey(failureSiteCheckKey));
      await tester.pump();
      await tester.pump();

      expect(webView.shown, 1);
      expect(retried, 1);
      expect(SiteCheck.clearance?.cookie, _passed.cookie);
    });

    testWidgets('a check the user closed loads nothing again', (tester) async {
      var retried = 0;
      webView.outcome = const SiteCheckOutcome.notPassed();
      await tester.pumpWidget(
        app(FailureView(failure: LoadFailure(LoadFailureKind.challenge), onRetry: () => retried++)),
      );
      await tester.tap(find.byKey(failureSiteCheckKey));
      await tester.pump();
      await tester.pump();

      expect(webView.shown, 1);
      expect(retried, 0);
      // Asked by the user again: shown again, whatever the quiet time.
      await tester.tap(find.byKey(failureSiteCheckKey));
      await tester.pump();
      expect(webView.shown, 2);
    });

    testWidgets('without a web view: the retry alone, and what else to do', (tester) async {
      SiteCheck.solver = null;
      await tester.pumpWidget(app(FailureView(failure: LoadFailure(LoadFailureKind.challenge), onRetry: () {})));

      expect(find.byKey(failureSiteCheckKey), findsNothing);
      expect(find.text(t.loadState.failure.challenge.hint), findsOneWidget);
      expect(find.byKey(failureRetryKey), findsOneWidget);
    });

    test('a machine whose web view cannot be created: the check is offered no more', () async {
      // Windows has a web view; without the WebView2 runtime this machine has none.
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      wv.InAppWebViewPlatform.instance = _WebViews();
      final kept = AppDatabase(NativeDatabase.memory());
      addTearDown(kept.close);
      final coordinator = SiteCheckCoordinator(StorageProvider(kept, {}, {}));
      await coordinator.start();
      addTearDown(coordinator.dispose);
      expect(SiteCheck.canPass, isTrue, reason: 'not known before a check is asked for');

      site.takes = _passed;
      final refused = await client.get('$baseUrl/forum.php?tid=1').run();

      expect(failureOf(refused.getLeft().toNullable()).kind, LoadFailureKind.challenge);
      expect(site.seen, hasLength(1));
      // What the failure view asks before it offers the check: the retry alone from here on.
      expect(SiteCheck.canPass, isFalse);
    });

    testWidgets('another failure offers no check', (tester) async {
      await tester.pumpWidget(
        app(FailureView(failure: LoadFailure(LoadFailureKind.server, statusCode: 403), onRetry: () {})),
      );
      expect(find.byKey(failureSiteCheckKey), findsNothing);
    });
  });

  group('8. what the web view shows', () {
    SiteCheckProbe probe(String href, {bool ready = true, bool challenge = false}) =>
        SiteCheckProbe(location: Uri.parse(href), ready: ready, challenge: challenge, userAgent: 'Web/1');

    test('the check, the page of the forum with the cookie, or no check at all', () {
      SiteCheckPageState stateOf(SiteCheckProbe? probe, {String? cookie, bool seen = false}) =>
          siteCheckPageStateOf(probe, cookie: cookie, challengeSeen: seen);

      expect(stateOf(null), SiteCheckPageState.loading);
      expect(stateOf(probe('about:blank')), SiteCheckPageState.loading);
      expect(stateOf(probe('https://example.com/'), cookie: 'abc'), SiteCheckPageState.loading);
      expect(stateOf(probe('$baseUrl/forum.php', ready: false)), SiteCheckPageState.loading);
      // The check, also while an earlier cookie is still in the web view: that one is not what the site takes.
      expect(stateOf(probe('$baseUrl/forum.php', challenge: true)), SiteCheckPageState.challenge);
      expect(stateOf(probe('$baseUrl/forum.php', challenge: true), cookie: 'old'), SiteCheckPageState.challenge);
      expect(stateOf(probe('$baseUrl/forum.php', ready: false, challenge: true)), SiteCheckPageState.challenge);
      expect(stateOf(probe('$baseUrl/forum.php'), cookie: 'abc'), SiteCheckPageState.passed);
      expect(stateOf(probe('https://$baseHostAlt/forum.php'), cookie: 'abc'), SiteCheckPageState.passed);
      expect(stateOf(probe('$baseUrl/forum.php')), SiteCheckPageState.notAsked);
      expect(stateOf(probe('$baseUrl/forum.php'), cookie: ''), SiteCheckPageState.notAsked);
      // The check was there and left nothing the app can read: not the same as no check.
      expect(stateOf(probe('$baseUrl/forum.php'), seen: true), SiteCheckPageState.cookieMissing);
      expect(stateOf(probe('$baseUrl/forum.php'), cookie: 'abc', seen: true), SiteCheckPageState.passed);
      expect(probe('$baseUrl/forum.php', challenge: true).isCheck, isTrue);
      expect(probe('https://example.com/', challenge: true).isCheck, isFalse);
      expect(probe('$baseUrl/forum.php').isForumPage, isTrue);
      expect(probe('$baseUrl/forum.php', ready: false).isForumPage, isFalse);
    });

    test('what the page told is read as each platform hands it over', () {
      const told = '{"href":"https://www.tsdm39.com/forum.php","ready":true,"challenge":true,"userAgent":"Web/1"}';
      for (final raw in <Object?>[told, jsonEncode(told), jsonDecode(told)]) {
        final probe = SiteCheckProbe.tryParse(raw);
        expect(probe?.location.host, baseHost, reason: '$raw');
        expect(probe?.ready, isTrue);
        expect(probe?.challenge, isTrue);
        expect(probe?.userAgent, 'Web/1');
      }
      for (final raw in <Object?>[null, '', 'null', 'not json', 42, '{"href":"x"}', <String, dynamic>{}]) {
        expect(SiteCheckProbe.tryParse(raw), isNull, reason: '$raw');
      }
    });

    test("the cookie of the site in what the web view's DevTools protocol tells of its cookies", () {
      Map<String, dynamic> cookie(String value, {String domain = '.$baseHostAlt', num expires = 2e9, Object? key}) => {
        'name': SiteCheck.cookieName,
        'value': value,
        'domain': domain,
        'path': '/',
        'expires': expires,
        'httpOnly': true,
        'secure': true,
        'session': expires <= 0,
        'sameSite': 'None',
        'partitionKey': ?key,
      };
      Map<String, dynamic> answer(List<Object?> cookies) => {'cookies': cookies};
      // As Cloudflare gives it: partitioned, kept for the forum's site on top.
      const partition = {'topLevelSite': 'https://$baseHostAlt', 'hasCrossSiteAncestor': false};

      expect(
        siteCheckCookieOf(
          answer([
            {'name': 's_sid', 'value': 'x', 'domain': baseHost, 'expires': -1},
            cookie(_passed.cookie, key: partition),
          ]),
        ),
        _passed.cookie,
      );
      // Whatever the protocol of the runtime tells of the partition, or nothing.
      expect(siteCheckCookieOf(answer([cookie('a', key: 'https://$baseHostAlt')])), 'a');
      expect(siteCheckCookieOf(answer([cookie('a')])), 'a');
      // The hosts of the forum's site, with or without the dot of a domain cookie.
      for (final domain in [baseHostAlt, '.$baseHostAlt', baseHost, 'img.$baseHostAlt']) {
        expect(siteCheckCookieOf(answer([cookie('a', domain: domain)])), 'a', reason: domain);
      }
      // Of another site (every cookie of the web view): not the forum's.
      for (final domain in ['example.com', '.example.com', 'x$baseHostAlt', '$baseHostAlt.example.com', '', '.']) {
        expect(siteCheckCookieOf(answer([cookie('a', domain: domain)])), isNull, reason: domain);
      }
      // The one that expires last, whatever the order; one without an end (-1) only when no other.
      expect(siteCheckCookieOf(answer([cookie('old', expires: 1.8e9), cookie('new', expires: 1.9e9)])), 'new');
      expect(siteCheckCookieOf(answer([cookie('new', expires: 1.9e9), cookie('old', expires: 1.8e9)])), 'new');
      expect(siteCheckCookieOf(answer([cookie('run', expires: -1), cookie('new', expires: 1.9e9)])), 'new');
      expect(siteCheckCookieOf(answer([cookie('run', expires: -1)])), 'run');
      // An empty one is none; so is anything that is not a cookie.
      expect(siteCheckCookieOf(answer([cookie('')])), isNull);
      expect(siteCheckCookieOf(answer([null, 1, 'cf_clearance=a', <String, dynamic>{}, cookie('a')])), 'a');
      expect(
        siteCheckCookieOf(
          answer([
            {...cookie('a'), 'value': 1},
          ]),
        ),
        isNull,
      );
      expect(
        siteCheckCookieOf(
          answer([
            {...cookie('a'), 'name': 'cf_clearance2'},
          ]),
        ),
        isNull,
      );
      for (final raw in <Object?>[
        null,
        'x',
        42,
        <Object?>[],
        <String, dynamic>{},
        {'cookies': 'x'},
        answer([]),
      ]) {
        expect(siteCheckCookieOf(raw), isNull, reason: '$raw');
      }
    });
  });

  group('9. the dialog of the check', () {
    final page = Uri.parse('$baseUrl/forum.php');

    setUpAll(() => wv.InAppWebViewPlatform.instance = _WebViews());

    setUp(() {
      _WebViews.told = null;
      _WebViews.cookies.clear();
      _WebViews.shown = null;
      _WebViews.devTools.clear();
      _WebViews.devToolsAsked.clear();
    });

    /// Opens the dialog over a page; [ended] is told how it ended.
    Future<void> open(WidgetTester tester, void Function(SiteClearance? clearance) ended) async {
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async =>
                      ended(await showDialog<SiteClearance>(context: context, builder: (_) => SiteCheckDialog(page))),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump();
    }

    /// Lets the dialog look at the page [times] times, a second apart.
    Future<void> looks(WidgetTester tester, [int times = 1]) async {
      for (var i = 0; i < times; i++) {
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        await tester.pump();
      }
    }

    testWidgets('waits while the page is the check, then closes by itself with what the web view got', (tester) async {
      var ended = 0;
      SiteClearance? got;
      // An earlier check left its cookie in the web view: not what the site takes while it asks again.
      _WebViews.cookies.add(wv.Cookie(name: SiteCheck.cookieName, value: _earlier.cookie));
      _WebViews.told = _WebViews.page('$baseUrl/forum.php', challenge: true);
      await open(tester, (clearance) {
        ended++;
        got = clearance;
      });
      expect(find.text(t.siteCheck.title), findsOneWidget);
      expect(find.text(t.siteCheck.hint), findsOneWidget);
      expect('${_WebViews.shown!.params.initialUrlRequest?.url}', '$baseUrl/forum.php');

      await looks(tester, 3);
      expect(ended, 0, reason: 'the check is still on');

      // The check gave way to the page of the forum, the site gave its cookie.
      _WebViews.cookies
        ..clear()
        ..add(wv.Cookie(name: 's_sid', value: 'x'))
        ..add(wv.Cookie(name: SiteCheck.cookieName, value: _passed.cookie));
      _WebViews.told = _WebViews.page('$baseUrl/forum.php');
      await looks(tester);

      expect(ended, 1);
      expect(got?.cookie, _passed.cookie);
      expect(got?.userAgent, _passed.userAgent);
      expect(got?.isValid, isTrue);
      // Off Windows, the cookie store of the plugin tells it.
      expect(_WebViews.devToolsAsked, isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(SiteCheckDialog), findsNothing);
    });

    testWidgets(
      "Windows: the site's partitioned cookie is asked of the web view of the dialog, the forum's page on top",
      (tester) async {
        SiteClearance? got;
        _WebViews.told = _WebViews.page('$baseUrl/forum.php', challenge: true);
        await open(tester, (clearance) => got = clearance);
        await looks(tester);
        expect(_WebViews.devToolsAsked, isEmpty, reason: 'nothing to take while the page is the check');

        // The cookie store of the plugin asks from a web view of its own with no page on top: not told of the cookie
        // kept for the forum's site. The page of the dialog is.
        _WebViews.cookies.add(wv.Cookie(name: 's_sid', value: 'x'));
        _WebViews.devTools['Network.getCookies'] = {
          'cookies': [
            {'name': 's_sid', 'value': 'x', 'domain': baseHost, 'expires': -1},
            {
              'name': SiteCheck.cookieName,
              'value': _passed.cookie,
              'domain': '.$baseHostAlt',
              'expires': 1.9e9,
              'partitionKey': {'topLevelSite': 'https://$baseHostAlt', 'hasCrossSiteAncestor': false},
            },
          ],
        };
        _WebViews.told = _WebViews.page('$baseUrl/forum.php?mobile=no');
        await looks(tester);

        expect(got?.cookie, _passed.cookie);
        expect(got?.userAgent, _passed.userAgent);
        // The cookies the page sends to where it is.
        expect(_WebViews.devToolsAsked.first.$1, 'Network.getCookies');
        expect(_WebViews.devToolsAsked.first.$2, {
          'urls': ['$baseUrl/forum.php?mobile=no'],
        });
        await tester.pump(const Duration(milliseconds: 500));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'Windows: the cookies of the page failing, every cookie of the web view; that failing too, the cookie store',
      (tester) async {
        SiteClearance? got;
        _WebViews.told = _WebViews.page('$baseUrl/forum.php', challenge: true);
        await open(tester, (clearance) => got = clearance);
        await looks(tester);

        // The protocol of this runtime has no Network.getCookies: every cookie of the web view, the forum's taken.
        _WebViews.devTools['Network.getAllCookies'] = {
          'cookies': [
            {'name': SiteCheck.cookieName, 'value': 'other-site', 'domain': '.example.com', 'expires': 2e9},
            {'name': SiteCheck.cookieName, 'value': _passed.cookie, 'domain': '.$baseHostAlt', 'expires': 1.9e9},
          ],
        };
        _WebViews.told = _WebViews.page('$baseUrl/forum.php');
        await looks(tester);
        expect(got?.cookie, _passed.cookie);
        expect(_WebViews.devToolsAsked.map((e) => e.$1), ['Network.getCookies', 'Network.getAllCookies']);
        await tester.pump(const Duration(milliseconds: 500));

        // No DevTools protocol at all: the cookie store, as before.
        got = null;
        _WebViews.devTools.clear();
        _WebViews.devToolsAsked.clear();
        _WebViews.told = _WebViews.page('$baseUrl/forum.php', challenge: true);
        await open(tester, (clearance) => got = clearance);
        await looks(tester);
        _WebViews.cookies.add(wv.Cookie(name: SiteCheck.cookieName, value: _passed.cookie));
        _WebViews.told = _WebViews.page('$baseUrl/forum.php');
        await looks(tester);
        expect(got?.cookie, _passed.cookie);
        expect(_WebViews.devToolsAsked.map((e) => e.$1), ['Network.getCookies', 'Network.getAllCookies']);
        await tester.pump(const Duration(milliseconds: 500));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'Windows: the check passed and nothing anywhere holds the cookie: said as such',
      (tester) async {
        _WebViews.told = _WebViews.page('$baseUrl/forum.php', challenge: true);
        await open(tester, (_) {});
        await looks(tester);

        _WebViews.devTools['Network.getCookies'] = {'cookies': <Object?>[]};
        _WebViews.devTools['Network.getAllCookies'] = {'cookies': <Object?>[]};
        _WebViews.told = _WebViews.page('$baseUrl/forum.php');
        await looks(tester, 2);
        expect(find.text(t.siteCheck.noCookie), findsOneWidget);

        await tester.tap(find.byKey(siteCheckCloseKey));
        await tester.pump();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets('takes the User-Agent of the web view without the white space around it', (tester) async {
      SiteClearance? got;
      _WebViews.cookies.add(wv.Cookie(name: SiteCheck.cookieName, value: _passed.cookie));
      _WebViews.told = _WebViews.page('$baseUrl/forum.php', userAgent: ' ${_passed.userAgent}\n');
      await open(tester, (clearance) => got = clearance);
      await looks(tester);

      // As it is sent from now on: what is held is what is checked.
      expect(got?.userAgent, _passed.userAgent);
      expect(got?.isValid, isTrue);
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('a page loaded tells at once, without waiting for the next look', (tester) async {
      SiteClearance? got;
      _WebViews.told = _WebViews.page('$baseUrl/forum.php', challenge: true);
      await open(tester, (clearance) => got = clearance);

      _WebViews.cookies.add(wv.Cookie(name: SiteCheck.cookieName, value: _passed.cookie));
      _WebViews.told = _WebViews.page('$baseUrl/forum.php');
      final view = _WebViews.shown!;
      view.params.onLoadStop!(view.handle, wv.WebUri('$baseUrl/forum.php'));
      await tester.pump();
      await tester.pump();

      expect(got?.cookie, _passed.cookie);
    });

    testWidgets('the site asked the web view for no check: said, not closed as if passed', (tester) async {
      var ended = 0;
      SiteClearance? got;
      _WebViews.told = _WebViews.page('$baseUrl/forum.php');
      await open(tester, (clearance) {
        ended++;
        got = clearance;
      });

      await looks(tester);
      expect(find.text(t.siteCheck.notAsked), findsNothing, reason: 'a page that just loaded may not be settled');
      await looks(tester);
      expect(find.text(t.siteCheck.notAsked), findsOneWidget);
      expect(ended, 0);

      await tester.tap(find.byKey(siteCheckCloseKey));
      await tester.pump();
      await tester.pump();
      expect(ended, 1);
      expect(got, isNull);
    });

    testWidgets('the check passed and left no cookie the app can read: said as such', (tester) async {
      var ended = 0;
      _WebViews.told = _WebViews.page('$baseUrl/forum.php', challenge: true);
      await open(tester, (_) => ended++);
      await looks(tester);

      _WebViews.told = _WebViews.page('$baseUrl/forum.php');
      await looks(tester, 2);
      expect(find.text(t.siteCheck.noCookie), findsOneWidget);
      expect(find.text(t.siteCheck.notAsked), findsNothing);
      expect(ended, 0);

      await tester.tap(find.byKey(siteCheckCloseKey));
      await tester.pump();
      await tester.pump();
      expect(ended, 1);
    });

    testWidgets('closed by the user: ends without anything', (tester) async {
      var ended = 0;
      SiteClearance? got;
      _WebViews.told = _WebViews.page('$baseUrl/forum.php', challenge: true);
      await open(tester, (clearance) {
        ended++;
        got = clearance;
      });
      await looks(tester);

      await tester.tap(find.byKey(siteCheckCloseKey));
      await tester.pump();
      await tester.pump();
      expect(ended, 1);
      expect(got, isNull);
      // Nothing looks at the page any more.
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets("shows the forum's site only; the frames of the check are left alone", (tester) async {
      _WebViews.told = _WebViews.page('$baseUrl/forum.php', challenge: true);
      await open(tester, (_) {});
      final view = _WebViews.shown!;

      Future<wv.NavigationActionPolicy?> policy(String url, {bool mainFrame = true}) async =>
          view.params.shouldOverrideUrlLoading!(
            view.handle,
            wv.NavigationAction(
              request: wv.URLRequest(url: wv.WebUri(url)),
              isForMainFrame: mainFrame,
            ),
          );

      expect(await policy('$baseUrl/forum.php?mod=viewthread&tid=1'), wv.NavigationActionPolicy.ALLOW);
      expect(await policy('https://$baseHostAlt/forum.php'), wv.NavigationActionPolicy.ALLOW);
      expect(await policy('https://example.com/'), wv.NavigationActionPolicy.CANCEL);
      expect(await policy('https://$baseHost.example.com/'), wv.NavigationActionPolicy.CANCEL);
      expect(
        await policy('https://challenges.example.com/turnstile', mainFrame: false),
        wv.NavigationActionPolicy.ALLOW,
      );

      await tester.tap(find.byKey(siteCheckCloseKey));
      await tester.pump();
    });

    testWidgets('a page that failed to load: said, with a way to load it again; the web view stays', (tester) async {
      _WebViews.told = null;
      await open(tester, (_) {});
      final view = _WebViews.shown!;
      void failed({required bool mainFrame}) => view.params.onReceivedError!(
        view.handle,
        wv.WebResourceRequest(url: wv.WebUri('$baseUrl/forum.php'), isForMainFrame: mainFrame),
        wv.WebResourceError(type: wv.WebResourceErrorType.HOST_LOOKUP, description: 'no network'),
      );

      // A picture of the page that failed is not the page.
      failed(mainFrame: false);
      await tester.pump();
      expect(find.text(t.siteCheck.loadFailed), findsNothing);

      failed(mainFrame: true);
      await tester.pump();
      expect(find.text(t.siteCheck.loadFailed), findsOneWidget);
      await tester.tap(find.text(t.general.retry));
      await tester.pump();
      expect(view.controller.reloads, 1);

      view.params.onLoadStart!(view.handle, wv.WebUri('$baseUrl/forum.php'));
      await tester.pump();
      expect(find.text(t.siteCheck.loadFailed), findsNothing);
      expect(find.text(t.siteCheck.hint), findsOneWidget);

      await tester.tap(find.byKey(siteCheckCloseKey));
      await tester.pump();
    });
  });
}
