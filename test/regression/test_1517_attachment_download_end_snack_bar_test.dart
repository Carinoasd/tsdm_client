/// resource-8: a download that ends after its progress sheet was closed says so, with a snack bar on the app's
/// messenger: the file name and "open" once saved; once failed the file name (a long one cut), the forum's words when
/// it gave any, and "retry", or "buy" when the forum asks for the price first, neither for a download of another
/// account than the one in use. One bar per download however often the attachment was tapped, nothing while a sheet
/// of it is open, nothing once it is cancelled, removed or its account forgotten, nor later for one that ended under
/// its own sheet. Held while the sheet of another attachment, the keyboard or the app lock covers the bars, told once
/// they are gone as the download is then; told when the page went before the sheet showed. What the bar's action
/// throws is told, not left uncaught, and logged without the path the system's refusal names; "buy" for a download
/// started again meanwhile does nothing. A retry or a purchase tapped in the sheet of a download of the account
/// switched from is told over the sheet, where it is seen.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/app_lock/cubit/app_lock_cubit.dart';
import 'package:tsdm_client/features/app_lock/models/app_lock_config.dart';
import 'package:tsdm_client/features/app_lock/repository/app_lock_store.dart';
import 'package:tsdm_client/features/app_lock/repository/biometric_authenticator.dart';
import 'package:tsdm_client/features/app_lock/repository/pin_hasher.dart';
import 'package:tsdm_client/features/attachment_download/models/attachment_download.dart';
import 'package:tsdm_client/features/attachment_download/repository/attachment_download_manager.dart';
import 'package:tsdm_client/features/attachment_download/repository/attachment_download_store.dart';
import 'package:tsdm_client/features/attachment_download/repository/attachment_fetcher.dart';
import 'package:tsdm_client/features/attachment_download/widgets/attachment_download_actions.dart';
import 'package:tsdm_client/features/audio_player/utils/audio_attachment.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/app_routes.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// The download address of an attachment of thread 2000, as a post links to it.
final String _url =
    '$baseUrl/forum.php?mod=attachment&aid=${base64.encode(utf8.encode('36|XXXXXXXX|1700000000|1000|2000'))}';

const _name = 'acc_note.zip';

/// Another attachment of the same post, and its file.
final String _otherUrl =
    '$baseUrl/forum.php?mod=attachment&aid=${base64.encode(utf8.encode('37|e1e2e3e4|1700000000|1000|2000'))}';

const _otherName = 'map_note.zip';

/// One answer of the fake forum: the body written into the file, and its `Content-Disposition`.
typedef _Answer = ({String body, String? disposition});

const _Answer _file = (body: 'zip bytes', disposition: 'attachment; filename="$_name"');

const _Answer _otherFile = (body: 'other zip bytes', disposition: 'attachment; filename="$_otherName"');

/// The words of the forum in [_refused].
const _refusedReason = '抱歉，只有特定用户可以下载本站附件';

/// The forum refusing the download with its message (test_844's sample).
final _Answer _refused = (
  body: File('test/data/attachment_download/refused_no_permission.html').readAsStringSync(),
  disposition: null,
);

/// The forum asking for the price of the attachment first, with the link to its purchase (test_844's sample).
final _Answer _unpaid = (
  body: File('test/data/attachment_download/refused_price_unpaid.html').readAsStringSync(),
  disposition: null,
);

/// The purchase the forum links to in [_unpaid].
const _purchase = '$baseUrl/forum.php?mod=misc&action=attachpay&aid=37&tid=1000';

/// A page the app cannot read (a maintenance page): no words of the forum to tell.
const _Answer _unreadable = (body: '<!DOCTYPE html><html><body>maintenance</body></html>', disposition: null);

/// The channels a generic launch (url_launcher) may use, as test_700 lists them.
const _launcherChannels = [
  MethodChannel('plugins.flutter.io/url_launcher'),
  MethodChannel('plugins.flutter.io/url_launcher_android'),
  MethodChannel('plugins.flutter.io/url_launcher_linux'),
];

final class _NoBiometrics implements BiometricAuthenticator {
  @override
  Future<bool> authenticate(String reason) async => false;

