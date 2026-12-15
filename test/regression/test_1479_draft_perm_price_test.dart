/// The read permission and the price set in the thread editor go with its local draft and come back when it is
/// restored; an attachment of the edited post deleted no longer puts the form's values back.
///
/// * The local draft keeps both ([LocalDraft.perm], [LocalDraft.price]) as optional fields of its file and of the
///   cross-device sync, when the member changed them from what the form served: they only add two fields to what an
///   older version reads, which carries them along, and a draft without them (left as served, or written by an older
///   version) is restored as before, the form's values staying (those of an edited thread may have changed since).
/// * A draft restored puts back a permission the form still offers and a price it still allows (not above its
///   highest); a value dropped leaves the form's, and the member is told.
/// * The bloc emits the editing state again with the same form when an attachment of the edited post is deleted: the
///   permission and the price the member set stay, and are sent.
///
/// The plugin's post forms of test/data/tsdmapp, given a read permission and a price, behind a fake forum.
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
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/local_draft/utils/draft_autosaver.dart';
import 'package:tsdm_client/features/post/bloc/post_edit_bloc.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/post/view/post_edit_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/sync/repository/sync_api.dart';
import 'package:tsdm_client/features/sync/repository/sync_local_store.dart';
import 'package:tsdm_client/features/sync/repository/sync_repository.dart';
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

const _bob = UserLoginInfo(username: 'Bob', uid: 1001);

/// The read permission selector of the forms below: `10` chosen.
const Map<String, Object> _readPerm = {
  'name': 'readperm',
  'type': 'select',
  'value': '10',
  'choices': [
    {'value': '', 'label': '不限'},
    {'value': '10', 'label': '新手上路'},
    {'value': '50', 'label': '高级会员'},
    {'value': '255', 'label': '最高权限'},
  ],
};

/// The price of the forms below: 5 asked now, 30 at most.
const Map<String, Object> _priceBlock = {
  'max': 30,
  'credit': {'id': 2, 'title': '金幣', 'unit': ''},
  'maxincperthread': 0,
  'maxchargespan': 0,
  'free_hours': 0,
  'input': {'name': 'price', 'type': 'text', 'value': '5'},
};

/// The fixture `post_v16_[name].json` served to Bob, with the read permission and the price ([served], those of
/// [_readPerm] and [_priceBlock] by default).
Map<String, dynamic> _form(String name, {({String perm, int price})? served}) => {
  ...jsonDecode(File('test/data/tsdmapp/post_v16_$name.json').readAsStringSync()) as Map<String, dynamic>,
  'uid': 1001,
  'readperm': served == null ? _readPerm : {..._readPerm, 'value': served.perm},
  'price': served == null
      ? _priceBlock
      : {
          ..._priceBlock,
          'input': {'name': 'price', 'type': 'text', 'value': '${served.price}'},
        },
};

ResponseBody _jsonBody(Object? data) => ResponseBody.fromString(
  jsonEncode(data),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json; charset=utf-8'],
  },
);

/// The fake forum: the post forms of [_form] (the form of a new thread in forum 7, of the edit of Bob's first post
/// 9700005 with its attachments 9800001 and 9800002), no forms plugin, and the posts sent ([posts]).
final class _Forum implements HttpClientAdapter {
  final posts = <Map<String, String>>[];

