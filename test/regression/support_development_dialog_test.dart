import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gal/gal.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/settings/widgets/support_development_dialog.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/providers.dart';

class _Picker extends FilePicker {
  String? path;
  bool fail = false;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    if (fail) throw PlatformException(code: 'save_failed');
    return path;
  }
}

/// No network: the reward images of the dialog fail to load and show nothing.
final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const browserChannel = MethodChannel('kzs.th000.tsdm_client/mainChannel');
  const featureRequestUrl = 'https://github.com/Carinoasd/tsdm_client/issues/new?template=02_feedback.yml';
  final browserCalls = <MethodCall>[];
  late Future<Object?> Function() browserAnswer;
  late _Picker picker;
  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));
  setUp(() {
    SupportDevelopmentDialog.showAppButtons = () => false;
    getIt
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineAdapter())),
      );
    picker = _Picker();
    FilePicker.platform = picker;
    browserCalls.clear();
    browserAnswer = () async => true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(browserChannel, (
      call,
    ) async {
      browserCalls.add(call);
      return browserAnswer();
    });
  });
  tearDown(() async {
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(browserChannel, null);
  });

  Future<void> open(WidgetTester tester, {AppLocale locale = AppLocale.en, double scale = 1}) async {
    await tester.runAsync(() => LocaleSettings.setLocale(locale));
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          scaffoldMessengerKey: snackbarKey,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(context: context, builder: (_) => const SupportDevelopmentDialog()),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  for (final locale in AppLocale.values) {
    testWidgets('small screen and large text remain scrollable and dismissible: ${locale.name}', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 568));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await open(tester, locale: locale, scale: 2);
      expect(tester.takeException(), isNull);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.text(t.general.close));
      await tester.pumpAndSettle();
      expect(find.byType(SupportDevelopmentDialog), findsNothing);
    });
  }

  testWidgets('the "message me" button and the claim text ask for a private message to the maintainer', (tester) async {
    await open(tester, locale: AppLocale.zhTw);
    expect(find.textContaining('私訊我一聲'), findsOneWidget);
    final button = find.widgetWithText(FilledButton, t.aboutPage.forumReward.messageMe);
    await tester.ensureVisible(button);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    expect(SupportDevelopmentDialog.maintainerUid, '2042122');
    expect(tester.takeException(), isNull);
  });

  testWidgets('feature request opens the feedback form and keeps the donation dialog available', (tester) async {
    await open(tester);
    final request = find.widgetWithText(OutlinedButton, t.aboutPage.featureRequestAction);
    await tester.ensureVisible(request);
    await tester.tap(request);
    await tester.pumpAndSettle();

    expect(browserCalls.single.method, 'openInBrowser');
    expect(browserCalls.single.arguments, {'url': featureRequestUrl});
    expect(find.byType(SupportDevelopmentDialog), findsOneWidget);
    expect(find.text(t.aboutPage.featureRequestOpenFailed), findsNothing);
    expect(tester.widget<OutlinedButton>(request).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('refused and failed browser launches show a link in the dialog and allow retry', (tester) async {
    await open(tester);
    final request = find.widgetWithText(OutlinedButton, t.aboutPage.featureRequestAction);
    final dialog = find.byType(SupportDevelopmentDialog);

    for (final answer in <Future<Object?> Function()>[
      () async => false,
      () async => throw PlatformException(code: 'no_browser'),
    ]) {
      browserAnswer = answer;
      await tester.ensureVisible(request);
      await tester.tap(request);
      await tester.pumpAndSettle();

      expect(find.descendant(of: dialog, matching: find.text(t.aboutPage.featureRequestOpenFailed)), findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.widgetWithText(SelectableText, featureRequestUrl)),
        findsOneWidget,
      );
      expect(tester.widget<OutlinedButton>(request).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    }

    browserAnswer = () async => true;
    await tester.ensureVisible(request);
    await tester.tap(request);
    await tester.pumpAndSettle();
    expect(browserCalls, hasLength(3));
    expect(find.text(t.aboutPage.featureRequestOpenFailed), findsNothing);
    expect(find.byType(SelectableText), findsNothing);
    expect(dialog, findsOneWidget);
  });

  testWidgets('pending launch disables repeat requests and can finish after the dialog is closed', (tester) async {
    final pending = Completer<Object?>();
    browserAnswer = () => pending.future;
    await open(tester);
    final request = find.widgetWithText(OutlinedButton, t.aboutPage.featureRequestAction);
    await tester.ensureVisible(request);
    await tester.tap(request);
    await tester.pumpAndSettle();

    expect(tester.widget<OutlinedButton>(request).onPressed, isNull);
    await tester.tap(request);
    await tester.pump();
    expect(browserCalls, hasLength(1));

    await tester.tap(find.text(t.general.close));
    await tester.pumpAndSettle();
    expect(find.byType(SupportDevelopmentDialog), findsNothing);
    pending.complete(false);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(t.aboutPage.featureRequestOpenFailed), findsNothing);
    expect(browserCalls, hasLength(1));
  });

  testWidgets('desktop export preserves the original image bytes', (tester) async {
    final directory = Directory.systemTemp.createTempSync('tsdm-donation-test-');
    addTearDown(() => directory.delete(recursive: true));
    picker.path = '${directory.path}/donation.jpg';
    await open(tester);
    final save = tester.widget<TextButton>(find.widgetWithText(TextButton, t.aboutPage.saveDonationCode));
    await tester.runAsync(() => (save.onPressed! as Future<void> Function())());
    await tester.pumpAndSettle();
    final original = await rootBundle.load(SupportDevelopmentDialog.imagePath);
    expect(
      File(picker.path!).readAsBytesSync(),
      original.buffer.asUint8List(original.offsetInBytes, original.lengthInBytes),
    );
    expect(tester.takeException(), isNull);
  }, skip: !(Platform.isWindows || Platform.isLinux || Platform.isMacOS));

  testWidgets('WeChat Pay shows its own code and instructions, and saving exports that image', (tester) async {
    final directory = Directory.systemTemp.createTempSync('tsdm-donation-test-');
    addTearDown(() => directory.delete(recursive: true));
    picker.path = '${directory.path}/donation.jpg';
    await open(tester, locale: AppLocale.zhCn);
    expect(find.byKey(const ValueKey('donation-code-alipay')), findsOneWidget);
    final wechat = find.text(t.aboutPage.donationMethodWechat);
    await tester.ensureVisible(wechat);
    await tester.tap(wechat);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('donation-code-wechat')), findsOneWidget);
    expect(find.byKey(const ValueKey('donation-code-alipay')), findsNothing);
    expect(find.text(t.aboutPage.wechatDonationInstructions), findsOneWidget);
    expect(find.text(t.aboutPage.donationInstructions), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final save = tester.widget<TextButton>(find.widgetWithText(TextButton, t.aboutPage.saveDonationCode));
      await tester.runAsync(() => (save.onPressed! as Future<void> Function())());
      await tester.pumpAndSettle();
      final original = await rootBundle.load(SupportDevelopmentDialog.wechatImagePath);
      expect(
        File(picker.path!).readAsBytesSync(),
        original.buffer.asUint8List(original.offsetInBytes, original.lengthInBytes),
      );
    }
    expect(tester.takeException(), isNull);
  });

  group('open in the payment app', () {
    final launched = <Uri>[];
    final saved = <String>[];
    var launchResult = true;
    Exception? saveError;
    setUp(() {
      launched.clear();
      saved.clear();
      launchResult = true;
      saveError = null;
      SupportDevelopmentDialog.showAppButtons = () => true;
      SupportDevelopmentDialog.launchApp = (uri) async {
        launched.add(uri);
        return launchResult;
      };
      SupportDevelopmentDialog.saveToGallery = (bytes, name) async {
        if (saveError != null) throw saveError!;
        saved.add(name);
      };
    });
    tearDown(() {
      SupportDevelopmentDialog.showAppButtons = () => false;
    });

    Future<void> pickWechat(WidgetTester tester) async {
      final wechat = find.text(t.aboutPage.donationMethodWechat);
      await tester.ensureVisible(wechat);
      await tester.tap(wechat);
      await tester.pumpAndSettle();
    }

    Future<void> tapOpen(WidgetTester tester, String method) async {
      final button = find.byKey(ValueKey('donation-open-$method'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    testWidgets('Alipay opens its own link holding the code', (tester) async {
      await open(tester, locale: AppLocale.zhTw);
      await tapOpen(tester, 'alipay');
      expect(launched.single.scheme, 'alipays');
      expect(launched.single.queryParameters['qrcode'], SupportDevelopmentDialog.alipayCodeUrl);
      expect(find.text(t.aboutPage.alipayNotInstalled), findsNothing);
      launchResult = false;
      await tapOpen(tester, 'alipay');
      expect(find.text(t.aboutPage.alipayNotInstalled), findsOneWidget);
      // Shown in the dialog, not in a snack bar under its barrier.
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byKey(const ValueKey('donation-open-notice')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('WeChat saves the code to the photo library first, then opens WeChat', (tester) async {
      await open(tester, locale: AppLocale.zhTw);
      await pickWechat(tester);
      await tapOpen(tester, 'wechat');
      expect(saved, ['tsdm-client-wechat']);
      expect(launched.single.scheme, 'weixin');
      expect(find.text(t.aboutPage.wechatCodeSaved), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('WeChat missing still keeps the saved code, and a refused library opens nothing', (tester) async {
      await open(tester, locale: AppLocale.zhTw);
      await pickWechat(tester);
      launchResult = false;
      await tapOpen(tester, 'wechat');
      expect(find.text(t.aboutPage.wechatNotInstalled), findsOneWidget);

      launched.clear();
      saveError = GalException(
        type: GalExceptionType.permissionDenied,
        platformException: PlatformException(code: 'PERMISSION_DENIED'),
        stackTrace: StackTrace.empty,
      );
      await tapOpen(tester, 'wechat');
      expect(launched, isEmpty);
      expect(find.text(t.aboutPage.galleryPermissionDenied), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('desktop shows no open-in-app button', (tester) async {
    await open(tester);
    expect(find.byKey(const ValueKey('donation-open-alipay')), findsNothing);
  });

  testWidgets('tapping the code shows it full screen on white, and a tap closes it', (tester) async {
    await open(tester);
    final code = find.byKey(const ValueKey('donation-code-alipay'));
    await tester.ensureVisible(code);
    await tester.tap(code);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('donation-code-enlarged')), findsOneWidget);
    expect(tester.widget<Dialog>(find.byType(Dialog).last).backgroundColor, Colors.white);
    await tester.tap(find.byKey(const ValueKey('donation-code-enlarged')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('donation-code-enlarged')), findsNothing);
    expect(find.byType(SupportDevelopmentDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel and save error leave the dialog usable for a retry', (tester) async {
    await open(tester);
    await tester.tap(find.text(t.aboutPage.saveDonationCode));
    await tester.pumpAndSettle();
    expect(find.text(t.aboutPage.donationCodeSaved), findsNothing);
    picker.fail = true;
    await tester.tap(find.text(t.aboutPage.saveDonationCode));
    await tester.pumpAndSettle();
    expect(find.text(t.aboutPage.donationCodeSaveFailed), findsOneWidget);
    expect(tester.takeException(), isNull);
    final save = tester.widget<TextButton>(find.widgetWithText(TextButton, t.aboutPage.saveDonationCode));
    expect(save.onPressed, isNotNull);
  });
}
