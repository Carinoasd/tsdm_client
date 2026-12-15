// account-3: the login form, the system password manager and the keyboard's action key. Synthetic data only: a fake
// forum answers, nothing is sent.
//
// The account and password fields carried no autofill hints and were no autofill group: the password manager of the
// phone neither filled a saved login nor offered to save a new one. The action key (Enter on a desktop) in the
// password, captcha and answer fields only took the focus away: the Login button had to be tapped. UID and Email kept
// the text keyboard.
//
// On Android and iOS the account and the password are now one autofill context, offered for saving only once the
// forum accepted the login: a refused password, or one edited while the login was on its way, never is, and leaving
// the page drops the context. The desktop engines do not implement the autofill calls (each one would be an uncaught
// error there): the desktop form has no autofill context and makes none of them. The action key logs in everywhere,
// never while a login is on its way or the form loads.
import 'dart:async';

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
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

/// The forum's login: its form arrives once [form] completes (at once without it), with a captcha when [captcha];
/// every login waits until the test [answer]s it.
final class _Forum extends AuthenticationRepository {
  _Forum({this.captcha = false, this.form});

  final bool captcha;
  final Completer<void>? form;
  final _logins = <Completer<SyncVoidEither>>[];

  /// Logins on their way to the forum.
  int get pending => _logins.length;

  @override
  AsyncEither<LoginHash> fetchHash() => AsyncEither(() async {
    await form?.future;
    return right(LoginHash(formHash: 'XXXXXXXX', loginHash: 'XXXXXXXX', secCodeHash: captcha ? 'XXXXXXXX' : null));
  });

  /// No image: the field beside it is what is checked here.
  @override
  AsyncEither<Response<dynamic>> fetchCaptchaImage() => AsyncEither(() async => left(LoginFormHashNotFoundException()));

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

/// Every login the form asks the authentication bloc for, whether the bloc acts on it or drops it.
final class _Requests extends BlocObserver {
  final credentials = <UserCredential>[];

  @override
  void onEvent(Bloc<dynamic, dynamic> bloc, Object? event) {
    super.onEvent(bloc, event);
    if (event is AuthenticationLoginRequested) {
      credentials.add(event.userCredential);
    }
  }
}

/// The text field labelled [label].
Finder _field(String label) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);

Finder get _username => _field(t.loginPage.loginField.username);

Finder get _password => _field(t.loginPage.password);

/// Whether [field] is inside an autofill group.
bool _grouped(Finder field) => find.ancestor(of: field, matching: find.byType(AutofillGroup)).evaluate().isNotEmpty;

bool _focused(WidgetTester tester, Finder field) =>
    tester.widget<EditableText>(find.descendant(of: field, matching: find.byType(EditableText))).focusNode.hasFocus;

/// The hints of each field of the autofill context the keyboard was last attached with; empty when it had none.
List<Object?> _contextHints(WidgetTester tester) => [
  for (final field in tester.testTextInput.setClientArgs?['fields'] as List<Object?>? ?? const <Object?>[])
    ((field! as Map<String, Object?>)['autofill']! as Map<String, Object?>)['hints'],
];

/// The keyboard the platform was last asked for.
Object? _keyboard(WidgetTester tester) =>
    (tester.testTextInput.setClientArgs!['inputType']! as Map<String, Object?>)['name'];

/// How each autofill context ended, in order: true offered it to the password manager for saving, false dropped it.
List<Object?> _contextEnds(WidgetTester tester) => [
  for (final call in tester.testTextInput.log)
    if (call.method == 'TextInput.finishAutofillContext') call.arguments,
];

