// account-5: logging in again after the login of the account in use expired. Synthetic data only: a fake forum
// answers, nothing is sent.
//
// What the member met: the forum answered the guest page to the account in use, the app recorded its expiry and kept
// the account in use; the "Log in" buttons of a page that needs a login (the forum's pages that ask for one, the task
// center for example), of a poll, of a failure asking for one, of the end of a list and of the guest home opened the
// login form empty, though the app knew which account it was. Back from the login
// page without logging in, a page that needs a login loaded again and put a fresh copy of itself in its place (two
// guest requests and a page transition for nothing).
//
// Pinned here: those buttons fill the form with the name of the account in use when its login expired (the password
// field takes the focus), and leave it empty otherwise (no expired account, another account expired, no expiry known);
// the login page comes back with true after a login, a sign up included; a page that needs a login is loaded again
// and replaced only then.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' show right;
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/authentication/view/login_page.dart';
import 'package:tsdm_client/features/homepage/widgets/guest_home.dart';
import 'package:tsdm_client/features/login_device/login_device_coordinator.dart';
import 'package:tsdm_client/features/login_device/login_device_identity.dart';
import 'package:tsdm_client/features/login_device/widgets/login_device_revoked_watcher.dart';
import 'package:tsdm_client/features/need_login/view/need_login_page.dart';
import 'package:tsdm_client/features/notification/bloc/auto_notification_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/poll/cubit/poll_cubit.dart';
import 'package:tsdm_client/features/poll/repository/poll_repository.dart';
import 'package:tsdm_client/features/session_expiry/cubit/session_expiry_cubit.dart';
import 'package:tsdm_client/features/task_center/cubit/task_center_cubit.dart';
import 'package:tsdm_client/features/task_center/repository/task_center_repository.dart';
import 'package:tsdm_client/features/task_center/view/task_center_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/app_routes.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/widgets/card/poll_card.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/list_footer.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);

/// The forum's login, the account in use being Alice: the form at once, every login accepted.
final class _Forum extends AuthenticationRepository {
  _Forum() : super(user: _alice);

  @override
  AsyncEither<LoginHash> fetchHash() =>
      AsyncEither(() async => right(const LoginHash(formHash: 'XXXXXXXX', loginHash: 'XXXXXXXX')));

  @override
  AsyncVoidEither loginWithPassword(UserCredential credential) => AsyncVoidEither(() async => rightVoid());

  /// The login dropped after this device was logged out of the account: nothing stored to drop here.
  @override
  AsyncVoidEither forgetCurrentUser({int? uid}) => AsyncVoidEither(() async => rightVoid());
}

final class _Storage extends Fake implements StorageProvider {
  final _strings = <String, String>{};

  @override
  Future<String?> getString(String key) async => _strings[key];

  @override
  Future<void> saveString(String key, String value) async => _strings[key] = value;

  @override
  Stream<List<StoredAccount>> allAccountsStream() => Stream.value(const []);
}

/// The text field labelled [label].
Finder _field(String label) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);

Finder get _username => _field(t.loginPage.loginField.username);

String _text(WidgetTester tester, Finder field) => tester.widget<TextField>(field).controller!.text;

bool _focused(WidgetTester tester, Finder field) =>
    tester.widget<EditableText>(find.descendant(of: field, matching: find.byType(EditableText))).focusNode.hasFocus;

/// Pages made at `/page`: replacing the page makes another one.
var _pagesMade = 0;

/// The page under test at `/page`; counts its pages ([_pagesMade]).
class _Page extends StatefulWidget {
  const _Page(this.builder);

  final WidgetBuilder builder;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  void initState() {
    super.initState();
    _pagesMade++;
  }

  @override
  Widget build(BuildContext context) => Scaffold(body: Builder(builder: widget.builder));
}

/// The sign up page: comes back with true, the new account logged in.
class _SignUp extends StatelessWidget {
  const _SignUp();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('signed up')),
  );
}

/// A page of the forum served as to a guest: nobody named, `discuz_uid` 0.
const _guestPage = "<html><head><script>var discuz_uid = '0';</script></head><body></body></html>";

/// [build] over the controller [make] gives once, closed with this widget: the pages and cards take an injected
/// controller as owned by their caller, and building it again would make them load again.
class _Owned<C extends BlocBase<Object?>> extends StatefulWidget {
  const _Owned(this.make, this.build);

  final C Function() make;
  final Widget Function(C controller) build;

