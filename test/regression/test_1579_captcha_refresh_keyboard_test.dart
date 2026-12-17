/// The captcha of the login and sign up forms: another one is loaded with the keyboard (Tab to the image, Enter) and a
/// screen reader reads the image as a named button. It was a bare image under a tap handler: Tab passed it by, a
/// screen reader did not say it was there, nor that a tap loads another one.
library;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/widgets/captcha_image.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

void main() {
  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  testWidgets('Tab reaches the captcha, Enter loads another, a screen reader hears a named button', (tester) async {
    await LocaleSettings.setLocale(AppLocale.en);
    final semantics = tester.ensureSemantics();
    var fetches = 0;
    final controller = CaptchaImageController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const TextField(key: ValueKey('field')),
                CaptchaImage(
                  controller,
                  fetch: () => AsyncEither(() async {
                    fetches++;
                    return left<AppException, Response<dynamic>>(LoginFormHashNotFoundException());
                  }),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // Past the debounce of the first load.
    await tester.pump(const Duration(seconds: 5));
    final first = fetches;
    expect(first, greaterThan(0));

    final label = t.loginPage.refreshCaptcha;
    final node = tester.getSemantics(find.bySemanticsLabel(label));
    expect(node.flagsCollection.isButton, isTrue);

    await tester.showKeyboard(find.byKey(const ValueKey('field')));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(
      find.ancestor(
        of: find.byWidget(FocusManager.instance.primaryFocus!.context!.widget),
        matching: find.byType(CaptchaImage),
      ),
      findsOneWidget,
      reason: 'the focus is on the captcha',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(seconds: 5));
    expect(fetches, first + 1, reason: 'another captcha loaded');
    semantics.dispose();
  });
}
