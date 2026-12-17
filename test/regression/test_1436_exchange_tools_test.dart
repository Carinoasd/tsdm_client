/// Plugin 4.5.0: the tools of the exchange messages (the forum's exchange plugin).
///
/// 1. `status` names them (`hhmsg_tools: 1`), only with the exchange messages and their mirrors; a `status` without
///    it says no; the version the app is written against.
/// 2. The answers: the account's mirrors, the rankings, the dead-link reports received and one of them with its
///    repair form, the moderators' management with its forms, the history of a content; the list's `staff`; the
///    thread page's mirrors and history. An older answer (no new key), a missing field, a field of another type.
/// 3. The forms: only to the exchange plugin's page of this forum, the repair form only to its own report, the
///    moderators' forms only to their own tab and operation; the row's id goes into `mirror_field`.
/// 4. The writes: their bodies, the success key of each, every refusal key in the app's words, a result not known
///    told from the page read again, another account.
/// 5. The cubits: pages, refresh, a refused page, another account.
/// 6. The forum's links of the tools.
/// 7. The pages and the entries.
///
/// Synthetic answers and names only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/exchange_message/cubit/exchange_message_cubit.dart';
import 'package:tsdm_client/features/exchange_message/cubit/exchange_tools_cubit.dart';
import 'package:tsdm_client/features/exchange_message/models/exchange_message.dart';
import 'package:tsdm_client/features/exchange_message/repository/exchange_message_repository.dart';
import 'package:tsdm_client/features/exchange_message/view/exchange_message_pages.dart';
import 'package:tsdm_client/features/exchange_message/view/exchange_mirror_pages.dart';
import 'package:tsdm_client/features/exchange_message/view/exchange_tools_pages.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_page_api.dart';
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
import 'package:tsdm_client/themes/app_themes.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/widgets/card/lock_card/locked_card.dart';

const _uid = 1000;
const _now = 1800000000;
const _page = 'home.php?mod=space&do=pm&filter=hhmsg';

Translations get t => LocaleSettings.instance.currentTranslations;

/// Read when used: the locale is set in `setUpAll`, after the tests are declared.
TranslationsExchangeMessageEn get _tr => t.exchangeMessage;

Map<String, dynamic> _json(Object? o) => jsonDecode(jsonEncode(o)) as Map<String, dynamic>;

Map<String, Object?> _status({Object? hhmsg = 1, Object? mirrors = 1, Object? tools = 1}) => {
  'ok': 1,
  'api': 1,
  'version': '4.5.0',
  'time': _now,
  'uid': _uid,
  'formhash': 'XXXXXXXX',
  'actions': const ['status', 'notify', 'hhmsg', 'hhmsgview', 'hhmirrors', 'hhmirror'],
  'nodoc': 1,
  'v4': 1,
  'hhmsg': ?hhmsg,
  'hhmsg_mirrors': ?mirrors,
  'hhmsg_tools': ?tools,
};

Map<String, Object?> _head(String type, int schema, {int uid = _uid, int supported = 1}) => {
  'ok': 1,
  'api': 1,
  'time': _now,
  'uid': uid,
  'formhash': 'XXXXXXXX',
  'installed': 1,
  'type': type,
  'schema': schema,
  'timeoffset': 8,
  'supported': supported,
};

const _counts = {'unread': 1, 'mirror_pending': 2, 'alert_pending': 3, 'cancel_unread': 4};

Map<String, Object?> _form(String url, Map<String, String> fields) => {
  'url': url,
  'method': 'POST',
  'enctype': 'application/x-www-form-urlencoded',
  'fields': fields,
};

Map<String, Object?> _user(int uid, String name) => {
  'uid': uid,
  'name': name,
  'avatar': name.isEmpty ? '' : 'https://example.com/avatar/$uid.png',
};

// ---------------------------------------------------------------- answers

Map<String, Object?> _myMirrors({int page = 1, int pages = 1, List<Object?>? rows, int supported = 1}) => {
  ..._head('hhmsg_my_mirrors', 85, supported: supported),
  if (supported == 1) ...{
    'page': page,
    'perpage': 20,
    'count': 3,
    'pages': pages,
    'totals': {'approved': 4, 'rejected': 1, 'pending': 2},
    'mirrors':
        rows ??
        [
          {
            'id': 31,
            'tid': 50031,
            'subject': 'Thread 31',
            'hhid': 21,
            'url': 'https://example.com/m/31',
            'note': 'code 31',
            'linkable': 1,
            'status': 0,
            'created': _now - 60,
            'confirmed': 0,
            'cancel_reason': '',
            'cancel_text': '',
          },
          {
            'id': 30,
            'tid': 50030,
            'subject': '',
            'hhid': 0,
            'url': 'example.com/not-a-link',
            'note': '',
            'linkable': 1,
            'status': 3,
            'created': _now - 120,
            'confirmed': _now - 100,
            'cancel_reason': 'expired',
            'cancel_text': '分流失效超过 7 天未修正',
          },
        ],
    'counts': _counts,
    'web_url': '$_page&hhmine=1',
  },
};

Map<String, Object?> _ranking() => {
  ..._head('hhmsg_ranking', 86),
  'providers': [
    {..._user(1001, 'Bob'), 'rank': 1, 'approved': 9, 'pending': 2, 'rejected': 5},
    {..._user(1002, 'Carol'), 'rank': 2, 'approved': 4, 'pending': 0},
    {'rank': 3, 'uid': 0, 'name': 'nobody', 'approved': 1},
  ],
  'authors': [
    {..._user(1003, 'Alice'), 'rank': 1, 'confirmed': 7},
  ],
  'invalid': <Object?>[],
  'created': _now - 30,
  'limit': 50,
  'counts': _counts,
  'web_url': '$_page&hhrank=1',
};

Map<String, Object?> _alertRow(int id, {String kind = 'mirror', int resolved = 0}) => {
  'id': id,
  'tid': 50000 + id,
  'subject': 'Thread $id',
  'kind': kind,
  'mirror_id': kind == 'mirror' ? 70 + id : 0,
  'reporter': _user(1001, 'Bob'),
  'created': _now - id * 60,
  'resolved': resolved,
};

Map<String, Object?> _alerts({List<Map<String, Object?>>? rows, int page = 1, int pages = 1}) => {
  ..._head('hhmsg_alerts', 87),
  'page': page,
  'perpage': 20,
  'count': 2,
  'pages': pages,
  'pending': 1,
  'alerts': rows ?? [_alertRow(2), _alertRow(1, kind: 'original', resolved: 1)],
  'counts': _counts,
  'web_url': '$_page&hhalerts=1',
};

Map<String, Object?> _repairForm(int id, {bool mirror = true, String? url, Map<String, String>? fields}) => {
  ..._form(
    url ?? '$_page&hhalerts=1&hhalert=$id',
    fields ?? {'formhash': 'XXXXXXXX', 'alertid': '$id', 'hhalert_repair': '1'},
  ),
  if (mirror) ...{
    'url_field': 'url',
    'note_field': 'note',
    'values': {'url': 'https://example.com/old', 'note': 'old code'},
    'url_maxlength': 2048,
    'note_maxlength': 1000,
  },
};

Map<String, Object?> _alert({
  int id = 2,
  String kind = 'mirror',
  int resolved = 0,
  String url = 'https://example.com/old',
  String note = 'old code',
  Object? repair = const {},
}) => {
  ..._head('hhmsg_alert', 88),
  'alert': {
    ..._alertRow(id, kind: kind, resolved: resolved),
    'url': kind == 'mirror' ? url : '',
    'note': kind == 'mirror' ? note : '',
    'thread_url': 'forum.php?mod=viewthread&tid=${50000 + id}',
    'web_url': '$_page&hhalerts=1&hhalert=$id',
  },
  'repair': repair is Map && repair.isEmpty ? _repairForm(id, mirror: kind == 'mirror') : repair,
  'counts': _counts,
};

Map<String, Object?> _staffRow(int id, {String mode = 'pending', int canConfirm = 1, int canRevoke = 1}) => {
  'id': id,
  'tid': 50000 + id,
  'fid': 7,
  'subject': 'Thread $id',
  'buyer': _user(1001, 'Bob'),
  'url': 'https://example.com/m/$id',
  'note': 'code $id',
  'queued': _now - 86400 * 8,
  'days': 8,
  'overdue': 1,
  'rewards': [
    {
      'credit': {'id': 2, 'title': '天使币', 'unit': ''},
      'amount': 10,
    },
  ],
  'reward_error': '',
  'price_blocked': 0,
  'can_confirm': mode == 'pending' ? canConfirm : 0,
  'reports': mode == 'invalid' ? 2 : 0,
  'can_revoke': mode == 'invalid' ? canRevoke : 0,
};

Map<String, Object?> _staffForms(String mode, {String sort = 'oldest'}) {
  final url = '$_page&hhmanage=$mode&hhsort=$sort';
  Map<String, Object?> form(String op) => {
    ..._form(url, {'formhash': 'XXXXXXXX', 'operation': op, 'hhmanage_submit': '1'}),
    'mirror_field': 'mirrorid',
  };
  return {
    'confirm': mode == 'pending' ? form('confirm') : null,
    'cancel': mode == 'pending'
        ? {
            ...form('cancel'),
            'reason_field': 'reason',
            'reasons': [
              {'value': 'earlier', 'label': '他人更早提交'},
              {'value': 'invalid', 'label': '网盘无效'},
            ],
          }
        : null,
    'revoke': mode == 'invalid' ? form('revoke') : null,
  };
}