  @override
  State<_Owned<C>> createState() => _OwnedState<C>();
}

class _OwnedState<C extends BlocBase<Object?>> extends State<_Owned<C>> {
  late final C _controller = widget.make();

  @override
  void dispose() {
    unawaited(_controller.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.build(_controller);
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });
  setUp(() => _pagesMade = 0);

  /// The app with [page] at `/page`, opened above `/`, the login page of the app and a sign up page. [expired] the
  /// accounts whose login expired; no expiry known at all when null.
  Future<GoRouter> pumpPage(WidgetTester tester, WidgetBuilder page, {Set<int>? expired}) async {
    final forum = _Forum();
    final notices = NotificationRepository();
    final sync = AutoNotificationCubit(
      authenticationRepository: forum,
      notificationRepository: notices,
      storageProvider: _Storage(),
    );
    final expiry = SessionExpiryCubit(storageProvider: _Storage(), currentUid: () => forum.effectiveCurrentUid);
    if (expired != null) {
      expiry.emit(SessionExpiryState(expiredUids: expired));
    }
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('home')),
        ),
        GoRoute(path: '/page', builder: (_, _) => _Page(page)),
        GoRoute(
          path: ScreenPaths.login,
          name: ScreenPaths.login,
          builder: (_, state) => LoginPage(username: state.uri.queryParameters['username']),
        ),
        GoRoute(path: ScreenPaths.register, name: ScreenPaths.register, builder: (_, _) => const _SignUp()),
      ],
    );
    addTearDown(() async {
      router.dispose();
      await sync.close();
      await expiry.close();
      await notices.dispose();
      await forum.dispose();
    });
    final app = TranslationProvider(child: MaterialApp.router(routerConfig: router));
    await tester.pumpWidget(
      RepositoryProvider<AuthenticationRepository>.value(
        value: forum,
        child: BlocProvider.value(
          value: sync,
          child: expired == null ? app : BlocProvider.value(value: expiry, child: app),
        ),
      ),
    );
    await tester.pumpAndSettle();
    unawaited(router.push('/page'));
    await tester.pumpAndSettle();
    expect(_pagesMade, 1);
    return router;
  }

  /// Leave the page: its timers must not outlive the test.
  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  group('the form is filled with the account whose login expired', () {
    final buttons = <String, (WidgetBuilder, Finder Function())>{
      'a page that needs a login': (
        (context) => NeedLoginPage(backUri: GoRouterState.of(context).uri, needPop: true),
        () => find.widgetWithText(FilledButton, t.loginPage.login),
      ),
      'a failure asking to log in': (
        (_) => FailureView(failure: LoadFailure(LoadFailureKind.needLogin), onRetry: () {}),
        () => find.byKey(failureLoginKey),
      ),
      'the end of a list asking to log in': (
        (_) => ListFooter(
          status: ListFooterStatus.failed,
          failure: LoadFailure(LoadFailureKind.needLogin),
          onRetry: () {},
        ),
        () => find.byKey(listFooterLoginKey),
      ),
      'the guest home': (
        (_) => const SingleChildScrollView(child: HomeGuestCard(compact: true)),
        () => find.byKey(const ValueKey('homepage-guest-login')),
      ),
      'a poll the forum served as to a guest': (
        (_) => _Owned(
          () => PollCubit(
            url: 'poll',
            currentUid: () => _alice.uid,
            repository: () => PollRepository(
              getPage: (_) async => File('test/data/poll_guest_x5.html').readAsStringSync(),
              postForm: (_, _) async => '',
            ),
          ),
          (poll) => SingleChildScrollView(child: PollCard('1', controller: poll)),
        ),
        () => find.widgetWithText(TextButton, t.pollVoting.loginRequired),
      ),
      'a page of the forum served as to a guest (the task center)': (
        (_) => _Owned(
          () => TaskCenterCubit(
            currentUid: () => _alice.uid,
            repository: () => TaskCenterRepository(
              getPage: (_) async => _guestPage,
              getWrite: (_) => throw StateError('nothing is sent'),
            ),
          ),
          (tasks) => TaskCenterPage(controller: tasks),
        ),
        () => find.widgetWithText(FilledButton, t.loginPage.login),
      ),
    };

    for (final MapEntry(key: name, value: (page, button)) in buttons.entries) {
      testWidgets('$name: the name of the account in use, the password field focused', (tester) async {
        await pumpPage(tester, page, expired: {1001, 1000});
        await tester.ensureVisible(button());
        await tester.tap(button());
        await tester.pumpAndSettle();

        expect(_text(tester, _username), 'Alice');
        expect(_focused(tester, _field(t.loginPage.password)), isTrue);
        await done(tester);
      });
    }

    for (final (why, expired) in [
      ('nothing expired', <int>{}),
      ('another account expired', {1001}),
      ('no expiry known yet', null),
    ]) {
      testWidgets('$why: an empty form, as for a first login', (tester) async {
        await pumpPage(
          tester,
          (context) => NeedLoginPage(backUri: GoRouterState.of(context).uri, needPop: true),
          expired: expired,
        );
        await tester.tap(find.widgetWithText(FilledButton, t.loginPage.login));
        await tester.pumpAndSettle();

        expect(_text(tester, _username), isEmpty);
        expect(_focused(tester, _username), isTrue);
        await done(tester);
      });
    }
  });

  group('a page that needs a login', () {
    var reloads = 0;
    setUp(() => reloads = 0);

    Widget needLogin(BuildContext context) => NeedLoginPage(
      backUri: GoRouterState.of(context).uri,
      needPop: true,
      popCallback: (_) => reloads++,
    );

    Future<void> openLogin(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(FilledButton, t.loginPage.login));
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);
    }

    testWidgets('left without a login: neither loaded again nor replaced', (tester) async {
      final router = await pumpPage(tester, needLogin, expired: {1000});
      await openLogin(tester);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsNothing);
      expect(router.state.uri.path, '/page');
      expect(reloads, 0);
      expect(_pagesMade, 1, reason: 'the same page, no copy of it');
      await done(tester);
    });

    testWidgets('logged in: loaded again and replaced, once', (tester) async {
      final router = await pumpPage(tester, needLogin, expired: {1000});
      await openLogin(tester);

      await tester.enterText(_username, 'Alice');
      await tester.enterText(_field(t.loginPage.password), 'secret');
      final login = find.widgetWithText(FilledButton, t.loginPage.login);
      await tester.ensureVisible(login);
      await tester.tap(login);
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsNothing);
      expect(router.state.uri.path, '/page');
      expect(reloads, 1);
      expect(_pagesMade, 2);
      await done(tester);
    });

    testWidgets('signed up and logged in: loaded again and replaced, once', (tester) async {
      final router = await pumpPage(tester, needLogin);
      await openLogin(tester);

      final signUp = find.byKey(const ValueKey('login-sign-up'));
      await tester.ensureVisible(signUp);
      await tester.tap(signUp);
      await tester.pumpAndSettle();
      await tester.tap(find.text('signed up'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsNothing);
      expect(router.state.uri.path, '/page');
      expect(reloads, 1);
      expect(_pagesMade, 2);
      await done(tester);
    });
  });

  // Last: the bar opens the login page on the router of the app, which the other tests do not use.
  testWidgets('logged out on another device: Log in on the bar fills the form with the account logged out', (
    tester,
  ) async {
    final forum = _Forum();
    LoginDeviceIdentity.reset();
    final coordinator = LoginDeviceCoordinator(authentication: forum, storage: _Storage(), deviceName: () async => '');
    await coordinator.start();
    addTearDown(() async {
      await coordinator.dispose();
      LoginDeviceIdentity.reset();
      await forum.dispose();
    });
    router.go(ScreenPaths.debugLog);
    await tester.pumpWidget(
      RepositoryProvider<AuthenticationRepository>.value(
        value: forum,
        child: RepositoryProvider.value(
          value: coordinator,
          child: TranslationProvider(
            child: MaterialApp.router(
              routerConfig: router,
              scaffoldMessengerKey: snackbarKey,
              builder: (context, child) => Stack(children: [child!, const LoginDeviceRevokedWatcher()]),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The forum answers that this device was logged out of Alice, the account in use.
    LoginDeviceIdentity.onRevoked!(1000, LoginDeviceIdentity.id!);
    await tester.pumpAndSettle();
    expect(find.text(t.loginDevicesPage.revoked(name: 'Alice')), findsOneWidget);
    await tester.tap(find.widgetWithText(SnackBarAction, t.loginDevicesPage.login));
    await tester.pumpAndSettle();

    expect(_text(tester, _username), 'Alice');
    expect(_focused(tester, _field(t.loginPage.password)), isTrue);
    await done(tester);
  });
}
