/// A right-click menu opens at the pointer inside a pane of the two-pane layout (usability review of v1.69.0,
/// improvement 11; a defect).
///
/// The cards placed their menu against `MediaQuery.of(context).size`, which a pane of `TwoPaneLayout` narrows to its own
/// width, while the menu is laid out over the whole window: in the right pane the menu opened some 300 pixels right of
/// the pointer, over other text. Now the box is the overlay the menu is laid out in ([contextMenuPosition]).
///
/// * A floor, a thread card and the two template cards (fast reply, fast rate), right-clicked in a pane narrowed as
///   `TwoPaneLayout` narrows it: the menu opens at the pointer.
/// * Near the window's right edge the menu still keeps inside the window (it opens to the left of the pointer).
/// * In a navigator that does not start at the window's corner (a tab's, right of the navigation rail of a wide
///   window), the pointer is made local to that navigator's overlay: the menu still opens at the pointer.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/post/widgets/fast_reply_template_card.dart';
import 'package:tsdm_client/features/rate/widgets/fast_rate_template_card.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_page_api.dart';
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
import 'package:tsdm_client/widgets/adaptive_ink_response.dart';
import 'package:tsdm_client/widgets/card/post_card/post_card.dart';
import 'package:tsdm_client/widgets/card/thread_card/thread_card.dart';

final class _NoImages implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// The window, and the left pane's width: the right pane is the rest.
const _window = Size(1200, 800);
const _leftPane = 500.0;

/// The width of the box left of a tab's navigator, as the navigation rail of the home page.
const _rail = 80.0;

NormalThread _thread() => const NormalThread(
  title: 'thread 5',
  url: '$baseUrl/forum.php?mod=viewthread&tid=5',
  threadID: '5',
  author: User(name: 'Bob', url: ''),
  publishDate: null,
  latestReplyAuthor: User(name: 'Bob', url: ''),
  latestReplyTime: null,
  iconUrl: '',
  threadType: null,
  replyCount: 1,
  viewCount: 0,
  price: null,
  css: null,
  stateSet: {},
  privilege: null,
  isRecentThread: false,
);

Post _post() {
  final json = jsonDecode(File('test/data/tsdmapp/thread_v14_plain.json').readAsStringSync()) as Map<String, dynamic>;
  return threadPageFromApi(json, 1).postList.first;
}

void main() {
  late AppDatabase db;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    await settings.init();
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _NoImages())),
      );
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
  });

  tearDown(() async {
    await settingsBloc.close();
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// [card] in the right pane of a window of [_window], the pane's media query narrowed to its width as
  /// `TwoPaneLayout` narrows it.
  Future<void> pumpInRightPane(WidgetTester tester, Widget card) async {
    tester.view
      ..physicalSize = _window
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(width: _leftPane),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final media = MediaQuery.of(context);
                      return MediaQuery(
                        data: media.copyWith(size: Size(constraints.maxWidth, media.size.height)),
                        child: ListView(children: [card]),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      TranslationProvider(
        child: BlocProvider<SettingsBloc>.value(
          value: settingsBloc,
          child: MaterialApp.router(routerConfig: router),
        ),
      ),
    );
    await settle(tester);
  }

  /// [card] on a page of a navigator to the right of a box [_rail] wide, as a tab's navigator sits to the right of the
  /// navigation rail of the home page in a wide window: that navigator's overlay does not start at the window's corner.
  Future<void> pumpBesideRail(WidgetTester tester, Widget card) async {
    tester.view
      ..physicalSize = _window
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TranslationProvider(
        child: BlocProvider<SettingsBloc>.value(
          value: settingsBloc,
          child: MaterialApp(
            home: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(width: _rail),
                Expanded(
                  child: Navigator(
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (_) => Scaffold(body: ListView(children: [card])),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  /// Right-click at [at], then the top left corner of the menu that opened, and its top right one.
  Future<(Offset, Offset)> rightClick(WidgetTester tester, Offset at) async {
    await tester.tapAt(at, buttons: kSecondaryButton);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    final menu = find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('_PopupMenu<')).first;
    final rect = tester.getRect(menu);
    expect(rect.right, lessThanOrEqualTo(_window.width), reason: 'inside the window');
    return (rect.topLeft, rect.topRight);
  }

  /// The menu opens at the pointer: its corner is where the right click was (within the menu's own padding).
  void expectAt(Offset corner, Offset pointer) {
    expect((corner.dx - pointer.dx).abs(), lessThan(12), reason: 'menu corner $corner, pointer $pointer');
    expect((corner.dy - pointer.dy).abs(), lessThan(12), reason: 'menu corner $corner, pointer $pointer');
  }

  final cards = <String, Widget Function()>{
    'a floor': () => PostCard(_post()),
    'a thread card': () => NormalThreadCard(_thread()),
    'a fast reply template': () => const FastReplyTemplateCard(
      replyTemplate: FastReplyTemplateModel(name: 'thanks', data: '謝謝分享'),
      onLongPressOrRightClick: .openMenu,
      allowEdit: true,
    ),
    'a fast rate template': () => const FastRateTemplateCard(
      rateTemplate: FastRateTemplateModel(
        name: 'good',
        ww: 1,
        tsb: 0,
        xc: 0,
        tr: 0,
        fh: 0,
        jl: 0,
        special: 0,
        special2: 0,
      ),
      allowEdit: true,
    ),
  };

  for (final MapEntry(key: name, value: card) in cards.entries) {
    testWidgets('$name in the right pane: the menu opens at the pointer', (tester) async {
      final built = card();
      await pumpInRightPane(tester, built);
      // More room to the right of the pointer than to its left: the menu opens rightwards, its left corner there.
      // Halfway down the card: a floor takes the right click on its content, below the author's row.
      final pointer = Offset(_leftPane + 50, tester.getCenter(find.byWidget(built)).dy);
      final (left, _) = await rightClick(tester, pointer);
      expectAt(left, pointer);
    });
  }

  testWidgets("near the window's right edge: the menu opens to the left of the pointer, inside the window", (
    tester,
  ) async {
    await pumpInRightPane(tester, NormalThreadCard(_thread()));
    final pointer = Offset(_window.width - 40, 40);
    final (_, right) = await rightClick(tester, pointer);
    expectAt(right, pointer);
  });

  testWidgets("the position is the overlay's: a point of the window, inside the whole window", (tester) async {
    await pumpInRightPane(tester, const SizedBox(height: 40, key: ValueKey('box')));
    final position = contextMenuPosition(tester.element(find.byKey(const ValueKey('box'))), const Offset(700, 30));
    expect(position, const RelativeRect.fromLTRB(700, 30, 500, 770));
  });

  testWidgets("a tab's navigator beside the rail: the menu opens at the pointer", (tester) async {
    final card = NormalThreadCard(_thread());
    await pumpBesideRail(tester, card);
    final pointer = Offset(_rail + 50, tester.getCenter(find.byWidget(card)).dy);
    final (left, _) = await rightClick(tester, pointer);
    expectAt(left, pointer);
  });

  testWidgets("beside the rail, the position is the point in the overlay of the tab's navigator", (tester) async {
    await pumpBesideRail(tester, const SizedBox(height: 40, key: ValueKey('box')));
    final position = contextMenuPosition(tester.element(find.byKey(const ValueKey('box'))), const Offset(700, 30));
    expect(position, const RelativeRect.fromLTRB(700 - _rail, 30, 1200 - 700, 770));
  });
}
