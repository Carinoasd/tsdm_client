/// Whether a board is a music board and the music wall, through `BgmMusicRepository` (music index plugin `bgmmusic`
/// 1.7.0).
///
/// - The probe asks the plugin's bare page (`plugin.php?id=bgmmusic&fid=F&embed=1&frame=app&inajax=1`), not
///   `do=list`, which has no cheap form: the page holding `id="bgmmusic-app"` is a music board; the forum's "plugin
///   not found" text is a forum without the plugin; any other message of the forum at 200 (its `inajax` wrapper)
///   is a board that is none; no answer, an error status, an empty answer or a page that is not the forum's is no
///   answer.
/// - A definitive answer is asked once per board and account in a run; no plugin stops every other board of the
///   account for an hour, or until the plugin answers a wall; no answer is never kept; another account asks again;
///   two callers share one request.
/// - The wall (`do=list[&fid]`): its refusals (404 `forum_disabled`, 403 `forum_not_found`, 403 `no_permission` /
///   `forum_password` with `login`, no plugin, no answer) and what is kept of each; a wall tells that its boards
///   are music boards; above 64 KB it is decoded in another isolate.
/// - The repository is bound to its account: a request after the account changed, or an answer that came after, is
///   `IdentityChangedException`.
///
/// Fake transport only, with the made-up samples of test/data/bgmmusic.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/instance.dart';

String _sample(String name) => File('test/data/bgmmusic/$name').readAsStringSync();

/// A forum answering each GET with what [answer] gives for its url.
final class _Forum {
  _Forum(this.answer, {this.uid = 1000});

  final FutureOr<BgmMusicHttp?> Function(String url) answer;
  int? uid;
  final gets = <String>[];

  BgmMusicRepository repo() => BgmMusicRepository(
    currentUid: () => uid,
    get: (url) async {
      gets.add(url);
      return answer(url);
    },
  );
}

BgmMusicHttp _ok(String text) => (status: 200, data: text);

String _probeUrl(int fid) => '$bgmMusicPageUrl&fid=$fid&embed=1&frame=app&inajax=1';