  @override
  Future<bool> isAvailable() async => false;
}

/// The forum, as test_844 plays it: answers each request of the attachment with the next of [answers] (the last one
/// again when used up), those of the other attachment with its file; while [hold] is in force a request (of the
/// attachment its `only` names, else any) waits for [release] (or its cancel) before anything is written.
final class _FakeFetcher implements AttachmentFetcher {
  List<_Answer> answers = [_file];
  final requests = <String>[];
  Completer<void>? _held;
  String? _heldUrl;

  void hold({String? only}) {
    _held = Completer<void>();
    _heldUrl = only;
  }

  void release() {
    final held = _held;
    _held = null;
    held?.complete();
  }

  @override
  Future<AttachmentFetchAnswer> fetch(
    String url,
    String savePath, {
    required int uid,
    required CancelToken cancelToken,
    void Function(int received, int? total)? onProgress,
  }) async {
    requests.add(url);
    final other = aidOfAttachmentUrl(url) == aidOfAttachmentUrl(_otherUrl);
    if (_held case final held? when _heldUrl == null || aidOfAttachmentUrl(_heldUrl!) == aidOfAttachmentUrl(url)) {
      await Future.any([held.future, cancelToken.whenCancel]);
      if (cancelToken.isCancelled) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url),
          reason: 'cancelled',
        );
      }
    }
    final answer = other ? _otherFile : (answers.length == 1 ? answers.first : answers.removeAt(0));
    final bytes = utf8.encode(answer.body);
    await File(savePath).writeAsBytes(bytes);
    onProgress?.call(bytes.length, bytes.length);
    return (status: 200, location: null, disposition: answer.disposition, length: bytes.length);
  }

  @override
  Future<String> fetchPage(String url, {required int uid}) async => throw const AttachmentFetchException('no page');
}

