import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/checkin/bloc/auto_checkin_bloc.dart';
import 'package:tsdm_client/features/checkin/models/models.dart';
import 'package:tsdm_client/features/checkin/repository/auto_checkin_repository.dart';
import 'package:tsdm_client/features/checkin/utils/auto_checkin_summary.dart';
import 'package:tsdm_client/features/checkin/view/auto_checkin_page.dart';
import 'package:tsdm_client/features/checkin/widgets/auto_checkin_user_card.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

/// The automatic check-in ended with the same "finished" bar whatever happened: a run that failed (offline at start,
/// rate-limited, expired login) read like a success, and nothing runs again that day. "Already checked in" (the
/// account checked in elsewhere today) was counted and listed as a failure on the details page.
///
/// The bloc keeps "already checked in" in its failed list (the repository records its time like a success, see
/// test_046); only what is shown changes.
const _alice = UserLoginInfo(username: 'Alice', uid: 1000);
const _bob = UserLoginInfo(username: 'Bob', uid: 1001);
const _carol = UserLoginInfo(username: 'Carol', uid: 1002);

/// The forum's answer to a check-in, as it comes (the rank and the rewards vary).
const _forumSuccess = '恭喜你签到成功!您是今天第2个签到的会员,获得随机奖励 天使币 9  , 另外还获得了额外奖励 天使币 9 .';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  group('the bar at the end of a run', () {
    late Translations en;
    late Translations zhCn;
    late Translations zhTw;

    setUpAll(() async {
      en = await AppLocale.en.build();
      zhCn = await AppLocale.zhCn.build();
      zhTw = await AppLocale.zhTw.build();
    });

    String bar(
      Translations t, {
      List<(UserLoginInfo, CheckinResult)> succeeded = const [],
      List<(UserLoginInfo, CheckinResult)> failed = const [],
    }) => autoCheckinSummary(t, AutoCheckinStateFinished(succeeded: succeeded, failed: failed));

    test('one account checked in: told as done, the forum sentence is left to the details page', () {
      const succeeded = [(_alice, CheckinResultSuccess(_forumSuccess))];
      expect(bar(en, succeeded: succeeded), 'Checked in automatically');
      expect(bar(zhCn, succeeded: succeeded), '自动签到成功');
      expect(bar(zhTw, succeeded: succeeded), '自動簽到成功');
    });

    test('one account checked in elsewhere today: told so, not as a failure', () {
      const failed = [(_alice, CheckinResultAlreadyChecked())];
      expect(bar(en, failed: failed), 'Already checked in today');
      expect(bar(zhCn, failed: failed), '今天已经签过到了');
    });

    for (final result in const <CheckinResult>[
      // Offline at start.
      CheckinResultWebRequestFailed(null),
      // Still rate-limited after the retries.
      CheckinResultWebRequestFailed(429),
      // Expired login.
      CheckinResultNotAuthorized(),
      CheckinResultFormHashNotFound(),
      CheckinResultEarlyInTime(),
      CheckinResultLateInTime(),
      // The reason can be a whole page of the forum's text: it stays on the details page.
      CheckinResultOtherError('论坛的一整页文字'),
    ]) {
      test('one account failed (${result.runtimeType}): told as a failure, not as "finished"', () {
        final failed = [(_alice, result)];
        expect(bar(en, failed: failed), 'Automatic check-in failed');
        expect(bar(zhCn, failed: failed), '自动签到失败');
        expect(bar(zhTw, failed: failed), '自動簽到失敗');
      });
    }

    test('several accounts: how many are checked in today and how many failed', () {
      expect(
        bar(
          en,
          succeeded: const [(_alice, CheckinResultSuccess(_forumSuccess))],
          failed: const [(_bob, CheckinResultWebRequestFailed(null))],
        ),
        '1 checked in, 1 failed',
      );
      const failed = [(_bob, CheckinResultAlreadyChecked()), (_carol, CheckinResultNotAuthorized())];
      const succeeded = [(_alice, CheckinResultSuccess(_forumSuccess))];
      expect(bar(en, succeeded: succeeded, failed: failed), '2 checked in, 1 failed');
      expect(bar(zhCn, succeeded: succeeded, failed: failed), '已签到 2 个，失败 1 个');
      expect(bar(zhTw, succeeded: succeeded, failed: failed), '已簽到 2 個，失敗 1 個');
      expect(
        bar(en, failed: const [(_alice, CheckinResultAlreadyChecked()), (_bob, CheckinResultAlreadyChecked())]),
        '2 checked in, 0 failed',
      );
      expect(
        bar(en, failed: const [(_alice, CheckinResultLateInTime()), (_bob, CheckinResultWebRequestFailed(null))]),
        '0 checked in, 2 failed',
      );
    });

    test('only a success and "already checked in" leave the account checked in today', () {
      expect(isCheckinFailure(const CheckinResultSuccess(_forumSuccess)), isFalse);
      expect(isCheckinFailure(const CheckinResultAlreadyChecked()), isFalse);
      for (final result in const <CheckinResult>[
        CheckinResultNotAuthorized(),
        CheckinResultWebRequestFailed(null),
        CheckinResultWebRequestFailed(429),
        CheckinResultFormHashNotFound(),
        CheckinResultEarlyInTime(),
        CheckinResultLateInTime(),
        CheckinResultOtherError(''),
      ]) {
        expect(isCheckinFailure(result), isTrue, reason: '${result.runtimeType}');
      }
    });

    // The bar is shown by a listener inside the App, too heavy to pump here: like test_239, test_250 and test_251,
    // its wiring is pinned from the source, so a merge of lib/app.dart can not bring back "finished" unnoticed.
    test('the app shows this text when a run ends, after the bar already on screen', () {
      final app = File('lib/app.dart').readAsStringSync();
      final start = app.indexOf('BlocListener<AutoCheckinBloc, AutoCheckinState>(');
      expect(start, isNot(-1));
      final next = app.indexOf('BlocListener<', start + 1);
      final listener = app.substring(start, next == -1 ? app.length : next);
      expect(listener, contains('message: autoCheckinSummary(context.t, state)'));
      expect(
        listener,
        isNot(contains('clearPrevious: true')),
        reason: 'clearing would erase the expired login hint, which tells how to fix the failure told here',
      );
      expect(listener, contains('tr.viewDetail'), reason: 'the forum sentence and the reason stay one tap away');
    });
  });

  testWidgets('the details page counts and lists an account checked in elsewhere as done, not failed', (tester) async {
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    final settings = SettingsRepository(storage);
    // The action to check in the remaining accounts, shown for Carol's failure, reads the saved accounts.
    getIt.registerSingleton<StorageProvider>(storage);
    final bloc = AutoCheckinBloc(
      autoCheckinRepository: AutoCheckinRepository(storageProvider: storage),
      settingsRepository: settings,
      storageProvider: storage,
    );
    addTearDown(() async {
      await bloc.close();
      await getIt.reset();
      await settings.dispose();
      await db.close();
    });
    bloc.emit(
      const AutoCheckinStateFinished(
        succeeded: [(_alice, CheckinResultSuccess(_forumSuccess))],
        failed: [(_bob, CheckinResultAlreadyChecked()), (_carol, CheckinResultWebRequestFailed(429))],
      ),
    );

    await tester.pumpWidget(
      TranslationProvider(
        child: BlocProvider<AutoCheckinBloc>.value(
          value: bloc,
          child: const MaterialApp(home: AutoCheckinPage()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Succeeded 2'), findsOneWidget);
    expect(find.text('Failed 1'), findsOneWidget);
    expect(find.text('Succeeded · 2'), findsOneWidget);
    expect(find.text('Failed · 1'), findsOneWidget);

    // The failed section comes first, then the successes: Carol only above the successes, Alice and Bob below.
    final successes = tester.getTopLeft(find.text('Succeeded · 2')).dy;
    expect(tester.getTopLeft(find.text('Carol')).dy, lessThan(successes));
    expect(tester.getTopLeft(find.text('Alice')).dy, greaterThan(successes));
    expect(tester.getTopLeft(find.text('Bob')).dy, greaterThan(successes));

    AutoCheckinUserCard card(String name) =>
        tester.widget(find.ancestor(of: find.text(name), matching: find.byType(AutoCheckinUserCard)));
    expect(card('Bob').failure, isFalse);
    expect(card('Bob').message, 'Already checked in today');
    expect(card('Carol').failure, isTrue);
    expect(card('Alice').message, contains(_forumSuccess), reason: 'the forum sentence stays on the details page');

    // Dispose the tree here and let the stream close timers fire before the framework checks for pending timers.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
