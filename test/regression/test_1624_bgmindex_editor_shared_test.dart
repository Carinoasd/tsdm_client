/// What the editor's pages share (the list, the assignment page and the editor's page of a work):
///
/// - The picture of the first floor on the assignment page is a post's attachment: the data saver holds it back
///   behind a button that loads it, and the focus stays on the card once the button goes.
/// - A work without a Chinese name shows its original (Japanese) name as it is, also under the Traditional script
///   setting: the list's chips and the assignment page agree.
/// - A cover of the list that fails to load leaves its empty box.
library;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';

import 'bgmindex_assign_fakes.dart';
import 'bgmindex_edit_fakes.dart';

/// Every picture fails: no network in the tests.
final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// Simplified to Traditional for the characters of the samples below.
ChineseConverter _s2t() => ChineseConverter.parse('体\t體\n组\t組\n');

void _offlineImages() {
  getIt.registerSingleton<ImageCacheProvider>(
    ImageCacheProvider(
      NetClientProvider.buildNoCookie(
        dio: Dio()..httpClientAdapter = _OfflineAdapter(),
        cookie: CookieProvider.buildEmpty(),
      ),
    ),
  );
  addTearDown(() => getIt.unregister<ImageCacheProvider>());
}

/// `op=thread` with a picture on the first floor.
BgmIndexHttp? _withPicture(String op, Map<String, String> body) {
  if (op != 'thread') return null;
  final thread = assignSample('mod_thread.json');
  (thread['preview'] as Map<String, dynamic>)['img'] = 'data/attachment/forum/sample.jpg';
  return (status: 200, data: thread);
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);
  tearDown(() {
    snackbarKey.currentState?.clearSnackBars();
    ChineseDisplay.instance.useConverters();
  });

  testWidgets('the data saver holds the first floor picture back behind a button', (tester) async {
    _offlineImages();
    final forum = AssignForum(answer: _withPicture);
    await pumpAssignPage(
      tester,
      BgmIndexAssignPage(tid: 1001, repository: forum.repository(), dataSaver: DataSaverMode.always),
    );
    final load = find.byKey(const ValueKey('bgm-assign-thread-image-load'));
    expect(load, findsOneWidget);
    expect(
      find.descendant(of: find.byKey(const ValueKey('bgm-assign-thread')), matching: find.byType(CachedImage)),
      findsNothing,
    );

    Focus.of(tester.element(find.descendant(of: load, matching: find.byType(Icon)))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(load, findsNothing);
    expect(
      find.descendant(of: find.byKey(const ValueKey('bgm-assign-thread')), matching: find.byType(CachedImage)),
      findsOneWidget,
    );
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'bgmindex thread picture');
  });

  testWidgets('without the data saver the picture shows at once', (tester) async {
    _offlineImages();
    final forum = AssignForum(answer: _withPicture);
    await pumpAssignPage(
      tester,
      BgmIndexAssignPage(tid: 1001, repository: forum.repository(), dataSaver: DataSaverMode.off),
    );
    expect(find.byKey(const ValueKey('bgm-assign-thread-image-load')), findsNothing);
    expect(
      find.descendant(of: find.byKey(const ValueKey('bgm-assign-thread')), matching: find.byType(CachedImage)),
      findsOneWidget,
    );
  });

  testWidgets('an original name stays as it is under the Traditional script, as on the list', (tester) async {
    ChineseDisplay.instance.useConverters(s2t: _s2t());
    final forum = AssignForum(
      answer: (op, body) => op == 'search'
          ? (
              status: 200,
              data: {
                'items': [assignItem(5009, cn: '')..['name'] = '体育祭'],
              },
            )
          : null,
    );
    await pumpAssignPage(
      tester,
      BgmIndexAssignPage(tid: 1001, repository: forum.repository(), dataSaver: DataSaverMode.off),
      chineseDisplay: ChineseDisplayMode.traditional,
    );
    await tester.tap(find.text(assignTr.bgmIndex.assign.sources.search));
    await tester.pumpAndSettle();
    final tile = find.byKey(const ValueKey('bgm-assign-item-5009'));
    expect(find.descendant(of: tile, matching: find.text('体育祭')), findsOneWidget);
    expect(find.descendant(of: tile, matching: find.text('體育祭')), findsNothing);
  });

  testWidgets('a cover of the list that fails leaves its box', (tester) async {
    _offlineImages();
    final forum = BgmEditForum(
      answer: (op, body) => op == 'list'
          ? (
              status: 200,
              data: bgmList([
                bgmRow(1001, best: bgmItem(5001, score: 0.8)..['img'] = 'https://example.com/cover/5001.jpg'),
              ]),
            )
          : BgmEditForum.defaultAnswer(op, body),
    );
    await pumpBgmEdit(tester, forum);
    final image = tester.widget<CachedImage>(find.byType(CachedImage));
    expect(image.errorBuilder, isNotNull);
  });
}
