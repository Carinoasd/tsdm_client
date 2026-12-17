/// The read endpoint of the Bangumi index plugin (`bgmindex:api`) through `BgmIndexRepository`: the probe of a forum
/// (`do=list&typeid=-1`), the poster wall (`do=list`) and a subject's details (`do=subject`).
///
/// - The probe tells an indexed forum (its information), a forum not indexed (404 `forum_disabled`), one the member may
///   not see (403 `no_permission` / `forum_password` with the plugin's `login`, true for a guest), a forum without the
///   plugin (the forum's "plugin not found" page) and no answer this time (none, 5xx, another page at 200 such as a
///   maintenance message, an unreadable or unknown answer). 404 `forum_not_found` (an indexed forum that cannot be
///   shown) is as definitive as `forum_disabled`.
/// - A definitive answer is asked once per forum and account in a run; no plugin stops every other forum of the
///   account for an hour; no answer is never kept; another account asks again.
/// - A wall above 64 KB is decoded in another isolate; a wall's failure is told as the probe's.
/// - The repository is bound to its account: a request after the account changed, or an answer that came after,
///   is `IdentityChangedException`.
///
/// Fake transports only, with the samples of test/data/bgmindex.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/instance.dart';

String _sample(String name) => File('test/data/bgmindex/$name').readAsStringSync();

/// A forum answering each GET with what [answer] gives for its url.
final class _Forum {
  _Forum(this.answer, {this.uid = 1000});

  final FutureOr<BgmIndexHttp?> Function(String url) answer;
  int? uid;
  final gets = <String>[];

  BgmIndexRepository repo() => BgmIndexRepository(
    currentUid: () => uid,
    get: (url) async {
      gets.add(url);
      return answer(url);
    },
    post: (url, body) async => fail('no POST expected: $url'),
  );
}

