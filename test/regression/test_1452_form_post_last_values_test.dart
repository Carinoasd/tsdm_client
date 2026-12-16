/// "Fill in last values" of the form of the forms plugin: after a new thread written in the form was taken, the
/// template, the thread type and the values safe to fill in again are kept on this device for the account and the
/// forum; the next new thread there opens with that template and thread type chosen, and the form offers to fill its
/// empty fields with those values, which one tap takes out again.
///
/// * Never kept: the title field, fields of several lines, web addresses (links of drives, covers, proofs), the codes
///   and the drives of the drives' links, anything whose key, label or hint names a password, a code, a key, a proof
///   or a contact, or whose help names a secret; values holding an address; fields the form hides; anything of the
///   forum's editor.
/// * A file per account in the app's support directory, deleted with the account, never logged.
/// * A template the forum no longer offers: the first one, silently.
/// * Kept once the forum takes the thread, also when the member left the page while it was being sent.
///
/// The plugin's answers of test/data/formpost behind a fake forum; nothing leaves the test.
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
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_last_values_store.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/form_post/utils/form_post_rules.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_controller.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/post/view/post_edit_page.dart';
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
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/selectable_list_tile.dart';

const _bob = UserLoginInfo(username: 'Bob', uid: 1001);

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/formpost/$name.json').readAsStringSync()) as Map<String, dynamic>;

/// The thread types of the post form of forum 11: `年度分享` (3) and `其他` (5) after the hint (0); one is required.
Map<String, dynamic> _types() =>
    (jsonDecode(File('test/data/tsdmapp/post_v16_newthread_types.json').readAsStringSync())
            as Map<String, dynamic>)['types']
        as Map<String, dynamic>;

/// The music form of forum 11 with a second template of the same fields: [_second].
Map<String, dynamic> _twoTemplates() {
  final json = _json('form_new_music');
  final music = (json['templates'] as List).single as Map<String, dynamic>;
  return {
    ...json,
    'templates': [
      music,
      {...music, 'id': 2, 'name': _second, 'intro': ''},
    ],
  };
}

const _second = '第二個模板';

FormPostDefinition _definition(Map<String, dynamic> json) => FormPostDefinition.fromJson(json)!;

/// A template of the one field [field].
FormPostTemplate _alone(FormPostField field) => FormPostTemplate(id: 1, name: 't', fields: [field]);

/// A text field.
FormPostField _text(
  String key, {
  String label = '備註',
  String labelEn = '',
  String placeholder = '',
  String placeholderEn = '',
  String help = '',
  String helpEn = '',
}) => FormPostField(
  key: key,
  type: FormPostFieldType.text,
  label: label,
  labelEn: labelEn,
  placeholder: placeholder,
  placeholderEn: placeholderEn,
  help: help,
  helpEn: helpEn,
);

/// The fake forum: the post form and the form of the forms plugin of forum 11, the preview, the thread posted.
final class _Forum implements HttpClientAdapter {
  final posts = <(Uri, Map<String, String>)>[];

  /// The form of the forms plugin answered.
  Map<String, dynamic> form = _twoTemplates();

  /// The post form of the app API answered: with thread types.
  Map<String, dynamic> postForm = {..._json('post_v16_newthread_formpost'), 'types': _types()};

  /// The forum's answer to the thread posted.
  String write = 'write_v13_formpost_ok';

  /// The thread posted is answered once this completes, at once when null.
  Completer<void>? hold;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final uri = options.uri;
    final query = uri.queryParameters;
    Object? answer;
    if (options.method == 'GET') {
      if (query['id'] == 'formpost:app' && query['op'] == 'form') {
        answer = form;
      } else if (query['mod'] == 'post' && query['tsdmapp'] == 'json') {
        answer = postForm;
      }
    } else {
      final raw = requestStream == null
          ? ''
          : utf8.decode(await requestStream.fold<List<int>>(<int>[], (a, b) => a..addAll(b)));
      final data = options.data;
      posts.add((
        uri,
        data is Map
            ? {for (final MapEntry(:key, :value) in data.entries) '$key': '$value'}
            : Uri.splitQueryString(data is String ? data : raw),
      ));
      if (query['id'] == 'formpost:preview') {
        answer = _json('preview_ok');
      } else if (query['mod'] == 'post') {
        await hold?.future;
        answer = _json(write);
      }
    }
    if (answer == null) {
      return ResponseBody.fromString('<html>not found</html>', 404);
    }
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

/// The page gone, its timers done.
Future<void> _unpump(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 3));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

