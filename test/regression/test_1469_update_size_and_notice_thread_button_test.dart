/// Two small display fixes.
///
/// * account-8: the progress of the app's own update download reads in sizes, `22.4 MB / 58.4 MB (38%)`, as the
///   attachment downloads do, instead of byte counts, `23482931 字节 / 61238544 字节 (38%)`.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/update/cubit/update_download_cubit.dart';
import 'package:tsdm_client/features/update/models/latest_version_info.dart';
import 'package:tsdm_client/features/update/widgets/update_download_card.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

/// The update download, in the state the test shows.
final class _Download extends UpdateDownloadCubit {
  _Download() : super(supported: true);

  void show(UpdateDownloadState value) => emit(value);
}

const _release = LatestVersionInfo(version: '99.0.0', versionCode: 999999, changelog: 'Release notes for testing');

/// A run of digits as long as a byte count of an update.
final _byteCount = RegExp(r'\d{4,}');

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });

  group('account-8. the progress of the update download', () {
    late _Download download;

    setUp(() => download = _Download());
    tearDown(() => download.close());

    /// The card of the update page while [received] bytes of [total] are in, [total] 0 for a size not known.
    Future<void> pumpCard(WidgetTester tester, AppLocale locale, {required int received, int total = 0}) async {
      // The Chinese translations are deferred: loading them needs real time.
      await tester.runAsync(() => LocaleSettings.setLocale(locale));
      download.show(
        UpdateDownloadState(
          status: UpdateDownloadStatus.downloading,
          version: _release.version,
          received: received,
          total: total,
        ),
      );
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: UpdateDownloadCard(cubit: download, latest: _release),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('a known size reads as the attachment downloads read it', (tester) async {
      await pumpCard(tester, AppLocale.en, received: 23482931, total: 61238544);
      expect(find.text('22.4 MB / 58.4 MB (38%)'), findsOneWidget);
      expect(find.textContaining(_byteCount), findsNothing);
      expect(find.textContaining('bytes'), findsNothing);

      await pumpCard(tester, AppLocale.zhCn, received: 23482931, total: 61238544);
      expect(find.text('22.4 MB / 58.4 MB（38%）'), findsOneWidget);
      expect(find.textContaining(_byteCount), findsNothing);
      expect(find.textContaining('字节'), findsNothing);
    });

    testWidgets('a size not known yet: what is in, in megabytes', (tester) async {
      await pumpCard(tester, AppLocale.en, received: 23482931);
      expect(find.text('22.4 MB downloaded'), findsOneWidget);
      expect(find.textContaining(_byteCount), findsNothing);

      await pumpCard(tester, AppLocale.zhCn, received: 23482931);
      expect(find.text('已下载 22.4 MB'), findsOneWidget);
      expect(find.textContaining('字节'), findsNothing);
    });

    testWidgets('every language: the sizes go into its own line', (tester) async {
      for (final locale in AppLocale.values) {
        await pumpCard(tester, locale, received: 1536, total: 61238544);
        final tr = LocaleSettings.instance.currentTranslations.updatePage.download;
        expect(
          find.text(tr.progress(received: '1.5 KB', total: '58.4 MB', percent: '0')),
          findsOneWidget,
          reason: '$locale',
        );
        expect(find.textContaining(_byteCount), findsNothing, reason: '$locale');
      }
    });
  });
}
