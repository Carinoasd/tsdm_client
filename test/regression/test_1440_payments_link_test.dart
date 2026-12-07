/// The forum's "记录" link of a paid or exchanged thread (`forum.php?mod=misc&action=viewpayments&tid=N`): printed in
/// the first floor by the exchange plugin ("已有 N 人交换 记录"), a tap on it went to the in-app browser although the
/// app has the sales history as a dialog of its own (the "view log" button of a paid thread's price block). The link
/// opens that dialog now, wherever it is tapped.
library;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/purchase/utils/sales_history.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/widgets/custom_alert_dialog.dart';

/// The floating window of the sales history of a thread nobody bought yet (the rows themselves are read in
/// `test_1001`).
const _window =
    '<?xml version="1.0" encoding="utf-8"?>\n<root><![CDATA[<table class="list" cellspacing="0" cellpadding="0">'
    '<thead><tr><th>用户名</th><th>时间</th><th>天使币</th></tr></thead></table>]]></root>';

void main() {
  test('only the sales history link of the forum is one', () {
    expect(salesHistoryTidOfUrl('forum.php?mod=misc&action=viewpayments&tid=1265238'), '1265238');
    expect(salesHistoryTidOfUrl('forum.php?mod=misc&amp;action=viewpayments&amp;tid=42'), '42');
    expect(salesHistoryTidOfUrl('https://www.tsdm39.com/forum.php?mod=misc&action=viewpayments&tid=42'), '42');
    // The floating window's own address is the same page.
    expect(salesHistoryTidOfUrl('forum.php?mod=misc&action=viewpayments&tid=42&infloat=yes&handlekey=pay'), '42');

    for (final other in [
      'forum.php?mod=misc&action=viewpayments',
      'forum.php?mod=misc&action=viewpayments&tid=0',
      'forum.php?mod=misc&action=viewpayments&tid=abc',
      'forum.php?mod=misc&action=viewvote&tid=42',
      'forum.php?mod=viewthread&tid=42',
      'home.php?mod=misc&action=viewpayments&tid=42',
      'https://example.com/forum.php?mod=misc&action=viewpayments&tid=42',
      'javascript:alert(1)',
      '',
    ]) {
      expect(salesHistoryTidOfUrl(other), isNull, reason: other);
    }
  });

  testWidgets('a tap on the link opens the sales history of the app, no browser', (tester) async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    final asked = <Uri>[];
    final net = NetClientProvider.buildNoCookie(
      dio: Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              asked.add(options.uri);
              handler.resolve(Response<String>(requestOptions: options, data: _window, statusCode: 200));
            },
          ),
        ),
      cookie: CookieProvider.buildEmpty(),
    );
    getIt.registerSingleton<NetClientProvider>(net);
    addTearDown(getIt.reset);
    var browser = 0;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: TextButton(
              onPressed: () async => context.dispatchAsUrl('forum.php?mod=misc&action=viewpayments&tid=42'),
              child: const Text('open'),
            ),
          ),
        ),
        for (final path in [ScreenPaths.inAppBrowser, ScreenPaths.openInApp])
          GoRoute(
            path: path,
            name: path,
            builder: (context, state) {
              browser++;
              return const Scaffold(body: Text('browser'));
            },
          ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(TranslationProvider(child: MaterialApp.router(routerConfig: router)));
    await tester.tap(find.text('open'));
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(browser, 0);
    expect(find.byWidgetPredicate((w) => w is CustomAlertDialog), findsOneWidget);
    expect(asked.single.queryParameters['tid'], '42');
    expect(find.text(LocaleSettings.instance.currentTranslations.general.noData), findsOneWidget);
  });
}
