/// A new thread sent and the forum's answer did not tell whether it took it (none in time, the connection lost after
/// it was sent, a server error, an answer that tells neither a thread nor a refusal): the editor reads the account's own
/// threads ([PostEditRepository.findPostedThread]) before it asks the member to go and look. The thread found there is
/// taken as posted ([PostEditState.foundInOwnThreads]: the page offers to go to it, the local draft goes); a list read
/// without it says so ([PostEditState.ownThreadsChecked]: not listed yet, the forum may not be done with it); a list
/// that could not be read (the request failed, an error status, another account or a guest was served, an answer that
/// cannot be parsed, none in time) leaves the result unknown, as before. Not found, the local draft stays, marked as
/// maybe sent.
///
/// A row is the thread only when it is of the forum and titled as sent, no draft, and posted since it was sent: the
/// structured answer tells when a row was posted (`dateline`), the web page only when it was last posted to, so a web
/// row counts only without replies. An older thread of the same title brought back up the list by a reply, a thread of
/// another forum, one posted before and a draft of the same title are not it.
///
/// Looked for only when the forum's answer did not tell: none came (a timeout), a server error, or an answer that tells
/// neither a thread nor a refusal. Not for a status the forum refused the request with, a refusal, a draft saved, or a
/// thread published later (a draft until its time). Sent again, what the own threads told of the earlier sending goes.
///
/// The page (zh-TW): the dialog of a thread found, the note of one not listed, the local draft after either.
///
/// The forms are `post_v16_newthread.json` (the test forum's answer, uid 1031, fid 7); the own threads are the structured
/// answer `mythread_v9_thread.json` with the rows of each case, or a web page built like the forum's
/// (`home.php?mod=space&do=thread&view=me`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/post/bloc/post_edit_bloc.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/repository/post_edit_repository.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/post/view/post_edit_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';

const _dir = 'test/data/tsdmapp';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('$_dir/$name.json').readAsStringSync()) as Map<String, dynamic>;

/// The new thread form of forum 7, as a forum without a forms plugin serves it.
Map<String, dynamic> _form() => {..._json('post_v16_newthread'), 'hook_fields': <Object?>[]};

Response<dynamic> _response(Object? data) =>
    Response<dynamic>(requestOptions: RequestOptions(), data: data, statusCode: 200);

int _seconds(DateTime at) => at.millisecondsSinceEpoch ~/ 1000;

/// A thread row of the structured "my threads" answer: thread [tid] of forum [fid] titled [subject] as the forum keeps
/// it, last posted at [at], posted at [postedAt] (when not given, [at]).
Map<String, dynamic> _row({
  required int tid,
  required String subject,
  required DateTime at,
  DateTime? postedAt,
  int fid = 7,
  int replies = 0,
  int displayorder = 0,
}) => {
  ...(_json('mythread_v9_thread')['threads'] as List<dynamic>)[1] as Map<String, dynamic>,
  'tid': tid,
  'fid': fid,
  'subject': subject,
  'subject_html': subject,
  'author': 'Alice',
  'authorid': 1031,
  'dateline': _seconds(postedAt ?? at),
  'lastpost': _seconds(at),
  'lastposter': replies > 0 ? 'Bob' : 'Alice',
  'replies': replies,
  'displayorder': displayorder,
};

/// The structured "my threads" answer served to [uid] with [rows].
Map<String, dynamic> _ownThreads(List<Map<String, dynamic>> rows, {int uid = 1031}) => {
  ..._json('mythread_v9_thread'),
  'uid': uid,
  'owner': {'uid': uid, 'username': 'Alice'},
  'has_next': 0,
  'threads': rows,
};

/// The forum's clock of [at] as the web page prints it (UTC+8, to the minute).
String _clock(DateTime at) {
  final t = at.toUtc().add(const Duration(hours: 8));
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${t.month}-${t.day} ${two(t.hour)}:${two(t.minute)}';
}

