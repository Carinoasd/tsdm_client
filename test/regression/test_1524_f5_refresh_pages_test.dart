/// B5: F5 and Ctrl+R (Cmd+R on a Mac) reload a page with a refresh button in its app bar, as the keyboard help says.
///
/// What the member met on a desktop: the keyboard help listed F5 and Ctrl+R (Refresh) under "Everywhere", yet only the
/// homepage, the forum, the thread, the notices and the chat answered them; a page with a refresh button of its own in
/// the app bar (the task center, the medal center, the title shop, the update page and others) ignored the keys.
///
/// Pinned here on those four: with nothing clicked first, F5 starts one reload, what the refresh button does; F5 again
/// while it runs starts nothing more; Ctrl+R reloads once more afterwards. The help's entry names both keys, bound to
/// the reload, and says in the three languages which pages answer them.
///
/// F5 pressed on a control of the list (a title's Purchase, an activity) leaves the focus on the page while the list is
/// replaced, not on the app bar's "Open in browser" or "Open forum homepage", where the next Enter opened the browser;
/// a control the reload leaves on screen (the task center keeps its list) keeps the focus, and so does a text field F5
/// is typed in, with what was typed.
///
/// The pokemon pages: F5 held down, repeating, refreshes the pokemon center once; two F5 on the adventure page while
/// the check for a running battle is held open one battle page; the storage's search box keeps the name typed and the
/// focus, and the list stays filtered by it, through F5, the refresh button, the way back from a pet's page and a
/// failed read, the bar above the list showing the load.
///
/// The in-app browser answers F5 as well; it needs a web view, so that one is checked by hand.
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
import 'package:tsdm_client/features/activities/models/forum_activity.dart';
import 'package:tsdm_client/features/activities/view/activities_page.dart';
import 'package:tsdm_client/features/keyboard/models/keyboard_intents.dart';
import 'package:tsdm_client/features/keyboard/models/keyboard_shortcut_catalog.dart';
import 'package:tsdm_client/features/keyboard/view/keyboard_shortcuts_page.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/features/medal_center/cubit/medal_center_cubit.dart';
import 'package:tsdm_client/features/medal_center/view/medal_center_page.dart';
import 'package:tsdm_client/features/pokemon/repository/adventure_cache.dart';
import 'package:tsdm_client/features/pokemon/view/adventure_page.dart';
import 'package:tsdm_client/features/pokemon/view/pokemon_page.dart';
import 'package:tsdm_client/features/pokemon/view/pokemon_storage_page.dart';
import 'package:tsdm_client/features/task_center/cubit/task_center_cubit.dart';
import 'package:tsdm_client/features/task_center/repository/task_center_repository.dart';
import 'package:tsdm_client/features/task_center/view/task_center_page.dart';
import 'package:tsdm_client/features/title_shop/cubit/title_shop_cubit.dart';
import 'package:tsdm_client/features/title_shop/repository/title_shop_repository.dart';
import 'package:tsdm_client/features/title_shop/view/title_shop_page.dart';
import 'package:tsdm_client/features/update/cubit/update_cubit.dart';
import 'package:tsdm_client/features/update/cubit/update_download_cubit.dart';
import 'package:tsdm_client/features/update/models/update_channel.dart';
import 'package:tsdm_client/features/update/view/update_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:universal_html/parsing.dart';

import 'fixtures/title_shop_fixtures.dart';

/// The channels a launch of url_launcher may go through.
const _launcherChannels = [
  MethodChannel('plugins.flutter.io/url_launcher'),
  MethodChannel('plugins.flutter.io/url_launcher_android'),
  MethodChannel('plugins.flutter.io/url_launcher_linux'),
];

/// A 1x1 transparent png: the sprites of the pokemon pages decode.
final Uint8List _pixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// A pet of the plugin's list, at [site]: 3 is the storage box, 1 and 2 the party.
Map<String, Object?> _pet(int id, String name, {int site = 3}) => {
  'id': id,
  'name': name,
  'type_id': id,
  'level': 5,
  'hp': 20,
  'max_hp': 20,
  'site': site,
  'state': 1,
  'state_text': 'Normal',
};

