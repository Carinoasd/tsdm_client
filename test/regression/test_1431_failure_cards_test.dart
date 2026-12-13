/// A page that failed to load tells its own failure, in the failure view of the app:
///
/// 1. the retry of a page that has no words of its own (`buildRetryButton` without a message) is the failure view:
///    what went wrong, the wait of a rate limit counted down, the technical details to report. It is read once, so a
///    request that fails later does not change what a page on screen says; with a message it stays the card with that
///    message, whatever request failed last;
/// 2. the last failed request the pages tell is a page or an API request to the forum: a picture another host
///    refused is not the forum holding off, and a picture that loaded does not mean the page did;
/// 3. the thread page keeps the failure of its own load ([ThreadState.failure]);
/// 4. what the forum answered instead of a thread ([ThreadNoticeView]) is told by what it is about, never by the last
///    failed request of the app.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread/v1/bloc/thread_bloc.dart';
import 'package:tsdm_client/features/thread/v1/repository/thread_repository.dart';
import 'package:tsdm_client/features/thread/v1/utils/parse_thread_document.dart';
import 'package:tsdm_client/features/thread/v1/widgets/thread_notice_view.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/utils/retry_button.dart';
import 'package:tsdm_client/widgets/card/error_card.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:universal_html/html.dart' as uh;
import 'package:universal_html/parsing.dart';

/// The forum and the hosts of the pictures in its posts: every request is answered with the status [statusOf] names
/// for its url (200 when it names none). Nothing leaves the machine.
final class _Net implements HttpClientAdapter {
  final statusOf = <String, int>{};

