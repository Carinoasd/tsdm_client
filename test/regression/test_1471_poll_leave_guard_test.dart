import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/post/repository/poll_create_repository.dart';
import 'package:tsdm_client/features/post/view/poll_create_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';

import 'poll_fixtures.dart';

// Leaving the poll page (the back arrow or the system back) with text typed. The page keeps no draft, so it used to
// drop the title, the post and every choice without a question. Synthetic data only.

/// The poll page opened above a forum page, as the app opens it.
///
/// Form GETs are answered by [forms] in order (the last one repeats); a null answer stays pending on [pendingForm].
final class _Harness {
  _Harness({this.forms = const [pollForm], this.post});

  final List<String? Function()> forms;
  final Future<SyncEither<Response<dynamic>>> Function()? post;
  final pendingForm = Completer<SyncEither<Response<dynamic>>>();
  final auth = StreamController<AuthStatus>.broadcast();
  int uid = 1000;
  int formGets = 0;
  int posts = 0;

  Widget _page() => PollCreatePage(
    fid: '4',
    authChanges: auth.stream,
    repositoryBuilder: (_) => PollCreateRepository.withTransport(
      currentUid: () => uid,
      getPage: (url) {
        if (url.contains('viewthread')) return Future.value(right(pollResponse(pollThread())));
        final html = forms[formGets < forms.length ? formGets : forms.length - 1]();
        formGets++;
        return html == null ? pendingForm.future : Future.value(right(pollResponse(html)));
      },
      sendForm: (_, _) {
        posts++;
        return post?.call() ??
            Future.value(
              right<AppException, Response<dynamic>>(
                pollResponse('', status: 301, location: 'forum.php?mod=viewthread&tid=321'),
              ),
            );
      },
    ),
  );

  Future<void> _host(WidgetTester tester, Widget app) async {
    tester.view
      ..physicalSize = const Size(1000, 3200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(auth.close);
    final authRepository = AuthenticationRepository(user: const UserLoginInfo(uid: 1000, username: 'Alice'));
    addTearDown(authRepository.dispose);
    await LocaleSettings.setLocale(AppLocale.en);
    await tester.pumpWidget(
      RepositoryProvider<AuthenticationRepository>.value(
        value: authRepository,
        child: TranslationProvider(child: app),
      ),
    );
  }

  /// Above the forum page of a plain navigator.
  Future<void> open(WidgetTester tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await _host(
      tester,
      MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('Underlying forum')),
      ),
    );
    unawaited(navigator.currentState!.push<void>(MaterialPageRoute<void>(builder: (_) => _page())));
    await tester.pumpAndSettle();
    expect(find.byType(PollCreatePage), findsOneWidget);
  }

  /// Pushed above the forum page by a router, as the forum page of the app does.
  Future<GoRouter> openInRouter(WidgetTester tester, {required void Function() onLeft}) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('Underlying forum')),
        ),
        GoRoute(path: '/poll', builder: (_, _) => _page()),
      ],
    );
    addTearDown(router.dispose);
    await _host(tester, MaterialApp.router(routerConfig: router));
    unawaited(router.push<void>('/poll').whenComplete(onLeft));
    await tester.pumpAndSettle();
    expect(find.byType(PollCreatePage), findsOneWidget);
    return router;
  }
}

Finder _field(String label) => find.widgetWithText(TextField, label);

/// `FilledButton.icon` builds a subclass, so match by predicate; the app bar title has the same text.
final Finder _createButton = find.ancestor(
  of: find.text('Create poll'),
  matching: find.byWidgetPredicate((widget) => widget is FilledButton),
);

final Finder _leaveDialog = find.text('Leave the editor?');
final Finder _discard = find.byKey(const ValueKey('leave-edit-discard'));
final Finder _keepEditing = find.byKey(const ValueKey('leave-edit-keep'));

Future<void> _fill(WidgetTester tester, {int choices = 2}) async {
  await tester.enterText(_field('Subject'), 'Synthetic poll');
  const texts = ['Alpha', 'Beta', 'Gamma'];
  for (var i = 0; i < choices; i++) {
    await tester.enterText(_field('Choice ${i + 1}'), texts[i]);
  }
  await tester.pump();
}

