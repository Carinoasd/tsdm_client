/// Plugin 4.4.0: the mirrors of the exchange messages (the forum's exchange plugin).
///
/// 1. `status` names them (`hhmsg_mirrors: 1`), only with the exchange messages; a `status` without it says no.
/// 2. The detail's forms: the mirror submitted or updated, the dead link reported (the content itself, a confirmed
///    mirror not the account's own); an older detail (plugin 4.3.0) has none. A form is taken only when it posts to
///    the exchange plugin's page of this forum with plain fields.
/// 3. The mirrors an author received and their review (`hhmirrors`, `hhmirror`): rows, rewards, the confirm and cancel
///    forms; a mirror that is none of the account's threads', `supported 0`, the login prompt, another account.
/// 4. The writes: sent once to the form's page with its fields and what was filled in; the plugin's success key only
///    is a success, `hhmsg_unknown` and any answer that is not a write result are not known; another account's
///    answer is dropped.
/// 5. The forum's links of the review pages, and the web page when the plugin has none.
/// 6. The pages.
///
/// Synthetic answers and names only.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/exchange_message/models/exchange_message.dart';
import 'package:tsdm_client/features/exchange_message/repository/exchange_message_repository.dart';
import 'package:tsdm_client/features/exchange_message/view/exchange_message_pages.dart';
import 'package:tsdm_client/features/exchange_message/view/exchange_mirror_pages.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

const _uid = 1000;
const _now = 1800000000;
const _page = 'home.php?mod=space&do=pm&filter=hhmsg';

Translations get t => LocaleSettings.instance.currentTranslations;

/// Read when used: the locale is set in `setUpAll`, after the tests are declared.
TranslationsExchangeMessageEn get _tr => t.exchangeMessage;

Map<String, dynamic> _json(Object? o) => jsonDecode(jsonEncode(o)) as Map<String, dynamic>;

Map<String, Object?> _status({Object? hhmsg = 1, Object? mirrors = 1}) => {
  'ok': 1,
  'api': 1,
  'version': '4.4.0',
  'time': _now,
  'uid': _uid,
  'formhash': 'XXXXXXXX',
  'actions': const ['status', 'notify', 'hhmsg', 'hhmsgview', 'hhmirrors', 'hhmirror'],
  'nodoc': 1,
  'v4': 1,
  'hhmsg': ?hhmsg,
  'hhmsg_mirrors': ?mirrors,
};

Map<String, Object?> _form(String url, Map<String, String> fields) => {
  'url': url,
  'method': 'POST',
  'enctype': 'application/x-www-form-urlencoded',
  'fields': fields,
};

/// A detail of plugin 4.4.0 ([forms]) or 4.3.0 (no form keys).
Map<String, Object?> _detail({
  bool forms = true,
  Object? own,
  bool canSubmit = true,
  int remaining = 2,
  int priceBlocked = 0,
  String submitUrl = '$_page&hhid=21',
}) {
  final mirrors = <String, Object?>{
    'enabled': 1,
    'limit': 3,
    'accepted': 3 - remaining,
    'remaining': remaining,
    'price_blocked': priceBlocked,
    'can_submit': canSubmit ? 1 : 0,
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
        'url': 'https://example.com/mirror/5',
        'note': 'code 5',
        'confirmed': _now - 600,
        'confirmer': 'author',
        if (forms) 'alertable': 1,
      },
      {
        'id': 6,
        'uid': _uid,
        'username': 'Alice',
        'url': 'https://example.com/mirror/6',
        'note': '',
        'confirmed': _now - 300,
        'confirmer': 'author',
        if (forms) 'alertable': 0,
      },
    ],
    'own': ?own,
    if (forms)
      'submit': canSubmit
          ? {
              ..._form(submitUrl, {'formhash': 'XXXXXXXX', 'tid': '50021', 'hhmirror_submit': '1'}),
              'url_field': 'mirror_url',
              'note_field': 'mirror_note',
              'values': {'mirror_url': own == null ? '' : 'https://example.com/old', 'mirror_note': ''},
              'url_maxlength': 2048,
              'note_maxlength': 1000,
              'update': own == null ? 0 : 1,
            }
          : null,
  };
  return {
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
      'hhid': 21,
      'tid': 50021,
      'subject': 'Thread 21',
      'sender': {'uid': 1001, 'name': 'Bob', 'avatar': 'https://example.com/a.png'},
      'dateline': _now - 3600,
      'was_unread': 0,
      'body_html': 'PAID CONTENT',
      'delivery_notice': '',
      'thread_url': 'forum.php?mod=viewthread&tid=50021',
      'web_url': '$_page&hhid=21',
    },
    'mirrors': mirrors,
    'counts': {'unread': 0, 'mirror_pending': 0, 'alert_pending': 0, 'cancel_unread': 0},
    if (forms)
      'alert': {
        ..._form('$_page&hhid=21', {'formhash': 'XXXXXXXX', 'tid': '50021', 'hhalert_report': '1'}),
        'mirror_field': 'mirrorid',
        'original': '0',
      },
  };
}

