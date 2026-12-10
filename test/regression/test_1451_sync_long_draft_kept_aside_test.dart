/// Cross-device sync of the local drafts: a draft too large for the document (over `syncDraftMaxBytes` even without
/// its editor document) stays on its device, and the forum keeps the older, shorter version sent before. Another
/// device still holds that version: once it writes it again, or deletes it, its item is the later one and replaced or
/// deleted the long draft, whose text no other device ever held.
///
/// * such a draft is kept aside first (`LocalDraftKey.backupAt`, stamped with its own time, as the autosaver does):
///   the other device's version is in place, the long one is listed among the drafts; an ordinary draft and a draft
///   of the form alike, a deletion too;
/// * the same item applied twice (a second run, a refused write merged once more) leaves one copy; the copy stays on
///   its device, is no deletion, and the forum's document is not changed by it;
/// * the copy never lands on another draft kept aside, nor on a key the forum's document holds a record for (the
///   record would delete it at the next run); the same draft kept aside already is the copy;
/// * with the app's own stores: the copy is listed as an earlier version, the editor of the target offers the other
///   device's version, and the copy when it is opened from the list;
/// * as before: a draft that went with the sync (under the limit, or only without its editor document) is replaced
///   or deleted without a copy, a long draft later than the forum's item stays, the same content is no copy, and a
///   draft kept aside already goes as the forum says.
///
/// Synthetic data, no real account or forum.
library;

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rxdart/rxdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/local_draft/utils/draft_autosaver.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/sync/models/sync_document.dart';
import 'package:tsdm_client/features/sync/repository/sync_api.dart';
import 'package:tsdm_client/features/sync/repository/sync_local_store.dart';
import 'package:tsdm_client/features/sync/repository/sync_repository.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

const _uid = 1000;

/// A forum that answers from [pullAnswer] and the queued [pushAnswers] (the last one stays), and records every write.
final class _FakeApi implements SyncApi {
  SyncPullAnswer pullAnswer = const SyncPulled(updated: 0, data: null, formhash: 'XXXXXXXX', uid: _uid);
  final pushAnswers = <SyncPushAnswer>[];
  final pushes = <String>[];

  @override
  Future<SyncPullAnswer> pull(int uid) async => pullAnswer;

  @override
  Future<SyncPushAnswer> push(
    int uid, {
    required String data,
    required int baseUpdated,
    required String formhash,
  }) async {
    pushes.add(data);
    final current = pullAnswer is SyncPulled ? (pullAnswer as SyncPulled).updated : 0;
    final answer = pushAnswers.isEmpty
        ? SyncPushed(current + 1)
        : (pushAnswers.length > 1 ? pushAnswers.removeAt(0) : pushAnswers.first);
    if (answer is SyncPushed) {
      pullAnswer = SyncPulled(updated: answer.updated, data: data, formhash: 'XXXXXXXX', uid: _uid);
    }
    return answer;
  }

  /// The drafts of the document the forum holds.
  Map<String, Map<String, dynamic>> get drafts => SyncDocument.parse((pullAnswer as SyncPulled).data).items('drafts');

  /// Another device wrote [drafts].
  void remote(Map<String, Map<String, dynamic>> drafts, {int updated = 5}) => pullAnswer = SyncPulled(
    updated: updated,
    data: jsonEncode({'drafts': drafts}),
    formhash: 'XXXXXXXX',
    uid: _uid,
  );
}

final class _Auth extends Fake implements AuthenticationRepository {
  final _status = BehaviorSubject<AuthStatus>.seeded(
    const AuthStatusAuthed(UserLoginInfo(username: 'Alice', uid: _uid)),
  );

  @override
  int? get effectiveCurrentUid => _uid;

  @override
  Stream<AuthStatus> get status => _status.stream;

  @override
  Future<void> dispose() => _status.close();
}

/// A text of [chars] Chinese characters: three bytes each in the document.
String _text(int chars) => '字' * chars;

/// The reply to thread [tid] written at [updated]; [rich] with the editor's document of [body].
LocalDraft _reply(String tid, int updated, String body, {bool rich = false}) => LocalDraft(
  key: LocalDraftKey.threadReply(tid),
  body: body,
  delta: rich
      ? jsonEncode([
          {'insert': '$body\n'},
        ])
      : null,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(updated),
);

