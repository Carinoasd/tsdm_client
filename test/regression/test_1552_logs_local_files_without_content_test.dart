/// What the app logs when a setting or a file of this device does not read holds neither what it holds nor where it
/// is: the notifications a reply typed in one goes to (they name the conversations), what the account watches in the
/// forums and the threads it follows, the editor's own document kept with a draft (in the editor and the reply bar),
/// the custom emoji packs and their uploads, the app lock, the recent emojis, a picture prepared to go up, the
/// database's file, and a document pasted or imported with the toolbar of the editor. Each line still tells what went
/// wrong (the error of the system, where in the text); a path is under the home directory of the user of the device on
/// a computer, and a text that did not parse is the member's own, or the uids and names of other members.
///
/// The toolbar now also pastes a Quill document without the version the app writes around it (a list of operations,
/// which it never matched), and tells a list or a map that is no document by the type of the error alone (not
/// handled with its own text, which may quote a value).
///
/// Each line is recorded twice: as the code writes it (the talker's history) and as the app's logger writes it to its
/// file ([buildRedactingTalker]). Temporary folders, an in-memory database and fakes only; no network.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/app_lock/cubit/app_lock_cubit.dart';
import 'package:tsdm_client/features/app_lock/models/app_lock_config.dart';
import 'package:tsdm_client/features/app_lock/repository/app_lock_store.dart';
import 'package:tsdm_client/features/app_lock/repository/biometric_authenticator.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/custom_emoji/repository/custom_emoji_store.dart';
import 'package:tsdm_client/features/custom_emoji/utils/custom_emoji_image.dart';
import 'package:tsdm_client/features/custom_emoji/view/custom_emoji_packs_page.dart';
import 'package:tsdm_client/features/diagnostics/diagnostics_export.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/widgets/emoji_panel.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/editor/widgets/toolbar.dart';
import 'package:tsdm_client/features/forum_watch/repository/forum_watch_store.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/local_notice/direct_reply.dart';
import 'package:tsdm_client/features/post/models/post_form.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/post/utils/image_upload.dart';
import 'package:tsdm_client/features/profile/repository/switch_user_group_repository.dart';
import 'package:tsdm_client/features/settings/repositories/backup_repository.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/settings/repositories/webdav_backup_repository.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_export_action.dart';
import 'package:tsdm_client/features/thread_follow/repository/followed_thread_store.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/features/update/repository/windows_update_installer.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/connection/native.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/platform.dart';
import 'package:tsdm_client/utils/redacting_talker.dart';
import 'package:tsdm_client/widgets/reply_bar/bloc/reply_bloc.dart';
import 'package:tsdm_client/widgets/reply_bar/models/reply_types.dart';
import 'package:tsdm_client/widgets/reply_bar/reply_bar.dart';
import 'package:tsdm_client/widgets/reply_bar/repository/reply_repository.dart';

/// The lines the app's logger wrote to its file, handed on by [_Recorder].
final _lines = <String>[];

/// Every line the app's logger wrote to its file.
String _file() => _lines.join();

/// The app's talker in this file: every line kept as the code writes it (its history) and handed on to a logger of the
/// app ([buildRedactingTalker]), whose file lines go to [_lines].
final class _Recorder extends Talker {
  _Recorder() : super(settings: TalkerSettings(useConsoleLogs: false));

  final Talker _app = buildRedactingTalker(console: (_) {}, writeLine: _lines.add);

  @override
  void log(
    dynamic message, {
    LogLevel logLevel = LogLevel.debug,
    Object? exception,
    StackTrace? stackTrace,
    AnsiPen? pen,
  }) {
    super.log(message, logLevel: logLevel, exception: exception, stackTrace: stackTrace, pen: pen);
    _app.log(message, logLevel: logLevel, exception: exception, stackTrace: stackTrace, pen: pen);
  }

  @override
  void logCustom(TalkerLog log) {
    super.logCustom(log);
    _app.logCustom(log);
  }

  @override
  void critical(dynamic msg, [Object? exception, StackTrace? stackTrace]) {
    super.critical(msg, exception, stackTrace);
    _app.critical(msg, exception, stackTrace);
  }

  @override
  void debug(dynamic msg, [Object? exception, StackTrace? stackTrace]) {
    super.debug(msg, exception, stackTrace);
    _app.debug(msg, exception, stackTrace);
  }

  @override
  void error(dynamic msg, [Object? exception, StackTrace? stackTrace]) {
    super.error(msg, exception, stackTrace);
    _app.error(msg, exception, stackTrace);
  }

