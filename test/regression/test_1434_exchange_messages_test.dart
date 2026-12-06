/// Plugin 4.3.0: the exchange messages of the forum's exchange plugin.
///
/// 1. `status` names them (`hhmsg: 1`); a `status` without it, or with `hhmsg: 0`, says no; another action tells
///    nothing. Only then is the thread page asked with `tsdmv=4`, where the exchange block comes.
/// 2. The thread page (`schema` 82): the first floor's purchase lock of an exchange (its buyers, a reply first when
///    the plugin takes no exchange before it), and the card opening the exchange message of an account that
///    exchanged; the first floor's content of a buyer is withheld (`message_reason` `exchange`) and drawn from its
///    html. An older answer without the block keeps the plain purchase lock.
/// 3. The list and the detail (`hhmsg`, `hhmsgview`): rows, an anonymous author never resolved, the cancelled mirror
///    notices, the mirrors; `installed 0`, `supported 0`, a login prompt, another account, a message that is none of
///    the account's.
/// 4. The unread counts of `notify` (first page only), kept per account.
/// 5. The forum's links: the list and one message open the app's pages, the authors' and moderators' tools stay web
///    pages.
/// 6. The pages and the cards.
///
/// Synthetic answers and names only.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/exchange_message/models/exchange_message.dart';
import 'package:tsdm_client/features/exchange_message/repository/exchange_message_repository.dart';
import 'package:tsdm_client/features/exchange_message/view/exchange_message_pages.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread/v1/bbcode/post_bbcode.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_page_api.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/features/tsdmapp/v4.dart';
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
import 'package:tsdm_client/widgets/card/lock_card/locked_card.dart';

const _uid = 1000;
const _now = 1800000000;

Translations get t => LocaleSettings.instance.currentTranslations;

Map<String, Object?> _status({Object? hhmsg = 1}) => {
  'ok': 1,
  'api': 1,
  'version': '4.3.0',
  'time': _now,
  'uid': _uid,
  'formhash': 'XXXXXXXX',
  'actions': const ['status', 'notify', 'hhmsg', 'hhmsgview'],
  'nodoc': 1,
  'v4': 1,
  'hhmsg': ?hhmsg,
};

/// A thread answer of the plugin: the plain sample with the price, the purchase and the exchange of a thread of the
/// exchange plugin; [exchange] null leaves the block out (an older plugin, or asked without `tsdmv=4`).
Map<String, dynamic> _thread({Map<String, Object?>? exchange, bool needPay = true, bool withheld = false}) {
  final json = jsonDecode(File('test/data/tsdmapp/thread_v3_plain.json').readAsStringSync()) as Map<String, dynamic>;
  json['schema'] = exchange == null ? 23 : 82;
  final thread = json['thread'] as Map<String, dynamic>;
  thread['price'] = 8;
  thread['pay'] = {'price': 8, 'need_pay': needPay ? 1 : 0, 'payers': needPay ? 2 : null};
  if (exchange != null) {
    json['exchange'] = exchange;
  }
  if (withheld) {
    final first = (json['posts'] as List).first as Map<String, dynamic>;
    first['message'] = null;
    first['message_reason'] = 'exchange';
    first['attachments'] = <Object?>[];
  }
  return json;
}

Map<String, Object?> _exchange({int exchanged = 0, int messageId = 0, int needsReply = 0, int buyers = 3}) => {
  'price': 8,
  'credit': {'id': 2, 'title': '天使币', 'unit': ''},
  'buyers': buyers,
  'exchanged': exchanged,
  'message_id': messageId,
  'needs_reply': needsReply,
  'bounties': <Object?>[],
  'bounty_credit': {'id': 2, 'title': '天使币', 'unit': ''},
  'mirrors': null,
  'history': 0,
};

Map<String, Object?> _row(int hhid, {int senderUid = 1001, String name = 'Bob', int read = 0}) => {
  'hhid': hhid,
  'tid': 50000 + hhid,
  'subject': 'Thread $hhid',
  'sender': {
    'uid': senderUid,
    'name': name,
    'avatar': senderUid > 0 ? 'https://example.com/avatar/$senderUid.png' : '',
  },
  'dateline': _now - hhid * 60,
  'isread': read,
};

