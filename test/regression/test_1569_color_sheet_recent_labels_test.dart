/// The color picker sheet of the editor: each recently used custom color names itself by its color code, on hover and
/// to a screen reader, as the preset colors do; a swatch alone says nothing.
///
/// No network: only the settings in a memory database.
library;

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/editor/widgets/color_bottom_sheet.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';

void main() {
  late AppDatabase db;
  late SettingsRepository settingsRepository;
  late SettingsBloc settings;

  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settingsRepository = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settingsRepository);
    await settingsRepository.init();
    await settingsRepository.setValue(SettingsKeys.editorRecentUsedCustomColors, [0xFFFF8C00, 0xFF14D084]);
    settings = SettingsBloc(settingsRepository: settingsRepository, fragmentsRepository: FragmentsRepository());
  });

  tearDown(() async {
    await settings.close();
    await getIt.reset();
    await settingsRepository.dispose();
    await db.close();
  });

  testWidgets('a recent custom color tells its color code', (tester) async {
    await tester.pumpWidget(
      BlocProvider.value(
        value: settings,
        child: TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => unawaited(showColorPicker(context, null, PickerType.foreground)),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final tr = LocaleSettings.instance.currentTranslations.colorPickerDialog.tabs.custom;
    await tester.tap(find.text(tr.title));
    await tester.pumpAndSettle();
    expect(find.text(tr.recentColor), findsOneWidget);

    for (final code in ['#FF8C00', '#14D084']) {
      final tip = find.byTooltip(code);
      expect(tip, findsOneWidget, reason: code);
      final swatch = find.descendant(of: tip, matching: find.byType(InkWell));
      expect(
        tester.getSemantics(swatch),
        isSemantics(tooltip: code, hasTapAction: true),
      );
    }
  });
}
