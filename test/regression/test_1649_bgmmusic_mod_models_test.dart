/// The editor's answers of the music index plugin (`bgmmusic:mod`, 1.7.0) as the app's models read them
/// (`lib/features/bgmmusic/models/bgmmusic_mod.dart`).
///
/// - Every answer of the samples of test/data/bgmmusic (one per `op`, in the plugin's shapes) is read whole: the
///   configuration with its search sources in their groups, the rows of every tab, the log, a thread with its
///   hand-typed form, search results known by id or only by their page, a release with what an editor set, the
///   results of the writes (`sids`, `same`, `partial`, `sid`, `score`, `left`).
/// - Thread titles and board names come HTML-escaped as the forum stores them and are decoded once; release names
///   are left as they come.
/// - A release id reaches ten digits and stays whole.
/// - A strange answer never throws: a missing or mistyped key has its default, an element that cannot be read is
///   left out.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/bgmmusic/$name').readAsStringSync()) as Map<String, dynamic>;

BgmMusicEditorConf _conf() => BgmMusicEditorConf.fromJson(
  jsonDecode(BgmMusicModRepository.dataConfOf(File('test/data/bgmmusic/mod_page.html').readAsStringSync())!),
)!;

void main() {
  group('A. the configuration', () {
    test('every key of data-conf', () {
      final conf = _conf();
      expect(conf.formHash, 'XXXXXXXX');
      expect(conf.forums.map((e) => (e.fid, e.name)), [(21, '音乐区'), (22, "原声 & 同人 'A'")]);
      expect((conf.fid, conf.tid, conf.sid, conf.tab, conf.admin), (21, 2001, 0, 'doubt', true));
      expect(conf.idBase, 3000000000);
    });

    test('the sources in their groups, in the order sent, and the hints', () {
      final conf = _conf();
      expect(conf.sources.map((g) => g.label), ['Bangumi', '资料库', '商店']);
      expect(conf.sources.map((g) => g.sources.map((s) => s.key).toList()), [
        ['bgm'],
        ['local', 'mb', 'discogs'],
        ['apple', 'mora', 'ototoy', 'bandcamp', 'sonyselect', 'steam'],
      ]);
      expect(conf.sources[1].sources.first.label, '本站已收录');
      expect(conf.sourceLabel('sonyselect'), '索尼精选');
      expect(conf.sourceLabel('later'), 'later', reason: 'a source the configuration does not list');
      expect(conf.hints.keys, ['bandcamp', 'mora', 'steam', 'local']);
      expect(conf.hints['mora'], '搜不到时只输入标题或艺术家试试');
      expect(conf.hints['bgm'], isNull);
    });

    test('which ids are Bangumi subjects', () {
      final conf = _conf();
      expect(conf.isBangumi(7001), isTrue);
      expect(conf.isBangumi(2999999999), isTrue);
      expect(conf.isBangumi(3000000000), isFalse);
      expect(conf.isBangumi(3000000001), isFalse);
      expect(conf.isBangumi(0), isFalse);
    });

    test('the form hash is not in its text', () {
      expect(_conf().toString(), isNot(contains('XXXXXXXX')));
    });

    test('no object, or no form hash: no configuration', () {
      expect(BgmMusicEditorConf.fromJson(null), isNull);
      expect(BgmMusicEditorConf.fromJson('x'), isNull);
      expect(BgmMusicEditorConf.fromJson(const <Object?>[]), isNull);
      expect(BgmMusicEditorConf.fromJson(const <String, dynamic>{'forums': <Object?>[]}), isNull);
      expect(BgmMusicEditorConf.fromJson(const <String, dynamic>{'hash': ''}), isNull);
    });

    test('a configuration of strange values still reads', () {
      final conf = BgmMusicEditorConf.fromJson(<String, dynamic>{
        'hash': 'XXXXXXXX',
        'forums': [
          {'fid': '21', 'name': 7},
          {'name': 'no id'},
          'x',
          null,
        ],
        'fid': '21',
        'tid': null,
        'sid': 3000000001.0,
        'tab': 5,
        'admin': '1',
        // PHP sends [] for an empty array; a group that is no object, an empty group and a label that is none.
        'sources': {
          'A': {'bgm': 'Bangumi', 'x': null, '': 'no key'},
          'B': <Object?>[],
          'C': 'x',
          'D': <String, dynamic>{},
        },
        'hints': <Object?>[],
        'idBase': 'x',
      })!;
      expect(conf.forums.map((e) => (e.fid, e.name)), [(21, '7')]);
      expect((conf.fid, conf.tid, conf.sid, conf.tab, conf.admin), (21, 0, 3000000001, '5', true));
      expect(conf.sources.map((g) => g.label), ['A']);
      expect(conf.sources.single.sources.map((s) => (s.key, s.label)), [('bgm', 'Bangumi')]);
      expect(conf.hints, isEmpty);
      expect(conf.idBase, BgmMusicEditorConf.defaultIdBase);

      final bare = BgmMusicEditorConf.fromJson(const <String, dynamic>{'hash': 'XXXXXXXX', 'sources': <Object?>[]})!;
      expect([bare.forums, bare.sources, bare.hints.keys], everyElement(isEmpty));
      expect(bare.admin, isFalse);
    });
  });

  group('B. the lists', () {
    test('unmatched: rows, the best candidate, titles decoded', () {
      final list = BgmMusicModList.fromJson(_json('mod_list_unmatched.json'));
      expect((list.total, list.perPage), (2, 30));
      expect(list.counts, {'unmatched': 2, 'pending': 1, 'matched': 3, 'excluded': 2});
      expect(list.counts.containsKey('doubt'), isFalse);
      final row = list.rows.first;
      expect((row.tid, row.fid, row.status, row.score, row.candidates), (2002, 22, 3, 0.41, 3));
      expect(row.subject, '[示例] Alice - Sample Single & B-side <FLAC>');
      expect(row.forum, '原声 & 同人');
      expect((row.author, row.date), ('Alice', '2026-12-1'));
      expect((row.title, row.artist, row.query), ('Sample Single', 'Alice', 'Sample Single Alice'));
      expect(row.links, isEmpty);
      expect(row.doubts, isEmpty);
      final best = row.best!;
      expect((best.sid, best.score, best.summary), (7001, 0.41, '一首示例单曲的简介'));
      expect((best.name, best.cn, best.title, best.artist), ('Sample Single', '示例单曲', '示例单曲', 'Alice'));
      expect((best.date, best.platform), ('2024-04-01', 'Bangumi · 单曲'));
      expect(best.image, 'https://example.com/cover/7001.jpg');
      expect((best.url, best.link, best.openLink), ('', 'https://example.com/subject/7001', best.link));

      final bare = list.rows.last;
      expect((bare.tid, bare.title, bare.artist, bare.query, bare.best, bare.candidates), (2001, '', '', '', null, 0));
    });

    test('doubt: the reasons as the plugin words them, the links', () {
      final row = BgmMusicModList.fromJson(_json('mod_list_doubt.json')).rows.single;
      expect(row.doubts, ['分数接近门槛', '关联了 3 个发行']);
      expect(row.status, 1);
      expect(row.links.map((e) => e.sid), [7002, 7001, 3000000001]);
      expect(row.links.last.platform, 'mora');
      expect(row.links.first.artist, 'Alice、Bob');
      // A link is no candidate: it has no score, which is not a score of 0.
      expect(row.links.map((e) => e.score), everyElement(isNull));
    });

    test('pending and matched', () {
      final pending = BgmMusicModList.fromJson(_json('mod_list_pending.json')).rows.single;
      expect((pending.tid, pending.status, pending.best), (2004, 0, null));
      expect(pending.links, isEmpty);
      final matched = BgmMusicModList.fromJson(_json('mod_list_matched.json'));
      expect(matched.rows.map((e) => (e.tid, e.status)), [(2007, 2), (2006, 2), (2003, 1)]);
      // A release typed in by hand: an id from idBase up, no page to open.
      final manual = matched.rows.first.links.single;
      expect((manual.sid, manual.link, manual.openLink, manual.title), (3000000002, '', '', '示例同人专辑'));
      // A candidate the index has no row of: the plugin's stub.
      expect(matched.rows[1].best!.name, '#7009');
    });

    test('excluded: skipped automatically or by an editor', () {
      final rows = BgmMusicModList.fromJson(_json('mod_list_excluded.json')).rows;
      expect(rows.map((e) => e.status), [BgmMusicModRow.statusSkipped, BgmMusicModRow.statusExcluded]);
      expect((BgmMusicModRow.statusSkipped, BgmMusicModRow.statusExcluded), (4, 5));
    });

    test('a list of strange values', () {
      final list = BgmMusicModList.fromJson(<String, dynamic>{
        'total': '7',
        'perpage': 0,
        'rows': [
          {
            'tid': '2001',
            'status': '4',
            'score': '0.5',
            'doubts': 'x',
            'links': 'x',
            'best': <Object?>[],
            'ncand': null,
          },
          {'subject': 'no tid'},
          null,
          3,
        ],
        'counts': <Object?>[],
      });
      expect((list.total, list.perPage), (7, 30));
      expect(list.counts, isEmpty);
      final row = list.rows.single;
      expect((row.tid, row.status, row.score, row.best), (2001, 4, 0.5, null));
      expect([row.doubts, row.links], everyElement(isEmpty));
      final empty = BgmMusicModList.fromJson(const <String, dynamic>{'rows': 'x', 'counts': 'y'});
      expect(empty.total, 0);
      expect([empty.rows, empty.counts.keys], everyElement(isEmpty));
    });
  });

  group('C. the log', () {
    test('batches with their items', () {
      final log = BgmMusicModLog.fromJson(_json('mod_log.json'));
      expect((log.total, log.perPage), (4, 30));
      expect(log.rows.map((e) => (e.batch, e.action, e.undone)), [
        (44, 'manual', false),
        (43, 'override', true),
        (42, 'move', false),
        (41, 'assign', false),
      ]);
      expect((log.rows.first.time, log.rows.first.user), ('2026-12-18 21:05', 'Alice'));
      final manual = log.rows.first.items.single;
      expect((manual.tid, manual.sid, manual.releaseName, manual.ofRelease), (0, 3000000002, '示例同人专辑', true));
      expect((manual.from, manual.to), ('', ''));
      final move = log.rows[2].items;
      expect(move.map((e) => (e.tid, e.sid, e.ofRelease)), [(2006, 7002, false), (2010, 7002, false)]);
      expect(move.last.subject, '', reason: 'the thread is gone');
      final assign = log.rows.last.items;
      expect(assign.first.subject, '[示例] Alice - Sample Single & B-side <FLAC>');
      expect((assign.first.from, assign.first.to), ('未匹配', '人工：示例单曲、Sample Import'));
      expect((assign.last.from, assign.last.to), ('未收录', '已排除'));
      expect(BgmMusicLogEntry.actionCleanup, 'cleanup');
    });

    test('a log of strange values', () {
      final log = BgmMusicModLog.fromJson(<String, dynamic>{
        'rows': [
          {
            'batch': '9',
            'undone': '1',
            'items': [null, 'x', <String, dynamic>{}],
          },
          {'time': 'no batch'},
          'x',
        ],
      });
      final entry = log.rows.single;
      expect((entry.batch, entry.undone, entry.action), (9, true, ''));
      expect(entry.items.single.tid, 0);
      expect(entry.items.single.ofRelease, isFalse);
    });
  });

  group('D. a thread', () {
    test('preview, candidates, the parsed title and the hand-typed form', () {
      final thread = BgmMusicModThread.fromJson(_json('mod_thread.json'));
      final p = thread.preview;
      expect((p.tid, p.author, p.date, p.replies, p.views), (2002, 'Alice', '2026-12-1', 12, 345));
      expect(p.subject, '[示例] Alice - Sample Single & B-side <FLAC>');
      expect(p.image, 'https://example.com/attach/forum/cover.jpg');
      expect(p.text, startsWith('示例单曲 发售日'));
      expect(thread.links, isEmpty);
      expect(thread.candidates.map((e) => (e.sid, e.score)), [(7001, 0.41), (7009, 0.33), (3000000001, 0.3)]);
      expect(
        (thread.title, thread.artist, thread.query, thread.status),
        ('Sample Single', 'Alice', 'Sample Single Alice', 3),
      );
      expect(thread.limited, isFalse);
      final m = thread.manual;
      expect((m.name, m.artists, m.date, m.media, m.kind), ('Sample Single', 'Alice', '2024-04-01', 'CD', ''));
      expect(m.hasName, isTrue);
    });

    test('a thread the plugin has no record of: no status', () {
      final thread = BgmMusicModThread.fromJson(_json('mod_thread_new.json'));
      expect(thread.status, isNull);
      expect((thread.limited, thread.query), (true, '新帖子'));
      expect(thread.candidates, isEmpty);
      expect(thread.preview.image, '');
    });

    test('a thread of strange values', () {
      final thread = BgmMusicModThread.fromJson(const <String, dynamic>{
        'preview': null,
        'links': 'x',
        'cands': [3, null],
        'status': 'x',
        'manual': <Object?>[],
      });
      expect((thread.preview.tid, thread.preview.subject), (0, ''));
      expect([thread.links, thread.candidates], everyElement(isEmpty));
      expect((thread.title, thread.status), ('', null));
      expect((thread.manual.name, thread.manual.media, thread.manual.hasName), ('', '', false));
      expect(BgmMusicModThread.fromJson(const <String, dynamic>{'status': '5'}).status, 5);
    });
  });

  group('E. releases found', () {
    test('of Bangumi and of the index: known by id', () {
      final bgm = BgmMusicItems.fromJson(_json('mod_search_bgm.json'));
      expect(bgm.items.map((e) => (e.sid, e.hasId, e.key)), [
        (7001, true, 's7001'),
        (7002, true, 's7002'),
        (7003, true, 's7003'),
      ]);
      expect((bgm.limited, bgm.cached), (false, false));
      expect(bgm.items.last.title, 'Sample Live', reason: 'no Chinese name: the name');
      final local = BgmMusicItems.fromJson(_json('mod_search_local.json'));
      expect(local.items.map((e) => e.sid), [3000000001, 3000000002, 7001]);
      expect(local.items.every((e) => e.url.isEmpty), isTrue);
    });

    test('of an outside source: known only by the page to import', () {
      final store = BgmMusicItems.fromJson(_json('mod_search_store.json'));
      expect(store.cached, isTrue);
      final first = store.items.first;
      expect((first.sid, first.hasId), (0, false));
      expect(first.url, 'https://store.example.com/package/101');
      expect((first.link, first.openLink), (first.url, first.url));
      expect(first.key, 'uhttps://store.example.com/package/101');
      expect(first.platform, 'mora · Hi-Res 24bit/96kHz · 2 首');
      expect(store.items.last.url, 'https://store.example.com/package/102?a=1,2');
      final pasted = BgmMusicItems.fromJson(_json('mod_search_url.json')).items.single;
      expect((pasted.sid, pasted.artist), (0, 'Carol'));
      expect(BgmMusicItems.fromJson(_json('mod_search_limited.json')).limited, isTrue);
    });

    // Only a candidate is scored: a page shows "0.00" for a score of 0 and nothing for none.
    test('a release found has no score, a candidate has', () {
      for (final sample in [
        'mod_search_bgm.json',
        'mod_search_local.json',
        'mod_search_store.json',
        'mod_search_url.json',
        'mod_related.json',
      ]) {
        final items = BgmMusicItems.fromJson(_json(sample)).items;
        expect(items, isNotEmpty, reason: sample);
        expect(items.map((e) => e.score), everyElement(isNull), reason: sample);
      }
      final thread = BgmMusicModThread.fromJson(_json('mod_thread.json'));
      expect(thread.candidates.map((e) => e.score), everyElement(isNotNull));
      expect(BgmMusicItem.fromJson(const <String, dynamic>{'sid': 7001, 'score': 0})!.score, 0);
      expect(BgmMusicItem.fromJson(const <String, dynamic>{'sid': 7001, 'score': null})!.score, isNull);
    });

    test('related: the relation is in the platform', () {
      final related = BgmMusicItems.fromJson(_json('mod_related.json'));
      expect(related.items.map((e) => (e.sid, e.platform)), [(7004, 'Bangumi · 片头曲'), (7005, 'Bangumi · 原声集')]);
    });

    test('the picked releases as the writes take them', () {
      final picked = [
        ...BgmMusicItems.fromJson(_json('mod_search_store.json')).items,
        ...BgmMusicItems.fromJson(_json('mod_search_local.json')).items,
        BgmMusicItems.fromJson(_json('mod_search_bgm.json')).items.first,
        BgmMusicItems.fromJson(_json('mod_search_store.json')).items.first,
      ];
      final targets = bgmMusicTargets(picked);
      expect(targets.sids, [3000000001, 3000000002, 7001]);
      expect(targets.urls, ['https://store.example.com/package/101', 'https://store.example.com/package/102?a=1,2']);
      final none = bgmMusicTargets(const []);
      expect([none.sids, none.urls], everyElement(isEmpty));
    });

    test('a release with neither an id nor a page is left out; a link that is no web address is not opened', () {
      final items = BgmMusicItems.fromJson(<String, dynamic>{
        'items': [
          {'sid': 0, 'url': '', 'name': 'nothing to save'},
          {'sid': 0, 'url': '  ', 'name': 'blank'},
          {'sid': -3, 'name': 'negative'},
          {'name': 'no keys'},
          null,
          'x',
          {'sid': '3000000009', 'link': 'javascript:alert(1)', 'score': '0.5', 'img': 5},
          {'sid': 0, 'url': ' https://store.example.com/a ', 'link': 'HTTPS://store.example.com/a'},
        ],
        'limited': 1,
      });
      expect(items.limited, isTrue);
      expect(items.items.map((e) => e.key), ['s3000000009', 'uhttps://store.example.com/a']);
      final first = items.items.first;
      expect((first.sid, first.openLink, first.score, first.image, first.name), (3000000009, '', 0.5, '5', ''));
      expect(items.items.last.openLink, 'HTTPS://store.example.com/a');
      expect(BgmMusicItems.fromJson(const <String, dynamic>{'items': <String, dynamic>{}}).items, isEmpty);
    });
  });

  group('F. a release', () {
    test('of Bangumi: fetched and set names, no hand-typed form', () {
      final subject = BgmMusicModSubject.fromJson(_json('mod_subject.json'));
      expect((subject.item!.sid, subject.source, subject.threads, subject.manual), (7001, 'bgm', 4, null));
      expect(subject.auto, {'name': 'Sample Single', 'name_cn': '示例单曲旧名', 'summary': '抓取到的简介'});
      expect(subject.override, {'name_cn': '示例单曲'});
      expect(subject.auto.keys, BgmMusicModSubject.overrideKeys);
    });

    test('typed in by hand: its form', () {
      final subject = BgmMusicModSubject.fromJson(_json('mod_subject_manual.json'));
      expect(subject.source, BgmMusicModSubject.sourceManual);
      expect(subject.override, isEmpty);
      expect(subject.manual!.toFields(), {
        'name': 'Sample Doujin',
        'name_cn': '示例同人专辑',
        'artists': 'Bob、Carol',
        'date': '2009-08',
        'media': 'CD',
        'kind': 'album',
        'url': 'https://db.example.com/cd/1668',
        'image': '',
        'label': 'Sample Circle',
        'catno': 'SMPL-001',
        'tracks': 'ON/OFF | 4:12\n2-01 第二张碟的第一首',
        'summary': '手动录入的简介',
      });
    });

    test('the form: twelve fields always, the lists the plugin takes', () {
      expect(const BgmMusicManual().toFields().keys, [
        'name',
        'name_cn',
        'artists',
        'date',
        'media',
        'kind',
        'url',
        'image',
        'label',
        'catno',
        'tracks',
        'summary',
      ]);
      expect(const BgmMusicManual().toFields().values, everyElement(''));
      expect(BgmMusicManual.medias, ['', 'CD', 'Digital', 'Vinyl', 'Cassette', 'DVD', 'Blu-ray']);
      expect(BgmMusicManual.kinds, ['', 'single', 'album']);
      expect(const BgmMusicManual(name: '  ').hasName, isFalse);
      final odd = BgmMusicManual.fromJson(const <String, dynamic>{'name': 7, 'tracks': null, 'media': <Object?>[]});
      expect((odd.name, odd.tracks, odd.media), ('7', '', ''));
    });

    test('a release of strange values', () {
      final subject = BgmMusicModSubject.fromJson(const <String, dynamic>{
        'item': null,
        'auto': <Object?>[],
        'override': <Object?>[],
        'manual': 'x',
        'threads': '3',
      });
      expect((subject.item, subject.source, subject.manual, subject.threads), (null, '', null, 3));
      expect([subject.auto.keys, subject.override.keys], everyElement(isEmpty));
    });
  });

  group('G. the results of the writes', () {
    test('assign: the releases linked, the threads of the same title, partial', () {
      final r = BgmMusicWriteResult.fromJson(_json('mod_assign.json'));
      expect((r.count, r.batch, r.partial, r.sid), (1, 51, true, 0));
      expect(r.sids, [7001, 3000000003]);
      expect(r.same.map((e) => (e.tid, e.subject)), [
        (2012, '[示例] Alice - Sample Single & B-side [MP3]'),
        (2005, '同名的另一帖'),
      ]);
      expect((r.ok, r.score, r.limited), (null, null, false));
    });

    test('a release typed in by hand: created or edited', () {
      final created = BgmMusicWriteResult.fromJson(_json('mod_manual_new.json'));
      expect((created.count, created.batch, created.sid), (2, 52, 3000000004));
      expect(created.sids, [3000000004]);
      expect(created.same, isEmpty);
      final edited = BgmMusicWriteResult.fromJson(_json('mod_manual_edit.json'));
      expect((edited.count, edited.batch, edited.sid), (1, 53, 3000000002));
      expect(edited.sids, isEmpty);
    });

    test('the counted writes', () {
      for (final (name, n, batch) in [
        ('mod_best.json', 2, 54),
        ('mod_exclude.json', 1, 55),
        ('mod_requeue.json', 3, 56),
        ('mod_confirm.json', 1, 57),
        ('mod_move.json', 4, 60),
      ]) {
        final r = BgmMusicWriteResult.fromJson(_json(name));
        expect((r.count, r.batch, r.partial), (n, batch, false), reason: name);
        expect(r.sids, isEmpty, reason: name);
      }
    });

    test('rematch: found or not', () {
      final found = BgmMusicWriteResult.fromJson(_json('mod_rematch.json'));
      expect((found.score, found.batch, found.limited, found.count), (0.87, 58, true, 0));
      expect(found.sids, [7001]);
      final none = BgmMusicWriteResult.fromJson(_json('mod_rematch_none.json'));
      expect((none.score, none.limited), (0, false));
      expect(none.sids, isEmpty);
    });

    test('override and refresh', () {
      final override = BgmMusicWriteResult.fromJson(_json('mod_override.json'));
      expect((override.ok, override.batch), (true, 61));
      final refresh = BgmMusicWriteResult.fromJson(_json('mod_refresh.json'));
      expect((refresh.ok, refresh.limited, refresh.batch), (true, true, 0));
      expect(BgmMusicWriteResult.fromJson(const <String, dynamic>{'ok': 0}).ok, isFalse);
    });

    test('undo: restored, skipped, left', () {
      final part = BgmMusicUndoResult.fromJson(_json('mod_undo.json'));
      expect((part.count, part.skipped, part.left), (200, 3, 57));
      final done = BgmMusicUndoResult.fromJson(_json('mod_undo_done.json'));
      expect((done.count, done.skipped, done.left), (57, 0, 0));
      final odd = BgmMusicUndoResult.fromJson(const <String, dynamic>{
        'n': '2',
        'skip': <Object?>[1, 2],
        'left': -4,
      });
      expect((odd.count, odd.skipped, odd.left), (2, 2, 0));
    });

    test('a result of strange values', () {
      final r = BgmMusicWriteResult.fromJson(const <String, dynamic>{
        'batch': '7',
        'n': null,
        'sids': ['7001', 0, 'x', 3000000005, null],
        'sid': '3000000006',
        'same': [
          2001,
          '2002',
          <String, dynamic>{'subject': 'no tid'},
          null,
          <String, dynamic>{'tid': '2003'},
        ],
        'partial': '1',
        'score': '0.25',
      });
      expect((r.batch, r.count, r.sid, r.partial, r.score), (7, 0, 3000000006, true, 0.25));
      expect(r.sids, [7001, 3000000005]);
      expect(r.same.map((e) => (e.tid, e.subject)), [(2001, ''), (2002, ''), (2003, '')]);
      final empty = BgmMusicWriteResult.fromJson(const <String, dynamic>{'sids': 'x', 'same': 'y'});
      expect([empty.sids, empty.same], everyElement(isEmpty));
      expect(empty.batch, 0);
    });
  });

  test('H. the tabs by the names the plugin takes', () {
    expect(BgmMusicTab.values.map((e) => e.name), ['unmatched', 'doubt', 'pending', 'matched', 'excluded']);
  });
}
