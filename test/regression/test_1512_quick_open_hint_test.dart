/// The quick open box tells what can be typed in it and is named for a screen reader (find-7): the empty box shows a
/// short hint (an ID, a link or a keyword), and its field is named after the box ("快速跳轉"), shown once as its
/// label. Typing lists the candidates as before.
///
/// On a phone 320 dp wide the hint is shown whole, also with large text, where it takes a second line: it is never cut
/// with an ellipsis.
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/quick_open/models/quick_open_candidate.dart';
import 'package:tsdm_client/features/quick_open/view/quick_open_dialog.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

Translations get t => LocaleSettings.instance.currentTranslations;

void main() {
  Future<void> openBox(WidgetTester tester) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const QuickOpenDialog(sources: QuickOpenSources()),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  for (final locale in [AppLocale.en, AppLocale.zhTw]) {
    testWidgets('${locale.languageTag}: the empty box shows the hint and is named once', (tester) async {
      await tester.runAsync(() => LocaleSettings.setLocale(locale));
      addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));
      final handle = tester.ensureSemantics();
      await openBox(tester);

      expect(find.byType(ListTile), findsNothing, reason: 'nothing typed lists nothing');
      expect(find.text(t.quickOpen.hint), findsOneWidget);
      expect(find.text(t.quickOpen.title), findsOneWidget, reason: 'the name is shown once');

      // A screen reader reads the name of the field, then the hint.
      final data = tester.getSemantics(find.byKey(const Key('quickOpenField'))).getSemanticsData();
      expect(data.flagsCollection.isTextField, isTrue);
      expect(data.label, startsWith(t.quickOpen.title));
      expect(data.label, contains(t.quickOpen.hint));
      expect(t.quickOpen.title.allMatches(data.label), hasLength(1), reason: 'named once');
      handle.dispose();
    });
  }

  // A phone 320 dp wide (a small phone, or a larger one set to a large display size) leaves the hint 148 dp. On a
  // device the hint takes one line of it at the default text size (about 131 dp with Roboto and a CJK font) and two
  // with large text. The test font draws Chinese glyphs 1 em wide, as the app's fonts do, but Latin letters 1 em wide
  // as well, about twice as wide as on a device: the "ID" of the hint makes it wrap here already, and the English hint
  // is not measured at this width.
  for (final scale in [1.0, 1.3]) {
    testWidgets('zh-TW: the whole hint shows on a phone 320 dp wide, text x$scale', (tester) async {
      tester.view
        ..physicalSize = const Size(320, 640)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.runAsync(() => LocaleSettings.setLocale(AppLocale.zhTw));
      addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));
      await openBox(tester);

      expect(find.text(t.quickOpen.hint), findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(find.text(t.quickOpen.hint)).didExceedMaxLines,
        isFalse,
        reason: 'the hint is not cut short with an ellipsis',
      );
    });
  }

  testWidgets('typing lists the candidates as before', (tester) async {
    LocaleSettings.setLocaleSync(AppLocale.en);
    await openBox(tester);
    await tester.enterText(find.byKey(const Key('quickOpenField')), '4321');
    await tester.pump();
    expect(find.byType(ListTile), findsNWidgets(2));
    expect(find.text('Search: 4321'), findsOneWidget);
  });
}
