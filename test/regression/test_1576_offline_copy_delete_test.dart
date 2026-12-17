/// Deleting an offline copy from the list of the copies: asked first (every saved page goes, and without network none
/// can be loaded again), and a delete that failed leaves the row and says so instead of hiding a copy that is still
/// kept.
library;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/offline_thread/repository/offline_thread_repository.dart';
import 'package:tsdm_client/features/offline_thread/view/offline_threads_page.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

const _uid = 1000;

const _tid = 1120;

/// The storage, whose delete of a thread fails while [failDelete] (a full disk, the database locked by the background
/// isolate).
final class _Storage extends StorageProvider {
  _Storage(AppDatabase db) : super(db, {}, {});

  bool failDelete = false;

  @override
  Future<int> deleteOfflineThread({required int uid, required int tid}) async {
    if (failDelete) {
      throw StateError('database is locked');
    }
    return super.deleteOfflineThread(uid: uid, tid: tid);
  }
}

/// Frames with real time in between: the database answers on the real event loop.
Future<void> _settle(WidgetTester tester, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late AppDatabase db;
  late _Storage storage;
  late SettingsRepository settings;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    storage = _Storage(db);
    settings = SettingsRepository(storage);
    await settings.init();
    await settings.setValue(SettingsKeys.offlineThreads, true);
    await storage.saveCookie(username: 'Alice', uid: _uid, cookie: {'Ystv_2132_auth': 'x'});
    await storage.saveOfflineThreadPage(
      uid: _uid,
      tid: _tid,
      page: 1,
      orderType: 2,
      authorId: 0,
      body: 'not a thread page',
      savedAt: DateTime(2026, 12, 1, 8),
    );
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<OfflineThreadRepository>(
        OfflineThreadRepository(storage: storage, settings: settings, currentUid: () => _uid),
      );
  });

  tearDown(() async {
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  Future<int> kept() async => (await storage.fetchAllOfflineThreadPages()).length;

  Future<void> pumpList(WidgetTester tester) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(scaffoldMessengerKey: snackbarKey, home: const OfflineThreadsPage()),
      ),
    );
    await _settle(tester, rounds: 12);
    expect(find.byKey(const ValueKey('offline-thread-$_tid')), findsOneWidget);
  }

  Future<void> tapDelete(WidgetTester tester) async {
    await tester.tap(find.byTooltip(t.offlineBatch.remove));
    await tester.pumpAndSettle();
    expect(find.text(t.offlineBatch.removeTitle), findsOneWidget, reason: 'asked first');
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await _settle(tester, rounds: 2);
  }

  testWidgets('asked first: cancelling keeps the copy, confirming deletes it', (tester) async {
    await pumpList(tester);

    await tapDelete(tester);
    await tester.tap(find.text(t.general.cancel));
    await _settle(tester);
    expect(find.byKey(const ValueKey('offline-thread-$_tid')), findsOneWidget);
    expect(await tester.runAsync(kept), 1);

    await tapDelete(tester);
    await tester.tap(find.text(t.general.ok));
    await _settle(tester);
    expect(find.byKey(const ValueKey('offline-thread-$_tid')), findsNothing);
    expect(await tester.runAsync(kept), 0);
    await unmount(tester);
  });

  testWidgets('a delete that failed keeps the row and says so', (tester) async {
    await pumpList(tester);
    storage.failDelete = true;

    await tapDelete(tester);
    await tester.tap(find.text(t.general.ok));
    await _settle(tester);

    expect(find.byKey(const ValueKey('offline-thread-$_tid')), findsOneWidget);
    expect(find.text(t.offlineBatch.removeFailed(title: '#$_tid')), findsOneWidget);
    expect(await tester.runAsync(kept), 1);
    await unmount(tester);
  });
}