Map<String, Object?> _staff({
  String mode = 'pending',
  String sort = 'oldest',
  List<Map<String, Object?>>? rows,
  Map<String, Object?>? forms,
  int page = 1,
  int pages = 1,
  int uid = _uid,
}) => {
  ..._head('hhmsg_staff', 89, uid: uid),
  'mode': mode,
  'sort': sort,
  'page': page,
  'perpage': 20,
  'count': 1,
  'pages': pages,
  'tabs': {'pending': 3, 'invalid': 1},
  'mirrors': rows ?? [_staffRow(40, mode: mode)],
  'forms': forms ?? _staffForms(mode, sort: sort),
  'counts': _counts,
  'web_url': '$_page&hhmanage=$mode&hhsort=$sort',
};

Map<String, Object?> _version(int id, String kind, {String editor = 'Alice', int uid = 1003}) => {
  'id': id,
  'subject': 'Thread 9',
  'kind': kind,
  'label': '编辑存档',
  'editor': {'uid': uid, 'name': editor},
  'captured': _now - id * 60,
};

Map<String, Object?> _history({int selected = 3, int page = 1, int pages = 1, int uid = _uid}) => {
  'ok': 1,
  'api': 1,
  'time': _now,
  'uid': uid,
  'formhash': 'XXXXXXXX',
  'type': 'hhmsg_history',
  'schema': 90,
  'timeoffset': 8,
  'tid': 9,
  'subject': 'Thread 9',
  'page': page,
  'perpage': 20,
  'count': 3,
  'pages': pages,
  'current': 3,
  'versions': page == 1
      ? [_version(3, 'observed', editor: '', uid: 0), _version(2, 'edit'), _version(1, 'legacy')]
      : [_version(0 + 5, 'before_edit')],
  'selected': {
    ..._version(selected, selected == 3 ? 'observed' : 'edit'),
    'message': '[b]Version $selected[/b]\n[url]https://example.com/$selected[/url]',
  },
  'thread_url': 'forum.php?mod=viewthread&tid=9',
  'web_url': 'forum.php?mod=viewthread&tid=9&hhhistory=1',
  'checknewpm': 0,
};

Map<String, Object?> _message(String key, String message, {int uid = _uid}) => {
  'ok': 0,
  'api': 1,
  'uid': uid,
  'error': 'message',
  'message': message,
  'message_key': key,
  'login': 0,
};

/// A write result of plugin 4.5.0.
Map<String, Object?> _result(String key, {int ok = 1, String message = '', int uid = _uid}) => {
  'ok': ok,
  'api': 1,
  'time': _now,
  'uid': uid,
  'formhash': 'XXXXXXXX',
  'type': 'result',
  'schema': 13,
  'kind': ok == 1 ? 'redirect' : 'message',
  'message': message,
  'message_key': key,
  'url': '',
  'handlekey': '',
  'values': <String, String>{},
  'login': 0,
  'alert': ok == 1 ? '' : 'error',
};

Map<String, Object?> _list({Object? staff = const {'pending': 2, 'invalid': 1}, bool tools = true}) => {
  ..._head('hhmsg_list', 80),
  'page': 1,
  'pages': 1,
  'messages': <Object?>[],
  'cancel_notices': <Object?>[],
  'counts': _counts,
  if (tools) 'staff': staff,
};

/// A thread answer of the plugin with the exchange block [exchange]: the author's view (nothing to pay).
Map<String, dynamic> _thread(Map<String, Object?> exchange) {
  final json = jsonDecode(File('test/data/tsdmapp/thread_v3_plain.json').readAsStringSync()) as Map<String, dynamic>;
  json['schema'] = 82;
  final thread = json['thread'] as Map<String, dynamic>;
  thread['price'] = 8;
  thread['pay'] = {'price': 8, 'need_pay': 0, 'payers': null};
  json['exchange'] = exchange;
  return json;
}

Map<String, Object?> _exchange({Object? mirrors, int history = 0}) => {
  'price': 8,
  'credit': {'id': 2, 'title': '天使币', 'unit': ''},
  'buyers': 3,
  'exchanged': 0,
  'message_id': 0,
  'needs_reply': 0,
  'bounties': <Object?>[],
  'bounty_credit': {'id': 2, 'title': '天使币', 'unit': ''},
  'mirrors': mirrors,
  'history': history,
};

Map<String, Object?> _threadMirrors({int author = 1, int manage = 1, int more = 0}) => {
  'approved': 2,
  'rejected': 1,
  'pending': 1,
  'items': [
    {'id': 12, 'buyer': _user(1001, 'Bob'), 'status': 0, 'url': 'https://example.com/m/12', 'note': 'code 12'},
    {'id': 11, 'buyer': _user(1002, ''), 'status': 1, 'url': 'https://example.com/m/11', 'note': ''},
    {'id': 0, 'buyer': _user(1002, 'Carol'), 'status': 1, 'url': 'https://example.com/none', 'note': ''},
  ],
  'more': more,
  'author': author,
  'manage': manage,
};

// ---------------------------------------------------------------- the forum

final class _FakeContext extends Fake implements BuildContext {}

final class _Offline implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// A forum answering [answer] for each action asked, [page] for each page, recording what is asked and posted.
final class _Forum {
  _Forum(this.answer, {this.post, this.page});

  Map<String, Object?> Function(String action, Map<String, String> query) answer;
  Object? Function(String url, Map<String, String> data)? post;
  Object? Function(String url)? page;
  final asked = <(String, Map<String, String>)>[];
  final posted = <(String, Map<String, String>)>[];
  final pages = <String>[];

