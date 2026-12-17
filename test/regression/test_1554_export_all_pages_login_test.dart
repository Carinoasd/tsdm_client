/// Exporting every page of a thread stops when a page asks to log in.
///
/// A page asking to log in (the login ran out midway, or the account was logged out on another device) says the
/// thread may be seen (`havePermission`) and that it ends on that page, with no floor, on both paths: the plugin's
/// answer `ok: 0, login: 1` and the web page with `#messagelogin`. The export took it for the last page and saved
/// the pages loaded so far as the whole thread. It now returns nothing and tells the user to log in again.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/thread/v1/bloc/thread_bloc.dart';
import 'package:tsdm_client/features/thread/v1/repository/thread_repository.dart';
import 'package:tsdm_client/features/thread/v1/utils/parse_thread_document.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_export_action.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_page_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:universal_html/parsing.dart';

Post _floor(int floor) => Post(
  postID: '${800000 + floor}',
  postFloor: floor,
  author: const User(name: 'Alice', url: 'u'),
  publishTime: DateTime(2026, 12, 16),
  data: 'floor $floor',
  replyAction: null,
  rateAction: null,
  lastEditUsername: null,
  lastEditTime: null,
  shareLink: null,
  page: 1,
  isDraft: false,
  packetAllTaken: false,
);

ThreadPageInfo _page(int page, int total) => ThreadPageInfo(
  tid: '1000',
  title: 'thread',
  fid: 2,
  forumName: 'forum',
  currentPage: page,
  totalPages: total,
  havePermission: true,
  permissionDeniedMessage: null,
  needLogin: false,
  threadSoftClosed: false,
  threadClosed: false,
  postList: [_floor(page * 2 - 1), _floor(page * 2)],
  replyParameters: null,
  threadType: null,
  isDraft: false,
  latestModAct: null,
  breadcrumbs: const [],
  postMedals: const [],
  viewCount: 1,
  replyCount: total * 2 - 1,
);

/// A thread of 3 pages whose page 2 is [loginPage] when given.
final class _Thread extends ThreadRepository {
  _Thread({this.loginPage});

  final ThreadPageInfo? loginPage;

  final asked = <int>[];

  @override
  AsyncEither<ThreadPageInfo> fetchThreadPage({
    String? tid,
    String? pid,
    int pageNumber = 1,
    int? pageFallback,
    String? onlyVisibleUid,
    bool? reverseOrder,
    int? exactOrder,
  }) => AsyncEither(() async {
    asked.add(pageNumber);
    if (pageNumber == 2 && loginPage != null) {
      return right(loginPage!);
    }
    return right(_page(pageNumber, 3));
  });
}

/// Runs [loadAllThreadPages] over [repository] in a page, waiting the pause between two pages.
Future<List<Post>?> _load(WidgetTester tester, ThreadRepository repository) async {
  late BuildContext context;
  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(
        scaffoldMessengerKey: snackbarKey,
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    ),
  );
  final progress = ExportProgressDialog()..open(context);
  await tester.pump();
  List<Post>? result;
  var done = false;
  unawaited(
    loadAllThreadPages(context, repository, const ThreadState(tid: '1000'), progress).then((v) {
      result = v;
      done = true;
    }),
  );
  for (var i = 0; i < 20 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 400));
  }
  await tester.pumpAndSettle();
  expect(done, isTrue);
  return result;
}

void main() {
  // Before the pages below are parsed: the parser logs.
  talker = Talker(settings: TalkerSettings(useConsoleLogs: false));

  testWidgets('every page is loaded when none asks to log in', (tester) async {
    final repository = _Thread();
    final posts = await _load(tester, repository);
    expect(repository.asked, [1, 2, 3]);
    expect(posts?.map((e) => e.postFloor), [1, 2, 3, 4, 5, 6]);
  });

  final loginPages = {
    'the plugin answer ok:0, login:1': threadPageFromApi({'ok': 0, 'login': 1, 'message': 'login'}, 2),
    'the web page with #messagelogin': parseThreadDocument(
      parseHtmlDocument(File('test/data/thread_readperm_guest_x5.html').readAsStringSync()),
      2,
    ),
  };
  for (final MapEntry(key: name, value: loginPage) in loginPages.entries) {
    testWidgets('$name on page 2 stops the export and asks to log in', (tester) async {
      // What makes the old loop end: the page claims to be the last, with permission and no floor.
      expect(loginPage.needLogin, isTrue);
      expect(loginPage.havePermission, isTrue);
      expect(loginPage.totalPages, lessThanOrEqualTo(2));
      expect(loginPage.postList, isEmpty);

      final repository = _Thread(loginPage: loginPage);
      final posts = await _load(tester, repository);
      expect(posts, isNull, reason: 'page 1 alone must not be saved as the whole thread');
      expect(repository.asked, [1, 2]);
      expect(find.text(LocaleSettings.instance.currentTranslations.threadExport.needLogin), findsOneWidget);
      // The progress dialog is closed.
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });
  }
}
