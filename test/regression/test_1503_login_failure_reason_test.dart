// account-4: why a login failed, as the login page tells it. Synthetic data only: a fake forum answers, nothing is
// sent; the site's browser check is a fake web view.
//
// What the member met: a refusal the app does not map (a frozen account, an IP limit) read "Other error" although
// the forum's sentence was in the exception; no network, a timeout, a rate limit and the site's browser check all read
// "Failed to load". The banner under the form went away as soon as the bloc loaded the form again after the refused
// login, so the reason lived only in a snack bar of 4 seconds. Retry only loaded the form again: after one browser
// check was closed, none was shown on its own for 10 minutes and the form was refused the same way.
//
// Pinned here: the forum's own sentence (in the script the member chose), the one-line reason every failed load uses
// for a failed request, the Login* reasons as they were; the refusal kept through the automatic form load and cleared
// by the next login or a form load asked for, a failed form load telling its own reason, one snack bar per failure;
// Retry showing the browser check first where the app has a web view, then loading the form whatever the check came
// to.
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/bloc/authentication_bloc.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/authentication/view/login_page.dart';
import 'package:tsdm_client/features/authentication/widgets/login_form.dart';
import 'package:tsdm_client/features/notification/bloc/auto_notification_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/site_check.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/app_surface.dart';

const _form = LoginHash(formHash: 'XXXXXXXX', loginHash: 'XXXXXXXX');

const _credential = UserCredential(
  loginField: LoginField.username,
  loginFieldValue: 'Alice',
  password: 'secret',
  tsdmVerify: '',
);

/// The forum's sentence for a refusal the app does not map.
const _frozen = '抱歉，您的帐号已被冻结';

AppException _timedOut() => HttpHandshakeFailedException('receive timeout', timedOut: true);

/// The site in front of the forum asking for its browser check instead of the form.
AppException _challenge() => HttpHandshakeFailedException(
  'forbidden',
  statusCode: 403,
  headers: Headers.fromMap({
    'cf-mitigated': ['challenge'],
  }),
);

/// The forum's login: each form load and each login takes the next answer queued for it; a form by default.
final class _Forum extends AuthenticationRepository {
  final forms = <Either<AppException, LoginHash>>[];
  final logins = <SyncVoidEither>[];
  int fetches = 0;

  @override
  AsyncEither<LoginHash> fetchHash() => AsyncEither(() async {
    fetches++;
    return forms.isEmpty ? right(_form) : forms.removeAt(0);
  });

  @override
  AsyncVoidEither loginWithPassword(UserCredential credential) => AsyncVoidEither(() async => logins.removeAt(0));
}

final class _Storage extends Fake implements StorageProvider {}

/// The web view of the tests: counts the checks shown, each ends when the test completes [gate].
final class _WebView {
  int shown = 0;
  final gate = Completer<SiteCheckOutcome>();

  Future<SiteCheckOutcome> solve(Uri page) {
    shown++;
    return gate.future;
  }
}

ChineseConverter _converter(String name) =>
    ChineseConverter.parse(File('assets/text/opencc/$name.txt').readAsStringSync());

/// The text field labelled [label].
Finder _field(String label) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);

/// What the banner under the form says, null without one.
String? _banner(WidgetTester tester) {
  final banner = find.byType(AppNoticeBanner);
  return banner.evaluate().isEmpty ? null : tester.widget<AppNoticeBanner>(banner).message;
}

/// The login / retry button under the form.
FilledButton _button(WidgetTester tester) => tester.widget<FilledButton>(find.byType(FilledButton));

