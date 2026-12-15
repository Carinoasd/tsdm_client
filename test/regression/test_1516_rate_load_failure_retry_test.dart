/// reply-6: a rate window (評分) that fails to load stops at the failure and a retry button, instead of a spinner behind
/// which the page asked the forum again as fast as each answer came back and queued a 评分失败 bar per round, bars that
/// kept showing after the page was left. The page tells the failure itself, with no bar (other bars are left alone),
/// and its template button is off until a window is loaded; a window the forum refuses still closes the page, its
/// message on screen at once even after a quick retry.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/rate/repository/rate_window_cache.dart';
import 'package:tsdm_client/features/rate/view/rate_post_page.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/indicator.dart';

const _pid = '2000';
const _rateAction = '$baseUrl/forum.php?mod=misc&action=rate&tid=3000&pid=$_pid';

/// The rate window of a post (test_098's sample, formhash masked).
final String _window = File('test/data/rate_window_x5.xml').readAsStringSync();

/// A page that is no rate window, as a forum under maintenance answers any request.
const _maintenancePage =
    '<!DOCTYPE html><html><head><title>提示信息</title></head> '
    '<body><div id="messagetext"><p>论坛维护中，请稍后再访问</p></div></body></html>';

/// The answer to a rate window request the forum refuses (`thread_rate_duplicate`, as in test_098).
const _duplicateWindow =
    '<?xml version="1.0" encoding="utf-8"?>\r\n<root><![CDATA[<h3 class="flb"><em>提示信息</em><span><a '
    'href="javascript:;" '
    'class="flbc" onclick="hideWindow(\'rate\');" title="关闭">关闭</a></span></h3>\n<div class="c altw">\n<div '
    'class="alert_error">抱歉，您不能对同一个帖子重复评分<script type="text/javascript" reload="1">if(typeof '
    "errorhandle_rate=='function') {errorhandle_rate('抱歉，您不能对同一个帖子重复评分', {});}</script></div>\n</div>\n"
    '<p class="o pns">\n<button type="button" class="pn pnc" id="closebtn" '
    'onclick="hideWindow(\'rate\');"><strong>确定</strong></button>\n</p>]]></root>';

/// Plays the forum: answers the GET at index `i` with `answers[i]` (the last one again when used up), each after
/// [delay]; [offline] fails the request as without a network instead.
final class _FakeForum implements HttpClientAdapter {
  _FakeForum(this.answers);

  static const offline = 'offline';

  /// Each answer takes this long, as a real one does: a page asking again by itself did so once per answer.
  static const delay = Duration(milliseconds: 50);

  final List<String> answers;
  final gets = <Uri>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final index = gets.length;
    gets.add(options.uri);
    await Future<void>.delayed(delay);
    final body = answers[index < answers.length ? index : answers.length - 1];
    if (body == offline) {
      throw DioException.connectionError(requestOptions: options, reason: offline);
    }
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/xml; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late AppDatabase db;
  late SettingsRepository settings;

  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(useConsoleLogs: false));
  });

  setUp(() async {
    RateWindowCache.clear();
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty);
    await settings.init();
  });

  tearDown(() async {
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  void useForum(_FakeForum forum) => getIt.registerFactory<NetClientProvider>(
    () => NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = forum),
  );

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          scaffoldMessengerKey: snackbarKey,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          const RatePostPage(username: 'Alice', pid: _pid, floor: '2', rateAction: _rateAction),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Open the rate page and let two seconds pass: room for dozens of answers of [_FakeForum.delay].
  Future<void> openAndWait(WidgetTester tester) async {
    await tester.tap(find.text('open'));
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(RatePostPage), findsOneWidget);
  }

  Finder retryButton() => find.byKey(failureRetryKey);

  /// The button of the rate templates, in the app bar.
  IconButton templateButton(WidgetTester tester) =>
      tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.star_rate_outlined));

  testWidgets('offline: one request, the failure with a retry button and no bar; a retry asks once more', (
    tester,
  ) async {
    final forum = _FakeForum([_FakeForum.offline, _window]);
    useForum(forum);
    await pumpApp(tester);
    await openAndWait(tester);

    expect(forum.gets, hasLength(1));
    expect(find.byType(CenteredCircularIndicator), findsNothing);
    expect(retryButton(), findsOneWidget);
    expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(templateButton(tester).onPressed, isNull, reason: 'no window to fill');

    await tester.tap(retryButton());
    await tester.pumpAndSettle();
    expect(forum.gets, hasLength(2));
    expect(retryButton(), findsNothing);
    expect(find.widgetWithText(TextFormField, '天使币'), findsOneWidget);
    expect(templateButton(tester).onPressed, isNotNull);
  });

  testWidgets('an answer that is no rate window: retried only when asked, no bar, nothing after leaving', (
    tester,
  ) async {
    final forum = _FakeForum([_maintenancePage]);
    useForum(forum);
    await pumpApp(tester);
    await openAndWait(tester);

    expect(forum.gets, hasLength(1));
    expect(find.byType(CenteredCircularIndicator), findsNothing);
    expect(retryButton(), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);

    // Failing again: the page tells it, no bar.
    await tester.tap(retryButton());
    await tester.pumpAndSettle();
    expect(forum.gets, hasLength(2));
    expect(retryButton(), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);

    // Nothing was queued behind the page.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(RatePostPage), findsNothing);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 5));
      expect(find.byType(SnackBar), findsNothing);
    }
    expect(forum.gets, hasLength(2));
  });

  testWidgets('a retry the forum refuses right away closes the page, its message shown at once', (tester) async {
    final forum = _FakeForum([_FakeForum.offline, _duplicateWindow]);
    useForum(forum);
    await pumpApp(tester);
    await openAndWait(tester);
    expect(retryButton(), findsOneWidget);

    await tester.tap(retryButton());
    // Each frame until the page is gone: the spinner while the forum answers, never the failure again.
    for (var i = 0; i < 100 && find.byType(RatePostPage).evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(retryButton(), findsNothing);
    }
    expect(find.byType(RatePostPage), findsNothing);
    // Within half a second: not queued behind a bar of the failure before.
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.widgetWithText(SnackBar, '抱歉，您不能对同一个帖子重复评分'), findsOneWidget);
    expect(forum.gets, hasLength(2));
  });

  testWidgets('a failed load leaves the other snack bars on screen', (tester) async {
    useForum(_FakeForum([_FakeForum.offline]));
    await pumpApp(tester);
    // Like the session expiry notice: an action keeps it on screen until the user acts on it.
    snackbarKey.currentState!.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: const Text('session expired'),
        action: SnackBarAction(label: 'view', onPressed: () {}),
      ),
    );
    await tester.pumpAndSettle();

    await openAndWait(tester);
    expect(retryButton(), findsOneWidget);
    expect(find.widgetWithText(SnackBar, 'session expired'), findsOneWidget);
  });
}