/// The web page of the own threads served to [uid], one row a thread: (tid, fid, title as shown, replies, posted at,
/// a draft).
String _ownThreadsPage(List<(int, int, String, int, DateTime, bool)> rows, {int uid = 1031}) {
  String escape(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('"', '&quot;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
  final trs = rows.map(
    (r) => [
      '<tr><td class="icn"><a href="forum.php?mod=viewthread&amp;tid=${r.$1}" title="新窗口打开">',
      '<i class="fico-thread"></i></a></td>',
      '<th><a href="forum.php?mod=viewthread&amp;tid=${r.$1}">${escape(r.$3)}</a>',
      if (r.$6) ' <span class="xg1">草稿箱</span>',
      '</th><td><a href="forum.php?mod=forumdisplay&amp;fid=${r.$2}" class="xg1">版塊</a></td>',
      '<td class="num"><a class="xi2">${r.$4}</a><em>3</em></td>',
      '<td class="by"><cite><a href="home.php?mod=space&amp;username=Alice">Alice</a></cite>',
      '<em><a href="forum.php?mod=redirect&amp;tid=${r.$1}&amp;goto=lastpost#lastpost">',
      '<span title="${_clock(r.$5)}">剛剛</span></a></em></td></tr>',
    ].join(),
  );
  return [
    "<html><head><script>var discuz_uid = '$uid';</script></head><body><div id=\"wp\">",
    '<div class="tl"><form id="delform"><table><tbody>',
    '<tr class="th"><td class="icn">&nbsp;</td><th>主題</th><td>版塊</td><td class="num">回覆/查看</td>',
    '<td class="by">最後發表</td></tr>',
    ...trs,
    '</tbody></table></form></div></div></body></html>',
  ].join();
}

/// An answer that tells neither a thread nor a refusal: a message of success with no thread link (the forum's own
/// answers carry it; a plugin's may not).
final String _noThread = [
  "<html><head><script>var discuz_uid = '1031';</script></head><body><div id=\"wp\">",
  '<div id="messagetext" class="alert_right"><p>非常感謝，您的主題已發佈</p>',
  '<p class="alert_btnleft"><a href="forum.php?mod=forumdisplay&amp;fid=7">如果您的瀏覽器沒有自動跳轉，請點擊此鏈接</a></p>',
  '</div></div></body></html>',
].join();

/// The structured answer of a thread posted: thread 9300009.
const Map<String, Object> _posted = {
  'ok': 1,
  'api': 1,
  'uid': 1031,
  'type': 'result',
  'schema': 13,
  'kind': 'redirect',
  'message': '',
  'message_key': 'post_newthread_succeed',
  'url': 'forum.php?mod=viewthread&tid=9300009&extra=',
  'login': 0,
};

final class _Harness {
  _Harness({required this.ownThreads, this.send, Map<String, dynamic>? form}) : form = form ?? _form();

  /// What the own threads request gets: an answer (the structured one or a web page), or a failure.
  final FutureOr<Either<AppException, Response<dynamic>>> Function() ownThreads;

  /// What the post gets; no answer: a read timeout, as the client tells it.
  final Either<AppException, Response<dynamic>> Function()? send;

  /// The new thread form served.
  final Map<String, dynamic> form;

  final gets = <String>[];
  final posts = <Map<String, String>>[];

  bool get askedOwnThreads => gets.any((url) => url.startsWith(myThreadThreadUrl));

  late final repo = PostEditRepository.withTransport(
    currentUid: () => 1031,
    getPage: (url) async {
      gets.add(url);
      if (url.startsWith(myThreadThreadUrl)) return ownThreads();
      return right(_response(form));
    },
    sendForm: (url, body) async {
      posts.add(body);
      return send?.call() ?? left(_timedOut());
    },
  );
}

/// No answer in time, as the client tells it ([HttpHandshakeFailedException.timedOut]).
AppException _timedOut() => HttpHandshakeFailedException('timeout', timedOut: true);

/// A forum whose own threads list answers [answer] when asked.
_Harness _listing(Object? answer) => _Harness(ownThreads: () => right(_response(answer)));

Future<PostEditBloc> _load(_Harness harness) async {
  final bloc = PostEditBloc(postEditRepository: harness.repo);
  addTearDown(bloc.close);
  final settled = bloc.stream.firstWhere((s) => s.status != PostEditStatus.loading);
  bloc.add(const ThreadPubFetchInfoRequested(fid: '7'));
  await settled.timeout(const Duration(seconds: 3));
  return bloc;
}

ThreadPublishInfo _info(PostEditContent content, {String subject = '新番討論', String save = ''}) => ThreadPublishInfo(
  formHash: content.formHash,
  postTime: content.postTime,
  delAttachOp: '0',
  wysiwyg: content.wysiwyg,
  fid: '7',
  threadType: null,
  checkbox: '0',
  subject: subject,
  message: '內文內文內文',
  price: null,
  perm: null,
  save: save,
  options: const [],
);

/// Sends a new thread titled [subject] (a draft when [save] is `1`, published at [cronPublish] when given, the local
/// draft [draftKey]) from the loaded [bloc]; the state it settles on.
Future<PostEditState> _post(
  PostEditBloc bloc, {
  String subject = '新番討論',
  String save = '',
  DateTime? cronPublish,
  String? draftKey,
}) async {
  final settled = bloc.stream.firstWhere((s) => s.status != PostEditStatus.uploading);
  bloc.add(
    ThreadPubPostThread(
      _info(bloc.state.content!, subject: subject, save: save),
      cronPublish: cronPublish,
      draftKey: draftKey,
    ),
  );
  return settled.timeout(const Duration(seconds: 3));
}

/// The fake forum of the page: the new thread form of forum 7 (no forms plugin), the own threads listing [listed]
/// (once [listGate] lets it through, when set); the thread sent gets no answer in time.
final class _PageForum implements HttpClientAdapter {
  /// The rows of the own threads.
  List<Map<String, dynamic>> listed = [];

  /// When set, the own threads are answered once it completes.
  Completer<void>? listGate;

  /// The threads sent.
  int posts = 0;

  /// Whether the own threads were asked for.
  bool askedOwnThreads = false;

  static ResponseBody _json(Object? data, [int status = 200]) => ResponseBody.fromString(
    jsonEncode(data),
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final query = options.uri.queryParameters;
    if (requestStream != null) await requestStream.drain<void>();
    if (options.method == 'GET' && query['mod'] == 'post') return _json(_form());
    if (options.method == 'GET' && query['mod'] == 'space' && query['do'] == 'thread') {
      askedOwnThreads = true;
      await listGate?.future;
      return _json(_ownThreads(listed));
    }
    if (options.method == 'POST' && query['mod'] == 'post') {
      posts++;
      throw DioException.receiveTimeout(timeout: options.receiveTimeout ?? Duration.zero, requestOptions: options);
    }
    // No forms plugin: the 404 of its file.
    return ResponseBody.fromString('<html><body>404 Not Found</body></html>', 404);
  }

  @override
  void close({bool force = false}) {}
}

/// Real time for the fake forum to answer, and the frames meanwhile.
Future<void> _run(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// [future], once the frames let it complete (the work of the page runs in the fake time of the test).
Future<T> _frames<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  late T value;
  unawaited(
    future.then((v) {
      value = v;
      done = true;
    }),
  );
  for (var i = 0; i < 50 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(done, isTrue, reason: 'the store answered');
  return value;
}

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });
  setUp(TsdmAppApi.reset);

  group('found in the own threads', () {
    test('the structured list shows it: posted, the page goes to it', () async {
      late final _Harness harness;
      harness = _Harness(
        ownThreads: () => right(
          _response(
            _ownThreads([
              _row(tid: 9300001, subject: '新番討論', at: DateTime.now()),
              _row(tid: 9299990, subject: '別的主題', at: DateTime.now().subtract(const Duration(days: 1))),
            ]),
          ),
        ),
      );
      final bloc = await _load(harness);
      final sent = DateTime(2026, 9, 4, 19, 50);
      FloodControl.now = () => sent;
      addTearDown(FloodControl.reset);
      final state = await _post(bloc);
      FloodControl.now = () => sent.add(const Duration(seconds: 5));
      expect(
        FloodControl.retryAt(1031, 15),
        sent.add(const Duration(seconds: 15)),
        reason: 'taken: the interval before the next post counts from it',
      );
      expect(harness.posts, hasLength(1), reason: 'sent once, never again');
      expect(harness.askedOwnThreads, isTrue);
      expect(harness.gets.last, contains('tsdmapp=json'), reason: 'the structured answer asked first');
      expect(state.status, PostEditStatus.success);
      expect(state.redirectTid, '9300001');
      expect(state.foundInOwnThreads, isTrue);
      expect(state.needsBrowser, isFalse);
    });

    test('the web page shows it (no plugin): posted', () async {
      final harness = _listing(
        _ownThreadsPage([
          (9300002, 7, '新番討論', 0, DateTime.now(), false),
          (9299990, 7, '別的主題', 2, DateTime.now().subtract(const Duration(days: 1)), false),
        ]),
      );
      final bloc = await _load(harness);
      final state = await _post(bloc);
      expect(state.status, PostEditStatus.success);
      expect(state.redirectTid, '9300002');
      expect(state.foundInOwnThreads, isTrue);
    });

    test('the title as the forum keeps it: escaped, a tab a space, white space folded', () async {
      const sent = ' Re:Zero & "第三季" <BD>\t第1話 ';
      final structured = _listing(
        _ownThreads([_row(tid: 9300003, subject: 'Re:Zero &amp; &quot;第三季&quot; &lt;BD&gt; 第1話', at: DateTime.now())]),
      );
      final bloc = await _load(structured);
      final state = await _post(bloc, subject: sent);
      expect(state.redirectTid, '9300003', reason: 'the structured answer gives the title as kept');

      final web = _listing(_ownThreadsPage([(9300004, 7, 'Re:Zero & "第三季" <BD> 第1話', 0, DateTime.now(), false)]));
      final second = await _load(web);
      final shown = await _post(second, subject: sent);
      expect(shown.redirectTid, '9300004', reason: 'the web page shows it decoded');
    });

    test(
      'a reply came within the minute the sending waited: the structured answer tells the posting, still it',
      () async {
        final harness = _listing(
          _ownThreads([_row(tid: 9300006, subject: '新番討論', at: DateTime.now(), postedAt: DateTime.now(), replies: 1)]),
        );
        final bloc = await _load(harness);
        final state = await _post(bloc);
        expect(state.redirectTid, '9300006');
        expect(state.foundInOwnThreads, isTrue);
      },
    );

    test('an answer that tells no thread: looked for; one held for moderation is listed, no draft', () async {
      final harness = _Harness(
        ownThreads: () =>
            right(_response(_ownThreads([_row(tid: 9300007, subject: '新番討論', at: DateTime.now(), displayorder: -2)]))),
        send: () => right(_response(_noThread)),
      );
      final bloc = await _load(harness);
      final state = await _post(bloc);
      expect(harness.askedOwnThreads, isTrue);
      expect(state.status, PostEditStatus.success);
      expect(state.redirectTid, '9300007', reason: 'a thread held for moderation is no draft');
    });

    test('a web row of a minute earlier than the sending, as the page prints the minute only: still it', () async {
      final harness = _listing(
        _ownThreadsPage([(9300005, 7, '新番討論', 0, DateTime.now().subtract(const Duration(minutes: 1)), false)]),
      );
      final bloc = await _load(harness);
      final state = await _post(bloc);
      expect(state.redirectTid, '9300005');
    });
  });

  group('the list read without it: not listed yet', () {
    final cases = <String, List<Map<String, dynamic>>>{
      'an older thread of the same title, which a reply brought back up the list': [
        _row(
          tid: 9299001,
          subject: '新番討論',
          at: DateTime.now(),
          postedAt: DateTime.now().subtract(const Duration(days: 3)),
          replies: 1,
        ),
      ],
      'the same title in another forum': [_row(tid: 9299002, subject: '新番討論', at: DateTime.now(), fid: 9)],
      'the same title posted ten minutes before the sending': [
        _row(tid: 9299003, subject: '新番討論', at: DateTime.now().subtract(const Duration(minutes: 10))),
      ],
      'a draft of the same title saved meanwhile': [
        _row(tid: 9299004, subject: '新番討論', at: DateTime.now(), displayorder: -4),
      ],
      'another title': [_row(tid: 9299005, subject: '新番討論二', at: DateTime.now())],
      'nothing listed': [],
    };
    for (final MapEntry(key: name, value: rows) in cases.entries) {
      test(name, () async {
        final harness = _listing(_ownThreads(rows));
        final bloc = await _load(harness);
        final state = await _post(bloc);
        expect(harness.askedOwnThreads, isTrue);
        expect(state.status, PostEditStatus.failedToUpload);
        expect(state.maybeSent, isTrue);
        expect(state.ownThreadsChecked, isTrue);
        expect(state.foundInOwnThreads, isFalse);
        expect(state.redirectTid, isNull);
      });
    }

    test('an answer that tells no thread, and the list without it', () async {
      final harness = _Harness(
        ownThreads: () => right(_response(_ownThreads([]))),
        send: () => right(_response(_noThread)),
      );
      final bloc = await _load(harness);
      final state = await _post(bloc);
      expect(state.status, PostEditStatus.failedToUpload);
      expect(state.ownThreadsChecked, isTrue);
    });

    test(
      'the web page: a draft of the same title, one with a reply, one posted before, of another forum or title',
      () async {
        final harness = _listing(
          _ownThreadsPage([
            (9299006, 7, '新番討論', 0, DateTime.now(), true),
            (9299007, 7, '新番討論', 3, DateTime.now(), false),
            (9299008, 7, '新番討論', 0, DateTime.now().subtract(const Duration(minutes: 20)), false),
            (9299009, 9, '新番討論', 0, DateTime.now(), false),
            (9299010, 7, '新番討論二', 0, DateTime.now(), false),
          ]),
        );
        final bloc = await _load(harness);
        final state = await _post(bloc);
        expect(state.status, PostEditStatus.failedToUpload);
        expect(state.ownThreadsChecked, isTrue);
        expect(state.redirectTid, isNull);
      },
    );
  });

  group('the list could not be read: not known, as before', () {
    final cases = <String, _Harness Function()>{
      'the request failed': () => _Harness(ownThreads: () => left(HttpRequestFailedException(null))),
      'an error page': () => _Harness(
        ownThreads: () =>
            right(Response<dynamic>(requestOptions: RequestOptions(), data: 'Bad Gateway', statusCode: 502)),
      ),
      'an error status, whatever its body tells': () => _Harness(
        ownThreads: () => right(
          Response<dynamic>(
            requestOptions: RequestOptions(),
            data: _ownThreads([_row(tid: 9300001, subject: '新番討論', at: DateTime.now())]),
            statusCode: 503,
          ),
        ),
      ),
      'the structured list of another account': () =>
          _listing(_ownThreads([_row(tid: 9300001, subject: '新番討論', at: DateTime.now())], uid: 1032)),
      'the web page of another account': () =>
          _listing(_ownThreadsPage([(9300001, 7, '新番討論', 0, DateTime.now(), false)], uid: 1032)),
      'a list that cannot be parsed (a posting time out of range)': () => _listing(
        _ownThreads([
          {..._row(tid: 9300001, subject: '新番討論', at: DateTime.now()), 'dateline': 9000000000000},
        ]),
      ),
      'a guest (the forum asks to log in)': () => _listing({
        'ok': 0,
        'api': 1,
        'error': 'message',
        'message': '抱歉，您尚未登錄，無法進行此操作',
        'message_key': 'to_login',
        'login': 0,
        'schema': 9,
      }),
    };
    for (final MapEntry(key: name, value: harness) in cases.entries) {
      test(name, () async {
        final forum = harness();
        final bloc = await _load(forum);
        final state = await _post(bloc);
        expect(forum.askedOwnThreads, isTrue);
        expect(state.status, PostEditStatus.failedToUpload);
        expect(state.maybeSent, isTrue);
        expect(state.ownThreadsChecked, isFalse);
        expect(state.redirectTid, isNull);
      });
    }

    testWidgets('no answer in 15 seconds: not known', (tester) async {
      final never = Completer<Either<AppException, Response<dynamic>>>();
      final harness = _Harness(ownThreads: () => never.future);
      final bloc = PostEditBloc(postEditRepository: harness.repo)..add(const ThreadPubFetchInfoRequested(fid: '7'));
      await tester.pump();
      expect(bloc.state.status, PostEditStatus.editing);
      bloc.add(ThreadPubPostThread(_info(bloc.state.content!)));
      await tester.pump();
      expect(harness.askedOwnThreads, isTrue);
      expect(bloc.state.status, PostEditStatus.uploading, reason: 'still waiting for the own threads');
      await tester.pump(const Duration(seconds: 14));
      expect(bloc.state.status, PostEditStatus.uploading);
      await tester.pump(const Duration(seconds: 2));
      expect(bloc.state.status, PostEditStatus.failedToUpload);
      expect(bloc.state.ownThreadsChecked, isFalse);
      // Closed on the real event loop: under the fake clock the bloc's event stream never delivers its end.
      await tester.runAsync(bloc.close);
    });
  });

  group('not asked', () {
    test('the forum refused the thread: it answered, nothing to look for', () async {
      final harness = _Harness(
        ownThreads: () => throw StateError('not asked'),
        send: () => right(_response(_json('result_reward_refused'))),
      );
      final bloc = await _load(harness);
      final state = await _post(bloc);
      expect(harness.askedOwnThreads, isFalse);
      expect(state.status, PostEditStatus.failedToUpload);
      expect(state.ownThreadsChecked, isFalse);
    });

    test('a status the forum refused the request with (403): it wrote nothing, nothing to look for', () async {
      final harness = _Harness(
        ownThreads: () => throw StateError('not asked'),
        send: () => left(HttpHandshakeFailedException('Forbidden', statusCode: 403)),
      );
      final bloc = await _load(harness);
      final state = await _post(bloc);
      expect(harness.askedOwnThreads, isFalse);
      expect(state.status, PostEditStatus.failedToUpload);
      expect(state.maybeSent, isTrue, reason: 'still marked as maybe sent, as before');
      expect(state.ownThreadsChecked, isFalse);
    });

    test('a thread published later with no answer: a draft until its time, not looked for', () async {
      final harness = _Harness(
        ownThreads: () => throw StateError('not asked'),
        form: _json('post_v16_newthread_cronpublish'),
      );
      final bloc = await _load(harness);
      final state = await _post(bloc, cronPublish: DateTime.now().add(const Duration(days: 1)));
      expect(harness.posts.single['cronpublish'], 'true', reason: 'sent as a thread published later');
      expect(harness.askedOwnThreads, isFalse);
      expect(state.status, PostEditStatus.failedToUpload);
      expect(state.ownThreadsChecked, isFalse);
    });

    test('a draft saved with no answer: no thread to find', () async {
      final harness = _Harness(ownThreads: () => throw StateError('not asked'));
      final bloc = await _load(harness);
      final state = await _post(bloc, save: '1');
      expect(harness.askedOwnThreads, isFalse);
      expect(state.status, PostEditStatus.failedToUpload);
      expect(state.ownThreadsChecked, isFalse);
    });

    test('no network at all: nothing left, nothing to find', () async {
      final harness = _Harness(
        ownThreads: () => throw StateError('not asked'),
        send: () => left(HttpHandshakeFailedException('Failed host lookup', connectionFailed: true)),
      );
      final bloc = await _load(harness);
      final state = await _post(bloc);
      expect(harness.askedOwnThreads, isFalse);
      expect(state.status, PostEditStatus.failedToUpload);
      expect(state.maybeSent, isFalse);
    });

    test('the answer of a posted thread: gone to as before, the own threads not asked', () async {
      final harness = _Harness(
        ownThreads: () => throw StateError('not asked'),
        send: () => right(_response(_posted)),
      );
      final bloc = await _load(harness);
      final state = await _post(bloc);
      expect(harness.askedOwnThreads, isFalse);
      expect(state.status, PostEditStatus.success);
      expect(state.redirectTid, '9300009');
      expect(state.foundInOwnThreads, isFalse);
    });
  });

  group("the forum's answer as the client tells it", () {
    final answers = <String, Either<AppException, Response<dynamic>> Function()>{
      'no answer in time': () => left(_timedOut()),
      'the connection lost after it was sent': () =>
          left(HttpHandshakeFailedException('Connection reset by peer', connectionLost: true)),
      'a server error': () => left(HttpHandshakeFailedException('Bad Gateway', statusCode: 502)),
      'an answer with neither a thread nor a message': () =>
          right(_response('<html><body><div id="wp"></div></body></html>')),
    };
    for (final MapEntry(key: name, value: send) in answers.entries) {
      test('$name, the list shows it: posted', () async {
        final harness = _Harness(
          ownThreads: () => right(_response(_ownThreads([_row(tid: 9300011, subject: '新番討論', at: DateTime.now())]))),
          send: send,
        );
        final bloc = await _load(harness);
        final state = await _post(bloc);
        expect(state.status, PostEditStatus.success);
        expect(state.redirectTid, '9300011');
        expect(state.foundInOwnThreads, isTrue);
      });

      test('$name, the list without it: not listed yet', () async {
        final harness = _Harness(ownThreads: () => right(_response(_ownThreads([]))), send: send);
        final bloc = await _load(harness);
        final state = await _post(bloc);
        expect(state.status, PostEditStatus.failedToUpload);
        expect(state.maybeSent, isTrue);
        expect(state.ownThreadsChecked, isTrue);
      });
    }
  });

  group('the local draft', () {
    late LocalDraftStore drafts;
    final key = LocalDraftKey.newThread('7');

    setUp(() {
      drafts = LocalDraftStore.memory();
      getIt.registerSingleton<LocalDraftStore>(drafts);
      drafts.save(1031, LocalDraft(key: key, body: '內文內文內文', updatedAt: DateTime(2026, 9, 4)));
    });
    tearDown(() => getIt.unregister<LocalDraftStore>());

    test('the thread found: the draft goes', () async {
      final bloc = await _load(_listing(_ownThreads([_row(tid: 9300012, subject: '新番討論', at: DateTime.now())])));
      expect(await drafts.load(1031, key), isNotNull);
      await _post(bloc, draftKey: key.value);
      expect(await drafts.load(1031, key), isNull);
    });

    test('not listed yet: the draft stays, marked as maybe sent', () async {
      final bloc = await _load(_listing(_ownThreads([])));
      await _post(bloc, draftKey: key.value);
      expect((await drafts.load(1031, key))?.maybeSent, isTrue);
    });

    test('not known: the draft stays, marked as maybe sent', () async {
      final bloc = await _load(_Harness(ownThreads: () => left(HttpRequestFailedException(null))));
      await _post(bloc, draftKey: key.value);
      expect((await drafts.load(1031, key))?.maybeSent, isTrue);
    });

    test('the page closed while the list was read, then the thread found: the draft goes all the same', () async {
      final listed = Completer<Either<AppException, Response<dynamic>>>();
      final harness = _Harness(ownThreads: () => listed.future);
      final bloc = await _load(harness);
      bloc.add(ThreadPubPostThread(_info(bloc.state.content!), draftKey: key.value));
      await pumpEventQueue();
      expect(harness.askedOwnThreads, isTrue);
      await bloc.close();
      listed.complete(right(_response(_ownThreads([_row(tid: 9300013, subject: '新番討論', at: DateTime.now())]))));
      await pumpEventQueue();
      expect(await drafts.load(1031, key), isNull);
    });
  });

  test('sent again after the list was read without it: what it told is gone while sending and after', () async {
    var sent = 0;
    final harness = _Harness(
      ownThreads: () => right(_response(_ownThreads([]))),
      send: () => sent++ == 0 ? left(_timedOut()) : right(_response(_posted)),
    );
    final bloc = await _load(harness);
    expect((await _post(bloc)).ownThreadsChecked, isTrue);
    final sending = bloc.stream.firstWhere((s) => s.status == PostEditStatus.uploading);
    final state = await _post(bloc);
    expect((await sending).ownThreadsChecked, isFalse);
    expect(state.status, PostEditStatus.success);
    expect(state.redirectTid, '9300009');
    expect(state.ownThreadsChecked, isFalse);
  });

  group('the page', () {
    late AppDatabase db;
    late SettingsRepository settings;
    late SettingsBloc settingsBloc;
    late LocalDraftStore drafts;
    late _PageForum forum;
    final key = LocalDraftKey.newThread('7');

    setUpAll(() => LocaleSettings.setLocale(AppLocale.zhTw));

    setUp(() async {
      FloodControl.reset();
      FormPostRepository.resetAbsence();
      db = AppDatabase(NativeDatabase.memory());
      final storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      drafts = LocalDraftStore.memory();
      forum = _PageForum();
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerSingleton<LocalDraftStore>(drafts)
        ..registerSingleton<RecentEmojiStore>(RecentEmojiStore.memory())
        ..registerFactory<NetClientProvider>(
          () => NetClientProvider.buildNoCookie(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
        );
      await settings.init();
      settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
    });

    tearDown(() async {
      await settingsBloc.close();
      await getIt.reset();
      await settings.dispose();
      await db.close();
    });

    /// Open the editor of a new thread in forum 7 as Alice, write "新番討論" and send it: no answer comes in time.
    Future<void> send(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(1000, 4000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final auth = AuthenticationRepository(user: const UserLoginInfo(username: 'Alice', uid: 1031));
      addTearDown(auth.dispose);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('below the editor')),
          ),
          GoRoute(
            path: ScreenPaths.editPost,
            name: ScreenPaths.editPost,
            builder: (_, state) => PostEditPage(
              editType: PostEditType.newThread,
              fid: state.pathParameters['fid']!,
              tid: null,
              pid: null,
            ),
          ),
          GoRoute(
            path: ScreenPaths.threadV1,
            name: ScreenPaths.threadV1,
            builder: (_, state) => Scaffold(body: Text('thread ${state.uri.queryParameters['tid']}')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        TranslationProvider(
          child: RepositoryProvider<AuthenticationRepository>.value(
            value: auth,
            child: BlocProvider<SettingsBloc>.value(
              value: settingsBloc,
              child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
            ),
          ),
        ),
      );
      unawaited(
        router.pushNamed(
          ScreenPaths.editPost,
          pathParameters: {'editType': '${PostEditType.newThread.index}', 'fid': '7'},
        ),
      );
      await _run(tester);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '標題'),
        '新番討論',
      );
      tester.widget<RichEditor>(find.byType(RichEditor)).controller
        ..moveCursorToEnd()
        ..insertTextAtCursor('寫好的內文，夠長了');
      await tester.pump(const Duration(seconds: 3));
      await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
      await _run(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('確定').last);
      await _run(tester);
    }

    /// The local draft of the thread, once the queued writes are done.
    Future<LocalDraft?> draft(WidgetTester tester) async {
      await _frames(tester, drafts.pendingWrites);
      return _frames(tester, drafts.load(1031, key));
    }

    Future<void> unpump(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    }

    testWidgets('the thread in the own threads: the dialog tells how it is known, goes to it; the local draft goes', (
      tester,
    ) async {
      forum.listed = [_row(tid: 9300011, subject: '新番討論', at: DateTime.now())];
      await send(tester);
      await tester.pumpAndSettle();
      expect(forum.posts, 1);
      expect(forum.askedOwnThreads, isTrue);
      expect(find.text(t.postEditPage.threadPublish.afterPostDialog.foundInOwnThreads), findsOneWidget);
      await tester.tap(find.text('確定').last);
      await tester.pumpAndSettle();
      expect(find.text('thread 9300011'), findsOneWidget);
      expect(await draft(tester), isNull);
      expect(forum.posts, 1, reason: 'not sent again');
      await unpump(tester);
    });

    testWidgets('not in the own threads: the note says so; the local draft stays, marked as maybe sent', (
      tester,
    ) async {
      await send(tester);
      await tester.pump();
      expect(forum.askedOwnThreads, isTrue);
      expect(find.text(t.draftBox.submitNotListed), findsOneWidget);
      expect(find.byType(PostEditPage), findsOneWidget, reason: 'the editor stays, what was written in it');
      final kept = await draft(tester);
      expect(kept?.subject, '新番討論');
      expect(kept?.maybeSent, isTrue);
      await unpump(tester);
    });

    testWidgets('the page left while the own threads were read, the thread there: the local draft goes', (
      tester,
    ) async {
      forum
        ..listed = [_row(tid: 9300012, subject: '新番討論', at: DateTime.now())]
        ..listGate = Completer<void>();
      await send(tester);
      expect(forum.askedOwnThreads, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(t.postEditPage.leaveDialog.sending), findsOneWidget, reason: 'still sending while it looks');
      await tester.tap(find.text('確定').last);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(PostEditPage), findsNothing);
      expect((await draft(tester))?.maybeSent, isTrue, reason: 'kept when the page went, the answer told nothing');
      forum.listGate!.complete();
      await _run(tester);
      expect(await draft(tester), isNull);
      await unpump(tester);
    });
  });
}
