/// A forum page that shows what the forum answered instead of its threads, asked again, shows that it is loading and
/// then what came of it (follow-up review of the third batch, CF-1).
///
/// The forum can answer a list it listed before with a notice instead (no permission any more, a banned account, the
/// app API's `ok` 0) or with its login prompt (logged out meanwhile). The page shows that answer alone, but the pinned
/// threads and the subforums of the page before stay in the state ([ForumBloc] keeps them across a page without
/// any), so the state still "has content". Asked again from that answer (the notice's retry; F5 or Ctrl+R on the
/// notice or on the login prompt), the forum page took it for a list on screen: it kept the old answer while it asked,
/// gave no sign of loading, and a request that failed left that answer up with a snack bar instead of what failed and
/// its retry. An answer instead of a list now gives way to the loading page like a page with nothing on it; a list on
/// screen stays while asked again, as before.
///
/// The same answer to the next page, asked at the end of the list, left the threads listed before it in the state
/// under the notice or the login prompt, where the keys that move through the thread tab and open a thread still
/// reached them: they go now, as after a refresh (follow-up review).
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/forum/bloc/forum_bloc.dart';
import 'package:tsdm_client/features/forum/models/models.dart';
import 'package:tsdm_client/features/forum/repository/forum_repository.dart';
import 'package:tsdm_client/features/forum/view/forum_page.dart';
import 'package:tsdm_client/features/forum/utils/forum_page_parser.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:universal_html/html.dart' as uh;
import 'package:universal_html/parsing.dart';

/// A forum answering its requests with [answers] in order, recording the pages asked.
final class _Forum extends ForumRepository {
  _Forum(this.answers);

  final List<AsyncEither<ForumPageData> Function()> answers;
  final asked = <int>[];

  @override
  AsyncEither<ForumPageData> fetchForum({required String fid, required FilterState filterState, int pageNumber = 1}) {
    asked.add(pageNumber);
    return answers[asked.length - 1]();
  }
}

AsyncEither<ForumPageData> Function() _answer(ForumPageData page) =>
    () => AsyncEither.right(page);

AsyncEither<ForumPageData> Function() _failing(int status) =>
    () => AsyncEither.left(HttpRequestFailedException(status));

/// The first page of the forum: a pinned thread above two threads.
ForumPageData _list() => _page(
  normalThreadList: [_thread(11), _thread(12)],
  stickThreadList: [_pinned(1)],
);

/// The forum's notice instead of its threads, as its app API answers `ok` 0 to a member.
ForumPageData _notice() => _page(
  havePermission: false,
  permissionDeniedMessage: parseHtmlDocument('<p>Notice-6a7b</p>').querySelector('p'),
);

/// The forum's login prompt instead of its threads.
ForumPageData _loginPrompt() => _page(needLogin: true);

ForumPageData _page({
  List<NormalThread> normalThreadList = const [],
  List<StickThread> stickThreadList = const [],
  bool needLogin = false,
  bool havePermission = true,
  uh.Element? permissionDeniedMessage,
}) => ForumPageData(
  title: 'forum',
  rulesElement: null,
  normalThreadList: normalThreadList,
  stickThreadList: stickThreadList,
  subredditList: const [],
  needLogin: needLogin,
  havePermission: havePermission,
  permissionDeniedMessage: permissionDeniedMessage,
  canLoadMore: false,
  currentPage: normalThreadList.isEmpty ? null : 1,
  totalPages: normalThreadList.isEmpty ? null : 1,
  filterTypeList: const [],
  filterSpecialTypeList: const [],
  filterOrderList: const [],
  filterDatelineList: const [],
);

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

StickThread _pinned(int tid) => StickThread(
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
  privilege: null,
  css: null,
  stateSet: const {},
  isRecentThread: false,
);

/// Whether [state] is done with what was asked: a page or the failure of one, nothing on its way.
bool _settledState(ForumState state) =>
    (state.status == ForumStatus.success || state.status == ForumStatus.failure) &&
    !state.loadingMore &&
    !state.refreshing;

/// The states [bloc] goes through on [event], up to the first one that is done with it.
Future<List<ForumState>> _through(ForumBloc bloc, ForumEvent event) async {
  final states = <ForumState>[];
  final done = Completer<void>();
  final subscription = bloc.stream.listen((state) {
    states.add(state);
    if (_settledState(state) && !done.isCompleted) {
      done.complete();
    }
  });
  bloc.add(event);
  await done.future;
  await subscription.cancel();
  return states;
}

