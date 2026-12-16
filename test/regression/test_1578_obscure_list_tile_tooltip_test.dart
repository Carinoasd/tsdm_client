/// The eye of a hidden profile field (an email, a phone number) says what a tap does: show the content while it is
/// hidden, hide it while it is shown. A screen reader read it only as "button", and could not tell whether the content
/// was shown.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/widgets/obscure_list_tile.dart';

void main() {
  testWidgets('the eye says show while hidden and hide while shown', (tester) async {
    await LocaleSettings.setLocale(AppLocale.en);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      TranslationProvider(
        child: const MaterialApp(
          home: Scaffold(
            body: ObscureListTile(title: Text('Email'), subtitle: Text('alice@example.com')),
          ),
        ),
      ),
    );
    final tr = t.obscureListTile;
    expect(find.text('alice@example.com'), findsNothing);
    expect(tester.getSemantics(find.byType(IconButton)).tooltip, tr.show);
    await tester.tap(find.byTooltip(tr.show));
    await tester.pump();
    expect(find.text('alice@example.com'), findsOneWidget);
    expect(tester.getSemantics(find.byType(IconButton)).tooltip, tr.hide);
    semantics.dispose();
  });
}
