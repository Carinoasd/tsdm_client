/// The answers of the Bangumi index plugin (`bgmindex` 1.4.0) read into the app's models: the poster wall and the
/// probe (`bgmindex:api`, `do=list`), a subject's details (`do=subject`), the editor's configuration and the answers of
/// its `op`s (`bgmindex:mod`).
///
/// The models read leniently: a missing or mistyped key has its default, numbers may come as texts, unknown keys are
/// ignored, PHP's empty array (`[]`) stands for an empty object, and an answer that is no object gives null. Nothing
/// throws.
///
/// The samples of test/data/bgmindex are adapted from the handoff's recordings of a test forum, de-identified.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/bgmindex/$name.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  group('A. the poster wall', () {
    test("an editor's wall: every field", () {
      final wall = BgmIndexWall.fromJson(_json('list_editor'))!;
      expect(wall.version, 1);
      expect(wall.generated, 1700000000);
      expect(wall.info.forum.fid, 10);
      expect(wall.info.forum.name, '动画');
      expect(wall.info.forums, {11: '高清区', 12: '求助区', 13: '蓝光区'});
      expect(wall.info.admin, isTrue);
      expect(wall.info.edit!.fids, [11, 12, 13]);
      expect(wall.info.edit!.url, 'plugin.php?id=bgmindex:mod');
      expect(wall.info.canEdit, isTrue);
      expect(wall.typeId, 0);
      expect(wall.types, {1: '连载', 2: '完结'});
      expect(wall.pending, 2);
      expect(wall.dataVersion, 249);
      expect(wall.musicUrl, 'plugin.php?id=bgmmusic');

      expect(wall.threads.map((e) => e.tid), [1001, 1002, 1003]);
      final t = wall.threads[1];
      expect(t.fid, 11);
      expect(t.typeId, 2);
      expect(t.subject, '[示例字幕组][另一部作品][1080p][TV 01-12 Fin]');
      expect(t.author, 'Bob');
      expect(t.dateline, 1700000000);
      expect(t.lastPost, 1700000300);
      expect(t.replies, 5, reason: 'a number as a text');
      expect(t.views, 120);
      expect(t.price, 3);
      expect(t.readPerm, 10);
      expect(t.digest, 1);
      expect(t.group, '示例字幕组');
      expect(t.size, '12.5G');
      expect(t.scope, 'TV 01-12 Fin', reason: "a thread's sc is a text");
      expect(t.resolution, '1080p');
      expect(t.sids, [5002, 5003]);
      expect(wall.threads[2].sids, isEmpty, reason: "not matched yet: the editor's last card");

      expect(wall.subjects.keys, [5001, 5002, 5003]);
      final s = wall.subjects[5001]!;
      expect(s.ja, 'サンプル作品');
      expect(s.cn, '示例作品');
      expect(s.tw, '示例作品（台）');
      expect(s.hk, '');
      expect(s.en, 'Sample Work');
      expect(s.platform, 'TV');
      expect(s.kind, BgmIndexKind.tv);
      expect(s.date, '2022-10-08');
      expect(s.dateEnd, '2022-12-24');
      expect(s.episodes, 12);
      expect(s.score, 8.4, reason: "a subject's sc is a number");
      expect(s.rank, 72);
      expect(s.nsfw, isFalse);
      expect(s.image, 'https://example.com/cover/5001.jpg');
      expect(s.tags, ['TV', '日本', '漫画改', '音乐', '日常']);
      expect(s.seriesId, 5001);
      final movie = wall.subjects[5002]!;
      expect(movie.score, 7.9, reason: 'a score as a text');
      expect(movie.rank, 300);
      expect(movie.nsfw, isTrue);
      expect(movie.romaji, 'Mou Hitotsu');
      expect(movie.kind, BgmIndexKind.movie);
      expect(wall.subjects[5003]!.kind, BgmIndexKind.ova);

      expect(wall.series, {
        5001: [5001, 5002, 5004],
      });
      final music = wall.music![5001]!;
      expect(music.map((e) => (e.rsid, e.relation, e.name, e.image, e.count)), [
        (7001, 'OP', '示例主题曲', 'https://example.com/cover/7001.jpg', 3),
        (7002, 'ED', '示例片尾曲', '', 1),
      ]);
    });

    test('an old or odd answer: defaults, nothing thrown', () {
      final wall = BgmIndexWall.fromJson(_json('list_old'))!;
      expect(wall.info.forum.fid, 11, reason: 'a forum id as a text');
      expect(wall.info.forums, isEmpty);
      expect(wall.info.admin, isFalse);
      expect(wall.info.edit, isNull);
      expect(wall.info.canEdit, isFalse);
      expect(wall.version, 0);
      expect(wall.music, isNull, reason: 'no music index');
      expect(wall.musicUrl, '');
      expect(wall.types, isEmpty, reason: "PHP's empty array");
      expect(wall.series, isEmpty);
      expect(wall.threads.single.tid, 1004, reason: 'a thread without id and a non-object are left out');
      expect(wall.threads.single.sids, [5001], reason: 'what is no subject id is left out');
      expect(wall.threads.single.author, '');
      expect(wall.subjects.keys, [5001], reason: 'the id from the key; a key that is no number and a text left out');
      final s = wall.subjects[5001]!;
      expect(s.kind, BgmIndexKind.web);
      expect(s.score, 0, reason: 'no number');
      expect(s.tags, isEmpty, reason: 'no list');
    });

    test('no wall: no object, or no forum', () {
      expect(BgmIndexWall.fromJson(null), isNull);
      expect(BgmIndexWall.fromJson('<html>'), isNull);
      expect(BgmIndexWall.fromJson(const <Object?>[]), isNull);
      expect(BgmIndexWall.fromJson(const {'error': 'forum_disabled'}), isNull);
      expect(BgmIndexWall.fromJson(const {'forum': 'x'}), isNull);
      expect(decodeBgmIndexWall('not json'), isNull);
    });

    test("the probe's answer: an editor and a member who may edit nothing", () {
      final editor = BgmIndexForumInfo.fromJson(_json('probe_editor'))!;
      expect(editor.forum.name, '动画');
      expect(editor.forums.keys, [11, 12, 13]);
      expect(editor.admin, isTrue);
      expect(editor.edit!.fids, [11, 12, 13]);
      final member = BgmIndexForumInfo.fromJson(_json('probe_member'))!;
      expect(member.edit, isNull, reason: 'edit: null');
      expect(member.canEdit, isFalse);
      expect(member.admin, isFalse);
      expect(BgmIndexWall.fromJson(_json('probe_member'))!.threads, isEmpty);
    });

    // `admin` of `do=list` is set whenever the member may edit any forum of the answer (api.inc.php `$editFids ? 1 :
    // 0`): a forum's own moderator has it too. It is not the administrator flag of the editor's configuration.
    test("the answer's admin: a moderator of one subforum has it, as canEdit", () {
      final moderator = BgmIndexForumInfo.fromJson({
        'forum': {'fid': 10, 'name': '动画'},
        'forums': {'11': '高清区', '12': '求助区'},
        'admin': 1,
        'edit': {
          'url': 'plugin.php?id=bgmindex:mod',
          'fids': [12],
        },
      })!;
      expect(moderator.edit!.fids, [12]);
      expect(moderator.canEdit, isTrue);
      expect(moderator.admin, moderator.canEdit);
    });

    test('music: an empty object, a list, odd albums', () {
      final wall = BgmIndexWall.fromJson({
        'forum': {'fid': 10},
        'music': {
          '5001': [
            [7001],
            'junk',
            [0, 'x'],
          ],
          '5002': 'junk',
        },
      })!;
      expect(wall.music![5001]!.single.rsid, 7001);
      expect(wall.music![5001]!.single.name, '');
      expect(wall.music![5002], isEmpty);
      expect(
        BgmIndexWall.fromJson({
          'forum': {'fid': 10},
          'music': <Object?>[],
        })!.music,
        isEmpty,
        reason: 'not sent by 1.4.0 (it sends null), but read as no album',
      );
    });

    test('a music index without album: music null, its page set', () {
      final wall = BgmIndexWall.fromJson({
        'forum': {'fid': 10},
        'music': null,
        'musicUrl': 'plugin.php?id=bgmmusic',
      })!;
      expect(wall.music, isNull);
      expect(wall.musicUrl, 'plugin.php?id=bgmmusic', reason: 'the index is there');
    });
  });

  group('B. the subject kind', () {
    for (final (pf, kind) in [
      ('TV', BgmIndexKind.tv),
      ('WEB', BgmIndexKind.web),
      ('Web', BgmIndexKind.web),
      ('剧场版', BgmIndexKind.movie),
      ('OVA', BgmIndexKind.ova),
      ('OAD', BgmIndexKind.ova),
      (' TV ', BgmIndexKind.tv),
      ('其他', BgmIndexKind.other),
      ('', BgmIndexKind.other),
      ('劇場版', BgmIndexKind.other),
    ]) {
      test('"$pf" is ${kind.name}', () => expect(bgmIndexKindOf(pf), kind));
    }
  });

  group("C. a subject's details", () {
    test('summaries, aliases, tags, sources', () {
      final d = BgmIndexSubjectDetail.fromJson(_json('subject'))!;
      expect(d.id, 5001);
      expect(d.summary.keys, ['cn', 'tw', 'en']);
      expect(d.summary['en'], 'A sample summary…');
      expect(d.aliases, ['SW', 'Sample "Work"']);
      expect(d.tags, ['音乐', '日常', 'TV']);
      expect(d.sources, {'tw': 'acg:1', 'en': 'anilist:2'});
    });

    test('an answer without fields: the id asked, empty lists', () {
      final d = BgmIndexSubjectDetail.fromJson({'summary': <Object?>[]}, sid: 5009)!;
      expect(d.id, 5009);
      expect(d.summary, isEmpty);
      expect(d.aliases, isEmpty);
      expect(BgmIndexSubjectDetail.fromJson('x'), isNull);
    });
  });

  group("D. the editor's answers", () {
    test('the configuration', () {
      final conf = BgmIndexEditorConf.fromJson({
        'forums': [
          {'fid': 11, 'name': '高清区'},
          {'fid': '12', 'name': '求助区'},
          {'name': 'no fid'},
        ],
        'fid': 0,
        'tid': '1001',
        'sid': 0,
        'tab': 'unmatched',
        'hash': 'XXXXXXXX',
        'admin': 1,
      })!;
      expect(conf.forums.map((e) => (e.fid, e.name)), [(11, '高清区'), (12, '求助区')]);
      expect(conf.tid, 1001);
      expect(conf.tab, 'unmatched');
      expect(conf.formHash, 'XXXXXXXX');
      expect(conf.admin, isTrue);
      expect(conf.toString(), isNot(contains('XXXXXXXX')), reason: 'never in a log');
      expect(BgmIndexEditorConf.fromJson({'forums': <Object?>[]}), isNull, reason: 'no form hash');
    });

    test('a tab', () {
      final list = BgmIndexModList.fromJson(_json('mod_list_matched'));
      expect(list.total, 4);
      expect(list.perPage, 30);
      expect(list.counts, {'unmatched': 0, 'pending': 0, 'matched': 4, 'excluded': 2});
      final row = list.rows.single;
      expect(row.tid, 1001);
      expect(row.fid, 12);
      expect(row.forum, '求助区');
      expect(row.author, 'Alice');
      expect(row.status, 1);
      expect(row.score, 0.88);
      expect(row.names, hasLength(4));
      expect(row.seasons, isNull, reason: 'se: null');
      expect(row.movie, isFalse);
      expect(row.doubts, isEmpty);
      expect(row.links.single.sid, 5001);
      expect(row.links.single.score, isNull, reason: 'a link has no score');
      expect(row.best!.score, 0.88);
      expect(row.best!.image, '');
      expect(row.candidates, 5);
      final doubt = BgmIndexModList.fromJson(_json('mod_list_doubt'));
      expect(doubt.total, 1, reason: 'the only count of the doubt tab');
      expect(doubt.counts.containsKey('doubt'), isFalse);
      final doubtful = doubt.rows.single;
      expect(doubtful.doubts, ['分数接近门槛', '关联了 3 个条目'], reason: "the plugin's reasons, as texts");
      expect(doubtful.seasons, (2, 3));
      expect(doubtful.movie, isTrue);
      expect(doubtful.best, isNull);
      for (final (se, seasons) in <(Object?, (int, int)?)>[
        ([2, null], (2, 0)),
        ([2], null),
        (5, null),
        ('2', null),
        ([0, 0], null),
        (null, null),
      ]) {
        expect(BgmIndexModRow.fromJson({'tid': 1, 'se': se})!.seasons, seasons, reason: 'se: $se');
      }
      final empty = BgmIndexModList.fromJson(const {});
      expect((empty.total, empty.perPage), (0, 30));
      expect(empty.rows, isEmpty);
      expect(empty.counts, isEmpty);
    });

    test('the log', () {
      final log = BgmIndexModLog.fromJson(_json('mod_log'));
      expect(log.total, 87);
      expect(log.rows.map((e) => (e.batch, e.action, e.undone)), [(25, 'exclude', false), (24, 'assign', true)]);
      expect(log.rows.first.user, 'Bob');
      expect(log.rows.first.time, '2026-12-17 20:44');
      final item = log.rows.first.items.first;
      expect(
        (item.tid, item.subject, item.sid, item.subjectName, item.from, item.to),
        (
          1005,
          '补扫图15张',
          0,
          '',
          '未匹配',
          '已排除',
        ),
      );
    });

    test('a thread', () {
      final thread = BgmIndexModThread.fromJson(_json('mod_thread'));
      expect(thread.preview.tid, 1001);
      expect(thread.preview.author, 'Alice');
      expect(thread.preview.views, 1);
      expect(thread.preview.text, startsWith('求 示例作品'));
      expect(thread.links.single.sid, 5001);
      expect(thread.candidates.map((e) => (e.sid, e.score)), [(5001, 0.88), (5002, 0.75)]);
      expect(thread.candidates.first.summary, '一段示例简介…');
      expect(thread.names, hasLength(2));
      expect(thread.limited, isFalse);
      final empty = BgmIndexModThread.fromJson(const {'preview': 'x'});
      expect(empty.preview.tid, 0);
      expect(empty.candidates, isEmpty);
    });

    test('search, related, series, subject', () {
      final search = BgmIndexItems.fromJson(_json('mod_search'));
      expect(search.items.single.cn, '示例作品');
      expect(search.limited, isTrue, reason: 'kept: Bangumi limited the plugin');
      final related = BgmIndexItems.fromJson(_json('mod_related'));
      expect(related.items.single.relation, '续集');
      final series = BgmIndexSeriesPreview.fromJson(_json('mod_series'));
      expect(series.series[5001]!.map((e) => (e.sid, e.threads, e.kind)), [
        (5001, 1, BgmIndexKind.tv),
        (5002, 0, BgmIndexKind.movie),
      ]);
      final subject = BgmIndexModSubject.fromJson(_json('mod_subject'));
      expect(subject.item!.sid, 5001);
      expect(subject.auto.keys, containsAll(['name_cn', 'name_tw', 'name_en', 'name_hk', 'summary_cn']));
      expect(subject.auto['name_hk'], '');
      expect(subject.override, isEmpty, reason: "{} or PHP's []");
      expect(subject.threads, 1);
      expect(BgmIndexModSubject.fromJson(const {'override': <Object?>[]}).item, isNull);
    });

    test('write answers', () {
      final assign = BgmIndexWriteResult.fromJson({
        'n': 2,
        'batch': 26,
        'sids': [5001],
        'same': [
          1008,
          '1009',
          {'tid': 1010, 'subject': '同名的帖子'},
          {'subject': 'no tid'},
          null,
        ],
        'partial': true,
      });
      expect(assign.count, 2);
      expect(assign.batch, 26);
      expect(assign.sids, [5001]);
      expect(assign.same.map((e) => (e.tid, e.subject)), [(1008, ''), (1009, ''), (1010, '同名的帖子')]);
      expect(assign.partial, isTrue);
      expect(assign.score, isNull);
      expect(assign.ok, isNull, reason: 'no ok in the answer');
      expect(BgmIndexWriteResult.fromJson({'ok': 0}).ok, isFalse);
      expect(BgmIndexWriteResult.fromJson({'ok': 1, 'batch': 3}).ok, isTrue);

      final rematch = BgmIndexWriteResult.fromJson({
        'sids': [5001, 5002],
        'score': 0.91,
        'batch': 27,
        'limited': 1,
      });
      expect(rematch.sids, [5001, 5002]);
      expect((rematch.score, rematch.batch, rematch.limited), (0.91, 27, true));

      expect(BgmIndexWriteResult.fromJson(const {'batch': '28'}).batch, 28);
      expect(BgmIndexWriteResult.fromJson(const {}).batch, 0);

      final undo = BgmIndexUndoResult.fromJson(const {'n': 3, 'skip': 1});
      expect((undo.count, undo.skipped), (3, 1));
      expect(
        BgmIndexUndoResult.fromJson(const {
          'skip': <Object?>[1001, 1002],
        }).skipped,
        2,
      );
    });
  });
}
