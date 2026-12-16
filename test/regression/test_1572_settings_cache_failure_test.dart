// A clear or a calculation of the cache that throws (a log file locked by another program on Windows, a full disk):
// the log file stays open for the rest of the run, and the clear cache sheet tells the failure instead of spinning for
// ever.
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/offline_thread/repository/offline_thread_repository.dart';
import 'package:tsdm_client/features/settings/bloc/settings_cache_bloc.dart';
import 'package:tsdm_client/features/settings/models/models.dart';
import 'package:tsdm_client/features/settings/repositories/settings_cache_repository.dart';
import 'package:tsdm_client/features/settings/widgets/clear_cache_bottom_sheet.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/utils/logger.dart';

/// The log directory, whose only file cannot be deleted.
final class _LockedLogDir implements Directory {
  _LockedLogDir(this._real);

  final Directory _real;

  @override
  String get path => _real.path;

  @override
  bool existsSync() => true;

  @override
  List<FileSystemEntity> listSync({bool recursive = false, bool followLinks = true}) => [_LockedFile('$path/locked')];

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

final class _LockedFile implements File {
  _LockedFile(this.path);

  @override
  final String path;

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async =>
      throw FileSystemException('Cannot delete file', path, const OSError('in use by another program', 32));

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

final class _LockedLogs extends IOOverrides {
  _LockedLogs(this.logPath);

  final String logPath;

  @override
  Directory createDirectory(String path) =>
      path == logPath ? _LockedLogDir(super.createDirectory(path)) : super.createDirectory(path);
}

/// Saved pages whose size or clear throws.
final class _BrokenOffline extends OfflineThreadRepository {
  bool sizeFails = false;
  bool clearFails = false;

  @override
  Future<int> size() async => sizeFails ? throw StateError('database closed') : 0;

  @override
  Future<void> clear() async {
    if (clearFails) {
      throw const FileSystemException('database or disk is full');
    }
  }
}

/// A repository whose every call throws.
final class _ThrowingRepository implements SettingsCacheRepository {
  int calculated = 0;

  @override
  Future<CacheStorageInfo> calculateCache() async {
    calculated++;
    throw const FileSystemException('Cannot list directory');
  }

  @override
  Future<void> clearCache(CacheClearInfo clearInfo) async => throw const FileSystemException('Cannot delete file');
}

final class _OfflineImages implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

Future<void> _settle(WidgetTester tester, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late Directory tmp;

  setUpAll(() async {
    tmp = Directory.systemTemp.createTempSync('tsdm_cache_failure_');
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => switch (call.method) {
        'getApplicationCachePath' || 'getApplicationCacheDirectory' => '${tmp.path}/cache',
        'getApplicationSupportPath' || 'getApplicationSupportDirectory' => '${tmp.path}/support',
        _ => null,
      },
    );
    Directory('${tmp.path}/support').createSync(recursive: true);
    await initLogger();
    await initCache();
    await LocaleSettings.setLocale(AppLocale.en);
    getIt
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineImages())),
      );
  });

  tearDownAll(() => tmp.delete(recursive: true));

  test('a log file that cannot be deleted leaves the log file open', () async {
    final logDir = await getLogDir();
    const clearInfo = CacheClearInfo(clearImage: false, clearEmoji: false, clearLog: true);
    await expectLater(
      IOOverrides.runWithIOOverrides(
        () => const SettingsCacheRepository().clearCache(clearInfo),
        _LockedLogs(logDir.path),
      ),
      throwsA(isA<FileSystemException>()),
    );

    talker.info('logged after the failed clear');
    await flushLogSink();
    final logs = logDir.listSync().whereType<File>().map((f) => f.readAsStringSync()).join();
    expect(logs, contains('logged after the failed clear'), reason: 'the rest of the run still reaches the log file');
  });

  group('bloc', () {
    test('a calculation that throws ends failed, without sizes', () async {
      final repository = _ThrowingRepository();
      final bloc = SettingsCacheBloc(cacheRepository: repository)..add(SettingsCacheCalculateRequested());
      addTearDown(bloc.close);
      final state = await bloc.stream.firstWhere((s) => s.status != SettingsCacheStatus.calculating);
      expect(state.status, SettingsCacheStatus.failed);
      expect(state.storageInfo, isNull);
    });

    test('a clear that throws ends failed, not clearing', () async {
      final repository = _ThrowingRepository();
      final bloc = SettingsCacheBloc(cacheRepository: repository)
        ..add(const SettingsCacheClearCacheRequested(CacheClearInfo.defaultCacheClearInfo));
      addTearDown(bloc.close);
      final state = await bloc.stream.firstWhere(
        (s) => s.status != SettingsCacheStatus.clearing && s.status != SettingsCacheStatus.calculating,
      );
      expect(state.status, SettingsCacheStatus.failed);
      expect(repository.calculated, 1, reason: 'the sizes are calculated again: part of the cache may be gone');
    });
  });

  group('sheet', () {
    late _BrokenOffline offline;

    setUp(() {
      offline = _BrokenOffline();
      getIt.registerSingleton<OfflineThreadRepository>(offline);
    });

    tearDown(() => getIt.unregister<OfflineThreadRepository>());

    Future<void> pumpSheet(WidgetTester tester) async {
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async => showClearCacheBottomSheet(context: context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
        ),
      );
      await tester.tap(find.text('open'));
      await _settle(tester);
    }

    testWidgets('tells a calculation that failed and calculates again on retry', (tester) async {
      offline.sizeFails = true;
      await pumpSheet(tester);

      final tr = t.settingsPage.storageSection;
      expect(find.text(tr.calculateFailed), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing, reason: 'no spinner left for ever');

      offline.sizeFails = false;
      await tester.tap(find.text(t.general.retry));
      await _settle(tester);
      expect(find.text(tr.calculateFailed), findsNothing);
      expect(find.byKey(const ValueKey('clear-cache-offline-threads')), findsOneWidget);
    });

    testWidgets('tells a clear that failed and lets the user try again', (tester) async {
      offline.clearFails = true;
      await pumpSheet(tester);

      final tr = t.settingsPage.storageSection;
      // Only the saved pages, whose clear throws.
      await tester.tap(find.text(tr.images));
      await _settle(tester, rounds: 2);
      await tester.tap(find.byKey(const ValueKey('clear-cache-offline-threads')));
      await _settle(tester, rounds: 2);
      await tester.tap(find.text(t.general.ok));
      await _settle(tester);

      expect(find.text(tr.clearFailed).hitTestable(), findsOneWidget, reason: 'told in the sheet, above it');
      expect(find.text(tr.clearSuccess), findsNothing);
      final ok = tester.widget<ButtonStyleButton>(
        find.ancestor(of: find.text(t.general.ok), matching: find.bySubtype<ButtonStyleButton>()),
      );
      expect(ok.onPressed, isNotNull, reason: 'the user can try again');
    });
  });
}
