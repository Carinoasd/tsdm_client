/// The check-in shortcut of the app icon (Android, iOS) when the stored login of the account in use expired: the login
/// page it opened had an empty form, while every other "log in" of the app fills in the name of the expired account in
/// use (`pushLoginAgain`).
///
/// The form gets that name by the same rule: only the account in use, only when its session is the one found expired;
/// empty for a guest and after a logout. The shortcut takes the expiry from what the storage told its own check-in: at a
/// cold start, when the shortcut is used most, the `SessionExpiryCubit` has not read the storage yet. The name and the
/// uid come from the same account, so the name of another account is never filled in. A login page already on top is
/// not pushed again, and the other shortcuts are unchanged.
///
/// Built on the harness of test_278 (the router of the shortcuts, the check-in that waits for the login check).
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/local_notice/tap.dart';
import 'package:tsdm_client/features/shortcuts/models/app_shortcut.dart';
import 'package:tsdm_client/features/shortcuts/utils/app_shortcut_action.dart';
import 'package:tsdm_client/features/shortcuts/utils/checkin_when_verified.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);
const _bob = UserLoginInfo(username: 'Bob', uid: 1001);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  group('the name in the form', () {
    test('the account in use, whose session the storage told expired: its name', () {
      expect(expiredLoginName(_alice, expiredUid: 1000), 'Alice');
    });

    test('no account in use, or no expiry told (a logout meanwhile): an empty form', () {
      expect(expiredLoginName(null, expiredUid: 1000), isNull);
      expect(expiredLoginName(null, expiredUid: null), isNull);
      expect(expiredLoginName(_alice, expiredUid: null), isNull);
    });

    test('never the name of another account than the expired one', () {
      // The uid checked came from the cookie; the account in use with a known name is the one of the settings.
      expect(expiredLoginName(_bob, expiredUid: 1000), isNull);
      // Another account in use by the time the answer came.
      expect(expiredLoginName(_alice, expiredUid: 1001), isNull);
      // The expired account, its name unknown.
      expect(expiredLoginName(const UserLoginInfo(username: '', uid: 1000), expiredUid: 1000), isNull);
      expect(expiredLoginName(const UserLoginInfo(username: null, uid: 1000), expiredUid: 1000), isNull);
    });
  });

  group('the check-in shortcut on the router', () {
    late GoRouter router;
    late int checkins;

    Future<void> pump(WidgetTester tester) async {
      checkins = 0;
      router = GoRouter(
        initialLocation: ScreenPaths.homepage,
        routes: [
          GoRoute(path: ScreenPaths.homepage, name: ScreenPaths.homepage, builder: (_, _) => const Text('home')),
          GoRoute(
            path: ScreenPaths.login,
            name: ScreenPaths.login,
            builder: (_, state) => Text('login: ${state.uri.queryParameters['username'] ?? '-'}'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
    }

    Future<void> perform(WidgetTester tester, AppShortcutAction action) async {
      performAppShortcut(router, action, hasPopup: false, checkin: () => checkins++);
      await tester.pumpAndSettle();
    }

    testWidgets('an expired account in use: the login form has its name', (tester) async {
      await pump(tester);
      // The check-in waited for the login check: the storage told the session of Alice, the account in use, expired.
      // On the real event loop: the wait ends by cancelling its subscriptions, whose futures the fake one never runs.
      var expired = false;
      final outcome = await tester.runAsync(() async {
        final status = StreamController<AuthStatus>.broadcast();
        final expiredUids = StreamController<Set<int>>.broadcast();
        final answer = startCheckinWhenVerified(
          verified: () => false,
          status: status.stream,
          expired: expiredUids.stream.map((uids) => expired = uids.contains(_alice.uid)),
          start: () => checkins++,
        );
        expiredUids
          ..add({})
          ..add({1000});
        final result = await answer;
        await status.close();
        await expiredUids.close();
        return result;
      });
      expect(outcome, ShortcutCheckinOutcome.notAuthed);
      expect(expired, isTrue);

      // What the watcher opens then.
      await perform(tester, AppShortcutLogin(username: expiredLoginName(_alice, expiredUid: expired ? 1000 : null)));
      expect(routerTopLocation(router), ScreenPaths.login);
      expect(router.state.uri.queryParameters['username'], 'Alice');
      expect(find.text('login: Alice'), findsOneWidget);
      expect(checkins, 0, reason: 'the login page starts no check-in');
    });

    testWidgets('a guest: the login form is empty, as for the other shortcuts that need an account', (tester) async {
      await pump(tester);
      await perform(tester, decideAppShortcut(AppShortcut.checkin, loggedIn: false));
      expect(routerTopLocation(router), ScreenPaths.login);
      expect(router.state.uri.queryParameters, isNot(contains('username')));
      expect(find.text('login: -'), findsOneWidget);
      for (final shortcut in [AppShortcut.checkin, AppShortcut.notice, AppShortcut.favorite]) {
        expect(
          decideAppShortcut(shortcut, loggedIn: false),
          isA<AppShortcutLogin>().having((a) => a.username, 'username', isNull),
          reason: shortcut.id,
        );
      }
    });

    testWidgets('a login page already on top is not pushed again', (tester) async {
      await pump(tester);
      await perform(tester, const AppShortcutLogin(username: 'Alice'));
      await perform(tester, const AppShortcutLogin(username: 'Alice'));
      await perform(tester, const AppShortcutLogin());
      expect(find.text('login: Alice', skipOffstage: false), findsOneWidget);
      expect(find.text('login: -', skipOffstage: false), findsNothing);

      // One page to close: back is the homepage.
      router.pop();
      await tester.pumpAndSettle();
      expect(routerTopLocation(router), ScreenPaths.homepage);
    });
  });

  // The watcher runs on Android and iOS only, whose platform hands it the shortcuts: its wiring is pinned from the
  // source (spaces dropped, a reflow does not matter), the flow above runs what it puts together.
  test('the watcher fills the form from what the storage told its own check-in', () {
    final watcher = File('lib/features/shortcuts/widgets/app_shortcuts_watcher.dart').readAsStringSync();
    final start = watcher.indexOf('Future<void> _checkinWhenVerified()');
    expect(start, isNot(-1));
    final body = watcher.substring(start).replaceAll(RegExp(r'\s'), '');
    expect(body, contains('finaluid=auth.effectiveCurrentUid;'));
    expect(body, contains('watchExpiredSessionUids().map((uids)=>expired=uids.contains(uid))'));
    expect(
      body,
      contains('AppShortcutLogin(username:expiredLoginName(auth.effectiveCurrentUser,expiredUid:expired?uid:null'),
    );
  });
}
