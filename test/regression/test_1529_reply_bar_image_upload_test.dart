/// A reply can carry a picture from the device: the toolbar of the reply editor shows the image button of the post
/// editor (gallery, camera, clipboard) where the reply page's form of the forum's app API offers image upload. The
/// picture goes up as an attachment of the account replying, in at the cursor as `[attachimg]aid[/attachimg]` on a line
/// of its own (after what was selected meanwhile, which stays), and the reply binds it when it is sent
/// (`attachnew[aid][description]`).
///
/// The upload comes with what the editor asks of the reply page for the forum's limits anyway: no request is added for
/// it, and its place in the toolbar waits empty meanwhile (the rows do not move when it comes); when that request
/// fails, the page read for the custom emojis offers the upload. The floating window a floor's reply is sent from
/// offers none (the plugin leaves it out), and the picture still binds. No button without that form (the forum's own
/// window), for an older plugin whose form has no upload, for a page served to another account (one logged in after a
/// logout asks the page again), in a private message, in a thread that turns out closed while the editor is open. The
/// send button waits for the picker and the upload, which a progress bar at the top and the send button tell; a picker
/// answering after the editor closed, or after the account or the thread changed, puts nothing in and uploads nothing;
/// a picture going up as the editor collapses still goes into the reply (the box, or an editor opened meanwhile, which
/// waits for it). While the reply is on its way the image button waits, and a picture picked as a reply started is
/// dropped: the editor is cleared once the reply is stored. The image editor opens first as the settings say, or from a
/// long press on the button; left, nothing goes up. The menu works from the keyboard alone (it opens with the focus on
/// its first source, Escape gives the focus back to the button); a tap leaves the focus in the editor, and on a phone
/// the menu opens above the on-screen keyboard, which stays up. A photo goes without its GPS position as the settings
/// say; what went wrong is told above the keyboard, and on a desktop the editor has the focus again afterwards. The
/// code of an own upload in a restored draft is bound while the forum keeps it unused, never one bound elsewhere; a
/// picture put in by an earlier editor is checked again when the editor opens.
///
/// Synthetic accounts and forms only (the recorded reply page of test_842, de-identified): nothing reaches a forum.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_quill/flutter_quill.dart' show Attribute, ChangeSource;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/custom_emoji/repository/custom_emoji_store.dart';
import 'package:tsdm_client/features/custom_emoji/utils/custom_emoji_image.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/editor/widgets/toolbar.dart';
import 'package:tsdm_client/features/post/utils/image_upload.dart';
import 'package:tsdm_client/features/post/view/image_upload_edit_page.dart';
import 'package:tsdm_client/features/post/widgets/image_upload_button.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/widgets/reply_bar/bloc/reply_bloc.dart';
import 'package:tsdm_client/widgets/reply_bar/models/reply_types.dart';
import 'package:tsdm_client/widgets/reply_bar/reply_bar.dart';
import 'package:tsdm_client/widgets/reply_bar/repository/reply_repository.dart';

const _dir = 'test/data/tsdmapp';

/// The account replying (Bob).
const _uid = 1001;

const _params = ReplyParameters(fid: '2', tid: '9600001', postTime: '1700000000', formHash: 'XXXXXXXX', subject: '');

const _floorAction = 'forum.php?mod=post&action=reply&fid=2&tid=9600001&repquote=9700002&extra=&page=1';

/// The position a camera app writes into the XMP packet of a photo (made up).
const _xmpWithPosition =
    '<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"> '
    '<rdf:Description rdf:about="" xmlns:exif="http://ns.adobe.com/exif/1.0/" '
    'exif:GPSLatitude="12,34.946N" exif:GPSLongitude="98,76.905E"/> '
    '</rdf:RDF></x:xmpmeta>';

Map<String, dynamic> _json(String name) => jsonDecode(File('$_dir/$name').readAsStringSync()) as Map<String, dynamic>;

/// The reply page of the thread as the forum's app API serves it to the account [uid] (`post_v16_reply.json`): the
/// upload of that account, and its uploads the forum keeps [unused].
Map<String, dynamic> _page({int uid = _uid, List<int> unused = const []}) {
  final page = _json('post_v16_reply.json')
    ..['uid'] = uid
    ..['formhash'] = 'XXXXXXXX';
  ((page['submit'] as Map<String, dynamic>)['fields'] as Map<String, dynamic>)['formhash'] = 'XXXXXXXX';
  (page['thread'] as Map<String, dynamic>)['authorid'] = 1000;
  final attach = page['attach'] as Map<String, dynamic>;
  (attach['upload'] as Map<String, dynamic>)['uid'] = uid;
  attach['unused'] = [
    for (final aid in unused) {'aid': aid, 'isimage': 1, 'filename': 'photo_$aid.jpg'},
  ];
  return page;
}

/// The forum's answer to a reply it stored (`write_v13_reply_ok.json`).
String _stored() => jsonEncode(
  _json('write_v13_reply_ok.json')
    ..['uid'] = _uid
    ..['formhash'] = 'XXXXXXXX',
);

Uint8List _png() => img.encodePng(img.Image(width: 24, height: 24)..clear(img.ColorRgb8(200, 80, 40)));

/// A photo of 16 by 8 that tells where it was taken: the XMP packet with the position right after its APP0.
Uint8List _photo() {
  final jpeg = img.encodeJpg(img.Image(width: 16, height: 8)..clear(img.ColorRgb8(30, 120, 200)));
  final payload = [...'http://ns.adobe.com/xap/1.0/'.codeUnits, 0, ...utf8.encode(_xmpWithPosition)];
  final app0End = 4 + (jpeg[4] << 8 | jpeg[5]);
  return Uint8List.fromList([
    ...jpeg.sublist(0, app0End),
    ...[0xFF, 0xE1, (payload.length + 2) >> 8, (payload.length + 2) & 0xff, ...payload],
    ...jpeg.sublist(app0End),
  ]);
}

bool _contains(List<int> haystack, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

/// The gallery: picks [paths], answered once [gate] completes when set.
final class _Picker extends FilePicker {
  List<String> paths = const [];

  Completer<void>? gate;

  /// Thrown once by the next pick instead of an answer, when set.
  Exception? throwNext;

  /// Times the gallery was opened.
  int opened = 0;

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
  }) async {
    opened++;
    await gate?.future;
    if (throwNext case final error?) {
      throwNext = null;
      throw error;
    }
    return FilePickerResult([
      for (final path in paths) PlatformFile(path: path, name: path.split('/').last, size: File(path).lengthSync()),
    ]);
  }
}

/// The account in use, switched by setting [uid] (the app's own switch asks the forum); logged out and in again by
/// setting [user] too.
final class _Auth extends AuthenticationRepository {
  _Auth()
    : super(
        user: const UserLoginInfo(username: 'Bob', uid: _uid),
      );

  int? uid = _uid;

  UserLoginInfo? user = const UserLoginInfo(username: 'Bob', uid: _uid);

