/// A list that goes on with its next page lists no row twice (usability audit, find-1).
///
/// The forum cuts a list into pages when a page is asked. A thread posted or replied to while the member reads page 1
/// moves every thread below it down one place, so page 2 starts with the thread that was last on page 1. The lists
/// added the page as it came and showed that thread twice. A page going on with a list now adds the rows the list
/// does not hold yet:
///
/// * the forum page ([ForumBloc]), from the answer of the forum's app API and from the web page (both end in one
///   merge): a thread is told by its id, also when its link names the page it was listed on (`extra=page%3D2`);
/// * the guide lists, the tag pages and the search of 查看新帖 ([LatestThreadBloc]): a row is told by its url, never
///   by its thread alone ("my replies" has one row per reply, several of one thread);
/// * "my threads" ([MyThreadBloc]) and the lists of another member ([MemberThreadCubit]): a thread by its id, a reply
///   by its link.
///
/// A page that brings nothing new leaves the list as it is, and the list goes on with the page after it. A list that
/// starts over (a refresh, a jump) shows its page in full.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/forum/bloc/forum_bloc.dart';
import 'package:tsdm_client/features/forum/models/models.dart';
import 'package:tsdm_client/features/forum/repository/forum_repository.dart';
import 'package:tsdm_client/features/forum/utils/forum_page_api.dart';
import 'package:tsdm_client/features/forum/utils/forum_page_parser.dart';
import 'package:tsdm_client/features/latest_thread/bloc/latest_thread_bloc.dart';
import 'package:tsdm_client/features/latest_thread/repository/latest_thread_repository.dart';
import 'package:tsdm_client/features/latest_thread/utils/guide_page_api.dart';
import 'package:tsdm_client/features/member_thread/cubit/member_thread_cubit.dart';
import 'package:tsdm_client/features/member_thread/utils/member_thread_url.dart';
import 'package:tsdm_client/features/my_thread/bloc/my_thread_bloc.dart';
import 'package:tsdm_client/features/my_thread/models/models.dart';
import 'package:tsdm_client/features/my_thread/repository/my_thread_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:universal_html/parsing.dart';

String _data(String name) => File('test/data/$name').readAsStringSync();

/// The answer [name] of the forum's app API (`test/data/tsdmapp`), a fresh copy.
Map<String, dynamic> _api(String name) => jsonDecode(_data('tsdmapp/$name.json')) as Map<String, dynamic>;

List<Map<String, dynamic>> _rows(Map<String, dynamic> json) => (json['threads'] as List).cast<Map<String, dynamic>>();

/// The reply rows [rows] as other replies in the same threads.
List<Map<String, dynamic>> _otherReplies(Iterable<Map<String, dynamic>> rows) => [
  for (final row in rows) {...row, 'pid': (row['pid'] as int) + 100000},
];

/// The web page [html] with every thread in it another thread (its id moved up by [by]), but the threads [keep].
String _otherThreads(String html, int by, {Set<String> keep = const {}}) => html.replaceAllMapped(
  RegExp(r'(tid=|normalthread_)(\d+)'),
  (m) => keep.contains(m[2]) ? m[0]! : '${m[1]}${int.parse(m[2]!) + by}',
);

/// The page asked by [url]: its `page`, 1 without one.
int _pageOf(String url) => int.tryParse(Uri.parse(url).queryParameters['page'] ?? '') ?? 1;

/// A forum answering page N with what [pages] holds for it, recording the pages asked.
final class _Forums extends ForumRepository {
  _Forums(this.pages);

  final Map<int, ForumPageData> pages;
  final asked = <int>[];

  @override
  AsyncEither<ForumPageData> fetchForum({required String fid, required FilterState filterState, int pageNumber = 1}) {
    asked.add(pageNumber);
    return AsyncEither.right(pages[pageNumber]!);
  }
}

/// A guide list answering its requests with [answers] in order, recording the urls asked.
final class _Guide extends LatestThreadRepository {
  _Guide(this.answers);

  final List<TsdmAppPageAnswer> answers;
  final urls = <String>[];

  @override
  AsyncEither<TsdmAppPageAnswer> fetchPage(String url) {
    urls.add(url);
    return AsyncEither.right(answers[urls.length - 1]);
  }
}

