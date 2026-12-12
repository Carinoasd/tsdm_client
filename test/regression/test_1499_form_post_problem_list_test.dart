/// What is wrong with the form of the forms plugin, counted on the bar under it and listed.
///
/// * The bar under the form counts the problems the app finds as the form is now ("5 個問題"), in a live region: what
///   would stop the thread before anything is sent (a required field left empty, an address that is none, a price out
///   of range), followed as the member writes, the forum's own filling counted in (a link of a drive chooses the
///   drive).
/// * A tap opens the list: a line per problem naming the field and the reason, in the order of the form, never what a
///   field holds. A tap on a line closes the list and goes to the field: on screen, the cursor in it.
/// * Sent or previewed with problems, the list opens instead of a message gone after four seconds. What the forum's
///   preview refuses is listed in its words, each until its field is edited: the forum has the last word, the list
///   stops nothing the checks before it let through. A preview come back once a dialog is over the page (back pressed
///   while it was asked) is told as before, the list not put over the dialog.
/// * Beside the forum's editor (the tags alone) nothing changes: no count, told to check the fields marked.
///
/// The plugin's answers of test/data/formpost behind a fake forum; nothing leaves the test.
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
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_controller.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_view.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/models/poll_create.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/post/view/post_edit_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/widgets/app_surface.dart';

const _bob = UserLoginInfo(username: 'Bob', uid: 1001);

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/formpost/$name.json').readAsStringSync()) as Map<String, dynamic>;

/// The music form of forum 11 with [change] made to its only template.
Map<String, dynamic> _music({void Function(Map<String, dynamic> template)? change}) {
  final json = _json('form_new_music');
  change?.call((json['templates'] as List).single as Map<String, dynamic>);
  return json;
}

/// The fake forum: the post form and the form of the forms plugin, the preview, the thread posted.
final class _Forum implements HttpClientAdapter {
  final posts = <(Uri, Map<String, String>)>[];

  /// The form of the forms plugin answered.
  Map<String, dynamic> form = _json('form_new_music');

  /// The answers of the preview, in turn (the last one kept).
  final previews = <Map<String, dynamic>>[_json('preview_ok')];

  /// When set, a preview is answered once it completes.
  Completer<void>? previewGate;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final uri = options.uri;
    final query = uri.queryParameters;
    Object? answer;
    if (options.method == 'GET') {
      if (query['id'] == 'formpost:app' && query['op'] == 'form') {
        answer = form;
      } else if (query['mod'] == 'post' && query['tsdmapp'] == 'json') {
        answer = _json('post_v16_newthread_formpost');
      }
    } else {
      final body = <String, String>{};
      final raw = requestStream == null
          ? ''
          : utf8.decode(await requestStream.fold<List<int>>(<int>[], (a, b) => a..addAll(b)));
      final data = options.data;
      if (data is Map) {
        for (final MapEntry(:key, :value) in data.entries) {
          body['$key'] = '$value';
        }
      } else {
        body.addAll(Uri.splitQueryString(data is String ? data : raw));
      }
      posts.add((uri, body));
      if (query['id'] == 'formpost:preview') {
        await previewGate?.future;
        answer = previews.length > 1 ? previews.removeAt(0) : previews.single;
      } else if (query['mod'] == 'post') {
        answer = _json('write_v13_formpost_ok');
      }
    }
    if (answer == null) {
      return ResponseBody.fromString('<html>not found</html>', 404);
    }
    return ResponseBody.fromString(
      jsonEncode(answer),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// The page gone, its timers done.
Future<void> _unpump(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 3));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

/// The field of the form labelled [label] (its decoration's label).
Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && (w.decoration?.labelText == label || w.decoration?.labelText == '$label *'),
);

/// The choice of one of a list labelled [label].
Finder _select(String label) => find.ancestor(
  of: find.textContaining(RegExp('^${RegExp.escape(label)}( \\*)?\$')),
  matching: find.byType(DropdownButtonFormField<String>),
);

/// The count of the problems on the bar under the form.
final Finder _chip = find.byKey(const ValueKey('form-post-problems'));