  @override
  void info(dynamic msg, [Object? exception, StackTrace? stackTrace]) {
    super.info(msg, exception, stackTrace);
    _app.info(msg, exception, stackTrace);
  }

  @override
  void verbose(dynamic msg, [Object? exception, StackTrace? stackTrace]) {
    super.verbose(msg, exception, stackTrace);
    _app.verbose(msg, exception, stackTrace);
  }

  @override
  void warning(dynamic msg, [Object? exception, StackTrace? stackTrace]) {
    super.warning(msg, exception, stackTrace);
    _app.warning(msg, exception, stackTrace);
  }

  @override
  void handle(Object exception, [StackTrace? stackTrace, dynamic msg]) {
    super.handle(exception, stackTrace, msg);
    _app.handle(exception, stackTrace, msg);
  }
}

/// Every line recorded as the code wrote it, with the text of the exceptions handled.
String _written() => [
  for (final e in talker.history) '${e.generateTextMessage()} ${e.exception ?? ''} ${e.error ?? ''}',
].join('\n');

/// Expect the lines recorded to tell each of [what], and none of [held], neither as the code wrote them nor in the
/// log file.
void _expectTold(List<String> what, {required List<String> held}) {
  final written = _written();
  for (final line in what) {
    expect(written, contains(line), reason: written);
  }
  for (final text in [written, _file()]) {
    for (final quoted in held) {
      expect(text, isNot(contains(quoted)), reason: text);
    }
  }
}

/// No exception handled (logged with its own text): what the lines tell is all there is.
void _expectNothingHandled() => expect(
  talker.history.where((e) => e.exception != null || e.error != null).map((e) => e.generateTextMessage()),
  isEmpty,
);

/// Bytes that are no UTF-8: a file of the app damaged on the disk.
final _notUtf8 = Uint8List.fromList([0x7B, 0xC3, 0x28, 0xFF, 0xFE, 0x7D]);

/// A temporary folder for one test, gone after it.
Directory _tmp(String name) {
  final dir = Directory.systemTemp.createTempSync('tsdm_1552_$name');
  addTearDown(() => dir.delete(recursive: true));
  return dir;
}

/// The directories of the platform under [root], answered on the channel of path_provider until the test ends.
void _platformDirectoriesUnder(Directory root) {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  messenger.setMockMethodCallHandler(
    channel,
    (call) async => switch (call.method) {
      'getApplicationSupportDirectory' || 'getApplicationSupportPath' => '${root.path}/support',
      'getTemporaryDirectory' || 'getTemporaryPath' => '${root.path}/tmp',
      _ => null,
    },
  );
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

/// The file dialogs of the platform: a file to import at [picked], a file to export to at [saveTo].
final class _Picker extends FilePicker {
  _Picker({this.picked, this.saveTo, this.saveThrows = false});

  final String? picked;
  final String? saveTo;

  /// Saving fails as the picker of a computer does when it writes the bytes given itself: naming the file.
  final bool saveThrows;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final path = picked;
    if (path == null) return null;
    return FilePickerResult([
      PlatformFile(path: path, name: path.split('/').last, size: File(path).existsSync() ? File(path).lengthSync() : 0),
    ]);
  }

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    if (saveThrows) {
      throw FileSystemException('Cannot open file', saveTo);
    }
    return saveTo;
  }
}

/// Every request fails: nothing here reaches a forum.
/// A device that can not unlock with the system.
final class _NoBiometrics implements BiometricAuthenticator {
  @override
  Future<bool> authenticate(String reason) async => false;

  @override
  Future<bool> isAvailable() async => false;
}

final class _NoForum implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw StateError('unexpected request: ${options.uri}');

  @override
  void close({bool force = false}) {}
}

/// A forum answering every request with [body].
final class _Answer implements HttpClientAdapter {
  _Answer(this.body);

  final String body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    body,
    200,
    headers: {
      Headers.contentTypeHeader: ['text/xml; charset=utf-8'],
    },
  );

  @override
  void close({bool force = false}) {}
}

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);

const _parameters = ReplyParameters(
  fid: '2',
  tid: '9600001',
  postTime: '1700000000',
  formHash: 'XXXXXXXX',
  subject: '',
  viewerUid: 1000,
);

Translations get _tr => LocaleSettings.instance.currentTranslations;