  /// The read permission and the price the forms serve now, those of [_form] when null.
  ({String perm, int price})? served;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final query = options.uri.queryParameters;
    final edit = query['action'] == 'edit';
    if (options.method == 'GET' && query['mod'] == 'post') {
      return _jsonBody(_form(edit ? 'edit_attach' : 'newthread', served: served));
    }
    if (options.method == 'POST' && query['mod'] == 'post') {
      final data = options.data;
      final raw = requestStream == null
          ? ''
          : utf8.decode(await requestStream.fold<List<int>>(<int>[], (a, b) => a..addAll(b)));
      posts.add(
        data is Map
            ? {for (final MapEntry(:key, :value) in data.entries) '$key': '$value'}
            : Uri.splitQueryString(data is String ? data : raw),
      );
      return _jsonBody({
        'ok': 1,
        'api': 1,
        'uid': 1001,
        'formhash': 'XXXXXXXX',
        'type': 'result',
        'schema': 13,
        'kind': 'redirect',
        'message': '',
        'message_key': edit ? 'post_edit_succeed' : 'post_newthread_succeed',
        'url': edit ? 'forum.php?mod=viewthread&tid=9600003&page=1#pid9700005' : 'forum.php?mod=viewthread&tid=9600009',
        'handlekey': '',
        'values': <String, Object>{},
        'login': 0,
        'alert': '',
      });
    }
    // The forms plugin is not there.
    return ResponseBody.fromString('<html><body>404 Not Found</body></html>', 404);
  }

  @override
  void close({bool force = false}) {}
}

/// A forum keeping the cross-device document of Bob: written by another device ([remote]), by this one ([pushed]).
final class _SyncApi implements SyncApi {
  SyncPullAnswer answer = const SyncPulled(updated: 0, data: null, formhash: 'XXXXXXXX', uid: 1001);
  Map<String, dynamic>? pushed;

  void remote(Map<String, dynamic> doc) =>
      answer = SyncPulled(updated: 5, data: jsonEncode(doc), formhash: 'XXXXXXXX', uid: 1001);

  @override
  Future<SyncPullAnswer> pull(int uid) async => answer;

  @override
  Future<SyncPushAnswer> push(
    int uid, {
    required String data,
    required int baseUpdated,
    required String formhash,
  }) async {
    pushed = jsonDecode(data) as Map<String, dynamic>;
    answer = SyncPulled(updated: baseUpdated + 1, data: data, formhash: 'XXXXXXXX', uid: 1001);
    return SyncPushed(baseUpdated + 1);
  }
}

/// A title and a post the forum takes (its post form asks for 10 bytes at least).
const _title = '設了權限的標題';
const _body = '設了權限與售價的內文，夠長了';

final _key = LocalDraftKey.newThread('7');

