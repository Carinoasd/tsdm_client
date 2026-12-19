/// The index the pages of the music index share ([BgmMusicIndexSource]):
///
/// - It asks the plugin for the board it was made for (every music board without one) and prepares the answer; an
///   answer that is no index says why.
/// - What is shown stays until the next answer comes; a read that got no answer keeps it and tells the page that
///   asked; any other refusal replaces it.
/// - The answer of an older read never replaces that of a newer one.
/// - Another account logged in: nothing of the account before is shown, the pages are told, and nothing more is read
///   for it.
/// - It reads again only when the index changed through the app since its latest read ([bgmMusicChanges]).
/// - It lives as long as a page uses it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_index_source.dart';
import 'package:tsdm_client/instance.dart';

import 'fixtures/bgmmusic_pages.dart';

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });
  setUp(BgmMusicRepository.resetMemory);

  late MusicFakeForum forum;

  BgmMusicIndexSource sourceOf({int? fid}) {
    final source = BgmMusicIndexSource(repository: forum.repo(), fid: fid)..retain();
    addTearDown(() {
      if (!source.disposed) source.release();
    });
    return source;
  }

  setUp(() => forum = MusicFakeForum(wall: musicMemberWall));

  group('asking', () {
    test('the board it was made for; every music board without one', () async {
      final board = sourceOf(fid: 20);
      expect(board.index, isNull);
      expect(board.loading, isFalse);
      final read = board.load();
      expect(board.loading, isTrue);
      expect(await read, isTrue);
      expect(board.loading, isFalse);
      expect(board.index!.releases.map((e) => e.id), [7001, 7002, 7003, 7004, 7006, 3000000001]);
      expect(board.unavailable, isNull);
      expect(forum.gets.single, '$bgmMusicApiUrl&do=list&fid=20');

      for (final fid in [null, 0, -5]) {
        forum.gets.clear();
        final all = sourceOf(fid: fid);
        expect(all.fid, 0);
        await all.load();
        expect(forum.gets.single, '$bgmMusicApiUrl&do=list', reason: 'fid $fid');
      }
    });

    test('an editor may edit; a member may not', () async {
      final member = sourceOf(fid: 20);
      await member.load();
      expect(member.canEdit, isFalse);
      forum.wall = musicEditorWall;
      final editor = sourceOf(fid: 20);
      expect(editor.canEdit, isFalse, reason: 'not known before the answer');
      await editor.load();
      expect(editor.canEdit, isTrue);
      expect(editor.index!.unsorted.map((t) => t.tid), [1010, 1011]);
    });

    for (final (name, answer, check) in <(String, BgmMusicHttp?, void Function(BgmMusicAccess))>[
      (
        'a board that is no music board',
        (status: 404, data: '{"error":"forum_disabled"}'),
        (a) => expect(a, isA<BgmMusicDisabled>()),
      ),
      (
        'a guest refused',
        (status: 403, data: '{"error":"no_permission","login":true}'),
        (a) => expect(a, isA<BgmMusicForbidden>().having((f) => f.login, 'login', isTrue)),
      ),
      (
        'a board with a password',
        (status: 403, data: '{"error":"forum_password","login":false}'),
        (a) => expect(a, isA<BgmMusicForbidden>().having((f) => f.code, 'code', 'forum_password')),
      ),
      ('no answer', null, (a) => expect(a, isA<BgmMusicUnanswered>())),
    ]) {
      test('$name: no index, and why', () async {
        forum.wall = () => answer;
        final source = sourceOf(fid: 20);
        // Nothing was shown before: the first read's failure is shown, also "no answer".
        expect(await source.load(), isTrue);
        expect(source.index, isNull);
        check(source.unavailable!);
        expect(source.loading, isFalse);
      });
    }
  });

  group('reading again', () {
    test('what is shown stays while the next answer is on its way, then is replaced', () async {
      final source = sourceOf(fid: 20);
      await source.load();
      final first = source.index;
      final held = Completer<Object?>();
      forum.wall = () => held.future;
      final read = source.load();
      expect(source.loading, isTrue);
      expect(source.index, same(first));
      held.complete(musicMemberWall()..['releases'] = <String, Object?>{});
      await read;
      expect(source.loading, isFalse);
      expect(source.index, isNot(same(first)));
      expect(source.index!.releases, isEmpty);
    });

    test('no answer this time: what was shown stays, and the page that asked is told', () async {
      final source = sourceOf(fid: 20);
      await source.load();
      final shown = source.index;
      forum.wall = () => null;
      expect(await source.load(), isFalse);
      expect(source.index, same(shown));
      expect(source.unavailable, isNull);
      expect(source.loading, isFalse);
    });

    test('a refusal replaces what was shown', () async {
      final source = sourceOf(fid: 20);
      await source.load();
      forum.wall = () => (status: 403, data: '{"error":"no_permission","login":false}');
      expect(await source.load(), isTrue);
      expect(source.index, isNull);
      expect(source.unavailable, isA<BgmMusicForbidden>());
      // And an index that comes back replaces the refusal.
      forum.wall = musicMemberWall;
      await source.load();
      expect(source.index, isNotNull);
      expect(source.unavailable, isNull);
    });

    test('the answer of an older read never replaces that of a newer one', () async {
      final source = sourceOf(fid: 20);
      final old = Completer<Object?>();
      final recent = Completer<Object?>();
      forum.wall = () => old.future;
      final first = source.load();
      forum.wall = () => recent.future;
      final second = source.load();
      recent.complete(musicMemberWall());
      await second;
      expect(source.index!.releases, hasLength(6));
      expect(source.loading, isFalse);
      // The older answer comes last: dropped.
      old.complete(musicMemberWall()..['releases'] = <String, Object?>{});
      await first;
      expect(source.index!.releases, hasLength(6));
      expect(source.loading, isFalse);
    });

    test('nor does the refusal of an older read', () async {
      final source = sourceOf(fid: 20);
      final old = Completer<Object?>();
      forum.wall = () => old.future;
      final first = source.load();
      forum.wall = musicMemberWall;
      await source.load();
      expect(source.index, isNotNull);
      old.complete((status: 403, data: '{"error":"no_permission","login":false}'));
      await first;
      expect(source.index, isNotNull);
      expect(source.unavailable, isNull);
      expect(source.loading, isFalse);
    });

    test('the listeners are told when a read starts and when it ends', () async {
      final source = sourceOf(fid: 20);
      final seen = <(bool, bool)>[];
      source.addListener(() => seen.add((source.loading, source.index != null)));
      await source.load();
      expect(seen, [(true, false), (false, true)]);
    });
  });

  group('the index changed through the app', () {
    test('read again only when it changed since the latest read started', () async {
      // Never read: nothing to read again.
      final source = sourceOf(fid: 20)..reloadIfChanged();
      expect(forum.walls, 0);
      await source.load();
      source.reloadIfChanged();
      expect(forum.walls, 1, reason: 'nothing changed');

      bgmMusicChanges.value++;
      source.reloadIfChanged();
      expect(forum.walls, 2);
      // Asked again while that read is out: it was asked after the change already.
      source.reloadIfChanged();
      expect(forum.walls, 2);
      await pumpEventQueue();
      expect(source.loading, isFalse);

      // A change during a read: that read was asked before it, so another one follows.
      final held = Completer<Object?>();
      forum.wall = () => held.future;
      final read = source.load();
      bgmMusicChanges.value++;
      source.reloadIfChanged();
      expect(forum.walls, 4);
      held.complete(musicMemberWall());
      await read;
      await pumpEventQueue();
    });

    test('the read after a change got no answer: the next page on top reads again, and is told', () async {
      final source = sourceOf(fid: 20);
      await source.load();
      final shown = source.index;
      // The one read after an edit meets a maintenance page.
      forum.wall = () => (status: 200, data: '<html>maintenance</html>');
      bgmMusicChanges.value++;
      var told = 0;
      source.reloadIfChanged(onUnanswered: () => told++);
      await pumpEventQueue();
      expect(forum.walls, 2);
      expect(told, 1);
      expect(source.index, same(shown), reason: 'what was shown stays');

      // The page below comes back on top: the change was not read yet, so it reads.
      forum.wall = musicMemberWall;
      source.reloadIfChanged(onUnanswered: () => told++);
      await pumpEventQueue();
      expect(forum.walls, 3);
      expect(told, 1);
      expect(source.index, isNot(same(shown)));
      // Read now: nothing more to do.
      source.reloadIfChanged();
      expect(forum.walls, 3);

      // A refresh without an answer and no change since: nothing to read again later.
      forum.wall = () => null;
      expect(await source.load(), isFalse);
      source.reloadIfChanged();
      expect(forum.walls, 4);
    });
  });

  group('another account', () {
    test('logged in before the read: nothing asked, nothing shown, the pages are told', () async {
      final source = sourceOf(fid: 20);
      await source.load();
      expect(source.index, isNotNull);
      forum.uid = 1001;
      var told = 0;
      source.addListener(() => told++);
      await source.load();
      expect(source.accountChanged, isTrue);
      expect(source.index, isNull, reason: "the other account's index is not shown to this one");
      expect(source.loading, isFalse);
      expect(told, greaterThan(0));
      expect(forum.walls, 1);
    });

    test('logged in while the answer is on its way: the answer is not shown', () async {
      final source = sourceOf(fid: 20);
      final held = Completer<Object?>();
      forum.wall = () => held.future;
      final read = source.load();
      forum.uid = 1001;
      held.complete(musicEditorWall());
      await read;
      expect(source.accountChanged, isTrue);
      expect(source.index, isNull);
      expect(source.canEdit, isFalse);
    });

    test('nothing more is read for the account before', () async {
      final source = sourceOf(fid: 20);
      forum.uid = 1001;
      await source.load();
      expect(source.accountChanged, isTrue);
      forum.uid = 1000;
      bgmMusicChanges.value++;
      source.reloadIfChanged();
      await source.load();
      expect(forum.walls, 0);
      expect(source.index, isNull);
    });
  });

  group('its life', () {
    test('disposed with its last user; an answer that comes after is dropped without an error', () async {
      final source = BgmMusicIndexSource(repository: forum.repo(), fid: 20)
        ..retain()
        ..retain();
      final held = Completer<Object?>();
      forum.wall = () => held.future;
      final read = source.load();
      source.release();
      expect(source.disposed, isFalse, reason: 'another page still shows it');
      source.release();
      expect(source.disposed, isTrue);
      held.complete(musicMemberWall());
      expect(await read, isTrue);
      expect(source.index, isNull);
      // Asked of a source nobody shows: nothing is read.
      await source.load();
      source.reloadIfChanged();
      expect(forum.walls, 1);
    });

    test('a large index is prepared away from the UI isolate and still shown', () async {
      final wall = musicMemberWall();
      final threads = wall['threads'] as List;
      final one = jsonEncode(threads.first);
      for (var i = 0; i < 1200; i++) {
        threads.add((jsonDecode(one) as Map<String, dynamic>)..['id'] = 20000 + i);
      }
      forum.wall = () => wall;
      final source = sourceOf(fid: 20);
      await source.load();
      expect(source.index!.wall.threads, hasLength(1207));
      expect(source.index!.entry(7001)!.threads.length, greaterThan(1200));
    });
  });
}