/// The "my threads" lists of an account or of another member, each url answered by [answer].
final class _MyThreads extends MyThreadRepository {
  _MyThreads(this.answer);

  final TsdmAppPageAnswer Function(String url) answer;
  final urls = <String>[];

  @override
  AsyncEither<TsdmAppPageAnswer> fetchPage(String url) {
    urls.add(url);
    return AsyncEither.right(answer(url));
  }
}

NormalThread _thread(int tid) => NormalThread(
  title: 'thread $tid',
  url: '$baseUrl/forum.php?mod=viewthread&tid=$tid',
  threadID: '$tid',
  author: const User(name: 'Alice', url: ''),
  publishDate: null,
  latestReplyAuthor: const User(name: 'Bob', url: ''),
  latestReplyTime: null,
  iconUrl: '',
  threadType: null,
  replyCount: 3,
  viewCount: 40,
  price: null,
  css: null,
  stateSet: const {},
  privilege: null,
  isRecentThread: false,
);

/// Page [page] of [pages] of a forum, holding the threads [tids].
ForumPageData _forumPage(int page, Iterable<int> tids, {int pages = 3}) => ForumPageData(
  title: 'forum',
  rulesElement: null,
  normalThreadList: tids.map(_thread).toList(),
  stickThreadList: const [],
  subredditList: const [],
  needLogin: false,
  havePermission: true,
  permissionDeniedMessage: null,
  canLoadMore: page < pages,
  currentPage: page,
  totalPages: pages,
  filterTypeList: const [],
  filterSpecialTypeList: const [],
  filterOrderList: const [],
  filterDatelineList: const [],
);

Iterable<int> _range(int from, int to) => Iterable.generate(to - from + 1, (i) => from + i);

List<String> _ids(Iterable<NormalThread> threads) => [for (final e in threads) e.threadID];

/// The state of [bloc] once [event] is done with: the page loaded, nothing on its way.
Future<ForumState> _settled(ForumBloc bloc, ForumEvent event) {
  final done = bloc.stream.firstWhere((s) => s.status == ForumStatus.success && !s.loadingMore && !s.refreshing);
  bloc.add(event);
  return done;
}

/// The state of [bloc] once the next page asked now is in: the list at page [page], nothing on its way.
Future<LatestThreadState> _more(LatestThreadBloc bloc, int page) {
  final done = bloc.stream.firstWhere((s) => s.pageNumber == page && !s.loadingMore);
  bloc.add(LatestThreadLoadMoreRequested());
  return done;
}

/// A thread row of a "my threads" list on the web page (`space_thread`); on the reply list (`bw0_all`) it is
/// followed by one row for each of the [replies] in it.
String _webRow(int tid, {List<int> replies = const []}) =>
    '''
<tr${replies.isEmpty ? '' : ' class="bw0_all"'}>
<td class="icn"><a href="forum.php?mod=viewthread&amp;tid=$tid" target="_blank"></a></td>
<th><a href="forum.php?mod=viewthread&amp;tid=$tid" target="_blank">Synthetic thread $tid</a></th>
<td><a href="forum.php?mod=forumdisplay&amp;fid=4" target="_blank" class="xg1">Test forum</a></td>
<td class="num"><a href="forum.php?mod=viewthread&amp;tid=$tid" class="xi2">3</a><em>45</em></td>
<td class="by"><cite><a href="home.php?mod=space&amp;username=Bob">Bob</a></cite>
<em><a href="forum.php?mod=redirect&amp;tid=$tid&amp;goto=lastpost#lastpost"><span title="2026-10-1 12:00">13 天前</span></a></em></td>
</tr>${[for (final pid in replies) '''
<tr><td colspan="5" class="xg1"><a href="forum.php?mod=redirect&amp;goto=findpost&amp;ptid=$tid&amp;pid=$pid" target="_blank">Synthetic reply $pid</a></td></tr>'''].join()}''';