/// The draft of a new thread in forum 7 holding [perm] and [price] (none written when null), as its file has it.
Map<String, dynamic> _stored({String? perm, int? price}) => {
  'body': _body,
  'updatedAt': DateTime(2026, 12).millisecondsSinceEpoch,
  'subject': _title,
  'threadKind': 'normal',
  'perm': ?perm,
  'price': ?price,
};

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  group('the draft file', () {
    final kept = _stored(perm: '50', price: 20);

    test('kept with the draft and read back, also moved aside and marked as maybe sent', () {
      final read = LocalDraft.fromJson(_key, jsonDecode(jsonEncode(kept)))!;
      expect(read.toJson(), kept);
      expect(read.copyWith(maybeSent: true).toJson(), {...kept, 'maybeSent': true});
      expect(read.withKey(_key.backupAt(1)).toJson(), kept);
      // No permission and no price are choices too.
      final none = _stored(perm: '', price: 0);
      expect(LocalDraft.fromJson(_key, none)!.toJson(), none);
    });

    test('a draft written before them reads as before; with them, an older version reads the same draft', () {
      final old = _stored();
      expect(LocalDraft.fromJson(_key, old)!.toJson(), old);
      // Values of another type are not read.
      expect(LocalDraft.fromJson(_key, {...old, 'perm': 50, 'price': '20'})!.toJson(), old);
      // An older version reads each field by its name: the two are all that is added.
      expect(LocalDraft.fromJson(_key, kept)!.toJson()..removeWhere((k, _) => k == 'perm' || k == 'price'), old);
    });

    test('a change of the permission or of the price alone is written; sent, it is not written again', () async {
      final drafts = LocalDraftStore.memory();
      var json = kept;
      final saver = DraftAutosaver(
        store: drafts,
        read: () => (uid: 1001, key: _key, draft: LocalDraft.fromJson(_key, json)),
      )..attach();
      addTearDown(saver.dispose);
      Future<Map<String, Object?>?> written() async {
        saver.flush();
        await drafts.pendingWrites;
        return (await drafts.load(1001, _key))?.toJson();
      }

      expect((await written())?['perm'], '50');
      json = {...kept, 'perm': '255'};
      expect((await written())?['perm'], '255');
      json = {...kept, 'price': 30};
      expect((await written())?['price'], 30);
      saver.sent(1001, _key);
      expect(await written(), isNull, reason: 'the editor still holds what was sent');
    });

    test('what the editor held, moved aside when another draft is restored, keeps them', () async {
      final drafts = LocalDraftStore.memory()..save(1001, LocalDraft.fromJson(_key, {'body': '另一份', 'updatedAt': 1})!);
      await drafts.pendingWrites;
      final saver = DraftAutosaver(
        store: drafts,
        read: () => (uid: 1001, key: _key, draft: LocalDraft.fromJson(_key, kept)),
      )..attach();
      addTearDown(saver.dispose);
      await saver.offerStored(1001, (k) => k == _key);
      expect(saver.takeOffer()?.body, '另一份');
      await drafts.pendingWrites;
      final aside = (await drafts.list(1001)).where((d) => d.key.isBackup).single.toJson();
      expect((aside['subject'], aside['perm'], aside['price']), (_title, '50', 20));
    });
  });

  group('the cross-device sync', () {
    test('carried in the document item and read back; an item without them reads as before', () {
      final draft = LocalDraft.fromJson(_key, _stored(perm: '50', price: 20))!;
      final item = draftToItem(draft);
      expect((item['perm'], item['price']), ('50', 20));
      expect(draftFromItem(_key.value, item)!.toJson(), draft.toJson());
      final older = {'updated': 100, 'body': _body, 'future': 1};
      expect(draftFromItem(_key.value, older)!.toJson(), {'body': _body, 'updatedAt': 100});
    });

    test("taken from the forum with them; written on here without them, the forum's do not come back", () async {
      final api = _SyncApi()
        ..remote({
          'drafts': {
            'thread:7': {'updated': 100, 'body': '那邊寫的', 'perm': '50', 'price': 20, 'future': 1},
          },
        });
      final store = MemorySyncLocalStore();
      final repo = SyncRepository(
        api: api,
        store: store,
        enabled: () => true,
        now: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      await repo.pull(1001);
      expect(store.draftsByUid[1001]!['thread:7']!.toJson(), {
        'body': '那邊寫的',
        'updatedAt': 100,
        'perm': '50',
        'price': 20,
      });
      // Written on here in an editor whose form offers neither (the member's group changed): none kept.
      store.draftsByUid[1001]!['thread:7'] = LocalDraft(
        key: _key,
        body: '這邊寫的',
        updatedAt: DateTime.fromMillisecondsSinceEpoch(200),
      );
      await repo.pull(1001);
      expect((api.pushed!['drafts'] as Map)['thread:7'], {'updated': 200, 'body': '這邊寫的', 'future': 1});
    });
  });

  group('the editor', () {
    late AppDatabase db;
    late SettingsRepository settings;
    late SettingsBloc settingsBloc;
    late LocalDraftStore drafts;
    late _Forum forum;

    setUp(() async {
      TsdmAppApi.reset();
      FloodControl.reset();
      FormPostRepository.resetAbsence();
      db = AppDatabase(NativeDatabase.memory());
      final storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      drafts = LocalDraftStore.memory();
      forum = _Forum();
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerSingleton<LocalDraftStore>(drafts)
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

    /// Open the editor of a new thread in forum 7, or with [edit] the edit of Bob's first post 9700005.
    Future<void> pump(WidgetTester tester, {bool edit = false}) async {
      tester.view
        ..physicalSize = const Size(1000, 2000)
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
            builder: (_, _) => edit
                ? const PostEditPage(editType: PostEditType.editPost, fid: '7', tid: '9600003', pid: '9700005')
                : const PostEditPage(editType: PostEditType.newThread, fid: '7', tid: null, pid: null),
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
          pathParameters: {'editType': '${(edit ? PostEditType.editPost : PostEditType.newThread).index}', 'fid': '7'},
        ),
      );
      await _settle(tester);
    }

    /// The label shown on the button of [tooltip], null when none is.
    String? badge(WidgetTester tester, String tooltip) {
      final badge = tester.widget<Badge>(
        find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(Badge)).first,
      );
      return badge.isLabelVisible ? (badge.label! as Text).data : null;
    }

    /// The read permission and the price the editor shows.
    (String?, String?) shown(WidgetTester tester) =>
        (badge(tester, t.bbcodeEditor.readPerm), badge(tester, t.postEditPage.priceDialog.entryTooltip));

    /// Choose the read permission [value] in its dialog.
    Future<void> choosePerm(WidgetTester tester, String value) async {
      await tester.tap(find.byTooltip(t.bbcodeEditor.readPerm));
      await tester.pumpAndSettle();
      await tester.tap(find.text(value).last);
      await tester.pumpAndSettle();
    }

    /// Set the price [value] in its dialog.
    Future<void> setPrice(WidgetTester tester, int value) async {
      await tester.tap(find.byTooltip(t.postEditPage.priceDialog.entryTooltip));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, '$value');
      await tester.tap(find.text(t.general.ok).last);
      await tester.pumpAndSettle();
    }

    /// Send the new thread: the button, then the confirmation.
    Future<void> send(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
      await _settle(tester);
      await tester.tap(find.text(t.general.ok).last);
      await _settle(tester);
    }

    /// The draft of the new thread, as its file has it.
    Future<Map<String, Object?>?> stored(WidgetTester tester) async =>
        (await _wait(tester, drafts.load(1001, _key)))?.toJson();

    /// Keep [draft] as the draft of the new thread, open its editor and restore it.
    Future<void> restore(WidgetTester tester, Map<String, dynamic> draft) async {
      drafts.save(1001, LocalDraft.fromJson(_key, draft)!);
      await _wait(tester, drafts.pendingWrites);
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
      await _settle(tester);
    }

    /// The member told that the draft's permission or price was not restored (in the language set up for the tests).
    Finder told() => find.text(t.localDraft.restorePermPriceDropped);

    testWidgets('set in the editor of a new thread: written with its draft, a change of either alone too', (
      tester,
    ) async {
      await pump(tester);
      expect(shown(tester), ('10', '5'), reason: 'as the form serves them');
      await choosePerm(tester, '50');
      await setPrice(tester, 20);
      expect(shown(tester), ('50', '20'));
      await tester.enterText(_titleField, _title);
      tester.widget<RichEditor>(find.byType(RichEditor)).controller
        ..moveCursorToEnd()
        ..insertTextAtCursor(_body);
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      var draft = await stored(tester);
      expect((draft?['subject'], draft?['perm'], draft?['price']), (_title, '50', 20));
      await choosePerm(tester, '255');
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      draft = await stored(tester);
      expect((draft?['perm'], draft?['price']), ('255', 20));
      await setPrice(tester, 25);
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      draft = await stored(tester);
      expect((draft?['perm'], draft?['price']), ('255', 25));
      await _unpump(tester);
    });

    testWidgets('restored: both shown again and sent', (tester) async {
      await restore(tester, _stored(perm: '50', price: 20));
      expect(find.text(_title), findsWidgets);
      expect(shown(tester), ('50', '20'));
      expect(told(), findsNothing);
      await send(tester);
      final body = forum.posts.single;
      expect((body['subject'], body['readperm'], body['price']), (_title, '50', '20'));
      await _unpump(tester);
    });

    for (final (what, perm, price, kept) in [
      ('a permission the form no longer offers', '70', 20, ('10', '20')),
      ('a price above the highest the form allows', '50', 99, ('50', '5')),
    ]) {
      testWidgets("restored with $what: the form's value kept, the member told, the other restored", (tester) async {
        await restore(tester, _stored(perm: perm, price: price));
        expect(find.text(_title), findsWidgets);
        expect(shown(tester), kept);
        expect(told(), findsOneWidget);
        await send(tester);
        final body = forum.posts.single;
        expect((body['readperm'], body['price']), kept);
        await _unpump(tester);
      });
    }

    testWidgets("a draft written before them (an older version's): restored as before, the form's values kept", (
      tester,
    ) async {
      await restore(tester, _stored());
      expect(find.text(_title), findsWidgets);
      expect(shown(tester), ('10', '5'));
      expect(told(), findsNothing);
      await send(tester);
      final body = forum.posts.single;
      expect((body['subject'], body['readperm'], body['price']), (_title, '10', '5'));
      await _unpump(tester);
    });

    testWidgets('an attachment of the edited post deleted: the permission and the price set stay, and are sent', (
      tester,
    ) async {
      await pump(tester, edit: true);
      expect(shown(tester), ('10', '5'), reason: 'as the form serves them');
      await choosePerm(tester, '50');
      await setPrice(tester, 20);
      // The forum deleted one (the list of the attachments button): the bloc emits the editing state again.
      tester.element(find.byType(RichEditor)).read<PostEditBloc>().add(const PostEditAttachmentDeleted(9800002));
      await _settle(tester);
      expect(shown(tester), ('50', '20'));
      await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
      await _settle(tester);
      final body = forum.posts.single;
      expect((body['readperm'], body['price']), ('50', '20'));
      expect(body['delattachop'], '1', reason: 'sent with the deletion');
      expect(body.keys.where((k) => k.contains('9800002')), isEmpty);
      await _unpump(tester);
    });

    testWidgets("an edit's draft where they were left as served, restored once the thread's were changed on the forum: "
        "the thread's stay", (tester) async {
      // Only the post changed: the read permission and the price as the form served them (10, 5).
      await pump(tester, edit: true);
      tester.widget<RichEditor>(find.byType(RichEditor)).controller
        ..moveCursorToEnd()
        ..insertTextAtCursor(_body);
      await tester.pump(const Duration(seconds: 3));
      await _io(tester);
      await _unpump(tester);
      expect((await _wait(tester, drafts.load(1001, LocalDraftKey.edit('9700005'))))?.body, contains(_body));
      // Since then the thread's were changed on the forum (by a moderator, on the website): the form serves those.
      forum.served = (perm: '50', price: 20);
      await pump(tester, edit: true);
      await tester.tap(find.byKey(const ValueKey('draft-offer-restore')));
      await _settle(tester);
      // Asked first: the draft of an edit goes over the post as loaded now.
      await tester.tap(find.text(t.general.ok).last);
      await _settle(tester);
      expect(shown(tester), ('50', '20'));
      expect(told(), findsNothing);
      await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
      await _settle(tester);
      final body = forum.posts.single;
      expect(
        (body['readperm'], body['price']),
        ('50', '20'),
        reason: 'the post restored, not what the form served then',
      );
      expect(body['message'], contains(_body));
      await _unpump(tester);
    });
  });
}

/// The title field of the forum's editor.
final Finder _titleField = find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == t.postEditPage.title,
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

/// Let the queued work of the store (in memory, on microtasks) and the frames it causes finish.
Future<void> _io(WidgetTester tester) async {
  await _wait(tester, getIt.get<LocalDraftStore>().pendingWrites);
  await tester.pump();
}

/// [future], once the frames let it complete.
Future<T> _wait<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  late T value;
  unawaited(
    future.then((v) {
      value = v;
      done = true;
    }),
  );
  for (var i = 0; i < 50 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(done, isTrue, reason: 'the store answered');
  return value;
}

Future<void> _unpump(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await _io(tester);
  await tester.pump(const Duration(seconds: 3));
}