void main() {
  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  group('the forum page asked again', () {
    late ForumBloc bloc;

    tearDown(() => bloc.close());

    Future<ForumState> answeredInsteadOfList(_Forum forum) async {
      bloc = ForumBloc(fid: '4', forumRepository: forum);
      final listed = await _through(bloc, const ForumLoadMoreRequested(1));
      expect(listed.last.normalThreadList, hasLength(2), reason: 'the list is on screen first');
      final answered = (await _through(bloc, ForumRefreshRequested())).last;
      expect(answered.normalThreadList, isEmpty, reason: 'the answer holds no threads');
      expect(
        answered.hasContent,
        isTrue,
        reason: 'the pinned thread of the list before stays in the state, though the page shows the answer alone',
      );
      return answered;
    }

    test('from a notice, a request that fails: loading first, then what failed with its retry', () async {
      final forum = _Forum([_answer(_list()), _answer(_notice()), _failing(503), _answer(_list())]);
      final notice = await answeredInsteadOfList(forum);
      expect(notice.havePermission, isFalse);

      final states = await _through(bloc, ForumRefreshRequested());
      expect(states.first.status, ForumStatus.loading, reason: 'the notice gives way to the loading page');
      expect(states.map((e) => e.refreshing), everyElement(isFalse), reason: 'no notice kept "refreshing" on screen');
      expect(states.last.status, ForumStatus.failure, reason: 'what failed is shown, not the notice before');
      expect(states.last.failure?.kind, LoadFailureKind.server);

      // The failure page's retry asks the first page again.
      final retried = await _through(bloc, const ForumRetryRequested());
      expect(retried.first.status, ForumStatus.loading);
      expect(retried.last.status, ForumStatus.success);
      expect(retried.last.havePermission, isTrue);
      expect([for (final e in retried.last.normalThreadList) e.threadID], ['11', '12']);
      expect(forum.asked, [1, 1, 1, 1]);
    });

    test('from a notice, the list again: loading first, then the list', () async {
      final forum = _Forum([_answer(_list()), _answer(_notice()), _answer(_list())]);
      await answeredInsteadOfList(forum);

      final states = await _through(bloc, ForumRefreshRequested());
      expect(states.first.status, ForumStatus.loading);
      expect(states.last.status, ForumStatus.success);
      expect(states.last.havePermission, isTrue);
      expect([for (final e in states.last.normalThreadList) e.threadID], ['11', '12']);
      expect([for (final e in states.last.listStickThreadList) e.threadID], ['1']);
    });

    test('from its login prompt (F5, Ctrl+R), a request that fails: loading, then what failed', () async {
      final forum = _Forum([_answer(_list()), _answer(_loginPrompt()), _failing(502)]);
      final prompt = await answeredInsteadOfList(forum);
      expect(prompt.needLogin, isTrue);
      expect(prompt.havePermission, isTrue, reason: 'a login prompt is no notice: only needLogin tells it');

      final states = await _through(bloc, ForumRefreshRequested());
      expect(states.first.status, ForumStatus.loading, reason: 'the login prompt gives way to the loading page');
      expect(states.map((e) => e.refreshing), everyElement(isFalse));
      expect(states.last.status, ForumStatus.failure);
      expect(states.last.failure?.kind, LoadFailureKind.server);
    });

    for (final (answer, name) in [(_notice, 'a notice'), (_loginPrompt, 'the login prompt')]) {
      test('the next page answered with $name: the threads before it are not kept under it', () async {
        final forum = _Forum([_answer(_list()), _answer(answer()), _answer(_list())]);
        bloc = ForumBloc(fid: '4', forumRepository: forum);
        await _through(bloc, const ForumLoadMoreRequested(1));

        final answered = (await _through(bloc, const ForumLoadMoreRequested(2))).last;
        expect(answered.status, ForumStatus.success);
        expect(!answered.havePermission || answered.needLogin, isTrue, reason: 'the page shows the answer alone');
        // The keys that move through the thread tab and open a thread (J, K, Enter), and the threads a moderator
        // picks, go by these lists: threads kept under the answer would be reached though not shown.
        expect(answered.normalThreadList, isEmpty);
        expect(answered.listStickThreadList, isEmpty);
        // Nor does the page switch to its sub forums tab, as for a forum without threads: the list that comes back
        // once asked again would open on that tab.
        expect(opensSubforumsTab(answered), isFalse);

        // Asked again (the notice's retry, F5), the first page: the list again.
        final states = await _through(bloc, ForumRefreshRequested());
        expect(states.first.status, ForumStatus.loading);
        expect([for (final e in states.last.normalThreadList) e.threadID], ['11', '12']);
        expect([for (final e in states.last.listStickThreadList) e.threadID], ['1']);
        expect(forum.asked, [1, 2, 1]);
      });
    }

    test('a forum without threads opens its sub forums tab; a notice instead of the list does not', () async {
      final forum = _Forum([_answer(_page()), _answer(_list()), _answer(_notice())]);
      bloc = ForumBloc(fid: '4', forumRepository: forum);
      final empty = (await _through(bloc, const ForumLoadMoreRequested(1))).last;
      expect(empty.normalThreadList, isEmpty);
      expect(opensSubforumsTab(empty), isTrue);
      await _through(bloc, ForumRefreshRequested());
      final notice = (await _through(bloc, ForumRefreshRequested())).last;
      expect(notice.havePermission, isFalse);
      expect(opensSubforumsTab(notice), isFalse);
    });

    test('a list on screen stays while asked again, and stays when that fails (unchanged)', () async {
      final forum = _Forum([_answer(_list()), _failing(503)]);
      bloc = ForumBloc(fid: '4', forumRepository: forum);
      await _through(bloc, const ForumLoadMoreRequested(1));

      final states = await _through(bloc, ForumRefreshRequested());
      expect(states.first.status, ForumStatus.success);
      expect(states.first.refreshing, isTrue, reason: 'the list stays on screen while the first page is asked');
      expect(states.last.status, ForumStatus.success);
      expect(states.last.failure?.kind, LoadFailureKind.server, reason: 'the page tells the failure over the list');
      expect([for (final e in states.last.normalThreadList) e.threadID], ['11', '12']);
    });
  });
}
