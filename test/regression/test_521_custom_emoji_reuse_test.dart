/// A custom emoji goes into a post as an attachment: uploaded once per account while the forum keeps that upload free
/// to use, never an attachment of another post.
///
/// Measured on the test forum (Discuz X5): the forum shows an attachment only in the post it is bound to (another
/// post's `[attachimg]aid[/attachimg]` prints nothing), and posting `attachnew[aid]` for an attachment bound to another
/// post of the same attachment table moves it out of that post. An upload stays unused (`attach.unused` of the form)
/// until a post is published with it; the forum deletes unused ones a day after the upload.
///
/// An edit saved binds the unused images of the account its post shows (an upload of an earlier session, a draft
/// restored), as a new thread does (test_1444).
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
import 'package:image/image.dart' as img;
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/custom_emoji/models/custom_emoji.dart';
import 'package:tsdm_client/features/custom_emoji/repository/custom_emoji_store.dart';
import 'package:tsdm_client/features/custom_emoji/utils/custom_emoji_reuse.dart';
import 'package:tsdm_client/features/custom_emoji/widgets/custom_emoji_grid.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/models/post_form.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/post/view/post_edit_page.dart';
import 'package:tsdm_client/features/post/widgets/image_drop_area.dart';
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

Map<String, dynamic> _json(String path) =>
    jsonDecode(File('test/data/$path').readAsStringSync()) as Map<String, dynamic>;

final String _sha = 'a' * 64;

/// The forum of an edit of post 9700005: its form ([form], the account's unused images in it), an image uploaded
/// (attachment 2001), the edit saved.
final class _EditForum implements HttpClientAdapter {
  _EditForum(this.form);

  final Map<String, dynamic> form;

  final posts = <Map<String, String>>[];

