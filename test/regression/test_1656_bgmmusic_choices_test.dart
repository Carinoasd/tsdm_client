/// The view, the order and the manage mode of the music walls, kept for each account on this device as the plugin's
/// page keeps them in the browser (music.js `store('view')`, `store('sort')`, `store('manage')`):
///
/// - The memory of the run ([BgmMusicMemory]): what an account chose comes back when a page opens for it at the next
///   run; another account gets the defaults; a choice made while the kept ones are read is not undone.
/// - An account removed from this device: the storage layer has the app's store forget its choices.
/// - The store: a file per account, never read for another; a file that does not parse, of another format or
///   account, or with a view or an order it does not know gives the defaults; a guest keeps nothing.
library;

import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

(BgmMusicView, BgmMusicSort, bool) _now() => (BgmMusicMemory.view, BgmMusicMemory.sort, BgmMusicMemory.manage);

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });

  late BgmMusicChoicesStore store;

  setUp(() {
    BgmMusicMemory.reset();
    store = BgmMusicMemory.store = BgmMusicChoicesStore.memory();
  });
  tearDown(() => BgmMusicMemory.store = null);

  /// The app started again: nothing of the run before but what the store kept.
  void nextRun() => BgmMusicMemory.reset();

  group('the memory of the run', () {
    test('what an account chose comes back at the next run', () async {
      expect(await BgmMusicMemory.restore(1000), isFalse, reason: 'nothing kept yet');
      BgmMusicMemory.view = BgmMusicView.artist;
      BgmMusicMemory.sort = BgmMusicSort.count;
      BgmMusicMemory.manage = true;
      await store.pending;

      nextRun();
      expect(_now(), (BgmMusicView.release, BgmMusicSort.recent, false));
      expect(await BgmMusicMemory.restore(1000), isTrue, reason: 'the page shows them once read');
      expect(_now(), (BgmMusicView.artist, BgmMusicSort.count, true));
      // Already the account's: nothing read, nothing to show again.
      expect(await BgmMusicMemory.restore(1000), isFalse);
    });

    test('another account gets the defaults, at the next run and when it logs in during the run', () async {
      await BgmMusicMemory.restore(1000);
      BgmMusicMemory.view = BgmMusicView.work;
      BgmMusicMemory.sort = BgmMusicSort.name;
      BgmMusicMemory.manage = true;
      await store.pending;

      nextRun();
      await BgmMusicMemory.restore(1001);
      expect(_now(), (BgmMusicView.release, BgmMusicSort.recent, false));

      // During a run: 1000's choices are up, then 1001 logs in.
      nextRun();
      await BgmMusicMemory.restore(1000);
      expect(_now(), (BgmMusicView.work, BgmMusicSort.name, true));
      final restored = BgmMusicMemory.restore(1001);
      // Set back at once, before the read of 1001's file comes back: no frame shows 1000's manage mode to 1001.
      expect(_now(), (BgmMusicView.release, BgmMusicSort.recent, false));
      expect(await restored, isFalse);
      // And 1000's choices are still kept.
      final kept = await store.load(1000);
      expect((kept?.view, kept?.sort, kept?.manage), (BgmMusicView.work, BgmMusicSort.name, true));
    });

    test('a choice made before any page opened is adopted by the first account', () async {
      BgmMusicMemory.sort = BgmMusicSort.date;
      await BgmMusicMemory.restore(1000);
      expect(BgmMusicMemory.sort, BgmMusicSort.date);
    });

    test('a choice made while the kept ones are read is not undone', () async {
      await store.save(1000, const BgmMusicChoices(view: BgmMusicView.artist, sort: BgmMusicSort.name, manage: true));
      final restored = BgmMusicMemory.restore(1000);
      // Chosen before the read comes back.
      BgmMusicMemory.sort = BgmMusicSort.count;
      expect(await restored, isFalse);
      expect(_now(), (BgmMusicView.release, BgmMusicSort.count, false));
      // What was chosen is what is kept now.
      await store.pending;
      expect((await store.load(1000))?.sort, BgmMusicSort.count);
    });

    test('an account switched to while the file of the one before is read: that file is not shown', () async {
      final slow = Completer<void>();
      final held = BgmMusicMemory.store = BgmMusicChoicesStore.memory(beforeRead: () => slow.future);
      unawaited(held.save(1000, const BgmMusicChoices(manage: true)));
      final first = BgmMusicMemory.restore(1000);
      final second = BgmMusicMemory.restore(1001);
      slow.complete();
      expect(await first, isFalse);
      expect(await second, isFalse);
      expect(BgmMusicMemory.manage, isFalse, reason: "1000's manage mode is not 1001's");
    });

    test('a guest keeps the choices for the run only', () async {
      await BgmMusicMemory.restore(0);
      BgmMusicMemory.view = BgmMusicView.work;
      await store.pending;
      expect(BgmMusicMemory.view, BgmMusicView.work);
      expect(await store.load(0), isNull);
      nextRun();
      await BgmMusicMemory.restore(0);
      expect(BgmMusicMemory.view, BgmMusicView.release);
    });

    test('without a store the choices last for the run', () async {
      BgmMusicMemory.store = null;
      expect(BgmMusicChoicesStore.app, isNull, reason: 'none registered in this test');
      await BgmMusicMemory.restore(1000);
      BgmMusicMemory.manage = true;
      expect(BgmMusicMemory.manage, isTrue);
    });
  });

  test("an account removed from this device: the app's store forgets its choices, not another's", () async {
    // The store the storage layer reaches is the app's, which the pages use ([BgmMusicMemory.store]).
    expect(identical(BgmMusicChoicesStore.app, store), isTrue);
    await store.save(1000, const BgmMusicChoices(sort: BgmMusicSort.count, manage: true));
    await store.save(1001, const BgmMusicChoices(manage: true));
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await StorageProvider(db, {}, {}).deleteCookiesByUids([1000]);
    await store.pending;
    expect(await store.load(1000), isNull);
    expect((await store.load(1001))?.manage, isTrue);
  });

  group('the store', () {
    late Directory dir;
    late BgmMusicChoicesStore files;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('bgmmusic_wall_choices');
      files = BgmMusicChoicesStore(directory: () async => dir);
    });
    tearDown(() => dir.deleteSync(recursive: true));

    File fileOf(int uid) => File('${dir.path}${Platform.pathSeparator}$uid.json');

    test('kept per account, read by a new store; another account has none', () async {
      await files.save(1000, const BgmMusicChoices(view: BgmMusicView.work, sort: BgmMusicSort.date, manage: true));
      final again = BgmMusicChoicesStore(directory: () async => dir);
      final kept = await again.load(1000);
      expect((kept?.view, kept?.sort, kept?.manage), (BgmMusicView.work, BgmMusicSort.date, true));
      expect(await again.load(1001), isNull);
      expect(fileOf(1000).existsSync(), isTrue);
      expect(File('${fileOf(1000).path}.tmp').existsSync(), isFalse);
    });

    test('a directory that is not there yet is made at the first write', () async {
      final deep = Directory('${dir.path}${Platform.pathSeparator}a${Platform.pathSeparator}b');
      final store = BgmMusicChoicesStore(directory: () async => deep);
      expect(await store.load(1000), isNull);
      await store.save(1000, const BgmMusicChoices(manage: true));
      expect((await store.load(1000))?.manage, isTrue);
    });

    test('a guest keeps nothing', () async {
      await files.save(0, const BgmMusicChoices(sort: BgmMusicSort.date));
      expect(dir.listSync(), isEmpty);
      expect(await files.load(0), isNull);
    });

    for (final (name, text) in [
      ('a file that does not parse', '{"v":1,"uid":1000,"sort":'),
      ('a file of another account', '{"v":1,"uid":1001,"view":"work","sort":"count","manage":true}'),
      ('a file of another format', '{"v":2,"uid":1000,"view":"work","sort":"count","manage":true}'),
      ('not an object', '["count"]'),
    ]) {
      test('$name gives the defaults', () async {
        fileOf(1000).writeAsStringSync(text);
        expect(await files.load(1000), isNull);
        // Replaced at the next write.
        await files.save(1000, const BgmMusicChoices(manage: true));
        expect((await files.load(1000))?.manage, isTrue);
      });
    }

    test('a view or an order it does not know is the default one; the rest is kept', () async {
      fileOf(1000).writeAsStringSync('{"v":1,"uid":1000,"view":"label","sort":"later","manage":true}');
      final kept = await files.load(1000);
      expect((kept?.view, kept?.sort, kept?.manage), (BgmMusicView.release, BgmMusicSort.recent, true));
      fileOf(1000).writeAsStringSync('{"v":1,"uid":1000,"view":7,"sort":null,"manage":"yes"}');
      final odd = await files.load(1000);
      expect((odd?.view, odd?.sort, odd?.manage), (BgmMusicView.release, BgmMusicSort.recent, false));
    });

    test(
      'an account removed from the device: its file is deleted, a write asked before cannot bring it back',
      () async {
        await files.save(1000, const BgmMusicChoices(manage: true));
        await files.save(1001, const BgmMusicChoices(sort: BgmMusicSort.count));
        // A write still queued when the account is removed runs first, then the file goes.
        final late = files.save(1000, const BgmMusicChoices(sort: BgmMusicSort.date));
        final forgotten = files.forget(1000);
        await late;
        await forgotten;
        expect(fileOf(1000).existsSync(), isFalse);
        expect(await files.load(1000), isNull);
        // Another account's file stays; forgetting an account without a file or a guest is no error.
        expect((await files.load(1001))?.sort, BgmMusicSort.count);
        await files.forget(1002);
        await files.forget(0);
      },
    );

    test('a file that cannot be written or read is told as nothing kept, without an error', () async {
      // The directory is a file: every write and read under it fails.
      final blocked = File('${dir.path}${Platform.pathSeparator}blocked')..writeAsStringSync('x');
      final store = BgmMusicChoicesStore(directory: () async => Directory(blocked.path));
      await store.save(1000, const BgmMusicChoices(manage: true));
      expect(await store.load(1000), isNull);
      await store.forget(1000);
    });
  });
}