  /// The `Accept` each request was sent with.
  final accepts = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    accepts.add('${options.headers['accept'] ?? ''}');
    final status = statusOf['${uri.scheme}://${uri.host}${uri.path}'] ?? 200;
    return ResponseBody.fromBytes(
      // A picture, for the requests that ask for one.
      [0x89, 0x50, 0x4E, 0x47],
      status,
      headers: {
        Headers.contentTypeHeader: [if (uri.path.endsWith('.png')) 'image/png' else 'text/plain'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// A thread whose page fails to load with [failure].
final class _FailingThread extends ThreadRepository {
  _FailingThread(this.failure);

  final AppException failure;

  @override
  AsyncEither<ThreadPageInfo> fetchThreadPage({
    String? tid,
    String? pid,
    int pageNumber = 1,
    int? pageFallback,
    String? onlyVisibleUid,
    bool? reverseOrder,
    int? exactOrder,
  }) => AsyncEither(() async => left(failure));
}

/// The failure of a request to the forum answered [status] with [headers], as its caller gets it.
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

const _challenge = {
  'cf-mitigated': ['challenge'],
};

uh.Element _sentence(String text) => parseHtmlDocument('<html><body><p>$text</p></body></html>').querySelector('p')!;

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

  group('1. the retry of a page without words of its own', () {
    testWidgets('tells what went wrong: the site check, its status in the details, not the raw message', (
      tester,
    ) async {
      var retried = 0;
      saver().save('raw message of the request', failure: _rejected(403, _challenge));
      await tester.pumpWidget(app(Builder(builder: (context) => buildRetryButton(context, () => retried++))));

      expect(find.byType(FailureView), findsOneWidget);
      expect(find.byType(ErrorCard), findsNothing);
      expect(find.text(t.loadState.failure.challenge.title), findsOneWidget);
      expect(find.text(t.loadState.failure.challenge.hint), findsOneWidget);
      expect(find.textContaining('raw message of the request'), findsNothing, reason: 'folded with the details');
      await tester.tap(find.byKey(failureDetailsKey));
      await tester.pump();
      expect(find.textContaining('HTTP 403'), findsOneWidget);
      await tester.tap(find.byKey(failureRetryKey));
      expect(retried, 1);
    });

    testWidgets('too many requests: the retry waits for the seconds the answer asked', (tester) async {
      var retried = 0;
      saver().save(
        'raw message of the request',
        failure: _rejected(429, {
          'retry-after': ['3'],
        }),
      );
      await tester.pumpWidget(app(Builder(builder: (context) => buildRetryButton(context, () => retried++))));

      expect(find.text(t.loadState.failure.rateLimited.title), findsOneWidget);
      expect(find.text(t.loadState.retryIn(seconds: 3)), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(failureRetryKey)).onPressed, isNull, reason: 'not before the wait');
      await tester.tap(find.byKey(failureRetryKey), warnIfMissed: false);
      expect(retried, 0);
      await tester.pump(const Duration(seconds: 4));
      expect(find.text(t.general.retry), findsOneWidget);
      await tester.tap(find.byKey(failureRetryKey));
      expect(retried, 1);
    });

    testWidgets('a request that fails later does not change what the page on screen says', (tester) async {
      final rebuild = ValueNotifier(0);
      addTearDown(rebuild.dispose);
      saver().save('timeout', failure: HttpHandshakeFailedException('timeout', timedOut: true));
      await tester.pumpWidget(
        app(
          ValueListenableBuilder(
            valueListenable: rebuild,
            builder: (context, _, _) => buildRetryButton(context, () {}),
          ),
        ),
      );
      expect(find.text(t.loadState.failure.timeout.title), findsOneWidget);

      // Another page's request is refused by the site while this page is on screen, and the page is built again.
      saver().save('raw message of the request', failure: _rejected(403, _challenge));
      rebuild.value++;
      await tester.pump();
      expect(find.text(t.loadState.failure.timeout.title), findsOneWidget);
      expect(find.text(t.loadState.failure.challenge.title), findsNothing);
    });

    testWidgets('nothing failed: said as a failure of the page, with the retry', (tester) async {
      var retried = 0;
      await tester.pumpWidget(app(Builder(builder: (context) => buildRetryButton(context, () => retried++))));
      expect(find.text(t.loadState.failure.unknown.title), findsOneWidget);
      await tester.tap(find.byKey(failureRetryKey));
      expect(retried, 1);
    });

    testWidgets('with a message of its own: the card with the message, whatever request failed last', (tester) async {
      var retried = 0;
      saver().save('raw message of the request', failure: _rejected(403, _challenge));
      await tester.pumpWidget(
        app(Builder(builder: (context) => buildRetryButton(context, () => retried++, message: 'own words'))),
      );

      expect(find.byType(ErrorCard), findsOneWidget);
      expect(find.byType(FailureView), findsNothing);
      expect(find.text('own words'), findsOneWidget);
      expect(find.text(t.loadState.failure.challenge.title), findsNothing);
      expect(find.textContaining('raw message of the request'), findsNothing);
      await tester.tap(find.text(t.general.retry));
      expect(retried, 1);
    });

    testWidgets('fits a part of a page as low as the emoji panel', (tester) async {
      saver().save('raw message of the request', failure: _rejected(403, _challenge));
      await tester.pumpWidget(
        app(
          Align(
            alignment: Alignment.topCenter,
            child: SizedBox(height: 180, child: Builder(builder: (context) => buildRetryButton(context, () {}))),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: 'scrolls where the room is too small, no overflow');
      expect(find.text(t.loadState.failure.challenge.title), findsOneWidget);
    });

    testWidgets('fits a list that gives it all the height it takes', (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        app(
          SingleChildScrollView(
            child: Column(
              children: [
                const Text('above'),
                Builder(builder: (context) => buildRetryButton(context, () => retried++)),
                const Text('below'),
              ],
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(failureRetryKey));
      expect(retried, 1);
    });
  });

  group('2. the last failed request the pages tell', () {
    late _Net net;
    late NetClientProvider client;
    late AppDatabase db;
    late SettingsRepository settings;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      settings = SettingsRepository(StorageProvider(db, {}, {}));
      await settings.init();
      net = _Net();
      // The client as the app builds it, with the `Accept` of the settings: the one of a browser, which names image
      // types after `text/html`. A page is told apart from a picture all the same.
      client = NetClientProvider.buildNoCookie(
        dio: settings.buildDefaultDio(nativeHttp: false)..httpClientAdapter = net,
        cookie: CookieProvider.buildEmpty(),
      );
    });

    tearDown(() async {
      await settings.dispose();
      await db.close();
    });

    test('a picture another host refused is not told as the forum holding off', () async {
      net.statusOf['https://img.example.com/a.png'] = 429;
      final picture = await client.getImage('https://img.example.com/a.png').run();
      expect(picture.isLeft(), isTrue);
      expect(saver().failure(), isNull);
      expect(LoadFailure.lastRequest().kind, LoadFailureKind.unknown);

      // Nor a page of another site (a link preview).
      net.statusOf['https://example.com/page'] = 503;
      expect((await client.get('https://example.com/page').run()).isLeft(), isTrue);
      expect(saver().failure(), isNull);
    });

    test("a picture of the forum itself is not the page's failure either", () async {
      net.statusOf['$baseUrl/data/attachment/a.png'] = 403;
      final picture = await client.getImage('$baseUrl/data/attachment/a.png').run();
      expect(picture.isLeft(), isTrue);
      expect(saver().failure(), isNull);
    });

    test('a page of the forum that failed is told, also once a picture loaded after it', () async {
      net.statusOf['$baseUrl/forum.php'] = 429;
      expect((await client.get('$baseUrl/forum.php?mod=viewthread&tid=1').run()).isLeft(), isTrue);
      expect(net.accepts.single, allOf(startsWith('text/html'), contains('image/')), reason: 'as the app asks a page');
      expect(LoadFailure.lastRequest().kind, LoadFailureKind.rateLimited);

      // The pictures of the page before, still loading: they say nothing of the page that failed.
      expect((await client.getImage('https://img.example.com/b.png').run()).isRight(), isTrue);
      expect((await client.getImage('$baseUrl/static/b.png').run()).isRight(), isTrue);
      expect(LoadFailure.lastRequest().kind, LoadFailureKind.rateLimited);

      // The next page of the forum that loads: nothing is failing any more.
      expect((await client.get('$baseUrl/home.php').run()).isRight(), isTrue);
      expect(saver().failure(), isNull);
    });

    test('a page of the forum that is gone is told, not the failure of the page before it', () async {
      net.statusOf['$baseUrl/forum.php'] = 429;
      expect((await client.get('$baseUrl/forum.php?mod=forumdisplay&fid=1').run()).isLeft(), isTrue);
      expect(LoadFailure.lastRequest().kind, LoadFailureKind.rateLimited);

      // The forum answers 404 for what is not there (a board, a member). The `Accept` of the page names image types
      // as every page's does: it is no picture that may be missing, and its failure is the one to tell.
      net.statusOf['$baseUrl/home.php'] = 404;
      expect((await client.get('$baseUrl/home.php?mod=space&uid=1000').run()).isLeft(), isTrue);
      expect(net.accepts.last, allOf(startsWith('text/html'), contains('image/')));
      final told = LoadFailure.lastRequest();
      expect(told.kind, LoadFailureKind.server);
      expect(told.statusCode, 404);
    });
  });

  group('3. the thread page', () {
    Future<ThreadBloc> failedWith(AppException failure) async {
      final bloc = ThreadBloc(
        tid: '1120',
        pid: null,
        onlyVisibleUid: null,
        reverseOrder: null,
        exactOrder: null,
        threadRepository: _FailingThread(failure),
        currentUid: () => 1031,
      )..add(const ThreadLoadMoreRequested(1));
      addTearDown(bloc.close);
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      return bloc;
    }

    test('keeps the failure of its own load', () async {
      final bloc = await failedWith(_rejected(403, _challenge));
      expect(bloc.state.status, ThreadStatus.failure);
      expect(bloc.state.failure?.kind, LoadFailureKind.challenge);
      expect(bloc.state.failure?.statusCode, 403);

      final offline = await failedWith(HttpHandshakeFailedException('Failed host lookup', connectionFailed: true));
      expect(offline.state.failure?.kind, LoadFailureKind.noNetwork);
    });

    test('tells it whatever request of the app failed last', () async {
      final bloc = await failedWith(HttpHandshakeFailedException('timeout', timedOut: true));
      // A poll of the app refused meanwhile: not what this page failed with.
      saver().save('raw message of the request', failure: _rejected(403, _challenge));
      expect(bloc.state.failure?.kind, LoadFailureKind.timeout);
    });
  });

  group('4. what the forum answered instead of a thread', () {
    testWidgets('a thread that is gone: the sentence of the forum, once, and no word of a failed request', (
      tester,
    ) async {
      const sentence = '抱歉，指定的主题不存在或已被删除或正在被审核';
      // The site refused a request of another page just before.
      saver().save('raw message of the request', failure: _rejected(403, _challenge));
      await tester.pumpWidget(app(ThreadNoticeView(_sentence(sentence))));
      await tester.pumpAndSettle();

      expect(find.text(sentence), findsOneWidget);
      expect(find.text(t.loadState.failure.challenge.title), findsNothing);
      expect(find.text(t.loadState.failure.noPermission.title), findsNothing, reason: 'no permission is in question');
      expect(find.textContaining('raw message of the request'), findsNothing);
      expect(find.byKey(failureRetryKey), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a board for other members: told as a permission, the sentence of the forum under it', (
      tester,
    ) async {
      const sentence = '本版块只有特定用户可以访问';
      await tester.pumpWidget(app(ThreadNoticeView(_sentence(sentence))));
      await tester.pumpAndSettle();

      expect(find.text(t.loadState.failure.noPermission.title), findsOneWidget);
      expect(find.textContaining(sentence), findsOneWidget);
      expect(find.byKey(failureRetryKey), findsNothing, reason: 'the forum would answer the same');
      expect(tester.takeException(), isNull);
    });

    testWidgets('no words at all: told as a permission', (tester) async {
      await tester.pumpWidget(app(ThreadNoticeView(_sentence(''))));
      await tester.pumpAndSettle();
      expect(find.text(t.loadState.failure.noPermission.title), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
