/// What a download's actions tell when they fail, where it is seen, and what they log: from the sheet of a download,
/// on a dialog over the sheet (a bar of the app's messenger is drawn in the page under the sheet and times out unseen);
/// from the downloads page, on a bar. A system refusing to open the file is told, not left uncaught (logged whole, the
/// path of the file with it, and the next start asking about an abnormal end), and logged without the path; so is a
/// program that did not start to show the file in its folder.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/attachment_download/models/attachment_download.dart';
import 'package:tsdm_client/features/attachment_download/repository/attachment_download_manager.dart';
import 'package:tsdm_client/features/attachment_download/repository/attachment_download_store.dart';
import 'package:tsdm_client/features/attachment_download/repository/attachment_fetcher.dart';
import 'package:tsdm_client/features/attachment_download/utils/download_location.dart';
import 'package:tsdm_client/features/attachment_download/view/attachment_downloads_page.dart';
import 'package:tsdm_client/features/attachment_download/widgets/attachment_download_actions.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/logger.dart';

/// The channels a generic launch (url_launcher) may use, as test_700 lists them.
const _launcherChannels = [
  MethodChannel('plugins.flutter.io/url_launcher'),
  MethodChannel('plugins.flutter.io/url_launcher_android'),
  MethodChannel('plugins.flutter.io/url_launcher_linux'),
];

/// Nothing is downloaded here: the downloads are read from the store, completed.
final class _NoFetcher implements AttachmentFetcher {
  @override
  Future<AttachmentFetchAnswer> fetch(
    String url,
    String savePath, {
    required int uid,
    required CancelToken cancelToken,
    void Function(int received, int? total)? onProgress,
  }) async => throw const AttachmentFetchException('nothing downloaded here');

  @override
  Future<String> fetchPage(String url, {required int uid}) async => throw const AttachmentFetchException('no page');
}

