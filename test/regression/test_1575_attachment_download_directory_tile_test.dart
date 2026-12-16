/// The row of the settings choosing the folder of the attachment downloads (Windows, Linux): the button going back to
/// the default folder is named for screen readers and on hover; a folder picker that cannot open (no zenity, kdialog or
/// qarma on a minimal Linux desktop) is told on a bar and logged without the path its error may name.
library;

import 'dart:io';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/attachment_download/widgets/attachment_download_directory_tile.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';

/// A picker that cannot open its dialog: the error names a path, as the one of a missing program does.
final class _BrokenPicker extends FilePicker {
  int asked = 0;

  @override
  Future<String?> getDirectoryPath({String? dialogTitle, bool lockParentWindow = false, String? initialDirectory}) {
    asked++;
    throw const ProcessException('/opt/Alice/bin/zenity', ['--file-selection'], 'not found', 2);
  }
}

void main() {
  late AppDatabase db;
  late SettingsRepository settingsRepository;
  late SettingsBloc settings;
  late Directory chosen;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(useConsoleLogs: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settingsRepository = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settingsRepository);
    await settingsRepository.init();
    chosen = Directory.systemTemp.createTempSync('tsdm_1575_Alice');
    await settingsRepository.setValue(SettingsKeys.attachmentDownloadDirectory, chosen.path);
    settings = SettingsBloc(settingsRepository: settingsRepository, fragmentsRepository: FragmentsRepository());
  });

  tearDown(() async {
    await settings.close();
    await getIt.reset();
    await settingsRepository.dispose();
    await db.close();
    if (chosen.existsSync()) {
      chosen.deleteSync(recursive: true);
    }
    talker.cleanHistory();
  });

  Future<void> pumpTile(WidgetTester tester) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: BlocProvider.value(
          value: settings,
          child: MaterialApp(
            scaffoldMessengerKey: snackbarKey,
            home: const Scaffold(body: AttachmentDownloadDirectoryTile()),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('the button going back to the default folder is named', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpTile(tester);
    final label = t.attachmentDownload.restoreDefaultDirectory;

    expect(find.byTooltip(label), findsOneWidget);
    expect(tester.getSemantics(find.byIcon(Icons.restart_alt)), isSemantics(tooltip: label, isButton: true));

    await tester.tap(find.byIcon(Icons.restart_alt));
    // The setting is written on the real event loop.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(settings.state.settingsMap.attachmentDownloadDirectory, isEmpty);
    semantics.dispose();
  });

  testWidgets('a folder picker that cannot open is told, logged without the path', (tester) async {
    final picker = _BrokenPicker();
    FilePicker.platform = picker;
    await pumpTile(tester);

    await tester.tap(find.byKey(const ValueKey('settings-attachment-download-directory')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));

    expect(picker.asked, 1);
    expect(tester.takeException(), isNull);
    expect(find.text(t.attachmentDownload.pickDirectoryFailed).hitTestable(), findsOneWidget);
    expect(settings.state.settingsMap.attachmentDownloadDirectory, chosen.path, reason: 'the folder stays');
    final logged = talker.history.map((e) => e.generateTextMessage()).join('\n');
    expect(logged, contains('folder picker'));
    expect(logged, isNot(contains('Alice')));
  });
}