/// The new thread of forum 11 written in the form at [updated], with [intro] in its multi-line field.
LocalDraft _formThread(int updated, String intro) => LocalDraft(
  key: LocalDraftKey.newThread('11'),
  // The values as text, as the form's summary writes them.
  body: 'Title: A title\nIntro:\n$intro',
  updatedAt: DateTime.fromMillisecondsSinceEpoch(updated),
  fid: '11',
  title: 'A forum',
  typeId: '3',
  threadKind: 'normal',
  formPost: {
    'tpl': 1,
    'values': {'title': 'A title', 'intro': intro},
    'price': '0',
  },
);

Map<String, dynamic> _item(int updated, String body) => {'updated': updated, 'body': body};

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });

  late _FakeApi api;
  late MemorySyncLocalStore store;
  late DateTime now;
  late int t;

  SyncRepository repo() => SyncRepository(api: api, store: store, enabled: () => true, now: () => now);

  Map<String, LocalDraft> drafts() => store.draftsByUid[_uid]!;

  Iterable<String> draftWrites() => store.writes.where((w) => w.contains('Draft'));

  setUp(() {
    api = _FakeApi();
    store = MemorySyncLocalStore();
    now = DateTime.fromMillisecondsSinceEpoch(1700000000000);
    t = now.millisecondsSinceEpoch;
  });

  group('a draft too large to go with the sync', () {
    test("the forum's older version written again on another device is taken, the long draft kept aside", () async {
      // Both devices hold the short draft.
      store.draftsByUid[_uid] = {'reply:1': _reply('1', t - 3000, 'short')};
      expect(await repo().pull(_uid), SyncOutcome.pushed);
      // It grows past the limit here: it stays on this device, the forum keeps the short one.
      final long = _reply('1', t - 2000, _text(3000), rich: true);
      drafts()['reply:1'] = long;
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(api.drafts, {'reply:1': _item(t - 3000, 'short')});
      expect(draftWrites(), isEmpty);
      // The other device, still holding the short one, writes it again.
      api.remote({'reply:1': _item(t - 1000, 'short, written on')}, updated: 9);
      expect(await repo().pull(_uid), SyncOutcome.upToDate);

      final key = LocalDraftKey.threadReply('1');
      expect(drafts().keys, unorderedEquals(['reply:1', 'reply:1~${t - 2000}']));
      expect(drafts()['reply:1']!.body, 'short, written on');
      expect(drafts()['reply:1']!.updatedAt.millisecondsSinceEpoch, t - 1000);
      final aside = drafts()['reply:1~${t - 2000}']!;
      expect(aside.key, key.backupAt(t - 2000));
      expect(aside.key.isBackup, isTrue);
      expect(aside.key.target, key);
      expect(aside.body, long.body);
      expect(aside.delta, long.delta);
      expect(aside.updatedAt, long.updatedAt);
      expect(draftWrites(), ['saveDraft reply:1~${t - 2000}', 'saveDraft reply:1']);
      expect(store.draftsSeenByUid[_uid], {'reply:1', 'reply:1~${t - 2000}'});
    });

    test('a draft of the form: kept aside with its form', () async {
      final long = _formThread(t - 2000, _text(1500));
      store.draftsByUid[_uid] = {'thread:11': long};
      final theirs = draftToItem(_formThread(t - 1000, 'short'));
      api.remote({'thread:11': theirs});
      expect(await repo().pull(_uid), SyncOutcome.upToDate);

      expect(drafts().keys, unorderedEquals(['thread:11', 'thread:11~${t - 2000}']));
      expect(drafts()['thread:11']!.formPost, theirs['formPost']);
      final aside = drafts()['thread:11~${t - 2000}']!;
      expect(aside.key, LocalDraftKey.newThread('11').backupAt(t - 2000));
      expect(aside.sameContent(long), isTrue);
      expect(aside.formPost, long.formPost);
      expect(aside.toJson(), long.toJson(), reason: 'its forum, name, thread type and kind with it');
    });

    test('a deletion of another device: the draft of the target goes, the long one is kept aside', () async {
      final long = _reply('1', t - 2000, _text(3000));
      store.draftsByUid[_uid] = {'reply:1': long};
      api.remote({'reply:1': SyncDocument.tombstone(t - 1000)});
      expect(await repo().pull(_uid), SyncOutcome.upToDate);

      expect(drafts().keys, ['reply:1~${t - 2000}']);
      expect(drafts().values.single.body, long.body);
      expect(drafts().values.single.updatedAt, long.updatedAt);
      expect(draftWrites(), ['deleteDraft reply:1', 'saveDraft reply:1~${t - 2000}']);
      expect(store.draftsSeenByUid[_uid], {'reply:1', 'reply:1~${t - 2000}'});
    });

    test("a field of the forum's item this version does not read counts in the limit as when sending", () async {
      // Written by a version that keeps more in an item: carried on the item sent from here, which then is too large.
      final later = {'later': 'x' * 200};
      api.remote({
        'reply:1': {..._item(t - 3000, 'short'), ...later},
      });
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      final long = _reply('1', t - 2000, _text(2700));
      expect(utf8.encode(jsonEncode(draftToItem(long))).length, lessThan(syncDraftMaxBytes), reason: 'fits alone');
      drafts()['reply:1'] = long;
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(api.drafts['reply:1']!['body'], 'short', reason: 'did not go');
      api.remote({
        'reply:1': {..._item(t - 1000, 'theirs'), ...later},
      }, updated: 9);
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(drafts().keys, unorderedEquals(['reply:1', 'reply:1~${t - 2000}']));
      expect(drafts()['reply:1']!.body, 'theirs');
      expect(drafts()['reply:1~${t - 2000}']!.body, long.body);
    });

    test('the same item applied by a second run leaves one copy, which stays on its device', () async {
      store.draftsByUid[_uid] = {'reply:1': _reply('1', t - 2000, _text(3000), rich: true)};
      final theirs = {'reply:1': _item(t - 1000, 'theirs'), 'reply:9': SyncDocument.tombstone(t - 1000)};
      api.remote(theirs);
      await repo().pull(_uid);
      expect(draftWrites(), ['saveDraft reply:1~${t - 2000}', 'saveDraft reply:1']);
      store.writes.clear();

      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(await repo().pushNow(_uid), SyncOutcome.upToDate);
      expect(draftWrites(), isEmpty);
      expect(drafts().keys, unorderedEquals(['reply:1', 'reply:1~${t - 2000}']));
      // Neither sent nor recorded as deleted: the forum's document is as the other device wrote it.
      expect(api.pushes, isEmpty);
      expect(api.drafts, theirs);
    });

    test('a refused write merged once more applies the item twice: one copy', () async {
      store.draftsByUid[_uid] = {
        'reply:1': _reply('1', t - 2000, _text(3000)),
        'reply:2': _reply('2', t - 500, 'written here'),
      };
      final theirs = {'reply:1': _item(t - 1000, 'theirs')};
      api
        ..remote(theirs)
        ..pushAnswers.addAll([
          SyncConflict(updated: 6, data: jsonEncode({'drafts': theirs})),
          const SyncPushed(7),
        ]);
      expect(await repo().pull(_uid), SyncOutcome.pushed);
      expect(api.pushes, hasLength(2));
      expect(draftWrites(), ['saveDraft reply:1~${t - 2000}', 'saveDraft reply:1']);
      expect(drafts().keys, unorderedEquals(['reply:1', 'reply:1~${t - 2000}', 'reply:2']));
      expect(api.drafts, {'reply:1': _item(t - 1000, 'theirs'), 'reply:2': _item(t - 500, 'written here')});
    });
  });

  group('the key of the copy', () {
    test('the same draft kept aside already is the copy: no second one', () async {
      final long = _reply('1', t - 2000, _text(3000));
      store.draftsByUid[_uid] = {
        'reply:1': long,
        'reply:1~${t - 2000}': long.withKey(long.key.backupAt(t - 2000)),
      };
      api.remote({'reply:1': _item(t - 1000, 'theirs')});
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(drafts().keys, unorderedEquals(['reply:1', 'reply:1~${t - 2000}']));
      expect(drafts()['reply:1']!.body, 'theirs');
      expect(drafts()['reply:1~${t - 2000}']!.body, long.body);
    });

    test('another draft kept aside at the same millisecond keeps its key: the copy goes a millisecond later', () async {
      final long = _reply('1', t - 2000, _text(3000));
      final other = _reply('1', t - 2000, '另${_text(3000)}').withKey(long.key.backupAt(t - 2000));
      store.draftsByUid[_uid] = {'reply:1': long, 'reply:1~${t - 2000}': other};
      api.remote({'reply:1': _item(t - 1000, 'theirs')});
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(drafts().keys, unorderedEquals(['reply:1', 'reply:1~${t - 2000}', 'reply:1~${t - 1999}']));
      expect(drafts()['reply:1~${t - 2000}'], same(other));
      final aside = drafts()['reply:1~${t - 1999}']!;
      expect(aside.key, long.key.backupAt(t - 1999));
      expect(aside.body, long.body);
      expect(aside.updatedAt, long.updatedAt, reason: 'the time it was written stays');
    });

    test("a key the forum's document holds a record for is not taken: the copy outlives the next run", () async {
      final long = _reply('1', t - 2000, _text(3000));
      store.draftsByUid[_uid] = {'reply:1': long};
      // A draft kept aside at the same time was deleted before, on this device or another.
      api.remote({'reply:1': _item(t - 1000, 'theirs'), 'reply:1~${t - 2000}': SyncDocument.tombstone(t - 1500)});
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(drafts().keys, unorderedEquals(['reply:1', 'reply:1~${t - 1999}']));
      store.writes.clear();
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(draftWrites(), isEmpty);
      expect(drafts()['reply:1~${t - 1999}']!.body, long.body);
    });
  });

  test(
    'with the app stores: the copy is listed as an earlier version, and offered when opened from the list',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      final storage = StorageProvider(db, {}, {});
      final settings = SettingsRepository(storage);
      await settings.init();
      final blocks = UserBlockRepository(storage);
      final auth = _Auth();
      final localDrafts = LocalDraftStore.memory();
      getIt.registerSingleton<LocalDraftStore>(localDrafts);
      addTearDown(() async {
        await getIt.unregister<LocalDraftStore>();
        await localDrafts.dispose();
        await auth.dispose();
        await blocks.dispose();
        await settings.dispose();
        await db.close();
      });
      final repository = SyncRepository(
        api: api,
        store: StorageSyncLocalStore(storage: storage, settings: settings, blocks: blocks, authentication: auth),
        enabled: () => true,
        now: () => now,
      );

      final long = _formThread(t - 2000, _text(1500));
      localDrafts.save(_uid, long);
      api.remote({'thread:11': draftToItem(_formThread(t - 1000, 'short'))});
      expect(await repository.pull(_uid), SyncOutcome.upToDate);

      // The list of drafts: the newest first, the long one marked as kept aside.
      final listed = await localDrafts.list(_uid);
      expect([for (final d in listed) d.key.value], ['thread:11', 'thread:11~${t - 2000}']);
      expect(listed.last.key.isBackup, isTrue);
      expect(listed.last.toJson(), long.toJson());

      // The editor of the target offers the other device's version; the copy once it is opened from the list, and it
      // goes back to its target when taken.
      final saver = DraftAutosaver(read: () => (uid: _uid, key: long.key, draft: null));
      addTearDown(saver.dispose);
      await saver.offerStored(_uid, (key) => key == long.key);
      expect(saver.offer.value?.draft.body, contains('short'));
      localDrafts.preferNext(_uid, listed.last.key);
      await saver.offerStored(_uid, (key) => key == long.key);
      expect(saver.offer.value?.draft.formPost, long.formPost);
      expect(saver.takeOffer()?.body, long.body);
      // The other device's version, which the copy restored replaces, is kept aside in turn (test_1480).
      expect([
        for (final d in await localDrafts.list(_uid)) d.key.value,
      ], unorderedEquals(['thread:11', 'thread:11~${t - 1000}']));
      expect((await localDrafts.load(_uid, LocalDraftKey.parse('thread:11~${t - 1000}')!))?.body, contains('short'));

      // Nothing of it reached the forum.
      expect(api.pushes, isEmpty);
    },
  );

  group('as before', () {
    test('a draft that went with the sync is replaced or deleted without a copy', () async {
      store.draftsByUid[_uid] = {
        'reply:1': _reply('1', t - 2000, 'mine', rich: true),
        'reply:2': _reply('2', t - 2000, 'mine'),
        'thread:11': _formThread(t - 2000, 'mine'),
      };
      api.remote({
        'reply:1': _item(t - 1000, 'theirs'),
        'reply:2': SyncDocument.tombstone(t - 1000),
        'thread:11': draftToItem(_formThread(t - 1000, 'theirs')),
      });
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(drafts().keys, unorderedEquals(['reply:1', 'thread:11']));
      expect(drafts()['reply:1']!.body, 'theirs');
      expect(drafts()['thread:11']!.body, contains('theirs'));
      expect(draftWrites(), ['deleteDraft reply:2', 'saveDraft reply:1', 'saveDraft thread:11']);
    });

    test('a draft that went without its editor document only: its text went, no copy', () async {
      // Over the limit with its editor document, under it without.
      final mine = _reply('1', t - 2000, _text(1500), rich: true);
      store.draftsByUid[_uid] = {'reply:1': mine, 'reply:2': _reply('2', t - 2000, _text(1500), rich: true)};
      expect(await repo().pull(_uid), SyncOutcome.pushed);
      expect(api.drafts['reply:1'], _item(t - 2000, mine.body));
      expect(drafts()['reply:1']!.delta, isNotNull, reason: 'the same time leaves the draft with its document');
      // Written on and deleted on the other device, which holds the text.
      api.remote({'reply:1': _item(t - 1000, '${mine.body} and more'), 'reply:2': SyncDocument.tombstone(t - 1000)});
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(drafts().keys, ['reply:1']);
      expect(drafts()['reply:1']!.body, '${mine.body} and more');
      expect(draftWrites(), ['deleteDraft reply:2', 'saveDraft reply:1']);
    });

    test("a long draft later than the forum's item stays, with no copy", () async {
      final long = _reply('1', t - 500, _text(3000), rich: true);
      store.draftsByUid[_uid] = {'reply:1': long, 'reply:2': _reply('2', t - 500, _text(3000))};
      api.remote({'reply:1': _item(t - 1000, 'theirs'), 'reply:2': SyncDocument.tombstone(t - 1000)});
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(drafts().keys, ['reply:1', 'reply:2']);
      expect(drafts()['reply:1'], same(long));
      expect(draftWrites(), isEmpty);
    });

    test('the same content written later elsewhere is no copy', () async {
      final long = _reply('1', t - 2000, _text(3000));
      store.draftsByUid[_uid] = {'reply:1': long};
      // A device that sends more in an item than this one does.
      api.remote({
        'reply:1': {...draftToItem(long), 'updated': t - 1000},
      });
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(drafts().keys, ['reply:1']);
      expect(drafts()['reply:1']!.updatedAt.millisecondsSinceEpoch, t - 1000);
      expect(drafts()['reply:1']!.sameContent(long), isTrue);
      expect(draftWrites(), ['saveDraft reply:1']);
    });

    test('a long draft kept aside already goes as the forum says', () async {
      final key = LocalDraftKey.threadReply('1');
      store.draftsByUid[_uid] = {
        for (final stamp in [t - 3000, t - 2000])
          'reply:1~$stamp': _reply('1', stamp, _text(3000)).withKey(key.backupAt(stamp)),
      };
      api.remote({
        'reply:1~${t - 3000}': SyncDocument.tombstone(t - 1000),
        'reply:1~${t - 2000}': _item(t - 1000, 'theirs'),
      });
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(drafts().keys, ['reply:1~${t - 2000}']);
      expect(drafts().values.single.body, 'theirs');
      expect(draftWrites(), ['deleteDraft reply:1~${t - 3000}', 'saveDraft reply:1~${t - 2000}']);
      // No write at every run after.
      store.writes.clear();
      expect(await repo().pull(_uid), SyncOutcome.upToDate);
      expect(draftWrites(), isEmpty);
    });
  });
}
