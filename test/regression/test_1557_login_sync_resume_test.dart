// The in-app notification sync around a login. Synthetic data only: a fake forum answers, nothing is sent.
//
// A login pauses the sync while the account in use changes. It was resumed by a listener of the login page only:
// leaving the page while the login was on its way closed the page's bloc before the forum answered, nobody resumed
// the sync, and no notification was fetched until the app restarted. It now resumes once the login ended, whether
// the page is still there or not, and not before: the login still runs after the page went away.
//
// A login waits about 3 seconds for a fetch of the sync in flight. When it is still fetching, nothing is sent, and
// the page now says so (as the account switch does): it used to give up without a word, like a button that did
// nothing.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/authentication/view/login_page.dart';
import 'package:tsdm_client/features/authentication/widgets/login_form.dart';
import 'package:tsdm_client/features/notification/bloc/auto_notification_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

/// The forum's login: its form arrives at once, every login waits until the test [answer]s it.
final class _Forum extends AuthenticationRepository {
  final _logins = <Completer<SyncVoidEither>>[];

  int get pending => _logins.length;

  @override
  AsyncEither<LoginHash> fetchHash() =>
      AsyncEither(() async => right(const LoginHash(formHash: 'XXXXXXXX', loginHash: 'XXXXXXXX')));

  @override
  AsyncVoidEither loginWithPassword(UserCredential credential) => AsyncVoidEither(() {
    final answer = Completer<SyncVoidEither>();
    _logins.add(answer);
    return answer.future;
  });

  /// The forum answers the oldest login on its way: accepted, or refused as a wrong password.
  void answer({required bool accepted}) =>
      _logins.removeAt(0).complete(accepted ? rightVoid() : left(LoginInvalidCredentialException()));
}

final class _Storage extends Fake implements StorageProvider {}

/// The text field labelled [label].
Finder _field(String label) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  /// The login page pushed above a home page, as the app opens it, with [forum] behind it; the auto sync ticking.
  Future<AutoNotificationCubit> pumpLogin(WidgetTester tester, _Forum forum) async {
    final notices = NotificationRepository();
    final sync = AutoNotificationCubit(
      authenticationRepository: forum,
      notificationRepository: notices,
      storageProvider: _Storage(),
    );
    addTearDown(() async {
      sync.stop();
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
            child: MaterialApp(
              scaffoldMessengerKey: snackbarKey,
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () async =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LoginPage())),
                    child: const Text('home'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('home'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginForm), findsOneWidget);
    // Ticking, without a timer of its own: a pause takes it.
    sync.emit(const AutoNoticeStateTicking(total: Duration(hours: 1), remain: Duration(minutes: 59)));
    return sync;
  }

  /// Fill the form and send it with the keyboard's action key.
  Future<void> login(WidgetTester tester) async {
    await tester.enterText(_field(t.loginPage.loginField.username), 'Alice');
    await tester.enterText(_field(t.loginPage.password), 'secret');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
  }

  for (final accepted in [true, false]) {
    testWidgets(
      'the page left while the login was on its way: the sync resumes once the forum '
      '${accepted ? 'accepted' : 'refused'} it',
      (tester) async {
        final forum = _Forum();
        final sync = await pumpLogin(tester, forum);
        await login(tester);
        expect(forum.pending, 1);
        expect(sync.state, isA<AutoNoticeStatePaused>());

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(LoginForm), findsNothing);
        await tester.pump(const Duration(seconds: 2));
        expect(sync.state, isA<AutoNoticeStatePaused>(), reason: 'the login still runs: the sync waits for it');

        forum.answer(accepted: accepted);
        await tester.pump();
        // The timer resumed: its first tick a second later.
        await tester.pump(const Duration(seconds: 1));
        expect(sync.state, isA<AutoNoticeStateTicking>());
        sync.stop();
      },
    );
  }

  for (final accepted in [true, false]) {
    testWidgets('the page still there: the sync resumes once the forum ${accepted ? 'accepted' : 'refused'} it', (
      tester,
    ) async {
      final forum = _Forum();
      final sync = await pumpLogin(tester, forum);
      await login(tester);
      expect(sync.state, isA<AutoNoticeStatePaused>());

      forum.answer(accepted: accepted);
      await tester.pumpAndSettle();
      expect(find.byType(LoginForm), accepted ? findsNothing : findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(sync.state, isA<AutoNoticeStateTicking>());
      // Its timer must not outlive the test.
      sync.stop();
    });
  }

  testWidgets('the sync still fetching after the wait: nothing is sent, and the page says so', (tester) async {
    final forum = _Forum();
    final sync = await pumpLogin(tester, forum);
    sync.emit(AutoNoticeStatePending(DateTime.now()));
    await login(tester);
    await tester.pump(const Duration(seconds: 4));
    // The snack bar slides in.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(forum.pending, 0, reason: 'not sent');
    expect(find.text(t.loginPage.syncBusy).hitTestable(), findsOneWidget);
    expect(find.byType(LoginForm), findsOneWidget, reason: 'the form stays for another try');
    expect(sync.state, isA<AutoNoticeStatePending>(), reason: 'the fetch is left alone');
    // The snack bar goes by itself.
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });
}
