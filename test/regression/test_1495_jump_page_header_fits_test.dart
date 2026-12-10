/// The header of the jump to page dialog shows the whole page number on a phone.
///
/// The page OK goes to and the last page ("3 / 12") sat between the four 48 dp step buttons and got what they left of
/// the dialog's width: about 32 dp on a 412 dp wide phone (the header read "3 /…"), 24 on a 360 dp one and none on a
/// 320 dp one. On a screen under 320 dp wide (a large display size, a narrow window) the four buttons themselves
/// overflowed the dialog.
///
/// The header now has a line of its own above the buttons, and the buttons are scaled down only where the four do not
/// fit. Found on the screenshots of the find-3 change; the layout was older than it.
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/jump_page/widgets/jump_page_dialog.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

void main() {
  setUp(() => LocaleSettings.setLocaleSync(AppLocale.en));

  /// Open the dialog on page [current] of [max] in a window [width] x [height] logical pixels, as the thread, forum
  /// and search pages do.
  Future<void> openDialog(
    WidgetTester tester, {
    required double width,
    required int current,
    required int max,
    double height = 800,
  }) async {
    tester.view
      ..physicalSize = Size(width, height)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<int>(
                  context: context,
                  builder: (_) => JumpPageDialog(min: 1, current: current, max: max),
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
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// Whether the header [text] is laid out whole: found, and not cut by its ellipsis.
  void expectWhole(WidgetTester tester, String text) {
    expect(find.text(text), findsOneWidget, reason: 'the header shows $text');
    expect(
      tester.renderObject<RenderParagraph>(find.text(text)).didExceedMaxLines,
      isFalse,
      reason: 'the header $text is not cut short',
    );
  }

  // The test font draws every character 1 em wide (16 dp in the header), wider than the app's fonts, so a header
  // that fits here fits on a device too.
  for (final width in <double>[412, 360, 320]) {
    testWidgets('a phone $width dp wide shows the whole header', (tester) async {
      await openDialog(tester, width: width, current: 3, max: 12);
      expectWhole(tester, '3 / 12');
    });

    testWidgets('a phone $width dp wide shows a header of three-digit pages', (tester) async {
      await openDialog(tester, width: width, current: 123, max: 456);
      expectWhole(tester, '123 / 456');
    });
  }

  testWidgets('a desktop window shows the whole header', (tester) async {
    await openDialog(tester, width: 1280, current: 3, max: 12);
    expectWhole(tester, '3 / 12');
  });

  testWidgets('a screen 300 dp wide: the step buttons fit the dialog and still step', (tester) async {
    // Before, the four 48 dp buttons overflowed the 172 dp left for them: the layout reported an overflow.
    await openDialog(tester, width: 300, height: 640, current: 3, max: 12);
    expectWhole(tester, '3 / 12');

    // Every button lies within the dialog's card.
    final card = tester.getRect(find.descendant(of: find.byType(AlertDialog), matching: find.byType(Material)).first);
    for (final icon in [Icons.first_page, Icons.chevron_left, Icons.chevron_right, Icons.last_page]) {
      final button = tester.getRect(find.widgetWithIcon(IconButton, icon));
      expect(button.left >= card.left && button.right <= card.right, isTrue, reason: '$icon is inside the dialog');
    }

    await tester.tap(find.byIcon(Icons.last_page));
    await tester.pumpAndSettle();
    expectWhole(tester, '12 / 12');

    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pumpAndSettle();
    expectWhole(tester, '11 / 12');

    await tester.tap(find.byIcon(Icons.first_page));
    await tester.pumpAndSettle();
    expectWhole(tester, '1 / 12');

    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expectWhole(tester, '2 / 12');
  });

  for (final width in <double>[360, 320]) {
    testWidgets('a phone $width dp wide keeps the step buttons their size', (tester) async {
      // Where the four fit, they are not scaled down: a tap target stays 48 dp. The rectangle on screen, as a scale
      // is not in a render box's own size.
      await openDialog(tester, width: width, current: 3, max: 12);
      for (final icon in [Icons.first_page, Icons.chevron_left, Icons.chevron_right, Icons.last_page]) {
        final rect = tester.getRect(find.widgetWithIcon(IconButton, icon));
        expect(rect.width, moreOrLessEquals(kMinInteractiveDimension), reason: '$icon is not scaled down');
      }
    });
  }
}
