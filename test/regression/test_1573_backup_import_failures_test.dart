// Importing a backup from the settings page, when it fails in a way the flow did not expect:
//
// * The import copy cannot be prepared (a sqlite error, as on a full disk while it is vacuumed): the flow stopped
//   without a word, the storage already closed, and the app stayed open with every database screen failing. The
//   user is now told the data was not replaced, then the app ends as after any import.
// * The account logins of the backup cannot be read (a salt stored as text by another tool): the flow stopped
//   without a word after the password. It is now told as unreadable and the import goes on without the accounts.
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/backup_repository.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/settings/view/settings_page.dart';
import 'package:tsdm_client/features/theme/cubit/theme_cubit.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';

final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

final class _Picker extends FilePicker {
  _Picker(this.picked);

  final String picked;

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
  }) async => FilePickerResult([
    PlatformFile(path: picked, name: picked.split('/').last, size: File(picked).lengthSync()),
  ]);
}

Future<void> _settle(WidgetTester tester, {int rounds = 6}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  late Directory tmp;
  late AppDatabase db;
  late SettingsBloc bloc;
  late ThemeCubit theme;
  late int exits;
  final tr = t.settingsPage.advancedSection.importData;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    // The exporting device and the app's own database.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async {
    await LocaleSettings.setLocale(AppLocale.en);
    tmp = Directory.systemTemp.createTempSync('tsdm_backup_import_');
    Directory('${tmp.path}/support/db').createSync(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => switch (call.method) {
        'getApplicationSupportPath' || 'getApplicationSupportDirectory' => '${tmp.path}/support',
        'getApplicationCachePath' || 'getApplicationCacheDirectory' => '${tmp.path}/cache',
        'getTemporaryPath' || 'getTemporaryDirectory' => '${tmp.path}/tmp',
        _ => null,
      },
    );
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    final settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<AppDatabase>(db)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineAdapter())),
      );
    await settings.init();
    bloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
    theme = ThemeCubit();
    exits = 0;
    exitAfterImport = () async => exits++;
  });

  tearDown(() async {
    exitAfterImport = () async => throw StateError('no import running');
    await bloc.close();
    await theme.close();
    await getIt.reset();
    await db.close();
    tmp.deleteSync(recursive: true);
  });

  /// A backup exported from a device where Alice is logged in, changed by [tamper].
  Future<File> backup({required void Function(Database db) tamper, String? password}) async {
    final source = File('${tmp.path}/device.db');
    final device = AppDatabase(NativeDatabase(source));
    await StorageProvider(device, {}, {}).saveCookie(
      username: 'Alice',
      uid: 1000,
      cookie: {'Ystv_2132_auth': 'alice-auth-token'},
    );
    final bytes = await const BackupRepository(kdfIterations: 1000).exportSanitized(source, secretsPassword: password);
    await device.close();
    final file = File('${tmp.path}/backup.db')..writeAsBytesSync(bytes);
    final opened = sqlite3.open(file.path);
    try {
      tamper(opened);
    } finally {
      opened.dispose();
    }
    return file;
  }

  /// The settings page, its import row tapped and the first question answered, [file] picked.
  Future<void> startImport(WidgetTester tester, File file) async {
    FilePicker.platform = _Picker(file.path);
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: ScreenPaths.settings.path,
      routes: [GoRoute(path: ScreenPaths.settings.path, builder: (_, _) => const SettingsPage())],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: bloc),
          BlocProvider<ThemeCubit>.value(value: theme),
        ],
        child: TranslationProvider(
          child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
        ),
      ),
    );
    await _settle(tester);
    final row = find.byKey(const ValueKey('settings-import-data'));
    await tester.ensureVisible(row);
    await _settle(tester, rounds: 2);
    await tester.tap(row);
    await _settle(tester);
    expect(find.text(tr.tip), findsOneWidget);
    await tester.tap(find.text(t.general.ok).last);
    await _settle(tester);
  }

  testWidgets('a sqlite error while preparing the import copy is told, then the app ends', (tester) async {
    // A column the import empties that may not be empty: emptying it is refused by sqlite, not a file error.
    final file = await tester.runAsync(
      () => backup(
        tamper: (db) => db
          ..execute('DROP TABLE cookie')
          ..execute('CREATE TABLE cookie (uid INTEGER PRIMARY KEY, username TEXT, password TEXT NOT NULL)')
          ..execute("INSERT INTO cookie VALUES (1000, 'Alice', 'x')"),
      ),
    );
    await startImport(tester, file!);

    // The second question: replace the data.
    expect(find.text(tr.tip), findsOneWidget);
    await tester.tap(find.text(t.general.ok).last);
    await _settle(tester, rounds: 10);

    expect(find.text(tr.notReplaced), findsOneWidget, reason: 'told, not silent');
    expect(exits, 0, reason: 'once the user read it');
    await tester.tap(find.text(t.general.ok).last);
    await _settle(tester);
    expect(exits, 1, reason: 'the storage is closed: the app ends as after any import');
    expect(File('${tmp.path}/support/db/mainV2.db').existsSync(), isFalse, reason: 'nothing installed');
  });

  testWidgets('account logins that cannot be read are told, and the import goes on without them', (tester) async {
    final file = await tester.runAsync(
      () => backup(password: 'correct horse', tamper: (db) => db.execute("UPDATE backup_secrets SET salt = 'text'")),
    );
    await startImport(tester, file!);

    expect(find.text(tr.unlock.title), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'correct horse');
    await tester.tap(find.text(tr.unlock.restore));
    await _settle(tester, rounds: 10);

    expect(find.text(tr.unlock.unsupported), findsOneWidget, reason: 'told, not silent');
    expect(find.text(tr.tip), findsOneWidget, reason: 'the import goes on, without the accounts');
    await tester.tap(find.text(t.general.cancel).last);
    await _settle(tester);
    expect(exits, 0, reason: 'cancelled before anything was touched');
  });
}