void main() {
  late Directory dir;
  late _FakeFetcher fetcher;
  late AttachmentDownloadManager manager;

  /// The rows of the store of the downloads, read when the first download starts.
  late Map<String, String> rows;

  /// While not completed, the part folder is not handed out: what asks for it waits.
  Completer<void>? partFolder;

  /// The context of the page of the post.
  late BuildContext page;

  setUpAll(() {
    // Kept, not printed: what the bar's action logs is read.
    talker = TalkerFlutter.init(settings: TalkerSettings(useConsoleLogs: false));
  });

  setUp(() {
    // What an earlier test left (a sheet it never closed, an end it held) is not this test's.
    resetAttachmentDownloadEnds();
    dir = Directory.systemTemp.createTempSync('tsdm_1517');
    fetcher = _FakeFetcher();
    rows = <String, String>{};
    partFolder = null;
    manager = AttachmentDownloadManager(
      fetcher: fetcher,
      store: AttachmentDownloadStore.memory(rows),
      directory: () async => dir,
      partDirectory: () async {
        await partFolder?.future;
        return Directory('${dir.path}/parts');
      },
      progressInterval: Duration.zero,
    );
    getIt.registerSingleton<AttachmentDownloadManager>(manager);
  });

  tearDown(() async {
    await getIt.reset();
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  /// Let the downloads run (real file work) while the frames go on: six rounds once [until] holds.
  Future<void> settle(WidgetTester tester, {bool Function()? until}) async {
    var after = 0;
    for (var i = 0; i < 100 && after < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
      if (until == null || until()) {
        after++;
      }
    }
  }

  /// The page of a post with two attachments; [shown] false leaves it for another page. [resizes] false: the page does
  /// not resize for the keyboard (the thread while replying, chat).
  Future<void> pumpApp(WidgetTester tester, {ValueNotifier<bool>? shown, bool resizes = true}) async {
    final post = Builder(
      builder: (context) {
        page = context;
        return Scaffold(
          resizeToAvoidBottomInset: resizes,
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () async => downloadAttachment(context, _url, filename: _name),
                  child: const Text('attachment'),
                ),
                TextButton(
                  onPressed: () async => downloadAttachment(context, _otherUrl, filename: _otherName),
                  child: const Text('other attachment'),
                ),
              ],
            ),
          ),
        );
      },
    );
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          scaffoldMessengerKey: snackbarKey,
          home: ValueListenableBuilder(
            valueListenable: shown ?? ValueNotifier(true),
            builder: (context, shown, _) => shown ? post : const Scaffold(body: SizedBox.shrink()),
          ),
        ),
      ),
    );
  }

  /// Tap the attachment of the post (the [other] one): its sheet shows the download.
  Future<void> tapAttachment(WidgetTester tester, {bool other = false}) async {
    await tester.tap(find.text(other ? 'other attachment' : 'attachment'));
    await settle(tester);
    expect(find.byType(AttachmentDownloadView), findsOneWidget);
  }

  /// Swipe the sheet away to keep reading.
  Future<void> closeSheet(WidgetTester tester) async {
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    expect(find.byType(AttachmentDownloadView), findsNothing);
  }

  AttachmentDownload item() => manager.itemsOf(0).single;

  AttachmentDownload itemNamed(String name) => manager.itemsOf(0).singleWhere((e) => e.filename == name);

  Finder doneBar() => find.widgetWithText(SnackBar, t.attachmentDownload.downloaded(name: _name));

  /// The bar of the failure, with the forum's [reason] when it gave one.
  Finder failedBar({String? reason}) => find.widgetWithText(
    SnackBar,
    reason == null
        ? t.attachmentDownload.downloadFailed(name: _name)
        : t.attachmentDownload.downloadFailedReason(name: _name, reason: reason),
  );

  Finder barAction(String label) => find.widgetWithText(SnackBarAction, label);

  /// A bar naming the file [name].
  Finder barNaming(String name) => find.descendant(of: find.byType(SnackBar), matching: find.textContaining(name));

  /// Let the bar on screen time out: it shows for some four seconds, a second bar queued behind it as long again.
  Future<void> waitOutBar(WidgetTester tester) async {
    var shown = Duration.zero;
    const step = Duration(milliseconds: 100);
    for (var i = 0; i < 120; i++) {
      if (find.byType(SnackBar).evaluate().isNotEmpty) {
        shown += step;
      }
      await tester.pump(step);
    }
    expect(shown, greaterThan(Duration.zero));
    expect(shown, lessThan(const Duration(seconds: 6)));
    expect(find.byType(SnackBar), findsNothing);
  }

  /// The account-switch note told over the sheet, where it is seen: a bar would be drawn in the page under the sheet
  /// (found in the tree all the same, but neither seen nor tapped), and one more queued with each tap. Closed with
  /// its button, the sheet left open.
  Future<void> expectToldOverTheSheet(WidgetTester tester) async {
    expect(find.text(t.attachmentDownload.otherAccount).hitTestable(), findsOneWidget);
    expect(find.widgetWithText(SnackBar, t.attachmentDownload.otherAccount), findsNothing);
    await tester.tap(find.text(t.general.ok));
    await settle(tester);
    expect(find.text(t.attachmentDownload.otherAccount), findsNothing);
    expect(find.byType(AttachmentDownloadView), findsOneWidget);
  }

  /// No bar in the next six seconds; one stays some four.
  Future<void> expectNoBar(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.byType(SnackBar), findsNothing);
  }

  bool ended() => manager.itemsOf(0).every((e) => !e.status.active);

  testWidgets('saved after its sheet was closed: one bar naming the file, with "open"', (tester) async {
    fetcher.hold();
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    expect(item().status.active, isTrue);
    expect(find.byType(SnackBar), findsNothing);

    fetcher.release();
    await settle(tester, until: ended);
    expect(item().status, AttachmentDownloadStatus.completed);
    expect(doneBar(), findsOneWidget);
    expect(barAction(t.attachmentDownload.open), findsOneWidget);
    await waitOutBar(tester);
  });

  testWidgets('failed after its sheet was closed: the bar gives the forum\'s words, its "retry" downloads again', (
    tester,
  ) async {
    fetcher
      ..answers = [_refused, _file]
      ..hold();
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);

    fetcher.release();
    await settle(tester, until: ended);
    expect(item().status, AttachmentDownloadStatus.failed);
    expect(failedBar(reason: _refusedReason), findsOneWidget);
    expect(barAction(t.attachmentDownload.purchase), findsNothing);

    await tester.tap(barAction(t.attachmentDownload.retry));
    await settle(tester, until: () => fetcher.requests.length == 2 && ended());
    expect(fetcher.requests, hasLength(2));
    expect(item().status, AttachmentDownloadStatus.completed);
    expect(doneBar(), findsOneWidget);
  });

  testWidgets('failed without words of the forum (a page the app cannot read): the bar names the file, with "retry"', (
    tester,
  ) async {
    fetcher
      ..answers = [_unreadable]
      ..hold();
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);

    fetcher.release();
    await settle(tester, until: ended);
    expect(item().status, AttachmentDownloadStatus.failed);
    expect(failedBar(), findsOneWidget);
    expect(barAction(t.attachmentDownload.retry), findsOneWidget);
  });

  testWidgets("failed with a long name: the bar cuts the name to some forty characters, the forum's words whole", (
    tester,
  ) async {
    const long = 'A very long attachment name, the first volume with every extra.zip';
    fetcher
      ..answers = [_refused]
      ..hold();
    await pumpApp(tester);
    unawaited(downloadAttachment(page, _url, filename: long));
    await settle(tester);
    expect(find.byType(AttachmentDownloadView), findsOneWidget);
    await closeSheet(tester);

    fetcher.release();
    await settle(tester, until: ended);
    expect(item().shownName, long);
    final shortened = t.attachmentDownload.downloadFailedReason(
      name: 'A very long attachment name, the first v...',
      reason: _refusedReason,
    );
    expect(find.widgetWithText(SnackBar, shortened), findsOneWidget);
  });

  Future<void> signIn(UserLoginInfo account) async {
    if (getIt.isRegistered<CookieProvider>()) {
      await getIt.unregister<CookieProvider>();
    }
    getIt.registerSingleton<CookieProvider>(CookieProvider(account, {}));
  }

  const alice = UserLoginInfo(username: 'Alice', uid: 1000);
  const bob = UserLoginInfo(username: 'Bob', uid: 1001);

  group('the account switched before the end, or while its bar or its sheet shows', () {
    /// Alice's download, ended with [answer] once Bob is in use.
    Future<AttachmentDownload> endAsBob(WidgetTester tester, _Answer answer) async {
      await signIn(alice);
      fetcher
        ..answers = [answer]
        ..hold();
      await pumpApp(tester);
      await tapAttachment(tester);
      await closeSheet(tester);
      final id = manager.itemsOf(1000).single.id;
      await signIn(bob);
      fetcher.release();
      await settle(tester, until: () => !(manager.find(1000, id)?.status.active ?? false));
      return manager.find(1000, id)!;
    }

    testWidgets('failed: told without "retry", which fails before any request for another account', (tester) async {
      final download = await endAsBob(tester, _refused);
      expect(download.status, AttachmentDownloadStatus.failed);
      expect(failedBar(reason: _refusedReason), findsOneWidget);
      expect(find.byType(SnackBarAction), findsNothing);
    });

    testWidgets('saved: told with "open", the file is on the device', (tester) async {
      final download = await endAsBob(tester, _file);
      expect(download.status, AttachmentDownloadStatus.completed);
      expect(doneBar(), findsOneWidget);
      expect(barAction(t.attachmentDownload.open), findsOneWidget);
    });

    /// Alice's download, ended with [answer] while she is in use: its bar is on screen when Bob is signed in.
    Future<AttachmentDownload> switchUnderTheBar(WidgetTester tester, _Answer answer) async {
      await signIn(alice);
      fetcher
        ..answers = [answer, _file]
        ..hold();
      await pumpApp(tester);
      await tapAttachment(tester);
      await closeSheet(tester);
      final id = manager.itemsOf(1000).single.id;
      fetcher.release();
      await settle(tester, until: () => !(manager.find(1000, id)?.status.active ?? false));
      await signIn(bob);
      return manager.find(1000, id)!;
    }

    testWidgets('switched while the bar of a failure shows: its "retry" downloads nothing, told why', (tester) async {
      final download = await switchUnderTheBar(tester, _refused);
      expect(failedBar(reason: _refusedReason), findsOneWidget);
      await tester.tap(barAction(t.attachmentDownload.retry));
      await settle(tester);
      expect(fetcher.requests, hasLength(1), reason: 'not sent again');
      expect(manager.find(1000, download.id)!.status, AttachmentDownloadStatus.failed);
      expect(find.widgetWithText(SnackBar, t.attachmentDownload.otherAccount), findsOneWidget);
    });

    testWidgets('switched while its sheet shows the failure: its "retry" downloads nothing, told why', (tester) async {
      await signIn(alice);
      fetcher
        ..answers = [_refused, _file]
        ..hold();
      await pumpApp(tester);
      await tapAttachment(tester);
      final id = manager.itemsOf(1000).single.id;
      fetcher.release();
      await settle(tester, until: () => !(manager.find(1000, id)?.status.active ?? false));
      // The sheet stays open while the account is switched (a notification of another account tapped meanwhile).
      await signIn(bob);
      await tester.tap(find.byKey(const ValueKey('attachment-download-retry')));
      await settle(tester);
      expect(fetcher.requests, hasLength(1), reason: 'not sent again');
      expect(manager.find(1000, id)!.status, AttachmentDownloadStatus.failed);
      await expectToldOverTheSheet(tester);
    });
  });

  testWidgets('tapped again while it runs: one more sheet, still one bar', (tester) async {
    fetcher.hold();
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    expect(fetcher.requests, hasLength(1));

    fetcher.release();
    await settle(tester, until: ended);
    expect(doneBar(), findsOneWidget);
    await waitOutBar(tester);
  });

  testWidgets('nothing while a sheet of the download is open: the sheet tells its end', (tester) async {
    fetcher.hold();
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    // Its sheet again, open when the download ends.
    await tapAttachment(tester);
    fetcher.release();
    await settle(tester, until: ended);
    expect(item().status, AttachmentDownloadStatus.completed);
    expect(find.byType(AttachmentDownloadView), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);

    await closeSheet(tester);
    await expectNoBar(tester);
  });

  testWidgets('saved under its own sheet: no bar for it later, when another download changes the downloads', (
    tester,
  ) async {
    await pumpApp(tester);
    await tapAttachment(tester);
    await settle(tester, until: ended);
    expect(item().status, AttachmentDownloadStatus.completed);
    await closeSheet(tester);

    // The other attachment: the downloads change as it starts, under its sheet.
    await tapAttachment(tester, other: true);
    await settle(tester, until: ended);
    expect(barNaming(_name), findsNothing);
    await closeSheet(tester);
    expect(barNaming(_name), findsNothing);
    await expectNoBar(tester);
  });

  testWidgets('nothing once cancelled; tapped again later, its end is told once', (tester) async {
    fetcher.hold();
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    await manager.cancel(0, item().id);
    await settle(tester, until: ended);
    expect(item().status, AttachmentDownloadStatus.cancelled);
    await expectNoBar(tester);

    // The same attachment again: the stopped download starts over in the same entry.
    await tapAttachment(tester);
    await closeSheet(tester);
    fetcher.release();
    await settle(tester, until: ended);
    expect(item().status, AttachmentDownloadStatus.completed);
    expect(doneBar(), findsOneWidget);
    await waitOutBar(tester);
  });

  testWidgets('nothing for a download removed, or whose account was forgotten, after its sheet was closed', (
    tester,
  ) async {
    fetcher.hold();
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    await tester.runAsync(() => manager.remove(0, item().id));
    await settle(tester);
    expect(manager.itemsOf(0), isEmpty);
    await expectNoBar(tester);

    await tapAttachment(tester);
    await closeSheet(tester);
    manager.forget(0);
    fetcher.release();
    await settle(tester);
    expect(manager.itemsOf(0), isEmpty);
    await expectNoBar(tester);
  });

  testWidgets('ended under the sheet of another attachment: told once that sheet is closed, not under it', (
    tester,
  ) async {
    fetcher.hold(only: _url);
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    // The other attachment is downloaded at once; its sheet stays open while the first one ends.
    await tapAttachment(tester, other: true);
    fetcher.release();
    await settle(tester, until: ended);
    expect(itemNamed(_name).status, AttachmentDownloadStatus.completed);
    expect(find.byType(AttachmentDownloadView), findsOneWidget);
    await expectNoBar(tester);

    await closeSheet(tester);
    expect(doneBar(), findsOneWidget);
    await waitOutBar(tester);
  });

  testWidgets('its own sheet opened while its end waited for another sheet: that sheet told it, no bar later', (
    tester,
  ) async {
    fetcher.hold(only: _url);
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    final first = itemNamed(_name);
    await tapAttachment(tester, other: true);
    fetcher.release();
    await settle(tester, until: ended);

    // Its sheet over the other one (opened from another page, put over the sheet by a keyboard shortcut).
    unawaited(showAttachmentDownloadSheet(page, first));
    await settle(tester);
    expect(find.byType(AttachmentDownloadView), findsNWidgets(2));
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    expect(find.byType(AttachmentDownloadView), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);

    await closeSheet(tester);
    await expectNoBar(tester);
  });

  testWidgets('ended under the sheet of another attachment, removed before that sheet closed: no bar', (tester) async {
    fetcher.hold(only: _url);
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    await tapAttachment(tester, other: true);
    fetcher.release();
    await settle(tester, until: ended);
    expect(itemNamed(_name).status, AttachmentDownloadStatus.completed);

    // Removed (the downloads page, over the sheet) while its end waits.
    await tester.runAsync(() => manager.remove(0, itemNamed(_name).id));
    await settle(tester);
    await closeSheet(tester);
    await expectNoBar(tester);
  });

  testWidgets('failed under the sheet of another attachment, started again before that sheet closed: no failure bar', (
    tester,
  ) async {
    fetcher
      ..answers = [_refused, _file]
      ..hold(only: _url);
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    await tapAttachment(tester, other: true);
    fetcher.release();
    await settle(tester, until: ended);
    expect(itemNamed(_name).status, AttachmentDownloadStatus.failed);

    // Started again (the downloads page, over the sheet), still going when the sheet is closed.
    fetcher.hold(only: _url);
    await tester.runAsync(() => manager.retry(0, itemNamed(_name).id));
    await settle(tester);
    expect(itemNamed(_name).status.active, isTrue);
    await closeSheet(tester);
    expect(failedBar(reason: _refusedReason), findsNothing);
    await expectNoBar(tester);

    fetcher.release();
    await settle(tester, until: ended);
    expect(itemNamed(_name).status, AttachmentDownloadStatus.completed);
    expect(failedBar(reason: _refusedReason), findsNothing);
  });

  testWidgets('ended while the keyboard is up on a page that does not resize: told once the keyboard goes', (
    tester,
  ) async {
    fetcher.hold();
    await pumpApp(tester, resizes: false);
    await tapAttachment(tester);
    await closeSheet(tester);
    // A reply typed below the post: the keyboard covers the bottom of the page, where a bar is laid out.
    tester.view
      ..devicePixelRatio = 3
      ..viewInsets = const FakeViewPadding(bottom: 900);
    addTearDown(tester.view.reset);
    fetcher.release();
    await settle(tester, until: ended);
    expect(item().status, AttachmentDownloadStatus.completed);
    await expectNoBar(tester);

    tester.view.resetViewInsets();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(doneBar(), findsOneWidget);
    // On screen: above the bottom of the window, which the keyboard no longer covers.
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    final text = tester.getRect(find.text(t.attachmentDownload.downloaded(name: _name)));
    expect(text.top, greaterThanOrEqualTo(0));
    expect(text.bottom, lessThanOrEqualTo(screen.height));
    await waitOutBar(tester);
  });

  testWidgets('ended under the app lock: told once it is unlocked', (tester) async {
    const hasher = PinHasher(iterations: 10);
    final pin = await tester.runAsync(() => hasher.hash('1234'));
    fetcher.hold();
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    // Locked while the download goes on (the app was left for a while, the boss key).
    final lock = AppLockCubit(
      config: AppLockConfig(method: AppLockMethod.pin, pin: pin),
      store: AppLockStore.memory(),
      biometrics: _NoBiometrics(),
      hasher: hasher,
    );
    addTearDown(lock.close);
    getIt.registerSingleton<AppLockCubit>(lock);
    expect(lock.state.covering, isTrue);
    fetcher.release();
    await settle(tester, until: ended);
    expect(item().status, AttachmentDownloadStatus.completed);
    await expectNoBar(tester);

    await tester.runAsync(() => lock.unlockWithPin('1234'));
    await settle(tester);
    expect(lock.state.covering, isFalse);
    expect(doneBar(), findsOneWidget);
    await waitOutBar(tester);
  });

  testWidgets('the page went before its sheet showed: the end is told all the same', (tester) async {
    // A download left running when the app went away: the first tap reads the downloads and clears its part file.
    rows[AttachmentDownloadStore.rowKeyOf(0)] = jsonEncode([
      AttachmentDownload(
        id: 'left-1',
        uid: 0,
        url: '$baseUrl/forum.php?mod=attachment&aid=99',
        filename: 'left.zip',
        createdAt: DateTime(2026),
        status: AttachmentDownloadStatus.running,
      ).toJson(),
    ]);
    final cleared = partFolder = Completer<void>();
    final shown = ValueNotifier(true);
    addTearDown(shown.dispose);
    await pumpApp(tester, shown: shown);
    await tester.tap(find.text('attachment'));
    await tester.pump();

    // Left for another page while the downloads are read.
    shown.value = false;
    await tester.pump();
    expect(find.text('attachment'), findsNothing);
    cleared.complete();
    await settle(tester, until: () => manager.itemsOf(0).length == 2 && ended());
    expect(find.byType(AttachmentDownloadView), findsNothing);
    expect(itemNamed(_name).status, AttachmentDownloadStatus.completed);
    expect(doneBar(), findsOneWidget);
    await waitOutBar(tester);
  });

  testWidgets('"open" on the bar refused by the system: told on the bar, nothing left uncaught', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    // The refusal names the file, as the launcher of a desktop does: under the home directory of the user there.
    for (final channel in _launcherChannels) {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => throw PlatformException(
          code: 'refused',
          message: 'Failed to launch URL: ${Uri.directory(dir.path)}',
          details: dir.path,
        ),
      );
    }
    addTearDown(() {
      for (final channel in _launcherChannels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
    fetcher.hold();
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    fetcher.release();
    await settle(tester, until: ended);
    expect(doneBar(), findsOneWidget);

    talker.cleanHistory();
    await tester.tap(barAction(t.attachmentDownload.open));
    await settle(tester);
    expect(find.widgetWithText(SnackBar, t.attachmentDownload.openFailed), findsOneWidget);
    final logged = talker.history.map((e) => '${e.generateTextMessage()} ${e.exception ?? ''}').join('\n');
    expect(logged, contains('failed to open a download from its snack bar: PlatformException(refused)'));
    expect(logged, isNot(contains(dir.path)), reason: logged);
  });

  testWidgets('"buy" on the bar of a download started again meanwhile: nothing, no failure told', (tester) async {
    fetcher
      ..answers = [_unpaid, _file]
      ..hold();
    await pumpApp(tester);
    await tapAttachment(tester);
    await closeSheet(tester);
    fetcher.release();
    await settle(tester, until: ended);
    expect(barAction(t.attachmentDownload.purchase), findsOneWidget);

    // Started again from the downloads page while the bar is on screen: no purchase to open any more.
    fetcher.hold();
    await tester.runAsync(() => manager.retry(0, item().id));
    await settle(tester);
    expect(item().status.active, isTrue);
    expect(item().purchaseUrl, isNull);
    await tester.tap(barAction(t.attachmentDownload.purchase));
    await settle(tester);
    expect(find.widgetWithText(SnackBar, t.openInAppPage.browserLaunchFailed), findsNothing);

    fetcher.release();
    await settle(tester, until: ended);
  });

  // On the router of the app, as the group below: the purchase opens a page there (each of these tests first goes
  // back to the debug log page).
  testWidgets('refused until the price is paid: the bar gives the forum\'s words and "buy", which opens the purchase', (
    tester,
  ) async {
    // Shown in the script the user chose, as the forum's words on the router's pages are.
    final s2t = ChineseConverter.parse(File('assets/text/opencc/s2t.txt').readAsStringSync());
    ChineseDisplay.instance.useConverters(s2t: s2t);
    addTearDown(ChineseDisplay.instance.useConverters);
    fetcher
      ..answers = [_unpaid]
      ..hold();
    router.go(ScreenPaths.debugLog);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp.router(
          routerConfig: router,
          scaffoldMessengerKey: snackbarKey,
          builder: (context, child) => ChineseDisplayHost(mode: ChineseDisplayMode.traditional, child: child!),
        ),
      ),
    );
    await settle(tester);
    unawaited(downloadAttachment(router.routerDelegate.navigatorKey.currentContext!, _url, filename: _name));
    await settle(tester);
    expect(find.byType(AttachmentDownloadView), findsOneWidget);
    await closeSheet(tester);

    fetcher.release();
    await settle(tester, until: ended);
    expect(item().purchaseUrl, _purchase);
    expect(failedBar(reason: s2t.convert('附件需要付费，请您付费后下载')), findsOneWidget);
    expect(barAction(t.attachmentDownload.retry), findsNothing);

    await tester.tap(barAction(t.attachmentDownload.purchase));
    await settle(tester);
    expect(router.state.uri.path, ScreenPaths.openInApp);
    expect(router.state.uri.queryParameters['url'], _purchase);
  });

  group('on the router of the app: a purchase opened is seen', () {
    /// The app on its router, Alice's unpaid download ended while she is in use; its sheet open unless [closed].
    Future<AttachmentDownload> unpaidOfAlice(WidgetTester tester, {required bool closed}) async {
      await signIn(alice);
      fetcher
        ..answers = [_unpaid]
        ..hold();
      router.go(ScreenPaths.debugLog);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
        ),
      );
      await settle(tester);
      unawaited(downloadAttachment(router.routerDelegate.navigatorKey.currentContext!, _url, filename: _name));
      await settle(tester);
      expect(find.byType(AttachmentDownloadView), findsOneWidget);
      if (closed) {
        await closeSheet(tester);
      }
      final id = manager.itemsOf(1000).single.id;
      fetcher.release();
      await settle(tester, until: () => !(manager.find(1000, id)?.status.active ?? false));
      expect(manager.find(1000, id)!.purchaseUrl, _purchase);
      return manager.find(1000, id)!;
    }

    testWidgets('switched while the bar of an unpaid one shows: its "buy" opens nothing, told why', (tester) async {
      await unpaidOfAlice(tester, closed: true);
      await signIn(bob);
      await tester.tap(barAction(t.attachmentDownload.purchase));
      await settle(tester);
      expect(router.state.uri.path, ScreenPaths.debugLog, reason: 'no purchase opened as Bob');
      expect(find.widgetWithText(SnackBar, t.attachmentDownload.otherAccount), findsOneWidget);
    });

    testWidgets('switched while its sheet shows the unpaid one: its "buy" opens nothing, told why', (tester) async {
      await unpaidOfAlice(tester, closed: false);
      await signIn(bob);
      await tester.tap(find.byKey(const ValueKey('attachment-download-purchase')));
      await settle(tester);
      expect(router.state.uri.path, ScreenPaths.debugLog, reason: 'no purchase opened as Bob');
      await expectToldOverTheSheet(tester);

      // Alice again: her purchase opens.
      await signIn(alice);
      await tester.tap(find.byKey(const ValueKey('attachment-download-purchase')));
      await settle(tester);
      expect(router.state.uri.path, ScreenPaths.openInApp);
      expect(router.state.uri.queryParameters['url'], _purchase);
    });
  });
}