void main() {
  late Directory dir;
  late AttachmentDownloadManager manager;

  /// The file of the completed download: under the temporary folder, as a download is under the home directory of the
  /// user of a desktop.
  late File saved;

  setUpAll(() {
    // Kept, not printed: what the actions log is read.
    talker = TalkerFlutter.init(settings: TalkerSettings(useConsoleLogs: false));
  });

  setUp(() async {
    resetAttachmentDownloadEnds();
    dir = Directory.systemTemp.createTempSync('tsdm_1553');
    saved = File('${dir.path}/Alice notes.zip')..writeAsStringSync('zip bytes');
    final rows = {
      AttachmentDownloadStore.rowKeyOf(0): jsonEncode([
        AttachmentDownload(
          id: 'done',
          uid: 0,
          url: 'https://example.com/forum.php?mod=attachment&aid=36',
          filename: 'Alice notes.zip',
          createdAt: DateTime(2026, 11, 10, 8),
          status: AttachmentDownloadStatus.completed,
          path: saved.path,
          total: 9,
          received: 9,
        ).toJson(),
      ]),
    };
    manager = AttachmentDownloadManager(
      fetcher: _NoFetcher(),
      store: AttachmentDownloadStore.memory(rows),
      directory: () async => dir,
      partDirectory: () async => Directory('${dir.path}/parts'),
      progressInterval: Duration.zero,
    );
    getIt.registerSingleton<AttachmentDownloadManager>(manager);
    await manager.load(0);
    talker.cleanHistory();
  });

  tearDown(() async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in _launcherChannels) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    await getIt.reset();
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });

  /// The system answering a launch of the file: refusing it, naming the file as the launcher of a desktop does, when
  /// [refuse]; else with [opened].
  void launcher({bool refuse = false, bool opened = false}) {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in _launcherChannels) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'launch') {
          return true;
        }
        if (refuse) {
          throw PlatformException(code: 'refused', message: 'Failed to launch URL: ${saved.uri}', details: saved.path);
        }
        return opened;
      });
    }
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  String logged() => talker.history.map((e) => '${e.generateTextMessage()} ${e.exception ?? ''}').join('\n');

  /// A page whose button opens the sheet of the completed download.
  Future<void> pumpSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          scaffoldMessengerKey: snackbarKey,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async => showAttachmentDownloadSheet(context, manager.find(0, 'done')!),
                  child: const Text('attachment'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('attachment'));
    await settle(tester);
    expect(find.byType(AttachmentDownloadView), findsOneWidget);
  }

  /// [message] told over the sheet, where it is seen, and no bar of it under the sheet; closed with its button, the
  /// sheet still open.
  Future<void> expectToldOverTheSheet(WidgetTester tester, String message) async {
    expect(find.text(message).hitTestable(), findsOneWidget);
    expect(find.widgetWithText(SnackBar, message), findsNothing);
    await tester.tap(find.text(t.general.ok));
    await settle(tester);
    expect(find.text(message), findsNothing);
    expect(find.byType(AttachmentDownloadView), findsOneWidget);
  }

  group('the sheet of a download', () {
    testWidgets('"open" refused by the system: told over the sheet, nothing left uncaught, logged without the path', (
      tester,
    ) async {
      launcher(refuse: true);
      await pumpSheet(tester);
      await tester.tap(find.byKey(const ValueKey('attachment-download-open')));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await expectToldOverTheSheet(tester, t.attachmentDownload.openFailed);
      expect(logged(), contains('failed to open a download: PlatformException(refused)'));
      expect(logged(), isNot(contains(dir.path)), reason: logged());
    });

    testWidgets('"open" with no program for the file: told over the sheet', (tester) async {
      launcher();
      await pumpSheet(tester);
      await tester.tap(find.byKey(const ValueKey('attachment-download-open')));
      await settle(tester);
      await expectToldOverTheSheet(tester, t.attachmentDownload.openFailed);
    });

    testWidgets('"open" done: nothing told', (tester) async {
      launcher(opened: true);
      await pumpSheet(tester);
      await tester.tap(find.byKey(const ValueKey('attachment-download-open')));
      await settle(tester);
      expect(find.text(t.attachmentDownload.openFailed), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(AttachmentDownloadView), findsOneWidget);
    });
  });

  testWidgets('the downloads page: "open" refused by the system is told on a bar, nothing left uncaught', (
    tester,
  ) async {
    launcher(refuse: true);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(scaffoldMessengerKey: snackbarKey, home: const AttachmentDownloadsPage()),
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('attachment-download-open-done')));
    await settle(tester);
    expect(tester.takeException(), isNull);
    // Nothing covers the bar on the page: no dialog to close.
    expect(find.widgetWithText(SnackBar, t.attachmentDownload.openFailed).hitTestable(), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(logged(), contains('failed to open a download: PlatformException(refused)'));
    expect(logged(), isNot(contains(dir.path)), reason: logged());
  });

  group('a program of the system that did not start', () {
    test('logged by its message and its name, not by the arguments it was given', () {
      const error = ProcessException(
        '/usr/bin/dbus-send',
        ['--session', 'array:string:file:///srv/Alice/Downloads/Alice%20notes.zip'],
        'No such file or directory',
        2,
      );
      expect(errorWithoutQuote(error), 'ProcessException: No such file or directory (dbus-send, error 2)');
      expect(
        errorWithoutQuote(
          const ProcessException(r'C:\Windows\explorer.exe', ['/select,', r'C:\Users\Alice\a.zip'], 'x', 5),
        ),
        'ProcessException: x (explorer.exe, error 5)',
      );
    });

    test('showing the file in its folder: the folder opened instead, the failure logged without the file', () async {
      Uri? launched;
      final shown = await revealDownloadedFile(
        saved.path,
        system: DesktopSystem.linux,
        run: (executable, arguments) async =>
            throw ProcessException(executable, arguments, 'No such file or directory', 2),
        launch: (uri) async {
          launched = uri;
          return true;
        },
      );
      expect(shown, isTrue);
      expect(launched, Uri.directory(dir.path));
      expect(
        logged(),
        contains(
          'failed to show the downloaded file in its folder: ProcessException: No such file or directory '
          '(dbus-send, error 2)',
        ),
      );
      expect(logged(), isNot(contains(dir.path)), reason: logged());
      expect(logged(), isNot(contains('Alice')), reason: logged());
    });
  });
}
