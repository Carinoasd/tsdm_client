/// The writes of the editor of the music index plugin (`bgmmusic:mod`, 1.7.0) through `BgmMusicModRepository`.
///
/// - What is posted is exactly what the plugin reads (mod.inc.php): `tids` joined by commas, `sids` joined by commas
///   (ids of ten digits whole), `urls` joined by line breaks (a comma may be part of an address), the hand-typed
///   release as `m[…]` with all twelve fields, the names as `ov[…]`, `batch`.
/// - Refused locally, nothing sent: an `assign` with no release (this plugin never takes it as an exclusion), more
///   pages than the plugin imports or an address it would drop without a word (counted in bytes, as the plugin
///   does), a move onto itself or nowhere, an override key the plugin does not know. The refusal comes through the
///   returned future, never thrown at the call; `importable` tells a page beforehand.
/// - Through the app's client a write is a single attempt: no transport retry, no redirect followed.
/// - A stale form hash (`bad_request`: not carried out) asks the page again and sends the write once more. Nothing
///   else is ever sent twice: not after a refusal, not after no answer, not after an answer that is no JSON.
/// - A write with no answer has an unknown outcome; one answered with something that is no JSON, or with a
///   redirect, too (the same failure, with the status).
/// - Every refusal is told apart, with `limited`: `busy`, `bad_subject`, `no_name`, `no_subject`, `no_thread`,
///   `no_permission`, `not_upgraded`, `bad_op`.
/// - The change stamp `bgmMusicChanges` moves after a write that was carried out or whose outcome is unknown, and not
///   after a refusal.
/// - A write is not sent for another account, and its answer is dropped when the account changed meanwhile.
///
/// Fake transports only (`fixtures/bgmmusic_mod_editor.dart`), with the samples of test/data/bgmmusic.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider_android.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';

import 'fixtures/bgmmusic_mod_editor.dart';

const _form = BgmMusicManual(
  name: 'Sample Doujin',
  nameCn: '示例同人专辑',
  artists: 'Bob、Carol',
  date: '2009-08',
  media: 'CD',
  kind: 'album',
  url: 'https://db.example.com/cd/1668',
  label: 'Sample Circle',
  catno: 'SMPL-001',
  tracks: 'ON/OFF | 4:12\n2-01 第二张碟的第一首',
  summary: 'A & B=C',
);

const _formFields = {
  'm[name]': 'Sample Doujin',
  'm[name_cn]': '示例同人专辑',
  'm[artists]': 'Bob、Carol',
  'm[date]': '2009-08',
  'm[media]': 'CD',
  'm[kind]': 'album',
  'm[url]': 'https://db.example.com/cd/1668',
  'm[image]': '',
  'm[label]': 'Sample Circle',
  'm[catno]': 'SMPL-001',
  'm[tracks]': 'ON/OFF | 4:12\n2-01 第二张碟的第一首',
  'm[summary]': 'A & B=C',
};

/// Every write of the repository once, for what holds of all of them.
final _writes = <(String, Future<Object?> Function(BgmMusicModRepository))>[
  ('assign', (r) => r.assign([2001], sids: [7001])),
  ('manual', (r) => r.manualAssign([2001], _form)),
  ('manual', (r) => r.manualEdit(3000000002, _form)),
  ('best', (r) => r.best([2001])),
  ('exclude', (r) => r.exclude([2001])),
  ('requeue', (r) => r.requeue([2001])),
  ('confirm', (r) => r.confirm([2001])),
  ('rematch', (r) => r.rematch(2001)),
  ('move', (r) => r.move(7001, toSids: [7002])),
  ('override', (r) => r.override(7001, {'name_cn': '示例单曲'})),
  ('refresh', (r) => r.refresh(7001)),
  ('undo', (r) => r.undo(51)),
];

/// The forum behind the app's own client: the page, then [answer] with [status] to the `op`. Records the POSTs' urls
/// and bodies, and their options.
final class _Forum implements HttpClientAdapter {
  _Forum(this.answer, {this.status = 200});