Map<String, Object?> _received({
  List<Map<String, Object?>>? rows,
  int pending = 1,
  int uid = _uid,
  int supported = 1,
}) => {
  'ok': 1,
  'api': 1,
  'time': _now,
  'uid': uid,
  'formhash': 'XXXXXXXX',
  'installed': 1,
  'type': 'hhmsg_mirrors',
  'schema': 83,
  'timeoffset': 8,
  'supported': supported,
  if (supported == 1) ...{
    'page': 1,
    'perpage': 20,
    'count': (rows ?? []).length,
    'pages': 1,
    'pending': pending,
    'mirrors':
        rows ??
        [
          {
            'id': 12,
            'tid': 50021,
            'subject': 'Thread 21',
            'buyer': {'uid': 1001, 'name': 'Bob', 'avatar': 'https://example.com/b.png'},
            'created': _now - 60,
            'status': 0,
          },
          {
            'id': 11,
            'tid': 50021,
            'subject': 'Thread 21',
            'buyer': {'uid': 1002, 'name': '', 'avatar': ''},
            'created': _now - 120,
            'status': 2,
          },
        ],
    'counts': {'unread': 0, 'mirror_pending': pending, 'alert_pending': 0, 'cancel_unread': 0},
    'web_url': '$_page&hhreviews=1',
  },
};

Map<String, Object?> _review({int status = 0, bool canConfirm = true, String confirmer = '', int paid = 0}) => {
  'ok': 1,
  'api': 1,
  'time': _now,
  'uid': _uid,
  'formhash': 'XXXXXXXX',
  'installed': 1,
  'type': 'hhmsg_mirror',
  'schema': 84,
  'timeoffset': 8,
  'supported': 1,
  'mirror': {
    'id': 12,
    'tid': 50021,
    'subject': 'Thread 21',
    'buyer': {'uid': 1001, 'name': 'Bob', 'avatar': 'https://example.com/b.png'},
    'url': 'https://example.com/mirror/12',
    'note': 'code 12',
    'created': _now - 60,
    'updated': _now - 60,
    'status': status,
    'confirmed': status == 1 ? _now : 0,
    'confirmer': confirmer,
    'cancel_reason': status >= 2 ? 'invalid' : '',
    'cancel_text': status >= 2 ? '网盘无效' : '',
    'rewards': [
      {
        'credit': {'id': 2, 'title': '天使币', 'unit': ''},
        'amount': 10,
      },
    ],
    'reward_error': '',
    'author_rewards': [
      {
        'credit': {'id': 1, 'title': '威望', 'unit': ''},
        'amount': 2,
      },
      {
        'credit': {'id': 2, 'title': '天使币', 'unit': ''},
        'amount': 5,
      },
    ],
    'author_reward_paid': paid,
    'author_reward_notice': '',
    'accepted': 0,
    'limit': 3,
    'enabled': 1,
    'price_blocked': 0,
    'can_confirm': canConfirm && status == 0 ? 1 : 0,
    'thread_url': 'forum.php?mod=viewthread&tid=50021',
    'web_url': '$_page&hhreviews=1&hhsubmission=12',
  },
  // A form with the answer of a mirror no longer pending is never taken (the plugin gives none then).
  'confirm': canConfirm
      ? _form('$_page&hhreviews=1&hhsubmission=12', {
          'formhash': 'XXXXXXXX',
          'mirror_id': '12',
          'hhmirror_confirm': '1',
        })
      : null,
  'cancel': {
    ..._form('$_page&hhreviews=1&hhsubmission=12', {'formhash': 'XXXXXXXX', 'mirror_id': '12', 'hhmirror_cancel': '1'}),
    'reason_field': 'cancel_reason',
    'reasons': [
      {'value': 'earlier', 'label': '他人更早提交'},
      {'value': 'invalid', 'label': '网盘无效'},
    ],
  },
  'counts': {'unread': 0, 'mirror_pending': 1, 'alert_pending': 0, 'cancel_unread': 0},
};