  @override
  int? get effectiveCurrentUid => uid;

  @override
  UserLoginInfo? get currentUser => user;
}

/// Answers the reply page and the reply windows ([page]; the floating window without the upload, as the plugin
/// does), the uploads (aid [aid] on, listed in [page] as unused until a reply is stored) and the replies; records every
/// request.
final class _Forum implements HttpClientAdapter {
  _Forum(this.page);

  final Map<String, dynamic> page;

  int aid = 1700;

  /// When set, the uploads are refused with this error of the forum.
  int? refuse;

  /// When set, an upload is answered once it completes.
  Completer<void>? uploadGate;

  /// When set, a reply is answered once it completes.
  Completer<void>? replyGate;

  /// When set, the reply page and the reply windows are answered once it completes.
  Completer<void>? pageGate;

  /// The next this many reply pages or reply windows asked fail as if offline.
  int offlinePages = 0;

  final requests = <({String method, Uri uri, Map<String, String> form})>[];

  /// The bodies of the uploads, as they were sent.
  final uploads = <Uint8List>[];

  /// The reply page or a reply window asked.
  List<Uri> get replyPages => [
    for (final r in requests)
      if (r.method == 'GET' && r.uri.queryParameters['action'] == 'reply') r.uri,
  ];

  List<Map<String, String>> get replies => [
    for (final r in requests)
      if (r.method == 'POST' && r.uri.queryParameters['replysubmit'] == 'yes') r.form,
  ];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final uri = options.uri;
    final q = uri.queryParameters;
    final bytes = requestStream == null ? <int>[] : await requestStream.fold<List<int>>([], (a, b) => a..addAll(b));
    final upload = uri.path.endsWith('/misc.php') && q['mod'] == 'swfupload';
    requests.add((
      method: options.method,
      uri: uri,
      form: upload || bytes.isEmpty ? const {} : Uri.splitQueryString(utf8.decode(bytes)),
    ));
    String answer;
    if (upload) {
      uploads.add(Uint8List.fromList(bytes));
      await uploadGate?.future;
      final error = refuse;
      if (error != null) {
        answer = 'DISCUZUPLOAD|1|$error|0|0|||0';
      } else {
        final id = aid++;
        if (page['attach'] case final Map<String, dynamic> attach) {
          attach['unused'] = [
            ...?attach['unused'] as List<dynamic>?,
            {'aid': id, 'isimage': 1, 'filename': 'photo_$id.jpg'},
          ];
        }
        answer = 'DISCUZUPLOAD|1|0|$id|1|202612/13/photo.jpg|photo.jpg|0';
      }
    } else if (options.method == 'POST' && q['replysubmit'] == 'yes') {
      await replyGate?.future;
      answer = _stored();
    } else if (options.method == 'GET' && q['action'] == 'reply') {
      await pageGate?.future;
      if (offlinePages > 0) {
        offlinePages--;
        throw DioException.connectionError(requestOptions: options, reason: 'offline');
      }
      // The floating window a reply to a floor is sent from: the plugin leaves the upload out of it.
      answer = jsonEncode(q['infloat'] == 'yes' ? {...page, 'attach': null, 'float': 1} : page);
    } else {
      throw DioException.connectionError(requestOptions: options, reason: 'offline');
    }
    return ResponseBody.fromString(
      answer,
      200,
      headers: {
        Headers.contentTypeHeader: [if (answer.startsWith('{')) 'application/json' else 'text/plain; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late AppDatabase db;
  late SettingsRepository settings;
  late Directory tmp;
  late _Forum forum;
  late _Picker picker;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessenger messenger() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('reply_bar_image_upload_');
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty);
    await settings.init();
    TsdmAppApi.notePostForm();
    // The files written for an upload go into a directory of the test.
    messenger().setMockMethodCallHandler(pathProvider, (_) async => '${tmp.path}/tmp');
    picker = _Picker();
    FilePicker.platform = picker;
  });