  ExchangeMessageRepository repository({int Function()? uid}) => ExchangeMessageRepository(
    ask: (action, query) async {
      asked.add((action, query));
      final a = answer(action, query);
      return _json(a);
    },
    post: (url, data) async {
      posted.add((url, data));
      final answer = post?.call(url, data);
      if (answer is Exception) throw answer;
      return answer is Map ? _json(answer) : answer;
    },
    page: (url) async {
      pages.add(url);
      final answer = page?.call(url);
      if (answer is Exception) throw answer;
      return answer is Map ? _json(answer) : answer;
    },
    onUnknown: () {},
    currentUid: uid ?? () => _uid,
  );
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
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty);
    // The gates ask `status` through it (answered from what is known, never sent here).
    final offline = NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _Offline());
    getIt
      ..registerSingleton<NetClientProvider>(offline)
      ..registerSingleton<ImageCacheProvider>(ImageCacheProvider(offline));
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
    test('hhmsg_tools: 1 names the tools; 0 or none says no; another action tells nothing', () {
      expect(TsdmAppPluginInfo.fromAnswer(_status())!.exchangeTools, isTrue);
      expect(TsdmAppPluginInfo.fromAnswer(_status(tools: 0))!.exchangeTools, isFalse);
      expect(TsdmAppPluginInfo.fromAnswer(_status(tools: null))!.exchangeTools, isFalse, reason: 'plugin 4.4.0');
      expect(TsdmAppPluginInfo.fromAnswer(_status(tools: '1'))!.exchangeTools, isFalse, reason: 'only the number 1');
      expect(
        TsdmAppPluginInfo.fromAnswer({'ok': 1, 'version': '4.5.0', 'time': _now, 'uid': _uid})!.exchangeTools,
        isNull,
      );
    });

    test('only together with the exchange messages and their mirrors; kept when status is forgotten', () {
      expect(TsdmAppApi.knowsExchangeTools, isFalse, reason: 'nothing known');
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status());
      expect(TsdmAppApi.knowsExchangeTools, isTrue);
      TsdmAppApi.forgetStatus();
      expect(TsdmAppApi.knowsExchangeTools, isTrue, reason: 'what status said of the plugin stays');
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status(mirrors: 0));
      expect(TsdmAppApi.knowsExchangeTools, isFalse);
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status(hhmsg: 0));
      expect(TsdmAppApi.knowsExchangeTools, isFalse);
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status(tools: null));
      expect(TsdmAppApi.knowsExchangeTools, isFalse);
      expect(TsdmAppApi.knowsExchangeMirrors, isTrue);
    });

    test('the version the app is written against is 4.7.1', () {
      expect(expectedTsdmAppVersion, '4.7.1');
      expect(TsdmAppPluginInfo.fromAnswer({..._status(), 'version': '4.7.1'})!.olderThanExpected, isFalse);
      expect(TsdmAppPluginInfo.fromAnswer({..._status(), 'version': '4.7.0'})!.olderThanExpected, isTrue);
      expect(TsdmAppPluginInfo.fromAnswer(_status())!.olderThanExpected, isTrue);
      expect(TsdmAppPluginInfo.fromAnswer({..._status(), 'version': '4.4.0'})!.olderThanExpected, isTrue);
    });
  });

  group('answers', () {
    test("the account's mirrors: totals, rows, the thread gone, an address that is no link", () async {
      final forum = _Forum((_, _) => _myMirrors());
      final a = await forum.repository().myMirrors();
      expect(forum.asked.single.$1, 'hhmymirrors');
      expect(forum.asked.single.$2, isEmpty);
      expect(a.totals, const ExchangeMirrorTotals(approved: 4, rejected: 1, pending: 2));
      expect(a.mirrors.map((m) => (m.id, m.status, m.hhid, m.linkable)), [
        (31, ExchangeMirrorStatus.pending, 21, true),
        (30, ExchangeMirrorStatus.revoked, 0, false),
      ]);
      expect(a.mirrors.last.subject, '');
      expect(a.mirrors.last.cancelReason, 'expired');
      expect(a.mirrors.last.cancelText, '分流失效超过 7 天未修正');
      expect(a.mirrors.first.confirmed, isNull);
      expect(ExchangeCountsStore.latest.value?.counts.alertPending, 3);
      await forum.repository().myMirrors(page: 2);
      expect(forum.asked.last.$2, {'page': '2'});
    });

    test('fields of another type: numbers as text read, rows without an id dropped, a list that is none refused', () {
      final a = ExchangeMyMirrors.fromApi(
        _json(
          _myMirrors(
            rows: [
              {'id': '33', 'tid': '5', 'status': '1', 'linkable': '1', 'url': 'https://example.com/x'},
              {'id': 'abc', 'status': 0},
              {'status': 0},
              'not a row',
            ],
          ),
        ),
      )!;
      expect(a.mirrors.single.id, 33);
      expect(a.mirrors.single.status, ExchangeMirrorStatus.confirmed);
      expect(a.mirrors.single.linkable, isTrue);
      expect(a.mirrors.single.subject, '');
      expect(ExchangeMyMirrors.fromApi(_json({..._myMirrors(), 'mirrors': 'none'})), isNull);
      expect(ExchangeMyMirrors.fromApi(_json({..._myMirrors(), 'totals': 'none'}))!.totals.approved, 0);
    });

    test('not answered: supported 0, another type, not installed; the login prompt; another account', () async {
      await expectLater(
        _Forum((_, _) => _myMirrors(supported: 0)).repository().myMirrors(),
        throwsA(isA<ExchangeNotAnswered>()),
      );
      await expectLater(
        _Forum((_, _) => {..._ranking(), 'type': 'hhmsg_list'}).repository().ranking(),
        throwsA(isA<ExchangeNotAnswered>()),
      );
      await expectLater(
        _Forum((_, _) => {'ok': 1, 'api': 1, 'uid': _uid, 'installed': 0}).repository().alerts(),
        throwsA(isA<ExchangeNotAnswered>()),
      );
      await expectLater(
        _Forum((_, _) => {'ok': 0, 'error': 'login'}).repository().staff(),
        throwsA(isA<ExchangeLoginRequired>()),
      );
      await expectLater(
        _Forum((_, _) => {..._alerts(), 'uid': 1001}).repository().alerts(),
        throwsA(isA<IdentityChangedException>()),
      );
      await expectLater(
        _Forum((_, _) => _alerts()).repository(uid: () => 0).alerts(),
        throwsA(isA<ExchangeLoginRequired>()),
      );
    });

    test('the rankings: three boards, each with its own number; a row without a member dropped', () async {
      final r = await _Forum((_, _) => _ranking()).repository().ranking();
      expect(r.providers.map((e) => (e.rank, e.member.name, e.count, e.pending)), [
        (1, 'Bob', 9, 2),
        (2, 'Carol', 4, 0),
      ]);
      expect(r.authors.single.count, 7);
      expect(r.invalid, isEmpty);
    });

    test('the reports received: the kinds, the pending ones', () async {
      final forum = _Forum((_, _) => _alerts());
      final a = await forum.repository().alerts();
      expect(forum.asked.single.$1, 'hhalerts');
      expect(a.pending, 1);
      expect(a.alerts.map((x) => (x.id, x.kind, x.mirrorId, x.resolved)), [
        (2, ExchangeAlertKind.mirror, 72, false),
        (1, ExchangeAlertKind.original, 0, true),
      ]);
      expect(a.alerts.first.reporter.name, 'Bob');
    });

    test("a report: a mirror's form with its values; the content's with the fixed fields only", () async {
      final forum = _Forum((_, query) => _alert(id: int.parse(query['hhalert']!)));
      final d = await forum.repository().alert(2);
      expect(forum.asked.single.$1, 'hhalert');
      expect(forum.asked.single.$2, {'hhalert': '2'});
      expect(d.url, 'https://example.com/old');
      final repair = d.repair!;
      expect(repair.fillsMirror, isTrue);
      expect(repair.url, 'https://example.com/old');
      expect(repair.note, 'old code');
      expect(repair.form.url, '$baseUrl/$_page&hhalerts=1&hhalert=2');
      expect((repair.urlMaxLength, repair.noteMaxLength), (2048, 1000));
      final unlimited = ExchangeAlertDetail.fromApi(
        _json(_alert(repair: {..._repairForm(2), 'url_maxlength': 0, 'note_maxlength': null})),
      )!.repair!;
      expect((unlimited.urlMaxLength, unlimited.noteMaxLength), (2048, 1000), reason: 'the limits of the web page');
      expect(repair.body(url: 'https://example.com/new', note: 'n'), {
        'formhash': 'XXXXXXXX',
        'alertid': '2',
        'hhalert_repair': '1',
        'url': 'https://example.com/new',
        'note': 'n',
      });
      final original = ExchangeAlertDetail.fromApi(
        _json(_alert(id: 1, kind: 'original', repair: _repairForm(1))),
      )!;
      expect(original.url, '');
      expect(original.repair!.fillsMirror, isFalse, reason: 'the fields of a mirror are not sent for the content');
      expect(original.repair!.body(url: 'x', note: 'y'), {
        'formhash': 'XXXXXXXX',
        'alertid': '1',
        'hhalert_repair': '1',
      });
    });

    test('a repair form is taken only for its own report, on its own page', () {
      ExchangeAlertRepairForm? repair(Object? form, {String kind = 'mirror'}) =>
          ExchangeAlertDetail.fromApi(_json(_alert(kind: kind, repair: form)))!.repair;
      expect(repair(_repairForm(2)), isNotNull);
      expect(repair(null), isNull);
      expect(repair(_repairForm(3)), isNull, reason: 'another report');
      expect(repair(_repairForm(2, url: '$_page&hhalerts=1&hhalert=3')), isNull);
      expect(repair(_repairForm(2, url: '$_page&hhalerts=1')), isNull);
      expect(repair(_repairForm(2, url: '$_page&hhalerts=1&hhalert=2&hhmanage=pending')), isNull);
      expect(repair(_repairForm(2, url: 'https://evil.example.com/$_page&hhalerts=1&hhalert=2')), isNull);
      expect(repair(_repairForm(2, fields: {'formhash': 'XXXXXXXX', 'alertid': '3', 'hhalert_repair': '1'})), isNull);
      expect(repair(_repairForm(2, fields: {'formhash': 'XXXXXXXX', 'alertid': '2'})), isNull);
      expect(repair(_repairForm(2, mirror: false)), isNull, reason: "a mirror's form names its fields");
      expect(repair({..._repairForm(2), 'url_field': 'note'}), isNull, reason: 'one field for both');
      expect(repair({..._repairForm(2), 'url_field': 'alertid'}), isNull, reason: 'a fixed field');
    });

    test('a report of a kind the app does not know: shown, never handled from the app', () {
      final d = ExchangeAlertDetail.fromApi(_json(_alert(kind: 'thread', repair: _repairForm(2))))!;
      expect(d.alert.kind, ExchangeAlertKind.unknown);
      expect(d.repair, isNull);
      expect(ExchangeAlerts.fromApi(_json(_alerts(rows: [_alertRow(3, kind: 'x')])))!.alerts.single.id, 3);
    });

    test('a refusal of a report or of the management: the login prompt, another account', () async {
      await expectLater(
        _Forum(
          (_, _) => {..._message('hhmsg_alert_not_found', '无权查看或提醒不存在。'), 'login': 1, 'uid': 0},
        ).repository().alert(2),
        throwsA(isA<ExchangeLoginRequired>()),
      );
      await expectLater(
        _Forum((_, _) => _message('hhmsg_staff_denied', '无权进入分流管理。', uid: 1001)).repository().staff(),
        throwsA(isA<IdentityChangedException>()),
      );
      await expectLater(
        _Forum((_, _) => _message('hhmsg_alert_not_found', '无权查看或提醒不存在。', uid: 1001)).repository().alert(2),
        throwsA(isA<IdentityChangedException>()),
      );
    });

    test("a report that is none of the account's: the forum's words and key", () async {
      await expectLater(
        _Forum(
          (_, _) => _message('hhmsg_alert_not_found', '无权查看或提醒不存在。'),
        ).repository().alert(99),
        throwsA(
          isA<ExchangeMessageNotFound>()
              .having((e) => e.message, 'message', '无权查看或提醒不存在。')
              .having((e) => e.key, 'key', 'hhmsg_alert_not_found'),
        ),
      );
    });

    test("the moderators' management: the tab asked, the rows, the forms of the tab only", () async {
      final forum = _Forum((_, query) => _staff(mode: query['mode']!, sort: query['sort']!));
      final p = await forum.repository().staff();
      expect(forum.asked.single.$1, 'hhstaff');
      expect(forum.asked.single.$2, {'mode': 'pending', 'sort': 'oldest'});
      expect(p.tabs, const ExchangeStaffTabs(pending: 3, invalid: 1));
      expect(p.tabs.total, 4);
      final row = p.mirrors.single;
      expect((row.id, row.days, row.overdue, row.canConfirm, row.canRevoke), (40, 8, true, true, false));
      expect(exchangeRewardsText(row.rewards), '10 天使币');
      expect(p.confirm!.body(40), {
        'formhash': 'XXXXXXXX',
        'operation': 'confirm',
        'hhmanage_submit': '1',
        'mirrorid': '40',
      });
      expect(p.cancel!.reasons.reasons.map((r) => r.value), ['earlier', 'invalid']);
      expect(p.cancel!.body(40, 'invalid'), {
        'formhash': 'XXXXXXXX',
        'operation': 'cancel',
        'hhmanage_submit': '1',
        'mirrorid': '40',
        'reason': 'invalid',
      });
      expect(p.revoke, isNull);
      final inv = await forum.repository().staff(
        mode: ExchangeStaffMode.invalid,
        sort: ExchangeStaffSort.newest,
        page: 2,
      );
      expect(forum.asked.last.$2, {'mode': 'invalid', 'sort': 'newest', 'page': '2'});
      expect(inv.sort, ExchangeStaffSort.newest);
      expect((inv.confirm, inv.cancel), (null, null));
      expect(inv.revoke!.body(40)['operation'], 'revoke');
      expect(inv.mirrors.single.reports, 2);
    });

    test('a form of another tab or operation is never taken; an answer of another tab is none', () {
      ExchangeStaffPage page(Map<String, Object?> forms, {String mode = 'pending'}) => ExchangeStaffPage.fromApi(
        _json(_staff(mode: mode, forms: forms)),
        mode: mode == 'pending' ? ExchangeStaffMode.pending : ExchangeStaffMode.invalid,
      )!;
      final pendingForms = _staffForms('pending');
      final invalidForms = _staffForms('invalid');
      // Swapped: the revoke form where the confirmation goes, the confirmation's on the invalid tab.
      expect(page({...pendingForms, 'confirm': invalidForms['revoke']}).confirm, isNull);
      expect(page({...pendingForms, 'revoke': invalidForms['revoke']}).revoke, isNull);
      expect(page({...invalidForms, 'revoke': pendingForms['confirm']}, mode: 'invalid').revoke, isNull);
      expect(page({...invalidForms, 'confirm': pendingForms['confirm']}, mode: 'invalid').confirm, isNull);
      final otherOp = {
        ...?(pendingForms['confirm'] as Map<String, Object?>?),
        'fields': {'formhash': 'XXXXXXXX', 'operation': 'revoke', 'hhmanage_submit': '1'},
      };
      expect(page({...pendingForms, 'confirm': otherOp}).confirm, isNull);
      final noField = {...?(pendingForms['confirm'] as Map<String, Object?>?), 'mirror_field': ''};
      expect(page({...pendingForms, 'confirm': noField}).confirm, isNull);
      final cancelNoReason = {...?(pendingForms['cancel'] as Map<String, Object?>?), 'reasons': <Object?>[]};
      expect(page({...pendingForms, 'cancel': cancelNoReason}).cancel, isNull);
      expect(
        ExchangeStaffPage.fromApi(_json(_staff(mode: 'invalid')), mode: ExchangeStaffMode.pending),
        isNull,
        reason: 'another tab answered',
      );
    });

    test('the management refused: the forum words and key', () async {
      await expectLater(
        _Forum((_, _) => _message('hhmsg_staff_denied', '无权进入分流管理。')).repository().staff(),
        throwsA(isA<ExchangeMessageNotFound>().having((e) => e.key, 'key', 'hhmsg_staff_denied')),
      );
    });

    test("the list's staff: an object, null, or an older answer without it", () {
      expect(ExchangeMessageList.fromApi(_json(_list()))!.staff, const ExchangeStaffTabs(pending: 2, invalid: 1));
      expect(ExchangeMessageList.fromApi(_json(_list(staff: null)))!.staff, isNull);
      expect(ExchangeMessageList.fromApi(_json(_list(tools: false)))!.staff, isNull, reason: 'plugin 4.4.0');
      expect(ExchangeMessageList.fromApi(_json(_list(staff: 'x')))!.staff, isNull);
      expect(ExchangeCounts.fromApi(_counts)!.total, 10);
    });

    test('the badge of the entry is the four counts added up, of the account it was told for', () {
      ExchangeCountsStore.note(_uid, ExchangeCounts.fromApi(_counts));
      expect(ExchangeCountsStore.totalOf(_uid), 10);
      expect(ExchangeCountsStore.unreadOf(_uid), 1);
      expect(ExchangeCountsStore.totalOf(1001), 0);
      expect(ExchangeCountsStore.totalOf(null), 0);
    });

    test("the thread page's block: the mirrors and history only with the tools", () {
      final exchange = _exchange(mirrors: _threadMirrors(more: 1), history: 1);
      final without = ThreadExchange.fromApi(exchange)!;
      expect((without.mirrors, without.history), (null, false));
      final tools = ThreadExchange.fromApi(exchange, tools: true)!;
      expect(tools.history, isTrue);
      final m = tools.mirrors!;
      expect(m.totals, const ExchangeMirrorTotals(approved: 2, rejected: 1, pending: 1));
      expect(m.items.map((i) => (i.id, i.status, i.provider.name)), [
        (12, ExchangeMirrorStatus.pending, 'Bob'),
        (11, ExchangeMirrorStatus.confirmed, ''),
      ]);
      expect((m.more, m.author, m.manage), (true, true, true));
      expect(ThreadExchange.fromApi(exchange, tools: true), tools, reason: 'compared by value');
      // Plugin 4.4.0 (the summary only): no rows, nothing allowed.
      final older = ThreadExchange.fromApi(
        _exchange(mirrors: {'approved': 1, 'rejected': 0, 'pending': 2}),
        tools: true,
      )!.mirrors!;
      expect(older.items, isEmpty);
      expect((older.more, older.author, older.manage), (false, false, false));
      expect(ThreadExchange.fromApi(_exchange(mirrors: 'x'), tools: true)!.mirrors, isNull);
    });

    test("the thread's first floor: the tools card with the tools, nothing without", () {
      Post first() => threadPageFromApi(
        threadApiAnswerOf(_thread(_exchange(mirrors: _threadMirrors(), history: 1)))!,
        1,
      ).postList.first;
      expect(first().locked.where((l) => l.isValid()), isEmpty, reason: 'plugin 4.4.0: the web page as before');
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status());
      final tools = first().locked.where((l) => l.isValid()).single;
      expect(tools.lockedWithExchangeTools, isTrue);
      expect(tools.lockedWithPurchase || tools.lockedWithExchanged, isFalse);
      expect(tools.exchangeMirrors!.items, hasLength(2));
      expect(tools.exchangeHistory, isTrue);
      expect(tools.tid, isNotNull);
      // Neither mirrors nor history: no card.
      final none = threadPageFromApi(threadApiAnswerOf(_thread(_exchange()))!, 1).postList.first;
      expect(none.locked, isEmpty);
    });

    test('the history: its versions, the one chosen and its text; asked as the thread page with hhhistory', () async {
      final forum = _Forum((_, _) => {}, page: (_) => _history());
      final h = await forum.repository().history(9);
      expect(forum.pages.single, '$baseUrl/forum.php?mod=viewthread&tid=9&hhhistory=1');
      expect(h.versions.map((v) => (v.id, v.kind)), [
        (3, ExchangeHistoryKind.observed),
        (2, ExchangeHistoryKind.edit),
        (1, ExchangeHistoryKind.legacy),
      ]);
      expect(h.versions.first.editor.name, '', reason: 'collected by the forum');
      expect(h.current, 3);
      expect(h.selected!.id, 3);
      expect(h.message, '[b]Version 3[/b]\n[url]https://example.com/3[/url]');
      await forum.repository().history(9, version: 2, page: 2);
      expect(forum.pages.last, '$baseUrl/forum.php?mod=viewthread&tid=9&hhhistory=1&hhversion=2&page=2');
      final none = ExchangeHistory.fromApi(_json({..._history(), 'selected': null, 'versions': <Object?>[]}));
      expect(none.selected, isNull);
      expect(none.message, '');
      expect(none.versions, isEmpty);
    });

    test('the history refused, the thread page instead, the login prompt, another account', () async {
      for (final (key, message) in [
        ('hhmsg_history_denied', '仅本板块有编辑权限的管理人员可以查看历史版本。'),
        ('hhmsg_unavailable', '互换内容历史版本尚未完成安装，请联系管理员在后台执行插件升级。'),
        ('hhmsg_history_version_not_found', '版本不存在或不属于本主题。'),
      ]) {
        await expectLater(
          _Forum((_, _) => {}, page: (_) => _message(key, message)).repository().history(9),
          throwsA(
            isA<ExchangeMessageNotFound>().having((e) => e.key, 'key', key).having((e) => e.message, 'm', message),
          ),
        );
      }
      await expectLater(
        _Forum(
          (_, _) => {},
          page: (_) => {'ok': 1, 'uid': _uid, 'type': 'thread', 'schema': 82},
        ).repository().history(9),
        throwsA(isA<ExchangeNotAnswered>()),
      );
      await expectLater(
        _Forum((_, _) => {}, page: (_) => '<html>web page</html>').repository().history(9),
        throwsA(isA<ExchangeNotAnswered>()),
      );
      // The exchange plugin failed on its side: a failed load, not a page without the history.
      await expectLater(
        _Forum((_, _) => {}, page: (_) => {'ok': 0, 'error': 'unknown'}).repository().history(9),
        throwsA(isA<ExchangePageFailed>()),
      );
      await expectLater(
        _Forum((_, _) => {}, page: (_) => {..._message('', '请先登录'), 'login': 1, 'uid': 0}).repository().history(9),
        throwsA(isA<ExchangeLoginRequired>()),
      );
      await expectLater(
        _Forum((_, _) => {}, page: (_) => _history(uid: 1001)).repository().history(9),
        throwsA(isA<IdentityChangedException>()),
      );
    });
  });

  group('forms', () {
    test("the exchange plugin's page of this forum, with the tools' parameters only as they are", () {
      for (final good in [
        '$_page&hhalerts=1&hhalert=2',
        '$_page&hhmanage=pending&hhsort=oldest',
        '$_page&hhmanage=invalid&hhsort=newest',
        '$_page&hhmanage=invalid',
      ]) {
        expect(exchangeFormUri(good), isNotNull, reason: good);
      }
      for (final bad in [
        '$_page&hhmanage=delete',
        '$_page&hhmanage=pending&hhsort=random',
        '$_page&hhalerts=1&hhalert=abc',
        '$_page&hhalerts=yes',
        '$_page&hhmanage=pending&hhmanage=invalid',
        '$_page&hhmanage=pending&operation=revoke',
        'https://evil.example.com/$_page&hhmanage=pending',
      ]) {
        expect(exchangeFormUri(bad), isNull, reason: bad);
      }
    });
  });

  group('writes', () {
    test('the repair of a report: its page, the corrected values trimmed, its success key', () async {
      final forum = _Forum((_, _) => {}, post: (_, _) => _result('hhmsg_alert_repaired'));
      final repair = ExchangeAlertDetail.fromApi(_json(_alert()))!.repair!;
      final outcome = await forum.repository().repairAlert(
        _uid,
        repair,
        url: ' https://example.com/new ',
        note: ' new ',
      );
      expect(outcome, isA<ExchangeWriteDone>());
      expect(forum.posted.single.$1, '$baseUrl/$_page&hhalerts=1&hhalert=2');
      expect(forum.posted.single.$2['url'], 'https://example.com/new');
      expect(forum.posted.single.$2['note'], 'new');
      forum.post = (_, _) => _result('hhmsg_mirror_confirmed');
      expect(await forum.repository().repairAlert(_uid, repair), isA<ExchangeWriteRefused>());
    });

    test("the moderators' writes: the row's id, the reason, each its success key", () async {
      final forum = _Forum((_, _) => {});
      final pending = ExchangeStaffPage.fromApi(_json(_staff()), mode: ExchangeStaffMode.pending)!;
      final invalid = ExchangeStaffPage.fromApi(_json(_staff(mode: 'invalid')), mode: ExchangeStaffMode.invalid)!;
      forum.post = (_, _) => _result('hhmsg_mirror_confirmed');
      expect(await forum.repository().staffConfirm(_uid, pending.confirm!, 40), isA<ExchangeWriteDone>());
      expect(forum.posted.last.$1, '$baseUrl/$_page&hhmanage=pending&hhsort=oldest');
      expect(forum.posted.last.$2['mirrorid'], '40');
      forum.post = (_, _) => _result('hhmsg_mirror_cancelled');
      expect(await forum.repository().staffCancel(_uid, pending.cancel!, 40, 'earlier'), isA<ExchangeWriteDone>());
      expect(forum.posted.last.$2['reason'], 'earlier');
      expect(forum.posted.last.$2['operation'], 'cancel');
      forum.post = (_, _) => _result('hhmsg_mirror_revoked');
      expect(await forum.repository().staffRevoke(_uid, invalid.revoke!, 40), isA<ExchangeWriteDone>());
      expect(forum.posted.last.$1, '$baseUrl/$_page&hhmanage=invalid&hhsort=oldest');
      // Another write's success is no success of this one.
      forum.post = (_, _) => _result('hhmsg_mirror_confirmed');
      expect(await forum.repository().staffRevoke(_uid, invalid.revoke!, 40), isA<ExchangeWriteRefused>());
    });

    test("every refusal of the tools in the app's words", () {
      final tr = t.exchangeMessage;
      final words = {
        'hhmsg_alert_not_found': tr.outcome.alertNotFound,
        'hhmsg_alert_mirror_gone': tr.outcome.alertMirrorGone,
        'hhmsg_no_permission': tr.outcome.noPermission,
        'hhmsg_retry': tr.outcome.retry,
        'hhmsg_staff_denied': tr.outcome.staffDenied,
        'hhmsg_unavailable': tr.outcome.unavailable,
        'hhmsg_invalid_operation': tr.outcome.invalidOperation,
        'hhmsg_revoke_not_confirmed': tr.outcome.revokeNotConfirmed,
        'hhmsg_revoke_too_early': tr.outcome.revokeTooEarly,
        'hhmsg_revoke_log_mismatch': tr.outcome.revokeLogMismatch,
        'hhmsg_form_expired': tr.outcome.formExpired,
        'hhmsg_mirror_url_invalid': tr.mirrorUrlInvalid,
        'hhmsg_mirror_note_too_long': tr.tooLong,
      };
      for (final MapEntry(:key, :value) in words.entries) {
        final text = exchangeRefusalText(
          tr,
          t.general.needLogin,
          ExchangeWriteRefused(key: key, message: 'FORUM WORDS', login: false),
        );
        expect(text, value, reason: key);
        expect(text, isNot('FORUM WORDS'), reason: key);
      }
      for (final words in [tr.outcome.repaired, tr.outcome.revoked]) {
        expect(words, isNotEmpty);
      }
    });

    test('not known: told from the page read again', () {
      ExchangeAlertDetail detail({int resolved = 1, String url = 'https://example.com/new', String note = 'n'}) =>
          ExchangeAlertDetail.fromApi(_json(_alert(resolved: resolved, url: url, note: note)))!;
      expect(exchangeAlertRepaired(detail(), url: ' https://example.com/new', note: 'n '), isTrue);
      expect(exchangeAlertRepaired(detail(resolved: 0), url: 'https://example.com/new', note: 'n'), isFalse);
      expect(exchangeAlertRepaired(detail(), url: 'https://example.com/other', note: 'n'), isFalse);
      expect(exchangeAlertRepaired(detail(), url: 'https://example.com/new', note: 'm'), isFalse);
      expect(exchangeAlertRepaired(null, url: 'x', note: 'y'), isNull);
      // Both sides trimmed (the exchange plugin keeps them trimmed; an answer with spaces still matches).
      expect(
        exchangeAlertRepaired(
          detail(url: ' https://example.com/new ', note: ' n '),
          url: 'https://example.com/new ',
          note: 'n',
        ),
        isTrue,
      );
      final original = ExchangeAlertDetail.fromApi(_json(_alert(id: 1, kind: 'original', resolved: 1)))!;
      expect(exchangeAlertRepaired(original), isTrue);
      final page = ExchangeStaffPage.fromApi(_json(_staff()), mode: ExchangeStaffMode.pending);
      expect(exchangeStaffRowGone(page, 40), isFalse);
      expect(exchangeStaffRowGone(page, 41), isTrue);
      expect(exchangeStaffRowGone(null, 40), isNull);
    });

    test('another account: nothing sent once the account changed, its answer dropped', () async {
      final forum = _Forum((_, _) => {}, post: (_, _) => _result('hhmsg_mirror_revoked', uid: 1001));
      final invalid = ExchangeStaffPage.fromApi(_json(_staff(mode: 'invalid')), mode: ExchangeStaffMode.invalid)!;
      await expectLater(
        forum.repository().staffRevoke(_uid, invalid.revoke!, 40),
        throwsA(isA<IdentityChangedException>()),
      );
      forum.posted.clear();
      await expectLater(
        forum.repository(uid: () => 1001).staffRevoke(_uid, invalid.revoke!, 40),
        throwsA(isA<IdentityChangedException>()),
      );
      expect(forum.posted, isEmpty);
    });
  });

  group('cubits', () {
    ExchangePagedCubit<ExchangeAlerts, ExchangeAlertSummary> alertsCubit(ExchangeMessageRepository r) =>
        ExchangePagedCubit(
          fetch: (page) => r.alerts(page: page),
          rowsOf: (a) => a.alerts,
          pageOf: (a) => a.page,
          hasMoreOf: (a) => a.hasMore,
          idOf: (x) => x.id,
        );

    test('pages: the first, the next without a row seen before, a refresh that failed keeps them', () async {
      var fail = false;
      final forum = _Forum((_, query) {
        if (fail) throw const ExchangeNoAnswer();
        return query['page'] == '2'
            ? _alerts(
                page: 2,
                pages: 2,
                rows: [
                  _alertRow(1, kind: 'original'),
                  _alertRow(0 + 7),
                ],
              )
            : _alerts(pages: 2);
      });
      final cubit = alertsCubit(forum.repository());
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.status, ExchangeLoadStatus.success);
      expect(cubit.state.rows.map((r) => r.id), [2, 1]);
      expect(cubit.state.firstPageRows, 2);
      expect(cubit.state.hasMore, isTrue);
      await cubit.loadMore();
      expect(cubit.state.rows.map((r) => r.id), [2, 1, 7]);
      expect(cubit.state.firstPageRows, 2);
      expect(cubit.state.hasMore, isFalse);
      fail = true;
      await cubit.load();
      expect(cubit.state.status, ExchangeLoadStatus.success);
      expect(cubit.state.rows, hasLength(3));
      expect(cubit.state.failure, isNotNull);
    });

    test('another account: the rows dropped, refreshing or reading again', () async {
      var uid = _uid;
      final forum = _Forum((_, _) => _alerts());
      final cubit = alertsCubit(forum.repository(uid: () => uid));
      addTearDown(cubit.close);
      await cubit.load();
      uid = 1001;
      await cubit.load();
      expect(cubit.state.status, ExchangeLoadStatus.failure);
      expect(cubit.state.rows, isEmpty);
      expect(cubit.state.failure!.kind, LoadFailureKind.accountChanged);
      uid = _uid;
      await cubit.load(fresh: true);
      uid = 1001;
      expect(await cubit.reread(), isNull);
      expect(cubit.state.rows, isEmpty);
    });

    test('refused, not answered, the login prompt', () async {
      final denied = ExchangePagedCubit<ExchangeStaffPage, ExchangeStaffMirror>(
        fetch: (page) => _Forum((_, _) => _message('hhmsg_staff_denied', '无权进入分流管理。')).repository().staff(),
        rowsOf: (a) => a.mirrors,
        pageOf: (a) => a.page,
        hasMoreOf: (a) => a.hasMore,
        idOf: (r) => r.id,
      );
      addTearDown(denied.close);
      await denied.load();
      expect(denied.state.status, ExchangeLoadStatus.notFound);
      expect(denied.state.notFoundKey, 'hhmsg_staff_denied');
      final web = alertsCubit(_Forum((_, _) => {..._alerts(), 'supported': 0}).repository());
      addTearDown(web.close);
      await web.load();
      expect(web.state.status, ExchangeLoadStatus.web);
      final login = alertsCubit(_Forum((_, _) => {'ok': 0, 'error': 'login'}).repository());
      addTearDown(login.close);
      await login.load();
      expect(login.state.status, ExchangeLoadStatus.needLogin);
    });

    test('a page read at once: loaded, read again, another account drops it', () async {
      var uid = _uid;
      final forum = _Forum((_, query) => _alert(id: int.parse(query['hhalert']!)));
      final repository = forum.repository(uid: () => uid);
      final cubit = ExchangeViewCubit<ExchangeAlertDetail>(() => repository.alert(2));
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.value!.alert.id, 2);
      expect((await cubit.refresh())!.alert.id, 2);
      uid = 1001;
      expect(await cubit.refresh(), isNull);
      expect(cubit.state.status, ExchangeLoadStatus.failure);
      expect(cubit.state.value, isNull);
    });

    test('the history: a version chosen, one that failed keeps the shown, more versions, another account', () async {
      var uid = _uid;
      Object? failWith;
      final forum = _Forum(
        (_, _) => {},
        page: (url) {
          if (failWith != null) return failWith;
          final version = RegExp(r'hhversion=(\d+)').firstMatch(url)?.group(1);
          final page = url.contains('&page=2') ? 2 : 1;
          return _history(selected: int.parse(version ?? '3'), page: page, pages: 2);
        },
      );
      final cubit = ExchangeHistoryCubit(forum.repository(uid: () => uid), 9);
      addTearDown(cubit.close);
      await cubit.load();
      expect(cubit.state.history!.selected!.id, 3);
      expect(cubit.state.versions, hasLength(3));
      await cubit.select(2);
      expect(cubit.state.history!.selected!.id, 2);
      expect(cubit.state.history!.message, contains('Version 2'));
      expect(cubit.state.versions, hasLength(3), reason: 'the versions loaded stay');
      await cubit.select(2);
      expect(forum.pages, hasLength(2), reason: 'the version shown is not asked again');
      await cubit.loadMore();
      expect(cubit.state.versions.map((v) => v.id), [3, 2, 1, 5]);
      expect(forum.pages.last, contains('hhversion=2&page=2'), reason: 'the version shown stays');
      failWith = _message('hhmsg_history_version_not_found', '版本不存在或不属于本主题。');
      await cubit.select(1);
      expect(cubit.state.status, ExchangeLoadStatus.success);
      expect(cubit.state.history!.selected!.id, 2);
      expect(cubit.state.failure!.message, '版本不存在或不属于本主题。');
      expect(cubit.state.selecting, isNull);
      failWith = {'ok': 0, 'error': 'unknown'};
      await cubit.select(1);
      expect(cubit.state.history!.selected!.id, 2, reason: 'what is shown stays');
      expect(cubit.state.failure!.kind, LoadFailureKind.unknown);
      final failed = ExchangeHistoryCubit(forum.repository(), 9);
      addTearDown(failed.close);
      await failed.load();
      expect(failed.state.status, ExchangeLoadStatus.failure, reason: 'retried, not the web page');
      expect(failed.state.failure!.kind, LoadFailureKind.unknown);
      failWith = null;
      uid = 1001;
      await cubit.select(3);
      expect(cubit.state.status, ExchangeLoadStatus.failure);
      expect(cubit.state.history, isNull);
    });
  });

  group('links', () {
    test("the tools open the app's pages; anything else stays a web page", () {
      expect('$baseUrl/$_page&hhmine=1'.parseUrlToRoute()?.screenPath, ScreenPaths.exchangeMyMirrors);
      expect('$_page&hhmine=1&page=2'.parseUrlToRoute()?.screenPath, ScreenPaths.exchangeMyMirrors);
      expect('$_page&hhrank=1'.parseUrlToRoute()?.screenPath, ScreenPaths.exchangeRanking);
      expect('$_page&hhalerts=1'.parseUrlToRoute()?.screenPath, ScreenPaths.exchangeAlerts);
      final one = '$_page&hhalerts=1&hhalert=5'.parseUrlToRoute();
      expect(one?.screenPath, ScreenPaths.exchangeAlertDetail);
      expect(one?.pathParameters, {'hhalert': '5'});
      expect('$_page&hhalerts=1&hhalert=abc'.parseUrlToRoute(), isNull, reason: 'not a number');
      final staff = '$_page&hhmanage=invalid&hhsort=newest'.parseUrlToRoute();
      expect(staff?.screenPath, ScreenPaths.exchangeStaff);
      expect(staff?.queryParameters, {'mode': 'invalid'});
      expect('$_page&hhmanage=1'.parseUrlToRoute(), isNull);
      expect('$_page&hhmine=1&action=delete'.parseUrlToRoute(), isNull);
      final history = 'forum.php?mod=viewthread&tid=9&hhhistory=1&hhversion=2'.parseUrlToRoute();
      expect(history?.screenPath, ScreenPaths.exchangeHistory);
      expect(history?.pathParameters, {'tid': '9'});
      expect('forum.php?mod=viewthread&tid=abc&hhhistory=1'.parseUrlToRoute(), isNull);
      expect(
        'forum.php?mod=viewthread&tid=9&hhhistory=1&extra=page%3D1'.parseUrlToRoute()?.screenPath,
        ScreenPaths.threadV1,
        reason: 'a thread page with anything else is the thread',
      );
      expect('forum.php?mod=viewthread&tid=9'.parseUrlToRoute()?.screenPath, ScreenPaths.threadV1);
      expect(exchangeAlertsWebUrl(5), '$baseUrl/$_page&hhalerts=1&hhalert=5');
      expect(exchangeStaffWebUrl(ExchangeStaffMode.invalid), '$baseUrl/$_page&hhmanage=invalid');
      expect(exchangeHistoryWebUrl(9), '$baseUrl/forum.php?mod=viewthread&tid=9&hhhistory=1');
    });
  });

  group('pages', () {
    // The app's snack bars go through its messenger ([snackbarKey]).
    Widget app(Widget child) => TranslationProvider(
      child: MaterialApp(scaffoldMessengerKey: snackbarKey, home: child),
    );

    group('the exchange messages list', () {
      // The badges are of the account logged in.
      setUp(() => settings.setValue(SettingsKeys.loginUid, _uid));
      tearDown(() => settings.setValue(SettingsKeys.loginUid, 0));

      /// Open the menu of the bar, and close it again after [check].
      Future<void> inMenu(WidgetTester tester, void Function() check) async {
        await tester.tap(find.byKey(const ValueKey('exchange-open-more')));
        await tester.pumpAndSettle();
        check();
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
      }

      testWidgets('the entries of the tools only where the plugin has them', (tester) async {
        TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status(tools: null));
        await tester.pumpWidget(app(ExchangeMessageListPage(repository: _Forum((_, _) => _list()).repository())));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('exchange-open-mirrors')), findsOneWidget);
        for (final key in ['exchange-open-alerts', 'exchange-open-staff']) {
          expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
        }
        await inMenu(tester, () {
          expect(find.byKey(const ValueKey('exchange-open-web')), findsOneWidget);
          expect(find.byKey(const ValueKey('exchange-open-my-mirrors')), findsNothing);
          expect(find.byKey(const ValueKey('exchange-open-ranking')), findsNothing);
        });
        TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status());
        await tester.pumpWidget(
          app(ExchangeMessageListPage(key: UniqueKey(), repository: _Forum((_, _) => _list()).repository())),
        );
        await tester.pumpAndSettle();
        for (final key in ['exchange-open-alerts', 'exchange-open-staff']) {
          expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
        }
        // Without a number: in the menu, as text.
        expect(find.byKey(const ValueKey('exchange-open-my-mirrors')), findsNothing);
        await inMenu(tester, () {
          for (final (key, text) in [
            ('exchange-open-my-mirrors', _tr.myMirrors.title),
            ('exchange-open-ranking', _tr.ranking.title),
            ('exchange-open-web', t.general.openInBrowser),
          ]) {
            expect(find.descendant(of: find.byKey(ValueKey(key)), matching: find.text(text)), findsOneWidget);
          }
        });
        expect(
          find.descendant(of: find.byKey(const ValueKey('exchange-open-alerts')), matching: find.text('3')),
          findsOneWidget,
          reason: 'the reports waiting',
        );
        expect(
          find.descendant(of: find.byKey(const ValueKey('exchange-open-staff')), matching: find.text('3')),
          findsOneWidget,
          reason: 'both tabs of the management',
        );
        // An account that manages no forum's mirrors.
        await tester.pumpWidget(
          app(ExchangeMessageListPage(key: UniqueKey(), repository: _Forum((_, _) => _list(staff: null)).repository())),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('exchange-open-staff')), findsNothing);
        expect(find.byKey(const ValueKey('exchange-open-alerts')), findsOneWidget);
      });

      testWidgets('a moderator on a phone, the page pushed: the title shown whole', (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status());
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          TranslationProvider(
            // The app's own theme: its bar title is 20, bold.
            child: MaterialApp(
              navigatorKey: navigator,
              theme: AppTheme.makeLight(_FakeContext(), seedColor: null, fontFamily: ''),
              home: const Text('HOME'),
            ),
          ),
        );
        unawaited(
          navigator.currentState!.push(
            MaterialPageRoute<void>(
              builder: (_) => ExchangeMessageListPage(repository: _Forum((_, _) => _list()).repository()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BackButton), findsOneWidget);
        expect(find.byKey(const ValueKey('exchange-open-staff')), findsOneWidget);
        final title = tester.renderObject<RenderParagraph>(find.text(_tr.title));
        expect(title.didExceedMaxLines, isFalse);
        expect(title.size.width, title.getMaxIntrinsicWidth(double.infinity), reason: 'not cut');
      });
    });

    testWidgets("the account's mirrors: the totals above, the rows, the thread gone", (tester) async {
      await tester.pumpWidget(app(ExchangeMyMirrorsPage(repository: _Forum((_, _) => _myMirrors()).repository())));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const ValueKey('exchange-my-total-approved'))).data, '4');
      expect(tester.widget<Text>(find.byKey(const ValueKey('exchange-my-total-rejected'))).data, '1');
      expect(tester.widget<Text>(find.byKey(const ValueKey('exchange-my-total-pending'))).data, '2');
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('exchange-my-mirror-status-31'))).data,
        _tr.mirrorStatus.pending,
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('exchange-my-mirror-status-30'))).data,
        _tr.mirrorStatus.revoked,
      );
      expect(find.byKey(const ValueKey('exchange-my-mirror-url-31')), findsOneWidget);
      expect(find.byKey(const ValueKey('exchange-my-mirror-url-30')), findsNothing, reason: 'no link');
      expect(find.text(_tr.threadFallback(tid: '50030')), findsOneWidget);
      expect(find.text('分流失效超过 7 天未修正'), findsOneWidget);
    });

    testWidgets("the account's mirrors: none, and a plugin that does not answer them", (tester) async {
      await tester.pumpWidget(
        app(ExchangeMyMirrorsPage(repository: _Forum((_, _) => _myMirrors(rows: [])).repository())),
      );
      await tester.pumpAndSettle();
      expect(find.text(_tr.myMirrors.empty), findsOneWidget);
      await tester.pumpWidget(
        app(
          ExchangeMyMirrorsPage(key: UniqueKey(), repository: _Forum((_, _) => _myMirrors(supported: 0)).repository()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(t.general.openInBrowser), findsOneWidget);
    });

    testWidgets('the rankings: three boards', (tester) async {
      await tester.pumpWidget(app(ExchangeRankingPage(repository: _Forum((_, _) => _ranking()).repository())));
      await tester.pumpAndSettle();
      expect(find.text(_tr.ranking.providers), findsOneWidget);
      expect(find.byKey(const ValueKey('exchange-rank-providers-1001')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('exchange-rank-providers-pending-1001'))).data,
        '${_tr.mirrorStatus.pending} 2',
      );
      expect(find.byKey(const ValueKey('exchange-rank-providers-pending-1002')), findsNothing, reason: 'none waiting');
      await tester.tap(find.text(_tr.ranking.authors));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exchange-rank-authors-1003')), findsOneWidget);
      await tester.tap(find.text(_tr.ranking.invalid));
      await tester.pumpAndSettle();
      expect(find.text(_tr.ranking.empty), findsOneWidget);
    });

    testWidgets('the reports received: pending first, handled told apart', (tester) async {
      await tester.pumpWidget(app(ExchangeAlertListPage(repository: _Forum((_, _) => _alerts()).repository())));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const ValueKey('exchange-alert-status-2'))).data, _tr.alerts.pending);
      expect(tester.widget<Text>(find.byKey(const ValueKey('exchange-alert-status-1'))).data, _tr.alerts.resolved);
    });

    testWidgets("a report of the account's mirror: corrected after the form is checked, the report read again", (
      tester,
    ) async {
      var repaired = false;
      final forum = _Forum(
        (_, _) => repaired ? _alert(resolved: 1, url: 'https://example.com/new', note: 'code 9') : _alert(),
        post: (_, _) {
          repaired = true;
          return _result('hhmsg_alert_repaired');
        },
      );
      await tester.pumpWidget(app(ExchangeAlertDetailPage(id: 2, repository: forum.repository())));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exchange-alert-url')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exchange-alert-repair')));
      await tester.pumpAndSettle();
      expect(find.text('https://example.com/old'), findsWidgets, reason: 'prefilled');
      await tester.enterText(find.byKey(const ValueKey('exchange-repair-url-field')), 'not a link');
      await tester.tap(find.byKey(const ValueKey('exchange-repair-send')));
      await tester.pumpAndSettle();
      expect(find.text(_tr.mirrorUrlInvalid), findsOneWidget);
      expect(forum.posted, isEmpty);
      await tester.enterText(find.byKey(const ValueKey('exchange-repair-url-field')), 'https://example.com/new');
      await tester.enterText(find.byKey(const ValueKey('exchange-repair-note-field')), 'code 9');
      await tester.tap(find.byKey(const ValueKey('exchange-repair-send')));
      await tester.pumpAndSettle();
      expect(forum.posted.single.$2, {
        'formhash': 'XXXXXXXX',
        'alertid': '2',
        'hhalert_repair': '1',
        'url': 'https://example.com/new',
        'note': 'code 9',
      });
      expect(find.text(_tr.outcome.repaired), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const ValueKey('exchange-alert-state'))).data, _tr.alerts.resolved);
    });

    testWidgets('a report of the content: marked repaired; an answer telling nothing told from the report', (
      tester,
    ) async {
      var repaired = false;
      final forum = _Forum(
        (_, _) => _alert(id: 1, kind: 'original', resolved: repaired ? 1 : 0),
        post: (_, _) {
          repaired = true;
          return _result('hhmsg_unknown', ok: 0);
        },
      );
      await tester.pumpWidget(app(ExchangeAlertDetailPage(id: 1, repository: forum.repository())));
      await tester.pumpAndSettle();
      expect(find.text(_tr.alerts.markRepaired), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exchange-alert-repair')));
      await tester.pumpAndSettle();
      expect(forum.posted.single.$2, {'formhash': 'XXXXXXXX', 'alertid': '1', 'hhalert_repair': '1'});
      expect(forum.posted, hasLength(1), reason: 'never sent again');
      expect(find.text(_tr.outcome.repaired), findsOneWidget);
    });

    testWidgets('a report handled: the content not marked again, a mirror still corrected', (tester) async {
      await tester.pumpWidget(
        app(
          ExchangeAlertDetailPage(
            id: 1,
            repository: _Forum((_, _) => _alert(id: 1, kind: 'original', resolved: 1)).repository(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const ValueKey('exchange-alert-state'))).data, _tr.alerts.resolved);
      expect(find.byKey(const ValueKey('exchange-alert-repair')), findsNothing);
      await tester.pumpWidget(
        app(
          ExchangeAlertDetailPage(
            key: UniqueKey(),
            id: 2,
            repository: _Forum((_, _) => _alert(resolved: 1)).repository(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exchange-alert-repair')), findsOneWidget);
      expect(find.text(_tr.alerts.repairMirror), findsOneWidget);
    });

    testWidgets("a report none of the account's: the app's words", (tester) async {
      final forum = _Forum((_, _) => _message('hhmsg_alert_not_found', '无权查看或提醒不存在。'));
      await tester.pumpWidget(app(ExchangeAlertDetailPage(id: 9, repository: forum.repository())));
      await tester.pumpAndSettle();
      expect(find.text(_tr.outcome.alertNotFound), findsOneWidget);
    });

    group("the moderators' management", () {
      _Forum staffForum({Object? Function(String url, Map<String, String> data)? post, bool Function()? gone}) =>
          _Forum(
            (_, query) => _staff(
              mode: query['mode']!,
              sort: query['sort']!,
              rows: (gone?.call() ?? false) && query['mode'] == 'pending' ? [] : null,
            ),
            post: post,
          );

      testWidgets('the tabs with their counts, the rows, the order', (tester) async {
        final forum = staffForum();
        await tester.pumpWidget(app(ExchangeStaffManagePage(repository: forum.repository())));
        await tester.pumpAndSettle();
        expect(forum.asked.map((a) => a.$2['mode']), ['pending'], reason: 'the tab shown only');
        expect(find.text('${_tr.staff.pending} (3)'), findsOneWidget);
        expect(find.text('${_tr.staff.invalid} (1)'), findsOneWidget);
        expect(find.byKey(const ValueKey('exchange-staff-pending-40')), findsOneWidget);
        expect(find.byKey(const ValueKey('exchange-staff-confirm-40')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('exchange-staff-cancel-40')),
            matching: find.text(_tr.review.cancel),
          ),
          findsOneWidget,
          reason: "the review page's words",
        );
        expect(find.byKey(const ValueKey('exchange-staff-revoke-40')), findsNothing);
        expect(find.text(_tr.staff.days(days: '8')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('exchange-staff-sort')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(CheckedPopupMenuItem<ExchangeStaffSort>, _tr.staff.newest));
        await tester.pumpAndSettle();
        expect(forum.asked.last.$2, {'mode': 'pending', 'sort': 'newest'});
        await tester.tap(find.byKey(const ValueKey('exchange-staff-tab-invalid')));
        await tester.pumpAndSettle();
        expect(forum.asked.last.$2, {'mode': 'invalid', 'sort': 'newest'}, reason: 'read when first shown');
        expect(forum.asked, hasLength(3));
        expect(find.byKey(const ValueKey('exchange-staff-revoke-40')), findsOneWidget);
        expect(find.textContaining(_tr.staff.reports(count: '2')), findsOneWidget);
      });

      testWidgets('approved after the reward is shown; nothing before', (tester) async {
        var done = false;
        final forum = staffForum(
          gone: () => done,
          post: (_, _) {
            done = true;
            return _result('hhmsg_mirror_confirmed');
          },
        );
        await tester.pumpWidget(app(ExchangeStaffManagePage(repository: forum.repository())));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('exchange-staff-confirm-40')));
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        expect(find.descendant(of: dialog, matching: find.text(_tr.staff.confirmTitle)), findsOneWidget);
        expect(
          find.descendant(
            of: dialog,
            matching: find.text(_tr.review.providerReward(name: 'Bob', reward: '10 天使币')),
          ),
          findsOneWidget,
        );
        expect(forum.posted, isEmpty);
        await tester.tap(find.descendant(of: dialog, matching: find.text(_tr.staff.confirm)));
        await tester.pumpAndSettle();
        expect(forum.posted.single.$2['mirrorid'], '40');
        expect(forum.posted.single.$2['operation'], 'confirm');
        expect(find.text(_tr.outcome.confirmed), findsOneWidget);
        expect(find.byKey(const ValueKey('exchange-staff-pending-40')), findsNothing, reason: 'read again');
      });

      testWidgets('cancelled with a reason, the provider told', (tester) async {
        final forum = staffForum(post: (_, _) => _result('hhmsg_mirror_cancelled'));
        await tester.pumpWidget(app(ExchangeStaffManagePage(repository: forum.repository())));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('exchange-staff-cancel-40')));
        await tester.pumpAndSettle();
        expect(find.text(_tr.staff.cancelNotice(name: 'Bob')), findsOneWidget);
        final send = find.byKey(const ValueKey('exchange-cancel-send'));
        expect(tester.widget<FilledButton>(send).onPressed, isNull, reason: 'no reason chosen yet');
        await tester.tap(find.byKey(const ValueKey('exchange-cancel-reason-earlier')));
        await tester.pumpAndSettle();
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(forum.posted.single.$2['reason'], 'earlier');
        expect(find.text(_tr.outcome.cancelled), findsOneWidget);
      });

      testWidgets('revoked after the whole reward is said taken back; a result not known told from the tab', (
        tester,
      ) async {
        var done = false;
        final forum = _Forum(
          (_, query) => _staff(mode: query['mode']!, rows: done && query['mode'] == 'invalid' ? [] : null),
          post: (_, _) {
            done = true;
            return _result('hhmsg_unknown', ok: 0);
          },
        );
        await tester.pumpWidget(
          app(ExchangeStaffManagePage(mode: ExchangeStaffMode.invalid, repository: forum.repository())),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('exchange-staff-revoke-40')));
        await tester.pumpAndSettle();
        expect(find.text(_tr.staff.revokeNotice(name: 'Bob', reward: '10 天使币')), findsOneWidget);
        await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(_tr.staff.revoke)));
        await tester.pumpAndSettle();
        expect(forum.posted, hasLength(1), reason: 'never sent again');
        expect(forum.posted.single.$2['operation'], 'revoke');
        expect(find.text(_tr.outcome.revoked), findsOneWidget);
      });

      testWidgets('revoking a row whose reward is not known: the whole reward said, no amount', (tester) async {
        final forum = _Forum(
          (_, query) => _staff(
            mode: query['mode']!,
            rows: [
              {..._staffRow(40, mode: 'invalid'), 'rewards': <Object?>[], 'reward_error': '奖励快照损坏'},
            ],
          ),
        );
        await tester.pumpWidget(
          app(ExchangeStaffManagePage(mode: ExchangeStaffMode.invalid, repository: forum.repository())),
        );
        await tester.pumpAndSettle();
        expect(find.text('奖励快照损坏'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('exchange-staff-revoke-40')));
        await tester.pumpAndSettle();
        expect(find.text(_tr.staff.revokeNoticeAll(name: 'Bob')), findsOneWidget);
        await tester.tap(find.text(t.general.cancel));
        await tester.pumpAndSettle();
        expect(forum.posted, isEmpty);
      });

      testWidgets('a result not known and the row still there: not done', (tester) async {
        final forum = staffForum(post: (_, _) => _result('hhmsg_unknown', ok: 0));
        await tester.pumpWidget(app(ExchangeStaffManagePage(repository: forum.repository())));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('exchange-staff-confirm-40')));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(_tr.staff.confirm)));
        await tester.pumpAndSettle();
        expect(find.text(_tr.outcome.notDone), findsOneWidget);
      });

      testWidgets('the account changed during a write: no error left unhandled, the rows not kept', (tester) async {
        var uid = _uid;
        final forum = staffForum(
          post: (_, _) {
            uid = 1001;
            return _result('hhmsg_mirror_confirmed');
          },
        );
        await tester.pumpWidget(app(ExchangeStaffManagePage(repository: forum.repository(uid: () => uid))));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('exchange-staff-confirm-40')));
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(_tr.staff.confirm)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(_tr.outcome.failed), findsOneWidget);
        expect(find.byKey(const ValueKey('exchange-staff-pending-40')), findsNothing);
      });

      testWidgets("refused: the app's words", (tester) async {
        final forum = _Forum((_, _) => _message('hhmsg_staff_denied', '无权进入分流管理。'));
        await tester.pumpWidget(app(ExchangeStaffManagePage(repository: forum.repository())));
        await tester.pumpAndSettle();
        expect(find.text(_tr.outcome.staffDenied), findsNWidgets(1));
      });
    });

    testWidgets('the history: the version shown in monospace, another chosen, the text copied', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final forum = _Forum(
        (_, _) => {},
        page: (url) => _history(selected: int.parse(RegExp(r'hhversion=(\d+)').firstMatch(url)?.group(1) ?? '3')),
      );
      await tester.pumpWidget(app(ExchangeHistoryPage(tid: 9, repository: forum.repository())));
      await tester.pumpAndSettle();
      final text = tester.widget<SelectableText>(find.byKey(const ValueKey('exchange-history-message')));
      expect(text.data, contains('Version 3'));
      expect(text.style?.fontFamily, 'monospace');
      expect(find.textContaining(_tr.history.unknownEditor), findsOneWidget, reason: 'collected by the forum');
      expect(find.text(_tr.history.current), findsOneWidget);
      expect(find.byKey(const ValueKey('exchange-history-copy')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exchange-history-version-2')));
      await tester.pumpAndSettle();
      expect(forum.pages.last, contains('hhversion=2'));
      expect(
        tester.widget<SelectableText>(find.byKey(const ValueKey('exchange-history-message'))).data,
        contains('Version 2'),
      );
    });

    testWidgets('the history on a phone: the versions picked from the version shown', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final forum = _Forum(
        (_, _) => {},
        page: (url) => _history(selected: int.parse(RegExp(r'hhversion=(\d+)').firstMatch(url)?.group(1) ?? '3')),
      );
      await tester.pumpWidget(app(ExchangeHistoryPage(tid: 9, repository: forum.repository())));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exchange-history-version-2')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('exchange-history-selected')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('exchange-history-version-1')));
      await tester.pumpAndSettle();
      expect(forum.pages.last, contains('hhversion=1'));
      expect(find.byKey(const ValueKey('exchange-history-version-1')), findsNothing, reason: 'the sheet closed');
    });

    testWidgets("the history refused: the app's words", (tester) async {
      final forum = _Forum(
        (_, _) => {},
        page: (_) => _message('hhmsg_history_denied', '仅本板块有编辑权限的管理人员可以查看历史版本。'),
      );
      await tester.pumpWidget(app(ExchangeHistoryPage(tid: 9, repository: forum.repository())));
      await tester.pumpAndSettle();
      expect(find.text(_tr.outcome.historyDenied), findsOneWidget);
    });

    testWidgets("the thread's tools card: the summary opening the rows, the management, the history", (tester) async {
      final mirrors = ThreadExchangeMirrors.fromApi(_json(_threadMirrors()))!;
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ListView(
              children: [LockedCard(Locked.exchangeTools(mirrors: mirrors, history: true, tid: '9'))],
            ),
          ),
        ),
      );
      expect(find.text(_tr.mirrors), findsOneWidget);
      expect(find.byKey(const ValueKey('thread-exchange-manage')), findsOneWidget);
      expect(find.byKey(const ValueKey('thread-exchange-history')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('thread-exchange-mirrors')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('thread-exchange-mirror-12')), findsOneWidget);
      expect(find.byKey(const ValueKey('thread-exchange-mirror-11')), findsOneWidget);
      expect(find.textContaining('#1002'), findsOneWidget, reason: 'a provider without a name');
      expect(find.text('https://example.com/m/12'), findsOneWidget);
    });

    testWidgets("the thread's tools card: a moderator who may not manage, the history only", (tester) async {
      final mirrors = ThreadExchangeMirrors.fromApi(_json(_threadMirrors(author: 0, manage: 0)))!;
      await tester.pumpWidget(
        app(
          Scaffold(
            body: ListView(
              children: [
                LockedCard(Locked.exchangeTools(mirrors: mirrors, history: false, tid: '9')),
                LockedCard(Locked.exchangeTools(mirrors: null, history: true, tid: '9')),
              ],
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('thread-exchange-manage')), findsNothing);
      expect(find.byKey(const ValueKey('thread-exchange-history')), findsOneWidget);
      expect(find.text(_tr.history.title), findsWidgets);
    });

    testWidgets("the gate: a plugin without the tools opens the web page in place of the app's", (tester) async {
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status(tools: null));
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const Text('HOME')),
          GoRoute(
            path: ScreenPaths.exchangeStaff,
            name: ScreenPaths.exchangeStaff,
            builder: (_, _) => const ExchangeToolsGate(ExchangeTool.staff, mode: ExchangeStaffMode.invalid),
          ),
          GoRoute(
            path: ScreenPaths.inAppBrowser,
            name: ScreenPaths.inAppBrowser,
            builder: (_, state) => Text('WEB ${state.uri.queryParameters['url']}'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp.router(scaffoldMessengerKey: snackbarKey, routerConfig: router),
        ),
      );
      unawaited(router.pushNamed(ScreenPaths.exchangeStaff));
      await tester.pumpAndSettle();
      expect(find.text('WEB ${exchangeStaffWebUrl(ExchangeStaffMode.invalid)}'), findsOneWidget);
    });
  });
}
