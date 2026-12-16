/// Every way a member's BBCode gets into an editor keeps the text when the editor could not write back what its
/// parser reads from it.
///
/// The parser reads an image left open after a block (`[free][img]`, `[spoiler=x][img]`) into an image without a link,
/// which the editor's writer refuses: `toBBCode()` throws, so the editor can neither show the text (the image fails to
/// build) nor hand it on (send, keep as a draft, save). Every entry has the text read aside first and puts it in raw
/// when the reading cannot be written back:
///
/// * a text loaded into an editor (`loadText`): BBCode pasted or imported with the toolbar, the reply typed (or
///   quoted) in the collapsed reply box, the member's signature, a reply template being edited;
/// * BBCode inserted at the cursor (`insertBBCodeAtCursor`): a reply template picked (reply bar, post editor), quotes
///   and a prefilled reply put into the open reply editor, a saved image picked.
///
/// A text the editor writes back goes in rich, exactly as the parser and the package's own insert give it.
///
/// Synthetic data only (the recorded forms of test_236 and test_310 with other values): nothing reaches a forum.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_bbcode_parser/dart_bbcode_parser.dart';
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_quill/flutter_quill.dart' show Attribute, ChangeSource;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/editor/utils/custom_image_input.dart';
import 'package:tsdm_client/features/editor/widgets/emoji_panel.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/editor/widgets/toolbar.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/view/fast_reply_edit_template_page.dart';
import 'package:tsdm_client/features/post/view/post_edit_page.dart';
import 'package:tsdm_client/features/profile/view/edit_signature_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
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
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/widgets/reply_bar/bloc/reply_bloc.dart';
import 'package:tsdm_client/widgets/reply_bar/models/reply_types.dart';
import 'package:tsdm_client/widgets/reply_bar/reply_bar.dart';
import 'package:tsdm_client/widgets/reply_bar/repository/reply_repository.dart';

/// Texts the parser reads into a document the editor's writer refuses: they end with an image left open after a block.
/// (With text after it the open `[img]` is read as text, and the editor writes that back.)
const _unwritable = ['[free][img]', '[spoiler=x][img]', '第一行\n第二行\n[hide][img]'];

/// A text the editor writes back letter for letter: read into rich text, as before.
const _rich = '[b]粗體[/b] 與 [i]斜體[/i]\n[img]https://example.com/a.png[/img]';

/// An address the saved images take, whose code (`[img]…[/img]`) the parser reads into an image without a link
/// wherever it stands in a text.
const _stickerUrl = 'https://example.com/[free][img]';

/// The one file that runs the parser: every entry goes through its `loadText` or `insertBBCodeAtCursor`.
const _guard = 'lib/extensions/bbcode_editor_controller.dart';

/// The account of the recorded forms.
const _uid = 1031;

const _alice = UserLoginInfo(username: 'Alice', uid: _uid);

const _parameters = ReplyParameters(fid: '2', tid: '3', postTime: null, formHash: 'XXXXXXXX', subject: 'subject');

Translations get _tr => LocaleSettings.instance.currentTranslations;

/// The document of [controller], an empty `attributes` left out: the parser writes one on every piece, and an edit of
/// the document drops it.
List<Map<String, dynamic>> _ops(BBCodeEditorController controller) => [
  for (final op in controller.document.toDelta().toList())
    {
      for (final e in op.toJson().entries)
        if (!(e.key == 'attributes' && e.value is Map && (e.value as Map).isEmpty)) e.key: e.value,
    },
];

/// The document the editor's parser reads from [bbcode]: what an entry showed for it before, and still does for a text
/// that can be written back.
List<Map<String, dynamic>> _parsed(String bbcode) =>
    _ops(buildBBCodeEditorController()..setDocumentFromDelta(parseBBCodeTextToDelta(bbcode)));

