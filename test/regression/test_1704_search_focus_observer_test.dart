/// A search field of a list page does not take the on-screen keyboard back when the member returns to the list:
///
/// - [SearchFocusObserver] takes the focus off a field marked [PageSearchField] when a page or a dialog is pushed
///   over it, so the way back finds no field to hand the focus to; the keyboard stays down.
/// - A navigator built anew while a marked field has the focus: the observer does not look the field up through a
///   widget tree being taken down.
/// - An unmarked field gets the focus back (the framework's behaviour the marker is there to change), and so does a
///   button that had the focus (a keyboard user comes back to where they were).
/// - The mark adds nothing a member meets: a screen reader sees the marked field as an unmarked one, and Tab makes
///   no extra stop for it.
/// - [ListFilterAppBar] (favourites, read later, floor bookmarks, visit history, offline copies): the field gives its
///   focus up, the words typed and the filter stay.
/// - The app's router holds the observer, and hands it to the navigators of its tabs: a sheet a tab page opens on
///   its tab's navigator releases the field too.
library;

import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/app_routes.dart' as app;
import 'package:tsdm_client/routes/search_focus_observer.dart';
import 'package:tsdm_client/widgets/list_filter.dart';

const Key _marked = ValueKey('marked-field');
const Key _plain = ValueKey('plain-field');
const Key _button = ValueKey('a-button');

/// The node of the [EditableText] under [field]: the field's own focus, not the `Focus` widget around it.
FocusNode _nodeOf(WidgetTester tester, Finder field) =>
    tester.widget<EditableText>(find.descendant(of: field, matching: find.byType(EditableText))).focusNode;

/// A page with a marked field, an unmarked one and a button, under a navigator the observer watches.
Future<GlobalKey<NavigatorState>> _pumpPage(WidgetTester tester) async {
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navigator,
      navigatorObservers: [SearchFocusObserver()],
      home: Scaffold(
        body: Column(
          children: [
            const PageSearchField(child: TextField(key: _marked)),
            const TextField(key: _plain),
            TextButton(key: _button, onPressed: () {}, child: const Text('button')),
          ],
        ),
      ),
    ),
  );
  return navigator;
}

Future<void> _pushAndPop(WidgetTester tester, GlobalKey<NavigatorState> navigator) async {
  unawaited(
    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('another page'))),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.text('another page'), findsOneWidget);
  navigator.currentState!.pop();
  await tester.pumpAndSettle();
}