/// The field of the form labelled [label] (its decoration's label).
Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && (w.decoration?.labelText == label || w.decoration?.labelText == '$label *'),
);

String _textOf(WidgetTester tester, String label) => tester.widget<TextField>(_field(label)).controller!.text;

/// The choice shown by the list of the form's field labelled [label].
String? _chosen(WidgetTester tester, String label) => tester
    .widget<DropdownButtonFormField<String>>(
      find.ancestor(
        of: find.textContaining(RegExp('^${RegExp.escape(label)}( \\*)?\$')),
        matching: find.byType(DropdownButtonFormField<String>),
      ),
    )
    .initialValue;

/// The template the picker shows.
int? _template(WidgetTester tester) =>
    tester.widget<DropdownButtonFormField<int>>(find.byType(DropdownButtonFormField<int>)).initialValue;

/// The thread type field's text.
String _threadType(WidgetTester tester) => tester
    .widget<TextField>(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '貼文分類'))
    .controller!
    .text;

final Finder _bar = find.byKey(const ValueKey('form-post-last-values'));
final Finder _fill = find.byKey(const ValueKey('form-post-last-values-fill'));
final Finder _undo = find.byKey(const ValueKey('form-post-last-values-undo'));

void main() {
  setUpAll(() async {
    // Kept to read back: nothing remembered may be in it.
    talker = TalkerFlutter.init(settings: TalkerSettings(maxHistoryItems: 10000, useConsoleLogs: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  group('A. what is kept', () {
    test('the music template: its choices and one-line texts; never the title, the texts of several lines, the links '
        'of the drives with their codes and drives, the archive password, a web address', () {
      final t = _definition(_json('form_new_music')).templates.single;
      expect(
        {
          for (final f in t.fields)
            if (formPostRememberable(t, f)) f.key,
        },
        {
          'tiein',
          'selfbuy',
          'store',
          'store_other',
          'cddate',
          'format',
          'size',
          'format2',
          'size2',
          'format3',
          'size3',
          'extras',
        },
      );
    });

    test('the EPUB template of plugin 2.9.5: never the title, the cover addresses, the links of its groups; nor the '
        'status, whose key reads as a serial number', () {
      final t = _definition(_json('form_new_epub295')).templates.single;
      expect(
        {
          for (final f in t.fields)
            if (formPostRememberable(t, f)) f.key,
        },
        {'author', 'vol', 'ver', 'ver_other', 'publisher', 'platform', 'has_sub', 'subtitle'},
      );
    });

    test('an answer without `share`: the links, codes and drives paired by their keys are never kept', () {
      final json = _json('form_new_music');
      final music = Map<String, dynamic>.of((json['templates'] as List).single as Map<String, dynamic>)
        ..remove('share');
      final t = _definition({
        ...json,
        'templates': [music],
      }).templates.single;
      expect(t.share, isNull);
      for (final key in ['link', 'code', 'drive', 'link2', 'code2', 'drive2', 'link3', 'code3', 'drive3']) {
        expect(formPostRememberable(t, t.field(key)!), isFalse, reason: key);
      }
      expect(formPostRememberable(t, t.field('selfbuy')!), isTrue);
    });

    test('a field that may hold a secret, by its key, its label, its hint or the words of a secret in its help, in '
        'either language: never kept', () {
      for (final f in [
        _text('pwd'),
        _text('pw'),
        _text('zip_pw2'),
        _text('unzip'),
        _text('unzip_pass'),
        _text('archive_password'),
        _text('zip'),
        _text('rar2'),
        _text('cdkey'),
        _text('serial_no'),
        _text('code9'),
        _text('dl_key'),
        _text('pin'),
        _text('email'),
        _text('token'),
        _text('proof_text'),
        _text('note', label: '解壓密碼'),
        _text('note', label: '密码'),
        _text('note', label: '序號'),
        _text('note', label: '訂單編號'),
        _text('note', label: '提取碼'),
        _text('note', label: '激活码'),
        _text('note', label: '聯絡郵箱'),
        _text('note', label: '備用鏈接'),
        _text('note', labelEn: 'Archive password'),
        _text('note', labelEn: 'Pass'),
        _text('note', labelEn: 'RAR PW'),
        _text('note', labelEn: 'License key'),
        _text('note', labelEn: 'Extraction code'),
        _text('note', labelEn: 'PIN'),
        _text('note', labelEn: 'E-mail'),
        _text('note', labelEn: 'Mirror URL'),
        _text('note', placeholder: '解压码'),
        _text('note', placeholderEn: 'the password'),
        _text('note', placeholder: '例：https://example.com/s/1abc'),
        _text('note', help: '壓縮檔有解壓密碼的話寫在這裡'),
        _text('note', helpEn: 'The extraction code of the link, if any'),
      ]) {
        expect(
          formPostRememberable(_alone(f), f),
          isFalse,
          reason: [f.key, f.label, f.labelEn, f.placeholder, f.placeholderEn, f.help, f.helpEn].join(' / '),
        );
      }
    });

    test('words only alike, and a help naming other fields, keep a field', () {
      for (final f in [
        _text('codec', label: '編碼'),
        _text('bitrate', label: '码率'),
        _text('keyword', label: '關鍵詞'),
        _text('platform', label: '平台', help: '原档是从哪个平台提取的'),
        _text('format', labelEn: 'Format', helpEn: 'BBCode works here; a code of a drive goes below'),
        _text('drive_note', label: '網盤備註', help: '還有別的網盤就選一個，會出現它的鏈接欄'),
      ]) {
        expect(formPostRememberable(_alone(f), f), isTrue, reason: '${f.key} / ${f.label} / ${f.labelEn}');
      }
    });
  });

  group('B. the form', () {
    FormPostController music() => FormPostController(_definition(_twoTemplates()), fid: 11, en: false);

    test('the values to keep: those shown, not blank, of the fields kept, without an address', () {
      final c = music();
      final t = c.template!;
      for (final (key, value) in <(String, Object)>[
        ('title', 'AP290 測試'),
        ('tiein', '  OP  '),
        ('drive', '百度网盘'),
        ('selfbuy', '是'),
        ('store', 'mora'),
        // Hidden: the store is not "其他".
        ('store_other', 'e-onkyo'),
        ('format', 'FLAC'),
        ('size', 'https://example.com/s/1abc'),
        ('extras', ['CUE', 'LOG']),
        ('intro', '介紹'),
        ('link', 'https://pan.baidu.com/s/1abc'),
        ('code', 'ab12'),
        ('unzip', 'Unzip-Z9'),
        ('format2', '   '),
      ]) {
        c.setValue(t.field(key)!, value);
      }
      expect(c.valuesToRemember, {
        'tiein': 'OP',
        'selfbuy': '是',
        'store': 'mora',
        'format': 'FLAC',
        'extras': ['CUE', 'LOG'],
      });
      c.dispose();
    });

    test("written with the forum's editor instead: nothing to keep", () {
      final json = _twoTemplates();
      final templates = [
        for (final t in json['templates'] as List) {...t as Map<String, dynamic>, 'allow_editor': 1},
      ];
      final c = FormPostController(_definition({...json, 'templates': templates}), fid: 11, en: false);
      c.setValue(c.template!.field('format')!, 'FLAC');
      expect(c.canBypass, isTrue);
      expect(c.valuesToRemember, {'format': 'FLAC'});
      c.bypass = true;
      expect(c.valuesToRemember, isEmpty);
      c.dispose();
    });

    test('filled: only the empty fields, only with what they still take; taken out in one go, what was changed since '
        'stays', () {
      final c = music();
      final t = c.template!;
      expect(c.canFillLastValues, isFalse, reason: 'nothing remembered');
      c
        ..setValue(t.field('format')!, 'WAV')
        ..lastValues = {
          1: {
            'tiein': 'OP',
            'format': 'FLAC',
            'selfbuy': '是',
            'extras': ['CUE', 'BK'],
            // Not a choice of the list any more.
            'store': '不存在的商店',
            // Never filled, whatever the file holds.
            'drive': '百度网盘',
            'unzip': 'Unzip-Z9',
            'title': '舊標題',
            'intro': '舊介紹',
            'code': 'ab12',
            // A field the template has no more.
            'gone': 'x',
          },
          2: {'tiein': 'ED'},
        };
      expect(c.canFillLastValues, isTrue);
      expect(c.fillLastValues(), 3);
      expect(c.valueOf(t.field('tiein')!), 'OP');
      expect(c.textController(t.field('tiein')!).text, 'OP');
      expect(c.valueOf(t.field('selfbuy')!), '是');
      expect(c.valueOf(t.field('extras')!), ['CUE', 'BK']);
      expect(c.valueOf(t.field('format')!), 'WAV', reason: 'not empty');
      for (final key in ['store', 'drive', 'unzip', 'title', 'intro', 'code']) {
        expect(formPostValueStr(c.valueOf(t.field(key)!)), isEmpty, reason: key);
      }
      expect((c.canFillLastValues, c.lastValuesFilled), (false, 3));

      // Changed by the member since: kept.
      c
        ..setValue(t.field('tiein')!, 'ED')
        ..undoLastValues();
      expect(c.valueOf(t.field('tiein')!), 'ED');
      expect(c.valueOf(t.field('selfbuy')!), '');
      expect(c.valueOf(t.field('extras')!), isEmpty);
      expect(c.valueOf(t.field('format')!), 'WAV');
      expect((c.lastValuesFilled, c.canFillLastValues), (0, true), reason: 'offered again: the fields are empty again');

      // Again: the fields empty alone.
      expect(c.fillLastValues(), 2);
      expect(c.valueOf(t.field('tiein')!), 'ED');
      // Another template: its own values, nothing to take out.
      c.selectTemplate(2);
      expect((c.lastValuesFilled, c.canFillLastValues), (0, true));
      expect(c.fillLastValues(), 1);
      expect(c.valueOf(c.template!.field('tiein')!), 'ED');
      c.dispose();
    });

    test('a field a condition shows: filled once what shows it is filled; one left hidden is not filled', () {
      final c = music()
        ..lastValues = {
          1: {'store': '其他', 'store_other': 'e-onkyo', 'cddate': '2026-10-16'},
        };
      final t = c.template!;
      expect(c.fillLastValues(), 2);
      expect(c.valueOf(t.field('store_other')!), 'e-onkyo');
      expect(c.valueOf(t.field('cddate')!), '', reason: 'shown only for the store "CD（自抓）"');
      expect(c.hidden, contains('cddate'));
      c.dispose();
    });

    test('a checkbox whose choice kept is blank: filled once, still empty after, and the filling ends', () {
      final json = _json('form_new_music');
      final music = (json['templates'] as List).single as Map<String, dynamic>;
      final definition = _definition({
        ...json,
        'templates': [
          {
            ...music,
            'fields': [
              for (final f in music['fields'] as List)
                if ((f as Map<String, dynamic>)['key'] == 'extras')
                  {
                    ...f,
                    'options': [
                      {'value': ' ', 'label': '空白'},
                    ],
                  }
                else
                  f,
            ],
          },
        ],
      });
      final c = FormPostController(definition, fid: 11, en: false)
        ..lastValues = {
          1: {
            'extras': [' '],
            'tiein': 'OP',
          },
        };
      final t = c.template!;
      expect(c.fillLastValues(), 2);
      expect(c.valueOf(t.field('extras')!), [' ']);
      expect(formPostValueStr(c.valueOf(t.field('extras')!)), isEmpty);
      c.undoLastValues();
      expect(c.valueOf(t.field('extras')!), isEmpty);
      expect(c.valueOf(t.field('tiein')!), '');
      c.dispose();
    });

    test('a group shown one by one that only the values showed: not shown after the undo; one the member showed '
        'stays', () {
      final json = _json('form_new_music');
      final music = (json['templates'] as List).single as Map<String, dynamic>;
      final definition = _definition({
        ...json,
        'templates': [
          {
            ...music,
            'fields': [
              for (final f in music['fields'] as List)
                if (RegExp(r'^(format|size)[23]$').hasMatch((f as Map<String, dynamic>)['key'] as String))
                  {...f, 'more': 1}
                else
                  f,
            ],
          },
        ],
      });
      final c = FormPostController(definition, fid: 11, en: false)
        ..lastValues = {
          1: {'format': 'FLAC', 'format2': 'MP3', 'size2': '100 MB', 'format3': 'WAV'},
        };
      final t = c.template!;
      expect(c.more?.groups, [
        ['format2', 'size2'],
        ['format3', 'size3'],
      ]);
      expect(c.openMoreGroup(), 'format2');
      expect((c.moreShown(0), c.moreShown(1)), (true, false));
      expect(c.fillLastValues(), 4);
      expect((c.moreShown(0), c.moreShown(1)), (true, true));
      c.undoLastValues();
      expect(c.valueOf(t.field('format3')!), '');
      expect((c.moreShown(0), c.moreShown(1)), (true, false));

      // Written in since: the group stays.
      expect(c.fillLastValues(), 4);
      c
        ..setValue(t.field('size3')!, '1 GB')
        ..undoLastValues();
      expect(c.valueOf(t.field('format3')!), '');
      expect(c.moreShown(1), isTrue);
      c.dispose();
    });
  });

  group('C. the store', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('tsdm_form_last_'));
    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    FormPostLastValuesStore store({int maxForums = FormPostLastValuesStore.defaultMaxForums}) =>
        FormPostLastValuesStore(directory: () async => Directory('${tmp.path}/last'), maxForums: maxForums);

    test('a file per account, written whole, read back by the next start, never by another account', () async {
      final a = store()
        ..remember(1001, 11, template: 1, typeId: '5', values: {'format': 'FLAC'})
        ..remember(
          1001,
          11,
          template: 2,
          typeId: null,
          values: {
            'extras': ['CUE'],
          },
        )
        ..remember(1000, 12, template: 3, typeId: '7', values: {'tiein': 'OP'});
      await a.pendingWrites;
      final files = Directory('${tmp.path}/last').listSync().map((e) => e.path.split(Platform.pathSeparator).last);
      expect(files.toSet(), {'1000.json', '1001.json'}, reason: 'no temporary file left behind');

      final b = store();
      final bob = (await b.load(1001, 11))!;
      expect((bob.template, bob.typeId), (2, null), reason: 'the last thread sent');
      expect(bob.values, {
        1: {'format': 'FLAC'},
        2: {
          'extras': ['CUE'],
        },
      });
      expect(await b.load(1001, 12), isNull, reason: 'another forum');
      expect((await b.load(1000, 12))?.typeId, '7');
      // The file of another account under this name is not read.
      File('${tmp.path}/last/1002.json').writeAsStringSync(File('${tmp.path}/last/1001.json').readAsStringSync());
      expect(await store().load(1002, 11), isNull);
    });

    test('a file that does not parse, or of another version: nothing, replaced by the next write', () async {
      Directory('${tmp.path}/last').createSync(recursive: true);
      File(
        '${tmp.path}/last/1001.json',
      ).writeAsStringSync('{"v":1,"uid":1001,"forums":{"11":{"tpl":1,"values":{"1":{"fo');
      final s = store();
      expect(await s.load(1001, 11), isNull);
      s.remember(1001, 11, template: 1, typeId: null, values: {'format': 'FLAC'});
      await s.pendingWrites;
      expect((await store().load(1001, 11))?.values, {
        1: {'format': 'FLAC'},
      });
      File('${tmp.path}/last/1001.json').writeAsStringSync(
        jsonEncode({
          'v': 99,
          'uid': 1001,
          'forums': <String, Object>{},
        }),
      );
      expect(await store().load(1001, 11), isNull);
    });

    test('only the forums sent in last are kept beyond the limit', () async {
      var now = DateTime(2026, 12, 9);
      final s = FormPostLastValuesStore(
        directory: () async => Directory('${tmp.path}/last'),
        maxForums: 2,
        now: () => now = now.add(const Duration(minutes: 1)),
      );
      for (final fid in [11, 12, 13]) {
        s.remember(1001, fid, template: 1, typeId: null, values: {'format': '$fid'});
      }
      await s.pendingWrites;
      final again = FormPostLastValuesStore(directory: () async => Directory('${tmp.path}/last'));
      expect(await again.load(1001, 11), isNull);
      expect((await again.load(1001, 12))?.values[1], {'format': '12'});
      expect((await again.load(1001, 13))?.values[1], {'format': '13'});
    });

    test(
      'forgotten: the file goes; a late write of an editor still open is refused until the account reads again',
      () async {
        final s = store()..remember(1001, 11, template: 1, typeId: null, values: {'format': 'FLAC'});
        await s.pendingWrites;
        // What a crash between the write and its rename would leave.
        File('${tmp.path}/last/1001.json.tmp').writeAsStringSync('{}');
        s.forget(1001);
        await s.pendingWrites;
        expect(Directory('${tmp.path}/last').listSync(), isEmpty);
        s.remember(1001, 11, template: 1, typeId: null, values: {'format': 'WAV'});
        await s.pendingWrites;
        expect(File('${tmp.path}/last/1001.json').existsSync(), isFalse);
        expect(await s.load(1001, 11), isNull);
        s.remember(1001, 11, template: 1, typeId: null, values: {'format': 'WAV'});
        await s.pendingWrites;
        expect((await store().load(1001, 11))?.values[1], {'format': 'WAV'});
      },
    );

    test('nothing it keeps is logged, not even from a file that does not parse', () async {
      talker.cleanHistory();
      Directory('${tmp.path}/last').createSync(recursive: true);
      File(
        '${tmp.path}/last/1000.json',
      ).writeAsStringSync('{"v":1,"uid":1000,"forums":{"11":{"tpl":1,"values":Q7-SECRET');
      final s = store();
      expect(await s.load(1000, 11), isNull);
      s
        ..remember(1001, 11, template: 1, typeId: '5', values: {'tiein': 'Tiein-Q7'})
        ..forget(1001);
      await s.pendingWrites;
      final log = talker.history.map((e) => e.generateTextMessage()).join('\n');
      expect(log, contains('form post last values'), reason: 'the file that does not parse is told');
      expect(log, isNot(contains('Q7')));
    });

    test('an account removed from the device: its file goes', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final storage = StorageProvider(db, {}, {});
      final s = store();
      getIt.registerSingleton<FormPostLastValuesStore>(s);
      addTearDown(getIt.reset);
      s.remember(1001, 11, template: 1, typeId: null, values: {'format': 'FLAC'});
      await s.pendingWrites;
      await storage.deleteCookieByUid(1001);
      await s.pendingWrites;
      expect(File('${tmp.path}/last/1001.json').existsSync(), isFalse);
    });
  });

  group('D. the editor of a new thread', () {
    late AppDatabase db;
    late SettingsRepository settings;
    late _Forum forum;
    late SettingsBloc settingsBloc;
    late FormPostLastValuesStore last;

    setUp(() async {
      TsdmAppApi.reset();
      FloodControl.reset();
      FormPostRepository.resetAbsence();
      db = AppDatabase(NativeDatabase.memory());
      final storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      forum = _Forum();
      last = FormPostLastValuesStore.memory();
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerSingleton<LocalDraftStore>(LocalDraftStore.memory())
        ..registerSingleton<RecentEmojiStore>(RecentEmojiStore.memory())
        ..registerSingleton<FormPostLastValuesStore>(last)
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

    Future<void> pump(WidgetTester tester, {ChineseDisplayMode display = ChineseDisplayMode.off}) async {
      tester.view
        ..physicalSize = const Size(1000, 4000)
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
            builder: (_, state) => PostEditPage(
              editType: PostEditType.newThread,
              fid: state.pathParameters['fid']!,
              tid: null,
              pid: null,
            ),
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
              child: MaterialApp.router(
                routerConfig: router,
                scaffoldMessengerKey: snackbarKey,
                // Where the app puts it: above every page.
                builder: (_, child) => ChineseDisplayHost(mode: display, child: child!),
              ),
            ),
          ),
        ),
      );
      unawaited(
        router.pushNamed(
          ScreenPaths.editPost,
          pathParameters: {'editType': '${PostEditType.newThread.index}', 'fid': '11'},
        ),
      );
      await _settle(tester);
    }

    Future<void> choose(WidgetTester tester, String label, String item) async {
      await tester.tap(
        find.ancestor(
          of: find.textContaining(RegExp('^${RegExp.escape(label)}( \\*)?\$')),
          matching: find.byType(DropdownButtonFormField<String>),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(item).last);
      await tester.pumpAndSettle();
    }

    Future<void> chooseTemplate(WidgetTester tester, String name) async {
      await tester.tap(find.byType(DropdownButtonFormField<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    Future<void> chooseType(WidgetTester tester, String name) async {
      await tester.tap(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '貼文分類'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    /// Fill the music form as a member sharing an album does, then send it: the preview, the confirmation. Not
    /// [answered]: the forum holds its answer ([_Forum.hold]), the page goes on sending.
    Future<void> fillAndSend(WidgetTester tester, {bool answered = true}) async {
      await chooseTemplate(tester, _second);
      await chooseType(tester, '其他');
      await tester.enterText(_field('标题'), 'AP290 測試');
      await tester.enterText(_field('作品名称'), 'Tiein-Q7');
      await choose(tester, '网盘', '百度网盘');
      await tester.tap(find.widgetWithText(ChoiceChip, '是'));
      await tester.enterText(_field('文件格式'), 'FLAC');
      await tester.tap(find.widgetWithText(FilterChip, 'CUE'));
      await tester.enterText(_field('介绍'), '介紹');
      await tester.enterText(_field('网盘链接'), 'https://pan.baidu.com/s/1abc');
      await tester.enterText(_field('提取码'), 'ab12');
      await tester.enterText(_field('解压密码'), 'Unzip-Z9');
      await tester.enterText(_field('书名'), '书');
      await tester.enterText(_field('小说作者'), '作者');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('post-edit-publish')));
      await _settle(tester);
      await tester.tap(find.text('確定').last);
      if (answered) {
        await _settle(tester);
        return;
      }
      // Real time for the request to reach the forum, and the frames meanwhile (the page shows it is sending: it
      // never settles).
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('a thread taken: its template, its thread type and the values safe to fill in again kept for the '
        'account and the forum; nothing of the title, the post, the link, its code and drive or the archive password', (
      tester,
    ) async {
      await pump(tester);
      await fillAndSend(tester);
      expect(forum.posts.last.$1.queryParameters['topicsubmit'], 'yes');
      await last.pendingWrites;
      final kept = (await last.load(1001, 11))!;
      expect((kept.template, kept.typeId), (2, '5'));
      expect(kept.values, {
        2: {
          'tiein': 'Tiein-Q7',
          'selfbuy': '是',
          'format': 'FLAC',
          'extras': ['CUE'],
        },
      });
      expect(await last.load(1000, 11), isNull, reason: 'kept for the account that sent it');
      await _unpump(tester);
    });

    testWidgets('the page left while the forum holds its answer, the thread taken after: kept all the same', (
      tester,
    ) async {
      final hold = forum.hold = Completer<void>();
      await pump(tester);
      await fillAndSend(tester, answered: false);
      expect(forum.posts.last.$1.queryParameters['topicsubmit'], 'yes', reason: 'sent, its answer held');

      // The back button while sending: asked, and left.
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('仍在送出，離開後無法得知結果，確定離開？'), findsOneWidget);
      await tester.tap(find.text('確定').last);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(PostEditPage), findsNothing);
      expect(find.text('below the editor'), findsOneWidget);
      await last.pendingWrites;
      expect(await last.load(1001, 11), isNull, reason: 'not taken yet');

      // Taken, the page gone.
      hold.complete();
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await last.pendingWrites;
      final kept = await last.load(1001, 11);
      expect((kept?.template, kept?.typeId), (2, '5'));
      expect(kept?.values, {
        2: {
          'tiein': 'Tiein-Q7',
          'selfbuy': '是',
          'format': 'FLAC',
          'extras': ['CUE'],
        },
      });
      await _unpump(tester);
    });

    testWidgets('refused by the forum: nothing kept', (tester) async {
      forum.write = 'write_v13_formpost_error';
      await pump(tester);
      await fillAndSend(tester);
      expect(forum.posts.last.$1.queryParameters['topicsubmit'], 'yes', reason: 'sent, and refused');
      await last.pendingWrites;
      expect(await last.load(1001, 11), isNull);
      await _unpump(tester);
    });

    testWidgets('the next thread here: the template and the thread type sent last chosen; the values fill the empty '
        'fields only, and one tap takes them out', (tester) async {
      last.remember(
        1001,
        11,
        template: 2,
        typeId: '5',
        values: {
          'tiein': 'OP',
          'format': 'FLAC',
          'selfbuy': '是',
          'extras': ['CUE'],
          // Never filled, whatever the file holds.
          'drive': '百度网盘',
          'unzip': 'Unzip-Z9',
        },
      );
      await pump(tester);
      expect(_template(tester), 2);
      expect(_threadType(tester), '其他');
      expect(_bar, findsOneWidget);
      expect(_textOf(tester, '作品名称'), isEmpty, reason: 'nothing filled before the member asks');

      await tester.enterText(_field('文件格式'), 'WAV');
      await tester.tap(_fill);
      await tester.pumpAndSettle();
      expect(_textOf(tester, '作品名称'), 'OP');
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '是')).selected, isTrue);
      expect(tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'CUE')).selected, isTrue);
      expect(_chosen(tester, '网盘'), '', reason: 'the forum chooses it from the link pasted');
      expect(_textOf(tester, '文件格式'), 'WAV', reason: 'not empty');
      expect(_textOf(tester, '解压密码'), isEmpty);
      expect(_fill, findsNothing);
      expect(find.descendant(of: _bar, matching: find.textContaining('3')), findsOneWidget);

      await tester.tap(_undo);
      await tester.pumpAndSettle();
      expect(_textOf(tester, '作品名称'), isEmpty);
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '是')).selected, isFalse);
      expect(tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'CUE')).selected, isFalse);
      expect(_textOf(tester, '文件格式'), 'WAV');
      expect(_fill, findsOneWidget);
      await _unpump(tester);
    });

    testWidgets('a template the forum no longer offers: the first one, without a word', (tester) async {
      last
        ..remember(1001, 11, template: 1, typeId: null, values: {'tiein': 'OP'})
        ..remember(1001, 11, template: 9, typeId: '5', values: {'tiein': 'ED'});
      await pump(tester);
      expect(_template(tester), 1);
      expect(find.byType(SnackBar), findsNothing);
      expect(_threadType(tester), '其他');
      await tester.tap(_fill);
      await tester.pumpAndSettle();
      expect(_textOf(tester, '作品名称'), 'OP');
      await _unpump(tester);
    });

    testWidgets(
      "the thread types in the script the member reads the forum in; the forum's own name compared",
      (
        tester,
      ) async {
        ChineseDisplay.instance.useConverters(
          s2t: ChineseConverter.parse(File('assets/text/opencc/s2t.txt').readAsStringSync()),
        );
        addTearDown(ChineseDisplay.instance.useConverters);
        // The type 3 named in Simplified Chinese, in the list and in the choices of its input.
        forum.postForm = {
          ...forum.postForm,
          'types': jsonDecode(jsonEncode(_types()).replaceAll('年度分享', '动画分享')) as Map<String, dynamic>,
        };
        last.remember(1001, 11, template: 2, typeId: '3', values: const {});
        await pump(tester, display: ChineseDisplayMode.traditional);
        expect(_threadType(tester), '動畫分享');

        await tester.tap(find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == '貼文分類'));
        await tester.pumpAndSettle();
        final tile = find.widgetWithText(SelectableListTile, '動畫分享');
        expect(tile, findsOneWidget);
        expect(find.text('动画分享'), findsNothing);
        expect(tester.widget<SelectableListTile>(tile).selected, isTrue, reason: "compared by the forum's own name");
        await tester.tap(find.widgetWithText(SelectableListTile, '其他'));
        await tester.pumpAndSettle();
        expect(_threadType(tester), '其他');
        await _unpump(tester);
      },
    );

    testWidgets("another account's values: nothing chosen, nothing offered", (tester) async {
      last.remember(1000, 11, template: 2, typeId: '5', values: {'tiein': 'OP'});
      await pump(tester);
      expect(_template(tester), 1);
      expect(_threadType(tester), isNot('其他'));
      expect(_bar, findsNothing);
      await _unpump(tester);
    });

    testWidgets('read after the form came: the template chosen while nothing is written, the values offered either '
        'way', (tester) async {
      final tmp = Directory.systemTemp.createTempSync('tsdm_form_last_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      // The file as the store writes it, written here: the store's own write would wait on the frames.
      File('${tmp.path}${Platform.pathSeparator}1001.json').writeAsStringSync(
        jsonEncode({
          'v': FormPostLastValuesStore.formatVersion,
          'uid': 1001,
          'forums': {
            '11': {
              'tpl': 2,
              'type': '5',
              'at': 0,
              'values': {
                '2': {'tiein': 'OP'},
              },
            },
          },
        }),
      );
      for (final typed in [false, true]) {
        final gate = Completer<void>();
        await getIt.unregister<FormPostLastValuesStore>();
        getIt.registerSingleton<FormPostLastValuesStore>(
          FormPostLastValuesStore(
            directory: () async {
              await gate.future;
              return tmp;
            },
          ),
        );
        await pump(tester);
        expect(_template(tester), 1, reason: 'not read yet');
        expect(_bar, findsNothing);
        if (typed) await tester.enterText(_field('文件格式'), 'WAV');
        gate.complete();
        // The file read, a step of real work at a time with the frames between.
        for (var i = 0; i < 100 && _threadType(tester) != '其他'; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(_template(tester), typed ? 1 : 2, reason: typed ? 'written in already' : 'nothing written yet');
        expect(_threadType(tester), '其他');
        expect(_textOf(tester, '文件格式'), typed ? 'WAV' : isEmpty);
        // The values of the template sent last: offered in it alone.
        expect(_bar, typed ? findsNothing : findsOneWidget);
        await _unpump(tester);
      }
    });
  });
}
