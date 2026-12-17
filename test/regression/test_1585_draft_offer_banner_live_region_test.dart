/// The banner offering a draft kept on this device ("有未送出的草稿（時間）— 恢復／捨棄") comes once the store was read,
/// after the editor took the focus: its title is a live region, so a screen reader tells that a draft can be restored
/// as the banner appears, without the user leaving the text field.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/extensions/date_time.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/widgets/draft_offer_banner.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

void main() {
  setUpAll(() async => LocaleSettings.setLocale(AppLocale.en));

  for (final maybeSent in [false, true]) {
    testWidgets('the title is a live region (maybe sent: $maybeSent)', (tester) async {
      final handle = tester.ensureSemantics();
      final draft = LocalDraft(
        key: LocalDraftKey.threadReply('1000'),
        body: 'Hello Bob',
        updatedAt: DateTime(2026, 12, 1, 8, 30),
        maybeSent: maybeSent,
      );
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: DraftOfferBanner(draft: draft, onRestore: () {}, onDiscard: () {}),
            ),
          ),
        ),
      );
      final tr = t.localDraft;
      final time = draft.updatedAt.yyyyMMDDHHMM();
      final title = maybeSent ? tr.offerMaybeSent(time: time) : tr.offer(time: time);
      expect(
        tester.getSemantics(find.text(title)),
        isSemantics(label: title, isLiveRegion: true),
      );
      // Only the title: the buttons are not read again whenever the banner is rebuilt.
      expect(
        tester.getSemantics(find.byKey(const ValueKey('draft-offer-restore'))),
        isNot(isSemantics(isLiveRegion: true)),
      );
      handle.dispose();
    });
  }
}
