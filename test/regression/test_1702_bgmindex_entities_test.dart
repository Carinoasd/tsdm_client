/// The texts the forum stores escaped are shown as the member typed them.
///
/// Discuz keeps a thread's subject, a forum's name and a thread type's name with their HTML special characters
/// escaped (`&amp;`, `&quot;`, `&lt;`, `&gt;`, `&#039;`), and the Bangumi index plugin sends them as stored: a title
/// read `Rock &amp; Roll` on the wall, the work page and the editor. They are decoded once when read
/// ([bgmIndexUnescape]):
///
/// - the wall: a thread's subject and its release group (read from the subject by the plugin), the forum's name, the
///   names of the forums below it and of the thread types;
/// - the editor: the forums of its configuration, a row's subject and forum, a thread's preview, the threads of the
///   same name offered after a save, the subjects of the log;
/// - only what the forum writes is decoded, and only once: a member who typed `&lt;` reads `&lt;`;
/// - names that come from Bangumi are not the forum's and stay as they are.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';

import 'fixtures/bgmindex_pages.dart';

void main() {
  group('bgmIndexUnescape', () {
    test("the forum's five, and a numeric entity", () {
      expect(bgmIndexUnescape('Rock &amp; Roll'), 'Rock & Roll');
      expect(bgmIndexUnescape('&quot;Live&quot; &lt;BD&gt; It&#039;s'), '"Live" <BD> It\'s');
      expect(bgmIndexUnescape('A&apos;B&nbsp;C'), "A'B C");
      expect(bgmIndexUnescape('&#x4F8B;&#20363;'), '例例');
    });

    test('once: what the member typed stays as typed', () {
      // Typed `&lt;b&gt;`, stored `&amp;lt;b&amp;gt;`.
      expect(bgmIndexUnescape('&amp;lt;b&amp;gt;'), '&lt;b&gt;');
      expect(bgmIndexUnescape('&amp;amp;'), '&amp;');
    });

    test('anything else is left as written', () {
      for (final text in ['no entity', 'A & B', 'R&D;', '&copy; &unknown;', '&#;', '&#xZZ;', '&#0;', '&#xD800;', '']) {
        expect(bgmIndexUnescape(text), text, reason: text);
      }
      expect(bgmIndexUnescape('&#99999999;'), '&#99999999;', reason: 'beyond Unicode');
    });
  });

  group('the wall', () {
    test("a thread's subject and group, the forum's name, the forums below and the thread types", () {
      final json = bgmEditorWall();
      (json['forum'] as Map)['name'] = '动画 &amp; 电影';
      json['forums'] = {'11': 'BD &amp; DVD', '12': '求助区'};
      json['types'] = {'1': '连载 &lt;TV&gt;', '2': '完结'};
      final thread = (json['threads'] as List)[1] as Map;
      thread['s'] = '[A&amp;B 字幕组][另一部作品] It&#039;s &quot;Fin&quot;';
      thread['g'] = 'A&amp;B 字幕组';
      final wall = BgmIndexWall.fromJson(json)!;
      expect(wall.info.forum.name, '动画 & 电影');
      expect(wall.info.forums, {11: 'BD & DVD', 12: '求助区'});
      expect(wall.types, {1: '连载 <TV>', 2: '完结'});
      final t = wall.threads.firstWhere((t) => t.tid == 1002);
      expect(t.subject, '[A&B 字幕组][另一部作品] It\'s "Fin"');
      expect(t.group, 'A&B 字幕组');
      // What has no entity is untouched.
      expect(wall.threads.first.subject, '求 示例作品 BD 1080p 资源');
    });

    test('decoded once', () {
      final json = bgmEditorWall();
      ((json['threads'] as List)[0] as Map)['s'] = '怎么写 &amp;lt;b&amp;gt; 标签';
      expect(BgmIndexWall.fromJson(json)!.threads.first.subject, '怎么写 &lt;b&gt; 标签');
    });

    test("a name of Bangumi's is not the forum's: as it came", () {
      final json = bgmEditorWall();
      ((json['subjects'] as Map)['5001'] as Map)
        ..['cn'] = 'A &amp; B'
        ..['ja'] = 'C &lt; D';
      final s = BgmIndexWall.fromJson(json)!.subjects[5001]!;
      expect(s.cn, 'A &amp; B');
      expect(s.ja, 'C &lt; D');
    });
  });

  group('the editor', () {
    test('the forums of the configuration', () {
      final conf = BgmIndexEditorConf.fromJson({
        'hash': 'XXXXXXXX',
        'forums': [
          {'fid': 11, 'name': 'BD &amp; DVD'},
          {'fid': 12, 'name': '求助区'},
        ],
        'fid': 0,
        'tid': 0,
        'sid': 0,
        'tab': '',
        'admin': 0,
      })!;
      expect(conf.forums.map((f) => f.name), ['BD & DVD', '求助区']);
    });

    test("a row's subject and forum", () {
      final row = BgmIndexModRow.fromJson({
        'tid': 1002,
        'fid': 11,
        'forum': 'BD &amp; DVD',
        'subject': '[A&amp;B][示例] &quot;Fin&quot;',
        'author': 'Alice',
        'date': '2024-1-1',
        'status': 3,
        'score': 0,
        'names': <String>[],
        'links': <Object>[],
        'best': null,
        'ncand': 0,
      })!;
      expect(row.forum, 'BD & DVD');
      expect(row.subject, '[A&B][示例] "Fin"');
    });

    test("a thread's preview, the threads of the same name, the subjects of the log", () {
      expect(
        BgmIndexThreadPreview.fromJson({'tid': 1, 'subject': 'A &amp; B', 'author': 'Bob'}).subject,
        'A & B',
      );
      expect(BgmIndexSameThread.fromJson({'tid': 2, 'subject': 'C &lt;D&gt;'})!.subject, 'C <D>');
      final item = BgmIndexLogItem.fromJson(<String, dynamic>{
        'tid': 3,
        'subject': 'E &amp; F',
        'sid': 5001,
        'sname': 'G &amp; H',
        'from': '未匹配',
        'to': '人工：G &amp; H',
      })!;
      expect(item.subject, 'E & F');
      // The work's name and the plugin's sentences are not the forum's stored texts.
      expect(item.subjectName, 'G &amp; H');
      expect(item.to, '人工：G &amp; H');
    });
  });
}