/// The web page of a "my threads" list of [type] holding [rows], with a link to its page [next] when it has one.
TsdmAppPageAnswer _webList(String type, String rows, {int? next}) => TsdmAppWebPage(
  parseHtmlDocument('''
<html><body><div id="ct" class="ct2_a wp cl"><div class="mn pbw">
<div class="tl"><form method="post" autocomplete="off" name="delform" id="delform" action="home.php?mod=space&amp;do=thread&amp;view=me"><table cellspacing="0" cellpadding="0">
<tr class="th"><td class="icn">&nbsp;</td><th>主题</th><td class="frm">版块</td><td class="num">回复</td><td class="by"><cite>最后发表</cite></td></tr>
$rows
</table></form></div>
${next == null ? '' : '<div class="pgs cl mtm"><div class="pg"><a href="home.php?mod=space&amp;do=thread&amp;view=me&amp;type=$type&amp;page=$next" class="nxt">下一页</a></div></div>'}
</div></div></body></html>'''),
);

/// The two "my threads" lists as the forum's app API answers them (schema 9), two pages each. Page 2 of the threads
/// starts with the thread that was last on page 1; page 2 of the replies starts with the reply that was last on
/// page 1 and goes on with other replies in the threads page 1 lists.
TsdmAppPageAnswer _apiLists(String url) {
  final reply = Uri.parse(url).queryParameters['type'] == 'reply';
  final first = _api(reply ? 'mythread_v9_reply' : 'mythread_v9_thread');
  if (_pageOf(url) == 1) {
    return TsdmAppStructuredPage(first);
  }
  return TsdmAppStructuredPage(
    reply
        ? {
            ...first,
            'page': 2,
            'has_next': 0,
            'threads': [_rows(first).last, ..._otherReplies(_rows(first).take(15))],
          }
        : {
            ..._api('mythread_v9_thread_p2'),
            'threads': [_rows(first).last, ..._rows(_api('mythread_v9_thread_p2'))],
          },
  );
}

/// The same two lists on the web page (an older plugin, a forum without it): the threads 101 and 102, then 102 again
/// and 103; the replies 2011 and 2012 of thread 201 and 2021 of thread 202, then 2021 again, 2022 and one more of
/// thread 201.
TsdmAppPageAnswer _webLists(String url) {
  final type = Uri.parse(url).queryParameters['type']!;
  final first = _pageOf(url) == 1;
  if (type == 'reply') {
    return first
        ? _webList(type, _webRow(201, replies: [2011, 2012]) + _webRow(202, replies: [2021]), next: 2)
        : _webList(type, _webRow(202, replies: [2021, 2022]) + _webRow(201, replies: [2013]));
  }
  return first ? _webList(type, _webRow(101) + _webRow(102), next: 2) : _webList(type, _webRow(102) + _webRow(103));
}

