/// The page number typed in the jump to page dialog of the forum, thread and search pages (usability audit, find-3).
///
/// * A number past the last page goes to the last page. The dialog took each number typed on the way that was in
///   range and ignored the rest: typing 150 of 120 pages went to page 15 while the field showed 150. A number before
///   the first page goes to the first page, and the header and the slider follow the number as it is typed.
/// * An empty field goes to the page picked with the slider or the buttons; the current page pops nothing.
/// * The field selects its number when it gets focus, so typing replaces the current page instead of being appended
///   to it (3, then 5, made 35). The dialog still opens without raising the keyboard. Focus given back when the app
///   returns from the background (desktop) leaves the selection as it was.
/// * Enter (the keyboard's Go key) in the field confirms like OK.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/jump_page/widgets/jump_page_dialog.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

void main() {
  /// What each opening of the dialog answered: the page to go to, or null for none.
  late List<int?> results;

  setUp(() {
    LocaleSettings.setLocaleSync(AppLocale.en);
    results = [];
  });

  /// Open the dialog on page 3 of 120, as the list app bar and the search page do.
  Future<void> openDialog(WidgetTester tester) async {
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> pumpApp(WidgetTester tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => results.add(
                  await showDialog<int>(
                    context: context,
                    builder: (_) => const JumpPageDialog(min: 1, current: 3, max: 120),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ],
    );
    await tester.pumpWidget(TranslationProvider(child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();
    await openDialog(tester);
  }

  final field = find.byType(EditableText);
  EditableText editable(WidgetTester tester) => tester.widget<EditableText>(field);

  /// Type [text] one key at a time, as a keyboard does: the dialog sees every number on the way.
  Future<void> type(WidgetTester tester, String text) async {
    for (var i = 1; i <= text.length; i++) {
      await tester.enterText(field, text.substring(0, i));
      await tester.pump();
    }
  }

  Future<void> tapOk(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(TextButton, 'OK'));
    await tester.pumpAndSettle();
  }

  testWidgets('a number past the last page goes to the last page, not to a number typed on the way', (tester) async {
    await pumpApp(tester);
    await type(tester, '150');
    await tapOk(tester);
    expect(results, [120]);

    // Too long for an int: still past the last page.
    await openDialog(tester);
    await tester.enterText(field, '9' * 30);
    await tapOk(tester);
    expect(results, [120, 120]);
  });

  testWidgets('a number before the first page goes to the first page', (tester) async {
    await pumpApp(tester);
    await type(tester, '0');
    await tapOk(tester);
    expect(results, [1]);
  });

  testWidgets('the header and the slider show the typed number kept within the pages; the field keeps it', (
    tester,
  ) async {
    await pumpApp(tester);
    double slider() => tester.widget<Slider>(find.byType(Slider)).value;

    await type(tester, '150');
    expect(find.text('120 / 120'), findsOneWidget, reason: 'the header tells where OK goes');
    expect(slider(), 120);
    expect(editable(tester).controller.text, '150', reason: 'the field is not rewritten while the member types');

    await type(tester, '0');
    expect(find.text('1 / 120'), findsOneWidget);
    expect(slider(), 1);

    await type(tester, '45');
    expect(find.text('45 / 120'), findsOneWidget);
    expect(slider(), 45);

    // An empty field leaves the page as it was.
    await tester.enterText(field, '');
    await tester.pump();
    expect(find.text('45 / 120'), findsOneWidget);
  });

  testWidgets('an empty field goes to the page picked with the buttons; the current page pops nothing', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    expect(editable(tester).controller.text, '4');
    await tester.enterText(field, '');
    await tester.pump();
    await tapOk(tester);
    expect(results, [4]);

    await openDialog(tester);
    await tester.enterText(field, '');
    await tester.pump();
    await tapOk(tester);
    await openDialog(tester);
    await type(tester, '003');
    await tapOk(tester);
    expect(results, [4, null, null]);
  });

  testWidgets('tapping the field selects its number, so that typing replaces it', (tester) async {
    await pumpApp(tester);
    expect(editable(tester).focusNode.hasFocus, isFalse, reason: 'the dialog opens without raising the keyboard');
    await tester.tap(field);
    await tester.pump();
    expect(editable(tester).focusNode.hasFocus, isTrue);
    final selection = editable(tester).controller.selection;
    expect((selection.start, selection.end), (0, 1));

    // Again after a button wrote another page into the field.
    await tester.tap(find.byIcon(Icons.last_page));
    await tester.pump();
    expect(editable(tester).controller.text, '120');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(field);
    await tester.pump();
    final again = editable(tester).controller.selection;
    expect((again.start, again.end), (0, 3));
  }, variant: TargetPlatformVariant.all());

  testWidgets('coming back to the app does not select the number again', (tester) async {
    await pumpApp(tester);
    await tester.tap(field);
    await tester.pump();
    await tester.enterText(field, '15');
    await tester.pump();

    // Desktop takes the focus from the field while the window is in the background and gives it back on return.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(editable(tester).focusNode.hasFocus, isTrue);
    final selection = editable(tester).controller.selection;
    expect((selection.start, selection.end), (2, 2), reason: 'the next key adds to 15 instead of replacing it');

    // Focus that comes back later from a tap selects the number again.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(field);
    await tester.pump();
    final again = editable(tester).controller.selection;
    expect((again.start, again.end), (0, 2));
  }, variant: TargetPlatformVariant.all());

  testWidgets('Enter in the field goes to the typed page, kept within the pages like OK', (tester) async {
    await pumpApp(tester);
    expect(editable(tester).textInputAction, TextInputAction.go);
    await type(tester, '12');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(results, [12]);

    await openDialog(tester);
    await type(tester, '150');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(results, [12, 120]);

    await openDialog(tester);
    await type(tester, '3');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(results, [12, 120, null]);
  });
}