/// What reading [controller] as BBCode at every change could not read: the signature editor listens to its editor
/// like this (it counts the length of the signature).
List<Object> _unreadableChanges(BBCodeEditorController controller) {
  final unreadable = <Object>[];
  controller.addListener(() {
    try {
      controller.toForumBBCode();
    } on Object catch (e) {
      unreadable.add(e);
    }
  });
  return unreadable;
}

/// The forum: answers every request through [answer], and records what was posted.
final class _Forum implements HttpClientAdapter {
  ({String body, bool json}) Function(RequestOptions options) answer = (r) => fail('unexpected request: ${r.uri}');

  final posted = <Map<String, String>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    if (options.method == 'POST' && options.data is FormData) {
      posted.add({for (final e in (options.data as FormData).fields) e.key: e.value});
    }
    final a = answer(options);
    return ResponseBody.fromString(
      a.body,
      200,
      headers: {
        Headers.contentTypeHeader: [if (a.json) 'application/json; charset=utf-8' else 'text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Every image request fails at once.
final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    throw DioException.connectionError(requestOptions: options, reason: 'offline');
  }

  @override
  void close({bool force = false}) {}
}

/// The file dialog of the platform: answers [path].
final class _Picker extends FilePicker {
  _Picker(this.path);

  final String path;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => FilePickerResult([PlatformFile(path: path, name: path.split('/').last, size: File(path).lengthSync())]);
}

/// The page of the reply templates standing in for the real one: a tap picks [template].
class _TemplatePicker extends StatelessWidget {
  const _TemplatePicker(this.template);

  final FastReplyTemplateModel template;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(onPressed: () => context.pop(template), child: const Text('pick the template')),
    ),
  );
}

