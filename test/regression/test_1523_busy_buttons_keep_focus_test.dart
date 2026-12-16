/// B3: a refresh or retry button pressed from the keyboard keeps the focus while its load runs.
///
/// What the member met on a desktop: the button turned itself off for the load, and a button turned off cannot keep
/// the focus: Flutter handed it to the control focused before, often the app bar's Back. The next Enter did something
/// else there, Back closed the page.
///
/// Pinned here for the task center, the medal center, the update page, the add button of the watched forums, the login
/// form's Retry and the button for the new replies at the end of a thread: Tab reaches the button, Enter starts one
/// load, the focus stays on the button while it runs and after, a second Enter meanwhile starts nothing (no second
/// load, the page stays). The login button's spinner shows on the button's fill in the light and the dark theme, and
/// tells a screen reader what it waits for. The refresh of the captcha dialog (the image and the button beside it)
/// keeps the focus while the answer is checked, and asks no other image then; the refresh of a poll asks nothing while
/// a vote is sent, whose verdict still shows.
///
/// The pagers of the title shop and the medal center: Enter on Next, reached by Tab, loads the next page once, and the
/// focus goes to none of the controls focused before (on "Open in browser", the next Enter would open the browser); a
/// second Enter meanwhile asks for nothing. Once the page arrives, the focus is on its Next, where Enter turns the page
/// again, and on Previous at the last page. The magic log's pager is pinned in test_1081.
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
import 'package:fpdart/fpdart.dart' hide State;
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/authentication/view/login_page.dart';
import 'package:tsdm_client/features/forum_watch/cubit/forum_watch_cubit.dart';
import 'package:tsdm_client/features/forum_watch/repository/forum_watch_store.dart';
import 'package:tsdm_client/features/forum_watch/view/forum_watch_page.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/features/medal_center/cubit/medal_center_cubit.dart';
import 'package:tsdm_client/features/medal_center/view/medal_center_page.dart';
import 'package:tsdm_client/features/notification/bloc/auto_notification_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/poll/cubit/poll_cubit.dart';
import 'package:tsdm_client/features/poll/repository/poll_repository.dart';
import 'package:tsdm_client/features/post/repository/sec_check_repository.dart';
import 'package:tsdm_client/features/post/widgets/sec_check_dialog.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/task_center/cubit/task_center_cubit.dart';
import 'package:tsdm_client/features/task_center/repository/task_center_repository.dart';
import 'package:tsdm_client/features/task_center/view/task_center_page.dart';
import 'package:tsdm_client/features/thread/v1/bloc/thread_bloc.dart';
import 'package:tsdm_client/features/thread/v1/widgets/post_list.dart';
import 'package:tsdm_client/features/title_shop/cubit/title_shop_cubit.dart';
import 'package:tsdm_client/features/title_shop/repository/title_shop_repository.dart';
import 'package:tsdm_client/features/title_shop/view/title_shop_page.dart';
import 'package:tsdm_client/features/update/cubit/update_cubit.dart';
import 'package:tsdm_client/features/update/cubit/update_download_cubit.dart';
import 'package:tsdm_client/features/update/models/update_channel.dart';
import 'package:tsdm_client/features/update/view/update_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/forum_home_repository/forum_home_repository.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/themes/app_themes.dart';
import 'package:tsdm_client/utils/html/author_style.dart';
import 'package:tsdm_client/widgets/card/poll_card.dart';

import 'fixtures/title_shop_fixtures.dart';

/// The channels a launch of url_launcher may go through.
const _launcherChannels = [
  MethodChannel('plugins.flutter.io/url_launcher'),
  MethodChannel('plugins.flutter.io/url_launcher_android'),
  MethodChannel('plugins.flutter.io/url_launcher_linux'),
];

