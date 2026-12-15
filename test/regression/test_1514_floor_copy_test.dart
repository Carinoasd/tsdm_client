/// The floor's own buttons copy (the owner's request: "另外樓層的按鈕可以複製"):
///
/// 1. the floor number "#N" copies the floor's link with a tap, as the web page does, offline too; a floor without a
///    link keeps a plain badge; a hot reply still goes to its floor with a tap and copies with a long press or a
///    secondary click, and with a tap offline, where it cannot go there;
/// 2. "copy text" is in the floor's menu itself, right before the sheet of sharing and copying, online and offline,
///    with a link or without; the sheet keeps the copies for a floor without a link, the ways needing the link only
///    with one, and no second "copy text".
///
/// Synthetic floors only: no network.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread/v1/bloc/thread_bloc.dart';
import 'package:tsdm_client/features/thread/v1/repository/thread_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/widgets/card/post_card/post_card.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// Answers a picture of one pixel to every request; nothing leaves the test.
final class _ImageServer implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromBytes(
    _png,
    200,
    headers: {
      Headers.contentTypeHeader: ['image/png'],
    },
  );

  @override
  void close({bool force = false}) {}
}

/// Let the real work (the database, the pictures) and the frames go on.
Future<void> _settle(WidgetTester tester, {int rounds = 10}) async {
  await tester.runAsync(() async {
    for (var i = 0; i < rounds; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
    }
  });
  await tester.pump();
}

/// A menu, a sheet or a dialog opened or closed: its transition, then what loads.
Future<void> _navigated(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await _settle(tester);
}

/// Floor [floor] of a thread, with its link unless [linked] is false; [hot] its copy as a hot reply.
Post _floor(int floor, {bool linked = true, bool hot = false}) => Post(
  postID: '${2000 + floor}',
  postFloor: hot ? null : floor,
  hot: hot,
  hotFloor: hot ? floor : null,
  author: const User(name: 'Alice', uid: '1000', url: 'https://example.com/home.php?mod=space&uid=1000'),
  publishTime: DateTime(2026, 12),
  data: 'floor $floor text',
  replyAction: null,
  rateAction: null,
  lastEditUsername: null,
  lastEditTime: null,
  shareLink: linked ? 'https://example.com/forum.php?mod=redirect&goto=findpost&ptid=1000&pid=${2000 + floor}' : null,
  page: 1,
  isDraft: false,
  packetAllTaken: false,
);

/// The thread on screen: its floors as told ([show]), the events asked of it recorded, not run.
final class _ThreadBloc extends ThreadBloc {
  _ThreadBloc()
    : super(
        tid: '1000',
        pid: null,
        onlyVisibleUid: null,
        reverseOrder: null,
        exactOrder: null,
        threadRepository: ThreadRepository(),
        currentUid: () => 1000,
      );

  final asked = <ThreadEvent>[];

  @override
  void add(ThreadEvent event) => asked.add(event);

  void show(List<Post> posts, {DateTime? offlineSavedAt}) =>
      emit(state.copyWith(status: ThreadStatus.success, postList: posts, offlineSavedAt: offlineSavedAt));
}