/// The count as the app in Traditional Chinese writes it.
String _count(int n) => '$n 個問題';

/// The count [n] shown on the bar.
Finder _onBar(int n) => find.descendant(of: _chip, matching: find.text(_count(n)));

/// The list of the problems, open over the page.
final Finder _list = find.byType(BottomSheet);

Finder _inList(Finder finder) => find.descendant(of: _list, matching: finder);

/// The lines of the list, in order.
List<String> _lines(WidgetTester tester) => [
  for (final tile in tester.widgetList<ListTile>(_inList(find.byType(ListTile)))) (tile.title! as Text).data!,
];

/// Every text the list shows.
String _listText(WidgetTester tester) => [
  for (final text in tester.widgetList<Text>(_inList(find.byType(Text)))) text.data ?? text.textSpan?.toPlainText(),
].join('\n');

/// Whether the cursor (the focus) is in [finder].
bool _focusedIn(WidgetTester tester, Finder finder) {
  final target = tester.element(finder);
  var inside = false;
  FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
    inside = e == target;
    return !inside;
  });
  return inside;
}

/// Whether [finder] is drawn within the form's part of the page.
bool _onScreen(WidgetTester tester, Finder finder) {
  final view = tester.getRect(find.byType(FormPostView));
  final at = tester.getRect(finder);
  return at.top >= view.top && at.bottom <= view.bottom;
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(_chip);
  await tester.pumpAndSettle();
}

/// Close the list without choosing: a tap outside it.
Future<void> _close(WidgetTester tester) async {
  await tester.tapAt(const Offset(5, 5));
  await tester.pumpAndSettle();
}

BuildContext _context(WidgetTester tester) => tester.element(find.byType(PostEditPage));