/// A battle the plugin still keeps running, as its check for one answers.
const Map<String, Object> _runningBattle = {
  'battle_id': 'battle_1',
  'map_id': 1,
  'map_name': 'Veridian Forest',
  'status': 'active',
  'turn': 1,
  'my_pokemon': {
    'instance_id': 7,
    'id': 25,
    'name': 'Pikachu',
    'level': 12,
    'hp': 30,
    'max_hp': 40,
    'skills': [
      {'id': 1, 'name': 'Tackle', 'pp': 35, 'max_pp': 35, 'power': 40},
    ],
  },
  'wild_pokemon': {'id': 10, 'name': 'Caterpie', 'level': 5, 'hp': 12, 'max_hp': 18},
};

/// The pokemon plugin's API: Eevee and Pikachu in the storage box, Charmander in the party, one map, no battle to resume
/// unless [battle]. The answers to the request named [held] (`endpoint/action`) wait for [hold]; [count] tells how many
/// times a request was asked.
final class _PetApi implements HttpClientAdapter {
  final _asked = <String, int>{};

  /// The request whose answers wait for [hold].
  String? held;

  /// What [held] waits for.
  Completer<void>? hold;

  /// Whether the check for a running battle finds one.
  bool battle = false;

  /// Whether the list of the pets fails.
  bool listFails = false;

  /// How many times the request [name] (`endpoint/action`) was asked.
  int count(String name) => _asked[name] ?? 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream, Future<void>? cancel) async {
    final query = options.uri.queryParameters;
    // The page the formhash of the session is read from.
    if (query['id'] == 'pokemon:game') {
      return _answer('<input type="hidden" name="formhash" value="XXXXXXXX">');
    }
    // Every call of the plugin names an action; the rest are sprites.
    if (query['action'] == null) {
      return ResponseBody.fromBytes(
        _pixelPng,
        200,
        headers: {
          Headers.contentTypeHeader: ['image/png'],
        },
      );
    }
    final name = '${query['endpoint']}/${query['action']}';
    _asked[name] = count(name) + 1;
    if (name == held) {
      await hold?.future;
    }
    return switch (name) {
      'battle/recover' when battle => _answer(jsonEncode({'success': true, 'data': _runningBattle})),
      'battle/recover' => _answer('{"success":false,"code":404,"error":"No active battle"}', status: 404),
      'battle/maps' => _answer(
        jsonEncode({
          'success': true,
          'data': {
            'maps': [
              {
                'id': 1,
                'name': 'Veridian Forest',
                'area_type': 'l',
                'area_type_name': 'Plain',
                'min_level': 3,
                'max_level': 8,
                'mode': 'wild',
                'wild_pokemons': [
                  {'id': 10, 'name': 'Caterpie'},
                ],
              },
            ],
          },
        }),
      ),
      'pokemon/list' when listFails => _answer('{"success":false,"error":"Server error"}'),
      'pokemon/list' => _answer(
        jsonEncode({
          'success': true,
          'data': {
            'pokemons': [_pet(133, 'Eevee'), _pet(25, 'Pikachu'), _pet(4, 'Charmander', site: 1)],
          },
        }),
      ),
      _ => _answer('{"success":true,"data":{}}'),
    };
  }

  static ResponseBody _answer(String text, {int status = 200}) => ResponseBody.fromString(
    text,
    status,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );

  @override
  void close({bool force = false}) {}
}

/// The task center on the recorded lists of uid 1031. [onAvailable] runs when the tab of the tasks available is asked
/// for, whose list waits for what it returns.
TaskCenterCubit _taskCenter(Future<void>? Function() onAvailable) {
  final files = {
    for (final name in ['list_new_x5.html', 'list_doing_complete_x5.html', 'list_done_x5.html'])
      name: File('test/data/task/$name').readAsStringSync(),
  };
  return TaskCenterCubit(
    currentUid: () => 1031,
    repository: () => TaskCenterRepository(
      getPage: (url) async {
        final item = Uri.parse(url).queryParameters['item'];
        if (item == 'new') {
          await onAvailable();
        }
        return files[switch (item) {
          'new' => 'list_new_x5.html',
          'doing' => 'list_doing_complete_x5.html',
          _ => 'list_done_x5.html',
        }]!;
      },
      getWrite: (url) => throw StateError('nothing is sent'),
    ),
  );
}

