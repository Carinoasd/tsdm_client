/// Saving a fast reply template: an edit never loses or overwrites a template, and the member is told once, after the
/// write, whether it was saved.
///
/// 1. the edit page refuses to rename a template onto the name of another one (the name is the key: the other one
///    would be replaced), keeps its own name, and says nothing itself when it closes;
/// 2. a rename is written before the old name is removed: a failed write keeps the template and says so;
/// 3. a successful rename leaves the new name alone and says saved once;
/// 4. a new template from the list page is told saved once.
///
/// Synthetic data only: no network, nothing is sent.
library;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/fp.dart';
import 'package:tsdm_client/features/post/view/fast_reply_edit_template_page.dart';
import 'package:tsdm_client/features/post/view/fast_reply_template_page.dart';
import 'package:tsdm_client/features/post/widgets/fast_reply_template_card.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

/// A storage whose writes of a template fail, as a full disk or a locked database would.
final class _FailingSaveStorage extends StorageProvider {
  _FailingSaveStorage(AppDatabase db) : super(db, {}, {});

  @override
  AsyncVoidEither saveFastReplyTemplate(FastReplyTemplateModel reply) =>
      AsyncEither(() async => left(LoginFormHashNotFoundException()));
}

const _thanks = FastReplyTemplateModel(name: 'thanks', data: 'Thanks, Alice');
const _bump = FastReplyTemplateModel(name: 'bump', data: 'Bump from Bob');

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  late AppDatabase db;
  late SettingsRepository settings;
  late SettingsBloc bloc;

  Future<void> useStorage(StorageProvider storage) async {
    settings = SettingsRepository(storage);
    await settings.init();
    bloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings);
  }

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await getIt.reset();
    await bloc.close();
    await settings.dispose();
    await db.close();
  });

  /// Let the database writes finish: drift answers on real time, not on the fake clock of a test.
  Future<void> settled(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
  }

  Future<List<FastReplyTemplateModel>> stored(WidgetTester tester) async =>
      (await tester.runAsync(() => getIt.get<StorageProvider>().getAllFastReplyTemplate().run()))!.unwrap();

  Future<void> seed(WidgetTester tester) async {
    await tester.runAsync(() async {
      for (final t in [_thanks, _bump]) {
        await getIt.get<StorageProvider>().saveFastReplyTemplate(t).run();
      }
    });
  }

  /// The app under [home], with the edit route of the templates built by [edit].
  Future<void> pumpApp(
    WidgetTester tester, {
    required Widget home,
    required Widget Function(GoRouterState state) edit,
  }) async {
    tester.view
      ..physicalSize = const Size(1200, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => home),
        GoRoute(
          path: ScreenPaths.fastReplyTemplateEdit,
          name: ScreenPaths.fastReplyTemplateEdit,
          builder: (_, state) => edit(state),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      TranslationProvider(
        child: BlocProvider<SettingsBloc>.value(
          value: bloc,
          child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
        ),
      ),
    );
    await settled(tester);
  }

  /// A stand-in for the edit page: closes with [result] on a tap.
  Widget fakeEdit(FastReplyTemplateModel result) => Builder(
    builder: (context) => Scaffold(
      body: TextButton(onPressed: () => context.pop(result), child: const Text('done')),
    ),
  );

  Future<void> editCard(WidgetTester tester) async {
    await tester.tap(find.text('thanks'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr.fastReplyTemplate.edit));
    await tester.pumpAndSettle();
    await tester.tap(find.text('done'));
    await settled(tester);
  }

  Widget card() => const Scaffold(
    body: FastReplyTemplateCard(replyTemplate: _thanks, onTap: .openMenu, allowEdit: true),
  );

  testWidgets('the edit page refuses the name of another template, keeps its own and says nothing on closing', (
    tester,
  ) async {
    await tester.runAsync(() => useStorage(StorageProvider(db, {}, {})));
    await seed(tester);
    FastReplyTemplateModel? popped;
    await pumpApp(
      tester,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              popped = await context.pushNamed<FastReplyTemplateModel>(
                ScreenPaths.fastReplyTemplateEdit,
                pathParameters: {'editType': '${FastReplyTemplateEditType.edit.index}'},
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
      edit: (_) => const FastReplyTemplateEditPage(FastReplyTemplateEditType.edit, _thanks),
    );
    await tester.tap(find.text('open'));
    await settled(tester);

    final name = find.widgetWithText(TextFormField, tr.fastReplyTemplate.name);
    await tester.enterText(name, 'bump');
    await tester.tap(find.byTooltip(tr.fastReplyTemplate.editPageSaveTemplate));
    await settled(tester);
    expect(find.text(tr.fastReplyTemplate.editPageAlreadyExists), findsOneWidget);
    expect(find.byType(FastReplyTemplateEditPage), findsOneWidget, reason: 'not closed');
    expect(popped, isNull);

    await tester.enterText(name, 'thanks');
    await tester.tap(find.byTooltip(tr.fastReplyTemplate.editPageSaveTemplate));
    await settled(tester);
    expect(find.byType(FastReplyTemplateEditPage), findsNothing);
    expect(popped?.name, 'thanks');
    // Nothing was written yet: the caller writes it and tells how that went.
    expect(find.text(tr.fastReplyTemplate.editPageTemplateAdded), findsNothing);
  });

  testWidgets('a rename whose write fails keeps the template and says it was not saved', (tester) async {
    await tester.runAsync(() => useStorage(_FailingSaveStorage(db)));
    await tester.runAsync(
      () async => db
          .into(db.fastReplyTemplate)
          .insert(
            FastReplyTemplateCompanion.insert(name: _thanks.name, data: _thanks.data, lastUsedTime: DateTime(2026)),
          ),
    );
    await pumpApp(
      tester,
      home: card(),
      edit: (_) => fakeEdit(const FastReplyTemplateModel(name: 'thx', data: 'x')),
    );
    await editCard(tester);

    expect((await stored(tester)).map((e) => e.name), ['thanks'], reason: 'the template is still there');
    expect(find.text(tr.fastReplyTemplate.editPageSaveFailed), findsOneWidget);
    expect(find.text(tr.fastReplyTemplate.editPageTemplateAdded), findsNothing);
  });

  testWidgets('a rename keeps the other templates and says saved once', (tester) async {
    await tester.runAsync(() => useStorage(StorageProvider(db, {}, {})));
    await seed(tester);
    await pumpApp(
      tester,
      home: card(),
      edit: (_) => fakeEdit(const FastReplyTemplateModel(name: 'thx', data: 'Thanks again, Alice')),
    );
    await editCard(tester);

    final all = await stored(tester);
    expect(all.map((e) => e.name).toSet(), {'thx', 'bump'});
    expect(all.firstWhere((e) => e.name == 'bump').data, _bump.data);
    expect(find.text(tr.fastReplyTemplate.editPageTemplateAdded), findsOneWidget);
  });

  testWidgets('a new template from the list page is told saved once', (tester) async {
    await tester.runAsync(() => useStorage(StorageProvider(db, {}, {})));
    await pumpApp(
      tester,
      home: const FastReplyTemplatePage(pick: false),
      edit: (_) => const FastReplyTemplateEditPage(FastReplyTemplateEditType.create, null),
    );
    await tester.tap(find.byTooltip(tr.fastReplyTemplate.editPageTitle));
    await settled(tester);
    await tester.enterText(find.widgetWithText(TextFormField, tr.fastReplyTemplate.name), 'thanks');
    await tester.tap(find.byTooltip(tr.fastReplyTemplate.editPageSaveTemplate));
    await settled(tester);

    expect((await stored(tester)).map((e) => e.name), ['thanks']);
    expect(find.text(tr.fastReplyTemplate.editPageTemplateAdded), findsOneWidget);
    // Once the first bar went away (4 s), no second one follows it.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text(tr.fastReplyTemplate.editPageTemplateAdded), findsNothing);

    // The list watches the database: closed before the test ends, its timers with it.
    await tester.pumpWidget(const SizedBox());
    await settled(tester);
  });
}