Map<String, Object?> _list({
  List<Map<String, Object?>> rows = const [],
  List<Map<String, Object?>> notices = const [],
  int page = 1,
  int pages = 1,
  int uid = _uid,
  int supported = 1,
}) => {
  'ok': 1,
  'api': 1,
  'time': _now,
  'uid': uid,
  'formhash': 'XXXXXXXX',
  'installed': 1,
  'type': 'hhmsg_list',
  'schema': 80,
  'timeoffset': 8,
  'supported': supported,
  if (supported == 1) ...{
    'filter': 'all',
    'page': page,
    'perpage': 20,
    'count': rows.length,
    'pages': pages,
    'messages': rows,
    'cancel_notices': notices,
    'counts': {
      'unread': rows.where((r) => r['isread'] == 0).length,
      'mirror_pending': 0,
      'alert_pending': 0,
      'cancel_unread': notices.length,
    },
    'web_url': 'home.php?mod=space&do=pm&filter=hhmsg',
  },
};

Map<String, Object?> _detail({int hhid = 21, int senderUid = 1001, String name = 'Bob', Object? own}) => {
  'ok': 1,
  'api': 1,
  'time': _now,
  'uid': _uid,
  'formhash': 'XXXXXXXX',
  'installed': 1,
  'type': 'hhmsg_message',
  'schema': 81,
  'timeoffset': 8,
  'supported': 1,
  'message': {
    'hhid': hhid,
    'tid': 50021,
    'subject': 'Thread $hhid',
    'sender': {'uid': senderUid, 'name': name, 'avatar': senderUid > 0 ? 'https://example.com/a.png' : ''},
    'dateline': _now - 3600,
    'was_unread': 1,
    'body_html': 'PAID CONTENT<br /><a href="forum.php?mod=attachment&amp;aid=AAAA">附件 #7</a>',
    'delivery_notice': 'Do not repost',
    'thread_url': 'forum.php?mod=viewthread&tid=50021',
    'web_url': 'home.php?mod=space&do=pm&filter=hhmsg&hhid=$hhid',
  },
  'mirrors': {
    'enabled': 1,
    'limit': 3,
    'accepted': 1,
    'remaining': 2,
    'price_blocked': 0,
    'can_submit': 0,
    'rewards': [
      {
        'credit': {'id': 2, 'title': '天使币', 'unit': ''},
        'amount': 10,
      },
    ],
    'reward_error': '',
    'approved': [
      {
        'id': 5,
        'uid': 1002,
        'username': 'Carol',
        'url': 'https://example.com/mirror/1',
        'note': 'code 1234',
        'confirmed': _now - 600,
        'confirmer': 'author',
      },
    ],
    'own': ?own,
  },
  'counts': {'unread': 0, 'mirror_pending': 0, 'alert_pending': 0, 'cancel_unread': 0},
};

final class _NoImages implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