BgmIndexHttp _ok(String text) => (status: 200, data: text);

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });
  setUp(BgmIndexRepository.resetMemory);

  group('A. the probe', () {
    test("an indexed forum: its information, asked on the plugin's url without the app API", () async {
      final forum = _Forum((_) => _ok(_sample('probe_editor.json')));
      final access = await forum.repo().probe(10);
      expect(forum.gets, ['${BgmIndexRepository.apiUrl}&do=list&fid=10&typeid=-1']);
      expect(forum.gets.single, isNot(contains('tsdmapp')));
      final info = (access as BgmIndexAvailable).info;
      expect(info.forum.fid, 10);
      expect(info.edit!.fids, [11, 12, 13]);
      expect(info.admin, isTrue);
    });

    test('edit: null — a member who may edit nothing', () async {
      final access = await _Forum((_) => _ok(_sample('probe_member.json'))).repo().probe(11);
      expect((access as BgmIndexAvailable).info.edit, isNull);
      expect(access.info.canEdit, isFalse);
    });

    test('a JSON object dio decoded is read too', () async {
      final json = jsonDecode(_sample('probe_member.json'));
      final access = await _Forum((_) => (status: 200, data: json)).repo().probe(11);
      expect(access, isA<BgmIndexAvailable>());
    });

    test('404 forum_disabled', () async {
      final access = await _Forum((_) => (status: 404, data: '{"error":"forum_disabled"}')).repo().probe(14);
      expect((access as BgmIndexDisabled).code, 'forum_disabled');
    });

    test('404 forum_not_found: indexed, but none of its forums can be shown; kept', () async {
      final forum = _Forum((_) => (status: 404, data: '{"error":"forum_not_found","login":false}'));
      final repo = forum.repo();
      expect(((await repo.probe(16)) as BgmIndexDisabled).code, 'forum_not_found');
      expect(await repo.probe(16), isA<BgmIndexDisabled>());
      expect(forum.gets, hasLength(1));
    });

    // `login` is the plugin's `!$_G['uid']`: true for a guest, whom signing in may help.
    for (final (code, login) in [('no_permission', true), ('no_permission', false), ('forum_password', true)]) {
      test('403 $code, ${login ? 'a guest' : 'a member'}', () async {
        final access = await _Forum(
          (_) => (status: 403, data: jsonEncode({'error': code, 'login': login})),
        ).repo().probe(15);
        final forbidden = access as BgmIndexForbidden;
        expect(forbidden.code, code);
        expect(forbidden.login, login);
      });
    }

    test('403 login as a number', () async {
      final access = await _Forum((_) => (status: 403, data: '{"error":"forum_password","login":0}')).repo().probe(15);
      expect((access as BgmIndexForbidden).login, isFalse);
    });

    test("the forum's HTML page at 200: no plugin", () async {
      final access = await _Forum((_) => _ok(_sample('plugin_missing.html'))).repo().probe(10);
      expect(access, isA<BgmIndexPluginAbsent>());
    });

    for (final (what, answer) in <(String, BgmIndexHttp?)>[
      ('no answer', null),
      ('a 502 page', (status: 502, data: '<html>Bad gateway</html>')),
      ('a 503 without body', (status: 503, data: null)),
      ('a 404 that is no refusal', (status: 404, data: '<html>Not found</html>')),
      ('a 403 of another code', (status: 403, data: '{"error":"other"}')),
      ('a JSON 200 without forum', (status: 200, data: '{"error":"busy"}')),
      ('an empty 200', (status: 200, data: '')),
      (
        'a maintenance page at 200',
        (status: 200, data: '<html><div id="messagetext"><p>站点维护中，请稍后访问</p></div></html>'),
      ),
      ('a Wi-Fi sign-in page at 200', (status: 200, data: '<html><form action="/login">Sign in</form></html>')),
    ]) {
      test('$what: unanswered', () async {
        expect(await _Forum((_) => answer).repo().probe(10), isA<BgmIndexUnanswered>());
      });
    }
  });

  group('B. what the probe keeps', () {
    test('a definitive answer: one question per forum and account', () async {
      final forum = _Forum(
        (url) => url.contains('fid=14')
            ? (status: 404, data: '{"error":"forum_disabled"}')
            : _ok(_sample('probe_member.json')),
      );
      final repo = forum.repo();
      expect(await repo.probe(11), isA<BgmIndexAvailable>());
      expect(await repo.probe(11), isA<BgmIndexAvailable>());
      expect(await forum.repo().probe(11), isA<BgmIndexAvailable>(), reason: 'another repository, same account');
      expect(await repo.probe(14), isA<BgmIndexDisabled>());
      expect(await repo.probe(14), isA<BgmIndexDisabled>());
      expect(forum.gets.where((e) => e.contains('fid=11')), hasLength(1));
      expect(forum.gets.where((e) => e.contains('fid=14')), hasLength(1));
    });

    test('two questions at once: one request', () async {
      final gate = Completer<BgmIndexHttp?>();
      final forum = _Forum((_) => gate.future);
      final repo = forum.repo();
      final a = repo.probe(11);
      final b = repo.probe(11);
      gate.complete(_ok(_sample('probe_member.json')));
      expect(await a, isA<BgmIndexAvailable>());
      expect(await b, isA<BgmIndexAvailable>());
      expect(forum.gets, hasLength(1));
    });

    test('no answer is not kept: the next question is asked', () async {
      var n = 0;
      final forum = _Forum((_) => n++ == 0 ? null : _ok(_sample('probe_member.json')));
      final repo = forum.repo();
      expect(await repo.probe(11), isA<BgmIndexUnanswered>());
      expect(await repo.probe(11), isA<BgmIndexAvailable>());
      expect(forum.gets, hasLength(2));
    });

    test('another account asks again', () async {
      final forum = _Forum((_) => (status: 403, data: '{"error":"no_permission","login":false}'), uid: 0);
      expect(await forum.repo().probe(11), isA<BgmIndexForbidden>());
      expect(await forum.repo().probe(11), isA<BgmIndexForbidden>());
      expect(forum.gets, hasLength(1));
      forum.uid = 1000;
      expect(await forum.repo().probe(11), isA<BgmIndexForbidden>());
      expect(forum.gets, hasLength(2), reason: "a guest's answer is not the member's");
    });

    test('another page at 200 is not kept: the next question is asked', () async {
      var n = 0;
      final forum = _Forum(
        (_) => n++ == 0 ? _ok('<html><p>站点维护中，请稍后访问</p></html>') : _ok(_sample('probe_member.json')),
      );
      final repo = forum.repo();
      expect(await repo.probe(11), isA<BgmIndexUnanswered>());
      expect(await repo.probe(12), isA<BgmIndexAvailable>(), reason: 'not taken for a forum without the plugin');
      expect(await repo.probe(11), isA<BgmIndexAvailable>());
      expect(forum.gets, hasLength(3));
    });

    test('no plugin is kept for an hour', () async {
      var clock = DateTime(2026, 12, 17, 10);
      BgmIndexRepository.now = () => clock;
      var n = 0;
      final forum = _Forum((_) => n++ == 0 ? _ok(_sample('plugin_missing.html')) : _ok(_sample('probe_member.json')));
      final repo = forum.repo();
      expect(await repo.probe(10), isA<BgmIndexPluginAbsent>());
      clock = clock.add(BgmIndexRepository.absentFor - const Duration(seconds: 1));
      expect(await repo.probe(11), isA<BgmIndexPluginAbsent>());
      expect(forum.gets, hasLength(1));
      clock = clock.add(const Duration(seconds: 1));
      expect(await repo.probe(11), isA<BgmIndexAvailable>(), reason: 'the plugin may have been installed meanwhile');
      expect(forum.gets, hasLength(2));
    });

    // The plugin went away (or was turned off) after forum 10 was probed: once the hour is over, forum 10 must be
    // asked again rather than answered from what it said before the plugin was found missing.
    test("no plugin forgets the account's earlier answers", () async {
      var clock = DateTime(2026, 12, 17, 10);
      BgmIndexRepository.now = () => clock;
      final forum = _Forum(
        (url) => url.contains('fid=11') ? _ok(_sample('plugin_missing.html')) : _ok(_sample('probe_member.json')),
      );
      final repo = forum.repo();
      expect(await repo.probe(10), isA<BgmIndexAvailable>());
      expect(await repo.probe(11), isA<BgmIndexPluginAbsent>());
      expect(forum.gets, hasLength(2));
      clock = clock.add(BgmIndexRepository.absentFor);
      expect(await repo.probe(10), isA<BgmIndexAvailable>());
      expect(forum.gets, hasLength(3), reason: 'forum 10 asked again, not answered from before the plugin went away');
    });

    test('no plugin: no other forum is asked, for this account only', () async {
      final forum = _Forum((_) => _ok(_sample('plugin_missing.html')));
      final repo = forum.repo();
      expect(await repo.probe(10), isA<BgmIndexPluginAbsent>());
      expect(await repo.probe(11), isA<BgmIndexPluginAbsent>());
      expect(await repo.probe(12), isA<BgmIndexPluginAbsent>());
      expect(forum.gets, hasLength(1));
      forum.uid = 1001;
      expect(await forum.repo().probe(11), isA<BgmIndexPluginAbsent>());
      expect(forum.gets, hasLength(2));
    });
  });

  group('C. the account', () {
    test('changed before the question: not sent', () async {
      final forum = _Forum((_) => _ok(_sample('probe_member.json')));
      final repo = forum.repo();
      forum.uid = 1001;
      await expectLater(repo.probe(11), throwsA(isA<IdentityChangedException>()));
      await expectLater(repo.wall(11), throwsA(isA<IdentityChangedException>()));
      await expectLater(repo.subject(5001), throwsA(isA<IdentityChangedException>()));
      expect(forum.gets, isEmpty);
    });

    test('changed while the question was out: the answer is dropped, not kept', () async {
      late _Forum forum;
      forum = _Forum((_) {
        forum.uid = null;
        return _ok(_sample('probe_member.json'));
      });
      await expectLater(forum.repo().probe(11), throwsA(isA<IdentityChangedException>()));
      forum.uid = 1000;
      final again = _Forum((_) => (status: 404, data: '{"error":"forum_disabled"}'));
      expect(await again.repo().probe(11), isA<BgmIndexDisabled>(), reason: 'nothing kept of the dropped answer');
    });
  });

  group('D. the wall', () {
    test("a wall, with its thread type; kept as the forum's probe answer", () async {
      final forum = _Forum((_) => _ok(_sample('list_editor.json')));
      final repo = forum.repo();
      final result = await repo.wall(10, typeId: 2);
      expect(forum.gets.single, '${BgmIndexRepository.apiUrl}&do=list&fid=10&typeid=2');
      final wall = (result as BgmIndexWallLoaded).wall;
      expect(wall.threads, hasLength(3));
      expect(BgmIndexRepository.wallsDecodedInIsolate, 0, reason: 'small: decoded at once');
      expect(await repo.probe(10), isA<BgmIndexAvailable>());
      expect(forum.gets, hasLength(1));
    });

    test("typeid -1 is the probe's: refused", () async {
      final forum = _Forum((_) => fail('not sent'));
      await expectLater(forum.repo().wall(10, typeId: -1), throwsArgumentError);
    });

    test('above 64 KB: decoded in another isolate', () async {
      final json = jsonDecode(_sample('list_editor.json')) as Map<String, dynamic>;
      final thread = (json['threads'] as List).first as Map<String, dynamic>;
      json['threads'] = [
        for (var i = 0; i < 1000; i++) {...thread, 'id': 2000 + i, 's': '示例帖子 $i'},
      ];
      final text = jsonEncode(json);
      expect(text.length, greaterThan(BgmIndexRepository.isolateThreshold));
      final result = await _Forum((_) => _ok(text)).repo().wall(10);
      final wall = (result as BgmIndexWallLoaded).wall;
      expect(wall.threads, hasLength(1000));
      expect(wall.threads.last.tid, 2999);
      expect(wall.subjects[5001]!.cn, '示例作品');
      expect(BgmIndexRepository.wallsDecodedInIsolate, 1);
    });

    // The decoding in another isolate is awaited: the account may change meanwhile, and the wall is then dropped
    // rather than shown (and kept as the forum's probe answer) for the new account.
    test('above 64 KB, the account changed while it was out: dropped', () async {
      final json = jsonDecode(_sample('list_editor.json')) as Map<String, dynamic>;
      final thread = (json['threads'] as List).first as Map<String, dynamic>;
      json['threads'] = [
        for (var i = 0; i < 1000; i++) {...thread, 'id': 2000 + i, 's': '示例帖子 $i'},
      ];
      final text = jsonEncode(json);
      // The account is read when the repository is made, before the GET and after it; it has changed by the next
      // read, so only the check after the decoding can see it.
      var reads = 0;
      final repo = BgmIndexRepository(
        currentUid: () => ++reads <= 3 ? 1000 : 1001,
        get: (_) async => _ok(text),
        post: (url, body) async => fail('no POST expected: $url'),
      );
      await expectLater(repo.wall(10), throwsA(isA<IdentityChangedException>()));
      expect(reads, 4);
      expect(BgmIndexRepository.wallsDecodedInIsolate, 1);
    });

    test('a large page that is no wall: still told apart', () async {
      final filler = 'x' * (BgmIndexRepository.isolateThreshold + 1);
      final missing = await _Forum((_) => _ok('<html><p>插件不存在或已关闭</p>$filler</html>')).repo().wall(10);
      expect((missing as BgmIndexWallUnavailable).access, isA<BgmIndexPluginAbsent>());
      BgmIndexRepository.resetMemory();
      final other = await _Forum((_) => _ok('<html>$filler</html>')).repo().wall(10);
      expect((other as BgmIndexWallUnavailable).access, isA<BgmIndexUnanswered>());
      expect(BgmIndexRepository.wallsDecodedInIsolate, 1);
    });

    test('no wall: why, as the probe tells, and kept', () async {
      final forum = _Forum((_) => (status: 403, data: '{"error":"forum_password","login":true}'));
      final repo = forum.repo();
      final result = await repo.wall(13);
      expect(((result as BgmIndexWallUnavailable).access as BgmIndexForbidden).code, 'forum_password');
      expect(await repo.probe(13), isA<BgmIndexForbidden>());
      expect(forum.gets, hasLength(1));
      expect(
        ((await _Forum((_) => null).repo().wall(13)) as BgmIndexWallUnavailable).access,
        isA<BgmIndexUnanswered>(),
      );
    });
  });

  group('E. a subject', () {
    test('its details', () async {
      final forum = _Forum((_) => _ok(_sample('subject.json')));
      final detail = await forum.repo().subject(5001);
      expect(forum.gets.single, '${BgmIndexRepository.apiUrl}&do=subject&sid=5001');
      expect(detail!.summary['cn'], '一段示例简介…');
    });

    test('404: not found', () async {
      expect(await _Forum((_) => (status: 404, data: '{"error":"no_subject"}')).repo().subject(5009), isNull);
    });

    test('no answer, another page, another error', () async {
      await expectLater(
        _Forum((_) => null).repo().subject(5001),
        throwsA(isA<BgmIndexException>().having((e) => e.kind, 'kind', BgmIndexFailure.noAnswer)),
      );
      await expectLater(
        _Forum((_) => _ok('<html></html>')).repo().subject(5001),
        throwsA(isA<BgmIndexException>().having((e) => e.kind, 'kind', BgmIndexFailure.unreadable)),
      );
      await expectLater(
        _Forum((_) => (status: 403, data: '{"error":"no_permission","login":false}')).repo().subject(5001),
        throwsA(
          isA<BgmIndexException>()
              .having((e) => e.kind, 'kind', BgmIndexFailure.noPermission)
              .having((e) => e.status, 'status', 403),
        ),
      );
    });
  });

  test('the models of the wall need no repository', () {
    expect(decodeBgmIndexWall(_sample('list_editor.json'))!.info.forum.fid, 10);
  });
}
