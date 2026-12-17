/// The order and the manage mode of the poster walls, kept for each account on this device as the plugin's page keeps
/// them in the browser (app.js `store('sort')`, `store('editing')`):
///
/// - Chosen on a wall, they come back at the next run for the same account; another account gets the defaults, also
///   when it logs in during the run (also on a work page, whose toggle is then kept for the new account); R18 covers
///   start blurred at every run.
/// - An account removed from this device: the storage layer has the app's store forget its choices.
/// - The store: a file per account, never read for another; a file that does not parse, of another format or
///   account, or with an order it does not know gives the defaults; a guest keeps nothing.
library;

import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_choices_store.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_wall_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_summary.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

import 'fixtures/bgmindex_pages.dart';

Finder _poster(Object sid) => find.byKey(ValueKey('bgmindex-poster-$sid'));

const _editor = ValueKey<String>('bgmindex-wall-editor');

const _workManage = ValueKey<String>('bgmindex-work-manage');

bool? _isSelected(WidgetTester tester, Key key) => tester.widget<IconButton>(find.byKey(key)).isSelected;

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await bgmLoadLocales();
  });

  late BgmIndexWallChoicesStore store;

  setUp(() {
    BgmIndexRepository.resetMemory();
    BgmIndexWallMemory.reset();
    resetWorkSummaries();
    store = BgmIndexWallMemory.store = BgmIndexWallChoicesStore.memory();
  });
  tearDown(() => BgmIndexWallMemory.store = BgmIndexWallChoicesStore());

  /// The wall of an editor, for account [uid].
  Future<BgmTestApp> show(WidgetTester tester, int uid) async {
    final app = BgmTestApp(BgmFakeForum(wall: bgmEditorWall)..uid = uid);
    await app.pump(
      tester,
      (repo) => BgmIndexWallPage(
        fid: 10,
        repository: repo,
        dataSaver: DataSaverMode.always,
        currentUid: () => app.forum.uid,
      ),
    );
    return app;
  }

  /// The app started again: nothing of the run before but what the store kept.
  Future<void> nextRun(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    BgmIndexWallMemory.reset();
  }

  /// Score order: 5001 (8.4) before 5002 (7.9); the most recent reply puts 5002 first.
  bool byScore(WidgetTester tester) => tester.getTopLeft(_poster(5001)).dx < tester.getTopLeft(_poster(5002)).dx;

  Future<void> choose(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('bgmindex-wall-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgmindex-sort-score')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgmindex-wall-manage')));
    await tester.pumpAndSettle();
    BgmIndexWallMemory.showNsfw = true;
    expect(byScore(tester), isTrue);
    expect(find.byKey(_editor), findsOneWidget);
  }

  testWidgets('the order and the manage mode come back at the next run for the same account', (tester) async {
    await show(tester, 1000);
    expect(byScore(tester), isFalse);
    await choose(tester);
    await nextRun(tester);
    await show(tester, 1000);
    expect(byScore(tester), isTrue);
    expect(find.byKey(_editor), findsOneWidget);
    expect(BgmIndexWallMemory.showNsfw, isFalse, reason: 'R18 covers blurred again');
  });

  testWidgets('another account gets the defaults, at the next run and when it logs in during the run', (tester) async {
    await show(tester, 1000);
    await choose(tester);
    await nextRun(tester);
    await show(tester, 1001);
    expect(byScore(tester), isFalse);
    expect(find.byKey(_editor), findsNothing);

    // During a run: 1000 chooses, then 1001 logs in (the wall starts over for it).
    await nextRun(tester);
    final app = await show(tester, 1000);
    expect(byScore(tester), isTrue);
    app.auth.switchTo(1001);
    await tester.pumpAndSettle();
    expect(byScore(tester), isFalse);
    expect(find.byKey(_editor), findsNothing);
    expect(find.byKey(const ValueKey('bgmindex-wall-manage')), findsOneWidget, reason: '1001 edits the index too');
    // And 1000's choices are still kept.
    expect(await store.load(1000), isA<BgmIndexWallChoices>().having((c) => c.sort, 'sort', BgmIndexSort.score));
  });

  testWidgets('read after the wall showed: the wall shows them once read', (tester) async {
    Completer<void>? slow;
    final held = BgmIndexWallMemory.store = BgmIndexWallChoicesStore.memory(beforeRead: () async => slow?.future);
    await held.save(1000, const BgmIndexWallChoices(sort: BgmIndexSort.score, manage: true));
    slow = Completer();
    await show(tester, 1000);
    // The wall is up with the defaults; then the read comes back, and nothing else builds the wall again.
    expect(byScore(tester), isFalse);
    slow.complete();
    await tester.pumpAndSettle();
    expect(byScore(tester), isTrue);
    expect(find.byKey(_editor), findsOneWidget);
  });

  testWidgets("an account change on a work page: its manage mode is the new account's, and kept for it", (
    tester,
  ) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    final app = BgmTestApp(forum);
    await app.pump(
      tester,
      (repo) => BgmIndexWallPage(
        fid: 10,
        repository: repo,
        dataSaver: DataSaverMode.always,
        currentUid: () => forum.uid,
      ),
      currentUid: () => forum.uid,
    );
    await tester.tap(find.byKey(const ValueKey('bgmindex-wall-manage')));
    await tester.pumpAndSettle();
    await tester.tap(_poster(5001));
    await tester.pumpAndSettle();
    expect(_isSelected(tester, _workManage), isTrue);

    // 1001 logs in on the work page (the wall under it starts over only once it shows again).
    app.auth.switchTo(1001);
    await tester.pumpAndSettle();
    expect(_isSelected(tester, _workManage), isFalse, reason: "1001's default, not 1000's choice");

    await tester.tap(find.byKey(_workManage));
    await tester.pumpAndSettle();
    await store.pending;
    expect((await store.load(1001))?.manage, isTrue, reason: 'kept for 1001');
    expect((await store.load(1000))?.manage, isTrue, reason: "1000's choice untouched");
  });

  test('a choice made while the kept ones are read is not undone', () async {
    await store.save(1000, const BgmIndexWallChoices(sort: BgmIndexSort.name, manage: true));
    final restored = BgmIndexWallMemory.restore(1000);
    // Chosen before the read comes back.
    BgmIndexWallMemory.sort = BgmIndexSort.score;
    expect(await restored, isFalse);
    expect((BgmIndexWallMemory.sort, BgmIndexWallMemory.manage), (BgmIndexSort.score, false));
    // What was chosen is what is kept now.
    expect((await store.load(1000))?.sort, BgmIndexSort.score);
  });

  test("an account removed from this device: the app's store forgets its choices, not another's", () async {
    // The store the storage layer reaches is the app's, which the walls use ([BgmIndexWallMemory.store]).
    expect(identical(BgmIndexWallChoicesStore.app, store), isTrue);
    await store.save(1000, const BgmIndexWallChoices(sort: BgmIndexSort.score, manage: true));
    await store.save(1001, const BgmIndexWallChoices(manage: true));
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await StorageProvider(db, {}, {}).deleteCookiesByUids([1000]);
    await store.pending;
    expect(await store.load(1000), isNull);
    expect((await store.load(1001))?.manage, isTrue);
  });

  group('the store', () {
    late Directory dir;
    late BgmIndexWallChoicesStore files;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('bgmindex_wall_choices');
      files = BgmIndexWallChoicesStore(directory: () async => dir);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    File fileOf(int uid) => File('${dir.path}${Platform.pathSeparator}$uid.json');

    test('kept per account, read by a new store; another account has none', () async {
      await files.save(1000, const BgmIndexWallChoices(sort: BgmIndexSort.air, manage: true));
      final again = BgmIndexWallChoicesStore(directory: () async => dir);
      final kept = await again.load(1000);
      expect((kept?.sort, kept?.manage), (BgmIndexSort.air, true));
      expect(await again.load(1001), isNull);
      expect(fileOf(1000).existsSync(), isTrue);
      expect(File('${fileOf(1000).path}.tmp').existsSync(), isFalse);
    });

    test('a guest keeps nothing', () async {
      await files.save(0, const BgmIndexWallChoices(sort: BgmIndexSort.air));
      expect(dir.listSync(), isEmpty);
      expect(await files.load(0), isNull);
    });

    for (final (name, text) in [
      ('a file that does not parse', '{"v":1,"uid":1000,"sort":'),
      ('a file of another account', '{"v":1,"uid":1001,"sort":"score","manage":true}'),
      ('a file of another format', '{"v":2,"uid":1000,"sort":"score","manage":true}'),
      ('not an object', '["score"]'),
    ]) {
      test('$name gives the defaults', () async {
        fileOf(1000).writeAsStringSync(text);
        expect(await files.load(1000), isNull);
        // Replaced at the next write.
        await files.save(1000, const BgmIndexWallChoices(manage: true));
        expect((await files.load(1000))?.manage, isTrue);
      });
    }

    test('an order it does not know is the default order', () async {
      fileOf(1000).writeAsStringSync('{"v":1,"uid":1000,"sort":"later","manage":true}');
      final kept = await files.load(1000);
      expect((kept?.sort, kept?.manage), (BgmIndexSort.recent, true));
    });

    test(
      'an account removed from the device: its file is deleted, a write asked before cannot bring it back',
      () async {
        await files.save(1000, const BgmIndexWallChoices(manage: true));
        await files.save(1001, const BgmIndexWallChoices(sort: BgmIndexSort.score));
        // A write still queued when the account is removed runs first, then the file goes.
        final late = files.save(1000, const BgmIndexWallChoices(sort: BgmIndexSort.air));
        final forgotten = files.forget(1000);
        await late;
        await forgotten;
        expect(fileOf(1000).existsSync(), isFalse);
        expect(await files.load(1000), isNull);
        // Another account's file stays; forgetting an account without a file or a guest is no error.
        expect((await files.load(1001))?.sort, BgmIndexSort.score);
        await files.forget(1002);
        await files.forget(0);
      },
    );

    test('a directory that cannot be used: nothing kept, nothing thrown', () async {
      final broken = BgmIndexWallChoicesStore(directory: () async => throw const FileSystemException('no directory'));
      await broken.save(1000, const BgmIndexWallChoices(manage: true));
      expect(await broken.load(1000), isNull);
    });
  });
}
