// Settings dialogs:
//
// * The duration sliders (auto sync of notices, auto clear of images, threads kept offline) were read by screen
//   readers as a percentage ("44%"), not as the choice ("10 minutes", "Never").
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/settings/widgets/auto_clear_image_cache_duration_dialog.dart';
import 'package:tsdm_client/features/settings/widgets/auto_sync_notice_dialog.dart';
import 'package:tsdm_client/features/settings/widgets/offline_threads_limit_dialog.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

Widget _host(Widget dialog) => TranslationProvider(
  child: MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: FilledButton(
            onPressed: () => showDialog<void>(context: context, builder: (_) => dialog),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  group('duration sliders', () {
    Future<SemanticsNode> slider(WidgetTester tester, Widget dialog) async {
      await tester.pumpWidget(_host(dialog));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return tester.getSemantics(find.byType(Slider));
    }

    testWidgets('the auto sync slider reads the interval, also the ones it steps to', (tester) async {
      final semantics = tester.ensureSemantics();
      final node = await slider(tester, const AutoSyncNoticeDialog(600));
      final data = node.getSemanticsData();
      expect(data.value, t.general.minutes(value: 10));
      expect(data.increasedValue, t.general.minutes(value: 20));
      expect(data.decreasedValue, t.general.minutes(value: 5));
      semantics.dispose();
    });

    testWidgets('the last auto sync choice reads "never"', (tester) async {
      final semantics = tester.ensureSemantics();
      final node = await slider(tester, const AutoSyncNoticeDialog(-1));
      expect(node.getSemanticsData().value, t.general.never);
      semantics.dispose();
    });

    testWidgets('the image cache slider reads the days', (tester) async {
      final semantics = tester.ensureSemantics();
      final node = await slider(tester, const AutoClearImageCacheDurationDialog(3600 * 24 * 7));
      expect(node.getSemanticsData().value, t.general.days(value: 7));
      semantics.dispose();
    });

    testWidgets('the offline threads slider reads the number of threads', (tester) async {
      final semantics = tester.ensureSemantics();
      final node = await slider(tester, const OfflineThreadsLimitDialog(50));
      final data = node.getSemanticsData();
      expect(data.value, t.settingsPage.storageSection.offlineThreads.limit.value(count: 50));
      expect(data.increasedValue, t.settingsPage.storageSection.offlineThreads.limit.value(count: 100));
      semantics.dispose();
    });
  });
}