/// The replies [rows] lists, by the id of the post each row links.
List<String?> _pids(Iterable<MyThread> rows) => [for (final e in rows) Uri.parse(e.url).queryParameters['pid']];

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });

  group('forum page', () {
    test('a thread that moved onto the next page while page 1 was read is listed once', () async {
      // Someone posted meanwhile: every thread moved down one place, page 2 starts with the last thread of page 1.
      final forum = _Forums({1: _forumPage(1, _range(1, 20)), 2: _forumPage(2, _range(20, 39))});
      final bloc = ForumBloc(fid: '7', forumRepository: forum);
      addTearDown(bloc.close);
      var state = await _settled(bloc, const ForumLoadMoreRequested(1));
      expect(_ids(state.normalThreadList), [for (final tid in _range(1, 20)) '$tid']);

      state = await _settled(bloc, const ForumLoadMoreRequested(2));
      expect(_ids(state.normalThreadList), [for (final tid in _range(1, 39)) '$tid'], reason: 'before: 20 twice');
      expect(state.normalThreadList, hasLength(39));
      expect(_ids(state.normalThreadList).toSet(), hasLength(39));
      expect((state.currentPage, state.canLoadMore, state.loadingMore), (2, true, false));
      expect(forum.asked, [1, 2]);
    });

    test('a next page of threads all listed already: the list stays, and goes on with the page after', () async {
      final forum = _Forums({
        1: _forumPage(1, _range(1, 20)),
        2: _forumPage(2, _range(1, 20)),
        3: _forumPage(3, _range(15, 30)),
      });
      final bloc = ForumBloc(fid: '7', forumRepository: forum);
      addTearDown(bloc.close);
      await _settled(bloc, const ForumLoadMoreRequested(1));

      var state = await _settled(bloc, const ForumLoadMoreRequested(2));
      expect(_ids(state.normalThreadList), [for (final tid in _range(1, 20)) '$tid']);
      expect((state.status, state.loadingMore, state.loadMoreFailed), (ForumStatus.success, false, false));
      // The page counts: the end of the list asks the page after it, not this one again.
      expect((state.currentPage, state.totalPages, state.canLoadMore), (2, 3, true));

      state = await _settled(bloc, const ForumLoadMoreRequested(3));
      expect(_ids(state.normalThreadList), [for (final tid in _range(1, 30)) '$tid']);
      expect((state.currentPage, state.canLoadMore), (3, false));
      expect(forum.asked, [1, 2, 3]);
    });

    test('a list that starts over shows its page in full: a refresh, a jump to a page', () async {
      final forum = _Forums({1: _forumPage(1, _range(1, 20)), 2: _forumPage(2, _range(20, 39))});
      final bloc = ForumBloc(fid: '7', forumRepository: forum);
      addTearDown(bloc.close);
      await _settled(bloc, const ForumLoadMoreRequested(1));
      await _settled(bloc, const ForumLoadMoreRequested(2));

      // The threads of the first page are all on screen when it is asked again: they replace the list.
      var state = await _settled(bloc, ForumRefreshRequested());
      expect(_ids(state.normalThreadList), [for (final tid in _range(1, 20)) '$tid']);

      // Page 2 alone holds thread 20, which the list before the jump held too.
      state = await _settled(bloc, const ForumJumpPageRequested(2));
      expect(_ids(state.normalThreadList), [for (final tid in _range(20, 39)) '$tid']);
    });

    test("the answer of the forum's app API: the rows of page 2, one of them from page 1", () async {
      final first = _api('forum_v2_fid2');
      final second = _api('forum_v2_fid2_p2');
      final forum = _Forums({
        1: forumPageFromApi(first, '2'),
        2: forumPageFromApi({
          ...second,
          'threads': [_rows(first).last, ..._rows(second)],
        }, '2'),
      });
      final bloc = ForumBloc(fid: '2', forumRepository: forum);
      addTearDown(bloc.close);
      var state = await _settled(bloc, const ForumLoadMoreRequested(1));
      // The three pinned threads of the page are not rows of the list.
      expect(state.normalThreadList, hasLength(19));
      final moved = state.normalThreadList.last.threadID;
      expect(moved, '${_rows(first).last['tid']}');

      state = await _settled(bloc, const ForumLoadMoreRequested(2));
      expect(state.normalThreadList, hasLength(19 + 20));
      expect(_ids(state.normalThreadList).where((e) => e == moved), hasLength(1));
      expect(_ids(state.normalThreadList).toSet(), hasLength(39));
      expect(state.currentPage, 2);
    });

    test('the web page: the thread listed again links its page 2, it is the same thread', () async {
      // Page 1 of the sample lists the threads 1000003 and 1000002. Page 2 is made from it: thread 1000002 again and
      // another thread in place of 1000003, every link naming the page it is on as the forum writes them.
      final html = _data('forum_picture_mode_defstyle_x5.html');
      const pageOne = '<strong>1</strong><a href="forum.php?mod=forumdisplay&fid=73&amp;page=2">2</a>';
      expect(html, contains(pageOne));
      expect(html, contains('tid=1000002&amp;extra=page%3D1'));
      final second = html
          .replaceAll('1000003', '1000008')
          .replaceAll('extra=page%3D1', 'extra=page%3D2')
          .replaceFirst(pageOne, '<a href="forum.php?mod=forumdisplay&fid=73&amp;page=1">1</a><strong>2</strong>');
      final forum = _Forums({
        1: parseForumPage(parseHtmlDocument(html), '73'),
        2: parseForumPage(parseHtmlDocument(second), '73'),
      });
      expect((forum.pages[1]!.currentPage, forum.pages[2]!.currentPage), (1, 2));
      final bloc = ForumBloc(fid: '73', forumRepository: forum);
      addTearDown(bloc.close);
      var state = await _settled(bloc, const ForumLoadMoreRequested(1));
      expect(_ids(state.normalThreadList), ['1000003', '1000002']);

      state = await _settled(bloc, const ForumLoadMoreRequested(2));
      expect(_ids(state.normalThreadList), ['1000003', '1000002', '1000008']);
      expect(state.normalThreadList[1].url, contains('page%3D1'), reason: 'the row listed first stays');
      expect(state.currentPage, 2);
    });
  });

  group('guide lists', () {
    test("the answer of the forum's app API: no thread twice; a page of nothing new; the page after it", () async {
      final first = _api('guide_v7_new');
      final second = _api('guide_v7_new_p2');
      final url = guideUrl('new');
      final guide = _Guide([
        TsdmAppStructuredPage(first),
        // Page 2 starts with the thread that was last on page 1.
        TsdmAppStructuredPage({
          ...second,
          'threads': [_rows(first).last, ..._rows(second)],
        }),
        // Page 3 holds what page 2 held: nothing new.
        TsdmAppStructuredPage({...second, 'page': 3}),
        // Page 4, the last one: five threads of another list.
        TsdmAppStructuredPage({..._api('guide_v7_hot'), 'page': 4}),
      ]);
      // The rows of an answer as the list shows them, by what each one opens.
      List<String?> urls(Map<String, dynamic> json) => [for (final e in latestThreadsFromApi(json, url).$1) e.url];
      final bloc = LatestThreadBloc(latestThreadRepository: guide)..add(LatestThreadRefreshRequested(url));
      addTearDown(bloc.close);
      var state = await bloc.stream.firstWhere((s) => s.status == LatestThreadStatus.success);
      expect(state.threadList, hasLength(50));
      final moved = state.threadList.last.threadID;

      state = await _more(bloc, 2);
      expect(state.threadList, hasLength(100), reason: 'before: 101, the last thread of page 1 twice');
      expect(state.threadList.where((e) => e.threadID == moved), hasLength(1));
      // Every row of page 2 as the forum listed it: a moved thread is the row of its target, and the page lists such
      // rows beside their target. Only a row the list holds from an earlier page is left out.
      expect(urls(second).toSet().length, lessThan(50));
      expect(state.threadList.map((e) => e.url), [...urls(first), ...urls(second)]);
      expect(state.nextPageUrl, '$url&page=3');

      state = await _more(bloc, 3);
      expect(state.threadList, hasLength(100));
      expect((state.status, state.loadingMore, state.loadMoreFailed), (LatestThreadStatus.success, false, false));
      expect(state.nextPageUrl, '$url&page=4', reason: 'the list goes on with the page after');

      state = await _more(bloc, 4);
      expect(state.threadList, hasLength(105));
      expect(state.nextPageUrl, isNull);
      expect(guide.urls, [url, '$url&page=2', '$url&page=3', '$url&page=4']);
    });

    test('the web page: no thread twice; a page of nothing new; the page after it', () async {
      final html = _data('guide_hot_x5.html');
      final last = RegExp(r'normalthread_(\d+)').allMatches(html).last.group(1)!;
      // Page 2 holds other threads, but the one that was last on page 1.
      final second = _otherThreads(html, 5000000, keep: {last});
      final guide = _Guide([
        for (final page in [html, second, second, _otherThreads(html, 6000000)])
          TsdmAppWebPage(parseHtmlDocument(page)),
      ]);
      final url = guideUrl('hot');
      final bloc = LatestThreadBloc(latestThreadRepository: guide)..add(LatestThreadRefreshRequested(url));
      addTearDown(bloc.close);
      var state = await bloc.stream.firstWhere((s) => s.status == LatestThreadStatus.success);
      expect(state.threadList, hasLength(47));
      expect(state.threadList.last.threadID, last);

      state = await _more(bloc, 2);
      expect(state.threadList, hasLength(47 + 46), reason: 'before: 94, the last thread of page 1 twice');
      expect(state.threadList.where((e) => e.threadID == last), hasLength(1));
      expect(state.threadList.map((e) => e.threadID).toSet(), hasLength(93));

      state = await _more(bloc, 3);
      expect(state.threadList, hasLength(93));
      expect((state.status, state.loadingMore, state.loadMoreFailed), (LatestThreadStatus.success, false, false));
      expect(state.nextPageUrl, isNotNull, reason: 'the list goes on with the page after');

      state = await _more(bloc, 4);
      expect(state.threadList, hasLength(93 + 47));
      expect(guide.urls, hasLength(4));
    });

    test('"my replies" has one row per reply: another reply in a thread listed already is a new row', () async {
      final first = _api('guide_v7_my_reply');
      final rows = _rows(first);
      expect(rows, hasLength(50));
      expect(rows.map((e) => e['tid']).toSet(), hasLength(48), reason: 'two threads hold two of the replies each');
      final guide = _Guide([
        TsdmAppStructuredPage(first),
        // The reply that was last on page 1, then 49 other replies in the threads page 1 lists.
        TsdmAppStructuredPage({
          ...first,
          'page': 2,
          'has_next': 0,
          'threads': [rows.last, ..._otherReplies(rows.take(49))],
        }),
      ]);
      final bloc = LatestThreadBloc(latestThreadRepository: guide)
        ..add(LatestThreadRefreshRequested('${guideUrl('my')}&type=reply'));
      addTearDown(bloc.close);
      var state = await bloc.stream.firstWhere((s) => s.status == LatestThreadStatus.success);
      expect(state.threadList, hasLength(50));

      state = await _more(bloc, 2);
      expect(state.threadList, hasLength(50 + 49), reason: 'the reply listed already once, every other reply kept');
      expect(state.threadList.map((e) => e.url).toSet(), hasLength(99));
      expect(state.threadList.map((e) => e.threadID).toSet(), hasLength(48));
    });
  });

  group('my threads and the lists of another member', () {
    for (final (source, lists, web) in [("the forum's app API", _apiLists, false), ('the web page', _webLists, true)]) {
      /// What both lists hold after their second page.
      void expectBoth(List<MyThread> threads, List<MyThread> replies) {
        if (web) {
          expect([for (final e in threads) e.threadID], ['101', '102', '103']);
          expect(_pids(replies), ['2011', '2012', '2021', '2022', '2013']);
          return;
        }
        expect(threads, hasLength(20 + 20), reason: 'before: 41, the last thread of page 1 twice');
        expect(threads.map((e) => e.threadID).toSet(), hasLength(40));
        expect(replies, hasLength(16 + 15), reason: 'the reply listed already once, every other reply kept');
        expect(_pids(replies).toSet(), hasLength(31));
        expect(replies.map((e) => e.threadID).toSet(), hasLength(11));
      }

      test('my threads from $source: no thread and no reply twice', () async {
        final repository = _MyThreads(lists);
        final bloc = MyThreadBloc(myThreadRepository: repository)..add(MyThreadLoadInitialDataRequested());
        addTearDown(bloc.close);
        var state = await bloc.stream.firstWhere((s) => s.status == MyThreadStatus.success);
        expect((state.threadList.length, state.replyList.length), web ? (2, 3) : (20, 16));

        bloc.add(const MyThreadLoadMoreThreadRequested());
        state = await bloc.stream.firstWhere((s) => s.threadPageNumber == 2 && !s.loadingMoreThread);
        bloc.add(const MyThreadLoadMoreReplyRequested());
        state = await bloc.stream.firstWhere((s) => s.replyPageNumber == 2 && !s.loadingMoreReply);
        expectBoth(state.threadList, state.replyList);
        expect((state.threadLoadMoreFailed, state.replyLoadMoreFailed), (false, false));
        expect(state.nextThreadPageUrl, web ? isNull : '$myThreadThreadUrl&page=3');
        expect(state.nextReplyPageUrl, isNull);
        expect(repository.urls.map(_pageOf), [1, 1, 2, 2]);
      });

      test("another member's lists from $source: no thread and no reply twice", () async {
        final repository = _MyThreads(lists);
        final cubit = MemberThreadCubit(repository: repository, uid: '1031', session: () => (uid: 1035, generation: 1));
        addTearDown(cubit.close);
        for (final tab in MemberThreadTab.values) {
          await cubit.load(tab);
          expect(cubit.state.of(tab).status, MemberThreadStatus.success);
          await cubit.loadMore(tab);
          expect((cubit.state.of(tab).pageNumber, cubit.state.of(tab).loadMoreFailed), (2, false));
        }
        expectBoth(cubit.state.thread.items, cubit.state.reply.items);
        expect(cubit.state.thread.nextPageUrl, web ? isNull : endsWith('&page=3'));
        expect(cubit.state.reply.nextPageUrl, isNull);
        expect(repository.urls.map(_pageOf), [1, 2, 1, 2]);
      });
    }
  });
}