  tearDown(() async {
    messenger().setMockMethodCallHandler(pathProvider, null);
    TsdmAppApi.reset();
    await getIt.reset();
    await settings.dispose();
    await db.close();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  void registerForum(_Forum adapter) {
    forum = adapter;
    getIt.registerFactory<NetClientProvider>(
      () => NetClientProvider.build(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = adapter),
    );
  }

  /// A pack with a custom emoji of the member's: the editor reads the reply page for them as it opens.
  Future<void> registerEmojis() async {
    final dir = Directory('${tmp.path}/emoji_packs')..createSync();
    final store = CustomEmojiStore(directory: () async => dir, prepare: (bytes) async => prepareCustomEmoji(bytes));
    await store.load();
    final pack = await store.createPack('貓');
    await store.addImages(pack.id, [() async => _png()]);
    getIt.registerSingleton<CustomEmojiStore>(store);
  }

  /// A picture of the member's at [name] in the gallery, picked next.
  String inGallery(String name, Uint8List bytes) {
    final file = File('${tmp.path}/$name')..writeAsBytesSync(bytes);
    picker.paths = [file.path];
    return file.path;
  }

  Future<(ReplyBarController, ReplyBloc, _Auth)> pumpBar(
    WidgetTester tester, {
    ReplyTypes type = ReplyTypes.thread,
    Widget body = const Center(child: Text('thread page')),
  }) async {
    final controller = ReplyBarController();
    final auth = _Auth();
    final bloc = ReplyBloc(replyRepository: const ReplyRepository());
    if (type == ReplyTypes.thread) {
      bloc
        ..add(const ReplyThreadClosed(closed: false))
        ..add(const ReplyParametersUpdated(_params));
    }
    addTearDown(() async {
      // A test failing while the forum held a request leaves the bloc's handler waiting in the test's fake time, which
      // no longer passes: not waited for long, the tests after it still run.
      await bloc.close().timeout(const Duration(seconds: 2), onTimeout: () {});
      await auth.dispose();
    });
    await tester.pumpWidget(
      RepositoryProvider<AuthenticationRepository>.value(
        value: auth,
        child: BlocProvider<ReplyBloc>.value(
          value: bloc,
          child: TranslationProvider(
            child: MaterialApp(
              scaffoldMessengerKey: snackbarKey,
              home: Scaffold(
                resizeToAvoidBottomInset: false,
                body: body,
                bottomNavigationBar: ReplyBar(controller: controller, replyType: type),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (controller, bloc, auth);
  }

  /// Real time for the files, the isolates and the forum until [done]. A spinner turns while a picture is picked or
  /// goes up: no pumpAndSettle.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 50 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  final imageButton = find.byKey(const ValueKey('reply-bar-image-upload'));

  IconButton imageIconButton(WidgetTester tester) =>
      tester.widget<IconButton>(find.descendant(of: imageButton, matching: find.byType(IconButton)));

  String editorText(WidgetTester tester) =>
      tester.widget<RichEditor>(find.byType(RichEditor)).controller.toForumBBCode();

  FilledButton sendButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const ValueKey('reply-bar-send')));

  /// Choose the gallery in the menu of the image button; the picker may still be open after ([_Picker.gate]).
  Future<void> pick(WidgetTester tester) async {
    await tester.tap(imageButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.imageUpload.gallery).last);
    // The choice runs once the menu took the tap.
    await tester.pump();
    await tester.pump();
  }

  Future<void> openEditor(WidgetTester tester, ReplyBarController controller, {bool floor = false}) async {
    if (floor) controller.replyAction = _floorAction;
    controller.setHintText(floor ? '回覆 Alice #2' : '');
    await settle(tester);
  }

  testWidgets(
    'the image button shows where the reply page offers image upload, asked with the limits: no request more',
    (
      tester,
    ) async {
      registerForum(_Forum(_page()));
      final (controller, _, _) = await pumpBar(tester);
      await openEditor(tester, controller);
      expect(imageButton, findsOneWidget);
      expect(forum.replyPages, hasLength(1), reason: 'the reply page asked for the limits of the forum');
      expect(
        forum.replyPages.single.queryParameters['infloat'],
        isNull,
        reason: 'the floating window offers no upload',
      );

      controller.closeEditor();
      await settle(tester);
      await openEditor(tester, controller);
      expect(imageButton, findsOneWidget);
      expect(forum.replyPages, hasLength(1), reason: 'nothing more asked when the editor opens again');
      expect(tester.takeException(), isNull);
    },
  );

  for (final floor in [false, true]) {
    testWidgets(
      'a picture goes up once, in at the cursor, and the reply binds it (${floor ? 'a floor' : 'the thread'})',
      (
        tester,
      ) async {
        registerForum(_Forum(_page()));
        final (controller, bloc, _) = await pumpBar(tester);
        await openEditor(tester, controller, floor: floor);
        final editor = tester.widget<RichEditor>(find.byType(RichEditor)).controller..insertBBCode('今天拍的照片很好');
        await tester.pumpAndSettle();
        // The cursor after "照片".
        editor.updateSelection(const TextSelection.collapsed(offset: 6), ChangeSource.local);
        inGallery('shot.png', _png());
        await pick(tester);
        await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));
        expect(editorText(tester), '今天拍的照片\n[attachimg]1700[/attachimg]\n很好');
        expect(forum.uploads, hasLength(1));
        expect(picker.opened, 1);
        expect(_contains(forum.uploads.single, utf8.encode('$_uid')), isTrue, reason: 'as the account replying');

        final pages = forum.replyPages.length;
        await tester.tap(find.byKey(const ValueKey('reply-bar-send')));
        await settle(tester);
        expect(bloc.state.status, ReplyStatus.success);
        final form = forum.replies.single;
        expect(form['message'], contains('[attachimg]1700[/attachimg]'));
        expect(form.keys.where((e) => e.startsWith('attachnew')), ['attachnew[1700][description]']);
        if (floor) {
          // The reply to a floor reads its floating window around the post anyway; that window leaves the upload out.
          expect(forum.replyPages.skip(pages).map((e) => e.queryParameters['infloat']), contains('yes'));
        } else {
          expect(forum.replyPages, hasLength(pages), reason: 'bound as the picture put in here, not looked up');
        }
        expect(forum.uploads, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a picture whose code was taken out before sending binds nothing', (tester) async {
    registerForum(_Forum(_page()));
    final (controller, bloc, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    inGallery('shot.png', _png());
    await pick(tester);
    await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));

    final editor = tester.widget<RichEditor>(find.byType(RichEditor)).controller..clear();
    await tester.pumpAndSettle();
    editor.insertBBCode('改寫成只有文字的回覆');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reply-bar-send')));
    await settle(tester);
    expect(bloc.state.status, ReplyStatus.success);
    expect(forum.replies.single['message'], isNot(contains('[attachimg]')));
    expect(forum.replies.single.keys.where((e) => e.startsWith('attachnew')), isEmpty);
  });

  testWidgets('the send button waits while the picker is open and while the picture goes up', (tester) async {
    registerForum(_Forum(_page()));
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    tester.widget<RichEditor>(find.byType(RichEditor)).controller.insertBBCode('這張是今天拍的照片');
    await tester.pumpAndSettle();
    expect(sendButton(tester).onPressed, isNotNull);

    inGallery('shot.png', _png());
    picker.gate = Completer<void>();
    forum.uploadGate = Completer<void>();
    await pick(tester);
    expect(sendButton(tester).onPressed, isNull, reason: 'the picker is open');
    expect(find.byKey(const ValueKey('reply-bar-image-uploading')), findsOneWidget);

    picker.gate!.complete();
    await until(tester, () => forum.uploads.isNotEmpty);
    expect(forum.uploads, hasLength(1));
    await tester.pump();
    expect(sendButton(tester).onPressed, isNull, reason: 'the picture is going up');

    forum.uploadGate!.complete();
    await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));
    await tester.pump();
    expect(sendButton(tester).onPressed, isNotNull);
    expect(imageButton, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('while the reply is on its way the image button waits: nothing is picked, nothing goes up', (
    tester,
  ) async {
    registerForum(_Forum(_page())..replyGate = Completer<void>());
    final (controller, bloc, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    tester.widget<RichEditor>(find.byType(RichEditor)).controller.insertBBCode('先送出的文字');
    await tester.pumpAndSettle();
    inGallery('shot.png', _png());
    expect(imageIconButton(tester).onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('reply-bar-send')));
    await until(tester, () => forum.replies.isNotEmpty);
    expect(bloc.state.status, ReplyStatus.loading, reason: 'the forum holds the reply');
    expect(imageIconButton(tester).onPressed, isNull, reason: 'the editor is cleared once the reply is stored');
    await tester.tap(imageButton);
    await tester.longPress(imageButton);
    await tester.pump();
    expect(find.text(t.imageUpload.gallery), findsNothing, reason: 'no menu');

    forum.replyGate!.complete();
    await settle(tester);
    expect(bloc.state.status, ReplyStatus.success);
    expect(picker.opened, 0);
    expect(forum.uploads, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a picture picked while a reply started meanwhile is dropped: it would go up and be cleared', (
    tester,
  ) async {
    registerForum(_Forum(_page())..replyGate = Completer<void>());
    final (controller, bloc, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    final path = inGallery('shot.png', _png());
    picker.gate = Completer<void>();
    await pick(tester);
    expect(picker.opened, 1);

    // Sent past the button (an answer to the forum's check sends it again): the reply is on its way.
    bloc.add(const ReplyToThreadRequested(replyParameters: _params, replyMessage: '另一則回覆'));
    await until(tester, () => forum.replies.isNotEmpty);
    expect(bloc.state.status, ReplyStatus.loading);
    picker.gate!.complete();
    await settle(tester);
    expect(forum.uploads, isEmpty);
    expect(editorText(tester), isNot(contains('[attachimg]')));
    expect(File(path).existsSync(), isTrue, reason: "the member's own file stays");

    forum.replyGate!.complete();
    await settle(tester);
    expect(bloc.state.status, ReplyStatus.success);
    expect(forum.uploads, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on a desktop the editor has the focus again once the picture is in, or the picker was left', (
    tester,
  ) async {
    registerForum(_Forum(_page()));
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    final editorFocus = tester.widget<RichEditor>(find.byType(RichEditor)).editorFocusNode!;
    Future<void> clickGallery() async {
      await tester.tap(imageButton, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.imageUpload.gallery).last, kind: PointerDeviceKind.mouse);
      await tester.pump();
      await tester.pump();
    }

    picker.paths = const [];
    await clickGallery();
    await settle(tester);
    expect(picker.opened, 1);
    expect(editorFocus.hasPrimaryFocus, isTrue, reason: 'nothing picked');

    inGallery('shot.png', _png());
    await clickGallery();
    await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));
    await tester.pump();
    expect(editorFocus.hasPrimaryFocus, isTrue, reason: 'writing goes on after the picture');
    expect(tester.takeException(), isNull);
  });

  testWidgets('on a desktop a picture going up a while leaves the focus where it was moved meanwhile', (tester) async {
    registerForum(_Forum(_page())..uploadGate = Completer<void>());
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    final editorFocus = tester.widget<RichEditor>(find.byType(RichEditor)).editorFocusNode!;
    inGallery('shot.png', _png());
    await tester.tap(imageButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.imageUpload.gallery).last, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.pump();
    await until(tester, () => forum.uploads.isNotEmpty);
    await tester.pump();
    expect(editorFocus.hasPrimaryFocus, isTrue, reason: 'back in the editor once the picker answered');

    // The keys go elsewhere while it goes up (a click on the list beside the thread, a page opened on top).
    editorFocus.unfocus();
    await tester.pump();
    expect(editorFocus.hasFocus, isFalse);

    forum.uploadGate!.complete();
    await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));
    await tester.pump();
    expect(editorText(tester), contains('[attachimg]1700[/attachimg]'), reason: 'checked once the picture is in');
    expect(editorFocus.hasFocus, isFalse, reason: 'what is typed next goes where the focus went, not into the reply');
    expect(tester.takeException(), isNull);
  });

  testWidgets('on a desktop a picker that fails hands the focus back to the editor all the same', (tester) async {
    registerForum(_Forum(_page()));
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    final editorFocus = tester.widget<RichEditor>(find.byType(RichEditor)).editorFocusNode!;
    inGallery('shot.png', _png());
    picker.throwNext = PlatformException(code: 'portal', message: 'no file chooser');
    await tester.tap(imageButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.imageUpload.gallery).last, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.pump();
    await settle(tester);
    expect(picker.opened, 1);
    expect(editorFocus.hasPrimaryFocus, isTrue, reason: 'the click on the menu took it, the failure gives it back');
    expect(forum.uploads, isEmpty);
    expect(imageIconButton(tester).onPressed, isNotNull, reason: 'the button waits no more');
    // Told, not a button that seems to do nothing.
    expect(find.text(t.imageUpload.pickFailed), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on a desktop a page opened on top while the picker is open keeps the focus (the chooser of Linux)', (
    tester,
  ) async {
    registerForum(_Forum(_page()));
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    final editorFocus = tester.widget<RichEditor>(find.byType(RichEditor)).editorFocusNode!;
    picker
      ..paths = const []
      ..gate = Completer<void>();
    await tester.tap(imageButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.imageUpload.gallery).last, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.pump();
    expect(picker.opened, 1);

    // The app is usable while the chooser is open: another page opened over the thread, its field focused. A spinner
    // turns on the image button meanwhile: no pumpAndSettle.
    final field = FocusNode(debugLabel: 'a field of the page on top');
    addTearDown(field.dispose);
    unawaited(
      Navigator.of(tester.element(find.text('thread page'))).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(body: TextField(focusNode: field)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    field.requestFocus();
    await tester.pump();
    expect(field.hasPrimaryFocus, isTrue);

    // Left without a picture.
    picker.gate!.complete();
    await settle(tester);
    expect(field.hasPrimaryFocus, isTrue, reason: 'what is typed next goes into the page on top, not into the reply');
    expect(editorFocus.hasFocus, isFalse);
    expect(tester.takeException(), isNull);
  });

  group('on a desktop the chooser of Linux open while the member goes on on the same page', () {
    /// Open the gallery from the menu with a click, the editor focused before; the chooser stays open
    /// ([_Picker.gate]) with a picture to pick. The click on the menu took the focus out of the editor: the page holds
    /// it. A spinner turns on the image button meanwhile: no pumpAndSettle after.
    Future<FocusNode> openChooser(WidgetTester tester, {Widget? body}) async {
      registerForum(_Forum(_page()));
      final (controller, _, _) = body == null ? await pumpBar(tester) : await pumpBar(tester, body: body);
      await openEditor(tester, controller);
      final editorFocus = tester.widget<RichEditor>(find.byType(RichEditor)).editorFocusNode!..requestFocus();
      await tester.pump();
      inGallery('shot.png', _png());
      picker.gate = Completer<void>();
      await tester.tap(imageButton, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.imageUpload.gallery).last, kind: PointerDeviceKind.mouse);
      await tester.pump();
      await tester.pump();
      expect(picker.opened, 1);
      expect(editorFocus.hasFocus, isFalse, reason: 'the click on the menu took the focus out of the editor');
      return editorFocus;
    }

    Future<void> answer(WidgetTester tester) async {
      picker.gate!.complete();
      await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));
      await tester.pump();
      expect(editorText(tester), contains('[attachimg]1700[/attachimg]'), reason: 'the picture goes in all the same');
    }

    testWidgets('a click on the page (the floor list) keeps the focus out of the editor', (tester) async {
      final editorFocus = await openChooser(tester);
      // Above the bar: the list of floors.
      await tester.tapAt(const Offset(20, 20), kind: PointerDeviceKind.mouse);
      await tester.pump();
      final focus = FocusManager.instance.primaryFocus;

      await answer(tester);
      expect(editorFocus.hasFocus, isFalse, reason: 'what is typed next is not written into the reply');
      expect(FocusManager.instance.primaryFocus, same(focus), reason: 'the keys go where the click left them');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a click on a control of the page that takes the focus keeps it there', (tester) async {
      final field = FocusNode(debugLabel: 'a field of the thread page');
      addTearDown(field.dispose);
      final editorFocus = await openChooser(
        tester,
        // At the top of the page: the open editor takes the rest.
        body: Column(
          children: [
            SizedBox(
              width: 200,
              child: TextField(key: const ValueKey('page-field'), focusNode: field),
            ),
            const Text('thread page'),
          ],
        ),
      );
      await tester.tap(find.byKey(const ValueKey('page-field')), kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(field.hasPrimaryFocus, isTrue);

      await answer(tester);
      expect(field.hasPrimaryFocus, isTrue, reason: 'what is typed next goes into the field clicked');
      expect(editorFocus.hasFocus, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('left alone meanwhile, the editor has the focus again once the picture is picked', (tester) async {
      final editorFocus = await openChooser(tester);
      // A click on the bar itself (its editor) is the reply's: not a move elsewhere.
      await tester.tapAt(tester.getCenter(find.byType(RichEditor)), kind: PointerDeviceKind.mouse);
      await tester.pump();
      editorFocus.unfocus();
      await tester.pump();

      await answer(tester);
      expect(editorFocus.hasPrimaryFocus, isTrue, reason: 'writing goes on after the picture');
      expect(tester.takeException(), isNull);
    });

    for (final resumed in [false, true]) {
      testWidgets(
        'the focus parked on the root while the app was inactive goes to the editor '
        '(Windows, macOS)${resumed ? ', also with the app active again before' : ''}',
        (tester) async {
          final editorFocus = await openChooser(tester);
          // A dialog holding the window makes the app inactive: the focus manager parks the focus on its root.
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          await tester.pump();
          expect(FocusManager.instance.primaryFocus, same(FocusManager.instance.rootScope));
          if (resumed) {
            // Active again before the picker answered: the focus manager puts the focus back where it was.
            tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
            await tester.pump();
          }

          await answer(tester);
          expect(editorFocus.hasPrimaryFocus, isTrue, reason: 'writing goes on after the picture');
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await tester.pump();
          expect(editorFocus.hasPrimaryFocus, isTrue, reason: 'still once the app is active again');
          expect(tester.takeException(), isNull);
        },
        // Where the focus manager follows the state of the app: not on a phone, the platform of the tests.
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
      );
    }
  });

  testWidgets('on a desktop a picker answered under a page on top: no focus taken later, once the picture is in', (
    tester,
  ) async {
    registerForum(_Forum(_page())..uploadGate = Completer<void>());
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    final editorFocus = tester.widget<RichEditor>(find.byType(RichEditor)).editorFocusNode!;
    inGallery('shot.png', _png());
    picker.gate = Completer<void>();
    await tester.tap(imageButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.imageUpload.gallery).last, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.pump();

    // A page opened over the thread while the chooser is open; the picture is picked meanwhile and goes up.
    final navigator = Navigator.of(tester.element(find.text('thread page')));
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('page on top')))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    picker.gate!.complete();
    await until(tester, () => forum.uploads.isNotEmpty);

    // Back to the thread while it goes up, the keys moved elsewhere (the list beside the thread).
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    editorFocus.unfocus();
    await tester.pump();
    expect(editorFocus.hasFocus, isFalse);

    // The picker answered once already, under the page on top: the end of the upload does not hand the focus back.
    forum.uploadGate!.complete();
    await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));
    await tester.pump();
    expect(editorFocus.hasFocus, isFalse, reason: 'what is typed next goes where the focus went, not into the reply');
    expect(tester.takeException(), isNull);
  });

  group('a picture goes in without asking for the keyboard, which on a phone would take the focus back', () {
    /// What flutter_quill's editor does at each change of the document while the keyboard is down (a phone; in tests
    /// it takes the keyboard as up and asks for nothing): asks for the keyboard (counted), unless the change ignores
    /// the focus or a skip is armed, which that one request uses up. Listening before the edit, as the editor does.
    int Function() phoneEditor(BBCodeEditorController editor) {
      var requests = 0;
      editor.addListener(() {
        if (editor.ignoreFocusOnTextChange) {
          return;
        }
        if (editor.skipRequestKeyboard) {
          editor.skipRequestKeyboard = false;
          return;
        }
        requests++;
      });
      return () => requests;
    }

    test('what the phone would do without it: a request at a change of an insert', () {
      final editor = BBCodeEditorController.basic();
      addTearDown(editor.dispose);
      final requests = phoneEditor(editor);
      editor.insertTextAtCursor('[attachimg]1700[/attachimg]');
      expect(requests(), greaterThan(0));
    });

    test('none of the changes of the insert asks, also with a style toggled; the skip is not left set', () {
      final editor = BBCodeEditorController.basic();
      addTearDown(editor.dispose);
      final requests = phoneEditor(editor);
      insertUploadedImage(editor, 1700);
      expect(requests(), 0, reason: 'the cursor moved, the code put in, the cursor after it');
      expect(editor.skipRequestKeyboard, isFalse, reason: 'not left set for the next tap on the editor');

      editor.formatSelection(Attribute.bold);
      final before = requests();
      editor.editWithoutKeyboard(() => editor.insertTextAtCursor('x'));
      expect(requests(), before, reason: 'the toggled style put on what went in is a change too');
      expect(editor.toForumBBCode(), allOf(contains('[attachimg]1700[/attachimg]'), contains('[b]x[/b]')));
      expect(editor.skipRequestKeyboard, isFalse);
    });

    test('with the keyboard up no request is made: no skip left set; nor after an edit that failed', () {
      final editor = BBCodeEditorController.basic();
      addTearDown(editor.dispose);
      insertUploadedImage(editor, 1700);
      expect(editor.skipRequestKeyboard, isFalse);
      expect(() => editor.editWithoutKeyboard(() => throw StateError('edit')), throwsStateError);
      expect(editor.skipRequestKeyboard, isFalse);
      final requests = phoneEditor(editor);
      editor.insertTextAtCursor('x');
      expect(requests(), greaterThan(0), reason: 'the next edit asks again: no skip is armed after a change any more');
    });
  });

  testWidgets('the image menu works from the keyboard alone: it opens with the focus on its first source', (
    tester,
  ) async {
    registerForum(_Forum(_page()));
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    inGallery('shot.png', _png());
    final button = Focus.of(tester.element(find.byIcon(Icons.add_photo_alternate_outlined)));
    FocusNode itemOf(String label) => Focus.of(tester.element(find.text(label).last));

    // Reached from the keyboard: nothing is tapped.
    button.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(itemOf(t.imageUpload.gallery).hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(itemOf(t.imageUpload.clipboard).hasPrimaryFocus, isTrue, reason: 'the next source (no camera here)');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(t.imageUpload.gallery), findsNothing, reason: 'the menu closed');
    expect(button.hasPrimaryFocus, isTrue, reason: 'back on the button');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(itemOf(t.imageUpload.gallery).hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    expect(picker.opened, 1);
    await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));
    expect(forum.uploads, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap opens the image menu with the focus left in the editor: the keyboard of a phone stays up', (
    tester,
  ) async {
    registerForum(_Forum(_page()));
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    final editorFocus = tester.widget<RichEditor>(find.byType(RichEditor)).editorFocusNode!..requestFocus();
    await tester.pump();
    await tester.tap(imageButton);
    await tester.pumpAndSettle();
    expect(find.text(t.imageUpload.gallery), findsWidgets, reason: 'the menu opened');
    expect(editorFocus.hasPrimaryFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  group('the image menu on a phone with the on-screen keyboard', () {
    const keyboard = 300.0;
    const keyboardTop = 800 - keyboard;

    /// A page of 400 by 800 with a focused text field and the image button right under it. With [keyboardUp] the
    /// keyboard takes the bottom of the screen and the page makes room for it, taking the inset out of what its body
    /// reads (as the form post page does); else a space as tall stands in its place, the button at the same place.
    Future<FocusNode> pumpPhone(WidgetTester tester, {required bool keyboardUp}) async {
      tester.view
        ..physicalSize = const Size(400, 800)
        ..devicePixelRatio = 1
        ..viewInsets = FakeViewPadding(bottom: keyboardUp ? keyboard : 0);
      addTearDown(tester.view.reset);
      final field = FocusNode();
      addTearDown(field.dispose);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  Expanded(child: TextField(focusNode: field, expands: true, maxLines: null)),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ImageUploadButton(editsByDefault: false, onPicked: (_, {required edit}) {}),
                  ),
                  if (!keyboardUp) const SizedBox(height: keyboard),
                ],
              ),
            ),
          ),
        ),
      );
      field.requestFocus();
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(ImageUploadButton)).bottom, keyboardTop, reason: 'right above the keyboard');
      return field;
    }

    /// Where the entries of the open menu are: the sources and the image editor's checkbox.
    List<Rect> entries(WidgetTester tester) => [
      for (final label in [t.imageUpload.gallery, t.imageUpload.clipboard, t.imageUpload.editFirst])
        tester.getRect(
          find
              .ancestor(
                of: find.text(label),
                matching: find.byWidgetPredicate((w) => w is MenuItemButton || w is CheckboxMenuButton),
              )
              .first,
        ),
    ];

    testWidgets('a tap opens the menu above the keyboard: all of it is seen, the field keeps the focus', (
      tester,
    ) async {
      final field = await pumpPhone(tester, keyboardUp: true);
      await tester.tap(find.byType(ImageUploadButton));
      await tester.pumpAndSettle();
      for (final rect in entries(tester)) {
        expect(rect.bottom, lessThanOrEqualTo(keyboardTop), reason: 'not under the keyboard');
      }
      expect(field.hasPrimaryFocus, isTrue, reason: 'the keyboard stays up');
      expect(tester.takeException(), isNull);
    });

    testWidgets('without the keyboard the menu opens below the button, where the menu goes when there is room', (
      tester,
    ) async {
      await pumpPhone(tester, keyboardUp: false);
      final button = tester.getRect(find.byType(ImageUploadButton));
      await tester.tap(find.byType(ImageUploadButton));
      await tester.pumpAndSettle();
      final rects = entries(tester);
      expect(rects.first.top, greaterThanOrEqualTo(button.bottom));
      expect(rects.first.top - button.bottom, lessThan(16), reason: 'right below it');
      expect(rects.first.left, button.left, reason: 'from its start');
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('a picture going up is told: a progress bar named so at the top, and the send button says so', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    registerForum(_Forum(_page())..uploadGate = Completer<void>());
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    tester.widget<RichEditor>(find.byType(RichEditor)).controller.insertBBCode('這張是今天拍的照片');
    await tester.pumpAndSettle();
    final told = t.replyBar.uploadingPicture;
    final progress = find.byType(LinearProgressIndicator);
    String sendTip() => tester
        .widget<Tooltip>(
          find.ancestor(of: find.byKey(const ValueKey('reply-bar-send')), matching: find.byType(Tooltip)),
        )
        .message!;
    expect(progress, findsNothing);
    expect(sendTip(), t.threadPage.sendReply);

    inGallery('shot.png', _png());
    await pick(tester);
    await until(tester, () => forum.uploads.isNotEmpty);
    await tester.pump();
    expect(progress, findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(progress).semanticsLabel, told);
    expect(find.bySemanticsLabel(told), findsNWidgets(2), reason: 'the progress bar and the send button');
    expect(sendTip(), told);

    forum.uploadGate!.complete();
    await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));
    await tester.pump();
    expect(progress, findsNothing);
    expect(find.bySemanticsLabel(told), findsNothing);
    expect(sendTip(), t.threadPage.sendReply);
    semantics.dispose();
  });

  testWidgets('a picker answering after the editor closed puts nothing in and uploads nothing', (tester) async {
    registerForum(_Forum(_page()));
    final (controller, bloc, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    tester.widget<RichEditor>(find.byType(RichEditor)).controller.insertBBCode('先寫好的文字');
    await tester.pumpAndSettle();
    inGallery('shot.png', _png());
    picker.gate = Completer<void>();
    await pick(tester);

    controller.closeEditor();
    await settle(tester);
    picker.gate!.complete();
    await settle(tester);
    expect(forum.uploads, isEmpty);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isNot(contains('[attachimg]')));

    await openEditor(tester, controller);
    expect(editorText(tester), isNot(contains('[attachimg]')));
    await tester.tap(find.byKey(const ValueKey('reply-bar-send')));
    await settle(tester);
    expect(bloc.state.status, ReplyStatus.success);
    expect(forum.replies.single.keys.where((e) => e.startsWith('attachnew')), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the toolbar keeps its rows while the reply page is asked: the place of the button waits empty', (
    tester,
  ) async {
    registerForum(_Forum(_page())..pageGate = Completer<void>());
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    expect(forum.replyPages, hasLength(1));
    expect(imageButton, findsNothing, reason: 'no button doing nothing');
    expect(find.byKey(const ValueKey('reply-bar-image-pending')), findsOneWidget);
    final toolbar = find.byType(EditorToolbar);
    final before = tester.getRect(toolbar);

    forum.pageGate!.complete();
    await settle(tester);
    expect(imageButton, findsOneWidget);
    expect(find.byKey(const ValueKey('reply-bar-image-pending')), findsNothing);
    expect(tester.getRect(toolbar), before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a picture going up as the editor collapses still goes into the reply, bound when it is sent', (
    tester,
  ) async {
    registerForum(_Forum(_page())..uploadGate = Completer<void>());
    final (controller, bloc, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    tester.widget<RichEditor>(find.byType(RichEditor)).controller.insertBBCode('先寫好的文字');
    await tester.pumpAndSettle();
    inGallery('shot.png', _png());
    await pick(tester);
    await until(tester, () => forum.uploads.isNotEmpty);

    controller.closeEditor();
    await settle(tester);
    expect(find.byType(RichEditor), findsNothing);
    forum.uploadGate!.complete();
    await settle(tester);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, contains('[attachimg]1700[/attachimg]'));

    await openEditor(tester, controller);
    expect(editorText(tester), '先寫好的文字\n[attachimg]1700[/attachimg]\n', reason: 'at the end, on a line of its own');
    final pages = forum.replyPages.length;
    await tester.tap(find.byKey(const ValueKey('reply-bar-send')));
    await settle(tester);
    expect(bloc.state.status, ReplyStatus.success);
    final form = forum.replies.single;
    expect(form['message'], contains('[attachimg]1700[/attachimg]'));
    expect(form.keys.where((e) => e.startsWith('attachnew')), ['attachnew[1700][description]']);
    expect(forum.replyPages, hasLength(pages), reason: 'bound as the picture put in here, not looked up');
    expect(forum.uploads, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a word selected while the picture goes up stays: the code follows it on a line of its own', (
    tester,
  ) async {
    registerForum(_Forum(_page())..uploadGate = Completer<void>());
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    final editor = tester.widget<RichEditor>(find.byType(RichEditor)).controller..insertBBCode('今天拍的照片很好');
    await tester.pumpAndSettle();
    inGallery('shot.png', _png());
    await pick(tester);
    await until(tester, () => forum.uploads.isNotEmpty);

    // "照片" selected meanwhile.
    editor.updateSelection(const TextSelection(baseOffset: 4, extentOffset: 6), ChangeSource.local);
    await tester.pump();
    forum.uploadGate!.complete();
    await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));
    expect(editorText(tester), '今天拍的照片\n[attachimg]1700[/attachimg]\n很好');
    expect(tester.takeException(), isNull);
  });

  testWidgets('an editor opened while the picture still goes up waits for it, then has it', (tester) async {
    registerForum(_Forum(_page())..uploadGate = Completer<void>());
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    tester.widget<RichEditor>(find.byType(RichEditor)).controller.insertBBCode('先寫好的文字');
    await tester.pumpAndSettle();
    inGallery('shot.png', _png());
    await pick(tester);
    await until(tester, () => forum.uploads.isNotEmpty);
    controller.closeEditor();
    await settle(tester);

    await openEditor(tester, controller);
    expect(find.byKey(const ValueKey('reply-bar-image-uploading')), findsOneWidget);
    expect(sendButton(tester).onPressed, isNull, reason: 'the picture is going up');
    forum.uploadGate!.complete();
    await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));
    await tester.pump();
    expect(editorText(tester), contains('先寫好的文字'));
    expect(sendButton(tester).onPressed, isNotNull);
    expect(imageButton, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final change in ['account', 'thread']) {
    testWidgets('a picker answering after the $change changed puts nothing in and uploads nothing', (tester) async {
      registerForum(_Forum(_page()));
      final (controller, bloc, auth) = await pumpBar(tester);
      await openEditor(tester, controller);
      inGallery('shot.png', _png());
      picker.gate = Completer<void>();
      await pick(tester);

      if (change == 'account') {
        auth.uid = 1000;
      } else {
        bloc.add(ReplyParametersUpdated(_params.copyWith(tid: '9600002')));
      }
      await tester.pump();
      picker.gate!.complete();
      await settle(tester);
      expect(forum.uploads, isEmpty);
      expect(editorText(tester), isNot(contains('[attachimg]')));
      if (change == 'account') {
        expect(imageButton, findsNothing, reason: 'the upload the page offered Bob would go up as Bob');
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final remove in [true, false]) {
    testWidgets('a photo goes up ${remove ? 'without its position, told once' : 'as it is with the setting off'}', (
      tester,
    ) async {
      if (!remove) {
        await tester.runAsync(() => settings.setValue(SettingsKeys.removeImageLocation, false));
        for (var i = 0; i < 20 && settings.currentSettings.removeImageLocation; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        }
      }
      registerForum(_Forum(_page()));
      final (controller, _, _) = await pumpBar(tester);
      await openEditor(tester, controller);
      final photo = _photo();
      final path = inGallery('photo.jpg', photo);
      await pick(tester);
      await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));
      await tester.pump(const Duration(milliseconds: 500));

      final sent = forum.uploads.single;
      expect(_contains(sent, utf8.encode('12,34.946N')), !remove);
      expect(_contains(sent, utf8.encode('GPSLatitude')), !remove);
      expect(find.text(t.shareReceive.uploadLocationRemoved), remove ? findsOneWidget : findsNothing);
      expect(File(path).readAsBytesSync(), photo, reason: "the member's own file is never changed");
      final written = Directory('${tmp.path}/tmp/image_upload');
      expect(written.existsSync() ? written.listSync() : const <FileSystemEntity>[], isEmpty, reason: 'copies deleted');
    });
  }

  testWidgets('with the image editor set, a picture opens it first; left without uploading, nothing goes up', (
    tester,
  ) async {
    await tester.runAsync(() => settings.setValue(SettingsKeys.editImageBeforeUpload, true));
    for (var i = 0; i < 20 && !settings.currentSettings.editImageBeforeUpload; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    registerForum(_Forum(_page()));
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    inGallery('shot.png', _png());
    await pick(tester);
    await until(tester, () => find.byType(ImageUploadEditPage).evaluate().isNotEmpty);
    expect(find.byType(ImageUploadEditPage), findsOneWidget);

    await tester.pageBack();
    await settle(tester);
    expect(find.byType(ImageUploadEditPage), findsNothing);
    expect(forum.uploads, isEmpty);
    expect(editorText(tester), isNot(contains('[attachimg]')));
    expect(imageButton, findsOneWidget, reason: 'nothing goes up any more');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long press on the image button opens the menu with the image editor chosen', (tester) async {
    expect(settings.currentSettings.editImageBeforeUpload, isFalse);
    registerForum(_Forum(_page()));
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    inGallery('shot.png', _png());

    await tester.longPress(imageButton);
    await tester.pumpAndSettle();
    final editFirst = find.widgetWithText(CheckboxMenuButton, t.imageUpload.editFirst);
    expect(tester.widget<CheckboxMenuButton>(editFirst).value, isTrue, reason: 'a tap opens it as the setting says');
    await tester.tap(find.text(t.imageUpload.gallery).last);
    await tester.pump();
    await until(tester, () => find.byType(ImageUploadEditPage).evaluate().isNotEmpty);
    expect(find.byType(ImageUploadEditPage), findsOneWidget);

    await tester.pageBack();
    await settle(tester);
    expect(forum.uploads, isEmpty);
    expect(editorText(tester), isNot(contains('[attachimg]')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a picture the forum refuses: told why, the text left alone', (tester) async {
    registerForum(_Forum(_page())..refuse = 9);
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    tester.widget<RichEditor>(find.byType(RichEditor)).controller.insertBBCode('文字留著');
    await tester.pumpAndSettle();
    inGallery('shot.png', _png());
    await pick(tester);
    await until(tester, () => find.text(t.shareReceive.uploadFailed(code: '9')).evaluate().isNotEmpty);
    expect(forum.uploads, hasLength(1));
    expect(find.text(t.shareReceive.uploadFailed(code: '9')), findsOneWidget);
    expect(editorText(tester), contains('文字留著'));
    expect(editorText(tester), isNot(contains('[attachimg]')));
    expect(sendButton(tester).onPressed, isNotNull);
  });

  testWidgets('what went wrong is told above the keyboard: the page does not resize for it', (tester) async {
    tester.view.viewInsets = FakeViewPadding(bottom: 280 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    registerForum(_Forum(_page())..refuse = 9);
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    inGallery('shot.png', _png());
    await pick(tester);
    final told = find.text(t.shareReceive.uploadFailed(code: '9'));
    await until(tester, () => told.evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    expect(told, findsOneWidget);
    // The bar as it shows (its margin is part of the snack bar's box).
    final bar = tester.getRect(
      find
          .descendant(
            of: find.byType(SnackBar),
            matching: find.ancestor(of: told, matching: find.byType(Material)),
          )
          .first,
    );
    expect(bar.bottom, lessThanOrEqualTo(tester.view.physicalSize.height / tester.view.devicePixelRatio - 280));
  });

  testWidgets('another account logged in after a logout asks the reply page again and gets its own upload', (
    tester,
  ) async {
    registerForum(_Forum(_page()));
    final (controller, _, auth) = await pumpBar(tester);
    await openEditor(tester, controller);
    expect(imageButton, findsOneWidget);
    expect(forum.replyPages, hasLength(1));
    controller.closeEditor();
    await settle(tester);

    // The page stays while Bob logs out and Alice logs in: the bar looks at its account again as it builds.
    auth
      ..user = null
      ..uid = null;
    tester.element(find.byType(ReplyBar)).markNeedsBuild();
    await settle(tester);
    expect(controller.draftKey, isNull, reason: 'logged out: nothing to write for');
    forum.page
      ..clear()
      ..addAll(_page(uid: 1000));
    auth
      ..user = const UserLoginInfo(username: 'Alice', uid: 1000)
      ..uid = 1000;
    tester.element(find.byType(ReplyBar)).markNeedsBuild();
    await settle(tester);
    expect(controller.draftKey, isNotNull);

    await openEditor(tester, controller);
    expect(forum.replyPages, hasLength(2), reason: "what the page told Bob is not Alice's");
    expect(imageButton, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("no image button without the form of the forum's app API (the forum's own window)", (tester) async {
    TsdmAppApi.reset();
    registerForum(_Forum(_page()));
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    expect(find.byKey(const ValueKey('reply-bar-emoji')), findsOneWidget);
    expect(imageButton, findsNothing);
    expect(forum.replyPages, isEmpty, reason: 'the reply page is not asked for it');
  });

  for (final (name, page) in <(String, Map<String, dynamic> Function())>[
    ('an older plugin whose form tells no upload', () => _page()..remove('attach')),
    (
      'a forum taking no images here',
      () {
        final page = _page();
        ((page['attach'] as Map<String, dynamic>)['upload'] as Map<String, dynamic>)['image'] = 0;
        return page;
      },
    ),
    ('a page served to another account', () => _page(uid: 1000)),
  ]) {
    testWidgets('no image button for $name', (tester) async {
      registerForum(_Forum(page()));
      final (controller, _, _) = await pumpBar(tester);
      await openEditor(tester, controller);
      expect(forum.replyPages, hasLength(1));
      expect(find.byKey(const ValueKey('reply-bar-emoji')), findsOneWidget);
      expect(imageButton, findsNothing);
      expect(find.byKey(const ValueKey('reply-bar-image-pending')), findsNothing, reason: 'no place kept for it');
    });
  }

  testWidgets('the image button goes when the thread turns out closed while the editor is open', (tester) async {
    registerForum(_Forum(_page()));
    final (controller, bloc, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    expect(imageButton, findsOneWidget);

    bloc.add(const ReplyThreadClosed(closed: true));
    await settle(tester);
    expect(imageButton, findsNothing);
    expect(find.byKey(const ValueKey('reply-bar-image-pending')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the reply page read for the custom emojis offers the upload when the reply window could not be read', (
    tester,
  ) async {
    await tester.runAsync(registerEmojis);
    registerForum(_Forum(_page())..offlinePages = 1);
    final (controller, _, _) = await pumpBar(tester);
    await openEditor(tester, controller);
    expect(forum.replyPages, hasLength(2), reason: 'the window for the limits (offline), the page for the emojis');
    expect(imageButton, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no image button in a private message', (tester) async {
    registerForum(_Forum(_page()));
    await pumpBar(tester, type: ReplyTypes.chat);
    await tester.tap(find.byType(TextField));
    await settle(tester);
    expect(find.byKey(const ValueKey('reply-bar-emoji')), findsOneWidget);
    expect(imageButton, findsNothing);
    expect(forum.requests, isEmpty);
  });

  for (final keptUnused in [true, false]) {
    testWidgets('the code of an own upload in a restored draft is bound only while the forum keeps it unused: '
        '$keptUnused', (tester) async {
      registerForum(_Forum(_page(unused: [if (keptUnused) 1603])));
      final (controller, bloc, _) = await pumpBar(tester);
      await openEditor(tester, controller);
      controller.insertBBCode('草稿 [attachimg]1603[/attachimg] [attachimg]99[/attachimg]');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reply-bar-send')));
      await settle(tester);
      expect(bloc.state.status, ReplyStatus.success);
      final form = forum.replies.single;
      expect(form['message'], contains('[attachimg]1603[/attachimg]'));
      expect(
        form.keys.where((e) => e.startsWith('attachnew')),
        keptUnused ? ['attachnew[1603][description]'] : isEmpty,
        reason: 'one not of this account (99) never, one bound elsewhere never',
      );
    });
  }

  for (final boundElsewhere in [false, true]) {
    testWidgets('a picture put in by an earlier editor is checked again when the editor opens: bound elsewhere '
        '$boundElsewhere', (tester) async {
      final page = _page();
      registerForum(_Forum(page));
      final (controller, bloc, _) = await pumpBar(tester);
      await openEditor(tester, controller);
      inGallery('shot.png', _png());
      await pick(tester);
      await until(tester, () => editorText(tester).contains('[attachimg]1700[/attachimg]'));
      controller.closeEditor();
      await settle(tester);
      if (boundElsewhere) {
        // Shown in a post edited meanwhile, which bound it: no longer an unused upload of the account.
        (page['attach'] as Map<String, dynamic>)['unused'] = <Object>[];
      }

      final asked = forum.replyPages.length;
      await openEditor(tester, controller);
      expect(forum.replyPages, hasLength(asked + 1), reason: 'the reply page is read again for the picture held');
      await tester.tap(find.byKey(const ValueKey('reply-bar-send')));
      await settle(tester);
      expect(bloc.state.status, ReplyStatus.success);
      final form = forum.replies.single;
      expect(form['message'], contains('[attachimg]1700[/attachimg]'));
      expect(
        form.keys.where((e) => e.startsWith('attachnew')),
        boundElsewhere ? isEmpty : ['attachnew[1700][description]'],
        reason: 'an attachment bound to another post never moves to the reply',
      );
    });
  }
}