  final String answer;
  final int status;
  final posts = <(Uri, String)>[];
  final options = <RequestOptions>[];

  /// Every `op` went out as a single attempt: the client's transports send it once and follow no redirect.
  void expectSentOnce() {
    expect(options, hasLength(posts.length));
    for (final o in options) {
      expect(o.extra[singleAttemptHttpRequestKey], isTrue, reason: 'no transport retry');
      expect(o.followRedirects, isFalse);
      expect(o.receiveTimeout, BgmMusicModRepository.modTimeout);
    }
  }

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final sent = requestStream == null ? '' : utf8.decode(await requestStream.expand((e) => e).toList());
    final isOp = options.uri.queryParameters.containsKey('op');
    if (isOp) {
      posts.add((options.uri, sent));
      this.options.add(options);
    }
    return ResponseBody.fromBytes(
      utf8.encode(isOp ? answer : bgmMusicSample('mod_page.html')),
      isOp ? status : 200,
      headers: {
        Headers.contentTypeHeader: [if (isOp) 'application/json; charset=utf-8' else 'text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });
  setUp(BgmMusicModRepository.resetMemory);

  group('A. what is posted', () {
    final cases = <(String, Future<Object?> Function(BgmMusicModRepository), String, Map<String, String>)>[
      (
        'assign by id',
        (r) => r.assign([2001, 2002, 2003], sids: [7001, 3000000001]),
        'assign',
        {'tids': '2001,2002,2003', 'sids': '7001,3000000001', 'urls': ''},
      ),
      (
        'assign by page: line breaks between the addresses',
        (r) => r.assign(
          [2001],
          urls: ['https://store.example.com/package/102?a=1,2', 'https://db.example.com/release/1'],
        ),
        'assign',
        {
          'tids': '2001',
          'sids': '',
          'urls': 'https://store.example.com/package/102?a=1,2\nhttps://db.example.com/release/1',
        },
      ),
      (
        'assign by both',
        (r) => r.assign([2001], sids: [7001], urls: ['https://store.example.com/package/101']),
        'assign',
        {'tids': '2001', 'sids': '7001', 'urls': 'https://store.example.com/package/101'},
      ),
      (
        'a new release typed in by hand',
        (r) => r.manualAssign([2001, 2002], _form),
        'manual',
        {'tids': '2001,2002', ..._formFields},
      ),
      (
        'a release typed in by hand, edited',
        (r) => r.manualEdit(3000000002, _form),
        'manual',
        {'sid': '3000000002', ..._formFields},
      ),
      ('best', (r) => r.best([2001, 2002]), 'best', {'tids': '2001,2002'}),
      ('exclude', (r) => r.exclude([2001]), 'exclude', {'tids': '2001'}),
      ('requeue', (r) => r.requeue([2008, 2009]), 'requeue', {'tids': '2008,2009'}),
      ('confirm', (r) => r.confirm([2003, 2004]), 'confirm', {'tids': '2003,2004'}),
      ('rematch', (r) => r.rematch(2009), 'rematch', {'tids': '2009'}),
      (
        'move by id',
        (r) => r.move(7001, toSids: [7002, 3000000001]),
        'move',
        {'sid': '7001', 'sids': '7002,3000000001', 'urls': ''},
      ),
      (
        'move by page',
        (r) => r.move(3000000002, toUrls: ['https://store.example.com/package/101']),
        'move',
        {'sid': '3000000002', 'sids': '', 'urls': 'https://store.example.com/package/101'},
      ),
      (
        'override: the three keys, an empty one to take it away',
        (r) => r.override(7001, {'name': 'Sample Single', 'name_cn': '', 'summary': 'A & B=C'}),
        'override',
        {'sid': '7001', 'ov[name]': 'Sample Single', 'ov[name_cn]': '', 'ov[summary]': 'A & B=C'},
      ),
      (
        'override: a key left out is not sent',
        (r) => r.override(3000000001, {'name_cn': '示例'}),
        'override',
        {'sid': '3000000001', 'ov[name_cn]': '示例'},
      ),
      ('refresh', (r) => r.refresh(3000000001), 'refresh', {'sid': '3000000001'}),
      ('undo', (r) => r.undo(51), 'undo', {'batch': '51'}),
    ];
    for (final (name, call, op, body) in cases) {
      test(name, () async {
        final editor = BgmMusicFakeEditor();
        await call(editor.repo());
        expect(editor.posts.single.$1, op);
        expect(editor.posts.single.$2['formhash'], 'XXXXXXXX');
        expect(editor.bodies.single, body);
      });
    }

    test('the picked results of a search go out as ids and pages', () async {
      final picked = [
        BgmMusicItem.fromJson(const <String, dynamic>{'sid': 0, 'url': 'https://store.example.com/package/101'})!,
        BgmMusicItem.fromJson(const <String, dynamic>{'sid': 3000000001})!,
        BgmMusicItem.fromJson(const <String, dynamic>{'sid': 7001})!,
      ];
      final targets = bgmMusicTargets(picked);
      final editor = BgmMusicFakeEditor();
      await editor.repo().assign([2001], sids: targets.sids, urls: targets.urls);
      expect(editor.bodies.single, {
        'tids': '2001',
        'sids': '3000000001,7001',
        'urls': 'https://store.example.com/package/101',
      });
    });

    test('a hand-typed form always carries its twelve fields', () async {
      final editor = BgmMusicFakeEditor();
      await editor.repo().manualEdit(3000000002, const BgmMusicManual(name: 'Sample'));
      final body = editor.bodies.single;
      expect(body.keys.where((k) => k.startsWith('m[')), hasLength(12));
      expect(body['m[name]'], 'Sample');
      expect(body['m[tracks]'], '');
      expect(body.containsKey('tids'), isFalse);
    });

    test("through the app's client: the body as the plugin's PHP reads it", () async {
      getIt.registerSingleton<NetErrorSaver>(NetErrorSaver());
      addTearDown(getIt.reset);
      final forum = _Forum(bgmMusicSample('mod_assign.json'));
      final repo = BgmMusicModRepository.network(
        NetClientProvider.buildNoCookie(
          dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum,
          cookie: CookieProvider.buildEmpty(),
        ),
        currentUid: () => 1000,
      );
      final result = await repo.assign(
        [2001, 2002],
        sids: [3000000001],
        urls: ['https://store.example.com/package/102?a=1,2&b=3', 'https://db.example.com/release/1'],
      );
      expect(result.sids, [7001, 3000000003]);
      final (uri, body) = forum.posts.single;
      // The client adds its own `mobile=no`; the plugin reads `id` and `op`.
      expect((uri.queryParameters['id'], uri.queryParameters['op']), ('bgmmusic:mod', 'assign'));
      expect(uri.queryParameters.containsKey('tsdmapp'), isFalse);
      final fields = Uri.splitQueryString(body);
      expect(fields, {
        'tids': '2001,2002',
        'sids': '3000000001',
        'urls': 'https://store.example.com/package/102?a=1,2&b=3\nhttps://db.example.com/release/1',
        'formhash': 'XXXXXXXX',
      });
      // What mod.inc.php does with `urls`: split on white space, each an http(s) address.
      expect(fields['urls']!.split(RegExp(r'\s+')), hasLength(2));
      forum.expectSentOnce();

      BgmMusicModRepository.resetMemory();
      final manual = _Forum(bgmMusicSample('mod_manual_new.json'));
      final created = await BgmMusicModRepository.network(
        NetClientProvider.buildNoCookie(
          dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = manual,
          cookie: CookieProvider.buildEmpty(),
        ),
        currentUid: () => 1000,
      ).manualAssign([2001], _form);
      expect(created.sid, 3000000004);
      expect(created.sids, [3000000004]);
      final sent = Uri.splitQueryString(manual.posts.single.$2);
      expect(sent, {'tids': '2001', ..._formFields, 'formhash': 'XXXXXXXX'});
      expect(manual.posts.single.$2, contains('m%5Bname%5D=Sample+Doujin'));
      // A release typed in by hand is created anew every time it is sent.
      manual.expectSentOnce();
    });

    test("through the app's client: every write is a single attempt", () async {
      getIt.registerSingleton<NetErrorSaver>(NetErrorSaver());
      addTearDown(getIt.reset);
      final forum = _Forum('{"n":1,"batch":7}');
      final repo = BgmMusicModRepository.network(
        NetClientProvider.buildNoCookie(
          dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum,
          cookie: CookieProvider.buildEmpty(),
        ),
        currentUid: () => 1000,
      );
      for (final (_, call) in _writes) {
        await call(repo);
      }
      expect(forum.posts.map((e) => e.$1.queryParameters['op']), _writes.map((e) => e.$1));
      forum.expectSentOnce();
    });

    // The redirect is not followed (that would send the write again), and its status is none the plugin answers.
    test("through the app's client: a write answered with a redirect has an unknown outcome", () async {
      getIt.registerSingleton<NetErrorSaver>(NetErrorSaver());
      addTearDown(getIt.reset);
      final forum = _Forum('', status: 302);
      final repo = BgmMusicModRepository.network(
        NetClientProvider.buildNoCookie(
          dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum,
          cookie: CookieProvider.buildEmpty(),
        ),
        currentUid: () => 1000,
      );
      final start = bgmMusicChanges.value;
      await expectLater(repo.manualAssign([2001], _form), bgmMusicFails(BgmMusicFailure.outcomeUnknown));
      expect(forum.posts, hasLength(1));
      expect(bgmMusicChanges.value, start + 1);
    });
  });

  group('B. refused before sending', () {
    Future<void> refused(Object? Function(BgmMusicModRepository repo) call) async {
      final editor = BgmMusicFakeEditor();
      await expectLater(() => call(editor.repo()), throwsArgumentError);
      expect(editor.posts, isEmpty);
      expect(editor.gets, isEmpty);
    }

    test('an assign with no release: never an exclusion here', () => refused((r) => r.assign([2001])));

    test('more pages than the plugin imports', () async {
      final urls = [for (var i = 0; i <= BgmMusicModRepository.maxUrls; i++) 'https://store.example.com/package/$i'];
      expect(urls, hasLength(11));
      await refused((r) => r.assign([2001], urls: urls));
      await refused((r) => r.move(7001, toUrls: urls));
      // Ten are taken.
      final editor = BgmMusicFakeEditor();
      await editor.repo().assign([2001], urls: urls.sublist(1));
      expect(editor.bodies.single['urls']!.split('\n'), hasLength(10));
    });

    test('an address the plugin would drop without a word', () async {
      for (final url in [
        'https://store.example.com/a b',
        'https://store.example.com/a\nhttps://store.example.com/b',
        'ftp://store.example.com/a',
        'store.example.com/a',
        '',
        'https://',
        'https://store.example.com/${'a' * 2000}',
      ]) {
        await refused((r) => r.assign([2001], sids: [7001], urls: [url]));
        await refused((r) => r.move(7001, toUrls: [url]));
      }
    });

    // mod.inc.php measures an address with `strlen`: bytes, not characters.
    test('an address is measured in bytes', () async {
      final wide = 'https://store.example.com/${'曲' * 1000}';
      expect(wide.length, lessThan(2000));
      expect(utf8.encode(wide).length, greaterThan(2000));
      await refused((r) => r.assign([2001], sids: [7001], urls: [wide]));
      await refused((r) => r.move(7002, toUrls: [wide]));
      expect(BgmMusicModRepository.importable(wide), isFalse);
      // 2000 bytes are taken, one more is not.
      const head = 'https://store.example.com/';
      final most = '$head${'a' * (1997 - head.length)}曲';
      expect(utf8.encode(most).length, 2000);
      expect(BgmMusicModRepository.importable(most), isTrue);
      expect(BgmMusicModRepository.importable('${most}a'), isFalse);
      final editor = BgmMusicFakeEditor();
      await editor.repo().assign([2001], urls: [most]);
      expect(editor.bodies.single['urls'], most);
    });

    test('importable tells beforehand what assign and move take', () {
      for (final (url, taken) in [
        ('https://store.example.com/package/101', true),
        ('HTTP://store.example.com/a?b=1,2', true),
        ('https://store.example.com/a b', false),
        ('https://store.example.com/a\n', false),
        (' https://store.example.com/a', false),
        ('ftp://store.example.com/a', false),
        ('store.example.com/a', false),
        ('https://', false),
        ('', false),
      ]) {
        expect(BgmMusicModRepository.importable(url), taken, reason: url);
      }
    });

    // A page awaits the call inside `on BgmMusicException` or hangs `catchError` on it: a refusal thrown at the call
    // itself would escape both.
    test('a refusal comes through the future, never thrown at the call', () async {
      final repo = BgmMusicFakeEditor().repo();
      final item = BgmMusicItem.fromJson(const <String, dynamic>{'sid': 0, 'url': 'ftp://x.example.com/a b'})!;
      final calls = <Future<Object?> Function()>[
        () => repo.assign([2001]),
        () => repo.assign([2001], urls: bgmMusicTargets([item]).urls),
        () => repo.assign([2001], urls: [for (var i = 0; i < 11; i++) 'https://store.example.com/package/$i']),
        () => repo.move(7001),
        () => repo.move(7001, toSids: [7001]),
        () => repo.move(7001, toUrls: ['x']),
        () => repo.override(7001, {'name_tw': 'x'}),
        () => repo.search('x', limit: 100),
      ];
      for (final (i, call) in calls.indexed) {
        late Future<Object?> sent;
        expect(() => sent = call(), returnsNormally, reason: 'call $i threw before it returned its future');
        var caught = 0;
        await sent.then<void>((_) {}).catchError((Object _) {
          caught++;
        }, test: (e) => e is ArgumentError);
        expect(caught, 1, reason: 'call $i');
      }
    });

    test('a move onto itself or nowhere', () async {
      await refused((r) => r.move(7001));
      await refused((r) => r.move(7001, toSids: [7002, 7001]));
      await refused((r) => r.move(7001, toSids: [7001], toUrls: ['https://store.example.com/package/101']));
    });

    test('an override key the plugin does not know', () async {
      await refused((r) => r.override(7001, {'name_tw': '示例'}));
      await refused((r) => r.override(7001, {'name': 'x', 'summary_cn': 'y'}));
    });
  });

  group('C. what is answered', () {
    BgmMusicFakeEditor answering(String sample) =>
        BgmMusicFakeEditor(answer: (_, _) => (status: 200, data: bgmMusicSample(sample)));

    test('assign', () async {
      final r = await answering(
        'mod_assign.json',
      ).repo().assign([2002], sids: [7001], urls: ['https://x.example.com/1']);
      expect((r.count, r.batch, r.partial), (1, 51, true));
      expect(r.sids, [7001, 3000000003]);
      expect(r.same.map((e) => e.tid), [2012, 2005]);
    });

    test('a release typed in by hand, new and edited', () async {
      final created = await answering('mod_manual_new.json').repo().manualAssign([2001, 2002], _form);
      expect((created.count, created.batch, created.sid), (2, 52, 3000000004));
      expect(created.sids, [3000000004]);
      final edited = await answering('mod_manual_edit.json').repo().manualEdit(3000000002, _form);
      expect((edited.count, edited.batch, edited.sid), (1, 53, 3000000002));
    });

    test('best, exclude, requeue, confirm, move', () async {
      expect((await answering('mod_best.json').repo().best([2001, 2002])).count, 2);
      expect((await answering('mod_exclude.json').repo().exclude([2001])).batch, 55);
      expect((await answering('mod_requeue.json').repo().requeue([2001])).count, 3);
      expect((await answering('mod_confirm.json').repo().confirm([2001])).batch, 57);
      final move = await answering('mod_move.json').repo().move(7001, toSids: [7002]);
      expect((move.count, move.batch), (4, 60));
    });

    test('rematch, override, refresh, undo', () async {
      final rematch = await answering('mod_rematch.json').repo().rematch(2009);
      expect((rematch.score, rematch.limited, rematch.batch), (0.87, true, 58));
      expect(rematch.sids, [7001]);
      expect((await answering('mod_rematch_none.json').repo().rematch(2009)).sids, isEmpty);
      final override = await answering('mod_override.json').repo().override(7001, {'name_cn': '示例单曲'});
      expect((override.ok, override.batch), (true, 61));
      final refresh = await answering('mod_refresh.json').repo().refresh(7001);
      expect((refresh.ok, refresh.limited, refresh.batch), (true, true, 0));
      final undo = await answering('mod_undo.json').repo().undo(51);
      expect((undo.count, undo.skipped, undo.left), (200, 3, 57));
      expect((await answering('mod_undo_done.json').repo().undo(51)).left, 0);
    });
  });

  group('D. a stale form hash', () {
    test('bad_request: the page asked again, the write sent once more with the new form hash', () async {
      var n = 0;
      final editor = BgmMusicFakeEditor(
        pages: [bgmMusicSample('mod_page.html'), bgmMusicModPage('YYYYYYYY')],
        answer: (_, _) => n++ == 0
            ? (status: 400, data: bgmMusicSample('mod_err_bad_request.json'))
            : (status: 200, data: bgmMusicSample('mod_manual_new.json')),
      );
      final start = bgmMusicChanges.value;
      final result = await editor.repo().manualAssign([2001], _form);
      expect(result.sid, 3000000004);
      expect(editor.gets, hasLength(2));
      expect(editor.posts.map((e) => e.$2['formhash']), ['XXXXXXXX', 'YYYYYYYY']);
      expect(editor.bodies, [
        {'tids': '2001', ..._formFields},
        {'tids': '2001', ..._formFields},
      ]);
      expect(bgmMusicChanges.value, start + 1, reason: 'the refusal is no change; the write carried out is one');
    });

    test('a second bad_request fails, without a third send or a change stamped', () async {
      final editor = BgmMusicFakeEditor(
        answer: (_, _) => (status: 400, data: bgmMusicSample('mod_err_bad_request.json')),
      );
      final start = bgmMusicChanges.value;
      await expectLater(
        editor.repo().exclude([2001]),
        bgmMusicFails(BgmMusicFailure.badRequest, code: 'bad_request', status: 400),
      );
      expect(editor.posts, hasLength(2));
      expect(editor.gets, hasLength(2));
      expect(bgmMusicChanges.value, start);
      // The refused form hash is not kept: the next op asks the page again.
      await expectLater(editor.repo().exclude([2001]), bgmMusicFails(BgmMusicFailure.badRequest));
      expect(editor.gets, hasLength(4));
    });

    test('no configuration when asked again: no editor, nothing sent again', () async {
      final editor = BgmMusicFakeEditor(
        pages: [bgmMusicSample('mod_page.html'), bgmMusicSample('mod_page_denied.html')],
        answer: (_, _) => (status: 400, data: bgmMusicSample('mod_err_bad_request.json')),
      );
      await expectLater(editor.repo().assign([2001], sids: [7001]), bgmMusicFails(BgmMusicFailure.notEditor));
      expect(editor.posts, hasLength(1));
    });

    test('bad_request at another status, or another 400, is not sent again', () async {
      for (final answer in <BgmMusicHttp>[
        (status: 200, data: '{"error":"bad_request"}'),
        (status: 400, data: '{"error":"bad_op"}'),
        (status: 400, data: '<html>bad request</html>'),
      ]) {
        BgmMusicModRepository.resetMemory();
        final editor = BgmMusicFakeEditor(answer: (_, _) => answer);
        await expectLater(editor.repo().manualAssign([2001], _form), throwsA(isA<BgmMusicException>()));
        expect(editor.posts, hasLength(1), reason: '$answer');
        expect(editor.gets, hasLength(1));
      }
    });
  });

  group('E. never a second send otherwise', () {
    for (final (what, sample, status, kind, limited) in <(String, String, int, BgmMusicFailure, bool)>[
      ('busy', 'mod_err_busy.json', 200, BgmMusicFailure.busy, false),
      ('bad_subject', 'mod_err_bad_subject.json', 200, BgmMusicFailure.badSubject, false),
      ('bad_subject', 'mod_err_bad_subject_limited.json', 200, BgmMusicFailure.badSubject, true),
      ('bad_subject', 'mod_err_bad_subject_unreadable.json', 200, BgmMusicFailure.badSubject, false),
      ('no_name', 'mod_err_no_name.json', 200, BgmMusicFailure.noName, false),
      ('no_subject', 'mod_err_no_subject.json', 200, BgmMusicFailure.noSubject, false),
      ('no_subject', 'mod_err_no_subject.json', 404, BgmMusicFailure.noSubject, false),
      ('not_upgraded', 'mod_err_not_upgraded.json', 200, BgmMusicFailure.notUpgraded, false),
      ('no_thread', 'mod_err_no_thread.json', 403, BgmMusicFailure.noThread, false),
      ('no_permission', 'mod_err_no_permission.json', 403, BgmMusicFailure.noPermission, false),
      ('bad_op', 'mod_err_bad_op.json', 400, BgmMusicFailure.badOp, false),
    ]) {
      test('$what ($sample at $status): every write told, sent once, no change stamped', () async {
        final editor = BgmMusicFakeEditor(answer: (_, _) => (status: status, data: bgmMusicSample(sample)));
        final repo = editor.repo();
        final start = bgmMusicChanges.value;
        for (final (_, call) in _writes) {
          await expectLater(call(repo), bgmMusicFails(kind, code: what, status: status, limited: limited));
        }
        expect(editor.posts.map((e) => e.$1), _writes.map((e) => e.$1));
        expect(editor.gets, hasLength(1));
        expect(bgmMusicChanges.value, start, reason: 'a refusal changed nothing');
      });
    }

    test('no answer: every write has an unknown outcome, is sent once and stamps a change', () async {
      final editor = BgmMusicFakeEditor(answer: (_, _) => null);
      final repo = editor.repo();
      for (final (op, call) in _writes) {
        final start = bgmMusicChanges.value;
        await expectLater(call(repo), bgmMusicFails(BgmMusicFailure.outcomeUnknown, code: '', status: 0));
        expect(bgmMusicChanges.value, start + 1, reason: op);
      }
      expect(editor.posts.map((e) => e.$1), _writes.map((e) => e.$1));
    });

    for (final (what, answer) in <(String, BgmMusicHttp)>[
      ('a 200 page', (status: 200, data: '<html>提示信息</html>')),
      ('a 502 page', (status: 502, data: '<html>bad gateway</html>')),
      ('a 504 without a body', (status: 504, data: null)),
      ('a JSON list', (status: 200, data: '[]')),
      ('a cut answer', (status: 200, data: '{"n":1,"bat')),
    ]) {
      test('$what: every write has an unknown outcome with its status, sent once, a change stamped', () async {
        final editor = BgmMusicFakeEditor(answer: (_, _) => answer);
        final repo = editor.repo();
        for (final (op, call) in _writes) {
          final start = bgmMusicChanges.value;
          await expectLater(call(repo), bgmMusicFails(BgmMusicFailure.outcomeUnknown, status: answer.status));
          expect(bgmMusicChanges.value, start + 1, reason: op);
        }
        expect(editor.posts, hasLength(_writes.length));
      });
    }

    test('an error status with JSON and no code is a failure, and no change', () async {
      final editor = BgmMusicFakeEditor(answer: (_, _) => (status: 500, data: '{"n":1,"batch":3}'));
      final start = bgmMusicChanges.value;
      await expectLater(editor.repo().exclude([2001]), bgmMusicFails(BgmMusicFailure.other, status: 500));
      expect(editor.posts, hasLength(1));
      expect(bgmMusicChanges.value, start);
    });
  });

  group('F. the change stamp', () {
    test('every write carried out moves it by one', () async {
      final editor = BgmMusicFakeEditor(
        answer: (op, _) => (status: 200, data: op == 'undo' ? '{"n":1,"skip":0,"left":0}' : '{"n":1,"batch":7}'),
      );
      final repo = editor.repo();
      for (final (op, call) in _writes) {
        final start = bgmMusicChanges.value;
        await call(repo);
        expect(bgmMusicChanges.value, start + 1, reason: op);
      }
    });

    test('listeners are told once a write', () async {
      var told = 0;
      void listener() => told++;
      bgmMusicChanges.addListener(listener);
      addTearDown(() => bgmMusicChanges.removeListener(listener));
      final repo = BgmMusicFakeEditor().repo();
      await repo.exclude([2001]);
      await repo.log();
      await repo.confirm([2001]);
      expect(told, 2);
    });
  });

  group('G. the account', () {
    test('changed before a write: not sent, no change stamped', () async {
      final editor = BgmMusicFakeEditor();
      final repo = editor.repo();
      await repo.thread(2001);
      editor.uid = 1001;
      final start = bgmMusicChanges.value;
      for (final (_, call) in _writes) {
        await expectLater(call(repo), throwsA(isA<IdentityChangedException>()));
      }
      expect(editor.posts, hasLength(1));
      expect(bgmMusicChanges.value, start);
    });

    test('changed while a write was refused for its form hash: dropped, not sent again', () async {
      late BgmMusicFakeEditor editor;
      editor = BgmMusicFakeEditor(
        answer: (_, _) {
          editor.uid = 0;
          return (status: 400, data: bgmMusicSample('mod_err_bad_request.json'));
        },
      );
      await expectLater(editor.repo().confirm([2001]), throwsA(isA<IdentityChangedException>()));
      expect(editor.posts, hasLength(1));
      expect(editor.gets, hasLength(1));
    });

    // The plugin carried the write out, but for the account logged in when it was sent: its batch is not this
    // account's to show or undo. The index did change, so the pages are told.
    test('changed while a write was out, answered 200: the answer dropped, the change stamped', () async {
      late BgmMusicFakeEditor editor;
      editor = BgmMusicFakeEditor(
        answer: (_, _) {
          editor.uid = 1001;
          return (status: 200, data: bgmMusicSample('mod_exclude.json'));
        },
      );
      final start = bgmMusicChanges.value;
      await expectLater(editor.repo().exclude([2001]), throwsA(isA<IdentityChangedException>()));
      expect(editor.posts, hasLength(1));
      expect(bgmMusicChanges.value, start + 1);
    });

    test('another account sends with its own form hash', () async {
      final editor = BgmMusicFakeEditor(pages: [bgmMusicSample('mod_page.html'), bgmMusicModPage('YYYYYYYY')]);
      await editor.repo().exclude([2001]);
      editor.uid = 1001;
      await editor.repo().exclude([2002]);
      expect(editor.posts.map((e) => (e.$2['formhash'], e.$2['tids'])), [('XXXXXXXX', '2001'), ('YYYYYYYY', '2002')]);
    });
  });
}
