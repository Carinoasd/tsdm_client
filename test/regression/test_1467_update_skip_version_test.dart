/// The dialog of an available update can skip a version.
///
/// With a check at every start and Cancel and Update as its only choices, the dialog of the same version came back
/// at every start until the update was installed; switching the check off was the only way to stop it.
///
/// * "Skip this version" keeps the release's version code on this device: the checks at the next starts find the
///   same version and stay silent; the release after it is announced again.
/// * Cancel, Update and a tap outside the dialog keep nothing: the same version is announced at the next start.
/// * The update page describes a skipped version like any other: only the dialog is held back.
/// * The kept code is read before the dialog opens: checks finishing meanwhile open one dialog, and none over the
///   update page; a storage that cannot be read or written costs the skip, never the announcement.
library;

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/root/bloc/points_changes_cubit.dart';
import 'package:tsdm_client/features/root/bloc/root_location_cubit.dart';
import 'package:tsdm_client/features/root/models/models.dart';
import 'package:tsdm_client/features/root/stream/root_location_stream.dart';
import 'package:tsdm_client/features/root/view/singleton.dart';
import 'package:tsdm_client/features/settings/repositories/backup_repository.dart';
import 'package:tsdm_client/features/update/cubit/update_cubit.dart';
import 'package:tsdm_client/features/update/models/latest_version_info.dart';
import 'package:tsdm_client/features/update/repository/skipped_update.dart';
import 'package:tsdm_client/features/update/view/update_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/app_routes.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/git_info.dart';

/// The release after the running one, as `version.json` describes it.
const _newer = LatestVersionInfo(version: '99.0.0', versionCode: 999999, changelog: 'Notes of 99.0.0');

/// The release after [_newer].
const _next = LatestVersionInfo(version: '99.0.1', versionCode: 1000000, changelog: 'Notes of 99.0.1');

/// The release before [_newer], still newer than the running one.
const _previous = LatestVersionInfo(version: '98.9.9', versionCode: 999998, changelog: 'Notes of 98.9.9');

/// The integer rows of the settings in memory (a widget test runs no database), counting the reads and the writes.
final class _MemoryStorage extends Fake implements StorageProvider {
  final ints = <String, int>{};
  int reads = 0;
  int writes = 0;

  /// When set, every read waits for it.
  Completer<void>? gate;

  bool failReads = false;
  bool failWrites = false;

  @override
  Future<int?> getInt(String key) async {
    reads++;
    await gate?.future;
    if (failReads) {
      throw StateError('the database cannot be read');
    }
    return ints[key];
  }

  @override
  Future<void> saveInt(String key, int value) async {
    if (failWrites) {
      throw StateError('the database cannot be written');
    }
    writes++;
    ints[key] = value;
  }
}