void main() {
  late AppDatabase db;
  late SettingsRepository settings;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _NoImages())),
      );
    await settings.init();
  });
  tearDownAll(() async {
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });
  setUp(() {
    TsdmAppApi.reset();
    ExchangeCountsStore.latest.value = null;
  });

  group('status', () {
    test('hhmsg: 1 names the exchange messages; 0 or none says no; another action tells nothing', () {
      expect(TsdmAppPluginInfo.fromAnswer(_status())!.exchangeMessages, isTrue);
      expect(TsdmAppPluginInfo.fromAnswer(_status(hhmsg: 0))!.exchangeMessages, isFalse);
      expect(TsdmAppPluginInfo.fromAnswer(_status(hhmsg: null))!.exchangeMessages, isFalse);
      expect(
        TsdmAppPluginInfo.fromAnswer({'ok': 1, 'version': '4.3.0', 'time': _now, 'uid': _uid})!.exchangeMessages,
        isNull,
      );
    });

    test('the thread page carries tsdmv=4 only where the plugin has the exchange messages', () {
      const url = '$baseUrl/forum.php?mod=viewthread&tid=1&extra=page%3D1&page=1';
      expect(TsdmAppApi.knowsExchangeMessages, isFalse);
      expect(withTsdmAppThread(url), withTsdmAppJson(url), reason: 'unchanged without the flag');
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status());
      expect(TsdmAppApi.knowsExchangeMessages, isTrue);
      expect(withTsdmAppThread(url), '${withTsdmAppJson(url)}&$tsdmAppV4Query');
      // A redirect to a floor carries it on (the plugin forwards it); an AJAX url is left as it is.
      const ajax = '$baseUrl/forum.php?mod=viewthread&tid=1&inajax=1';
      expect(withTsdmAppThread(ajax), ajax);
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status(hhmsg: 0));
      expect(withTsdmAppThread(url), withTsdmAppJson(url));
    });
  });

  group('thread page', () {
    Post first(Map<String, dynamic> json) => threadPageFromApi(threadApiAnswerOf(json)!, 1).postList.first;

    test('a buyer: the content withheld and drawn from its html; the card opening the exchange message', () {
      final post = first(_thread(exchange: _exchange(exchanged: 1, messageId: 21), needPay: false, withheld: true));
      expect(post.messageBbcode, isNull);
      expect(post.messageReason, 'exchange');
      expect(post.attachments, isEmpty);
      expect(decidePostBbcode(post), isA<PostBbcodeFallback>().having((d) => d.reason, 'reason', 'exchange'));
      final locks = post.locked.where((e) => e.isValid()).toList();
      expect(locks, hasLength(1));
      expect(locks.single.lockedWithExchanged, isTrue);
      expect(locks.single.exchangeMessageId, 21);
      expect(locks.single.exchangeCredit, '天使币');
      expect(locks.single.lockedWithPurchase, isFalse);
    });

    test('not exchanged yet: the purchase lock is the exchange, with its buyers', () {
      final lock = first(_thread(exchange: _exchange(buyers: 5))).locked.single;
      expect(lock.lockedWithPurchase, isTrue);
      expect(lock.exchange, isTrue);
      expect(lock.needsReply, isFalse);
      expect(lock.purchasedCount, 5, reason: 'the exchange counts its own buyers');
      expect(lock.price, 8);
    });

    test('a reply needed first', () {
      final lock = first(_thread(exchange: _exchange(needsReply: 1))).locked.single;
      expect(lock.exchange, isTrue);
      expect(lock.needsReply, isTrue);
    });

    test('an older answer (no exchange block): the plain purchase lock, as before', () {
      final lock = first(_thread()).locked.single;
      expect(lock.lockedWithPurchase, isTrue);
      expect(lock.exchange, isFalse);
      expect(lock.needsReply, isFalse);
      expect(lock.purchasedCount, 2);
    });

    test('not an exchange thread (exchange null): nothing of it', () {
      final json = _thread(needPay: false)..['schema'] = 82;
      json['exchange'] = null;
      expect(first(json).locked, isEmpty);
    });

    test('the block', () {
      expect(ThreadExchange.fromApi(null), isNull);
      expect(ThreadExchange.fromApi({'price': 0}), isNull);
      expect(
        ThreadExchange.fromApi(_exchange(exchanged: 1, messageId: 9)),
        const ThreadExchange(
          price: 8,
          creditTitle: '天使币',
          buyers: 3,
          exchanged: true,
          messageId: 9,
          needsReply: false,
        ),
      );
    });
  });

  group('list and detail', () {
    ExchangeMessageRepository repository(Map<String, Object?> Function(String action, Map<String, String> q) answer) =>
        ExchangeMessageRepository(
          ask: (action, q) async => jsonDecode(jsonEncode(answer(action, q))) as Map<String, dynamic>,
          currentUid: () => _uid,
        );

    test('the list: rows, an anonymous author never resolved, the cancel notices, the counts kept', () async {
      final asked = <Map<String, String>>[];
      final list = await repository((_, q) {
        asked.add(q);
        return _list(
          rows: [
            _row(21),
            _row(20, senderUid: 0, name: '匿名会员', read: 1),
          ],
          notices: [
            {'hhid': 20, 'subject': 'Thread 20', 'reason': 'earlier', 'reason_text': '他人更早提交', 'created': _now},
          ],
          pages: 2,
        );
      }).list();
      expect(asked.single, isEmpty, reason: 'the first page names no page');
      expect(list.messages.map((m) => m.hhid), [21, 20]);
      expect(list.messages.first.read, isFalse);
      expect(
        list.messages.first.sender,
        const ExchangeSender(uid: 1001, name: 'Bob', avatarUrl: 'https://example.com/avatar/1001.png'),
      );
      expect(list.messages.last.sender, const ExchangeSender(uid: 0, name: '匿名会员', avatarUrl: null));
      expect(list.cancelNotices.single.reason, '他人更早提交');
      expect(list.hasMore, isTrue);
      expect(ExchangeCountsStore.unreadOf(_uid), 1);
      expect(ExchangeCountsStore.unreadOf(1001), 0, reason: 'another account');
    });

    test('page 2 and the unread filter are asked as such', () async {
      final asked = <Map<String, String>>[];
      await repository((_, q) {
        asked.add(q);
        return _list();
      }).list(page: 2, unreadOnly: true);
      expect(asked.single, {'page': '2', 'unread': '1'});
    });

    test('no usable answer: not installed, not supported, another answer', () async {
      for (final answer in <Map<String, Object?>>[
        {'ok': 1, 'api': 1, 'time': _now, 'uid': _uid, 'installed': 0},
        _list(supported: 0),
        {'ok': 0, 'error': 'action'},
      ]) {
        await expectLater(repository((_, _) => answer).list(), throwsA(isA<ExchangeNotAnswered>()));
      }
    });

    test('login, another account', () async {
      await expectLater(
        repository((_, _) => {'ok': 0, 'error': 'login'}).list(),
        throwsA(isA<ExchangeLoginRequired>()),
      );
      await expectLater(repository((_, _) => _list(uid: 1001)).list(), throwsA(isA<IdentityChangedException>()));
      await expectLater(
        ExchangeMessageRepository(ask: (_, _) async => _list(), currentUid: () => 0).list(),
        throwsA(isA<ExchangeLoginRequired>()),
      );
    });

    test('the detail: content, notice, mirrors, own mirror; opened and the counts kept', () async {
      final asked = <String>[];
      final detail = await repository((action, q) {
        asked.add('$action ${q['hhid']}');
        return _detail(own: {'id': 6, 'status': 2, 'url': 'https://example.com/m', 'note': '', 'cancel_text': '网盘无效'});
      }).detail(21);
      expect(asked, ['hhmsgview 21']);
      expect(detail.wasUnread, isTrue);
      expect(detail.bodyHtml, contains('PAID CONTENT'));
      expect(detail.deliveryNotice, 'Do not repost');
      expect(detail.mirrors!.approved.single.url, 'https://example.com/mirror/1');
      expect(detail.mirrors!.ownStatus, ExchangeMirrorStatus.cancelled);
      expect(detail.mirrors!.ownReason, '网盘无效');
      expect(ExchangeCountsStore.wasOpened(21), isTrue);
      expect(ExchangeCountsStore.unreadOf(_uid), 0);
    });

    test('the detail of an anonymous author', () async {
      final detail = await repository((_, _) => _detail(senderUid: 0, name: '匿名会员')).detail(21);
      expect(detail.sender, const ExchangeSender(uid: 0, name: '匿名会员', avatarUrl: null));
    });

    test("a message none of the account's: the forum's words", () async {
      await expectLater(
        repository(
          (_, _) => {'ok': 0, 'error': 'message', 'message': '无权查看或消息不存在。', 'message_key': 'hhmsg_not_found'},
        ).detail(99),
        throwsA(isA<ExchangeMessageNotFound>().having((e) => e.message, 'message', '无权查看或消息不存在。')),
      );
    });

    test('own mirror statuses', () {
      ExchangeMirrorStatus? statusOf(int s) => ExchangeMirrors.fromApi({
        'own': {'status': s},
      }, timeOffset: 8)!.ownStatus;
      expect(statusOf(0), ExchangeMirrorStatus.pending);
      expect(statusOf(1), ExchangeMirrorStatus.confirmed);
      expect(statusOf(2), ExchangeMirrorStatus.cancelled);
      expect(statusOf(3), ExchangeMirrorStatus.revoked);
      expect(ExchangeMirrors.fromApi({'own': null}, timeOffset: 8)!.ownStatus, isNull);
    });
  });

  group('notify counts', () {
    test('the first page names them; a page without the key tells nothing; kept per account', () {
      ExchangeCountsStore.noteNotify({
        'ok': 1,
        'uid': _uid,
        'hhmsg': {'unread': 2, 'mirror_pending': 1, 'alert_pending': 0, 'cancel_unread': 0},
      });
      expect(ExchangeCountsStore.unreadOf(_uid), 2);
      ExchangeCountsStore.noteNotify({'ok': 1, 'uid': _uid, 'notices': <Object?>[]});
      expect(ExchangeCountsStore.unreadOf(_uid), 2, reason: 'an answer without the key changes nothing');
      ExchangeCountsStore.noteNotify({'ok': 0, 'error': 'busy'});
      expect(ExchangeCountsStore.unreadOf(_uid), 2);
      expect(ExchangeCountsStore.unreadOf(1001), 0);
      expect(ExchangeCountsStore.unreadOf(null), 0);
    });
  });

  group('links', () {
    test("the list and one message open the app's pages; the tools stay web pages", () {
      // The received mirrors and their review (`hhreviews`) are the app's pages of plugin 4.4.0: test_1435.
      expect(
        '$baseUrl/home.php?mod=space&do=pm&filter=hhmsg'.parseUrlToRoute()?.screenPath,
        ScreenPaths.exchangeMessages,
      );
      expect(
        'home.php?mod=space&do=pm&filter=hhmsg&hhunread=1'.parseUrlToRoute()?.screenPath,
        ScreenPaths.exchangeMessages,
      );
      final one = 'home.php?mod=space&do=pm&filter=hhmsg&hhid=21'.parseUrlToRoute();
      expect(one?.screenPath, ScreenPaths.exchangeMessageDetail);
      expect(one?.pathParameters, {'hhid': '21'});
      expect('home.php?mod=space&do=pm&filter=hhmsg&hhid=abc'.parseUrlToRoute(), isNull, reason: 'not a number');
      for (final tool in [
        'hhalerts=1',
        'hhmine=1',
        'hhrank=1',
        'hhmanage=1',
      ]) {
        expect('home.php?mod=space&do=pm&filter=hhmsg&$tool'.parseUrlToRoute(), isNull, reason: tool);
      }
      expect(exchangeMessageWebUrl(21), '$baseUrl/home.php?mod=space&do=pm&filter=hhmsg&hhid=21');
      // The other message pages route as before.
      expect(
        'home.php?mod=space&do=pm&subop=viewg&pmid=5'.parseUrlToRoute()?.screenPath,
        ScreenPaths.broadcastMessageDetail,
      );
    });
  });

  group('pages', () {
    Widget app(Widget child) => TranslationProvider(child: MaterialApp(home: child));

    testWidgets('the list: rows, unread marks, the cancel notices', (tester) async {
      final repository = ExchangeMessageRepository(
        ask: (_, _) async =>
            jsonDecode(
                  jsonEncode(
                    _list(
                      rows: [
                        _row(21),
                        _row(20, senderUid: 0, name: '匿名会员', read: 1),
                      ],
                      notices: [
                        {'hhid': 20, 'subject': 'Thread 20', 'reason_text': '他人更早提交', 'created': _now},
                      ],
                    ),
                  ),
                )
                as Map<String, dynamic>,
        currentUid: () => _uid,
      );
      await tester.pumpWidget(app(ExchangeMessageListPage(repository: repository)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exchange-message-21')), findsOneWidget);
      expect(find.byKey(const ValueKey('exchange-message-20')), findsOneWidget);
      expect(find.byKey(const ValueKey('exchange-unread-21')), findsOneWidget);
      expect(find.byKey(const ValueKey('exchange-unread-20')), findsNothing);
      expect(find.byKey(const ValueKey('exchange-cancel-20')), findsOneWidget);
      expect(find.text(t.exchangeMessage.mirrorCancelled(reason: '他人更早提交')), findsOneWidget);
    });

    testWidgets('an empty list', (tester) async {
      final repository = ExchangeMessageRepository(
        ask: (_, _) async => jsonDecode(jsonEncode(_list())) as Map<String, dynamic>,
        currentUid: () => _uid,
      );
      await tester.pumpWidget(app(ExchangeMessageListPage(repository: repository)));
      await tester.pumpAndSettle();
      expect(find.text(t.exchangeMessage.empty), findsOneWidget);
    });

    testWidgets('the detail: content, notice, mirror, own mirror', (tester) async {
      final repository = ExchangeMessageRepository(
        ask: (_, _) async => jsonDecode(jsonEncode(_detail(own: {'id': 6, 'status': 0}))) as Map<String, dynamic>,
        currentUid: () => _uid,
      );
      await tester.pumpWidget(app(ExchangeMessageDetailPage(hhid: 21, repository: repository)));
      await tester.pumpAndSettle();
      expect(find.text('Thread 21'), findsOneWidget);
      expect(find.textContaining('PAID CONTENT', findRichText: true), findsOneWidget);
      expect(find.text('Do not repost'), findsOneWidget);
      expect(find.text('https://example.com/mirror/1'), findsOneWidget);
      expect(find.text(t.exchangeMessage.ownMirror.pending), findsOneWidget);
    });

    testWidgets('a plugin that gives no usable detail: the web page offered', (tester) async {
      final repository = ExchangeMessageRepository(
        ask: (_, _) async => {'ok': 1, 'api': 1, 'time': _now, 'uid': _uid, 'installed': 0},
        currentUid: () => _uid,
      );
      await tester.pumpWidget(app(ExchangeMessageDetailPage(hhid: 21, repository: repository)));
      await tester.pumpAndSettle();
      expect(find.text(t.general.openInBrowser), findsWidgets);
    });

    testWidgets('the cards of the first floor', (tester) async {
      var replied = 0;
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ListView(
              children: [
                LockedCard(
                  Locked.purchase(
                    price: 8,
                    purchasedCount: 3,
                    tid: '1',
                    pid: '2',
                    exchangeCredit: '天使币',
                    needsReply: true,
                  ),
                  onReplyToThread: () => replied++,
                ),
                LockedCard(Locked.exchanged(price: 8, creditTitle: '天使币', messageId: 21, tid: '1')),
              ],
            ),
          ),
        ),
      );
      expect(find.text(t.lockedCard.exchange.title), findsOneWidget);
      expect(find.byKey(const ValueKey('exchange-reply-first')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exchange-reply-first')));
      expect(replied, 1);
      expect(find.text(t.lockedCard.exchange.exchanged), findsOneWidget);
      expect(find.byKey(const ValueKey('exchange-view-message')), findsOneWidget);
    });

    testWidgets('a reply needed first where the account cannot reply: no button', (tester) async {
      await tester.pumpWidget(
        app(
          Scaffold(
            body: LockedCard(
              Locked.purchase(price: 8, purchasedCount: null, tid: '1', pid: '2', exchangeCredit: '', needsReply: true),
            ),
          ),
        ),
      );
      expect(find.text(t.lockedCard.exchange.title), findsOneWidget);
      expect(find.byKey(const ValueKey('exchange-reply-first')), findsNothing);
    });
  });
}