/// A write result of plugin 4.4.0.
Map<String, Object?> _result(String key, {int ok = 1, String kind = 'redirect', String message = '', int uid = _uid}) =>
    {
      'ok': ok,
      'api': 1,
      'time': _now,
      'uid': uid,
      'formhash': 'XXXXXXXX',
      'type': 'result',
      'schema': 13,
      'kind': kind,
      'message': message,
      'message_key': key,
      'url': '',
      'handlekey': '',
      'values': <String, String>{},
      'login': 0,
      'alert': ok == 1 ? '' : 'error',
    };

final class _Offline implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// A forum answering [answer] for each action asked, recording what is asked and posted.
final class _Forum {
  _Forum(this.answer, {this.post});

  Map<String, Object?> Function(String action, Map<String, String> query) answer;
  Object? Function(String url, Map<String, String> data)? post;
  final asked = <(String, Map<String, String>)>[];
  final posted = <(String, Map<String, String>)>[];
  int unknownTold = 0;

  ExchangeMessageRepository repository({int Function()? uid}) => ExchangeMessageRepository(
    ask: (action, query) async {
      asked.add((action, query));
      return _json(answer(action, query));
    },
    post: (url, data) async {
      posted.add((url, data));
      final answer = post?.call(url, data);
      if (answer is Exception) throw answer;
      return answer is Map ? _json(answer) : answer;
    },
    onUnknown: () => unknownTold++,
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
    // The gate asks `status` through it (answered from what is known, never sent here).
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
    test('hhmsg_mirrors: 1 names the mirrors; 0 or none says no; another action tells nothing', () {
      expect(TsdmAppPluginInfo.fromAnswer(_status())!.exchangeMirrors, isTrue);
      expect(TsdmAppPluginInfo.fromAnswer(_status(mirrors: 0))!.exchangeMirrors, isFalse);
      expect(TsdmAppPluginInfo.fromAnswer(_status(mirrors: null))!.exchangeMirrors, isFalse, reason: 'plugin 4.3.0');
      expect(
        TsdmAppPluginInfo.fromAnswer({'ok': 1, 'version': '4.4.0', 'time': _now, 'uid': _uid})!.exchangeMirrors,
        isNull,
      );
    });

    test('only together with the exchange messages', () {
      expect(TsdmAppApi.knowsExchangeMirrors, isFalse, reason: 'nothing known');
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status());
      expect(TsdmAppApi.knowsExchangeMirrors, isTrue);
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status(hhmsg: 0));
      expect(TsdmAppApi.knowsExchangeMirrors, isFalse);
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status(mirrors: null));
      expect(TsdmAppApi.knowsExchangeMirrors, isFalse);
    });
  });

  group('the forms of a message', () {
    test('plugin 4.4.0: the submit form, the report form, which mirrors can be reported', () {
      final d = ExchangeMessageDetail.fromApi(_json(_detail()))!;
      final m = d.mirrors!;
      expect(m.formsKnown, isTrue);
      expect(m.limit, 3);
      expect(m.remaining, 2);
      expect(m.rewards, const [ExchangeReward(creditTitle: '天使币', amount: 10)]);
      expect(exchangeRewardsText(m.rewards), '10 天使币');
      final submit = m.submit!;
      expect(submit.form.url, '$baseUrl/$_page&hhid=21');
      expect(submit.update, isFalse);
      expect(submit.url, '');
      expect(submit.body('https://example.com/new', 'code 1'), {
        'formhash': 'XXXXXXXX',
        'tid': '50021',
        'hhmirror_submit': '1',
        'mirror_url': 'https://example.com/new',
        'mirror_note': 'code 1',
      });
      expect(m.approved.map((a) => (a.id, a.alertable)), [(5, true), (6, false)]);
      final alert = d.alert!;
      expect(alert.body(), {'formhash': 'XXXXXXXX', 'tid': '50021', 'hhalert_report': '1', 'mirrorid': '0'});
      expect(alert.body(mirrorId: 5)['mirrorid'], '5');
    });

    test('the update of a mirror waiting: the values of it', () {
      final submit = ExchangeMessageDetail.fromApi(
        _json(_detail(own: {'id': 7, 'status': 0, 'url': 'https://example.com/old'})),
      )!.mirrors!.submit!;
      expect(submit.update, isTrue);
      expect(submit.url, 'https://example.com/old');
    });

    test('plugin 4.3.0: no form, nothing can be reported', () {
      final d = ExchangeMessageDetail.fromApi(_json(_detail(forms: false)))!;
      expect(d.alert, isNull);
      expect(d.mirrors!.submit, isNull);
      expect(d.mirrors!.formsKnown, isFalse);
      expect(d.mirrors!.approved.every((a) => !a.alertable), isTrue);
    });

    test('a form is taken only when it posts to the exchange page of this forum with plain fields', () {
      for (final bad in [
        'https://evil.example.com/$_page&hhid=21',
        '//evil.example.com/$_page&hhid=21',
        'javascript:alert(1)',
        'plugin.php?id=hhmsg&hhid=21',
        'home.php?mod=space&do=pm&filter=privatepm&hhid=21',
        '$_page&hhid=21&action=delete',
        '$_page&hhid=abc',
        '$_page&hhid=21&hhid=22',
        '$_page&hhid=21#x',
        // The pages of the tools (plugin 4.5.0) take their own forms only.
        '$_page&hhid=21&hhmanage=pending',
        '$_page&hhalerts=1&hhalert=2',
        '',
      ]) {
        expect(ExchangeForm.fromApi(_form(bad, {'formhash': 'XXXXXXXX'})), isNull, reason: bad);
      }
      expect(ExchangeForm.fromApi(_form('$_page&hhid=21', {'formhash': 'XXXXXXXX'})), isNotNull);
      expect(ExchangeForm.fromApi(_form('$_page&hhid=21', {'form hash': 'XXXXXXXX'})), isNull);
      expect(ExchangeForm.fromApi(_form('$_page&hhid=21', {'formhash': 'a b'})), isNull);
      expect(ExchangeForm.fromApi(_form('$_page&hhid=21', {'tid': '1'})), isNull, reason: 'no form hash');
      expect(
        ExchangeForm.fromApi({
          ..._form('$_page&hhid=21', {'formhash': 'XXXXXXXX'}),
          'method': 'GET',
        }),
        isNull,
      );
    });

    test('the download address the exchange plugin takes', () {
      expect(exchangeMirrorUrlValid('https://example.com/s/abc'), isTrue);
      expect(exchangeMirrorUrlValid(' http://example.com/x '), isTrue, reason: 'trimmed');
      expect(exchangeMirrorUrlValid('ftp://example.com/x'), isFalse);
      expect(exchangeMirrorUrlValid('example.com/x'), isFalse);
      expect(exchangeMirrorUrlValid('https://example.com/a b'), isFalse);
      expect(exchangeMirrorUrlValid('https://user:pw@example.com/x'), isFalse);
      expect(exchangeMirrorUrlValid('https://example.com/"x'), isFalse);
      expect(exchangeMirrorUrlValid('https://example.com/${'a' * 2100}'), isFalse);
    });
  });

  group('received mirrors and their review', () {
    test('the list: rows, the provider without a name, the pending count kept', () async {
      final forum = _Forum((_, _) => _received());
      final list = await forum.repository().received();
      expect(forum.asked.single.$1, 'hhmirrors');
      expect(forum.asked.single.$2, isEmpty);
      expect(list.mirrors.map((m) => (m.id, m.status)), [
        (12, ExchangeMirrorStatus.pending),
        (11, ExchangeMirrorStatus.cancelled),
      ]);
      expect(list.mirrors.last.provider, const ExchangeSender(uid: 1002, name: '', avatarUrl: null));
      expect(list.pending, 1);
      expect(ExchangeCountsStore.latest.value?.counts.mirrorPending, 1);
      await forum.repository().received(page: 2);
      expect(forum.asked.last.$2, {'page': '2'});
    });

    test('the review: rewards, the forms, the reasons', () async {
      final forum = _Forum((_, _) => _review());
      final r = await forum.repository().review(12);
      expect(forum.asked.single.$1, 'hhmirror');
      expect(forum.asked.single.$2, {'hhsubmission': '12'});
      expect(r.status, ExchangeMirrorStatus.pending);
      expect(r.url, 'https://example.com/mirror/12');
      expect(exchangeRewardsText(r.rewards), '10 天使币');
      expect(exchangeRewardsText(r.authorRewards), '2 威望 + 5 天使币');
      expect(r.confirm!.body(), {'formhash': 'XXXXXXXX', 'mirror_id': '12', 'hhmirror_confirm': '1'});
      expect(r.cancel!.reasons.map((x) => x.value), ['earlier', 'invalid']);
      expect(r.cancel!.body('invalid')['cancel_reason'], 'invalid');
    });

    test('a mirror no longer pending: no form taken, whatever the answer carries', () {
      final r = ExchangeMirrorReview.fromApi(_json(_review(status: 1, confirmer: 'staff')))!;
      expect(r.confirm, isNull);
      expect(r.cancel, isNull);
      expect(r.confirmedByStaff, isTrue);
      final c = ExchangeMirrorReview.fromApi(_json(_review(status: 2, canConfirm: false)))!;
      expect(c.status, ExchangeMirrorStatus.cancelled);
      expect(c.cancelReason, '网盘无效');
    });

    test("none of the account's threads, supported 0, login, another account", () async {
      await expectLater(
        _Forum(
          (_, _) => {
            'ok': 0,
            'error': 'message',
            'message': '无权查看或分流记录不存在。',
            'message_key': 'hhmsg_mirror_not_found',
            'login': 0,
            'uid': _uid,
          },
        ).repository().review(99),
        throwsA(isA<ExchangeMessageNotFound>().having((e) => e.message, 'message', '无权查看或分流记录不存在。')),
      );
      await expectLater(
        _Forum((_, _) => _received(supported: 0)).repository().received(),
        throwsA(isA<ExchangeNotAnswered>()),
      );
      await expectLater(
        _Forum((_, _) => {'ok': 0, 'error': 'login'}).repository().received(),
        throwsA(isA<ExchangeLoginRequired>()),
      );
      await expectLater(
        _Forum((_, _) => _received(uid: 1001)).repository().received(),
        throwsA(isA<IdentityChangedException>()),
      );
    });
  });

  group('writes', () {
    test("sent once to the form's page with its fields; the success key only is a success", () async {
      final forum = _Forum((_, _) => {}, post: (_, _) => _result('hhmsg_mirror_submitted'));
      final form = ExchangeMessageDetail.fromApi(_json(_detail()))!.mirrors!.submit!;
      final outcome = await forum.repository().submitMirror(_uid, form, ' https://example.com/new ', ' code ');
      expect(outcome, isA<ExchangeWriteDone>());
      expect(forum.posted.single.$1, '$baseUrl/$_page&hhid=21');
      expect(forum.posted.single.$2['mirror_url'], 'https://example.com/new', reason: 'trimmed');
      expect(forum.posted.single.$2['mirror_note'], 'code');
      // The success key of another write is not this one's.
      forum.post = (_, _) => _result('hhmsg_alert_sent');
      expect(
        await forum.repository().submitMirror(_uid, form, 'https://example.com/new', ''),
        isA<ExchangeWriteRefused>(),
      );
    });

    test("refused: the key and the exchange plugin's words", () async {
      final forum = _Forum(
        (_, _) => {},
        post: (_, _) => _result('hhmsg_mirror_full', ok: 0, kind: 'message', message: '该主题分流名额已满。'),
      );
      final form = ExchangeMessageDetail.fromApi(_json(_detail()))!.mirrors!.submit!;
      final outcome = await forum.repository().submitMirror(_uid, form, 'https://example.com/new', '');
      expect(outcome, isA<ExchangeWriteRefused>().having((r) => r.key, 'key', 'hhmsg_mirror_full'));
      expect((outcome as ExchangeWriteRefused).message, '该主题分流名额已满。');
      expect(exchangeRefusalText(t.exchangeMessage, t.general.needLogin, outcome), t.exchangeMessage.noMoreMirrors);
      expect(
        exchangeRefusalText(
          t.exchangeMessage,
          t.general.needLogin,
          const ExchangeWriteRefused(key: 'hhmsg_thread_unavailable', message: '主题已不可用。', login: false),
        ),
        '主题已不可用。',
        reason: "the plugin's words when the app has none",
      );
    });

    test('not known: hhmsg_unknown, or an answer that is not a write result (then status is asked again)', () async {
      final forum = _Forum((_, _) => {}, post: (_, _) => _result('hhmsg_unknown', ok: 0));
      final alert = ExchangeMessageDetail.fromApi(_json(_detail()))!.alert!;
      expect(
        await forum.repository().reportDeadLink(_uid, alert),
        isA<ExchangeWriteUnknown>().having((u) => u.answered, 'answered', isTrue),
      );
      expect(forum.unknownTold, 0);
      forum.post = (_, _) => '<html>503 Service Unavailable</html>';
      expect(
        await forum.repository().reportDeadLink(_uid, alert),
        isA<ExchangeWriteUnknown>().having((u) => u.answered, 'answered', isFalse),
      );
      expect(forum.unknownTold, 1);
      forum.post = (_, _) => const ExchangeNoAnswer();
      await expectLater(forum.repository().reportDeadLink(_uid, alert), throwsA(isA<ExchangeNoAnswer>()));
    });

    test('another account: the answer dropped, nothing sent once the account changed', () async {
      final forum = _Forum((_, _) => {}, post: (_, _) => _result('hhmsg_mirror_confirmed', uid: 1001));
      final review = ExchangeMirrorReview.fromApi(_json(_review()))!;
      await expectLater(
        forum.repository().confirmMirror(_uid, review.confirm!),
        throwsA(isA<IdentityChangedException>()),
      );
      forum.posted.clear();
      await expectLater(
        forum.repository(uid: () => 1001).confirmMirror(_uid, review.confirm!),
        throwsA(isA<IdentityChangedException>()),
      );
      expect(forum.posted, isEmpty);
    });

    test('telling a write from the page read again', () {
      final pending = ExchangeMessageDetail.fromApi(
        _json(_detail(own: {'id': 7, 'status': 0, 'url': 'https://example.com/new'})),
      );
      expect(exchangeMirrorSubmitted(pending, ' https://example.com/new'), isTrue);
      expect(exchangeMirrorSubmitted(pending, 'https://example.com/other'), isFalse);
      expect(
        exchangeMirrorSubmitted(ExchangeMessageDetail.fromApi(_json(_detail())), 'https://example.com/new'),
        isFalse,
      );
      expect(exchangeMirrorSubmitted(null, 'https://example.com/new'), isNull);
      final waiting = ExchangeMirrorReview.fromApi(_json(_review()));
      final confirmed = ExchangeMirrorReview.fromApi(_json(_review(status: 1, canConfirm: false)));
      final cancelled = ExchangeMirrorReview.fromApi(_json(_review(status: 2, canConfirm: false)));
      expect(exchangeMirrorReviewed(waiting, ExchangeMirrorWrite.confirm), isFalse);
      expect(exchangeMirrorReviewed(confirmed, ExchangeMirrorWrite.confirm), isTrue);
      expect(exchangeMirrorReviewed(cancelled, ExchangeMirrorWrite.cancel), isTrue);
      expect(exchangeMirrorReviewed(cancelled, ExchangeMirrorWrite.confirm), isNull);
    });
  });

  group('links', () {
    test("the received mirrors and a review open the app's pages", () {
      expect('$baseUrl/$_page&hhreviews=1'.parseUrlToRoute()?.screenPath, ScreenPaths.exchangeMirrors);
      expect('$_page&hhreviews=1&page=2'.parseUrlToRoute()?.screenPath, ScreenPaths.exchangeMirrors);
      final one = '$_page&hhreviews=1&hhsubmission=12'.parseUrlToRoute();
      expect(one?.screenPath, ScreenPaths.exchangeMirrorReview);
      expect(one?.pathParameters, {'hhsubmission': '12'});
      expect('$_page&hhreviews=1&hhsubmission=abc'.parseUrlToRoute(), isNull, reason: 'not a number');
      expect('$_page&hhreviews=1&hhmanage=pending'.parseUrlToRoute(), isNull);
      // The other tools open the app's pages since plugin 4.5.0 (test_1436).
      expect(exchangeMirrorWebUrl(12), '$baseUrl/$_page&hhreviews=1&hhsubmission=12');
      expect(exchangeMirrorWebUrl(), '$baseUrl/$_page&hhreviews=1');
    });
  });

  group('pages', () {
    // The app's snack bars go through its messenger ([snackbarKey]).
    Widget app(Widget child) => TranslationProvider(
      child: MaterialApp(scaffoldMessengerKey: snackbarKey, home: child),
    );

    testWidgets('the detail: submit a mirror, the form filled in and checked, the message read again', (tester) async {
      final forum = _Forum((_, _) => _detail(), post: (_, _) => _result('hhmsg_mirror_submitted'));
      await tester.pumpWidget(app(ExchangeMessageDetailPage(hhid: 21, repository: forum.repository())));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exchange-mirror-quota')), findsOneWidget);
      expect(find.text(_tr.mirrorReward(reward: '10 天使币')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exchange-mirror-submit')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('exchange-mirror-url-field')), 'ftp://example.com/x');
      await tester.tap(find.byKey(const ValueKey('exchange-mirror-send')));
      await tester.pumpAndSettle();
      expect(find.text(_tr.mirrorUrlInvalid), findsOneWidget);
      expect(forum.posted, isEmpty);
      await tester.enterText(find.byKey(const ValueKey('exchange-mirror-url-field')), 'https://example.com/new');
      await tester.enterText(find.byKey(const ValueKey('exchange-mirror-note-field')), 'code 9');
      await tester.tap(find.byKey(const ValueKey('exchange-mirror-send')));
      await tester.pumpAndSettle();
      expect(forum.posted.single.$2['mirror_url'], 'https://example.com/new');
      expect(forum.posted.single.$2['mirror_note'], 'code 9');
      expect(find.text(_tr.outcome.submitted), findsOneWidget);
      expect(forum.asked.where((a) => a.$1 == 'hhmsgview'), hasLength(2), reason: 'read again');
    });

    testWidgets('the detail: a dead link reported after asking; not known is said safe to send again', (tester) async {
      final forum = _Forum((_, _) => _detail(), post: (_, _) => _result('hhmsg_alert_sent', kind: 'message'));
      await tester.pumpWidget(app(ExchangeMessageDetailPage(hhid: 21, repository: forum.repository())));
      await tester.pumpAndSettle();
      // Carol's mirror can be reported, the account's own cannot.
      expect(find.byKey(const ValueKey('exchange-report-mirror-5')), findsOneWidget);
      expect(find.byKey(const ValueKey('exchange-report-mirror-6')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('exchange-report-original')));
      await tester.pumpAndSettle();
      expect(find.text(_tr.reportOriginalConfirm), findsOneWidget);
      expect(forum.posted, isEmpty, reason: 'nothing before the member confirms');
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(_tr.send)));
      await tester.pumpAndSettle();
      expect(forum.posted.single.$2['mirrorid'], '0');
      expect(find.text(_tr.outcome.reported), findsOneWidget);

      forum.post = (_, _) => '<html>503</html>';
      await tester.tap(find.byKey(const ValueKey('exchange-report-mirror-5')));
      await tester.pumpAndSettle();
      expect(find.text(_tr.reportMirrorConfirm(name: 'Carol')), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(_tr.send)));
      await tester.pumpAndSettle();
      expect(forum.posted.last.$2['mirrorid'], '5');
      expect(find.text(_tr.outcome.reportUnknown), findsOneWidget);
    });

    testWidgets('the detail of plugin 4.3.0: no form, no report', (tester) async {
      final forum = _Forum((_, _) => _detail(forms: false));
      await tester.pumpWidget(app(ExchangeMessageDetailPage(hhid: 21, repository: forum.repository())));
      await tester.pumpAndSettle();
      expect(find.text('https://example.com/mirror/5'), findsOneWidget);
      expect(find.byKey(const ValueKey('exchange-mirror-submit')), findsNothing);
      expect(find.byKey(const ValueKey('exchange-report-original')), findsNothing);
      expect(find.byKey(const ValueKey('exchange-report-mirror-5')), findsNothing);
      expect(find.byKey(const ValueKey('exchange-mirror-closed')), findsNothing);
    });

    testWidgets('the detail when no more mirrors are taken: why, as the web page says', (tester) async {
      final forum = _Forum((_, _) => _detail(canSubmit: false, remaining: 0));
      await tester.pumpWidget(app(ExchangeMessageDetailPage(hhid: 21, repository: forum.repository())));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exchange-mirror-submit')), findsNothing);
      expect(find.text(_tr.noMoreMirrors), findsOneWidget);
    });

    testWidgets('the list: the received mirrors, with how many wait, where the plugin has them', (tester) async {
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status());
      final forum = _Forum((action, _) => _received());
      await tester.pumpWidget(app(ExchangeMirrorListPage(repository: forum.repository())));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exchange-mirror-12')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('exchange-mirror-status-12'))).data,
        _tr.mirrorStatus.pending,
      );
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('exchange-mirror-status-11'))).data,
        _tr.mirrorStatus.cancelled,
      );
      expect(find.text('#1002'), findsNothing, reason: 'in the subtitle line with the time');
      expect(find.textContaining('#1002'), findsOneWidget);
    });

    testWidgets('the review: confirmed after asking, with both rewards; the review read again', (tester) async {
      var confirmed = false;
      final forum = _Forum(
        (_, _) => confirmed ? _review(status: 1, canConfirm: false, confirmer: 'author', paid: 1) : _review(),
        post: (_, _) {
          confirmed = true;
          return _result('hhmsg_mirror_confirmed');
        },
      );
      await tester.pumpWidget(app(ExchangeMirrorReviewPage(id: 12, repository: forum.repository())));
      await tester.pumpAndSettle();
      expect(find.text('https://example.com/mirror/12'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('exchange-mirror-confirm')));
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.text(_tr.review.providerReward(name: 'Bob', reward: '10 天使币')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: dialog,
          matching: find.text(_tr.review.authorReward(reward: '2 威望 + 5 天使币')),
        ),
        findsOneWidget,
      );
      expect(forum.posted, isEmpty);
      await tester.tap(find.descendant(of: dialog, matching: find.text(_tr.review.confirm)));
      await tester.pumpAndSettle();
      expect(forum.posted.single.$2, {'formhash': 'XXXXXXXX', 'mirror_id': '12', 'hhmirror_confirm': '1'});
      expect(find.text(_tr.outcome.confirmed), findsOneWidget);
      expect(find.byKey(const ValueKey('exchange-mirror-confirm')), findsNothing, reason: 'read again: confirmed');
      expect(find.text(_tr.review.authorRewardPaid(reward: '2 威望 + 5 天使币')), findsOneWidget);
    });

    testWidgets('the account changed during a write: no error left unhandled, the review not kept', (tester) async {
      var uid = _uid;
      final forum = _Forum(
        (_, _) => _review(),
        post: (_, _) {
          uid = 1001;
          return _result('hhmsg_mirror_confirmed');
        },
      );
      await tester.pumpWidget(app(ExchangeMirrorReviewPage(id: 12, repository: forum.repository(uid: () => uid))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('exchange-mirror-confirm')));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(_tr.review.confirm)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text(_tr.outcome.failed), findsOneWidget);
      expect(find.text('https://example.com/mirror/12'), findsNothing, reason: "another account's review is not kept");
    });

    testWidgets('the review: a reason chosen before a cancellation is sent', (tester) async {
      final forum = _Forum((_, _) => _review(), post: (_, _) => _result('hhmsg_mirror_cancelled'));
      await tester.pumpWidget(app(ExchangeMirrorReviewPage(id: 12, repository: forum.repository())));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('exchange-mirror-cancel')));
      await tester.pumpAndSettle();
      final send = find.byKey(const ValueKey('exchange-cancel-send'));
      expect(tester.widget<FilledButton>(send).onPressed, isNull, reason: 'no reason chosen yet');
      await tester.tap(find.byKey(const ValueKey('exchange-cancel-reason-invalid')));
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(forum.posted.single.$2['cancel_reason'], 'invalid');
      expect(find.text(_tr.outcome.cancelled), findsOneWidget);
    });

    testWidgets('the review: an answer telling nothing, told from the review read again', (tester) async {
      var confirmed = false;
      final forum = _Forum(
        (_, _) => confirmed ? _review(status: 1, canConfirm: false, confirmer: 'author') : _review(),
        post: (_, _) {
          confirmed = true;
          return _result('hhmsg_unknown', ok: 0);
        },
      );
      await tester.pumpWidget(app(ExchangeMirrorReviewPage(id: 12, repository: forum.repository())));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('exchange-mirror-confirm')));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(_tr.review.confirm)));
      await tester.pumpAndSettle();
      expect(forum.posted, hasLength(1), reason: 'never sent again');
      expect(find.text(_tr.outcome.confirmed), findsOneWidget);
    });

    testWidgets("the review of a mirror that is none of the account's threads'", (tester) async {
      final forum = _Forum(
        (_, _) => {'ok': 0, 'error': 'message', 'message': '无权查看或分流记录不存在。', 'message_key': 'hhmsg_mirror_not_found'},
      );
      await tester.pumpWidget(app(ExchangeMirrorReviewPage(id: 99, repository: forum.repository())));
      await tester.pumpAndSettle();
      expect(find.text('无权查看或分流记录不存在。'), findsOneWidget);
    });

    testWidgets("the gate: a plugin without the mirrors opens the web page in place of the app's", (tester) async {
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status(mirrors: null));
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const Text('HOME')),
          GoRoute(
            path: ScreenPaths.exchangeMirrors,
            name: ScreenPaths.exchangeMirrors,
            builder: (_, _) => const ExchangeMirrorsGate(),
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
      unawaited(router.pushNamed(ScreenPaths.exchangeMirrors));
      await tester.pumpAndSettle();
      expect(find.text('WEB ${exchangeMirrorWebUrl()}'), findsOneWidget);
    });

    testWidgets('the exchange messages list: the entry of the received mirrors only where the plugin has them', (
      tester,
    ) async {
      Map<String, Object?> list(_, _) => {
        'ok': 1,
        'api': 1,
        'time': _now,
        'uid': _uid,
        'installed': 1,
        'type': 'hhmsg_list',
        'schema': 80,
        'timeoffset': 8,
        'supported': 1,
        'page': 1,
        'pages': 1,
        'messages': <Object?>[],
        'cancel_notices': <Object?>[],
        'counts': {'unread': 0, 'mirror_pending': 2, 'alert_pending': 0, 'cancel_unread': 0},
      };
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status(mirrors: null));
      await tester.pumpWidget(app(ExchangeMessageListPage(repository: _Forum(list).repository())));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exchange-open-mirrors')), findsNothing);
      TsdmAppApi.pluginInfo.value = TsdmAppPluginInfo.fromAnswer(_status());
      await tester.pumpWidget(app(ExchangeMessageListPage(key: UniqueKey(), repository: _Forum(list).repository())));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('exchange-open-mirrors')), findsOneWidget);
    });
  });
}