void main() {
  // The app's talker is set once: one recording every line for the whole file, emptied for each test.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    talker = _Recorder();
    await LocaleSettings.setLocale(AppLocale.en);
  });
  setUp(() {
    talker.cleanHistory();
    _lines.clear();
  });

  group('settings of this device that do not parse', () {
    late AppDatabase db;
    late StorageProvider storage;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      storage = StorageProvider(db, {}, {});
    });
    tearDown(() => db.close());

    test('the notifications replies typed in them go to: started over, not the conversations they name', () async {
      await storage.saveString(DirectReplyPins.settingsKey, '{"5":{"k":"1000:m:1001","at":17650000');
      expect(await DirectReplyPins(storage).holds(5, '1000:m:1001'), isFalse);
      _expectTold(['direct reply: pinned notices unreadable, started over: FormatException: '], held: ['m:1001']);
    });

    test('what the account watches in the forums: started over, not the keywords nor the authors found', () async {
      await storage.saveString(StorageProvider.forumWatchKey(1000), '{"forums":[2],"keywords":["Keyword-1e2f"');
      await storage.saveString(StorageProvider.forumWatchStateKey(1000), '{"alerts":[{"author":"Bob-7c6d"');
      final store = ForumWatchStore(storage);
      addTearDown(store.dispose);
      expect((await store.loadConfig(1000)).toJson(), (await ForumWatchStore(storage).loadConfig(36)).toJson());
      expect((await store.loadState(1000)).alerts, isEmpty);
      _expectTold(
        ['forum watch row not readable, starting over: FormatException: '],
        held: ['Keyword-1e2f', 'Bob-7c6d'],
      );
    });

    test('the threads the account follows: started over, not their titles', () async {
      await storage.saveString(StorageProvider.followedThreadsKey(1000), '[{"tid":5,"title":"Followed-3c4d');
      expect(await FollowedThreadStore(storage).load(1000), isEmpty);
      _expectTold(['followed threads not readable, starting over: FormatException: '], held: ['Followed-3c4d']);
    });
  });

  group("the editor's own document kept with a draft", () {
    test('cut short, or no document: the text is parsed again, and what it holds is not logged', () {
      for (final (delta, told) in [
        ('[{"insert":"Secret typed words-9d8c', 'FormatException: '),
        // Operations of no kind: what reads them throws an ArgumentError, which prints the type of the operation
        // (`_Map len:1`), not its words; logged by its type alone all the same.
        ('[{"text":"Secret typed words-9d8c"}]', 'ArgumentError'),
      ]) {
        final controller = buildBBCodeEditorController()..loadDraft('[b]Body-0a1b[/b]', parse: true, delta: delta);
        expect(controller.toForumBBCode(), '[b]Body-0a1b[/b]');
        controller.dispose();
        _expectTold(
          [
            'editor: the kept document does not load, the text is parsed again: $told',
          ],
          held: ['Secret typed words-9d8c'],
        );
      }
    });
  });

  group('the reply bar: a draft whose document is cut short', () {
    late AppDatabase db;
    late StorageProvider storage;
    late SettingsRepository settings;
    late LocalDraftStore drafts;

    setUp(() async {
      TsdmAppApi.reset();
      FloodControl.reset();
      EmojiPanel.debugGroups = const [];
      db = AppDatabase(NativeDatabase.memory());
      storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      drafts = LocalDraftStore.memory();
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerSingleton<LocalDraftStore>(drafts)
        ..registerSingleton<RecentEmojiStore>(RecentEmojiStore.memory())
        ..registerFactory<NetClientProvider>(
          () =>
              NetClientProvider.buildNoCookie(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = _NoForum()),
        );
      await settings.init();
    });

    tearDown(() async {
      EmojiPanel.debugGroups = null;
      await getIt.reset();
      await settings.dispose();
      await db.close();
    });

    /// Real time for the stores, then the frames.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
    }

    testWidgets('restored: the editor opens on its text, and what the document holds is not logged', (tester) async {
      tester.view
        ..physicalSize = const Size(420, 900)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      drafts.save(
        1000,
        LocalDraft(
          key: LocalDraftKey.threadReply('9600001'),
          body: 'Body-2b3c',
          delta: '[{"insert":"Secret typed words-9d8c',
          updatedAt: DateTime(2026, 12),
        ),
      );
      await tester.runAsync(() => drafts.pendingWrites);
      final auth = AuthenticationRepository(user: _alice);
      final controller = ReplyBarController();
      final bloc = ReplyBloc(replyRepository: const ReplyRepository())
        ..add(const ReplyParametersUpdated(_parameters))
        ..add(const ReplyThreadClosed(closed: false));
      addTearDown(() async {
        await bloc.close();
        await auth.dispose();
      });
      await tester.pumpWidget(
        RepositoryProvider<AuthenticationRepository>.value(
          value: auth,
          child: RepositoryProvider<ReplyRepository>(
            create: (_) => const ReplyRepository(),
            child: BlocProvider<ReplyBloc>.value(
              value: bloc,
              child: TranslationProvider(
                child: MaterialApp(
                  scaffoldMessengerKey: snackbarKey,
                  home: Scaffold(
                    resizeToAvoidBottomInset: false,
                    body: const Center(child: Text('thread page')),
                    bottomNavigationBar: ReplyBar(controller: controller, replyType: ReplyTypes.thread),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
      await settle(tester);

      expect(controller.showingEditor, isTrue);
      expect(tester.widget<RichEditor>(find.byType(RichEditor)).controller.toForumBBCode(), 'Body-2b3c');
      _expectTold(
        [
          'reply bar: the kept document does not load, the text is parsed again: FormatException: ',
        ],
        held: ['Secret typed words-9d8c'],
      );

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => drafts.pendingWrites);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('files of this device that do not read', () {
    PreparedCustomEmoji prepared(Uint8List bytes) => PreparedCustomEmoji(bytes: bytes, ext: 'png', sha256: 'a' * 64);

    test('custom emoji packs cut short: set aside, logged by name, not the packs nor the accounts listed', () async {
      final tmp = _tmp('packs_');
      final dir = Directory('${tmp.path}/emoji_packs')..createSync();
      File('${dir.path}/packs.json').writeAsStringSync('{"v":1,"packs":[{"id":"p1","name":"MyPack-9a8b","emojis":[');
      File('${dir.path}/uploads.json').writeAsStringSync('{"v":1,"accounts":{"1001":{"');
      final store = CustomEmojiStore(directory: () async => dir, prepare: (bytes) async => prepared(bytes));
      await store.load();
      expect(store.packs.value, isEmpty);
      _expectTold(
        [
          'custom emoji packs: packs.json unreadable: FormatException: ',
          'custom emoji packs: uploads.json unreadable: FormatException: ',
        ],
        held: [tmp.path, 'MyPack-9a8b', '1001'],
      );
      expect(
        dir.listSync().map((e) => e.uri.pathSegments.lastWhere((s) => s.isNotEmpty).split('.bad-').first).toSet(),
        {'packs.json', 'uploads.json'},
        reason: 'both set aside',
      );
    });

    test('custom emoji images the disk refuses (read, saved, the list written): the error, not the paths', () async {
      final tmp = _tmp('images_');
      final dir = Directory('${tmp.path}/emoji_packs')..createSync();
      // Where the images go is a file, and so is the folder the list is written through.
      File('${dir.path}/images').writeAsStringSync('');
      final store = CustomEmojiStore(directory: () async => dir, prepare: (bytes) async => prepared(bytes));
      final pack = await store.createPack('Pack');
      await store.pendingWrites;
      Directory('${dir.path}/packs.json.tmp').createSync();
      final added = await store.addImages(pack.id, [
        () => File('${tmp.path}/Pictures/Alice-missing.png').readAsBytes(),
        () async => Uint8List.fromList([1, 2, 3]),
      ]);
      expect(added, 0);
      await store.renamePack(pack.id, 'Renamed');
      await store.pendingWrites;
      _expectTold(
        [
          'custom emoji packs: image unreadable: FileSystemException: Cannot open file (OS Error: ',
          'custom emoji packs: image not saved: FileSystemException: ',
          'custom emoji packs: packs.json not written: FileSystemException: ',
        ],
        held: [tmp.path, 'Alice-missing'],
      );
    });

    test('the app lock: no lock (counted as locked without unlocking), not its path nor its salt', () async {
      final tmp = _tmp('lock_');
      final file = File('${tmp.path}/app_lock/app_lock.json')
        ..createSync(recursive: true)
        ..writeAsBytesSync(_notUtf8);
      final store = AppLockStore(file: () async => file);
      expect((await store.load()).enabled, isFalse);
      expect(await store.lockedFailClosed(), isTrue);
      file.writeAsStringSync('{"v":1,"enabled":true,"salt":"Salt-6a7b');
      expect((await store.load()).enabled, isFalse);
      expect(await store.lockedFailClosed(), isTrue);
      _expectTold(
        [
          "app lock: file unreadable, no lock: FileSystemException: Failed to decode data using encoding 'utf-8'",
          "app lock: file unreadable, counted as locked: FileSystemException: Failed to decode data using encoding 'utf-8'",
          'app lock: file unreadable, no lock: FormatException: ',
          'app lock: file unreadable, counted as locked: FormatException: ',
        ],
        held: [tmp.path, 'Salt-6a7b'],
      );
    });

    test('the app lock not saved: the error alone, not the path of its file', () async {
      final tmp = _tmp('lock_save_');
      // The folder of its file is a file.
      File('${tmp.path}/Alice-lock').writeAsStringSync('');
      final cubit = AppLockCubit(
        config: const AppLockConfig(),
        store: AppLockStore(file: () async => File('${tmp.path}/Alice-lock/app_lock.json')),
        biometrics: _NoBiometrics(),
      );
      addTearDown(cubit.close);
      await cubit.setTiming(AppLockTiming.values.last);
      await cubit.pendingWrites;
      _expectTold(['app lock: failed to save: FileSystemException: '], held: [tmp.path, 'Alice-lock']);
    });

    testWidgets('custom emoji packs imported from a file that does not read, exported where it can not be written: '
        'told without the paths', (tester) async {
      final tmp = _tmp('packs_port_');
      final dir = Directory('${tmp.path}/emoji_packs')..createSync();
      File('${dir.path}/packs.json').writeAsStringSync('{"v":1,"packs":[{"id":"p1","name":"Pack","emojis":[]}]}');
      final store = CustomEmojiStore(directory: () async => dir, prepare: (bytes) async => prepared(bytes));
      getIt.registerSingleton<CustomEmojiStore>(store);
      addTearDown(getIt.reset);
      await tester.runAsync(store.load);
      expect(store.packs.value, hasLength(1));
      await tester.pumpWidget(TranslationProvider(child: const MaterialApp(home: CustomEmojiPacksPage())));
      await tester.pumpAndSettle();
      Future<void> tap(String key) async {
        await tester.tap(find.byKey(ValueKey(key)));
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pumpAndSettle(const Duration(seconds: 5));
      }

      FilePicker.platform = _Picker(picked: '${tmp.path}/Alice-gone/packs.zip');
      await tap('custom-emoji-import');
      FilePicker.platform = _Picker(saveTo: '${tmp.path}/Alice-gone/packs.zip', saveThrows: !isDesktop);
      await tap('custom-emoji-export');
      expect(tester.takeException(), isNull);
      _expectTold(
        [
          'failed to import custom emoji packs: FileSystemException: ',
          'failed to export custom emoji packs: FileSystemException: ',
        ],
        held: [tmp.path, 'Alice-gone'],
      );
      _expectNothingHandled();
    });

    test('the recent emojis: unreadable, then not saved: the error alone, nothing handled with the path', () async {
      final tmp = _tmp('recent_');
      final damaged = File('${tmp.path}/a/recent_emojis.json')
        ..createSync(recursive: true)
        ..writeAsBytesSync(_notUtf8);
      await RecentEmojiStore(file: () async => damaged).load();
      // The temporary file it is written through is a folder.
      Directory('${tmp.path}/b/recent_emojis.json.tmp').createSync(recursive: true);
      final store = RecentEmojiStore(file: () async => File('${tmp.path}/b/recent_emojis.json'))..use('{:12_865:}');
      await store.pendingWrites;
      _expectTold(
        [
          "recent emojis: file unreadable: FileSystemException: Failed to decode data using encoding 'utf-8'",
          'recent emojis: failed to save: FileSystemException: Cannot open file (OS Error: ',
        ],
        held: [tmp.path],
      );
      _expectNothingHandled();
    });

    test('a picture whose copy can not be written: refused, the error logged without the paths', () async {
      final tmp = _tmp('upload_');
      _platformDirectoriesUnder(tmp);
      // Where the copies go is a file.
      File('${tmp.path}/tmp/image_upload').createSync(recursive: true);
      // A PNG under a name the forum does not take: a copy goes up.
      final picture = File('${tmp.path}/Pictures/Alice-photo.webp')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0]);
      final upload = AttachmentUpload(
        url: Uri.parse('https://example.com/misc.php?mod=swfupload'),
        uid: 1000,
        hash: 'XXXXXXXX',
        maxKb: null,
        image: true,
        imageExts: const ['png'],
      );
      final batch = await uploadImagePaths([picture.path])(upload);
      expect(batch.files, isEmpty);
      expect(batch.refused, ['Alice-photo.webp']);
      _expectTold(['failed to prepare a picture: FileSystemException: '], held: [tmp.path]);
      _expectNothingHandled();
    });

    test("the database's file: logged by its place in the support directory, not its path", () async {
      final tmp = _tmp('db_');
      _platformDirectoriesUnder(tmp);
      final file = await databaseFile;
      expect(file.path, '${tmp.path}/support/db/mainV2.db');
      _expectTold(['init database file at db/mainV2.db of the support directory'], held: [tmp.path]);
    });
  });

  group('the toolbar of the editor: a Quill document pasted, imported or exported', () {
    /// The toolbar of an editor holding `before`.
    Future<BBCodeEditorController> pumpToolbar(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = buildBBCodeEditorController(initialText: 'before');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(body: EditorToolbar(bbcodeController: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return controller;
    }

    /// Open the import and export sheet and tap [action].
    Future<void> port(WidgetTester tester, String action) async {
      await tester.tap(find.byIcon(Icons.import_export_outlined));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(action));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
    }

    void clipboard(WidgetTester tester, String text) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData' ? <String, dynamic>{'text': text} : null,
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    }

    testWidgets('pasted without the version around it (a list of operations): the document pasted', (tester) async {
      final controller = await pumpToolbar(tester);
      clipboard(
        tester,
        jsonEncode([
          {'insert': 'hello'},
          {
            'insert': ' world',
            'attributes': {'bold': true},
          },
          {'insert': '\n'},
        ]),
      );
      await port(tester, _tr.postEditPage.portation.pasteQuillDelta);
      expect(controller.document.toPlainText(), 'hello world\n');
      expect(controller.toForumBBCode(), 'hello[b] world[/b]');
      expect(find.text(_tr.postEditPage.portation.pasteQuillDelta), findsNothing, reason: 'the sheet closed');
      expect(tester.takeException(), isNull);
    });

    testWidgets('pasted text that is no document: told without the text, the editor as it was', (tester) async {
      final controller = await pumpToolbar(tester);
      for (final (text, told) in [
        ('Copied words-8f9a {', 'failed to paste quill delta: FormatException: '),
        // A list of no operations, a map of no document: told by the type of the error alone, the editor as it was.
        ('[1, "Copied words-8f9a"]', 'failed to paste quill delta: '),
        ('{"operations": "Copied words-8f9a"}', 'failed to paste quill delta: _ChainedMapperException'),
      ]) {
        clipboard(tester, text);
        await port(tester, _tr.postEditPage.portation.pasteQuillDelta);
        expect(tester.takeException(), isNull, reason: text);
        expect(controller.document.toPlainText(), 'before\n', reason: text);
        _expectTold([told], held: ['Copied words-8f9a']);
        _expectNothingHandled();
        // The sheet stays open: closed for the next one.
        expect(find.text(_tr.postEditPage.portation.pasteQuillDelta), findsOneWidget, reason: text);
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pumpAndSettle();
        talker.cleanHistory();
        _lines.clear();
      }
    });

    testWidgets('imported from a file that is no UTF-8: told without its path, nothing left uncaught', (tester) async {
      final tmp = _tmp('import_');
      final file = File('${tmp.path}/Alice-notes.txt')..writeAsBytesSync(_notUtf8);
      FilePicker.platform = _Picker(picked: file.path);
      final controller = await pumpToolbar(tester);
      await port(tester, _tr.postEditPage.portation.importBBCode);
      expect(tester.takeException(), isNull);
      expect(controller.document.toPlainText(), 'before\n');
      _expectTold(
        [
          "editor: the file picked can not be read: FileSystemException: Failed to decode data using encoding 'utf-8'",
        ],
        held: [tmp.path, 'Alice-notes'],
      );
    });

    testWidgets('a Quill document imported that does not parse: told without the start of the file', (tester) async {
      final tmp = _tmp('import_delta_');
      final file = File('${tmp.path}/quilldata.json')..writeAsStringSync('[{"insert":"Secret file words-5a6b');
      FilePicker.platform = _Picker(picked: file.path);
      final controller = await pumpToolbar(tester);
      await port(tester, _tr.postEditPage.portation.importQuillDelta);
      expect(tester.takeException(), isNull);
      expect(controller.document.toPlainText(), 'before\n');
      _expectTold(['failed to import quill delta: FormatException: '], held: ['Secret file words-5a6b']);
    });

    testWidgets('exported to a file that can not be written: told without its path, nothing left uncaught', (
      tester,
    ) async {
      final tmp = _tmp('export_');
      FilePicker.platform = _Picker(saveTo: '${tmp.path}/Alice-gone/post.txt');
      await pumpToolbar(tester);
      await port(tester, _tr.postEditPage.portation.exportBBCode);
      expect(tester.takeException(), isNull);
      _expectTold(
        [
          'editor: the file chosen can not be written: FileSystemException: Cannot open file (OS Error: ',
        ],
        held: [tmp.path, 'Alice-gone'],
      );
    });
    testWidgets('exported where the picker of a computer writes the file itself and fails: told without its path', (
      tester,
    ) async {
      final tmp = _tmp('export_picker_');
      FilePicker.platform = _Picker(saveTo: '${tmp.path}/Alice-gone/post.txt', saveThrows: true);
      await pumpToolbar(tester);
      await port(tester, _tr.postEditPage.portation.exportBBCode);
      expect(tester.takeException(), isNull);
      _expectTold(
        ['editor: the file chosen can not be written: FileSystemException: Cannot open file'],
        held: [tmp.path, 'Alice-gone'],
      );
    });
  });

  group('backups, exports, the update of Windows and a page of the account', () {
    /// A database of the app at [path], as the app writes it.
    Future<File> appDatabase(String path) async {
      final file = File(path)..parent.createSync(recursive: true);
      final db = AppDatabase(NativeDatabase(file));
      await StorageProvider(db, {}, {}).saveString('note', 'kept');
      await db.close();
      return file;
    }

    test('a backup that can not be copied to import: refused, told without the paths', () async {
      final tmp = _tmp('backup_copy_');
      await expectLater(
        const BackupRepository().replaceDatabase(
          target: File('${tmp.path}/Alice-data/mainV2.db'),
          source: File('${tmp.path}/Alice-gone/backup.db'),
          currentSchemaVersion: 1,
        ),
        throwsA(
          isA<BackupInvalidException>().having((e) => e.validation.detail, 'detail', isNot(contains(tmp.path))),
        ),
      );
      _expectTold(
        ['refuse to import backup: BackupValidation.failed(BackupProblem.unreadable, FileSystemException: '],
        held: [tmp.path, 'Alice-data', 'Alice-gone'],
      );
    });

    test('the database that can not be kept aside to import a backup: left in place, told without the paths', () async {
      final tmp = _tmp('backup_replace_');
      final target = await appDatabase('${tmp.path}/Alice-data/mainV2.db');
      final source = await appDatabase('${tmp.path}/Alice-data/other.db');
      // The copy of the database kept until the import is verified: a folder stands where it goes.
      Directory('${target.path}${BackupRepository.backupSuffix}').createSync();
      final schemaVersion = AppDatabase(NativeDatabase.memory()).schemaVersion;
      await expectLater(
        const BackupRepository().replaceDatabase(target: target, source: source, currentSchemaVersion: schemaVersion),
        throwsA(
          isA<BackupReplaceException>()
              .having((e) => e.restored, 'restored', isTrue)
              .having((e) => e.reason, 'reason', isNot(contains(tmp.path))),
        ),
      );
      _expectTold(['failed to replace database: FileSystemException: '], held: [tmp.path, 'Alice-data']);
    });

    test('the settings of the WebDAV backup that do not parse: started over, not the address nor the user', () async {
      final tmp = _tmp('webdav_');
      final dir = Directory('${tmp.path}/Alice-webdav')..createSync();
      File(
        '${dir.path}/config.json',
      ).writeAsStringSync('{"url":"https://example.com/dav/Alice-1a2b","user":"Alice-1a2b"');
      await WebdavBackupStore(dir).readConfig();
      _expectTold(['webdav: can not read config.json: FormatException: '], held: ['Alice-1a2b', tmp.path]);
    });

    test('the log of the last update of Windows: copied without the folders it names', () async {
      final tmp = _tmp('update_');
      final updates = Directory('${tmp.path}/Alice-updates')..createSync();
      final app = '${tmp.path}/Alice-app';
      File('${updates.path}/${WindowsUpdateInstaller.startedMarkerName}').writeAsStringSync('nonce');
      File('${updates.path}/${WindowsUpdateInstaller.logName}').writeAsStringSync(
        "2026-12-15T10:00:00 install failed: Access to the path '$app/flutter_windows.dll' is denied.\n"
        '2026-12-15T10:00:01 restore incomplete, the previous files are in ${updates.path}/backup-125-1\n',
      );
      await WindowsUpdateInstaller(
        updateDirectory: updates.path,
        executable: '$app/tsdm_client.exe',
      ).reportLastAttempt();
      _expectTold(
        [
          "install failed: Access to the path '<app>/flutter_windows.dll' is denied.",
          'restore incomplete, the previous files are in <updates>/backup-125-1',
        ],
        held: [tmp.path, 'Alice-updates', 'Alice-app'],
      );
    });

    testWidgets('an export of a thread or of the log saved where it can not be written: told without the path', (
      tester,
    ) async {
      final tmp = _tmp('export_');
      late BuildContext context;
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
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
      // The picker of a computer answers the path; the app writes the file (on a phone the picker writes it).
      FilePicker.platform = _Picker(saveTo: '${tmp.path}/Alice-gone/export.txt', saveThrows: !isDesktop);
      await tester.runAsync(
        () => writeExportFile(
          context,
          Uint8List.fromList(utf8.encode('Body-4d5e')),
          fileName: 'export.txt',
          mimeType: 'text/plain',
          share: false,
        ),
      );
      await tester.runAsync(() => exportCurrentLog(context));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      _expectTold(
        [
          'failed to export a thread: FileSystemException: ',
          'failed to export diagnostics: FileSystemException: ',
        ],
        held: [tmp.path, 'Alice-gone'],
      );
      _expectNothingHandled();
    });

    test("a refusal to switch the group that tells no reason: not the account's page in the log", () async {
      getIt
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerFactory<NetClientProvider>(
          () => NetClientProvider.buildNoCookie(
            dio: Dio(BaseOptions(baseUrl: baseUrl))
              ..httpClientAdapter = _Answer(
                '<?xml version="1.0" encoding="utf-8"?>\n'
                '<root><![CDATA[<div class="info">Group-of-Alice-5e6f, uid 1000</div>]]></root>',
              ),
          ),
        );
      addTearDown(getIt.reset);
      TsdmAppApi.reset();
      final result = await SwitchUserGroupRepository().submitSwitchRequest(3, 'XXXXXXXX').run();
      expect(result.isLeft(), isTrue);
      _expectTold(
        ['failed to parse the error message: a body of '],
        held: ['Group-of-Alice-5e6f', 'class="info"'],
      );
    });
  });

  group('errorWithoutQuote', () {
    test('a PlatformException keeps its code, not its message nor its details', () {
      expect(
        errorWithoutQuote(
          PlatformException(
            code: 'Launch Error',
            message: 'Failed to launch URL: file:///srv/alice/Downloads/a.zip',
            details: '/srv/alice/Downloads/a.zip',
          ),
        ),
        'PlatformException(Launch Error)',
      );
    });

    test(
      'a SqliteException keeps its code, what sqlite did and the text of the code, not its message nor statement',
      () {
        final told = errorWithoutQuote(
          SqliteException(
            1,
            'unable to open database: /srv/alice/db/mainV2.db',
            'SQL logic error (code 1)',
            'ATTACH DATABASE ? AS src',
            ['file:///srv/alice/db/mainV2.db?mode=ro'],
            'executing',
          ),
        );
        expect(told, 'SqliteException(1) while executing: SQL logic error (code 1)');
      },
    );
  });

  group('warnWithoutQuote', () {
    test('a failure of the device is told without its path', () {
      warnWithoutQuote(
        'failed to export diagnostics',
        const FileSystemException('Cannot open file', '/srv/alice/diagnostics.txt'),
        StackTrace.current,
      );
      _expectTold(['failed to export diagnostics: FileSystemException: Cannot open file'], held: ['/srv/alice']);
      _expectNothingHandled();
    });

    test('a fault of the app is handled whole, with its message and stack', () {
      warnWithoutQuote('import font failed', StateError('no font family chosen'), StackTrace.current);
      final handled = talker.history.where((e) => e.exception != null || e.error != null).toList();
      expect(handled, hasLength(1));
      expect(_written(), contains('no font family chosen'));
      expect(handled.single.stackTrace, isNotNull);
    });

    test('the description given is used for what is no fault of the app', () {
      warnWithoutQuote(
        'webdav: listing backups failed',
        Exception('HTTP 503'),
        StackTrace.current,
        describe: (e) => 'told',
      );
      _expectTold(['webdav: listing backups failed: told'], held: ['HTTP 503']);
    });
  });
}