/// The member's wall with [n] threads: larger than the isolate's threshold for 1000.
String _largeWall(int n) {
  final json = jsonDecode(_sample('list_member.json')) as Map<String, dynamic>;
  final thread = (json['threads'] as List).first as Map<String, dynamic>;
  json['threads'] = [
    for (var i = 0; i < n; i++) {...thread, 'id': 2000 + i, 's': '示例帖子 $i'},
  ];
  return jsonEncode(json);
}

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });
  setUp(BgmMusicRepository.resetMemory);

  group('A. the probe', () {
    test("a music board: the plugin's bare page, asked on the page's url", () async {
      final forum = _Forum((_) => _ok(_sample('probe_board.html')));
      final access = await forum.repo().probe(21);
      expect(access, isA<BgmMusicAvailable>());
      expect(forum.gets, [_probeUrl(21)]);
      expect(forum.gets.single, contains('plugin.php?id=bgmmusic&fid=21'));
      expect(forum.gets.single, isNot(contains('do=list')), reason: 'the wall has no cheap form');
      expect(forum.gets.single, isNot(contains('tsdmapp')));
    });

    test("another board: the forum's message, whatever its words", () async {
      for (final text in [
        _sample('probe_other.xml'),
        '<?xml version="1.0" encoding="utf-8"?>\n<root><![CDATA[This forum has no music index]]></root>',
        '<root><![CDATA[x]]></root>',
      ]) {
        BgmMusicRepository.resetMemory();
        final access = await _Forum((_) => _ok(text)).repo().probe(11);
        expect((access as BgmMusicDisabled).code, 'forum_disabled');
      }
    });

    test("a page that is not the forum's says nothing of the board: not kept, asked again", () async {
      for (final text in [
        '<html><body>Sign in to Wi-Fi</body></html>',
        '<html><body><div id="messagetext"><p>This forum has no music index</p></div></body></html>',
        'x',
      ]) {
        BgmMusicRepository.resetMemory();
        var portal = true;
        final forum = _Forum((_) => _ok(portal ? text : _sample('probe_board.html')));
        final repo = forum.repo();
        expect(await repo.probe(21), isA<BgmMusicUnanswered>(), reason: text);
        portal = false;
        expect(await repo.probe(21), isA<BgmMusicAvailable>(), reason: 'the board is not hidden for the run');
        expect(forum.gets, hasLength(2));
      }
    });

    test('a forum without the plugin: each of its texts', () async {
      for (final text in [_sample('plugin_missing.xml'), ...FormPostRepository.pluginMissingTexts]) {
        BgmMusicRepository.resetMemory();
        expect(await _Forum((_) => _ok('<p>$text</p>')).repo().probe(21), isA<BgmMusicPluginAbsent>(), reason: text);
      }
    });

    test('no answer this time: none, an error status, an empty answer, no text', () async {
      for (final answer in <BgmMusicHttp?>[
        null,
        (status: 500, data: 'Internal Server Error'),
        (status: 502, data: null),
        (status: 404, data: _sample('plugin_missing.xml')),
        (status: 403, data: _sample('probe_board.html')),
        (status: 302, data: ''),
        (status: 0, data: null),
        (status: 200, data: ''),
        (status: 200, data: ' \n'),
        (status: 200, data: null),
        (status: 200, data: const <String, dynamic>{'error': 'x'}),
      ]) {
        BgmMusicRepository.resetMemory();
        final forum = _Forum((_) => answer);
        final repo = forum.repo();
        expect(await repo.probe(21), isA<BgmMusicUnanswered>(), reason: '$answer');
        expect(await repo.probe(21), isA<BgmMusicUnanswered>());
        expect(forum.gets, hasLength(2), reason: 'not kept: asked again ($answer)');
      }
    });
  });

  group('B. what the probe keeps', () {
    test('a music board and another board: each asked once for the account', () async {
      final forum = _Forum((url) => _ok(_sample(url.contains('fid=21&') ? 'probe_board.html' : 'probe_other.xml')));
      final repo = forum.repo();
      expect(await repo.probe(21), isA<BgmMusicAvailable>());
      expect(await repo.probe(11), isA<BgmMusicDisabled>());
      expect(await repo.probe(21), isA<BgmMusicAvailable>());
      expect(await repo.probe(11), isA<BgmMusicDisabled>());
      // Another repository of the same account shares what was kept.
      expect(await forum.repo().probe(21), isA<BgmMusicAvailable>());
      expect(forum.gets, [_probeUrl(21), _probeUrl(11)]);
    });

    test('another account asks again', () async {
      final forum = _Forum((_) => _ok(_sample('probe_other.xml')));
      await forum.repo().probe(21);
      forum.uid = 1001;
      await forum.repo().probe(21);
      forum.uid = null;
      await forum.repo().probe(21);
      await forum.repo().probe(21);
      expect(forum.gets, hasLength(3), reason: 'uid 1000, uid 1001 and the guest');
    });

    test('no plugin: no board of the account is asked for an hour, then asked again', () async {
      var now = DateTime(2026, 12, 19, 10);
      BgmMusicRepository.now = () => now;
      var installed = false;
      final forum = _Forum((_) => _ok(_sample(installed ? 'probe_board.html' : 'plugin_missing.xml')));
      final repo = forum.repo();
      expect(await repo.probe(21), isA<BgmMusicPluginAbsent>());
      expect(await repo.probe(22), isA<BgmMusicPluginAbsent>());
      expect(await forum.repo().probe(23), isA<BgmMusicPluginAbsent>());
      expect(forum.gets, hasLength(1), reason: 'one question for the whole forum');

      installed = true;
      now = now.add(BgmMusicRepository.absentFor - const Duration(seconds: 1));
      expect(await repo.probe(21), isA<BgmMusicPluginAbsent>());
      expect(forum.gets, hasLength(1));

      now = now.add(const Duration(seconds: 1));
      expect(await repo.probe(21), isA<BgmMusicAvailable>());
      expect(await repo.probe(22), isA<BgmMusicAvailable>());
      expect(forum.gets, [_probeUrl(21), _probeUrl(21), _probeUrl(22)]);
      expect(BgmMusicRepository.absentFor, const Duration(hours: 1));
    });

    test('no plugin: what was kept of the boards of the account is dropped, another account is not touched', () async {
      var missing = false;
      final forum = _Forum((_) => _ok(_sample(missing ? 'plugin_missing.xml' : 'probe_board.html')));
      var now = DateTime(2026, 12, 19, 10);
      BgmMusicRepository.now = () => now;
      forum.uid = 1001;
      expect(await forum.repo().probe(21), isA<BgmMusicAvailable>());
      forum.uid = 1000;
      final repo = forum.repo();
      expect(await repo.probe(21), isA<BgmMusicAvailable>());
      missing = true;
      expect(await repo.probe(22), isA<BgmMusicPluginAbsent>());
      expect(await repo.probe(21), isA<BgmMusicPluginAbsent>(), reason: 'the plugin was turned off');
      now = now.add(BgmMusicRepository.absentFor);
      expect(await repo.probe(21), isA<BgmMusicPluginAbsent>(), reason: 'asked again, not answered from before');
      expect(forum.gets, hasLength(4));
      forum.uid = 1001;
      expect(await forum.repo().probe(21), isA<BgmMusicAvailable>(), reason: "the other account's own answer");
      expect(forum.gets, hasLength(4));
    });

    test('two callers share one request; a third after it asks no more', () async {
      final gate = Completer<BgmMusicHttp?>();
      final forum = _Forum((_) => gate.future);
      final repo = forum.repo();
      final first = repo.probe(21);
      final second = forum.repo().probe(21);
      final other = repo.probe(22);
      await pumpEventQueue();
      expect(forum.gets, [_probeUrl(21), _probeUrl(22)]);
      gate.complete(_ok(_sample('probe_board.html')));
      expect(await first, isA<BgmMusicAvailable>());
      expect(await second, isA<BgmMusicAvailable>());
      expect(await other, isA<BgmMusicAvailable>());
      expect(await repo.probe(21), isA<BgmMusicAvailable>());
      expect(forum.gets, hasLength(2));
    });

    test('two callers of a probe not answered: both told, the next one asks again', () async {
      final gate = Completer<BgmMusicHttp?>();
      var n = 0;
      final forum = _Forum((_) => ++n == 1 ? gate.future : _ok(_sample('probe_board.html')));
      final repo = forum.repo();
      final first = repo.probe(21);
      final second = repo.probe(21);
      gate.complete(null);
      expect(await first, isA<BgmMusicUnanswered>());
      expect(await second, isA<BgmMusicUnanswered>());
      expect(await repo.probe(21), isA<BgmMusicAvailable>());
      expect(forum.gets, hasLength(2));
    });
  });

  group('C. the wall', () {
    test('every music board: no fid sent, for none as for 0', () async {
      final forum = _Forum((_) => _ok(_sample('list_empty.json')));
      final repo = forum.repo();
      expect(await repo.wall(), isA<BgmMusicWallLoaded>());
      expect(await repo.wall(fid: 0), isA<BgmMusicWallLoaded>());
      expect(forum.gets, ['$bgmMusicApiUrl&do=list', '$bgmMusicApiUrl&do=list']);
      expect(forum.gets.first, isNot(contains('tsdmapp')));
    });

    test('a board: its wall, small ones decoded at once; its boards are then known as music boards', () async {
      final forum = _Forum((_) => _ok(_sample('list_member.json')));
      final repo = forum.repo();
      final result = await repo.wall(fid: 20);
      expect(forum.gets, ['$bgmMusicApiUrl&do=list&fid=20']);
      final wall = (result as BgmMusicWallLoaded).wall;
      expect(wall.threads, hasLength(7));
      expect(wall.releases[3000000001]!.source, 'ototoy');
      expect(BgmMusicRepository.wallsDecodedInIsolate, 0);
      // The board asked and the boards the wall names: not asked by the probe.
      expect(await repo.probe(20), isA<BgmMusicAvailable>());
      expect(await repo.probe(21), isA<BgmMusicAvailable>());
      expect(await repo.probe(22), isA<BgmMusicAvailable>());
      expect(forum.gets, hasLength(1));
    });

    test('a wall is asked every time, whatever was kept', () async {
      final forum = _Forum((_) => _ok(_sample('list_editor.json')));
      final repo = forum.repo();
      final first = (await repo.wall(fid: 21) as BgmMusicWallLoaded).wall;
      expect(first.info.canEdit, isTrue);
      expect(first.pending, 2);
      await repo.wall(fid: 21);
      expect(forum.gets, hasLength(2));
    });

    test('a JSON object dio decoded is read too', () async {
      final json = jsonDecode(_sample('list_member.json'));
      final result = await _Forum((_) => (status: 200, data: json)).repo().wall(fid: 20);
      expect((result as BgmMusicWallLoaded).wall.threads, hasLength(7));
    });

    test('a wall replaces what the probe kept of its board', () async {
      // The board was made a music board after the probe: the wall knows better.
      final forum = _Forum((url) => _ok(_sample(url.contains('do=list') ? 'list_editor.json' : 'probe_other.xml')));
      final repo = forum.repo();
      expect(await repo.probe(21), isA<BgmMusicDisabled>());
      expect(await repo.wall(fid: 21), isA<BgmMusicWallLoaded>());
      expect(await repo.probe(21), isA<BgmMusicAvailable>());
      expect(forum.gets, hasLength(2));
    });

    test('at the threshold decoded at once, above it in another isolate', () async {
      final large = _largeWall(1000);
      expect(large.length, greaterThan(BgmMusicRepository.isolateThreshold));
      expect(BgmMusicRepository.isolateThreshold, 64 * 1024);
      // Exactly the threshold: padded with blanks, which JSON allows.
      final small = _sample('list_member.json');
      final atThreshold = small.padRight(BgmMusicRepository.isolateThreshold);
      expect(atThreshold.length, BgmMusicRepository.isolateThreshold);
      final at = await _Forum((_) => _ok(atThreshold)).repo().wall(fid: 20);
      expect((at as BgmMusicWallLoaded).wall.threads, hasLength(7));
      expect(BgmMusicRepository.wallsDecodedInIsolate, 0);

      final over = await _Forum((_) => _ok('$atThreshold ')).repo().wall(fid: 20);
      expect((over as BgmMusicWallLoaded).wall.threads, hasLength(7));
      expect(BgmMusicRepository.wallsDecodedInIsolate, 1);

      final wall = ((await _Forum((_) => _ok(large)).repo().wall(fid: 20)) as BgmMusicWallLoaded).wall;
      expect(wall.threads, hasLength(1000));
      expect(wall.threads.last.tid, 2999);
      expect(wall.threads.last.subject, '示例帖子 999');
      expect(wall.releases[3000000001]!.id, 3000000001, reason: 'a ten-digit id through the isolate');
      expect(wall.info.forums[22], 'MV & Live');
      expect(BgmMusicRepository.wallsDecodedInIsolate, 2);
    });

    test('a large answer that is no wall: decoded in the isolate, then told as not answered', () async {
      final text = '<html>${'x' * BgmMusicRepository.isolateThreshold}</html>';
      final result = await _Forum((_) => _ok(text)).repo().wall(fid: 20);
      expect((result as BgmMusicWallUnavailable).access, isA<BgmMusicUnanswered>());
      expect(BgmMusicRepository.wallsDecodedInIsolate, 1);
    });
  });

  group('D. the refusals of the wall', () {
    test('404 forum_disabled: no music board there; kept for the board', () async {
      final forum = _Forum((_) => (status: 404, data: '{"error":"forum_disabled"}'));
      final repo = forum.repo();
      final access = (await repo.wall(fid: 11) as BgmMusicWallUnavailable).access;
      expect((access as BgmMusicDisabled).code, 'forum_disabled');
      expect((await repo.probe(11) as BgmMusicDisabled).code, 'forum_disabled');
      expect(forum.gets, hasLength(1));
    });

    // api.inc.php: `json_out(['error' => $denied ?: 'forum_not_found', 'login' => !$_G['uid']], 403)`.
    test('403 forum_not_found: music boards that cannot be shown; told as disabled with its code, kept', () async {
      for (final status in [403, 404]) {
        BgmMusicRepository.resetMemory();
        final forum = _Forum((_) => (status: status, data: '{"error":"forum_not_found","login":false}'));
        final repo = forum.repo();
        final access = (await repo.wall(fid: 20) as BgmMusicWallUnavailable).access;
        expect((access as BgmMusicDisabled).code, 'forum_not_found');
        expect((await repo.probe(20) as BgmMusicDisabled).code, 'forum_not_found');
        expect(forum.gets, hasLength(1));
      }
    });

    for (final (code, login) in [
      ('no_permission', true),
      ('no_permission', false),
      ('forum_password', true),
      ('forum_password', false),
    ]) {
      test('403 $code, ${login ? 'a guest' : 'a member'}: kept for the board', () async {
        final forum = _Forum((_) => (status: 403, data: jsonEncode({'error': code, 'login': login})));
        final repo = forum.repo();
        final forbidden = (await repo.wall(fid: 21) as BgmMusicWallUnavailable).access as BgmMusicForbidden;
        expect(forbidden.code, code);
        expect(forbidden.login, login);
        final kept = await repo.probe(21) as BgmMusicForbidden;
        expect((kept.code, kept.login), (code, login));
        expect(forum.gets, hasLength(1));
      });
    }

    test('403 login as a number; a refusal dio decoded', () async {
      final a = await _Forum((_) => (status: 403, data: '{"error":"forum_password","login":0}')).repo().wall(fid: 21);
      expect(((a as BgmMusicWallUnavailable).access as BgmMusicForbidden).login, isFalse);
      BgmMusicRepository.resetMemory();
      final b = await _Forum(
        (_) => (status: 403, data: const <String, dynamic>{'error': 'no_permission', 'login': 1}),
      ).repo().wall();
      expect(((b as BgmMusicWallUnavailable).access as BgmMusicForbidden).login, isTrue);
    });

    test('no plugin: kept for the account for an hour, so no board is probed', () async {
      var now = DateTime(2026, 12, 19, 10);
      BgmMusicRepository.now = () => now;
      final forum = _Forum((_) => _ok(_sample('plugin_missing.xml')));
      final repo = forum.repo();
      expect((await repo.wall() as BgmMusicWallUnavailable).access, isA<BgmMusicPluginAbsent>());
      expect(await repo.probe(21), isA<BgmMusicPluginAbsent>());
      expect(forum.gets, hasLength(1));
      now = now.add(BgmMusicRepository.absentFor);
      await repo.probe(21);
      expect(forum.gets, hasLength(2));
    });

    test('no plugin, then the plugin answers a wall: the hour is over, the probe answers again', () async {
      BgmMusicRepository.now = () => DateTime(2026, 12, 19, 10);
      for (final (answer, expected) in <(BgmMusicHttp, Matcher)>[
        ((status: 200, data: _sample('list_editor.json')), isA<BgmMusicAvailable>()),
        ((status: 404, data: '{"error":"forum_disabled"}'), isA<BgmMusicDisabled>()),
        ((status: 403, data: '{"error":"no_permission","login":false}'), isA<BgmMusicForbidden>()),
      ]) {
        BgmMusicRepository.resetMemory();
        BgmMusicRepository.now = () => DateTime(2026, 12, 19, 10);
        var installed = false;
        final forum = _Forum((url) {
          if (!installed) {
            return _ok(_sample('plugin_missing.xml'));
          }
          return url.contains('do=list') ? answer : _ok(_sample('probe_board.html'));
        });
        final repo = forum.repo();
        expect(await repo.probe(21), isA<BgmMusicPluginAbsent>());
        installed = true;
        expect(await repo.probe(21), isA<BgmMusicPluginAbsent>(), reason: 'within the hour: not asked');
        await repo.wall(fid: 21);
        expect(forum.gets, hasLength(2));
        // The board the wall answered for is known from it; another board is asked, no more held back by the hour.
        expect(await repo.probe(21), expected);
        expect(forum.gets, hasLength(2));
        expect(await repo.probe(22), isA<BgmMusicAvailable>());
        expect(forum.gets, hasLength(3));
      }
    });

    test('no plugin, then a wall that is not answered: the hour still holds', () async {
      BgmMusicRepository.now = () => DateTime(2026, 12, 19, 10);
      var missing = true;
      final forum = _Forum(
        (_) => missing ? _ok(_sample('plugin_missing.xml')) : (status: 500, data: _sample('list_member.json')),
      );
      final repo = forum.repo();
      expect(await repo.probe(21), isA<BgmMusicPluginAbsent>());
      missing = false;
      expect((await repo.wall(fid: 21) as BgmMusicWallUnavailable).access, isA<BgmMusicUnanswered>());
      expect(await repo.probe(21), isA<BgmMusicPluginAbsent>());
      expect(forum.gets, hasLength(2));
    });

    test('not answered: nothing kept, whatever came', () async {
      for (final answer in <BgmMusicHttp?>[
        null,
        (status: 500, data: '{"error":"db_error"}'),
        (status: 502, data: '<html>Bad Gateway</html>'),
        (status: 200, data: '<html>站点维护中</html>'),
        (status: 200, data: '{"error":"forum_disabled"}'),
        (status: 200, data: '[]'),
        (status: 200, data: null),
        (status: 404, data: '<html>Not Found</html>'),
        (status: 404, data: '{"error":"not_found"}'),
        (status: 403, data: '{"error":"forum_disabled"}'),
        (status: 403, data: '{"error":"banned"}'),
        (status: 403, data: _sample('plugin_missing.xml')),
        (status: 400, data: '{"error":"bad_request"}'),
        (status: 500, data: '{"error":"no_permission","login":true}'),
        // A wall is only read from a 200: its text with an error status is no wall, and its boards are not kept.
        (status: 500, data: _sample('list_member.json')),
        (status: 403, data: _sample('list_member.json')),
      ]) {
        BgmMusicRepository.resetMemory();
        final forum = _Forum((url) => url.contains('do=list') ? answer : _ok(_sample('probe_board.html')));
        final repo = forum.repo();
        final result = await repo.wall(fid: 21);
        expect((result as BgmMusicWallUnavailable).access, isA<BgmMusicUnanswered>(), reason: '$answer');
        expect(await repo.probe(21), isA<BgmMusicAvailable>(), reason: 'the probe still asks ($answer)');
        expect(forum.gets, hasLength(2));
      }
    });
  });

  group('E. the account', () {
    test('another account logged in before the request: nothing sent', () async {
      final forum = _Forum((_) => fail('not sent'));
      final repo = forum.repo();
      forum.uid = 1001;
      expect(repo.isCurrent, isFalse);
      expect(repo.ownerUid, 1000);
      await expectLater(repo.probe(21), throwsA(isA<IdentityChangedException>()));
      await expectLater(repo.wall(fid: 21), throwsA(isA<IdentityChangedException>()));
      await expectLater(repo.wall(), throwsA(isA<IdentityChangedException>()));
      expect(forum.gets, isEmpty);
    });

    test('logged out before the request, and a guest logging in', () async {
      final forum = _Forum((_) => fail('not sent'));
      final repo = forum.repo();
      forum.uid = null;
      await expectLater(repo.probe(21), throwsA(isA<IdentityChangedException>()));
      final guest = forum.repo();
      expect(guest.ownerUid, 0);
      expect(guest.isCurrent, isTrue);
      forum.uid = 1000;
      await expectLater(guest.wall(), throwsA(isA<IdentityChangedException>()));
      expect(forum.gets, isEmpty);
    });

    test('the account changed while the probe was out: the answer dropped, nothing kept for either', () async {
      late final _Forum forum;
      forum = _Forum((_) {
        forum.uid = 1001;
        return _ok(_sample('probe_board.html'));
      });
      final repo = forum.repo();
      await expectLater(repo.probe(21), throwsA(isA<IdentityChangedException>()));
      expect(forum.gets, hasLength(1));
      // Neither the new account nor the old one has an answer kept.
      final next = _Forum((_) => _ok(_sample('probe_other.xml')), uid: 1001);
      expect(await next.repo().probe(21), isA<BgmMusicDisabled>());
      next.uid = 1000;
      expect(await next.repo().probe(21), isA<BgmMusicDisabled>());
      expect(next.gets, hasLength(2));
    });

    test('the account changed while the wall was out: dropped, and not kept', () async {
      for (final answer in <BgmMusicHttp>[
        _ok(_sample('list_member.json')),
        (status: 404, data: '{"error":"forum_disabled"}'),
        _ok(_sample('plugin_missing.xml')),
      ]) {
        BgmMusicRepository.resetMemory();
        late final _Forum forum;
        forum = _Forum((url) {
          if (url.contains('do=list')) {
            forum.uid = 1001;
            return answer;
          }
          return _ok(_sample('probe_board.html'));
        });
        final repo = forum.repo();
        await expectLater(repo.wall(fid: 21), throwsA(isA<IdentityChangedException>()));
        expect(await forum.repo().probe(21), isA<BgmMusicAvailable>(), reason: 'the new account asks');
        forum.uid = 1000;
        expect(await repo.probe(21), isA<BgmMusicAvailable>(), reason: 'the old one too');
        expect(forum.gets, hasLength(3));
      }
    });

    // The decoding in another isolate is awaited: the account may change meanwhile, and the wall is then dropped
    // rather than shown (and kept) for the new account.
    test('above 64 KB, the account changed while it was decoded: dropped', () async {
      final text = _largeWall(1000);
      // The account is read when the repository is made, before the GET and after it; it has changed by the next
      // read, so only the check after the decoding can see it.
      var reads = 0;
      final repo = BgmMusicRepository(currentUid: () => ++reads <= 3 ? 1000 : 1001, get: (_) async => _ok(text));
      await expectLater(repo.wall(fid: 20), throwsA(isA<IdentityChangedException>()));
      expect(reads, 4);
      expect(BgmMusicRepository.wallsDecodedInIsolate, 1);
      final forum = _Forum((_) => _ok(_sample('probe_other.xml')));
      expect(await forum.repo().probe(20), isA<BgmMusicDisabled>(), reason: 'nothing was kept of the dropped wall');
    });
  });
}