/// The system back (button or gesture).
Future<void> _systemBack(WidgetTester tester, {bool settle = true}) async {
  await tester.binding.handlePopRoute();
  await (settle ? tester.pumpAndSettle() : tester.pump());
}

void _expectLeft() {
  expect(find.byType(PollCreatePage), findsNothing);
  expect(find.text('Underlying forum'), findsOneWidget);
}

void main() {
  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  testWidgets('back with a title and a choice typed asks first: keep editing stays, discard leaves', (tester) async {
    final page = _Harness();
    await page.open(tester);
    await tester.enterText(_field('Subject'), 'Synthetic poll');
    await tester.enterText(_field('Choice 1'), 'Alpha');
    await tester.pump();

    // The arrow of the app bar.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(_leaveDialog, findsOneWidget, reason: 'used to leave at once, dropping what was typed');
    expect(_discard, findsOneWidget);
    expect(find.byKey(const ValueKey('leave-edit-save-draft')), findsNothing, reason: 'the page keeps no draft');
    expect(find.byType(PollCreatePage), findsOneWidget);

    await tester.tap(_keepEditing);
    await tester.pumpAndSettle();
    expect(_leaveDialog, findsNothing);
    expect(find.byType(PollCreatePage), findsOneWidget);
    expect(find.text('Synthetic poll'), findsOneWidget, reason: 'the title stays');
    expect(find.text('Alpha'), findsOneWidget, reason: 'the choice stays');

    // The system back asks the same; dismissing the dialog keeps editing.
    await _systemBack(tester);
    expect(_leaveDialog, findsOneWidget);
    await _systemBack(tester);
    expect(_leaveDialog, findsNothing);
    expect(find.text('Synthetic poll'), findsOneWidget);

    await _systemBack(tester);
    await tester.tap(_discard);
    await tester.pumpAndSettle();
    _expectLeft();
    expect(page.posts, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('under a router: back asks, discard leaves to the page below', (tester) async {
    final page = _Harness();
    var left = false;
    final router = await page.openInRouter(tester, onLeft: () => left = true);
    await _fill(tester);

    await _systemBack(tester);
    expect(_leaveDialog, findsOneWidget);
    expect(find.byType(PollCreatePage), findsOneWidget);
    await tester.tap(_keepEditing);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic poll'), findsOneWidget);
    expect(left, isFalse);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(_discard);
    await tester.pumpAndSettle();
    _expectLeft();
    expect(left, isTrue, reason: 'the router was told, its push is over');
    expect(router.canPop(), isFalse);
    expect(page.posts, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the post alone, or one choice alone, is asked about too', (tester) async {
    final page = _Harness();
    await page.open(tester);
    await tester.enterText(_field('Body (optional)'), 'Synthetic body');
    await tester.pump();
    await _systemBack(tester);
    expect(_leaveDialog, findsOneWidget);
    await tester.tap(_keepEditing);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic body'), findsOneWidget);

    // Emptied again, with a choice typed in the last row instead.
    await tester.enterText(_field('Body (optional)'), '');
    await tester.enterText(_field('Choice 3'), 'Gamma');
    await tester.pump();
    await _systemBack(tester);
    expect(_leaveDialog, findsOneWidget);
    await tester.tap(_keepEditing);
    await tester.pumpAndSettle();

    // The row removed, its text with it: nothing is left to ask about.
    await tester.tap(find.byTooltip('Remove this choice').last);
    await tester.pump();
    expect(find.text('Gamma'), findsNothing);
    await _systemBack(tester);
    expect(_leaveDialog, findsNothing);
    _expectLeft();
    expect(tester.takeException(), isNull);
  });

  testWidgets('nothing typed leaves at once', (tester) async {
    final page = _Harness();
    await page.open(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(_leaveDialog, findsNothing);
    _expectLeft();
    expect(page.posts, 0);
  });

  testWidgets('text typed and emptied again, or only spaces, leaves at once', (tester) async {
    final page = _Harness();
    await page.open(tester);
    await _fill(tester);
    await tester.enterText(_field('Subject'), '');
    await tester.enterText(_field('Choice 1'), '');
    await tester.enterText(_field('Choice 2'), '  ');
    await tester.enterText(_field('Body (optional)'), ' ');
    // Only settings changed: not text the member typed for the thread.
    await tester.enterText(_field('Duration (days)'), '7');
    await tester.pump();
    await _systemBack(tester);
    expect(_leaveDialog, findsNothing);
    _expectLeft();
  });

  testWidgets('back in the confirmation returns to the form, which then asks', (tester) async {
    final page = _Harness();
    await page.open(tester);
    await _fill(tester);
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm poll'), findsOneWidget);

    await _systemBack(tester);
    expect(find.byType(PollCreatePage), findsOneWidget, reason: 'used to leave the page with everything typed');
    expect(find.text('Confirm poll'), findsNothing);
    expect(_leaveDialog, findsNothing);
    expect(find.text('Synthetic poll'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);

    // The arrow of the app bar does the same.
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Confirm poll'), findsNothing);
    expect(find.text('Alpha'), findsOneWidget);

    await _systemBack(tester);
    expect(_leaveDialog, findsOneWidget);
    expect(page.posts, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving while the fresh check is pending still leaves and posts nothing', (tester) async {
    final page = _Harness(forms: [pollForm, () => null]);
    await page.open(tester);
    await _fill(tester);
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    await tester.tap(_createButton);
    await tester.pump();
    expect(page.formGets, 2, reason: 'The fresh form check is pending.');

    await _systemBack(tester, settle: false);
    expect(_leaveDialog, findsNothing);
    page.pendingForm.complete(right(pollResponse(pollForm())));
    await tester.pumpAndSettle();
    _expectLeft();
    expect(page.posts, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('back while the POST is out still stays, without a question', (tester) async {
    final pending = Completer<SyncEither<Response<dynamic>>>();
    final page = _Harness(post: () => pending.future);
    await page.open(tester);
    await _fill(tester);
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    await tester.tap(_createButton);
    await tester.pump();
    await tester.pump();
    expect(page.posts, 1);

    await _systemBack(tester, settle: false);
    expect(find.byType(PollCreatePage), findsOneWidget);
    expect(find.text('Confirm poll'), findsOneWidget);
    expect(_leaveDialog, findsNothing);

    pending.complete(right(pollResponse('', status: 301, location: 'forum.php?mod=viewthread&tid=321')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Poll published'), findsOneWidget);
    expect(page.posts, 1);
    // Posted: nothing is left to lose.
    await _systemBack(tester);
    expect(_leaveDialog, findsNothing);
    _expectLeft();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the form shown again after a refusal asks too', (tester) async {
    final page = _Harness(post: () async => right(pollResponse(pollMessage('Synthetic refusal', cls: 'alert_error'))));
    await page.open(tester);
    await _fill(tester);
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    await tester.tap(_createButton);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic refusal'), findsOneWidget);

    await _systemBack(tester);
    expect(_leaveDialog, findsOneWidget);
    await tester.tap(_keepEditing);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic poll'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(page.posts, 1);
  });

  testWidgets('the form shown again after the fresh check stopped asks too', (tester) async {
    final page = _Harness(
      forms: [
        pollForm,
        () => pollForm(maxOptionsScript: "var maxoptions = parseInt('2');"),
      ],
    );
    await page.open(tester);
    await _fill(tester, choices: 3);
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    await tester.tap(_createButton);
    await tester.pumpAndSettle();
    expect(find.text('Nothing was sent'), findsOneWidget);
    expect(page.posts, 0);

    await _systemBack(tester);
    expect(_leaveDialog, findsOneWidget);
    await tester.tap(_discard);
    await tester.pumpAndSettle();
    _expectLeft();
    expect(page.posts, 0);
  });

  testWidgets('after an account change emptied the page, back leaves at once', (tester) async {
    final page = _Harness();
    await page.open(tester);
    await _fill(tester);
    page
      ..uid = 1001
      ..auth.add(const AuthStatusAuthed(UserLoginInfo(uid: 1001, username: 'Bob')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Your account changed'), findsOneWidget);

    await _systemBack(tester);
    expect(_leaveDialog, findsNothing);
    _expectLeft();
    expect(page.posts, 0);
  });
}
