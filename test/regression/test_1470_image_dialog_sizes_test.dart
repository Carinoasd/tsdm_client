/// The image dialog of the editor and the size of an image.
///
/// * "Auto" beside the width (the width left to the forum, a height given) left the editor as `[img0,300]url[/img]`:
///   the editor package's writer drops the `=` of an image that has a height only, so the forum showed the code as
///   text while the editor showed the image. What leaves the editor (`toForumBBCode()`) now has
///   `[img=0,300]url[/img]`, which the forum reads as an image 300 high (a side of 0 is left out of its tag).
/// * The dialog asked for a number on one side at least, so a member whose image could not be measured (its host
///   refuses the download) had to make numbers up. With no size at all it now answers an image without a size
///   (`[img]url[/img]`, as the forum's own editor allows). A size on one side still asks for the other, or its "Auto".
/// * An image tapped in the document opens the dialog on what the image has. A side of 0 now turns the "Auto" of that
///   side on (it showed a `0` that OK refused), and an image without a size has its size read once, as for a link just
///   typed: from the cache when the editor has shown the image.
/// * The size read for a link is dropped when another link is in the field by then: a slow host answering after the
///   next one put the size of the wrong image in the fields. The size read in time leaves the fields with its link
///   for the same reason (an image opened without a size is measured at once, and changing its link to one that can
///   not be measured, or tapping OK before it is, gave the new image the size of the old one); a size the member
///   typed stays.
/// * A size read with a side over 9999 is not put in the fields: the forum reads 1 to 4 digits a side, and
///   `[img=800,12000]` is code it shows as text. Opening the dialog on such an image without a size and tapping OK
///   would have sent it so; it stays without a size. A side typed by hand over 9999 is refused with a message.
///
/// Synthetic data only: the image host is a fake answering generated PNGs, nothing reaches a network.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/cache/models/models.dart';
import 'package:tsdm_client/features/editor/widgets/image_dialog.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/editor/widgets/toolbar.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/models/models.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';

/// An image of 640 by 480 on the image host.
const _a = 'https://example.com/a.png';

/// An image of 320 by 200 on the image host.
const _b = 'https://example.com/b.png';

/// An image of 8 by 10000 on the image host: a side one over what the forum reads in a size.
const _long = 'https://example.com/long.png';

/// An image of 9999 by 8 on the image host: the longest side the forum reads.
const _wide = 'https://example.com/wide.png';

/// An address the image host refuses: the size of its image can not be read.
const _refused = 'https://example.com/refused.png';

/// The fields of the dialog, in the order they are built.
const _link = 0;
const _width = 1;
const _height = 2;

Translations get _tr => LocaleSettings.instance.currentTranslations;

/// A PNG of [width] by [height] pixels, of one color.
Uint8List _png(int width, int height) {
  int crc(List<int> bytes) {
    var c = 0xffffffff;
    for (final b in bytes) {
      c ^= b;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1;
      }
    }
    return c ^ 0xffffffff;
  }

  List<int> u32(int v) => [(v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff];
  List<int> chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    return [...u32(data.length), ...body, ...u32(crc(body))];
  }

  // Grey, 8 bits: a filter byte and a pixel byte per pixel.
  final raw = Uint8List((width + 1) * height);
  return Uint8List.fromList([
    0x89,
    ...'PNG'.codeUnits,
    0x0d,
    0x0a,
    0x1a,
    0x0a,
    ...chunk('IHDR', [...u32(width), ...u32(height), 8, 0, 0, 0, 0]),
    ...chunk('IDAT', zlib.encode(raw)),
    ...chunk('IEND', []),
  ]);
}

/// The image host: [_a], [_b], [_long] and [_wide] answer their image, once the test lets them when their answers are
/// held ([hold], [release]); any other address is refused at once.
final class _ImageHost implements HttpClientAdapter {
  static const Map<String, ({int width, int height})> _sizes = {
    _a: (width: 640, height: 480),
    _b: (width: 320, height: 200),
    _long: (width: 8, height: 10000),
    _wide: (width: 9999, height: 8),
  };