void main() {
  group('SearchFocusObserver', () {
    testWidgets('a marked field: no focus and no keyboard after a page was opened and closed over it', (tester) async {
      final navigator = await _pumpPage(tester);
      await tester.tap(find.byKey(_marked));
      await tester.pump();
      expect(_nodeOf(tester, find.byKey(_marked)).hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);

      await _pushAndPop(tester, navigator);
      expect(_nodeOf(tester, find.byKey(_marked)).hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('the same with a dialog', (tester) async {
      final navigator = await _pumpPage(tester);
      await tester.tap(find.byKey(_marked));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);

      unawaited(
        showDialog<void>(
          context: navigator.currentContext!,
          builder: (_) => const AlertDialog(content: Text('a dialog')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('a dialog'), findsOneWidget);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(_nodeOf(tester, find.byKey(_marked)).hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('an unmarked field gets the focus back, as the framework does', (tester) async {
      final navigator = await _pumpPage(tester);
      await tester.tap(find.byKey(_plain));
      await tester.pump();
      expect(_nodeOf(tester, find.byKey(_plain)).hasFocus, isTrue);

      await _pushAndPop(tester, navigator);
      expect(_nodeOf(tester, find.byKey(_plain)).hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    });

    testWidgets('a marked field on the page, the focus on a button: the button has it again after the way back', (
      tester,
    ) async {
      final navigator = await _pumpPage(tester);
      final button = Focus.of(tester.element(find.text('button')))..requestFocus();
      await tester.pump();
      expect(button.hasFocus, isTrue);

      await _pushAndPop(tester, navigator);
      expect(button.hasFocus, isTrue);
      expect(_nodeOf(tester, find.byKey(_marked)).hasFocus, isFalse);
    });
  });

  testWidgets('a navigator built anew while a marked field has the focus: nothing breaks', (tester) async {
    await _pumpPage(tester);
    await tester.tap(find.byKey(_marked));
    await tester.pump();
    // Another app root: its navigator tells its observers of its first route while the field that had the focus is
    // being taken down.
    await tester.pumpWidget(
      MaterialApp(key: UniqueKey(), navigatorObservers: [SearchFocusObserver()], home: const Text('another app')),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('another app'), findsOneWidget);
  });

  group('the mark itself is invisible', () {
    /// A button, a field (marked or not) with a hint, and another button.
    Future<void> pumpRow(WidgetTester tester, {required bool marked}) async {
      const field = TextField(
        key: _marked,
        decoration: InputDecoration(hintText: 'Search here'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextButton(key: const ValueKey('before'), onPressed: () {}, child: const Text('before')),
                if (marked) const PageSearchField(child: field) else field,
                TextButton(key: const ValueKey('after'), onPressed: () {}, child: const Text('after')),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets('a screen reader sees a marked field as it sees an unmarked one', (tester) async {
      final semantics = tester.ensureSemantics();
      Future<SemanticsData> focusedField({required bool marked}) async {
        await pumpRow(tester, marked: marked);
        await tester.tap(find.byKey(_marked));
        await tester.pump();
        // The node a screen reader lands on: the nearest one above the editable text.
        return tester.getSemantics(find.byType(EditableText)).getSemanticsData();
      }

      final unmarked = await focusedField(marked: false);
      final marked = await focusedField(marked: true);
      expect(marked.flagsCollection.isTextField, isTrue);
      expect(marked.flagsCollection.isFocused, Tristate.isTrue);
      expect('${marked.label}${marked.hint}', contains('Search here'));
      expect(marked, unmarked);
      semantics.dispose();
    });

    testWidgets('Tab goes from the control before a marked field to the field, then to the control after it', (
      tester,
    ) async {
      await pumpRow(tester, marked: true);
      final before = Focus.of(tester.element(find.text('before')))..requestFocus();
      await tester.pump();
      expect(before.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(_nodeOf(tester, find.byKey(_marked))));

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(Focus.of(tester.element(find.text('after')))));
    });
  });

  group('ListFilterAppBar', () {
    setUpAll(() async => LocaleSettings.setLocale(AppLocale.en));

    testWidgets('a page opened from the list and closed: the field lets go, the words and the filter stay', (
      tester,
    ) async {
      final navigator = GlobalKey<NavigatorState>();
      final filter = ListFilterController();
      addTearDown(filter.dispose);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            navigatorKey: navigator,
            navigatorObservers: [SearchFocusObserver()],
            home: ListenableBuilder(
              listenable: filter,
              builder: (context, _) => Scaffold(
                appBar: ListFilterAppBar(controller: filter, title: 'Favourites'),
                body: ListView(
                  children: [
                    for (final name in ['Alice', 'Bob', 'Carol'])
                      if (filter.matches([name])) ListTile(title: Text(name)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('list-filter-open')));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('list-filter-field'));
      expect(_nodeOf(tester, field).hasFocus, isTrue, reason: 'the field opens with the focus');
      await tester.enterText(field, 'bob');
      await tester.pumpAndSettle();
      expect(find.text('Alice'), findsNothing);
      expect(tester.testTextInput.isVisible, isTrue);

      await _pushAndPop(tester, navigator);
      expect(_nodeOf(tester, field).hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(filter.open, isTrue);
      expect(filter.query, 'bob');
      expect(filter.text.text, 'bob');
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('Alice'), findsNothing);
    });
  });

  group('the app', () {
    test("the router holds the observer, and gives the root observers to its tabs' navigators", () {
      expect(app.router.observers, contains(isA<SearchFocusObserver>()));
      final shells = app.router.configuration.routes.whereType<StatefulShellRoute>().toList();
      expect(shells, hasLength(1));
      // go_router adds the root observers to each branch's navigator unless this is turned off.
      expect(shells.single.notifyRootObserver, isTrue);
    });

    testWidgets("a sheet opened on a tab's navigator releases the tab page's field", (tester) async {
      final router = GoRouter(
        observers: [SearchFocusObserver()],
        initialLocation: '/tab',
        routes: [
          StatefulShellRoute.indexedStack(
            builder: (context, state, shell) => Scaffold(body: shell),
            branches: [
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/tab',
                    builder: (context, _) => Scaffold(
                      body: Column(
                        children: [
                          const PageSearchField(child: TextField(key: _marked)),
                          Builder(
                            builder: (context) => TextButton(
                              key: _button,
                              onPressed: () => showModalBottomSheet<void>(
                                context: context,
                                builder: (_) => const SizedBox(height: 200, child: Text('a sheet')),
                              ),
                              child: const Text('open'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.tap(find.byKey(_marked));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);

      // Tapped, a button does not take the focus: the field still has it when the sheet is pushed.
      await tester.tap(find.byKey(_button));
      await tester.pumpAndSettle();
      expect(find.text('a sheet'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('a sheet'), findsNothing);
      expect(_nodeOf(tester, find.byKey(_marked)).hasFocus, isFalse);
      expect(tester.testTextInput.isVisible, isFalse);
    });
  });
}