void main() {
  late Directory tmp;
  late AppDatabase db;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;

  /// What was put on the clipboard last.
  String? copied;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
    tmp = Directory.systemTemp.createTempSync('tsdm_floor_copy_');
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

  tearDownAll(() => tmp.delete(recursive: true));

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _ImageServer())),
      );
    await settings.init();
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
    copied = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
    await settingsBloc.close();
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  /// [posts] as the floors of a thread page with [thread] above them, or of a notice (no thread) without one.
  Future<void> pumpFloors(WidgetTester tester, List<Post> posts, {_ThreadBloc? thread}) async {
    tester.view
      ..physicalSize = const Size(1200, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: SingleChildScrollView(child: Column(children: [for (final post in posts) PostCard(post)])),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<SettingsBloc>.value(value: settingsBloc),
          if (thread != null) BlocProvider<ThreadBloc>.value(value: thread),
        ],
        child: TranslationProvider(
          child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
        ),
      ),
    );
    await _settle(tester);
  }

  /// A thread on screen showing [posts], read back from an offline copy when [offline].
  _ThreadBloc threadOf(List<Post> posts, {bool offline = false}) {
    final thread = _ThreadBloc()..show(posts, offlineSavedAt: offline ? DateTime(2026, 12) : null);
    addTearDown(thread.close);
    return thread;
  }

  String hotLabel(int floor) => '${tr.postCard.hotReply} #$floor';

  group('1. the floor number', () {
    testWidgets('a tap on "#3" copies the floor link, as the web page does, and says so', (tester) async {
      final floor = _floor(3);
      await pumpFloors(tester, [floor]);
      expect(find.byTooltip(tr.postCard.share), findsOneWidget);

      await tester.tap(find.text('#3'));
      await _settle(tester);
      expect(copied, floor.shareLink);
      expect(find.text(tr.general.copiedToClipboard), findsOneWidget);
    });

    testWidgets('a floor without a link: a plain badge, a tap copies nothing', (tester) async {
      await pumpFloors(tester, [_floor(3, linked: false)]);
      expect(find.byTooltip(tr.postCard.share), findsNothing);

      await tester.tap(find.text('#3'));
      await _settle(tester);
      expect(copied, isNull);
    });

    testWidgets('a target of 48 by 48, read as a button: the badge where it was, the header no taller', (tester) async {
      await pumpFloors(tester, [_floor(3), _floor(4, linked: false)]);
      Rect badgeOf(String label) =>
          tester.getRect(find.ancestor(of: find.text(label), matching: find.byType(DecoratedBox)).first);
      Rect headerOf(String label) =>
          tester.getRect(find.ancestor(of: find.text(label), matching: find.byType(Row)).first);

      final target = tester.getSize(find.byTooltip(tr.postCard.share));
      expect(target.width, greaterThanOrEqualTo(48));
      expect(target.height, greaterThanOrEqualTo(48));
      expect(headerOf('#3').height, headerOf('#4').height);
      expect(badgeOf('#3').size, badgeOf('#4').size);
      expect(badgeOf('#3').topRight - headerOf('#3').topRight, badgeOf('#4').topRight - headerOf('#4').topRight);

      final handle = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.byTooltip(tr.postCard.share)),
        isSemantics(isButton: true, hasTapAction: true, tooltip: tr.postCard.share, label: '#3'),
      );
      handle.dispose();
    });

    testWidgets('a hot reply whose floor is not known: a tap copies its link, as on another floor', (tester) async {
      final hot = _floor(12, hot: true).copyWith(hotFloor: null);
      final thread = threadOf([_floor(1), hot]);
      await pumpFloors(tester, [_floor(1), hot], thread: thread);
      await tester.tap(find.text(tr.postCard.hotReply));
      await _settle(tester);
      expect(copied, hot.shareLink);
      expect(thread.asked, isEmpty);
    });

    testWidgets('a hot reply: a tap still goes to its floor, a long press or a secondary click copies its link', (
      tester,
    ) async {
      final hot = _floor(12, hot: true);
      final thread = threadOf([_floor(1), hot]);
      await pumpFloors(tester, [_floor(1), hot], thread: thread);
      expect(find.byTooltip(tr.postCard.jumpToHotFloor), findsOneWidget);

      await tester.tap(find.text(hotLabel(12)));
      await _settle(tester);
      expect(thread.asked, [ThreadJumpToFloorRequested(12, pid: hot.postID)]);
      expect(copied, isNull);

      await tester.longPress(find.text(hotLabel(12)));
      await _settle(tester);
      expect(copied, hot.shareLink);

      copied = null;
      await tester.tap(find.text(hotLabel(12)), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
      await _settle(tester);
      expect(copied, hot.shareLink);
      expect(find.text(tr.postCard.shareAndCopy), findsNothing, reason: 'the badge took it, not the floor menu');
      expect(thread.asked, hasLength(1), reason: 'went to the floor once only');
    });

    testWidgets('offline: "#3" copies too, and the tap of a hot reply copies, not going anywhere', (tester) async {
      final floor = _floor(3);
      final hot = _floor(12, hot: true);
      final thread = threadOf([floor, hot], offline: true);
      await pumpFloors(tester, [floor, hot], thread: thread);

      await tester.tap(find.text('#3'));
      await _settle(tester);
      expect(copied, floor.shareLink);

      expect(find.byTooltip(tr.postCard.jumpToHotFloor), findsNothing);
      await tester.tap(find.text(hotLabel(12)));
      await _settle(tester);
      expect(copied, hot.shareLink);
      expect(thread.asked, isEmpty);
    });
  });

  group('2. the floor menu', () {
    /// Open the menu of the first floor, its labels in order.
    Future<List<String>> openMenu(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.adaptive.more).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      return tester
          .widgetList<Text>(
            find.descendant(of: find.byWidgetPredicate((w) => w is PopupMenuItem), matching: find.byType(Text)),
          )
          .map((e) => e.data ?? '')
          .toList();
    }

    Future<void> openSheet(WidgetTester tester) async {
      await openMenu(tester);
      await tester.tap(find.text(tr.postCard.shareAndCopy));
      await _navigated(tester);
    }

    testWidgets('"copy text" is in the menu itself, right before the sheet, and opens the dialog of the floor text', (
      tester,
    ) async {
      await pumpFloors(tester, [_floor(3)]);
      final labels = await openMenu(tester);
      final at = labels.indexOf(tr.postCard.copyText);
      expect(at, isNonNegative);
      expect(labels[at + 1], tr.postCard.shareAndCopy);
      expect(labels.first, 'Alice #3', reason: 'the header line as it is');

      await tester.tap(find.text(tr.postCard.copyText));
      await _navigated(tester);
      expect(find.text(tr.copyDialog.copySelectTitle), findsOneWidget);
      expect(tester.widget<SelectableText>(find.byType(SelectableText)).data, 'floor 3 text');
    });

    testWidgets('a floor with a link: the sheet holds the ways needing it and the copies, not "copy text" again', (
      tester,
    ) async {
      final floor = _floor(3);
      await pumpFloors(tester, [floor]);
      await openSheet(tester);
      for (final way in [
        tr.postCard.share,
        tr.postCard.shareAsImage,
        tr.postCard.openInBrowser,
        tr.threadExport.copyPlain,
        tr.threadExport.copyMarkdown,
        tr.postCard.copyPid(pid: floor.postID),
      ]) {
        expect(find.text(way), findsOneWidget, reason: way);
      }
      expect(find.text(tr.postCard.copyText), findsNothing, reason: 'in the menu, not twice');
    });

    testWidgets(
      'a floor without a link: "copy text" in the menu; on the sheet the copies, none of the ways needing it',
      (
        tester,
      ) async {
        final floor = _floor(3, linked: false);
        await pumpFloors(tester, [floor]);
        expect(await openMenu(tester), containsAllInOrder([tr.postCard.copyText, tr.postCard.shareAndCopy]));
        await tester.tap(find.text(tr.postCard.shareAndCopy));
        await _navigated(tester);
        for (final copy in [
          tr.threadExport.copyPlain,
          tr.threadExport.copyMarkdown,
          tr.postCard.copyPid(pid: floor.postID),
        ]) {
          expect(find.text(copy), findsOneWidget, reason: copy);
        }
        for (final way in [
          tr.postCard.share,
          tr.postCard.shareAsImage,
          tr.postCard.openInBrowser,
          tr.postCard.copyText,
        ]) {
          expect(find.text(way), findsNothing, reason: way);
        }

        await tester.tap(find.text(tr.threadExport.copyPlain));
        await _navigated(tester);
        expect(copied, 'floor 3 text');
      },
    );

    testWidgets('offline: "copy text" and the sheet are in the menu, the reply is not', (tester) async {
      final floor = _floor(3);
      await pumpFloors(tester, [floor], thread: threadOf([floor], offline: true));
      final labels = await openMenu(tester);
      expect(labels, containsAllInOrder([tr.postCard.copyText, tr.postCard.shareAndCopy]));
      expect(labels, isNot(contains(tr.postCard.reply)));
    });
  });
}