void main() {
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;
  late _Forum forum;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  setUp(() async {
    TsdmAppApi.reset();
    // No emoji of the forum to load in the reply bar's panel: the saved images are its first tab.
    EmojiPanel.debugGroups = const [];
    db = AppDatabase(NativeDatabase.memory());
    storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    forum = _Forum();
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerFactory<NetClientProvider>(
        () => NetClientProvider.buildNoCookie(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
      )
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineAdapter())),
      );
    await settings.init();
    // The account the recorded forms were served to.
    await settings.setValue(SettingsKeys.loginUid, _uid);
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
  });

  tearDown(() async {
    EmojiPanel.debugGroups = null;
    await settingsBloc.close();
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  /// [child] under the providers of the app.
  Widget app(Widget child, {AuthenticationRepository? auth}) => TranslationProvider(
    child: RepositoryProvider<AuthenticationRepository>.value(
      value: auth ?? AuthenticationRepository(user: _alice),
      child: BlocProvider<SettingsBloc>.value(value: settingsBloc, child: child),
    ),
  );

  /// Real time for the database and the fake forum, then the frames.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
  }

  /// The editor on screen.
  BBCodeEditorController editorOf(WidgetTester tester) => tester.widget<RichEditor>(find.byType(RichEditor)).controller;

  group('A. the controller: a text loaded', () {
    for (final text in _unwritable) {
      test('${jsonEncode(text)}: raw, and never an editor that cannot be read', () {
        final controller = buildBBCodeEditorController(initialText: 'before');
        final unreadable = _unreadableChanges(controller);
        controller.loadText(text, parse: true);
        expect(unreadable, isEmpty, reason: 'not even while the reading is checked');
        expect(controller.document.toPlainText(), '$text\n');
        expect(controller.toForumBBCode(), text);
      });
    }

    test('a text the editor writes back: the parsed document as before, raw with the parser off', () {
      final controller = buildBBCodeEditorController(initialText: 'before')..loadText(_rich, parse: true);
      expect(
        controller.document.toDelta().toJson(),
        (buildBBCodeEditorController()..setDocumentFromDelta(parseBBCodeTextToDelta(_rich))).document
            .toDelta()
            .toJson(),
      );
      expect(controller.toForumBBCode(), _rich);
      expect(controller.selection, const TextSelection.collapsed(offset: 0));

      controller.loadText('', parse: true);
      expect(controller.document.toPlainText(), '\n');

      controller.loadText(_rich, parse: false);
      expect(controller.document.toPlainText(), '$_rich\n');
    });
  });

  group('B. the controller: BBCode inserted at the cursor', () {
    /// An editor holding rich text, the cursor after its second character.
    BBCodeEditorController written() => buildBBCodeEditorController()
      ..loadText('[b]甲乙[/b]丙丁', parse: true)
      ..updateSelection(const TextSelection.collapsed(offset: 2), ChangeSource.local);

    for (final text in _unwritable) {
      test('${jsonEncode(text)}: in as the text it is, where the cursor is, the cursor left in front of it', () {
        final controller = written();
        final unreadable = _unreadableChanges(controller);
        // A carriage return is dropped, as the rich insert drops it.
        controller.insertBBCodeAtCursor(text.replaceAll('\n', '\r\n'));
        expect(unreadable, isEmpty);
        expect(controller.toForumBBCode(), '[b]甲乙[/b]$text丙丁');
        expect(controller.selection, const TextSelection.collapsed(offset: 2));
      });
    }

    test('the text that cannot be written back replaces the selection, as a rich insert does', () {
      final controller = written()
        ..updateSelection(const TextSelection(baseOffset: 1, extentOffset: 3), ChangeSource.local)
        ..insertBBCodeAtCursor('[free][img]');
      expect(controller.toForumBBCode(), '[b]甲[/b][free][img]丁');
      expect(controller.selection, const TextSelection.collapsed(offset: 1));
    });

    test('a style toggled for what is typed next does not land on the text that cannot be written back', () {
      // The controller would put it on the first character: `[i][[/i]free][img]`, another text than the member's.
      final controller = written()
        ..formatSelection(Attribute.italic)
        ..insertBBCodeAtCursor('[free][img]');
      expect(controller.toForumBBCode(), '[b]甲乙[/b][free][img]丙丁');
    });

    test('a saved image whose address leaves an image open after a block: its code goes in as text', () {
      expect(parseCustomImageInput(_stickerUrl), _stickerUrl, reason: 'an address the saved images take');
      final code = customImageBBCode(_stickerUrl);
      expect(isCustomImageBBCode(code), isTrue);
      final controller = buildBBCodeEditorController()..insertBBCodeAtCursor(code);
      expect(controller.toForumBBCode(), code);
    });

    test('quotes of floors, one holding such an address: in as the text they are, the blank lines after them too', () {
      const quotes = '[quote]引用一[/quote]\n\n[quote]看這張 [img]$_stickerUrl[/img][/quote]\n\n';
      final controller = written()..insertBBCodeAtCursor(quotes);
      expect(controller.toForumBBCode(), '[b]甲乙[/b]$quotes丙丁');
      expect(controller.selection, const TextSelection.collapsed(offset: 2));
    });

    test("a text the editor writes back: what the package's own insert gives, document and cursor", () {
      const fragments = [
        _rich,
        '[quote]引用[/quote]\n\n',
        '謝謝分享',
        '[free]免費[/free]',
        '行一\r\n行二',
        '[img]https://example.com/a.png[/img]\n',
      ];
      const selections = [
        TextSelection.collapsed(offset: 0),
        TextSelection.collapsed(offset: 2),
        TextSelection(baseOffset: 1, extentOffset: 3),
        TextSelection.collapsed(offset: 4),
      ];
      for (final fragment in fragments) {
        for (final selection in selections) {
          final before = written()
            ..updateSelection(selection, ChangeSource.local)
            ..insertBBCode(fragment);
          final now = written()..updateSelection(selection, ChangeSource.local);
          final unreadable = _unreadableChanges(now);
          now.insertBBCodeAtCursor(fragment);
          final reason = '${jsonEncode(fragment)} at $selection';
          expect(now.document.toDelta().toJson(), before.document.toDelta().toJson(), reason: reason);
          expect(now.selection, before.selection, reason: reason);
          expect(unreadable, isEmpty, reason: reason);
        }
      }
    });
  });

  group('C. the toolbar: BBCode pasted or imported replaces the document', () {
    /// The toolbar of an editor holding `before`, and what a listener reading the editor at every change could not
    /// read.
    Future<(BBCodeEditorController, List<Object>)> pumpToolbar(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = buildBBCodeEditorController(initialText: 'before');
      addTearDown(controller.dispose);
      final unreadable = _unreadableChanges(controller);
      await tester.pumpWidget(
        app(
          MaterialApp(
            home: Scaffold(body: EditorToolbar(bbcodeController: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (controller, unreadable);
    }

    /// Open the import and export sheet and tap [action].
    Future<void> port(WidgetTester tester, String action) async {
      await tester.tap(find.byIcon(Icons.import_export_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await settle(tester);
    }

    void clipboard(WidgetTester tester, String text) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData' ? <String, dynamic>{'text': text} : null,
      );
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    }

    /// A file holding [content], which the file dialog answers.
    void fileToImport(String content) {
      final tmp = Directory.systemTemp.createTempSync('tsdm_1456_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final file = File('${tmp.path}/post.txt')..writeAsStringSync(content);
      FilePicker.platform = _Picker(file.path);
    }

    for (final text in _unwritable) {
      testWidgets('pasted ${jsonEncode(text)}: kept as the text it is, never an editor that cannot be read', (
        tester,
      ) async {
        final (controller, unreadable) = await pumpToolbar(tester);
        clipboard(tester, text.replaceAll('\n', '\r\n'));
        await port(tester, _tr.postEditPage.portation.pasteBBCode);
        expect(unreadable, isEmpty, reason: 'what listens to the editor reads it at every change');
        expect(controller.document.toPlainText(), '$text\n', reason: 'as raw text');
        expect(controller.toForumBBCode(), text);
        expect(find.text(_tr.postEditPage.portation.pasteBBCode), findsNothing, reason: 'the sheet closed');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('imported from a file that ends with "[spoiler=x][img]": kept as the text it is', (tester) async {
      fileToImport('第一行\r\n[spoiler=x][img]');
      final (controller, unreadable) = await pumpToolbar(tester);
      await port(tester, _tr.postEditPage.portation.importBBCode);
      expect(unreadable, isEmpty);
      expect(controller.document.toPlainText(), '第一行\n[spoiler=x][img]\n');
      expect(controller.toForumBBCode(), '第一行\n[spoiler=x][img]');
      expect(find.text(_tr.postEditPage.portation.importBBCode), findsNothing, reason: 'the sheet closed');
      expect(tester.takeException(), isNull);
    });

    testWidgets('pasted or imported BBCode the editor writes back: rich as before, carriage returns dropped', (
      tester,
    ) async {
      fileToImport('[b]匯入[/b]\r\n$_rich');
      final (controller, unreadable) = await pumpToolbar(tester);
      clipboard(tester, _rich.replaceAll('\n', '\r\n'));
      await port(tester, _tr.postEditPage.portation.pasteBBCode);
      expect(_ops(controller), _parsed(_rich));
      expect(controller.toForumBBCode(), _rich);

      await port(tester, _tr.postEditPage.portation.importBBCode);
      expect(_ops(controller), _parsed('[b]匯入[/b]\n$_rich'));
      expect(unreadable, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('D. an editor opened on a text', () {
    /// The editor of the reply template [template], and the template it pops when saved.
    Future<Future<FastReplyTemplateModel?>> pumpTemplateEditor(
      WidgetTester tester,
      FastReplyTemplateModel template,
    ) async {
      tester.view
        ..physicalSize = const Size(1200, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('the templates')),
          ),
          GoRoute(
            path: '/edit',
            builder: (_, _) => FastReplyTemplateEditPage(FastReplyTemplateEditType.edit, template),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(app(MaterialApp.router(routerConfig: router)));
      final saved = router.push<FastReplyTemplateModel>('/edit');
      await settle(tester);
      return saved;
    }

    for (final text in _unwritable) {
      testWidgets('a reply template holding ${jsonEncode(text)}: edited as the text it is, saved as written', (
        tester,
      ) async {
        final saved = await pumpTemplateEditor(tester, FastReplyTemplateModel(name: 'thanks', data: text));
        expect(tester.takeException(), isNull, reason: 'the editor builds');
        expect(editorOf(tester).document.toPlainText(), '$text\n');
        await tester.tap(find.byIcon(Icons.save_outlined));
        await settle(tester);
        expect(await saved, FastReplyTemplateModel(name: 'thanks', data: text));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a reply template the editor writes back: rich as before', (tester) async {
      await pumpTemplateEditor(tester, const FastReplyTemplateModel(name: 'thanks', data: _rich));
      expect(_ops(editorOf(tester)), _parsed(_rich));
      expect(tester.takeException(), isNull);
    });

    /// The signature editor of a member whose signature is [signature], as the forum's app API tells it.
    Future<void> pumpSignatureEditor(WidgetTester tester, String signature) async {
      tester.view
        ..physicalSize = const Size(1200, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final form = jsonDecode(File('test/data/profile_edit/signature_info_v17.json').readAsStringSync()) as Map;
      ((form['signature'] as Map)['input'] as Map)['value'] = signature;
      forum.answer = (r) => r.method == 'POST'
          ? (
              body: jsonEncode({
                'ok': 1,
                'api': 1,
                'time': 1700000000,
                'uid': _uid,
                'formhash': 'XXXXXXXX',
                'type': 'result',
                'schema': 13,
                'kind': 'page',
                'message': '',
                'message_key': '',
                'url': '',
                'handlekey': '',
                'values': <String, Object?>{},
                'login': 0,
                'alert': '',
                'head': '',
                'document': "<script type=\"text/javascript\">parent.show_success('');</script>",
              }),
              json: true,
            )
          : (body: jsonEncode(form), json: true);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('the profile')),
          ),
          GoRoute(path: '/signature', builder: (_, _) => const EditSignaturePage()),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(app(MaterialApp.router(routerConfig: router)));
      unawaited(router.push('/signature'));
      await settle(tester);
    }

    for (final text in _unwritable) {
      testWidgets('a signature holding ${jsonEncode(text)}: the editor opens on the text it is, saved as written', (
        tester,
      ) async {
        await pumpSignatureEditor(tester, text);
        expect(tester.takeException(), isNull, reason: 'the page builds');
        expect(editorOf(tester).document.toPlainText(), '$text\n');
        await tester.tap(find.byIcon(Icons.cloud_upload_outlined));
        await settle(tester);
        expect(forum.posted.single['sightml'], text);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a signature the editor writes back: rich as before', (tester) async {
      const signature = '[b]簽名[/b] 與 [i]斜體[/i]';
      await pumpSignatureEditor(tester, signature);
      expect(_ops(editorOf(tester)), _parsed(signature));
      expect(tester.takeException(), isNull);
    });
  });

  group('E. the reply bar', () {
    /// A thread page with a reply bar, under a router that has the page of the reply templates (it picks [template]).
    Future<ReplyBarController> pumpReplyBar(WidgetTester tester, {FastReplyTemplateModel? template}) async {
      final controller = ReplyBarController();
      final auth = AuthenticationRepository(user: _alice);
      final bloc = ReplyBloc(replyRepository: const ReplyRepository())
        ..add(const ReplyParametersUpdated(_parameters))
        ..add(const ReplyThreadClosed(closed: false));
      addTearDown(() async {
        await bloc.close();
        await auth.dispose();
      });
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              resizeToAvoidBottomInset: false,
              body: const Center(child: Text('thread page')),
              bottomNavigationBar: ReplyBar(controller: controller, replyType: ReplyTypes.thread),
            ),
          ),
          GoRoute(
            path: ScreenPaths.fastReplyTemplate,
            name: ScreenPaths.fastReplyTemplate,
            builder: (_, _) => _TemplatePicker(template ?? const FastReplyTemplateModel(name: 'none', data: '')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        app(
          BlocProvider<ReplyBloc>.value(
            value: bloc,
            child: MaterialApp.router(routerConfig: router),
          ),
          auth: auth,
        ),
      );
      await tester.pumpAndSettle();
      return controller;
    }

    Future<void> pickTemplate(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.quickreply_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('pick the template'));
      await tester.pumpAndSettle();
    }

    for (final text in _unwritable) {
      testWidgets('the box holds ${jsonEncode(text)} (typed there, or a quote): the editor opens on the text it is', (
        tester,
      ) async {
        final controller = await pumpReplyBar(tester);
        // No editor yet: the quotes of floors go to the collapsed box.
        controller.insertBBCode(text);
        await tester.pumpAndSettle();
        controller.setHintText('reply');
        await tester.pumpAndSettle();
        expect(controller.showingEditor, isTrue);
        expect(tester.takeException(), isNull, reason: 'the editor builds');
        expect(editorOf(tester).document.toPlainText(), '$text\n');
        expect(editorOf(tester).toForumBBCode(), text);

        // Closed without sending: the editor hands the reply back to the box as written.
        controller.closeEditor();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'the editor hands its text back');
        expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, text);
      });

      testWidgets('${jsonEncode(text)} put into the open editor (quotes, a prefilled reply): in as the text it is', (
        tester,
      ) async {
        final controller = await pumpReplyBar(tester);
        controller.setHintText('reply');
        await tester.pumpAndSettle();
        editorOf(tester).insertTextAtCursor('已寫的 ');
        controller.insertBBCode(text);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(editorOf(tester).toForumBBCode(), '已寫的 $text');
      });

      testWidgets('a reply template holding ${jsonEncode(text)} picked in the reply bar: in as the text it is', (
        tester,
      ) async {
        final controller = await pumpReplyBar(
          tester,
          template: FastReplyTemplateModel(name: 'thanks', data: text),
        );
        controller.setHintText('reply');
        await tester.pumpAndSettle();
        await pickTemplate(tester);
        expect(tester.takeException(), isNull);
        expect(editorOf(tester).toForumBBCode(), text);
      });
    }

    testWidgets('a saved image whose address leaves an image open after a block, picked: its code goes in as text', (
      tester,
    ) async {
      await tester.runAsync(() => storage.addCustomImage(url: _stickerUrl, name: 'sticker'));
      final controller = await pumpReplyBar(tester);
      controller.setHintText('reply');
      await tester.pumpAndSettle();
      try {
        await tester.tap(find.byKey(const ValueKey('reply-bar-emoji')));
        await settle(tester);
        await tester.tap(find.text(_tr.bbcodeEditor.customImage.tab));
        await settle(tester);
        await tester.tap(find.byTooltip('sticker'));
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(editorOf(tester).toForumBBCode(), customImageBBCode(_stickerUrl));
      } finally {
        // The panel stays open and watches the saved images in the database: off the screen, and the timer that ends
        // the watch runs out. Left pending (a failure above too), it keeps the database from closing.
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 100));
      }
    });

    testWidgets('texts the editor writes back go in rich as before: the box, the open editor, a template', (
      tester,
    ) async {
      final controller = await pumpReplyBar(
        tester,
        template: const FastReplyTemplateModel(name: 't', data: _rich),
      );
      controller.insertBBCode(_rich);
      await tester.pumpAndSettle();
      controller.setHintText('reply');
      await tester.pumpAndSettle();
      expect(_ops(editorOf(tester)), _parsed(_rich));

      // What the package's own insert gives from the same document and selection.
      const selection = TextSelection(baseOffset: 1, extentOffset: 2);
      final expected = buildBBCodeEditorController()
        ..setDocumentFromDelta(parseBBCodeTextToDelta(_rich))
        ..updateSelection(selection, ChangeSource.local)
        ..insertBBCode('[quote]引用[/quote]\n\n')
        ..insertBBCode(_rich);
      editorOf(tester).updateSelection(selection, ChangeSource.local);
      controller.insertBBCode('[quote]引用[/quote]\n\n');
      await tester.pumpAndSettle();
      await pickTemplate(tester);
      expect(_ops(editorOf(tester)), _ops(expected));
      expect(editorOf(tester).selection, expected.selection);
      expect(tester.takeException(), isNull);
    });
  });

  group('F. the post editor', () {
    /// The editor of a new thread, under a router that has the page of the reply templates (it picks [template]).
    Future<void> pumpPostEditor(WidgetTester tester, FastReplyTemplateModel template) async {
      tester.view
        ..physicalSize = const Size(1200, 800)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final form = File('test/data/tsdmapp/post_v16_newthread.json').readAsStringSync();
      forum.answer = (r) => (body: form, json: true);
      final auth = AuthenticationRepository(user: _alice);
      addTearDown(auth.dispose);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('below the editor')),
          ),
          GoRoute(
            path: '/edit',
            builder: (_, _) => const PostEditPage(editType: PostEditType.newThread, fid: '7', tid: null, pid: null),
          ),
          GoRoute(
            path: ScreenPaths.fastReplyTemplate,
            name: ScreenPaths.fastReplyTemplate,
            builder: (_, _) => _TemplatePicker(template),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(app(MaterialApp.router(routerConfig: router), auth: auth));
      unawaited(router.push('/edit'));
      await settle(tester);
    }

    Future<void> pickTemplate(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.quickreply_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('pick the template'));
      await tester.pumpAndSettle();
    }

    /// Off the screen, and the timers of the page (its draft) run out.
    Future<void> leave(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    }

    for (final text in _unwritable) {
      testWidgets('a reply template holding ${jsonEncode(text)} picked in the post editor: in as the text it is', (
        tester,
      ) async {
        await pumpPostEditor(tester, FastReplyTemplateModel(name: 'thanks', data: text));
        await pickTemplate(tester);
        expect(tester.takeException(), isNull);
        expect(editorOf(tester).toForumBBCode(), text);
        await leave(tester);
      });
    }

    testWidgets('a reply template the editor writes back, picked in the post editor: rich as before', (tester) async {
      await pumpPostEditor(tester, const FastReplyTemplateModel(name: 'thanks', data: _rich));
      await pickTemplate(tester);
      final expected = buildBBCodeEditorController()..insertBBCode(_rich);
      expect(_ops(editorOf(tester)), _ops(expected));
      expect(tester.takeException(), isNull);
      await leave(tester);
    });
  });

  group('G. no other entry', () {
    test('only $_guard runs the parser', () {
      // The parser itself, and the package's own insert, which runs it unguarded. `ReplyBarController.insertBBCode`
      // (declared in the reply bar, called by the thread page) is another method: it hands the text to the guarded
      // insert, or to the box whose text `loadText` reads when the editor opens.
      final unguarded = RegExp(r'\bparseBBCodeTextToDelta\b|(?<!void )\binsertBBCode\s*\(');
      const replyBarCallers = {'lib/features/thread/v1/view/thread_page.dart'};
      final offenders = <String>[];
      for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
        final path = file.path.replaceAll(r'\', '/');
        if (!path.endsWith('.dart') || path.endsWith('.g.dart') || path == _guard) {
          continue;
        }
        // The whole file: a call the formatter split over two lines is found too.
        final content = file.readAsStringSync();
        for (final m in unguarded.allMatches(content)) {
          if (m.group(0)!.startsWith('insertBBCode') && replyBarCallers.contains(path)) {
            continue;
          }
          final line = '\n'.allMatches(content.substring(0, m.start)).length + 1;
          offenders.add('$path:$line: ${m.group(0)}');
        }
      }
      expect(offenders, isEmpty, reason: 'load with loadText, insert with insertBBCodeAtCursor');
      expect(File(_guard).readAsStringSync(), allOf(contains('parseBBCodeTextToDelta('), contains('insertBBCode(')));
    });
  });
}
