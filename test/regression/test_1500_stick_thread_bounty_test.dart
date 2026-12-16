/// A pinned reward thread tells its state in the thread list as the other reward threads do: the credits it offers
/// while open, "solved" once the best answer is chosen.
///
/// Both paths build a pinned row as a normal thread first and copy it into a [StickThread]: the app API
/// (`forumPageFromApi`, rows with `displayorder` > 0) and the web page (`parseForumPage`, `<tbody id="stickthread_…">`,
/// whose cells are those of the other rows: its reward tag is written here as on a normal row, as no recorded page has
/// a pinned reward thread). A field the copy leaves out is lost on the pinned threads alone, as the reward state was
/// at first.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/forum/utils/forum_page_api.dart';
import 'package:tsdm_client/features/forum/utils/forum_page_parser.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:universal_html/parsing.dart';

/// A pinned row of the app API. Besides the reward it sets the type, read permission, style, today and preview keys,
/// so that the field-by-field check below sees those fields with a value other than their default.
Map<String, dynamic> _row({required int price, int special = 3}) => {
  'tid': 1000,
  'subject': 'Question',
  'author': 'Alice',
  'authorid': 1000,
  'dateline': 1796880000,
  'lastpost': 1796880000,
  'lastposter': 'Bob',
  'lastposterid': 1001,
  'replies': 2,
  'views': 10,
  'displayorder': 1,
  'special': special,
  'price': price,
  'typeid': 5,
  'typename': 'Help',
  'readperm': 10,
  'style': {'color': '#EE1B2E', 'bold': 1},
  'istoday': 1,
  'preview': {'excerpt': 'Text'},
};

/// The only pinned thread of a structured forum page answer with [row].
StickThread _api(Map<String, dynamic> row) => forumPageFromApi({
  'ok': 1,
  'threads': [row],
}, '2').stickThreadList.single;

const _openTag =
    '- <a href="forum.php?mod=forumdisplay&fid=2&filter=specialtype&specialtype=reward&rewardtype=1" '
    'title="只看进行中的"><span class="xi1">[悬赏 <span class="xw1">20</span> 天使币]</span></a>';

const _solvedTag =
    '- <a href="forum.php?mod=forumdisplay&fid=2&filter=specialtype&specialtype=reward&rewardtype=2" '
    'title="只看已解决的">[已解决]</a>';

/// A forum page whose only row is a pinned thread with [tag] after the title.
String _page(String tag) =>
    '''
<table><tbody id="stickthread_1000"><tr>
<td class="icn"><a href="forum.php?mod=viewthread&tid=1000" title="本版置顶主题 - 新窗口打开"><i class="tpin tpin1"></i></a></td>
<th class="common">
<a href="forum.php?mod=viewthread&tid=1000" class="s xst">Question</a>
$tag
</th>
<td class="by"><cite><a href="home.php?mod=space&uid=1000" c="1">Alice</a></cite><em><span><span title="2026-12-10">2026-12-10</span></span></em></td>
<td class="num"><a href="forum.php?mod=viewthread&tid=1000" class="xi2">2</a><em>10</em></td>
<td class="by"><cite><a href="home.php?mod=space&username=Bob" c="1">Bob</a></cite><em><a href="forum.php?mod=redirect&tid=1000&goto=lastpost#lastpost"><span title="2026-12-10 12:00">1 小时前</span></a></em></td>
</tr></tbody></table>''';

/// The only pinned thread of the forum page [_page] with [tag].
StickThread _web(String tag) => parseForumPage(parseHtmlDocument(_page(tag)), '2').stickThreadList.single;

void main() {
  // The page has no pagination, which the parser logs.
  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  group('app API', () {
    test('an open pinned reward thread offers its credits', () {
      final t = _api(_row(price: 20));
      expect(t.bounty, 20);
      expect(t.bountySolved, isFalse);
      expect(t.price, isNull);
    });

    test('a solved pinned reward thread is solved, without credits', () {
      final t = _api(_row(price: -20));
      expect(t.bounty, isNull);
      expect(t.bountySolved, isTrue);
    });
  });

  group('web page', () {
    test('an open pinned reward thread offers its credits', () {
      final t = _web(_openTag);
      expect(t.bounty, 20);
      expect(t.bountySolved, isFalse);
      expect(t.price, isNull);
    });

    test('a solved pinned reward thread is solved, without credits', () {
      final t = _web(_solvedTag);
      expect(t.bounty, isNull);
      expect(t.bountySolved, isTrue);
    });
  });

  // Every field the mapper knows, not only the reward state. A field the threads gain later is checked here as well,
  // once these rows give it a value other than its default (a required one the copy leaves out does not compile).
  // Read one by one, as `toMap` cannot encode the thread states and `==` tells the two classes apart.
  test('a pinned thread keeps every field of the same row read as a normal thread', () {
    final fields = NormalThreadMapper.ensureInitialized().fields.values;
    void expectSame(StickThread pinned, NormalThread normal, String source) {
      for (final f in fields) {
        expect(f.get(pinned), f.get(normal), reason: '$source: ${f.name}');
      }
    }

    // An open and a solved reward, and a thread for sale for the price.
    for (final (special, price) in [(3, 20), (3, -20), (0, 15)]) {
      final row = _row(price: price, special: special);
      expectSame(
        StickThread.fromApi(row, fid: 2, typePrefix: 1),
        NormalThread.fromApi(row, fid: 2, typePrefix: 1),
        'app API, special $special, price $price',
      );
    }
    for (final tag in [_openTag, _solvedTag]) {
      final tbody = parseHtmlDocument(_page(tag)).querySelector('tbody')!;
      expectSame(StickThread.fromTBody(tbody)!, NormalThread.fromTBody(tbody)!, 'web page, $tag');
    }
  });
}
