/// Thread lists tell a reward thread's state: the credits it offers while open, "solved" once the best answer is
/// chosen, without opening it.
///
/// * The forum's app API gives the row's `price` as stored: a reward thread (`special` 3) keeps its credits there,
///   negated once the best answer is chosen (Discuz `bestanswer`, the page's `$thread['price'] < 0`).
/// * The web page (Discuz X5 `forumdisplay_list`) links the tag to the reward filter: `rewardtype=1`
///   "[悬赏 <span class="xw1">N</span> 天使币]" while open, `rewardtype=2` "[已解决]" once solved.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:universal_html/parsing.dart';

Map<String, dynamic> _row({required int special, required int price}) => {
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
  'special': special,
  'price': price,
};

NormalThread _api({required int special, required int price}) =>
    NormalThread.fromApi(_row(special: special, price: price), fid: 2, typePrefix: 0);

/// A thread row of the forum page with [tag] after the title.
NormalThread _web(String tag) {
  final html =
      '''
<table><tbody id="normalthread_1000"><tr>
<td class="icn"><a href="forum.php?mod=viewthread&tid=1000" title="悬赏 - 新窗口打开"><i class="fico-reward fic6 fc-s"></i></a></td>
<th class="common">
<a href="forum.php?mod=viewthread&tid=1000" class="s xst">Question</a>
$tag
</th>
<td class="by"><cite><a href="home.php?mod=space&uid=1000" c="1">Alice</a></cite><em><span><span title="2026-12-10">2026-12-10</span></span></em></td>
<td class="num"><a href="forum.php?mod=viewthread&tid=1000" class="xi2">2</a><em>10</em></td>
<td class="by"><cite><a href="home.php?mod=space&username=Bob" c="1">Bob</a></cite><em><a href="forum.php?mod=redirect&tid=1000&goto=lastpost#lastpost"><span title="2026-12-10 12:00">1 小时前</span></a></em></td>
</tr></tbody></table>''';
  return NormalThread.fromTBody(parseHtmlDocument(html).querySelector('tbody')!)!;
}

void main() {
  group('app API', () {
    test('an open reward thread offers its credits', () {
      final t = _api(special: 3, price: 20);
      expect(t.bounty, 20);
      expect(t.bountySolved, isFalse);
      expect(t.price, isNull);
      expect(t.stateSet, contains(ThreadStateModel.rewarded));
    });

    test('a solved reward thread is solved, without credits', () {
      final t = _api(special: 3, price: -20);
      expect(t.bounty, isNull);
      expect(t.bountySolved, isTrue);
      expect(t.price, isNull);
    });

    test('a thread for sale keeps its price and is no reward', () {
      final t = _api(special: 0, price: 15);
      expect(t.price, 15);
      expect(t.bounty, isNull);
      expect(t.bountySolved, isFalse);
    });
  });

  group('web page', () {
    test('an open reward thread offers its credits', () {
      final t = _web(
        '- <a href="forum.php?mod=forumdisplay&fid=2&filter=specialtype&specialtype=reward&rewardtype=1" '
        'title="只看进行中的"><span class="xi1">[悬赏 <span class="xw1">20</span> 天使币]</span></a>',
      );
      expect(t.bounty, 20);
      expect(t.bountySolved, isFalse);
      expect(t.price, isNull);
    });

    test('a solved reward thread is solved, without credits', () {
      final t = _web(
        '- <a href="forum.php?mod=forumdisplay&fid=2&filter=specialtype&specialtype=reward&rewardtype=2" '
        'title="只看已解决的">[已解决]</a>',
      );
      expect(t.bounty, isNull);
      expect(t.bountySolved, isTrue);
    });

    test('a thread for sale keeps its price and is no reward', () {
      final t = _web('- [售价 <span class="xw1">15</span> 天使币]');
      expect(t.price, 15);
      expect(t.bounty, isNull);
      expect(t.bountySolved, isFalse);
    });
  });
}