void main() {
  final requests = _Requests();
  late BlocObserver observer;
  const phones = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
    observer = Bloc.observer;
    Bloc.observer = requests;
  });
  tearDownAll(() => Bloc.observer = observer);
  setUp(requests.credentials.clear);

  /// The login page pushed above a home page, as the app opens it, with [forum] behind it. Returns the auto sync, which
  /// a login waits for while it fetches.
  Future<AutoNotificationCubit> pumpLogin(WidgetTester tester, _Forum forum) async {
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
            child: MaterialApp(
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
    // Not settled: while the form loads, the Login button spins until the test lets the form arrive.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LoginForm), findsOneWidget);
    return sync;
  }

  /// The action key of the keyboard in the focused field; Enter sends the same on a desktop.
  Future<void> press(WidgetTester tester, TextInputAction action) async {
    await tester.testTextInput.receiveAction(action);
    await tester.pump();
  }

  testWidgets('the account and the password are one autofill context; UID and Email change hint and keyboard', (
    tester,
  ) async {
    await pumpLogin(tester, _Forum());
    final username = tester.widget<TextField>(_username);
    expect(username.autofillHints, [AutofillHints.username]);
    expect(username.keyboardType, TextInputType.text);
    expect(username.textInputAction, TextInputAction.next);
    expect(tester.widget<TextField>(_password).autofillHints, [AutofillHints.password]);
    expect(_grouped(_username), isTrue);
    expect(_grouped(_password), isTrue);
    // What the platform gets when the password field opens the keyboard: both fields, one context.
    await tester.showKeyboard(_password);
    expect(
      _contextHints(tester),
      unorderedEquals([
        [AutofillHints.username],
        [AutofillHints.password],
      ]),
    );

    await tester.tap(find.widgetWithText(ChoiceChip, t.loginPage.loginField.email));
    await tester.pump();
    final email = tester.widget<TextField>(_field(t.loginPage.loginField.email));
    expect(email.autofillHints, [AutofillHints.email]);
    expect(email.keyboardType, TextInputType.emailAddress);
    expect(_keyboard(tester), 'TextInputType.emailAddress', reason: 'the chip sends the focus back to the field');
    await tester.showKeyboard(_password);
    expect(
      _contextHints(tester),
      unorderedEquals([
        [AutofillHints.email],
        [AutofillHints.password],
      ]),
    );

    // The UID is the forum's number for the account: a password manager has nothing to fill there.
    await tester.tap(find.widgetWithText(ChoiceChip, t.loginPage.loginField.uid));
    await tester.pump();
    final uid = tester.widget<TextField>(_field(t.loginPage.loginField.uid));
    expect(uid.autofillHints, isNull);
    expect(uid.keyboardType, TextInputType.number);
    expect(_keyboard(tester), 'TextInputType.number');
    await tester.showKeyboard(_password);
    expect(_contextHints(tester), [
      [AutofillHints.password],
    ]);
  }, variant: phones);

  testWidgets('the action key: from the account to the password, then one login, none while the form loads or a '
      'login is on its way', (tester) async {
    final form = Completer<void>();
    final forum = _Forum(form: form);
    await pumpLogin(tester, forum);

    // The form is still loading: the Login button spins, and the key sends nothing either.
    await tester.enterText(_username, 'Alice');
    await tester.enterText(_password, 'secret');
    await press(tester, TextInputAction.done);
    expect(requests.credentials, isEmpty);

    form.complete();
    await tester.pumpAndSettle();
    await tester.showKeyboard(_username);
    expect(tester.testTextInput.setClientArgs!['inputAction'], TextInputAction.next.toString());
    await press(tester, TextInputAction.next);
    expect(_focused(tester, _password), isTrue, reason: 'the account field hands on to the password');
    expect(requests.credentials, isEmpty);

    // No password: the form says so, nothing is sent.
    await tester.enterText(_password, '');
    await press(tester, TextInputAction.done);
    expect(find.text(t.loginPage.passwordEmpty), findsOneWidget);
    expect(requests.credentials, isEmpty);

    await tester.enterText(_password, 'secret');
    await press(tester, TextInputAction.done);
    expect(requests.credentials.map((c) => (c.loginField, c.loginFieldValue, c.password)), [
      (LoginField.username, 'Alice', 'secret'),
    ]);
    expect(forum.pending, 1);

    // The login is on its way: the Login button spins, and the key sends nothing.
    await tester.showKeyboard(_password);
    await press(tester, TextInputAction.done);
    expect(requests.credentials, hasLength(1));

    // Refused: the form is loaded again, and the key logs in again.
    forum.answer(accepted: false);
    await tester.pumpAndSettle();
    await tester.showKeyboard(_password);
    await press(tester, TextInputAction.done);
    expect(requests.credentials, hasLength(2));
    forum.answer(accepted: false);
    await tester.pumpAndSettle();
  });

  testWidgets('the captcha and the answer: left to the user, and the action key logs in from both', (tester) async {
    final forum = _Forum(captcha: true);
    await pumpLogin(tester, forum);
    final captcha = _field(t.loginPage.verifyCode);
    final answer = _field(t.loginPage.answer);
    for (final field in [captcha, answer]) {
      expect(tester.widget<TextField>(field).autofillHints, isNull);
      expect(_grouped(field), isFalse);
    }

    final question = find.byType(DropdownButton<int>);
    await tester.ensureVisible(question);
    await tester.tap(question);
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.adminTools.questions.q1).last);
    await tester.pumpAndSettle();
    await tester.enterText(_username, 'Alice');
    await tester.enterText(_password, 'secret');
    await tester.enterText(answer, 'blue');
    await tester.enterText(captcha, 'abcd');
    expect(tester.testTextInput.setClientArgs!['autofill'], isNull, reason: 'no autofill for the captcha');
    expect(_contextHints(tester), isEmpty);
    await press(tester, TextInputAction.done);
    expect(requests.credentials.single.tsdmVerify, 'abcd');
    expect(requests.credentials.single.securityQuestion?.answer, 'blue');

    // Refused: the captcha is cleared, a new one typed, then the key in the answer field logs in.
    forum.answer(accepted: false);
    await tester.pumpAndSettle();
    await tester.enterText(captcha, 'efgh');
    await tester.showKeyboard(answer);
    await press(tester, TextInputAction.done);
    expect(requests.credentials, hasLength(2));
    expect(requests.credentials.last.tsdmVerify, 'efgh');
    forum.answer(accepted: false);
    await tester.pumpAndSettle();
    // The captcha image can be reloaded again only after a few seconds: let that wait end.
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a refused login is never offered for saving; leaving the page drops the context', (tester) async {
    final forum = _Forum();
    await pumpLogin(tester, forum);
    await tester.enterText(_username, 'Alice');
    await tester.enterText(_password, 'wrong');
    await press(tester, TextInputAction.done);
    forum.answer(accepted: false);
    await tester.pumpAndSettle();
    expect(find.byType(LoginForm), findsOneWidget, reason: 'the form stays for another try');
    expect(_contextEnds(tester), isEmpty);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(LoginForm), findsNothing);
    expect(_contextEnds(tester), [false]);
  }, variant: phones);

  for (final edited in [false, true]) {
    testWidgets(
      edited
          ? 'a password edited while the login was on its way is dropped, not offered'
          : 'an accepted login is offered for saving, once, before the page goes',
      (tester) async {
        final forum = _Forum();
        await pumpLogin(tester, forum);
        await tester.enterText(_username, 'Alice');
        await tester.enterText(_password, 'secret');
        await press(tester, TextInputAction.done);
        if (edited) {
          // The forum checks 'secret'; what the field holds now was never checked.
          await tester.enterText(_password, 'secret2');
        }
        expect(_contextEnds(tester), isEmpty, reason: 'nothing before the forum answers');

        forum.answer(accepted: true);
        await tester.pumpAndSettle();
        expect(find.byType(LoginForm), findsNothing, reason: 'the page went back');
        // The group drops its context when the page goes: after a commit there is nothing left to drop.
        expect(_contextEnds(tester), [!edited, false]);
      },
      variant: phones,
    );
  }

  // A login waits for a fetch of the auto sync before it is sent (a try every 300 ms), and the key stays live
  // meanwhile, as the button does: a second login, with the password changed, can wait beside the first one. The bloc
  // acts on whichever is sent first and drops the other; only the one it acted on may be offered for saving.
  for (final secondSentFirst in [false, true]) {
    testWidgets(
      secondSentFirst
          ? 'two logins waited for the auto sync, the second was sent: its password is offered'
          : 'two logins waited for the auto sync, the first was sent: the second password, never checked, is not '
                'offered',
      (tester) async {
        final forum = _Forum();
        final sync = await pumpLogin(tester, forum);
        await tester.enterText(_username, 'Alice');
        await tester.enterText(_password, 'secret');
        sync.emit(AutoNoticeStatePending(DateTime.now()));
        await press(tester, TextInputAction.done);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.enterText(_password, 'secret2');
        await press(tester, TextInputAction.done);
        if (secondSentFirst) {
          // The first one tries again at 300 ms and finds the fetch still running; the second one tries at 400 ms.
          await tester.pump(const Duration(milliseconds: 250));
        }
        sync.emit(const AutoNoticeStateTicking(total: Duration(hours: 1), remain: Duration(minutes: 59)));
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          requests.credentials.map((c) => c.password),
          secondSentFirst ? ['secret2', 'secret'] : ['secret', 'secret2'],
        );
        expect(forum.pending, 1, reason: 'the bloc dropped the later one');

        forum.answer(accepted: true);
        await tester.pumpAndSettle();
        expect(find.byType(LoginForm), findsNothing, reason: 'the page went back');
        // The field holds 'secret2': offered only when that is what the forum accepted.
        expect(_contextEnds(tester), [secondSentFirst, false]);
        // The login resumed the auto sync it paused: its timer must not outlive the test.
        sync.stop();
      },
      variant: phones,
    );
  }

  testWidgets(
    'desktop: no autofill context, none of the calls its engine lacks; the action key logs in',
    (
      tester,
    ) async {
      final forum = _Forum();
      await pumpLogin(tester, forum);
      expect(find.byType(AutofillGroup), findsNothing);
      await tester.enterText(_username, 'Alice');
      await tester.enterText(_password, 'secret');
      await press(tester, TextInputAction.done);
      expect(requests.credentials, hasLength(1));

      forum.answer(accepted: true);
      await tester.pumpAndSettle();
      expect(find.byType(LoginForm), findsNothing, reason: 'the page went back');
      expect(_contextEnds(tester), isEmpty);
    },
    variant: TargetPlatformVariant.desktop(),
  );
}