/// Whether the keyboard focus is on [control]: the focus node of a control is in its subtree.
bool _focusedIn(Finder control) {
  final focused = FocusManager.instance.primaryFocus?.context;
  final target = control.evaluate().singleOrNull;
  if (focused == null || target == null) {
    return false;
  }
  if (focused == target) {
    return true;
  }
  var inside = false;
  focused.visitAncestorElements((element) {
    inside = element == target;
    return !inside;
  });
  return inside;
}

/// Press Tab until the focus is on [control], as a member reaching it from the keyboard.
Future<void> _tabTo(WidgetTester tester, Finder control) async {
  for (var i = 0; i < 40 && !_focusedIn(control); i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(_focusedIn(control), isTrue, reason: 'Tab reaches the control');
}

/// Let real work and the frames of a spinner go on for a while: nothing settles while a load is held back.
Future<void> _run(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Press [key], with Ctrl held when [control].
Future<void> _press(WidgetTester tester, LogicalKeyboardKey key, {bool control = false}) async {
  if (control) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  }
  await tester.sendKeyEvent(key);
  if (control) {
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }
  await _run(tester);
}

/// An app with [page] opened above a home page, the keys of the desktop app around it, nothing clicked on the page.
/// [wrap] puts the providers of the page around the app.
Future<void> _pumpAbove(WidgetTester tester, Widget page, {Widget Function(Widget app)? wrap}) async {
  tester.view
    ..physicalSize = const Size(800, 1600)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final app = TranslationProvider(
    child: MaterialApp(
      builder: (context, child) => KeyboardShortcutsHost(onSearch: () {}, onSettings: () {}, child: child!),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
            child: const Text('home'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpWidget(wrap?.call(app) ?? app);
  await tester.tap(find.text('home'));
  await _run(tester);
  await tester.pumpAndSettle();
}

/// On [page], opened and loaded, with a refresh button of tooltip [refresh] in its app bar: F5 reloads it once while
/// the hold that [hold] puts in place keeps the reload running ([loads] counts them), F5 again meanwhile starts
/// nothing, and Ctrl+R reloads it once more once that one is done.
Future<void> _reloadFromKeyboard(
  WidgetTester tester, {
  required Finder page,
  required String refresh,
  required int Function() loads,
  required Completer<void> Function() hold,
}) async {
  expect(
    find.descendant(of: find.byType(AppBar), matching: find.byTooltip(refresh)),
    findsOneWidget,
    reason: 'a page the help names: a refresh button in the app bar',
  );
  final before = loads();
  final held = hold();
  await _press(tester, LogicalKeyboardKey.f5);
  expect(loads(), before + 1, reason: 'F5 reloads the page, nothing clicked first');

  await _press(tester, LogicalKeyboardKey.f5);
  expect(loads(), before + 1, reason: 'F5 while it reloads starts nothing more, as the button');
  expect(page, findsOneWidget);

  held.complete();
  await _run(tester);
  await tester.pumpAndSettle();
  await _press(tester, LogicalKeyboardKey.keyR, control: true);
  await tester.pumpAndSettle();
  expect(loads(), before + 2, reason: 'Ctrl+R reloads it too');
  expect(page, findsOneWidget);
  expect(tester.takeException(), isNull);
}

/// On [page], loaded, F5 pressed on [control], a control of the list reached by Tab, reloads it once while the hold
/// that [hold] puts in place keeps the reload running ([loads] counts them). The reload takes the list and the control
/// with it: the focus is then not on [away], the app bar's button that opens the browser, neither meanwhile nor once
/// loaded, and Enter opens nothing ([launched]) and leaves the page where it is. F5 reloads it once more afterwards.
Future<void> _refreshFromList(
  WidgetTester tester, {
  required Finder control,
  required Finder away,
  required Finder page,
  required int Function() loads,
  required Completer<void> Function() hold,
  required List<String> launched,
}) async {
  await _tabTo(tester, control);
  final before = loads();
  final held = hold();
  await _press(tester, LogicalKeyboardKey.f5);
  expect(loads(), before + 1, reason: 'F5 reloads the page once');
  expect(_focusedIn(away), isFalse, reason: 'the focus left with the list, not handed to the browser button');

  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await _run(tester);
  expect(launched, isEmpty, reason: 'Enter while it reloads opens nothing');
  expect(loads(), before + 1, reason: 'nor reloads it again');
  expect(page, findsOneWidget, reason: 'and the page stays');

  held.complete();
  await _run(tester);
  await tester.pumpAndSettle();
  expect(_focusedIn(away), isFalse, reason: 'nor on the browser button once loaded');
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await _run(tester);
  expect(launched, isEmpty, reason: 'Enter once loaded opens nothing either');
  expect(page, findsOneWidget);

  await _press(tester, LogicalKeyboardKey.f5);
  await tester.pumpAndSettle();
  expect(loads(), before + 2, reason: 'the page keeps the keys: F5 reloads it again');
  expect(tester.takeException(), isNull);
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });
  tearDownAll(() => LocaleSettings.setLocale(AppLocale.en));

  setUp(() => KeyboardShortcutsHost.enabledOverride = true);
  tearDown(() => KeyboardShortcutsHost.enabledOverride = null);

  testWidgets('the task center reloads the tab shown', (tester) async {
    var available = 0;
    Completer<void>? held;
    final cubit = _taskCenter(() {
      available++;
      return held?.future;
    });
    addTearDown(cubit.close);
    await _pumpAbove(tester, TaskCenterPage(controller: cubit));
    expect(available, 1);

    await _reloadFromKeyboard(
      tester,
      page: find.byType(TaskCenterPage),
      refresh: t.taskCenter.refresh,
      loads: () => available,
      hold: () => held = Completer<void>(),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the medal center reloads the page shown', (tester) async {
    final page = File('test/data/medal_guest_x5.html').readAsStringSync();
    var fetches = 0;
    Completer<void>? held;
    final cubit = MedalCenterCubit(
      currentUid: () => null,
      fetchPage: (_) async {
        fetches++;
        await held?.future;
        return page;
      },
    );
    addTearDown(cubit.close);
    await _pumpAbove(
      tester,
      MedalCenterPage(controller: cubit, imageBuilder: (_) => const SizedBox.square(dimension: 8)),
    );
    expect(fetches, 1);

    await _reloadFromKeyboard(
      tester,
      page: find.byType(MedalCenterPage),
      refresh: t.medalCenter.refresh,
      loads: () => fetches,
      hold: () => held = Completer<void>(),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the title shop reloads the page shown', (tester) async {
    var fetches = 0;
    Completer<void>? held;
    final cubit = TitleShopCubit(
      currentUid: () => 1000,
      repository: () => TitleShopRepository(
        getPage: (_) async {
          fetches++;
          await held?.future;
          return shopPage([buyRow(9001, 'Title A', '3800'), ownedRow(9002, 'Title B', '4500')]);
        },
        postForm: (_, _) => throw StateError('nothing is bought'),
      ),
    );
    addTearDown(cubit.close);
    await _pumpAbove(tester, TitleShopPage(controller: cubit, imageBuilder: (_) => const SizedBox()));
    expect(fetches, 1);

    await _reloadFromKeyboard(
      tester,
      page: find.byType(TitleShopPage),
      refresh: t.titleShop.refresh,
      loads: () => fetches,
      hold: () => held = Completer<void>(),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the update page checks for the latest version again', (tester) async {
    var checks = 0;
    var held = Completer<void>();
    final updates = UpdateCubit(
      download: UpdateDownloadCubit(supported: false),
      channel: UpdateChannel.github,
      githubVersionInfo: () {
        checks++;
        return TaskEither(() async {
          await held.future;
          return right(const {'version': '0.0.1', 'versionCode': 1, 'changelog': ''});
        });
      },
    );
    addTearDown(updates.close);
    await _pumpAbove(
      tester,
      const UpdatePage(),
      wrap: (app) => BlocProvider.value(value: updates, child: app),
    );

    await _reloadFromKeyboard(
      tester,
      page: find.byType(UpdatePage),
      refresh: t.updatePage.checkLatest,
      loads: () => checks,
      hold: () => held = Completer<void>(),
    );
    expect(find.text(t.updatePage.alreadyLatest), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('F5 on a control of the list', () {
    final launched = <String>[];

    setUp(() {
      launched.clear();
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final channel in _launcherChannels) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'launch' || call.method == 'openUrl') {
            launched.add('${(call.arguments as Map<Object?, Object?>)['url']}');
          }
          return true;
        });
      }
    });

    tearDown(() {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final channel in _launcherChannels) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });

    testWidgets('the title shop: the focus is not handed to "Open in browser"', (tester) async {
      var fetches = 0;
      Completer<void>? held;
      final cubit = TitleShopCubit(
        currentUid: () => 1000,
        repository: () => TitleShopRepository(
          getPage: (_) async {
            fetches++;
            await held?.future;
            return shopPage([buyRow(9001, 'Title A', '3800'), ownedRow(9002, 'Title B', '4500')]);
          },
          postForm: (_, _) => throw StateError('nothing is bought'),
        ),
      );
      addTearDown(cubit.close);
      await _pumpAbove(tester, TitleShopPage(controller: cubit, imageBuilder: (_) => const SizedBox()));

      await _refreshFromList(
        tester,
        control: find.ancestor(
          of: find.text(t.titleShop.purchase),
          matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
        ),
        away: find.byTooltip(t.titleShop.openBrowser),
        page: find.byType(TitleShopPage),
        loads: () => fetches,
        hold: () => held = Completer<void>(),
        launched: launched,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the activities: the focus is not handed to "Open forum homepage"', (tester) async {
      final document = parseHtmlDocument(File('test/data/activities_home_x5.html').readAsStringSync());
      final first = parseForumActivities(document).first;
      var loads = 0;
      Completer<void>? held;
      await _pumpAbove(
        tester,
        ActivitiesPage(
          loadDocument: () async {
            loads++;
            await held?.future;
            return document;
          },
        ),
      );

      await _refreshFromList(
        tester,
        control: find.ancestor(of: find.text(first.title), matching: find.byType(AppSurface)),
        away: find.byTooltip(t.activitiesPage.openForum),
        page: find.byType(ActivitiesPage),
        loads: () => loads,
        hold: () => held = Completer<void>(),
        launched: launched,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the task center, whose list stays while it reloads: the control keeps the focus', (tester) async {
      var available = 0;
      Completer<void>? held;
      final cubit = _taskCenter(() {
        available++;
        return held?.future;
      });
      addTearDown(cubit.close);
      await _pumpAbove(tester, TaskCenterPage(controller: cubit));
      final control = find.ancestor(
        of: find.text(t.taskCenter.apply).first,
        matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
      );
      await _tabTo(tester, control);

      held = Completer<void>();
      await _press(tester, LogicalKeyboardKey.f5);
      expect(available, 2, reason: 'F5 reloads the tab once');
      expect(
        _focusedIn(control),
        isTrue,
        reason: 'the list stays on screen while it reloads, the focus on the control',
      );
      held.complete();
      await _run(tester);
      await tester.pumpAndSettle();
      expect(_focusedIn(control), isTrue, reason: 'and once reloaded');

      await _press(tester, LogicalKeyboardKey.f5);
      await tester.pumpAndSettle();
      expect(available, 3, reason: 'F5 reloads it again');
      expect(launched, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('typed in a text field, F5 leaves it the focus and the text', (tester) async {
      final page = File('test/data/medal_catalog_v3_x5.html').readAsStringSync();
      var fetches = 0;
      Completer<void>? held;
      final cubit = MedalCenterCubit(
        currentUid: () => 1000,
        fetchPage: (_) async {
          fetches++;
          await held?.future;
          return page;
        },
      );
      addTearDown(cubit.close);
      await _pumpAbove(
        tester,
        MedalCenterPage(controller: cubit, imageBuilder: (_) => const SizedBox.square(dimension: 8)),
      );
      final field = find.byKey(const ValueKey('medal-search'));
      await tester.enterText(field, 'Alice');
      await tester.pump();
      expect(_focusedIn(field), isTrue);

      held = Completer<void>();
      await _press(tester, LogicalKeyboardKey.f5);
      expect(fetches, 2, reason: 'F5 typed in the field reloads the page');
      expect(_focusedIn(field), isTrue, reason: 'the field keeps the focus while it reloads');
      expect(tester.widget<TextField>(field).controller!.text, 'Alice');

      held.complete();
      await _run(tester);
      await tester.pumpAndSettle();
      expect(_focusedIn(field), isTrue, reason: 'and once loaded');
      expect(tester.widget<TextField>(field).controller!.text, 'Alice');
      expect(launched, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('the pokemon pages', () {
    late AppDatabase db;
    late Directory tmp;
    late _PetApi api;

    setUpAll(() async {
      tmp = Directory.systemTemp.createTempSync('tsdm_f5_pokemon_');
      // The image cache needs a directory, which a widget test has no platform for: answer it on its own channel.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => switch (call.method) {
          'getApplicationCachePath' || 'getApplicationCacheDirectory' => '${tmp.path}/cache',
          'getApplicationSupportPath' || 'getApplicationSupportDirectory' => '${tmp.path}/support',
          'getTemporaryPath' || 'getTemporaryDirectory' => '${tmp.path}/tmp',
          'getApplicationDocumentsPath' || 'getApplicationDocumentsDirectory' => '${tmp.path}/docs',
          _ => null,
        },
      );
      await initCache();
    });

    tearDownAll(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      tmp.deleteSync(recursive: true);
    });

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      api = _PetApi();
      final dio = Dio()..httpClientAdapter = api;
      final client = NetClientProvider.buildNoCookie(dio: dio, cookie: CookieProvider.buildEmpty());
      // The answers above are the plugin's own: keep the app's interceptors out of the way.
      dio.interceptors.clear();
      getIt
        ..registerSingleton<StorageProvider>(StorageProvider(db, {}, {}))
        ..registerSingleton<AdventureCache>(AdventureCache())
        ..registerSingleton<CookieProvider>(CookieProvider(const UserLoginInfo(username: 'Alice', uid: 1000), const {}))
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerSingleton<NetClientProvider>(client)
        ..registerSingleton<ImageCacheProvider>(
          ImageCacheProvider(NetClientProvider.buildNoCookie(dio: dio, cookie: CookieProvider.buildEmpty())),
        );
    });

    tearDown(() async {
      if (getIt.isRegistered<ImageCacheProvider>()) {
        await getIt.get<ImageCacheProvider>().dispose();
      }
      await getIt.reset();
      await db.close();
    });

    /// The app at [location] of [routes], the keys of the desktop app around it.
    Future<void> pumpApp(WidgetTester tester, String location, List<RouteBase> routes) async {
      tester.view
        ..physicalSize = const Size(800, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(initialLocation: location, routes: routes);
      addTearDown(router.dispose);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp.router(
            routerConfig: router,
            builder: (context, child) => KeyboardShortcutsHost(onSearch: () {}, onSettings: () {}, child: child!),
          ),
        ),
      );
    }

    /// Bounded: a sprite still loading keeps an animation running, [WidgetTester.pumpAndSettle] would not return.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await _run(tester);
      }
    }

    testWidgets('the pokemon center: F5 held down, repeating, refreshes once', (tester) async {
      await pumpApp(tester, '/', [GoRoute(path: '/', builder: (_, _) => const PokemonPage())]);
      await settle(tester);
      final before = api.count('user/profile');
      expect(before, 1, reason: 'the page read the profile once');

      api
        ..held = 'user/profile'
        ..hold = Completer<void>();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.f5);
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.f5);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.f5);
      await _run(tester);
      expect(api.count('user/profile'), before + 1, reason: 'the key repeating while the refresh runs asks no more');

      api.hold!.complete();
      await settle(tester);
      await _press(tester, LogicalKeyboardKey.f5);
      await settle(tester);
      expect(api.count('user/profile'), before + 2, reason: 'F5 refreshes again once the refresh is done');
      expect(find.byType(PokemonPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the adventure page: two F5 while the check for a battle is held open one battle page', (tester) async {
      await pumpApp(tester, '/', [
        GoRoute(path: '/', builder: (_, _) => const AdventurePage()),
        GoRoute(
          path: ScreenPaths.pokemonBattle,
          name: ScreenPaths.pokemonBattle,
          builder: (_, _) => const Scaffold(body: Text('battle')),
        ),
      ]);
      await settle(tester);
      expect(find.byType(AdventurePage), findsOneWidget);
      final before = api.count('battle/recover');

      // A while after the page was opened, a reload asks for a running battle again; the plugin still keeps one.
      getIt.get<AdventureCache>().invalidateBattleCheck();
      api
        ..battle = true
        ..held = 'battle/recover'
        ..hold = Completer<void>();
      await _press(tester, LogicalKeyboardKey.f5);
      expect(api.count('battle/recover'), before + 1, reason: 'F5 reloads the page, asking for a running battle');
      await _press(tester, LogicalKeyboardKey.f5);
      expect(api.count('battle/recover'), before + 1, reason: 'F5 while it loads asks nothing more');

      api.hold!.complete();
      await settle(tester);
      expect(find.text('battle', skipOffstage: false), findsOneWidget, reason: 'the battle is resumed once');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    group('the storage', () {
      Future<void> open(WidgetTester tester) => pumpApp(tester, ScreenPaths.pokemonStorage, [
        GoRoute(path: '/', builder: (_, _) => const SizedBox()),
        GoRoute(
          path: ScreenPaths.pokemonStorage,
          name: ScreenPaths.pokemonStorage,
          builder: (_, _) => const PokemonStoragePage(),
        ),
        GoRoute(
          path: ScreenPaths.pokemonDetail,
          name: ScreenPaths.pokemonDetail,
          builder: (_, _) => Scaffold(appBar: AppBar(), body: const Text('detail')),
        ),
      ]);

      /// Open the storage and type 'Eev' in its search box: Eevee alone is listed.
      Future<Finder> openAndSearch(WidgetTester tester) async {
        await open(tester);
        await settle(tester);
        expect(find.text('Pikachu'), findsOneWidget);
        expect(find.text('Charmander'), findsNothing, reason: 'in the party, not in the storage');
        final field = find.byType(TextField);
        await tester.enterText(field, 'Eev');
        await tester.pump();
        expect(find.text('Pikachu'), findsNothing);
        return field;
      }

      /// The search box still reads 'Eev' and the list shows what it matches, Eevee alone.
      void expectFiltered(WidgetTester tester, Finder field, String when) {
        expect(field, findsOneWidget, reason: 'the search box stays $when');
        expect(tester.widget<TextField>(field).controller!.text, 'Eev', reason: 'the name typed stays $when');
        expect(find.text('Eevee'), findsOneWidget, reason: 'the list stays $when');
        expect(find.text('Pikachu'), findsNothing, reason: 'filtered by the name in the box $when');
      }

      /// The pets are read again (`pokemon/list`) by what [read] does, held: the list and the box stay, the bar above
      /// the list shows the load, and once read the list is still the one the box filters.
      Future<void> readAgain(WidgetTester tester, Finder field, Future<void> Function() read) async {
        final before = api.count('pokemon/list');
        api
          ..held = 'pokemon/list'
          ..hold = Completer<void>();
        await read();
        expect(api.count('pokemon/list'), before + 1, reason: 'the storage is read again');
        expectFiltered(tester, field, 'while it is read');
        expect(find.byType(LinearProgressIndicator), findsOneWidget, reason: 'the bar above the list shows the load');

        api.hold!.complete();
        await settle(tester);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expectFiltered(tester, field, 'once read');
      }

      testWidgets('F5 typed in the search box', (tester) async {
        final field = await openAndSearch(tester);
        expect(_focusedIn(field), isTrue);
        await readAgain(tester, field, () => _press(tester, LogicalKeyboardKey.f5));
        expect(_focusedIn(field), isTrue, reason: 'the box keeps the focus');

        // A read that fails shows the retry below the box, which stays as it is.
        api.listFails = true;
        await _press(tester, LogicalKeyboardKey.f5);
        await settle(tester);
        expect(find.text(t.pokemon.failedToLoad), findsOneWidget);
        expect(tester.widget<TextField>(field).controller!.text, 'Eev', reason: 'a failed read keeps the box');
        expect(_focusedIn(field), isTrue, reason: 'and its focus');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('the refresh button of the app bar', (tester) async {
        final field = await openAndSearch(tester);
        await readAgain(tester, field, () async {
          await tester.tap(find.byTooltip(t.pokemon.refresh));
          await _run(tester);
        });
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets("back from a pet's page", (tester) async {
        final field = await openAndSearch(tester);
        await tester.tap(find.text('Eevee'));
        await settle(tester);
        expect(find.text('detail'), findsOneWidget);
        await readAgain(tester, field, () async {
          await tester.pageBack();
          await _run(tester);
        });
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    });
  });

  group('the keyboard help', () {
    test('lists F5 and Ctrl or Cmd+R for the reload, the keys bound to it', () {
      final entry = keyboardShortcutCatalog.singleWhere((e) => e.command == KeyboardCommand.refresh);
      expect(entry.group, KeyboardShortcutGroup.global);
      expect(entry.alternatives, [
        ['F5'],
        [primaryModifierToken, 'R'],
      ]);
      final refresh = KeyboardShortcutsHost.shortcuts.entries.where((e) => e.value is RefreshPageIntent).toList();
      // Named by their keys: an activator equals only itself.
      final bound = [
        for (final MapEntry(:key) in refresh)
          if (key is SingleActivator)
            [
              if (key.control) 'Ctrl',
              if (key.meta) 'Cmd',
              if (key.shift) 'Shift',
              if (key.alt) 'Alt',
              key.trigger.keyLabel,
            ],
      ];
      expect(bound, hasLength(refresh.length));
      expect(bound, [
        ['F5'],
        ['Ctrl', 'R'],
        ['Cmd', 'R'],
      ]);
    });

    for (final (locale, text) in [
      (AppLocale.en, 'Refresh (home, forums, threads, notifications and pages with a refresh button in the app bar)'),
      (AppLocale.zhCn, '刷新（主页、版块、帖子、通知，以及顶栏有刷新按钮的页面）'),
      (AppLocale.zhTw, '重新整理（首頁、版塊、帖子、通知，以及頂端列有重新整理按鈕的頁面）'),
    ]) {
      testWidgets('says which pages answer them (${locale.languageTag})', (tester) async {
        // A language other than English loads in real time.
        await tester.runAsync(() => LocaleSettings.setLocale(locale));
        tester.view
          ..physicalSize = const Size(900, 4000)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(TranslationProvider(child: const MaterialApp(home: KeyboardShortcutsPage())));
        await tester.pumpAndSettle();

        final row = find.ancestor(of: find.text(text), matching: find.byType(ListTile));
        expect(
          row,
          findsOneWidget,
          reason:
              'the pages wired to F5: the main ones (none or only a menu item to refresh) and those with a refresh '
              'button in the app bar, not the buttons inside a page',
        );
        for (final key in ['F5', 'Ctrl', 'R']) {
          expect(
            find.descendant(of: row, matching: find.text(key)),
            findsOneWidget,
            reason: 'the key $key',
          );
        }
      });
    }
  });
}