void main() {
  late PointsChangesCubit points;
  late UpdateCubit updates;
  late RootLocationCubit location;
  late _MemoryStorage storage;

  Translations tr() => LocaleSettings.instance.currentTranslations;
  Finder action(String label) => find.widgetWithText(TextButton, label);

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });
  setUp(() {
    points = PointsChangesCubit();
    updates = UpdateCubit();
    location = RootLocationCubit();
    storage = _MemoryStorage();
    getIt.registerSingleton<StorageProvider>(storage);
  });
  tearDown(() async {
    await getIt.reset();
    await points.close();
    await updates.close();
    await location.close();
  });

  Widget host(Widget app) => TranslationProvider(
    child: MultiBlocProvider(
      providers: [
        BlocProvider.value(value: points),
        BlocProvider.value(value: updates),
        BlocProvider.value(value: location),
      ],
      // Match App: the singleton is outside MaterialApp.
      child: Stack(alignment: Alignment.topLeft, children: [app, const RootSingleton()]),
    ),
  );

  Future<void> pumpHost(WidgetTester tester, {double textScale = 1}) async {
    await tester.pumpWidget(
      host(
        MaterialApp(
          navigatorKey: router.routerDelegate.navigatorKey,
          scaffoldMessengerKey: snackbarKey,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const Scaffold(body: Text('a page')),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The app is closed and started again: the widgets and the cubit of the run are gone, the storage stays.
  Future<void> restart(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await updates.close();
    updates = UpdateCubit();
    await pumpHost(tester);
  }

  Future<void> checkFinished(WidgetTester tester, LatestVersionInfo found) async {
    // Drive the real listeners at the update-request completion boundary.
    updates.emit(const UpdateCubitState(loading: true));
    await tester.pump();
    updates.emit(UpdateCubitState(latestVersionInfo: found));
    await tester.pumpAndSettle();
  }

  testWidgets('a skipped version is announced no more, also after a restart; the release after it is', (tester) async {
    await pumpHost(tester);
    await checkFinished(tester, _newer);
    expect(find.text(tr().updatePage.availableDialog.version(version: _newer.version)), findsOneWidget);
    expect(action(tr().general.cancel), findsOneWidget);
    expect(action(tr().settingsPage.othersSection.update), findsOneWidget);

    await tester.tap(action(tr().updatePage.availableDialog.skipVersion));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(location.state.locations, isNot(contains(DialogPaths.updateNotice)));
    // The code of the release as version.json gives it, whatever the installed build's own code is.
    expect(storage.ints, {skippedUpdateStorageKey: _newer.versionCode});

    // Another check of the same run.
    await checkFinished(tester, _newer);
    expect(find.byType(AlertDialog), findsNothing);

    await restart(tester);
    await checkFinished(tester, _newer);
    expect(find.byType(AlertDialog), findsNothing);

    await checkFinished(tester, _next);
    expect(find.text(tr().updatePage.availableDialog.version(version: _next.version)), findsOneWidget);
    expect(find.text(_next.changelog), findsOneWidget);
    expect(storage.writes, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Cancel and a tap outside the dialog skip nothing: the next start announces the version again', (
    tester,
  ) async {
    await pumpHost(tester);
    await checkFinished(tester, _newer);
    await tester.tap(action(tr().general.cancel));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    await restart(tester);
    await checkFinished(tester, _newer);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    await restart(tester);
    await checkFinished(tester, _newer);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(storage.writes, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Update keeps nothing: a member who does not install is told again', (tester) async {
    router.go(ScreenPaths.debugLog);
    await tester.pumpWidget(host(MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey)));
    await tester.pumpAndSettle();
    await checkFinished(tester, _newer);
    await tester.tap(action(tr().settingsPage.othersSection.update));
    await tester.pumpAndSettle();
    expect(find.byType(UpdatePage), findsOneWidget);
    expect(storage.writes, 0);

    router.pop();
    await tester.pumpAndSettle();
    await checkFinished(tester, _newer);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('checks finishing while the kept code is read open one dialog', (tester) async {
    await pumpHost(tester);
    storage.gate = Completer<void>();
    await checkFinished(tester, _newer);
    await checkFinished(tester, _newer);
    expect(find.byType(AlertDialog), findsNothing);

    storage.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog, skipOffstage: false), findsOneWidget);
    await tester.tap(action(tr().general.cancel));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the update page opened while the kept code is read gets no dialog over it', (tester) async {
    await pumpHost(tester);
    storage.gate = Completer<void>();
    await checkFinished(tester, _newer);
    rootLocationStream.add(const RootLocationEventEnter(ScreenPaths.update));
    await tester.pump();

    storage.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    // Back on another page, the next check announces it.
    rootLocationStream.add(const RootLocationEventLeave(ScreenPaths.update));
    await tester.pump();
    await checkFinished(tester, _newer);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a storage that cannot be read or written costs the skip, not the announcement', (tester) async {
    storage
      ..ints[skippedUpdateStorageKey] = _newer.versionCode
      ..failReads = true;
    await pumpHost(tester);
    await checkFinished(tester, _newer);
    expect(find.byType(AlertDialog), findsOneWidget);

    storage
      ..ints.clear()
      ..failReads = false
      ..failWrites = true;
    await tester.tap(action(tr().updatePage.availableDialog.skipVersion));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);

    // Nothing was kept: the version comes back, and the closed dialog does not hold back the next one.
    await checkFinished(tester, _newer);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a host without the storage (other tests) still gets the dialog and its three actions', (tester) async {
    await getIt.unregister<StorageProvider>();
    await pumpHost(tester);
    await checkFinished(tester, _newer);
    await tester.tap(action(tr().updatePage.availableDialog.skipVersion));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);

    await checkFinished(tester, _newer);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the three actions stay on a narrow phone with large text', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpHost(tester, textScale: 1.5);
    await checkFinished(tester, _newer);
    expect(tester.takeException(), isNull);

    const screen = Rect.fromLTWH(0, 0, 320, 568);
    for (final label in [
      tr().updatePage.availableDialog.skipVersion,
      tr().general.cancel,
      tr().settingsPage.othersSection.update,
    ]) {
      final rect = tester.getRect(action(label));
      expect(screen.contains(rect.topLeft) && screen.contains(rect.bottomRight), isTrue, reason: '$label at $rect');
    }
    await tester.tap(action(tr().updatePage.availableDialog.skipVersion));
    await tester.pumpAndSettle();
    expect(storage.ints, {skippedUpdateStorageKey: _newer.versionCode});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the update page still offers a skipped version, and a check from it opens no dialog', (tester) async {
    router.go(ScreenPaths.debugLog);
    await tester.pumpWidget(host(MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey)));
    await tester.pumpAndSettle();
    await checkFinished(tester, _newer);
    await tester.tap(action(tr().updatePage.availableDialog.skipVersion));
    await tester.pumpAndSettle();
    expect(storage.ints, {skippedUpdateStorageKey: _newer.versionCode});
    expect(find.byType(UpdatePage), findsNothing, reason: 'skipping opens nothing');

    // What the row of the settings does.
    unawaited(router.pushNamed<void>(ScreenPaths.update));
    await tester.pumpAndSettle();
    expect(location.isIn(ScreenPaths.update), isTrue);
    await checkFinished(tester, _newer);
    expect(find.byType(AlertDialog), findsNothing);
    final page = tr().updatePage;
    expect(find.text(page.availableDialog.title), findsOneWidget);
    expect(
      find.text(
        page.availableDialog.versionUpgrade(oldVersion: appVersion.split('+').first, newVersion: _newer.version),
      ),
      findsOneWidget,
    );
    expect(find.text(_newer.changelog, skipOffstage: false), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(UpdatePage), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('the code is kept in the settings table of the app and found again by the next run', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await getIt.unregister<StorageProvider>();
    getIt.registerSingleton<StorageProvider>(StorageProvider(db, {}, {}));

    expect(await isUpdateSkipped(_newer), isFalse);
    await skipUpdate(_newer);
    expect(await isUpdateSkipped(_newer), isTrue);
    expect(await isUpdateSkipped(_next), isFalse);
    // A source lagging behind names the release before the skipped one.
    expect(await isUpdateSkipped(_previous), isTrue);

    // Another provider on the same database: the next start.
    await getIt.unregister<StorageProvider>();
    final reopened = StorageProvider(db, {}, {});
    getIt.registerSingleton<StorageProvider>(reopened);
    expect(await reopened.getInt(skippedUpdateStorageKey), _newer.versionCode);
    expect(await isUpdateSkipped(_newer), isTrue);

    // A row that is no code reads as nothing skipped.
    await reopened.removeByKey(skippedUpdateStorageKey);
    await reopened.saveString(skippedUpdateStorageKey, '99.0.0');
    expect(await isUpdateSkipped(_newer), isFalse);
  });

  test('no export carries the skipped version to another device', () {
    expect(BackupRepository.deviceSettings, contains(skippedUpdateStorageKey));

    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    db
      ..execute('CREATE TABLE settings (name TEXT PRIMARY KEY, int_value INTEGER, string_value TEXT)')
      ..execute('INSERT INTO settings (name, int_value) VALUES (?, ?)', [skippedUpdateStorageKey, _newer.versionCode])
      ..execute("INSERT INTO settings (name, string_value) VALUES ('dioUserAgent', 'ua')");
    BackupRepository.stripCredentials(db);
    expect(db.select('SELECT name FROM settings').map((r) => r['name']), ['dioUserAgent']);
  });
}