  /// The images uploaded (`mod=swfupload`).
  int uploads = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final query = options.uri.queryParameters;
    Object? answer;
    if (options.method != 'GET' && query['mod'] == 'swfupload') {
      // The forum's upload script answers the bare aid; the file sent is not read.
      uploads++;
      return ResponseBody.fromString('2001', 200);
    }
    if (options.method == 'GET' && query['mod'] == 'post' && query['action'] == 'edit') {
      answer = form;
    } else if (options.method == 'POST' && query['editsubmit'] == 'yes') {
      final data = options.data;
      final raw = requestStream == null
          ? ''
          : utf8.decode(await requestStream.fold<List<int>>(<int>[], (a, b) => a..addAll(b)));
      posts.add(
        data is Map
            ? {for (final e in data.entries) '${e.key}': '${e.value}'}
            : Uri.splitQueryString(data is String ? data : raw),
      );
      answer = {
        'ok': 1,
        'api': 1,
        'uid': 1001,
        'formhash': 'XXXXXXXX',
        'type': 'result',
        'schema': 13,
        'kind': 'redirect',
        'message': '',
        'message_key': 'post_edit_succeed',
        'url': 'forum.php?mod=viewthread&tid=9600003&page=1#pid9700005',
        'handlekey': '',
        'values': <String, Object>{},
        'login': 0,
        'alert': '',
      };
    }
    if (answer == null) return ResponseBody.fromString('<html>not found</html>', 404);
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

CustomEmojiAttachment _decide({
  Map<String, int> inPost = const {},
  int? remembered,
  Set<int> unused = const {},
  Set<int> used = const {},
}) => decideCustomEmojiAttachment(sha256: _sha, inPost: inPost, remembered: remembered, unused: unused, used: used);

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });
  group('A. reuse or upload', () {
    test('never uploaded by the account: upload', () {
      expect(_decide(), isA<CustomEmojiUpload>().having((e) => e.forget, 'forget', isFalse));
    });

    test('already in this post: its code again, nothing bound twice', () {
      expect(_decide(inPost: {_sha: 7}, remembered: 9), isA<CustomEmojiInPost>().having((e) => e.aid, 'aid', 7));
    });

    test('an unused upload of the account the form lists: reused and bound to this post', () {
      expect(_decide(remembered: 9, unused: {3, 9}), isA<CustomEmojiUnused>().having((e) => e.aid, 'aid', 9));
    });

    test('an attachment of the edited post: its code, no new binding', () {
      expect(_decide(remembered: 9, used: {9}), isA<CustomEmojiInPost>().having((e) => e.aid, 'aid', 9));
    });

    test('bound to another post, or deleted by the forum: uploaded again, the old one forgotten', () {
      expect(_decide(remembered: 9, unused: {3}), isA<CustomEmojiUpload>().having((e) => e.forget, 'forget', isTrue));
    });
  });

  group('B. what the form tells', () {
    test('the unused images and the attachments of the edited post', () {
      final json = _json('tsdmapp/post_v16_reply.json');
      (json['attach'] as Map<String, dynamic>)
        ..['unused'] = [
          {'aid': 1603, 'isimage': 1, 'filename': 'a.png'},
          {'aid': 1604, 'isimage': 0, 'filename': 'a.zip'},
          {'aid': 0, 'isimage': 1, 'filename': 'x.png'},
          'junk',
        ]
        ..['used'] = [
          {'aid': 88, 'isimage': 1, 'filename': 'b.png'},
          {'aid': 89, 'isimage': 0, 'filename': 'c.rar'},
        ];
      final form = PostForm.fromJson(json)!;
      expect(form.unusedAttachmentImages, {1603});
      expect(form.usedAttachments, {88, 89});
    });

    test('none without them', () {
      final json = _json('tsdmapp/post_v16_reply.json');
      (json['attach'] as Map<String, dynamic>).remove('unused');
      final form = PostForm.fromJson(json)!;
      expect(form.unusedAttachmentImages, isEmpty);
      expect(form.usedAttachments, isEmpty);
      expect(PostForm.fromJson(_json('tsdmapp/post_v16_reply.json'))!.unusedAttachmentImages, isEmpty);
    });

    test('the image upload asks for the DISCUZUPLOAD answer (simple=2)', () {
      final upload = PostForm.fromJson(_json('tsdmapp/post_v16_reply.json'))!.attachmentUpload!;
      expect(upload.imageUrl.queryParameters['simple'], '2');
      expect(upload.imageUrl.queryParameters['type'], 'image');
    });
  });

  group('C. the uploads remembered', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('custom_emoji_uploads_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('by account, kept on the device, forgotten when stale', () async {
      final store = CustomEmojiStore(directory: () async => dir);
      await store.load();
      store
        ..rememberUpload(35, _sha, 1607)
        ..rememberUpload(31, _sha, 500);
      expect(store.uploadedAid(35, _sha), 1607);
      expect(store.uploadedAid(31, _sha), 500);
      expect(store.uploadedAid(36, _sha), isNull, reason: 'another account never shares an upload');
      store.forgetUpload(31, _sha);
      await store.pendingWrites;

      final again = CustomEmojiStore(directory: () async => dir);
      await again.load();
      expect(again.uploadedAid(35, _sha), 1607);
      expect(again.uploadedAid(31, _sha), isNull);
    });
  });

  test('D. the code a sender gives', () {
    expect(isCustomEmojiBBCode('[attachimg]1607[/attachimg]'), isTrue);
    expect(isCustomEmojiBBCode('[attachimg]x[/attachimg]'), isFalse);
    expect(isCustomEmojiBBCode('[img]https://forum.test/a.png[/img]'), isFalse);
    expect(isCustomEmojiBBCode(null), isFalse);
  });

  testWidgets('E. a tap sends the image once, its tile showing the progress', (tester) async {
    final pack = CustomEmojiPack(
      id: 'p',
      name: 'p',
      emojis: [
        CustomEmoji(sha256: _sha, ext: 'png'),
        CustomEmoji(sha256: 'b' * 64, ext: 'png'),
      ],
    );
    final sent = <String>[];
    final results = <String?>[];
    var answer = Completer<String?>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomEmojiGrid(
            pack: pack,
            send: (emoji) {
              sent.add(emoji.sha256);
              return answer.future;
            },
            onSent: results.add,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(ValueKey('custom-emoji-pick-$_sha')));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    // Another tap while one goes up: nothing.
    await tester.tap(find.byKey(ValueKey('custom-emoji-pick-${'b' * 64}')));
    await tester.pump();
    expect(sent, [_sha]);
    answer.complete('[attachimg]1607[/attachimg]');
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(results, ['[attachimg]1607[/attachimg]']);

    answer = Completer<String?>();
    await tester.tap(find.byKey(ValueKey('custom-emoji-pick-${'b' * 64}')));
    await tester.pump();
    answer.complete(null);
    await tester.pump();
    expect(results, ['[attachimg]1607[/attachimg]', null], reason: 'failed: told with nothing');
  });

  group('F. an edit saved', () {
    late AppDatabase db;
    late SettingsRepository settings;
    late SettingsBloc settingsBloc;
    late _EditForum forum;

    setUp(() async {
      TsdmAppApi.reset();
      FloodControl.reset();
      FormPostRepository.resetAbsence();
      db = AppDatabase(NativeDatabase.memory());
      final storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      final json = _json('tsdmapp/post_v16_edit_attach.json');
      forum = _EditForum({
        ...json,
        'uid': 1001,
        'message': {
          ...json['message'] as Map<String, dynamic>,
          'value': '前文\n[attachimg]1000[/attachimg]\n[attachimg]1004[/attachimg]\n後文',
        },
        'attach': {
          ...json['attach'] as Map<String, dynamic>,
          'unused': [
            {'aid': 1000, 'isimage': 1, 'filename': 'a.png'},
          ],
        },
      });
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

    testWidgets('an unused image of the account the post shows is bound to it with an image uploaded now, an '
        'attachment not unused is not', (tester) async {
      tester.view
        ..physicalSize = const Size(1000, 2000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // An image to upload, the files written for the upload in a directory of the test.
      final tmp = Directory.systemTemp.createTempSync('tsdm_edit_upload_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(channel, (call) async => '${tmp.path}/tmp');
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final image = File('${tmp.path}/shot.png')..writeAsBytesSync(img.encodePng(img.Image(width: 2, height: 2)));
      final auth = AuthenticationRepository(user: const UserLoginInfo(username: 'Bob', uid: 1001));
      addTearDown(auth.dispose);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('the thread before')),
          ),
          GoRoute(
            path: ScreenPaths.editPost,
            name: ScreenPaths.editPost,
            builder: (_, _) =>
                const PostEditPage(editType: PostEditType.editPost, fid: '7', tid: '9600003', pid: '9700005'),
          ),
          GoRoute(
            path: ScreenPaths.threadV1,
            name: ScreenPaths.threadV1,
            builder: (_, _) => const Scaffold(body: Text('the thread')),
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
          pathParameters: {'editType': '${PostEditType.editPost.index}', 'fid': '7'},
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pumpAndSettle();
      }

      await settle();
      // An image dropped on the editor (on a desktop), uploaded through the form's upload.
      tester.widget<ImageDropArea>(find.byType(ImageDropArea)).onImages!([image.path]);
      for (
        var i = 0;
        i < 50 && (forum.uploads == 0 || find.byType(LinearProgressIndicator).evaluate().isNotEmpty);
        i++
      ) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(forum.uploads, 1);
      await settle();
      await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
      await settle();
      final body = forum.posts.single;
      // The upload at the cursor, the end of the post, on a line of its own.
      expect(
        body['message'],
        '前文\n[attachimg]1000[/attachimg]\n[attachimg]1004[/attachimg]\n後文\n[attachimg]2001[/attachimg]\n',
      );
      // The post's own attachments as its form gives them (their descriptions), the unused image it shows and the
      // upload; not 1004.
      expect(body.keys.where((k) => k.startsWith('attachnew')).toSet(), {
        'attachnew[9800001][description]',
        'attachnew[9800002][description]',
        'attachnew[1000][description]',
        'attachnew[2001][description]',
      });
      expect((body['attachnew[1000][description]'], body['attachnew[2001][description]']), ('', ''));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