String? _buttonText(WidgetTester tester) =>
    tester.widget<Text>(find.descendant(of: find.byType(FilledButton), matching: find.byType(Text))).data;

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });
  setUp(SiteCheck.reset);
  tearDown(SiteCheck.reset);

  group('the reason as the member reads it', () {
    /// [loginErrorText] of each exception, read in a page shown in [mode].
    Future<List<String>> texts(
      WidgetTester tester,
      List<Object?> exceptions, {
      ChineseDisplayMode mode = ChineseDisplayMode.off,
    }) async {
      late List<String> result;
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: ChineseDisplayHost(
              mode: mode,
              child: Builder(
                builder: (context) {
                  result = [for (final e in exceptions) loginErrorText(context, e)];
                  return const SizedBox();
                },
              ),
            ),
          ),
        ),
      );
      return result;
    }

    testWidgets("a refusal the app does not map: the forum's own sentence, in the script the member chose", (
      tester,
    ) async {
      expect(await texts(tester, [LoginOtherErrorException(_frozen)]), [_frozen]);

      ChineseDisplay.instance.useConverters(s2t: _converter('s2t'), t2s: _converter('t2s'));
      addTearDown(ChineseDisplay.instance.useConverters);
      expect(await texts(tester, [LoginOtherErrorException(_frozen)], mode: ChineseDisplayMode.traditional), [
        '抱歉，您的帳號已被凍結',
      ]);

      // A refusal without words: nothing better than the app's own.
      expect(await texts(tester, [LoginOtherErrorException(''), LoginOtherErrorException('  ')]), [
        t.loginPage.loginResultOtherErrors,
        t.loginPage.loginResultOtherErrors,
      ]);
    });

    testWidgets('a failed request: the one-line reason of every failed load, not "Failed to load"', (tester) async {
      final failure = t.loadState.failure;
      expect(
        await texts(tester, [
          _timedOut(),
          HttpHandshakeFailedException('connection refused', connectionFailed: true),
          HttpHandshakeFailedException('reset', connectionLost: true),
          HttpRequestFailedException(429),
          HttpRequestFailedException(502),
          _challenge(),
        ]),
        [
          failure.timeout.title,
          failure.noNetwork.title,
          failure.connectionLost.title,
          failure.rateLimited.title,
          failure.server.title,
          failure.challenge.title,
        ],
      );
      expect(t.general.failedToLoad, isNot(failure.timeout.title));
    });

    testWidgets('the reasons of the login itself stay as they were; nothing to tell stays "Failed to load"', (
      tester,
    ) async {
      final tr = t.loginPage;
      expect(
        await texts(tester, [
          // Each of these is an unknown failure to the classifier of failed loads: their own text comes first.
          LoginFormHashNotFoundException(),
          LoginInvalidFormHashException(),
          LoginMessageNotFoundException(),
          LoginIncorrectCaptchaException(),
          LoginInvalidCredentialException(),
          LoginIncorrectSecurityQuestionException(),
          LoginAttemptLimitException(),
          LoginUserInfoNotFoundException(),
          LoginUserInfoIncompleteException(),
          null,
        ]),
        [
          tr.hashValueNotFound,
          tr.failedToGetFormHash,
          tr.failedToLoginMessageNodeNotFound,
          tr.loginResultIncorrectCaptcha,
          tr.loginResultIncorrectUsernameOrPassword,
          tr.loginResultIncorrectQuestionOrAnswer,
          tr.loginResultTooManyLoginAttempts,
          tr.loginFailed,
          t.general.failedToLoad,
          t.general.failedToLoad,
        ],
      );
    });
  });

  group('the bloc keeps the refusal through the form it loads again', () {
    late _Forum forum;
    late AuthenticationBloc bloc;
    late List<AuthenticationState> states;
    late StreamSubscription<AuthenticationState> sub;

    setUp(() async {
      forum = _Forum();
      bloc = AuthenticationBloc(authenticationRepository: forum);
      states = [];
      sub = bloc.stream.listen(states.add);
      bloc.add(AuthenticationFetchLoginHashRequested());
      await pumpEventQueue();
      expect(bloc.state.status, AuthenticationStatus.gotHash);
      states.clear();
    });
    tearDown(() async {
      await sub.cancel();
      await bloc.close();
      await forum.dispose();
    });

    List<(AuthenticationStatus, Type?)> seen() => [for (final s in states) (s.status, s.loginException?.runtimeType)];

    test('refused: the form is loaded again and the refusal stays with it; the next login clears it', () async {
      final refusal = LoginOtherErrorException(_frozen);
      forum.logins.add(left(refusal));
      bloc.add(const AuthenticationLoginRequested(_credential));
      await pumpEventQueue();

      expect(seen(), [
        (AuthenticationStatus.loggingIn, null),
        (AuthenticationStatus.failure, LoginOtherErrorException),
        (AuthenticationStatus.fetchingHash, LoginOtherErrorException),
        (AuthenticationStatus.gotHash, LoginOtherErrorException),
      ]);
      expect(bloc.state.loginException, same(refusal));
      expect(bloc.state.loginHash, _form);
      expect(forum.fetches, 2);

      states.clear();
      forum.logins.add(left(LoginInvalidCredentialException()));
      bloc.add(const AuthenticationLoginRequested(_credential));
      await pumpEventQueue();
      expect(seen().first, (AuthenticationStatus.loggingIn, null), reason: 'the next attempt starts clean');
      expect(bloc.state.loginException, isA<LoginInvalidCredentialException>());
    });

    test('a form load asked for clears the refusal', () async {
      forum.logins.add(left(LoginOtherErrorException(_frozen)));
      bloc.add(const AuthenticationLoginRequested(_credential));
      await pumpEventQueue();
      states.clear();

      bloc.add(AuthenticationFetchLoginHashRequested());
      await pumpEventQueue();
      expect(seen(), [(AuthenticationStatus.fetchingHash, null), (AuthenticationStatus.gotHash, null)]);
    });

    test('the form load after the refusal fails: its own reason replaces the refusal', () async {
      forum.logins.add(left(LoginOtherErrorException(_frozen)));
      forum.forms.add(left(_timedOut()));
      bloc.add(const AuthenticationLoginRequested(_credential));
      await pumpEventQueue();

      expect(seen().last, (AuthenticationStatus.failure, HttpHandshakeFailedException));
    });
  });

  group('the login page', () {
    /// The login page with [forum] behind it, as the app opens it.
    Future<void> pumpLogin(WidgetTester tester, _Forum forum) async {
      final notices = NotificationRepository();
      final sync = AutoNotificationCubit(
        authenticationRepository: forum,
        notificationRepository: notices,
        storageProvider: _Storage(),
      );
      addTearDown(() async {
        await sync.close();
        await notices.dispose();
        await forum.dispose();
      });
      await tester.pumpWidget(
        RepositoryProvider<AuthenticationRepository>.value(
          value: forum,
          child: BlocProvider.value(
            value: sync,
            child: TranslationProvider(
              child: MaterialApp(scaffoldMessengerKey: snackbarKey, home: const LoginPage()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LoginForm), findsOneWidget);
    }

    Future<void> tapButton(WidgetTester tester) async {
      final button = find.byType(FilledButton);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    /// Wait until every snack bar shown, and every one queued behind it, is gone.
    Future<void> snackBarsGone(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }
    }

    testWidgets("refused: the forum's sentence stays under a form ready for the next login, one snack bar", (
      tester,
    ) async {
      final forum = _Forum()..logins.add(left(LoginOtherErrorException(_frozen)));
      await pumpLogin(tester, forum);
      expect(_banner(tester), isNull);

      await tester.enterText(_field(t.loginPage.loginField.username), 'Alice');
      await tester.enterText(_field(t.loginPage.password), 'secret');
      await tapButton(tester);

      expect(forum.fetches, 2, reason: 'the form was loaded again after the refusal');
      expect(_banner(tester), _frozen);
      expect(_buttonText(tester), t.loginPage.login, reason: 'not Retry: the form is there');
      expect(_button(tester).onPressed, isNotNull);
      expect(find.widgetWithText(SnackBar, _frozen), findsOneWidget);

      // The bar's 4 seconds are over: none queued behind it.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing, reason: 'one bar for the one failure');
      expect(_banner(tester), _frozen, reason: 'the banner outlives the bar');

      // The next attempt: the old reason goes, the new one is told.
      forum.logins.add(left(LoginInvalidCredentialException()));
      await tapButton(tester);
      expect(_banner(tester), t.loginPage.loginResultIncorrectUsernameOrPassword);
      await snackBarsGone(tester);
    });

    testWidgets('a failed form load: its reason, and Retry loads the form', (tester) async {
      final forum = _Forum()..forms.add(left(_timedOut()));
      await pumpLogin(tester, forum);

      expect(_banner(tester), t.loadState.failure.timeout.title);
      expect(_buttonText(tester), t.general.retry);
      await tapButton(tester);
      expect(forum.fetches, 2);
      expect(_banner(tester), isNull);
      expect(_buttonText(tester), t.loginPage.login);
      await snackBarsGone(tester);
    });

    group('refused by the browser check of the site', () {
      for (final passed in [true, false]) {
        testWidgets(
          passed
              ? 'Retry shows the check first, then loads the form'
              : 'Retry shows the check; not passed, the form is loaded all the same (the site may ask for none '
                    'any more)',
          (tester) async {
            final webView = _WebView();
            SiteCheck.solver = webView.solve;
            final forum = _Forum()..forms.add(left(_challenge()));
            await pumpLogin(tester, forum);
            expect(_banner(tester), t.loadState.failure.challenge.title);
            expect(_buttonText(tester), t.general.retry);

            final button = find.byType(FilledButton);
            await tester.ensureVisible(button);
            await tester.tap(button);
            await tester.pump();
            expect(webView.shown, 1);
            expect(forum.fetches, 1, reason: 'the form waits for the check');

            webView.gate.complete(
              passed
                  ? const SiteCheckOutcome.passed(SiteClearance(cookie: 'CfClear.x', userAgent: 'Web/1'))
                  : const SiteCheckOutcome.notPassed(),
            );
            await tester.pumpAndSettle();
            expect(forum.fetches, 2);
            expect(_buttonText(tester), t.loginPage.login);
            expect(_banner(tester), isNull);
            await snackBarsGone(tester);
          },
        );
      }

      testWidgets('without a web view Retry loads the form at once', (tester) async {
        final forum = _Forum()..forms.add(left(_challenge()));
        await pumpLogin(tester, forum);
        expect(SiteCheck.canPass, isFalse);

        await tapButton(tester);
        expect(forum.fetches, 2);
        expect(_buttonText(tester), t.loginPage.login);
        await snackBarsGone(tester);
      });

      testWidgets('another failure shows no check', (tester) async {
        final webView = _WebView();
        SiteCheck.solver = webView.solve;
        final forum = _Forum()..forms.add(left(_timedOut()));
        await pumpLogin(tester, forum);

        await tapButton(tester);
        expect(webView.shown, 0);
        expect(forum.fetches, 2);
        await snackBarsGone(tester);
      });
    });
  });
}