/// Whether the keyboard focus is on [button]: the focus node of a button is in its subtree.
bool _focusedIn(Finder button) {
  final focused = FocusManager.instance.primaryFocus?.context;
  final target = button.evaluate().singleOrNull;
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

/// Let real work (requests, database writes) and the frames of a spinner go on for a while: nothing settles while a
/// load is held back.
Future<void> _run(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Press Tab until the focus is on [button], as a member reaching it from the keyboard.
Future<void> _tabTo(WidgetTester tester, Finder button) async {
  for (var i = 0; i < 40 && !_focusedIn(button); i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(_focusedIn(button), isTrue, reason: 'Tab reaches the button');
}

/// Focus [button] from the keyboard and press Enter while [hold] keeps the load it starts running ([loads] counts
/// them): the focus stays on it meanwhile and after, a second Enter meanwhile starts nothing and [page] stays.
/// [meanwhile] checks more after the second Enter, the load still held.
Future<void> _pressFromKeyboard(
  WidgetTester tester, {
  required Finder button,
  required Finder page,
  required int Function() loads,
  required Completer<void> hold,
  void Function()? meanwhile,
}) async {
  await _tabTo(tester, button);
  final before = loads();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await _run(tester);
  expect(loads(), before + 1, reason: 'Enter starts the load');
  expect(_focusedIn(button), isTrue, reason: 'the focus stays on the button while it loads, not handed to Back');

  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await _run(tester);
  expect(loads(), before + 1, reason: 'a second Enter starts no second load');
  expect(page, findsOneWidget, reason: 'nor anything else: the page stays');
  meanwhile?.call();

  hold.complete();
  await _run(tester);
  await tester.pumpAndSettle();
  expect(_focusedIn(button), isTrue, reason: 'still on the button once loaded');
  expect(tester.takeException(), isNull);
}

/// An app with [page] opened above a home page, so its app bar has Back before its own buttons, and the keys of the
/// desktop app around it. [wrap] puts the providers of the page around the app; [theme] is the app's theme.
Future<void> _pumpAbove(
  WidgetTester tester,
  Widget page, {
  Widget Function(Widget app)? wrap,
  ThemeData? theme,
}) async {
  tester.view
    ..physicalSize = const Size(800, 1600)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final app = TranslationProvider(
    child: MaterialApp(
      theme: theme,
      scaffoldMessengerKey: snackbarKey,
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

/// The button labelled [label].
Finder _button(String label) =>
    find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton));

/// A page of the medal center, [page] of [last], with one medal on it.
String _medalPage(int page, {required int last}) {
  String link(int to, String kind, String text) =>
      '<a href="plugin.php?id=dsu_medalCenter:memcp&amp;page=$to" class="$kind">$text</a>';
  return '''
<script>var discuz_uid = '1000';</script>
<div id="ct" class="ct2_a wp cl dsumc"><div class="mn"><div class="bm bw0">
<ul class="mdl cl"><li id="dsumc_m$page"><img src="static/image/common/m$page.gif" alt="" id="mc_medal$page" />
<p class="mtn"><strong>Medal $page</strong></p><span class="way">管理员颁发</span></li>
<div id="mc_medal${page}_menu" class="medal_hover_menu" style="display:none;"><p class="desc">Page $page</p>
<p><strong>有效期：</strong>永久</p></div></ul>
<div class="pg">${page > 1 ? link(page - 1, 'prev', '上一页') : ''}<strong>$page</strong>${page < last ? link(page + 1, 'nxt', '下一页') : ''}</div>
</div></div></div>''';
}

/// On [page], at the first of its three pages, Enter on the pager's [next] reached by Tab: the second page loads
/// once while [holds] keeps it back ([asked] lists the pages asked for), the focus on none of the controls focused
/// before ([away], the app bar's button that opens the browser), and a second Enter meanwhile asks for nothing. Once
/// the page arrives, the focus is on its Next, where Enter turns the page again; at the last page Next is off and the
/// focus on [previous]. Nothing is launched ([launched]).
Future<void> _turnPagesFromKeyboard(
  WidgetTester tester, {
  required Finder next,
  required Finder previous,
  required Finder away,
  required Finder page,
  required List<int> asked,
  required Map<int, Completer<void>> holds,
  required List<String> launched,
}) async {
  expect(asked, [1]);
  await _tabTo(tester, next);
  final held = holds[2] = Completer<void>();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await _run(tester);
  expect(asked, [1, 2], reason: 'Enter on Next asks for the second page');
  expect(_focusedIn(away), isFalse, reason: 'the pager went with the page: the focus is not handed to the browser one');

  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await _run(tester);
  expect(asked, [1, 2], reason: 'a second Enter meanwhile asks for nothing more');
  expect(launched, isEmpty, reason: 'nor opens the browser');
  expect(page, findsOneWidget, reason: 'and the page stays');

  held.complete();
  await _run(tester);
  await tester.pumpAndSettle();
  expect(_focusedIn(next), isTrue, reason: 'the page came: the focus is on its Next');

  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await _run(tester);
  await tester.pumpAndSettle();
  expect(asked, [1, 2, 3], reason: 'Enter turns the page again');
  expect(_focusedIn(previous), isTrue, reason: 'the last page: Next is off, the focus on Previous');
  expect(launched, isEmpty);
  expect(tester.takeException(), isNull);
}

/// The forum's task lists, the list of available tasks held back while [hold] is set.
final class _Tasks {
  Completer<void>? hold;
  int available = 0;

  static final Map<String, String> _files = {
    for (final name in ['list_new_x5.html', 'list_doing_complete_x5.html', 'list_done_x5.html'])
      name: File('test/data/task/$name').readAsStringSync(),
  };

  late final cubit = TaskCenterCubit(
    // The account the recorded lists belong to: the lists of another account are not shown.
    currentUid: () => 1031,
    repository: () => TaskCenterRepository(
      getPage: (url) async {
        final item = Uri.parse(url).queryParameters['item'];
        if (item == 'new') {
          available++;
          await hold?.future;
        }
        return _files[switch (item) {
          'new' => 'list_new_x5.html',
          'doing' => 'list_doing_complete_x5.html',
          _ => 'list_done_x5.html',
        }]!;
      },
      getWrite: (url) => throw StateError('nothing is sent'),
    ),
  );
}

/// The forum's answers to the captcha dialog: a captcha, an image, and the check of an answer held back while
/// [hold] is set.
final class _Captcha implements HttpClientAdapter {
  Completer<void>? hold;
  final requests = <Uri>[];

  /// The captchas asked (the script naming each image).
  int get captchas => requests.where((u) => u.queryParameters['action'] == 'update').length;

  static final Uint8List _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    requests.add(uri);
    final query = uri.queryParameters;
    if (query['mod'] != 'seccode') {
      return ResponseBody.fromString('', 404);
    }
    switch (query['action']) {
      case 'update':
        final hash = query['idhash'];
        return ResponseBody.fromString(
          "if(\$('seccode_$hash')) {var string = '<span id=\"vseccode_$hash\"><img "
          'src="misc.php?mod=seccode&update=12345&idhash=$hash" class="vm" alt="" /></span>\';}',
          200,
          headers: {
            Headers.contentTypeHeader: ['application/javascript'],
          },
        );
      case 'check':
        await hold?.future;
        return ResponseBody.fromString(
          '<?xml version="1.0" encoding="utf-8"?><root><![CDATA[succeed]]></root>',
          200,
          headers: {
            Headers.contentTypeHeader: ['text/xml; charset=utf-8'],
          },
        );
      default:
        return ResponseBody.fromBytes(
          _png,
          200,
          headers: {
            Headers.contentTypeHeader: ['image/png'],
          },
        );
    }
  }

  @override
  void close({bool force = false}) {}
}

/// The forum index the add button of the watched forums reads, held back while [hold] is set; not found otherwise.
final class _Index implements HttpClientAdapter {
  Completer<void>? hold;
  int asked = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path == '/forum.php') {
      asked++;
      await hold?.future;
    }
    return ResponseBody.fromString('not found', 404);
  }

  @override
  void close({bool force = false}) {}
}

/// The forum's login: the first form load fails, the next ones are held back while [hold] is set.
final class _Login extends AuthenticationRepository {
  Completer<void>? hold;
  int fetches = 0;

  @override
  AsyncEither<LoginHash> fetchHash() => AsyncEither(() async {
    fetches++;
    if (fetches == 1) {
      return left(HttpRequestFailedException(503));
    }
    await hold?.future;
    return right(const LoginHash(formHash: 'XXXXXXXX', loginHash: 'XXXXXXXX'));
  });
}

final class _Storage extends Fake implements StorageProvider {}

/// The context the themes are built with: they do not read it.
final class _FakeContext extends Fake implements BuildContext {}

/// The end of a thread asking for its new replies as the thread page does: loading until [hold] completes.
final class _ThreadEnd extends StatefulWidget {
  const _ThreadEnd({required this.hold, required this.asked});

  final Completer<void> hold;
  final VoidCallback asked;

  @override
  State<_ThreadEnd> createState() => _ThreadEndState();
}

final class _ThreadEndState extends State<_ThreadEnd> {
  ThreadEdgeStatus _status = ThreadEdgeStatus.idle;

  Future<void> _load() async {
    widget.asked();
    setState(() => _status = ThreadEdgeStatus.loading);
    await widget.hold.future;
    if (mounted) setState(() => _status = ThreadEdgeStatus.idle);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ListView(
      children: [
        ThreadEndCard(floors: 30, status: _status, onReply: () {}, onLoadNewReplies: () => unawaited(_load())),
      ],
    ),
  );
}

/// The forum's words refusing a vote ([_voteRefused]).
const _refusal = '该投票已经关闭或者过期，不能投票';

/// The forum refusing a vote, as its app API answers (plugin 2.6.0).
const _voteRefused = <String, Object?>{
  'ok': 0,
  'api': 1,
  'uid': 1000,
  'formhash': 'XXXXXXXX',
  'type': 'result',
  'schema': 13,
  'kind': 'message',
  'message': _refusal,
  'message_key': 'poll_overdue',
  'url': '',
  'handlekey': '',
  'values': <String, Object?>{},
  'login': 0,
  'alert': 'error',
};

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  setUp(() => KeyboardShortcutsHost.enabledOverride = true);
  tearDown(() => KeyboardShortcutsHost.enabledOverride = null);

  testWidgets('the task center: the refresh of the app bar', (tester) async {
    final tasks = _Tasks();
    addTearDown(tasks.cubit.close);
    await _pumpAbove(tester, TaskCenterPage(controller: tasks.cubit));
    expect(tasks.available, 1);
    expect(find.text(t.taskCenter.apply), findsWidgets, reason: 'the list of available tasks is shown');

    final hold = tasks.hold = Completer<void>();
    final refresh = find.byTooltip(t.taskCenter.refresh);
    await _pressFromKeyboard(
      tester,
      button: refresh,
      page: find.byType(TaskCenterPage),
      loads: () => tasks.available,
      hold: hold,
      meanwhile: () {
        expect(find.text(t.taskCenter.apply), findsWidgets, reason: 'the list stays while it reloads');
        expect(
          find.descendant(of: refresh, matching: find.byType(CircularProgressIndicator)),
          findsOneWidget,
          reason: 'the refresh button shows the load',
        );
      },
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the medal center: the refresh of the app bar', (tester) async {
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

    final hold = held = Completer<void>();
    await _pressFromKeyboard(
      tester,
      button: find.byTooltip(t.medalCenter.refresh),
      page: find.byType(MedalCenterPage),
      loads: () => fetches,
      hold: hold,
    );
    await tester.pumpWidget(const SizedBox());
  });

  group('the update page', () {
    late UpdateCubit updates;
    late int checks;
    late Completer<void> hold;

    setUp(() {
      checks = 0;
      hold = Completer<void>();
      updates = UpdateCubit(
        download: UpdateDownloadCubit(supported: false),
        channel: UpdateChannel.github,
        githubVersionInfo: () {
          checks++;
          return TaskEither(() async {
            await hold.future;
            return right(const {'version': '0.0.1', 'versionCode': 1, 'changelog': ''});
          });
        },
      );
    });
    tearDown(() => updates.close());

    Future<void> pump(WidgetTester tester) => _pumpAbove(
      tester,
      const UpdatePage(),
      wrap: (app) => BlocProvider.value(value: updates, child: app),
    );

    testWidgets('the check button beside the version', (tester) async {
      await pump(tester);
      await _pressFromKeyboard(
        tester,
        button: find.ancestor(
          of: find.text(t.updatePage.checkLatest),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        ),
        page: find.byType(UpdatePage),
        loads: () => checks,
        hold: hold,
      );
      expect(find.text(t.updatePage.alreadyLatest), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the check button of the app bar', (tester) async {
      await pump(tester);
      await _pressFromKeyboard(
        tester,
        button: find.byTooltip(t.updatePage.checkLatest),
        page: find.byType(UpdatePage),
        loads: () => checks,
        hold: hold,
      );
      await tester.pumpWidget(const SizedBox());
    });
  });

  // The image itself refreshes too, as the button beside it.
  for (final image in [false, true]) {
    testWidgets(
      "the captcha dialog: ${image ? 'the image' : 'the refresh beside it'} keeps the focus while the answer is checked",
      (tester) async {
        final forum = _Captcha();
        getIt.registerSingleton<NetErrorSaver>(NetErrorSaver());
        addTearDown(getIt.reset);
        final repository = SecCheckRepository(
          client: () => NetClientProvider.buildNoCookie(
            dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum,
            cookie: CookieProvider.buildEmpty(),
          ),
        );
        const check = SecCheck(seccode: true, seccodeHash: 'cSAapp', modid: 'forum::viewthread');
        SecCheckAnswer? answered;
        await _pumpAbove(
          tester,
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => answered = await showSecCheckDialog(context, check, repository: repository),
                child: const Text('open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await _run(tester);
        await tester.pumpAndSettle();
        expect(forum.captchas, 1);

        final refresh = image
            ? find.byKey(const ValueKey('sec-check-captcha-image'))
            : find.descendant(of: find.byType(SecCheckDialog), matching: find.byTooltip(t.secCheck.refresh)).last;
        await _tabTo(tester, refresh);
        // Typed, then sent with the mouse while the focus stays where the keys left it.
        await tester.enterText(find.byKey(const ValueKey('sec-check-code-field')), 'AB12');
        final hold = forum.hold = Completer<void>();
        await _tabTo(tester, refresh);
        await tester.tap(find.byKey(const ValueKey('sec-check-confirm')));
        await _run(tester);
        expect(forum.requests.where((u) => u.queryParameters['action'] == 'check'), hasLength(1));
        expect(_focusedIn(refresh), isTrue, reason: 'the focus stays on the refresh while the answer is checked');

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await _run(tester);
        expect(forum.captchas, 1, reason: 'no other image while the answer is checked');
        expect(find.byType(SecCheckDialog), findsOneWidget, reason: 'nor anything else: Cancel was not pressed');
        expect(answered, isNull);

        hold.complete();
        await _run(tester);
        await tester.pumpAndSettle();
        expect(find.byType(SecCheckDialog), findsNothing);
        expect(answered?.seccode, 'AB12', reason: 'the answer checked is the one sent');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  group('the add button of the watched forums', () {
    late AppDatabase db;
    late StorageProvider storage;
    late SettingsRepository settings;
    late SettingsBloc settingsBloc;
    late ForumWatchStore store;
    late ForumWatchCubit cubit;
    late ForumHomeRepository forumHome;
    late _Index index;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      index = _Index();
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerFactory<NetClientProvider>(
          () => NetClientProvider.build(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = index),
        );
      await settings.init();
      settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
      store = ForumWatchStore(storage);
      cubit = ForumWatchCubit(store: store, storage: storage, uid: 1000);
      forumHome = ForumHomeRepository();
    });

    tearDown(() async {
      await forumHome.dispose();
      await cubit.close();
      await settingsBloc.close();
      await store.dispose();
      await getIt.reset();
      await settings.dispose();
      await db.close();
    });

    testWidgets('keeps the focus while the forums of the index load', (tester) async {
      await tester.runAsync(cubit.reload);
      await _pumpAbove(
        tester,
        const ForumWatchPage(),
        wrap: (app) => RepositoryProvider<ForumHomeRepository>.value(
          value: forumHome,
          child: MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
              BlocProvider<ForumWatchCubit>.value(value: cubit),
            ],
            child: app,
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('forum-watch-tab-settings')));
      await _run(tester);
      await tester.pumpAndSettle();

      final hold = index.hold = Completer<void>();
      await _pressFromKeyboard(
        tester,
        button: find.byKey(const ValueKey('forum-watch-forum-add')),
        page: find.byType(ForumWatchPage),
        loads: () => index.asked,
        hold: hold,
      );
      expect(find.text(t.general.failedToLoad), findsOneWidget, reason: 'the index could not be read: told');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  });

  for (final dark in [false, true]) {
    testWidgets("the login form's Retry keeps the focus while the form loads (${dark ? 'dark' : 'light'} theme)", (
      tester,
    ) async {
      final forum = _Login();
      final notices = NotificationRepository();
      final sync = AutoNotificationCubit(
        authenticationRepository: forum,
        notificationRepository: notices,
        storageProvider: _Storage(),
      );
      addTearDown(() async {
        await sync.close();
        await notices.dispose();
        await forum.dispose();
      });
      final semantics = tester.ensureSemantics();
      await _pumpAbove(
        tester,
        const LoginPage(),
        theme: dark
            ? AppTheme.makeDark(_FakeContext(), seedColor: null, fontFamily: '')
            : AppTheme.makeLight(_FakeContext(), seedColor: null, fontFamily: ''),
        wrap: (app) => RepositoryProvider<AuthenticationRepository>.value(
          value: forum,
          child: BlocProvider.value(value: sync, child: app),
        ),
      );
      final retry = find.widgetWithText(FilledButton, t.general.retry);
      expect(retry, findsOneWidget, reason: 'the form could not be loaded');

      final hold = forum.hold = Completer<void>();
      final button = find.byType(FilledButton);
      await _pressFromKeyboard(
        tester,
        button: button,
        page: find.byType(LoginPage),
        loads: () => forum.fetches,
        hold: hold,
        meanwhile: () {
          // The form is not checked either: the press sent no login (the form has no username yet).
          expect(find.text(t.loginPage.usernameEmpty), findsNothing, reason: 'no login is sent while the form loads');
          // The button is left on, so its fill is the primary colour: the spinner must not be drawn in it.
          final spinner = find.descendant(of: button, matching: find.byType(CircularProgressIndicator));
          expect(spinner, findsOneWidget, reason: 'the button shows the wait');
          final indicator = tester.widget<CircularProgressIndicator>(spinner);
          final context = tester.element(spinner);
          final ink =
              indicator.valueColor?.value ??
              indicator.color ??
              ProgressIndicatorTheme.of(context).color ??
              Theme.of(context).colorScheme.primary;
          final fill = tester.widget<Material>(find.descendant(of: button, matching: find.byType(Material)).first);
          expect(contrastRatio(ink, fill.color!), greaterThanOrEqualTo(3), reason: 'the spinner shows on the fill');
          expect(tester.getSemantics(button).label, t.loginPage.preparingLogin, reason: 'a screen reader hears why');
        },
      );
      expect(find.widgetWithText(FilledButton, t.loginPage.login), findsOneWidget, reason: 'the form is loaded');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
      semantics.dispose();
    });
  }

  testWidgets('the end of a thread: the button for the new replies keeps the focus while they load', (tester) async {
    var asked = 0;
    final hold = Completer<void>();
    await _pumpAbove(tester, _ThreadEnd(hold: hold, asked: () => asked++));
    await _pressFromKeyboard(
      tester,
      button: find.byKey(const ValueKey('thread-end-new-replies')),
      page: find.byType(_ThreadEnd),
      loads: () => asked,
      hold: hold,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("a poll: its refresh asks nothing while a vote is sent, and the vote's verdict shows", (tester) async {
    final page = File('test/data/poll_multiple_x5.html').readAsStringSync();
    var gets = 0;
    final vote = Completer<Object?>();
    final cubit = PollCubit(
      url: 'poll',
      currentUid: () => 1000,
      repository: () => PollRepository(
        getPage: (_) async {
          gets++;
          return page;
        },
        postForm: (_, _) => vote.future,
      ),
    );
    addTearDown(cubit.close);
    await _pumpAbove(
      tester,
      Scaffold(
        body: SingleChildScrollView(child: PollCard('1', controller: cubit)),
      ),
    );
    expect(gets, 1);
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await _run(tester);

    await tester.tap(find.text(t.pollVoting.refresh));
    await _run(tester);
    expect(gets, 1, reason: 'the poll is not read again under the vote: the vote would lose its verdict');

    vote.complete(_voteRefused);
    await _run(tester);
    await tester.pumpAndSettle();
    expect(find.text(_refusal), findsOneWidget, reason: "the forum's verdict on the vote");
    expect(gets, 2, reason: 'the poll read again after the vote');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  group('the pagers', () {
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

    testWidgets('the title shop', (tester) async {
      final asked = <int>[];
      final holds = <int, Completer<void>>{};
      final cubit = TitleShopCubit(
        currentUid: () => 1000,
        repository: () => TitleShopRepository(
          getPage: (url) async {
            final page = int.tryParse(Uri.parse(url).queryParameters['page'] ?? '') ?? 1;
            asked.add(page);
            await holds[page]?.future;
            return shopPage([buyRow(9000 + page, 'Title $page', '3800')], page: page, last: 3);
          },
          postForm: (_, _) => throw StateError('nothing is bought'),
        ),
      );
      addTearDown(cubit.close);
      await _pumpAbove(tester, TitleShopPage(controller: cubit, imageBuilder: (_) => const SizedBox()));

      await _turnPagesFromKeyboard(
        tester,
        next: _button(t.titleShop.next),
        previous: _button(t.titleShop.previous),
        away: find.byTooltip(t.titleShop.openBrowser),
        page: find.byType(TitleShopPage),
        asked: asked,
        holds: holds,
        launched: launched,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the medal center', (tester) async {
      final asked = <int>[];
      final holds = <int, Completer<void>>{};
      final cubit = MedalCenterCubit(
        currentUid: () => 1000,
        fetchPage: (url) async {
          final page = int.tryParse(Uri.parse(url).queryParameters['page'] ?? '') ?? 1;
          asked.add(page);
          await holds[page]?.future;
          return _medalPage(page, last: 3);
        },
      );
      addTearDown(cubit.close);
      await _pumpAbove(
        tester,
        MedalCenterPage(controller: cubit, imageBuilder: (_) => const SizedBox.square(dimension: 8)),
      );

      await _turnPagesFromKeyboard(
        tester,
        next: _button(t.medalCenter.next),
        previous: _button(t.medalCenter.previous),
        away: find.byTooltip(t.medalCenter.openBrowser),
        page: find.byType(MedalCenterPage),
        asked: asked,
        holds: holds,
        launched: launched,
      );
      await tester.pumpWidget(const SizedBox());
    });
  });
}