  /// The addresses asked for, in order.
  final requests = <String>[];

  final _held = <String, Completer<void>>{};

  /// The answers for [url] wait for [release].
  void hold(String url) => _held[url] = Completer<void>();

  /// Let the answers for [url] go: those waiting and those to come.
  void release(String url) => _held.remove(url)?.complete();

  /// Let every answer go.
  void releaseAll() => [..._held.keys].forEach(release);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = '${options.uri}';
    requests.add(url);
    final size = _sizes[url];
    if (size == null) {
      throw DioException.connectionError(requestOptions: options, reason: 'refused');
    }
    await _held[url]?.future;
    final png = _png(size.width, size.height);
    return ResponseBody(
      Stream.value(png),
      200,
      headers: {
        Headers.contentTypeHeader: ['image/png'],
        Headers.contentLengthHeader: ['${png.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// What the dialog answered, once it closed.
final class _Answer {
  bool closed = false;
  BBCodeImageInfo? info;

  /// The link and the size answered, null when the dialog was left without an image.
  (String, int?, int?)? get image => info == null ? null : (info!.link, info!.width, info!.height);
}

/// What the editor sends for an image the dialog answered: the BBCode of a post holding that image alone, as the
/// image button of the toolbar puts it in the document (group E).
String _sent(BBCodeImageInfo info) {
  final controller = buildBBCodeEditorController()
    ..setDocumentFromDelta(Delta()..insert({'bbcodeImage': info.toJson()}));
  try {
    return controller.toForumBBCode();
  } finally {
    controller.dispose();
  }
}

/// The images [controller] holds as images (not as text).
List<Object?> _images(BBCodeEditorController controller) => [
  for (final op in controller.document.toDelta().toList())
    if (op.data case {'bbcodeImage': final String image}) jsonDecode(image),
];

void main() {
  late Directory tmp;
  late AppDatabase db;
  late SettingsRepository settings;
  late _ImageHost host;
  late ImageCacheProvider images;

  /// The addresses the image cache told it has the image of.
  late List<String> cached;
  late StreamSubscription<ImageCacheResponse> cachedSub;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
    tmp = Directory.systemTemp.createTempSync('tsdm_1470_');
    TestWidgetsFlutterBinding.ensureInitialized();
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
    host = _ImageHost();
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty);
    images = ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = host));
    getIt.registerSingleton<ImageCacheProvider>(images);
    await settings.init();
    cached = [];
    cachedSub = images.response.listen((r) {
      if (r is ImageCacheSuccessResponse) {
        cached.add(r.imageId);
      }
    });
  });

  tearDown(() async {
    host.releaseAll();
    await cachedSub.cancel();
    await images.dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
    // The files of the image cache, and the image the editor decoded: each test starts without any.
    for (final entry in Directory('${tmp.path}/cache/images').listSync()) {
      entry.deleteSync(recursive: true);
    }
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  });

  /// One turn of real time (the image host, the file of the cache, the engine reading a header) and one frame: what
  /// waits for the first goes on at the second.
  Future<void> turn(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Turns until [done], 500 at most. Never `pumpAndSettle`: the progress indicator of a size being read does not
  /// settle.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await turn(tester);
    }
  }

  /// [count] turns: for an animation to end, or for what was answered to be worked through when nothing on screen
  /// tells it was (an answer that is dropped).
  Future<void> turns(WidgetTester tester, [int count = 8]) async {
    for (var i = 0; i < count; i++) {
      await turn(tester);
    }
  }

  Finder field(int index) => find.byType(TextFormField).at(index);

  String textOf(WidgetTester tester, int index) => tester.widget<TextFormField>(field(index)).controller!.text;

  /// The width and the height in the fields.
  (String, String) sizeOf(WidgetTester tester) => (textOf(tester, _width), textOf(tester, _height));

  /// Whether the "Auto" beside the field [index] ([_width] or [_height]) is on.
  bool autoOf(WidgetTester tester, int index) =>
      tester.widget<FilterChip>(find.byType(FilterChip).at(index - _width)).selected;

  Finder reading() => find.byType(CircularProgressIndicator);

  /// The dialog is on screen and its opening animation over.
  Future<void> opened(WidgetTester tester) async {
    await until(tester, () => find.byType(FilterChip).evaluate().length == 2);
    await turns(tester);
  }

  /// Open the dialog as the editor does: on [url], [width] and [height] for an image tapped in the document, on
  /// nothing from the image button of the toolbar.
  Future<_Answer> open(WidgetTester tester, {String? url, int? width, int? height}) async {
    tester.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final answer = _Answer();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  answer
                    ..info = await showImagePicker(context, url: url, width: width, height: height)
                    ..closed = true;
                },
                child: const Text('open the dialog'),
              ),
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(TranslationProvider(child: MaterialApp.router(routerConfig: router)));
    await tester.tap(find.text('open the dialog'));
    await opened(tester);
    return answer;
  }

  /// Tap OK and give the dialog the time to close, when it does.
  Future<void> ok(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, _tr.general.ok));
    await turns(tester);
  }

  /// Type [url] in the link field and wait until the image host was asked for it.
  Future<void> typeLink(WidgetTester tester, String url) async {
    final asked = host.requests.length;
    await tester.enterText(field(_link), url);
    await turn(tester);
    await until(tester, () => host.requests.length > asked);
    expect(host.requests.sublist(asked), [url]);
  }

  /// Let the image host answer for [url] and wait until the dialog had the image: the cache tells it has it, then the
  /// size is read from its header and, when it is to land in the fields, shows there as [fills]. The turns after that
  /// are for an answer that must not land: nothing on screen tells when it was dropped.
  Future<void> answerFor(WidgetTester tester, String url, {(String, String)? fills}) async {
    host.release(url);
    await until(tester, () => cached.contains(url));
    expect(cached, contains(url));
    if (fills != null) {
      await until(tester, () => sizeOf(tester) == fills);
    }
    await turns(tester, 20);
  }

  group('A. what leaves the editor', () {
    test('an image with a height only: `[img=0,300]`, an image for the forum', () {
      // "Auto" beside the width answers a width of 0. An image without any width is written the same way.
      expect(_sent(const BBCodeImageInfo(_a, width: 0, height: 300)), '[img=0,300]$_a[/img]');
      expect(_sent(const BBCodeImageInfo(_a, height: 300)), '[img=0,300]$_a[/img]');
    });

    test('any other image leaves as before', () {
      expect(_sent(const BBCodeImageInfo(_a)), '[img]$_a[/img]');
      expect(_sent(const BBCodeImageInfo(_a, width: 0, height: 0)), '[img]$_a[/img]');
      expect(_sent(const BBCodeImageInfo(_a, width: 400, height: 300)), '[img=400,300]$_a[/img]');
      expect(_sent(const BBCodeImageInfo(_a, width: 400, height: 0)), '[img=400,0]$_a[/img]');
      expect(_sent(const BBCodeImageInfo(_a, width: 400)), '[img=400,0]$_a[/img]');
    });

    test('a post holding such images, loaded into the editor and sent again: the same code', () {
      const post = '[b]甲[/b][img=0,300]$_a[/img]乙\n[img=0,120]$_b[/img]丙[img=400,0]$_a[/img]';
      final controller = buildBBCodeEditorController()..loadText(post, parse: true);
      addTearDown(controller.dispose);
      expect(_images(controller), [
        {'link': _a, 'width': 0, 'height': 300},
        {'link': _b, 'width': 0, 'height': 120},
        {'link': _a, 'width': 400, 'height': 0},
      ], reason: 'read as images, which the writer of the editor writes');
      expect(controller.toForumBBCode(), post);
    });

    test('a post sent with the code of before, edited: it leaves as an image', () {
      // No parser reads `[img0,300]`: the editor holds it as the text it is.
      final controller = buildBBCodeEditorController()..loadText('看圖\n[img0,300]$_a[/img]', parse: true);
      addTearDown(controller.dispose);
      expect(_images(controller), isEmpty);
      expect(controller.toForumBBCode(), '看圖\n[img=0,300]$_a[/img]');
    });
  });

  group('B. the dialog: a size is not asked for', () {
    testWidgets('a link whose image can not be measured and no size: OK answers an image without a size', (
      tester,
    ) async {
      final answer = await open(tester);
      expect(host.requests, isEmpty, reason: 'no link yet, nothing to measure');
      expect(reading(), findsNothing);

      // The link is still asked for, and it alone.
      await ok(tester);
      expect(find.text(_tr.bbcodeEditor.image.errorEmpty), findsOneWidget);
      expect(answer.closed, isFalse);

      await typeLink(tester, _refused);
      await until(tester, () => reading().evaluate().isEmpty);
      expect(reading(), findsNothing);
      expect(sizeOf(tester), ('', ''));

      await ok(tester);
      expect(find.text(_tr.bbcodeEditor.image.errorEmpty), findsNothing);
      expect(answer.closed, isTrue);
      expect(answer.image, (_refused, null, null));
      expect(_sent(answer.info!), '[img]$_refused[/img]');
    });

    testWidgets('a slow image host: OK without waiting answers an image without a size', (tester) async {
      host.hold(_a);
      final answer = await open(tester);
      await typeLink(tester, _a);
      expect(reading(), findsOneWidget);

      await ok(tester);
      expect(answer.closed, isTrue);
      expect(answer.image, (_a, null, null));

      // The size comes when the dialog is gone: nothing takes it.
      await answerFor(tester, _a);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a size on one side only: the other is asked for, or its "Auto"', (tester) async {
      final answer = await open(tester);
      await typeLink(tester, _refused);
      await tester.enterText(field(_height), '300');
      await ok(tester);
      expect(find.text(_tr.bbcodeEditor.image.errorEmpty), findsOneWidget, reason: 'the width');
      expect(answer.closed, isFalse);

      // "Auto" beside the width, a height typed: what the forum used to show as text.
      await tester.tap(find.byType(FilterChip).at(0));
      await turns(tester);
      await ok(tester);
      expect(answer.image, (_refused, 0, 300));
      expect(_sent(answer.info!), '[img=0,300]$_refused[/img]');
    });

    testWidgets('"Auto" on one side and nothing on the other: the other is asked for', (tester) async {
      final answer = await open(tester);
      await typeLink(tester, _refused);
      await tester.tap(find.byType(FilterChip).at(1));
      await turns(tester);
      await ok(tester);
      expect(find.text(_tr.bbcodeEditor.image.errorEmpty), findsOneWidget, reason: 'the width: nothing to scale from');
      expect(answer.closed, isFalse);

      // "Auto" off again: no size at all.
      await tester.tap(find.byType(FilterChip).at(1));
      await turns(tester);
      await ok(tester);
      expect(answer.image, (_refused, null, null));
    });
  });

  group('C. the dialog opened on an image of the document', () {
    for (final (width, height) in [(400, 0), (0, 300)]) {
      testWidgets('a side of 0 (${width}x$height): the "Auto" of that side is on, and OK keeps the image', (
        tester,
      ) async {
        final answer = await open(tester, url: _a, width: width, height: height);
        expect((autoOf(tester, _width), autoOf(tester, _height)), (width == 0, height == 0));
        expect(sizeOf(tester), (width == 0 ? '' : '$width', height == 0 ? '' : '$height'));
        expect(tester.widget<TextFormField>(field(_width)).enabled, width != 0);
        expect(tester.widget<TextFormField>(field(_height)).enabled, height != 0);
        await turns(tester, 20);
        expect(host.requests, isEmpty, reason: 'the size the member gave is not measured over');

        await ok(tester);
        expect(answer.image, (_a, width, height));
      });
    }

    testWidgets('both sizes: in the fields as they are, nothing measured', (tester) async {
      final answer = await open(tester, url: _a, width: 400, height: 300);
      expect((autoOf(tester, _width), autoOf(tester, _height)), (false, false));
      expect(sizeOf(tester), ('400', '300'));
      await turns(tester, 20);
      expect(host.requests, isEmpty);

      await ok(tester);
      expect(answer.image, (_a, 400, 300));
    });

    // `[img]url[/img]`, and `[img=0,0]url[/img]` which the forum shows the same.
    for (final side in [null, 0]) {
      testWidgets('no size ($side): measured once on opening, as a link just typed is', (tester) async {
        host.hold(_a);
        final answer = await open(tester, url: _a, width: side, height: side);
        await until(tester, () => host.requests.isNotEmpty);
        expect(host.requests, [_a]);
        expect(reading(), findsOneWidget);
        expect((autoOf(tester, _width), autoOf(tester, _height)), (false, false));
        expect(sizeOf(tester), ('', ''));

        await answerFor(tester, _a, fills: ('640', '480'));
        expect(sizeOf(tester), ('640', '480'));
        expect(reading(), findsNothing);
        expect(host.requests, [_a], reason: 'once');

        await ok(tester);
        expect(answer.image, (_a, 640, 480));
      });
    }

    testWidgets('no size, an image the editor has shown: measured from the cache, not downloaded again', (
      tester,
    ) async {
      await tester.runAsync(() => images.getOrMakeCache(const ImageCacheGeneralRequest(_a)));
      expect(host.requests, [_a]);

      await open(tester, url: _a);
      await until(tester, () => textOf(tester, _width).isNotEmpty);
      expect(sizeOf(tester), ('640', '480'));
      expect(reading(), findsNothing);
      expect(host.requests, [_a]);
    });

    testWidgets('no size and a host that refuses: the fields stay empty, OK keeps the image without a size', (
      tester,
    ) async {
      final answer = await open(tester, url: _refused);
      await until(tester, () => host.requests.isNotEmpty && reading().evaluate().isEmpty);
      expect(host.requests, [_refused]);
      expect(reading(), findsNothing);
      expect(sizeOf(tester), ('', ''));

      await ok(tester);
      expect(find.text(_tr.bbcodeEditor.image.errorEmpty), findsNothing);
      expect(answer.image, (_refused, null, null));
    });
  });

  group('D. the size read for a link counts while that link is in the field', () {
    testWidgets('the first link answers after the second: the size of the second stays', (tester) async {
      host
        ..hold(_a)
        ..hold(_b);
      final answer = await open(tester);
      await typeLink(tester, _a);
      await typeLink(tester, _b);
      expect(reading(), findsOneWidget);

      await answerFor(tester, _b, fills: ('320', '200'));
      expect(sizeOf(tester), ('320', '200'));
      expect(reading(), findsNothing, reason: 'the image of the link in the field is measured');

      await answerFor(tester, _a);
      expect(sizeOf(tester), ('320', '200'), reason: 'not the size of the image typed before');
      expect(reading(), findsNothing);

      await ok(tester);
      expect(answer.image, (_b, 320, 200));
    });

    testWidgets('the first link answers while the second is read: dropped, the second still awaited', (
      tester,
    ) async {
      host
        ..hold(_a)
        ..hold(_b);
      await open(tester);
      await typeLink(tester, _a);
      await typeLink(tester, _b);

      await answerFor(tester, _a);
      expect(sizeOf(tester), ('', ''));
      expect(reading(), findsOneWidget, reason: 'the image of the link in the field is not measured yet');

      await answerFor(tester, _b, fills: ('320', '200'));
      expect(sizeOf(tester), ('320', '200'));
      expect(reading(), findsNothing);
    });

    testWidgets('the link is cleared while its image is read: no size comes, nothing is awaited', (tester) async {
      host.hold(_a);
      await open(tester);
      await typeLink(tester, _a);
      expect(reading(), findsOneWidget);

      await tester.enterText(field(_link), '');
      await turns(tester);
      expect(reading(), findsNothing);

      await answerFor(tester, _a);
      expect(sizeOf(tester), ('', ''));
      expect(reading(), findsNothing);
    });

    testWidgets('the link of an image opened without a size is changed while it is measured: its size is dropped', (
      tester,
    ) async {
      host.hold(_a);
      final answer = await open(tester, url: _a);
      await until(tester, () => host.requests.isNotEmpty);
      await typeLink(tester, _refused);
      await until(tester, () => reading().evaluate().isEmpty);
      expect(reading(), findsNothing, reason: 'the image of the link in the field can not be measured');

      await answerFor(tester, _a);
      expect(sizeOf(tester), ('', ''));

      await ok(tester);
      expect(answer.image, (_refused, null, null));
    });

    // The size read in time is the one of another image just as well once the link changes. An image opened without
    // a size is measured before the member can type (the cache has it), so this is what changing its link meets.
    for (final onOpen in [true, false]) {
      testWidgets('the link is changed after its image was measured '
          '(${onOpen ? 'an image opened without a size' : 'a link just typed'}): the size read goes with it', (
        tester,
      ) async {
        final answer = await open(tester, url: onOpen ? _a : null);
        if (!onOpen) {
          await typeLink(tester, _a);
        }
        await until(tester, () => sizeOf(tester) == ('640', '480'));
        expect(sizeOf(tester), ('640', '480'));

        // To a link whose image can not be measured: not left with the size of the image before.
        await typeLink(tester, _refused);
        await until(tester, () => reading().evaluate().isEmpty);
        expect(sizeOf(tester), ('', ''));

        // To one that can: its own size.
        await typeLink(tester, _b);
        await until(tester, () => sizeOf(tester) == ('320', '200'));
        expect(sizeOf(tester), ('320', '200'));

        // To one that is slow, and OK without waiting: no size, not the one of the image before.
        host.hold(_a);
        await typeLink(tester, _a);
        expect(reading(), findsOneWidget);
        expect(sizeOf(tester), ('', ''));
        await ok(tester);
        expect(answer.image, (_a, null, null));

        // Its answer comes when the dialog is gone (the second one for this image): nothing takes it.
        host.release(_a);
        await until(tester, () => cached.where((url) => url == _a).length == 2);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('the link is changed after the member changed the size read: what the member gave stays', (
      tester,
    ) async {
      final answer = await open(tester, url: _a);
      await until(tester, () => sizeOf(tester) == ('640', '480'));
      await tester.enterText(field(_width), '300');

      await typeLink(tester, _refused);
      await until(tester, () => reading().evaluate().isEmpty);
      expect(sizeOf(tester), ('300', '480'));

      await ok(tester);
      expect(answer.image, (_refused, 300, 480));
    });
  });

  group('E. from the toolbar of the editor', () {
    testWidgets('image, a link, "Auto" beside the width, a height, OK: the post holds `[img=0,300]`', (tester) async {
      tester.view
        ..physicalSize = const Size(800, 1400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = buildBBCodeEditorController();
      addTearDown(controller.dispose);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(body: EditorToolbar(bbcodeController: controller)),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(TranslationProvider(child: MaterialApp.router(routerConfig: router)));
      await turns(tester);

      await tester.ensureVisible(find.byIcon(Icons.image));
      await tester.tap(find.byIcon(Icons.image));
      await opened(tester);
      await typeLink(tester, _refused);
      await tester.tap(find.byType(FilterChip).at(0));
      await tester.enterText(field(_height), '300');
      await ok(tester);

      expect(find.byType(FilterChip), findsNothing, reason: 'the dialog closed');
      expect(_images(controller), [
        {'link': _refused, 'width': 0, 'height': 300},
      ]);
      expect(controller.toForumBBCode(), '[img=0,300]$_refused[/img]');
      expect(tester.takeException(), isNull);
    });
  });

  group('F. from an image of the document', () {
    testWidgets('an image without a size, tapped and edited: measured from the cache, OK gives it its size', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(800, 1400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = buildBBCodeEditorController()..loadText('[img]$_a[/img]', parse: true);
      addTearDown(controller.dispose);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(body: RichEditor(controller: controller)),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(TranslationProvider(child: MaterialApp.router(routerConfig: router)));
      // The editor shows the image: downloaded once.
      await until(tester, () => cached.contains(_a));
      await turns(tester);
      expect(host.requests, [_a]);

      await tester.tap(find.byType(CachedImage));
      await until(tester, () => find.byIcon(Icons.edit).evaluate().isNotEmpty);
      await turns(tester);
      await tester.tap(find.byIcon(Icons.edit));
      await opened(tester);
      expect(textOf(tester, _link), _a);
      await until(tester, () => textOf(tester, _width).isNotEmpty);
      expect(sizeOf(tester), ('640', '480'));
      expect(host.requests, [_a], reason: 'not downloaded again to be measured');

      await ok(tester);
      await turns(tester);
      expect(find.byType(FilterChip), findsNothing, reason: 'the dialog closed');
      expect(_images(controller), [
        {'link': _a, 'width': 640, 'height': 480},
      ]);
      expect(controller.toForumBBCode(), '[img=640,480]$_a[/img]');
      expect(tester.takeException(), isNull);
    });
  });

  group('G. a size read that the forum does not read', () {
    // `[img=W,H]` has 1 to 4 digits a side for the forum (as the app's own renderer of posts has it, `_imgSizeRe` in
    // `post_bbcode.dart`): with more the code shows as text.
    for (final onOpen in [true, false]) {
      testWidgets('a side of 10000, ${onOpen ? 'an image opened without a size' : 'a link just typed'}: '
          'not filled in, OK answers the image without a size', (tester) async {
        final answer = await open(tester, url: onOpen ? _long : null);
        if (!onOpen) {
          await typeLink(tester, _long);
        }
        // Read: the cache has the image and nothing is awaited any more.
        await until(tester, () => cached.contains(_long) && reading().evaluate().isEmpty);
        expect(cached, contains(_long));
        expect(reading(), findsNothing);
        expect(sizeOf(tester), ('', ''));

        await ok(tester);
        expect(answer.image, (_long, null, null));
        expect(_sent(answer.info!), '[img]$_long[/img]');
      });
    }

    // A side typed by hand is held to the same limit: OK refuses one over 9999 with a message, and takes 9999.
    for (final (width, height) in [('10240', '300'), ('800', '12000')]) {
      testWidgets('a size typed by hand ($width x $height): refused with a message, 9999 taken', (tester) async {
        final answer = await open(tester, url: _a, width: 400, height: 300);
        await tester.enterText(field(_width), width);
        await tester.enterText(field(_height), height);
        await ok(tester);
        expect(find.text(_tr.bbcodeEditor.image.errorTooLarge(max: 9999)), findsOneWidget);
        expect(answer.closed, isFalse);

        await tester.enterText(field(width == '800' ? _height : _width), '9999');
        await ok(tester);
        expect(find.text(_tr.bbcodeEditor.image.errorTooLarge(max: 9999)), findsNothing);
        expect(answer.image, width == '800' ? (_a, 800, 9999) : (_a, 9999, 300));
      });
    }

    testWidgets('a side of 9999: filled in as any size', (tester) async {
      final answer = await open(tester, url: _wide);
      await until(tester, () => textOf(tester, _width).isNotEmpty);
      expect(sizeOf(tester), ('9999', '8'));

      await ok(tester);
      expect(_sent(answer.info!), '[img=9999,8]$_wide[/img]');
    });
  });
}