void main() {
  late AppDatabase db;
  late SettingsRepository settings;
  late _Forum forum;
  late SettingsBloc settingsBloc;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  setUp(() async {
    TsdmAppApi.reset();
    FloodControl.reset();
    FormPostRepository.resetAbsence();
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    forum = _Forum();
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<LocalDraftStore>(LocalDraftStore.memory())
      ..registerSingleton<RecentEmojiStore>(RecentEmojiStore.memory())
      ..registerFactory<NetClientProvider>(
        () => NetClientProvider.buildNoCookie(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
      );
    await settings.init();
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
  });

  tearDown(() async {
    await settingsBloc.close();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  /// The editor of a new thread in forum [fid], on a window of [size]: tall enough for the whole form unless given.
  Future<void> pump(
    WidgetTester tester, {
    String fid = '11',
    Size size = const Size(1000, 4000),
    ThreadModeTransfer? transfer,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = AuthenticationRepository(user: _bob);
    addTearDown(auth.dispose);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('below the editor')),
        ),
        GoRoute(
          path: ScreenPaths.editPost,
          name: ScreenPaths.editPost,
          builder: (_, state) => PostEditPage(
            editType: PostEditType.newThread,
            fid: state.pathParameters['fid']!,
            tid: null,
            pid: null,
            transfer: state.extra as ThreadModeTransfer?,
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      TranslationProvider(
        child: RepositoryProvider<AuthenticationRepository>.value(
          value: auth,
          child: BlocProvider<SettingsBloc>.value(
            value: settingsBloc,
            child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
          ),
        ),
      ),
    );
    unawaited(
      router.pushNamed(
        ScreenPaths.editPost,
        pathParameters: {'editType': '${PostEditType.newThread.index}', 'fid': fid},
        extra: transfer,
      ),
    );
    await _settle(tester);
  }

  Future<void> choose(WidgetTester tester, String label, String item) async {
    await tester.tap(_select(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  /// Fill what the music form requires, and its tags.
  Future<void> fillRequired(WidgetTester tester) async {
    await tester.enterText(_field('标题'), 'AP290 測試');
    await choose(tester, '网盘', '百度网盘');
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.enterText(_field('介绍'), '介紹');
    await tester.enterText(_field('网盘链接'), 'https://pan.baidu.com/s/1abc');
    await tester.enterText(_field('书名'), '书');
    await tester.enterText(_field('小说作者'), '作者');
    await tester.pumpAndSettle();
  }

  testWidgets('a new form: what is missing counted on the bar in a live region, the count following the form', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    // The title, the drive, bought or not, the intro, the link. The tags come from the title the forum makes.
    expect(_onBar(5), findsOneWidget);
    expect(
      tester.getSemantics(_chip),
      isSemantics(label: _count(5), isLiveRegion: true, isButton: true, hasTapAction: true),
    );
    await tester.enterText(_field('标题'), 'AP290 測試');
    await tester.pump();
    expect(_onBar(4), findsOneWidget);
    expect(tester.getSemantics(_chip), isSemantics(label: _count(4), isLiveRegion: true));
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.pump();
    expect(_onBar(3), findsOneWidget);
    await tester.enterText(_field('介绍'), '介紹');
    await tester.pump();
    expect(_onBar(2), findsOneWidget);
    // Not an address yet: still a problem of the link.
    await tester.enterText(_field('网盘链接'), 'pan.baidu.com/s/1abc');
    await tester.pump();
    expect(_onBar(2), findsOneWidget);
    // The forum chooses the drive of a link itself: the drive left empty is no problem then.
    await tester.enterText(_field('网盘链接'), 'https://pan.baidu.com/s/1abc');
    await tester.pump();
    expect(_chip, findsNothing, reason: 'nothing left: no count');
    // Back as soon as something is wrong again.
    await tester.enterText(_field('标题'), '');
    await tester.pump();
    expect(_onBar(1), findsOneWidget);
    expect(forum.posts, isEmpty, reason: 'counted by the app, nothing asked');
    semantics.dispose();
    await _unpump(tester);
  });

  testWidgets('the list: a line per problem in the order of the form, the field named and the reason, never what a '
      'field holds', (tester) async {
    await pump(tester);
    await tester.enterText(_field('网盘链接'), 'pan.example.com/s/1abc 提取码 k9x2');
    await tester.enterText(_field('作品名称'), '不公開的作品名');
    await tester.pump();
    await _open(tester);
    final tr = _context(tester).t.formPost;
    expect(_inList(find.text(_count(5))), findsOneWidget);
    expect(_lines(tester), [
      tr.required(label: '标题'),
      tr.required(label: '网盘'),
      tr.required(label: '是否自购'),
      tr.required(label: '介绍'),
      tr.url(label: '网盘链接'),
    ]);
    final shown = _listText(tester);
    expect(shown, isNot(contains('pan.example.com')));
    expect(shown, isNot(contains('k9x2')));
    expect(shown, isNot(contains('不公開的作品名')));
    await _close(tester);
    expect(_list, findsNothing);
    expect(forum.posts, isEmpty);
    await _unpump(tester);
  });

  testWidgets('a problem tapped on a phone: the list closes, its field comes on screen with the cursor in it', (
    tester,
  ) async {
    await pump(tester, size: const Size(400, 800));
    final tr = _context(tester).t.formPost;
    expect(_onScreen(tester, _field('网盘链接')), isFalse, reason: 'far below the first screen of the form');
    await _open(tester);
    await tester.tap(_inList(find.text(tr.required(label: '网盘链接'))));
    await tester.pumpAndSettle();
    expect(_list, findsNothing);
    expect(_onScreen(tester, _field('网盘链接')), isTrue);
    expect(_focusedIn(tester, _field('网盘链接')), isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    // A field that is no text, above the screen now: on screen, the focus on it, the keyboard gone.
    expect(_onScreen(tester, _select('网盘')), isFalse);
    await _open(tester);
    await tester.tap(_inList(find.text(tr.required(label: '网盘'))));
    await tester.pumpAndSettle();
    expect(_onScreen(tester, _select('网盘')), isTrue);
    expect(_focusedIn(tester, _select('网盘')), isTrue);
    expect(tester.testTextInput.isVisible, isFalse);

    // The link again: what the keyboard types goes into it.
    await _open(tester);
    await tester.tap(_inList(find.text(tr.required(label: '网盘链接'))));
    await tester.pumpAndSettle();
    expect(_onScreen(tester, _field('网盘链接')), isTrue);
    tester.testTextInput.enterText('https://example.com/s/1abc');
    await tester.pump();
    expect(tester.widget<TextField>(_field('网盘链接')).controller!.text, 'https://example.com/s/1abc');
    // An address now, and the forum chooses the drive of a link itself.
    expect(_onBar(3), findsOneWidget);

    // From a field with the cursor in it to another far above: that one on screen, the cursor in it.
    expect(_onScreen(tester, _field('标题')), isFalse);
    await _open(tester);
    expect(_lines(tester), [tr.required(label: '标题'), tr.required(label: '是否自购'), tr.required(label: '介绍')]);
    await tester.tap(_inList(find.text(tr.required(label: '标题'))));
    await tester.pumpAndSettle();
    expect(_onScreen(tester, _field('标题')), isTrue);
    expect(_focusedIn(tester, _field('标题')), isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    // The list closed without a choice: the cursor is in no field, the form stays where it is.
    final at = tester.getTopLeft(_field('标题'));
    await _open(tester);
    await _close(tester);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.getTopLeft(_field('标题')), at);
    expect(tester.takeException(), isNull);
    await _unpump(tester);
  });

  testWidgets('sent with problems: the list opened instead of a passing message, the fields marked, nothing sent', (
    tester,
  ) async {
    await pump(tester);
    final tr = _context(tester).t.formPost;
    await tester.showKeyboard(_field('作品名称'));
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    expect(forum.posts, isEmpty);
    expect(_list, findsOneWidget);
    expect(_lines(tester), hasLength(5));
    expect(find.text(tr.checkFields), findsNothing);
    // On its field too.
    expect(find.text(tr.required(label: '标题')), findsNWidgets(2));
    // The field typed in lets go: it would come back on screen with the keyboard once the list is closed.
    expect(tester.testTextInput.isVisible, isFalse);
    await _close(tester);
    expect(tester.testTextInput.isVisible, isFalse);

    // The preview asked with problems: the same list.
    await tester.tap(find.byKey(const ValueKey('form-post-preview')));
    await _settle(tester);
    expect(forum.posts, isEmpty);
    expect(_lines(tester), hasLength(5));
    await tester.tap(_inList(find.text(tr.required(label: '标题'))));
    await tester.pumpAndSettle();
    expect(_focusedIn(tester, _field('标题')), isTrue);
    await _unpump(tester);
  });

  testWidgets("the forum's preview refuses: its errors listed in its words, each until its field is edited", (
    tester,
  ) async {
    forum.previews
      ..clear()
      ..addAll([_json('preview_errors'), _json('preview_ok')]);
    await pump(tester);
    await fillRequired(tester);
    expect(_chip, findsNothing, reason: 'the app finds nothing wrong');
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    expect(forum.posts.single.$1.queryParameters['id'], 'formpost:preview');
    expect(_lines(tester), ['「标题」为必填', '「介绍」为必填', '「网盘链接」必须是 http:// 或 https:// 开头的网址']);
    await _close(tester);
    expect(_onBar(3), findsOneWidget);
    // Edited: the app cannot tell whether the forum takes it now, its error goes until the forum is asked again.
    await tester.enterText(_field('介绍'), '介紹 改');
    await tester.pump();
    expect(_onBar(2), findsOneWidget);
    await _open(tester);
    expect(_lines(tester), ['「标题」为必填', '「网盘链接」必须是 http:// 或 https:// 开头的网址']);
    await _close(tester);

    // The list stops nothing: sent again, the forum is asked again and takes the form.
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    expect(forum.posts, hasLength(2));
    expect(_list, findsNothing);
    expect(find.text('確定'), findsWidgets, reason: 'the thread is confirmed');
    await tester.tap(find.text('確定').last);
    await _settle(tester);
    expect(forum.posts.last.$1.queryParameters['topicsubmit'], 'yes');
    await _unpump(tester);
  });

  testWidgets("the forum's preview refusing once a dialog is over the page (back pressed while it was asked): no list "
      'over the dialog, nothing gone to behind it', (tester) async {
    forum
      ..previews.clear()
      ..previews.addAll([_json('preview_errors'), _json('preview_ok')])
      ..previewGate = Completer<void>();
    await pump(tester);
    await fillRequired(tester);
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    // The progress line running while the forum is asked: no settling.
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(forum.posts.single.$1.queryParameters['id'], 'formpost:preview');
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final keep = find.byKey(const ValueKey('leave-edit-keep'));
    expect(keep, findsOneWidget);
    forum.previewGate!.complete();
    await _settle(tester);
    // The dialog answers first: no list over it, whose line tapped would put the cursor into a field behind it.
    expect(_list, findsNothing);
    expect(keep, findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.context?.widget, isNot(isA<EditableText>()));
    expect(tester.testTextInput.isVisible, isFalse);
    expect(forum.posts, hasLength(1), reason: 'refused: nothing sent');
    // Told as before the list: to check the fields marked, the count on the bar, the list a tap away once the dialog is
    // gone.
    expect(find.text(_context(tester).t.formPost.checkFields), findsOneWidget);
    expect(find.text('「网盘链接」必须是 http:// 或 https:// 开头的网址'), findsOneWidget);
    await tester.tap(keep);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('leave-edit-keep')), findsNothing);
    // The message gone from over the bar.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(_onBar(3), findsOneWidget);
    await _open(tester);
    expect(_lines(tester), hasLength(3));
    await _close(tester);
    await _unpump(tester);
  });

  testWidgets('the tags the title of the preview gives none of: listed first, a tap goes to the tag', (tester) async {
    await pump(tester);
    final tr = _context(tester).t.formPost;
    await tester.enterText(_field('标题'), 'AP290 測試');
    await choose(tester, '网盘', '百度网盘');
    await tester.tap(find.widgetWithText(ChoiceChip, '是'));
    await tester.enterText(_field('介绍'), '介紹');
    await tester.enterText(_field('网盘链接'), 'https://pan.baidu.com/s/1abc');
    await tester.pumpAndSettle();
    expect(_chip, findsNothing, reason: 'the title the forum makes is not known yet');
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    expect(forum.posts.single.$1.queryParameters['id'], 'formpost:preview');
    expect(_lines(tester), [tr.required(label: '书名'), tr.required(label: '小说作者')]);
    await tester.tap(_inList(find.text(tr.required(label: '小说作者'))));
    await tester.pumpAndSettle();
    expect(_focusedIn(tester, _field('小说作者')), isTrue);
    await tester.enterText(_field('小说作者'), '作者');
    await tester.pump();
    expect(_onBar(1), findsOneWidget);
    await _unpump(tester);
  });

  testWidgets('the price out of range: listed with its name, a tap goes to it', (tester) async {
    final json = _json('form_new_music');
    forum.form = {
      ...json,
      'price': {...json['price'] as Map<String, dynamic>, 'max': 100},
    };
    await pump(tester);
    final t = _context(tester).t;
    expect(_onBar(5), findsOneWidget, reason: 'no price is a price the forum takes');
    await tester.enterText(find.byKey(const ValueKey('form-post-price')), '500');
    await tester.pump();
    expect(_onBar(6), findsOneWidget);
    await _open(tester);
    final line = t.general.labelValue(
      label: t.formPost.price(unit: '天使币'),
      value: t.formPost.priceRange(max: 100),
    );
    expect(_lines(tester).last, line);
    expect(_listText(tester), isNot(contains('500')));
    await tester.tap(_inList(find.text(line)));
    await tester.pumpAndSettle();
    expect(_focusedIn(tester, find.byKey(const ValueKey('form-post-price'))), isTrue);
    await _unpump(tester);
  });

  testWidgets('while the forum is asked for its preview: the list is not opened from the bar', (tester) async {
    forum
      ..form = _music(change: (t) => t['allow_editor'] = 1)
      ..previewGate = Completer<void>();
    await pump(tester);
    await tester.enterText(_field('标题'), 'AP290 選了編輯器');
    await tester.pump();
    expect(_onBar(4), findsOneWidget);
    // To the forum's editor: the forum is asked for the title and the post it makes of the form so far.
    await tester.tap(find.byKey(const ValueKey('form-post-toggle')));
    await tester.pump();
    await tester.tap(_chip, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(_list, findsNothing);
    forum.previewGate!.complete();
    await _settle(tester);
    // Written with the forum's editor now: the form's fields are not sent, nothing of them is counted.
    expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
    expect(_chip, findsNothing);
    await _unpump(tester);
  });

  testWidgets("beside the forum's editor (the tags alone): no count on the bar, told to check the fields marked", (
    tester,
  ) async {
    forum.form = _json('form_new_booktag');
    await pump(
      tester,
      fid: '2',
      transfer: const ThreadModeTransfer(uid: 1001, fid: '2', subject: '專輯標題', body: '內文內文內文內文'),
    );
    final tr = _context(tester).t.formPost;
    expect(find.byKey(const ValueKey('form-post-view')), findsNothing);
    expect(_chip, findsNothing);
    await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
    await _settle(tester);
    expect(forum.posts, isEmpty, reason: 'the required tag is empty');
    expect(_list, findsNothing);
    expect(find.text(tr.checkFields), findsOneWidget);
    expect(find.text(tr.required(label: '专辑')), findsOneWidget);
    await _unpump(tester);
  });

  /// The form [c] alone with the count of its problems on a bar under it, on a phone.
  Future<void> pumpForm(WidgetTester tester, FormPostController c) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(c.dispose);
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: Scaffold(
            body: FormPostView(
              controller: c,
              repository: FormPostRepository(
                currentUid: () => 1001,
                get: (_) async => null,
                post: (_, _) async => null,
              ),
              fid: '11',
            ),
            bottomNavigationBar: Align(
              alignment: AlignmentDirectional.centerEnd,
              heightFactor: 1,
              child: FormPostProblemsChip(controller: c),
            ),
          ),
        ),
      ),
    );
  }

  /// What the app's own checks find in [c], the kind of each problem for its words.
  Map<String, String> found(FormPostController c) => c.issues(
    describe: (issue, label) => '$label: ${issue.kind.name}',
    required: (label) => '$label: required',
    priceIssue: (_) => null,
  );

  testWidgets('a problem of a field of a group not shown: the group is shown, the field gone to', (tester) async {
    final json = _json('form_new_epub295');
    for (final f in ((json['templates'] as List).single as Map<String, dynamic>)['fields'] as List) {
      if ((f as Map<String, dynamic>)['key'] == 'link3') f['required'] = 1;
    }
    final c = FormPostController(FormPostDefinition.fromJson(json)!, fid: 11, en: false);
    await pumpForm(tester, c);
    final tr = tester.element(find.byType(FormPostView)).t.formPost;
    expect([for (var i = 0; i < c.more!.groups.length; i++) c.moreShown(i)], everyElement(isFalse));
    expect(_field('下载链接 3'), findsNothing);
    await _open(tester);
    // The last of eight: more than the list shows at once on a phone, scrolled to.
    expect(_inList(find.text(_count(8))), findsOneWidget);
    final last = _inList(find.text(tr.required(label: '下载链接 3')));
    expect(last, findsNothing);
    await tester.scrollUntilVisible(last, 80, scrollable: _inList(find.byType(Scrollable)));
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(_list, findsNothing);
    expect([for (var i = 0; i < c.more!.groups.length; i++) c.moreShown(i)], [false, true, false, false]);
    expect(_onScreen(tester, _field('下载链接 3')), isTrue);
    expect(_focusedIn(tester, _field('下载链接 3')), isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    // A field of several boxes: the cursor into its first one.
    c.setValue(c.template!.field('cover')!, 'not an address\nhttps://example.com/b.jpg');
    await tester.pump();
    await _open(tester);
    await tester.tap(_inList(find.text(tr.url(label: '封面图片网址'))));
    await tester.pumpAndSettle();
    final box = find.widgetWithText(TextField, 'not an address');
    expect(_onScreen(tester, box), isTrue);
    expect(_focusedIn(tester, box), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the list follows the form while open; what the forum tells of the form as a whole is listed last and '
      'shown above the form', (tester) async {
    final c = FormPostController(FormPostDefinition.fromJson(_json('form_new_music'))!, fid: 11, en: false);
    await pumpForm(tester, c);
    final tr = tester.element(find.byType(FormPostView)).t.formPost;
    // Of a field the form does not show, and of none: the form's own, a line each (a blank line no problem).
    c.showErrors(const [FormPostError('store_other', '「其他商店」太长'), FormPostError('nowhere', '产生的标题太长，请精简「标题」\n')]);
    await tester.pump();
    await tester.drag(find.byType(FormPostView), const Offset(0, -5000));
    await tester.pumpAndSettle();
    expect(find.byType(AppNoticeBanner).hitTestable(), findsNothing, reason: 'the end of the form is on screen');
    await _open(tester);
    expect(_inList(find.text(_count(7))), findsOneWidget);
    expect(_lines(tester).first, tr.required(label: '标题'));
    // The form changes under the list (an image gone up, a product read): the list is that of the form as it is.
    c.setValue(c.template!.field('title')!, 'AP290 測試');
    await tester.pump();
    expect(_inList(find.text(_count(6))), findsOneWidget);
    expect(_lines(tester), [
      tr.required(label: '网盘'),
      tr.required(label: '是否自购'),
      tr.required(label: '介绍'),
      tr.required(label: '网盘链接'),
      '「其他商店」太长',
      '产生的标题太长，请精简「标题」',
    ]);
    await tester.tap(_inList(find.text('产生的标题太长，请精简「标题」')));
    await tester.pumpAndSettle();
    expect(_list, findsNothing);
    expect(_onScreen(tester, find.byType(AppNoticeBanner)), isTrue);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets("a problem of a field the form does not show: listed as the form's, a place to go to only once a "
      'check wrote it above the form', (tester) async {
    // The code of the second drive required: the forum gives a second address pasted into the first link to the
    // second one, whose fields it then shows; the form shows them only once their drive is chosen.
    final c = FormPostController(
      FormPostDefinition.fromJson(
        _music(
          change: (t) {
            for (final f in t['fields'] as List) {
              if ((f as Map<String, dynamic>)['key'] == 'code2') f['required'] = 1;
            }
          },
        ),
      )!,
      fid: 11,
      en: false,
    );
    await pumpForm(tester, c);
    final tr = tester.element(find.byType(FormPostView)).t.formPost;
    c
      ..setValue(c.template!.field('title')!, 'AP290 測試')
      ..setValue(c.template!.field('selfbuy')!, '是')
      ..setValue(c.template!.field('intro')!, '介紹')
      ..setValue(c.template!.field('link')!, 'https://pan.baidu.com/s/1abc https://mega.nz/file/1abc');
    await tester.pump();
    expect(_field('网盘 2 提取码'), findsNothing);
    expect(_onBar(1), findsOneWidget);
    await _open(tester);
    final line = _inList(find.text(tr.required(label: '网盘 2 提取码')));
    expect(_lines(tester), [tr.required(label: '网盘 2 提取码')]);
    await tester.tap(line);
    await tester.pumpAndSettle();
    expect(_list, findsOneWidget, reason: 'nowhere to go to: the list stays');
    await _close(tester);

    // Checked (sent): written above the form, where the tap goes.
    c.showIssues(found(c));
    await tester.pump();
    await tester.drag(find.byType(FormPostView), const Offset(0, -5000));
    await tester.pumpAndSettle();
    expect(find.byType(AppNoticeBanner).hitTestable(), findsNothing);
    await _open(tester);
    await tester.tap(line);
    await tester.pumpAndSettle();
    expect(_list, findsNothing);
    expect(_onScreen(tester, find.byType(AppNoticeBanner)), isTrue);
    expect(tester.takeException(), isNull);
  });

  test('the problems of the form: in its order; what the forum told where the app finds nothing wrong, until its '
      'field is edited or hidden; a mark of the app alone is none', () {
    final c = FormPostController(FormPostDefinition.fromJson(_json('form_new_music'))!, fid: 11, en: false);
    addTearDown(c.dispose);
    FormPostField f(String key) => c.template!.field(key)!;

    expect(c.problems(found(c)).keys, ['title', 'drive', 'selfbuy', 'intro', 'link']);
    expect(
      c.problems(const {'': 'f', '_price': 'p', 'link': 'l', 'fpbt_author': 'a', 'title': 't', 'fpbt_book': 'b'}).keys,
      ['fpbt_book', 'fpbt_author', 'title', 'link', '_price', ''],
    );

    // Marked by the app's own check, then put right from another field: the forum chooses the drive of the link. The
    // drive is still marked (not edited) and no problem.
    c
      ..showIssues(found(c))
      ..setValue(f('link'), 'https://pan.baidu.com/s/1abc');
    expect(c.errors.keys, containsAll(<String>['title', 'drive', 'selfbuy', 'intro']));
    expect(c.problems(found(c)).keys, ['title', 'selfbuy', 'intro']);
    expect(c.problems(const {}), isEmpty);

    // The forum's preview: its words where the app finds nothing wrong, the app's own where it does; of a field the
    // form hides and of none, the form's.
    c.showErrors(const [
      FormPostError('title', 'forum on the title'),
      FormPostError('code', 'forum on the code'),
      FormPostError('code', 'and again'),
      FormPostError('store_other', 'forum on a field hidden'),
      FormPostError('nowhere', 'forum on no field'),
    ]);
    expect(c.problems(found(c)), {
      'title': '标题: required',
      'selfbuy': '是否自购: required',
      'intro': '介绍: required',
      'code': 'forum on the code\nand again',
      '': 'forum on a field hidden\nforum on no field',
    });
    expect(c.problems(found(c)).keys, ['title', 'selfbuy', 'intro', 'code', '']);
    // Edited: the app cannot tell whether the forum takes it now. The form's own stays until the next check.
    c.setValue(f('code'), 'ab12');
    expect(c.problems(found(c)).keys, ['title', 'selfbuy', 'intro', '']);
    c.clearErrors();
    expect(c.problems(found(c)).keys, ['title', 'selfbuy', 'intro']);

    // Told of a field the form hides since (the second drive chosen, then not): not sent, nowhere to go to.
    c
      ..setValue(f('drive2'), 'MEGA')
      ..showErrors(const [FormPostError('code2', 'forum on the second code')]);
    expect(c.problems(found(c)).keys, ['title', 'selfbuy', 'intro', 'link2', 'code2']);
    c.setValue(f('drive2'), '');
    expect(c.errors, containsPair('code2', 'forum on the second code'));
    expect(c.problems(found(c)).keys, ['title', 'selfbuy', 'intro']);

    // Another template chosen, or the same form checked by the app: nothing of the forum's is left.
    c
      ..showErrors(const [FormPostError('code', 'forum on the code')])
      ..showIssues(const {'code': 'marked by the app'});
    expect(c.problems(const {}), isEmpty);
  });

  test('the group of a field gone to is shown once; a field of no group shows none; a form disposed, nothing', () {
    final c = FormPostController(FormPostDefinition.fromJson(_json('form_new_epub295'))!, fid: 11, en: false);
    addTearDown(c.dispose);
    List<bool> shown() => [for (var i = 0; i < c.more!.groups.length; i++) c.moreShown(i)];
    var told = 0;
    c
      ..addListener(() => told++)
      ..showMoreOf('code3');
    expect(shown(), [false, true, false, false]);
    expect(told, 1);
    c
      ..showMoreOf('link3')
      ..showMoreOf('link')
      ..showMoreOf('book')
      ..showMoreOf('_price')
      ..showMoreOf('');
    expect(shown(), [false, true, false, false]);
    expect(told, 1);
    // A form without groups.
    final music = FormPostController(FormPostDefinition.fromJson(_json('form_new_music'))!, fid: 11, en: false);
    addTearDown(music.dispose);
    music
      ..addListener(() => told++)
      ..showMoreOf('link2');
    expect(told, 1);
    // The list open while another account signs in: the page drops the form, the line tapped then goes nowhere.
    final gone = FormPostController(FormPostDefinition.fromJson(_json('form_new_epub295'))!, fid: 11, en: false)
      ..dispose();
    expect(() => gone.showMoreOf('code3'), returnsNormally);
    expect(gone.moreShown(1), isFalse);
  });
}
