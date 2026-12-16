/// The form of the forms plugin (`formpost` 2.9.0, `plugin.php?id=formpost:app&op=form`) as the app reads it, and how
/// the app asks for it ([FormPostRepository.probe]).
///
/// The answers are the plugin's own (test/data/formpost, recorded on a test forum and de-identified). Reading is
/// lenient: keys missing, numbers as text, an unknown field type, the checkbox default in either shape. A forum
/// without the plugin's API (no plugin, an older one, the plugin off) is not asked again for an hour; a refusal
/// (`login`, `perm`) is told; an answer for another account is an identity change. A write refused for a stale form
/// hash (the forum's HTTP 503 page) asks the form again and is sent once more; the form then refused (the session
/// ended) is told with the plugin's words. A page that is not the plugin's is no stale form hash.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/formpost/$name.json').readAsStringSync()) as Map<String, dynamic>;

/// A fake forum answering the plugin's requests from [answers] (by a part of the url), recording them.
final class _Forum {
  _Forum(this.answers);

  final Map<String, FormPostHttp? Function(String url, Map<String, String>? body)> answers;
  final gets = <String>[];
  final posts = <(String, Map<String, String>)>[];

  FormPostHttp? _answer(String url, Map<String, String>? body) {
    for (final MapEntry(:key, :value) in answers.entries) {
      if (url.contains(key)) return value(url, body);
    }
    return (status: 404, data: '<html>404</html>');
  }

  FormPostRepository repo({int uid = 1001, int Function()? current}) => FormPostRepository(
    currentUid: current ?? () => uid,
    get: (url) async {
      gets.add(url);
      return _answer(url, null);
    },
    post: (url, body) async {
      posts.add((url, body));
      return _answer(url, body);
    },
  );
}

FormPostHttp? _ok(Map<String, dynamic> json) => (status: 200, data: json);

void main() {
  setUp(FormPostRepository.resetAbsence);
  tearDown(() => FormPostRepository.now = DateTime.now);

  group('A. the form of a forum', () {
    test('the music template: fields, choices, conditions, widths, the price, the tags', () {
      final d = FormPostDefinition.fromJson(_json('form_new_music'))!;
      expect(d.uid, 1001);
      expect(d.formHash, 'XXXXXXXX');
      expect(d.fid, 11);
      expect(d.guard, isTrue);
      expect(d.modBypass, isFalse);
      expect(d.templates, hasLength(1));
      final t = d.templates.single;
      expect(t.id, 1);
      expect(t.fetch, 1);
      expect(t.readsPage, isTrue);
      expect(t.priceMode, FormPostPriceMode.member);
      expect(t.allowEditor, isFalse);
      expect(t.en, isTrue);
      expect(t.titleKey, 'title');
      expect(t.nameIn(en: true), 'Music Share (Cloud Drive)');
      expect(t.nameIn(en: false), '資源分享（網盤）');
      expect(t.fields.map((f) => f.key), containsAllInOrder(['h_basic', 'title', 'drive', 'store', 'store_other']));
      expect(t.field('h_basic'), isNull, reason: 'a heading holds no value');
      final title = t.field('title')!;
      expect(title.type, FormPostFieldType.text);
      expect(title.required, isTrue);
      expect(title.maxLength, 80);
      expect(title.fill, isTrue);
      final store = t.field('store_other')!;
      expect(store.showif, 'store=其他');
      expect(t.field('cddate')!.half, isTrue);
      final drive = t.field('drive')!;
      expect(drive.type, FormPostFieldType.select);
      expect(drive.options.map((o) => o.value), ['百度网盘', 'MEGA', 'Google Drive', 'OneDrive', '其他']);
      expect(drive.options.first.labelIn(en: true), 'Baidu Netdisk');
      expect(drive.options[1].labelIn(en: true), 'MEGA', reason: 'no English label: the Chinese one');
      final extras = t.field('extras')!;
      expect(extras.type, FormPostFieldType.checkbox);
      expect(extras.initialValue(), isEmpty);
      expect(t.field('format')!.options, hasLength(6), reason: 'suggestions of a text field');
      expect(t.field('intro')!.isMultiline, isTrue);
      expect(t.field('link')!.type, FormPostFieldType.url);
      expect(title.labelIn(en: true), 'Title');
      expect(t.field('tiein')!.placeholderIn(en: true), 'Optional, e.g. XXX OP / ED');
      expect(d.price.max, 0);
      expect(d.price.min, 2);
      expect(d.price.tax, 0.2);
      expect(d.price.unit, '天使币');
      final tag = d.bookTag!;
      expect(tag.label1, '书名');
      expect(tag.label2En, 'Author');
      expect(tag.required1 && tag.required2, isTrue);
      expect(tag.names, {'fpbt_book', 'fpbt_author'});
      expect(tag.max1, 80);
      expect(d.userTemplateMax, 30);
      expect(d.userTemplateMaxLength, 10000);
      expect(d.isUsed, isTrue);
      // What the forum fills in from a share text before it checks (test_1447): the drives it knows the addresses of,
      // the links of the template with their codes and drives.
      expect(d.drives.map((e) => e.id), ['baidu', 'quark', 'aliyun', 'mega', 'gdrive', 'onedrive']);
      expect(d.drives.first.hosts, ['pan.baidu.com', 'yun.baidu.com']);
      expect(d.drives.first.suffixes, isEmpty);
      expect(d.drives.last.suffixes, ['.sharepoint.com']);
      expect(t.share!.map((g) => (g.n, g.link, g.code, g.drive)), [
        (1, 'link', 'code', 'drive'),
        (2, 'link2', 'code2', 'drive2'),
        (3, 'link3', 'code3', 'drive3'),
      ]);
      for (final g in t.share!) {
        expect(g.options, {
          'baidu': '百度网盘',
          'mega': 'MEGA',
          'gdrive': 'Google Drive',
          'onedrive': 'OneDrive',
          '_other': '其他',
        });
      }
    });

    test('a forum without templates nor tags has nothing to draw; one with tags alone draws them', () {
      final none = FormPostDefinition.fromJson(_json('form_new_none'))!;
      expect(none.templates, isEmpty);
      expect(none.bookTag, isNull);
      expect(none.isUsed, isFalse);
      final tags = FormPostDefinition.fromJson(_json('form_new_booktag'))!;
      expect(tags.templates, isEmpty);
      expect(tags.bookTag!.required2, isFalse);
      expect(tags.bookTag!.hint1, '填专辑名，不用写卷数');
      expect(tags.isUsed, isTrue);
    });

    test('the form of an edit is read alike (the app edits form threads with the forum editor)', () {
      final d = FormPostDefinition.fromJson(_json('form_edit'))!;
      expect(d.templates.single.id, 1);
      expect(d.bookTag!.value1, 'AP290書');
      // The edit of a reply: no form at all.
      final reply = FormPostDefinition.fromJson(_json('form_edit_reply'))!;
      expect(reply.templates, isEmpty);
      expect(reply.isUsed, isFalse);
    });

    test('lenient: numbers as text, keys missing, an unknown type, the checkbox default in either shape', () {
      final d = FormPostDefinition.fromJson({
        'ok': '1',
        'api': '1',
        'uid': '1001',
        'templates': [
          {
            'id': '3',
            'name': 'T',
            'fields': [
              {'key': 'a', 'type': 'stars', 'required': '1', 'maxlength': '12'},
              {
                'key': 'b',
                'type': 'checkbox',
                'default': '',
                'default_list': ['x'],
                'options': [
                  {'value': 'x', 'label': 'X'},
                  {'value': 'y'},
                ],
              },
              {
                'key': 'c',
                'type': 'checkbox',
                'default': ['y'],
                'options': ['x', 'y'],
              },
              {
                'key': 'd',
                'type': 'checkbox',
                'default': 'x,y',
                'options': ['x', 'y'],
              },
              {
                'key': 'e',
                'type': 'select',
                'default': 'z',
                'options': ['x'],
              },
              {'type': 'text'},
              {'key': 'a', 'type': 'text'},
            ],
          },
          {'id': 0, 'fields': <Object?>[]},
          {
            'id': 4,
            'fields': [
              {'key': 'h', 'type': 'heading'},
            ],
          },
        ],
      })!;
      expect(d.uid, 1001);
      expect(d.guard, isFalse);
      expect(d.bookTag, isNull);
      expect(d.price.max, 0);
      expect(d.userTemplateMax, 30);
      expect(d.templates.map((t) => t.id), [3], reason: 'no id, or nothing to fill: left out');
      final t = d.templates.single;
      expect(t.fields.map((f) => f.key), ['a', 'b', 'c', 'd', 'e'], reason: 'no key, or a key twice: left out');
      expect(t.field('a')!.type, FormPostFieldType.text);
      expect(t.field('a')!.required, isTrue);
      expect(t.field('a')!.maxLength, 12);
      expect(t.field('b')!.initialValue(), ['x']);
      expect(t.field('b')!.options.last.label, 'y');
      expect(t.field('c')!.initialValue(), ['y']);
      expect(t.field('d')!.initialValue(), ['x', 'y']);
      expect(t.field('e')!.initialValue(), '', reason: 'a default that is no choice');
      expect(t.priceMode, FormPostPriceMode.none);
      expect(t.share, isNull, reason: 'no share: the links are paired by their keys');
      expect(d.drives, isEmpty, reason: 'no drives: no address is a drive one');
    });

    test('lenient: share groups and drives of a shape the plugin never answers are left out, nothing thrown', () {
      final d = FormPostDefinition.fromJson({
        'ok': 1,
        'api': 1,
        'drives': [
          {
            'id': 'baidu',
            'hosts': [
              'pan.baidu.com',
              7,
              null,
              ['x'],
            ],
            'sfx': '.baidu.com',
          },
          {
            'hosts': ['mega.nz'],
          },
          'mega',
        ],
        'templates': [
          {
            'id': 1,
            'fields': [
              {'key': 'link', 'type': 'url'},
            ],
            'share': [
              {
                'n': '2',
                'link': 'link2',
                'code': 'code2',
                'drive': 'drive2',
                'opts': {
                  'baidu': '百度网盘',
                  'mega': ['MEGA'],
                  'gdrive': null,
                  '_other': 3,
                },
              },
              {'n': 1, 'code': 'code'},
              'link',
              // A group without a drive: the plugin's empty array for its choices.
              {'n': 1, 'link': 'link', 'drive': <Object?>[], 'opts': <Object?>[]},
            ],
          },
          {
            'id': 2,
            'fields': [
              {'key': 'link', 'type': 'url'},
            ],
            'share': 'link',
          },
          {
            'id': 3,
            'fields': [
              {'key': 'link', 'type': 'url'},
            ],
            'share': null,
          },
          {
            'id': 4,
            'fields': [
              {'key': 'a', 'type': 'text'},
            ],
            'share': <Object?>[],
          },
        ],
      })!;
      expect(d.drives.map((e) => e.id), ['baidu'], reason: 'no id: left out');
      expect(d.drives.single.hosts, ['pan.baidu.com', '7']);
      expect(d.drives.single.suffixes, isEmpty);
      final share = d.templates.first.share!;
      expect(share.map((g) => (g.n, g.link, g.code, g.drive)), [
        (2, 'link2', 'code2', 'drive2'),
        (1, 'link', '', ''),
      ], reason: 'no link: left out');
      expect(share.first.options, {'baidu': '百度网盘', '_other': '3'});
      expect(share.last.options, isEmpty);
      // Not a list (a text, null): read as none, the links then paired by their keys (`formPostUndecided`, test_1447).
      expect(d.templates[1].share, isNull, reason: 'share a text');
      expect(d.templates[2].share, isNull, reason: 'share null');
      expect(d.templates[3].share, isEmpty, reason: 'a template without links of drives: an empty list');
    });

    test('a number no answer of the plugin holds (NaN, an infinity): 0, nothing thrown', () {
      for (final v in <Object>['NaN', 'Infinity', '-Infinity', '1e400', double.nan, double.infinity]) {
        expect(formPostInt(v), 0, reason: '$v');
        expect(formPostDouble(v), 0, reason: '$v');
        expect(formPostFlag(v), isFalse, reason: '$v');
      }
      expect(formPostText(double.infinity), 'Infinity');
      expect((formPostInt('12'), formPostInt(' 1.9 '), formPostInt('0x10'), formPostInt(true)), (12, 1, 16, 1));
      expect((formPostDouble('0.2'), formPostDouble(3)), (0.2, 3.0));
      expect(
        FormPostDefinition.fromJson({
          ..._json('form_new_music'),
          'price': {'max': 'Infinity', 'min': 'NaN', 'tax': '1e400', 'unit': '天使币'},
        })?.price,
        isNotNull,
      );
    });

    test('not a form: no api, ok 0', () {
      expect(FormPostDefinition.fromJson(_json('form_login')), isNull);
      expect(FormPostDefinition.fromJson({'ok': 1, 'templates': <Object?>[]}), isNull);
      expect(FormPostDefinition.fromJson({'ok': 1, 'api': 1}), isNull);
      expect(FormPostDefinition.fromJson(_json('post_v16_newthread_formpost')), isNull);
    });
  });

  group('B. asking the forum', () {
    test('the form, its form hash kept for the writes', () async {
      final forum = _Forum({'op=form': (_, _) => _ok(_json('form_new_music'))});
      final probe = await forum.repo().probe('11');
      expect(probe, isA<FormPostAvailable>());
      expect(forum.gets.single, endsWith('plugin.php?id=formpost:app&op=form&fid=11'));
      expect(forum.gets.single, isNot(contains('tsdmapp')));
    });

    for (final (what, answer) in <(String, FormPostHttp)>[
      ('the 404 of a missing plugin file', (status: 404, data: 'Not Found')),
      ('the forum page "plugin not found"', (status: 200, data: '<html><div id="messagetext">插件不存在或已关闭</div></html>')),
      ('the plugin switched off', (status: 200, data: {'ok': 0, 'code': 'off', 'error': '表单发帖已关闭'})),
    ]) {
      test('no API: $what; not asked again for an hour', () async {
        var clock = DateTime(2026, 12, 8, 10);
        FormPostRepository.now = () => clock;
        final forum = _Forum({'op=form': (_, _) => answer});
        final repo = forum.repo();
        expect(await repo.probe('11'), isA<FormPostAbsent>());
        expect(await repo.probe('12'), isA<FormPostAbsent>());
        expect(forum.gets, hasLength(1));
        clock = clock.add(const Duration(minutes: 59));
        expect(await forum.repo().probe('11'), isA<FormPostAbsent>());
        expect(forum.gets, hasLength(1));
        clock = clock.add(const Duration(minutes: 2));
        await forum.repo().probe('11');
        expect(forum.gets, hasLength(2), reason: 'asked again after an hour');
      });
    }

    // Not the plugin telling it is not there: a page of a moment (maintenance, the sign-in page of a Wi-Fi), JSON of
    // something else, a refusal without a code.
    test('no answer at all, or an error of a moment: no form this time, asked again next time', () async {
      for (final answer in <FormPostHttp?>[
        null,
        (status: 502, data: '<html>Bad Gateway</html>'),
        (status: 200, data: '<html>站点维护中</html>'),
        (status: 200, data: {'ok': 1, 'type': 'post'}),
        (status: 200, data: {'ok': 0, 'error': '参数不对'}),
      ]) {
        FormPostRepository.resetAbsence();
        final forum = _Forum({'op=form': (_, _) => answer});
        expect(await forum.repo().probe('11'), isA<FormPostUnanswered>());
        expect(await forum.repo().probe('11'), isA<FormPostUnanswered>());
        expect(forum.gets, hasLength(2), reason: '$answer');
      }
    });

    test('refused: login and perm, with the plugin words', () async {
      for (final name in ['form_login', 'form_perm']) {
        final forum = _Forum({'op=form': (_, _) => _ok(_json(name))});
        final probe = await forum.repo().probe('11');
        expect(probe, isA<FormPostRefused>());
        final refused = probe as FormPostRefused;
        expect(refused.code, _json(name)['code']);
        expect(refused.message, _json(name)['error']);
      }
    });

    test('served to another account, or the account changed meanwhile: an identity change', () async {
      final other = _Forum({'op=form': (_, _) => _ok(_json('form_new_music'))});
      await expectLater(other.repo(uid: 1000).probe('11'), throwsA(isA<IdentityChangedException>()));
      var uid = 1001;
      final changing = _Forum({
        'op=form': (_, _) {
          uid = 1002;
          return _ok(_json('form_new_music'));
        },
      });
      await expectLater(changing.repo(current: () => uid).probe('11'), throwsA(isA<IdentityChangedException>()));
    });
  });

  group('C. writes and a stale form hash', () {
    test('the forum 503 page of a stale form hash: the form asked again, the write sent once more', () async {
      var forms = 0;
      final forum = _Forum({
        'op=form': (_, _) {
          forms++;
          return _ok({..._json('form_new_music'), 'formhash': 'YYYYYYY$forms'});
        },
        'formpost:preview': (_, body) =>
            body!['formhash'] == 'YYYYYYY2' ? _ok(_json('preview_ok')) : (status: 503, data: '<html>503</html>'),
      });
      final repo = forum.repo();
      await repo.probe('11');
      final preview = await repo.preview(fid: '11', template: 1, fields: const [('fp[title]', 'x')]);
      expect(preview.subject, startsWith('[mora自购]'));
      expect(forum.posts.map((p) => p.$2['formhash']), ['YYYYYYY1', 'YYYYYYY2']);
      expect(forms, 2);
      final body = forum.posts.last.$2;
      expect(body['fp_preview'], '1');
      expect(body['fid'], '11');
      expect(body['tid'], '0');
      expect(body['fp_tpl'], '1');
      expect(body['fp[title]'], 'x');
      expect(body.containsKey('fp_lang'), isFalse);
    });

    test('stale twice: told, not sent a third time', () async {
      final forum = _Forum({
        'op=form': (_, _) => _ok(_json('form_new_music')),
        'formpost:preview': (_, _) => (status: 200, data: {'ok': 0, 'code': 'stale', 'error': '页面已过期，请重新整理'}),
      });
      final repo = forum.repo();
      await repo.probe('11');
      await expectLater(
        repo.preview(fid: '11', template: 1, fields: const []),
        throwsA(isA<FormPostRequestFailed>()),
      );
      expect(forum.posts, hasLength(2));
    });

    test(
      'the session ended meanwhile: the 503 page, then the form refused to the guest; told why, not sent again',
      () async {
        var forms = 0;
        final forum = _Forum({
          'op=form': (_, _) => forms++ == 0 ? _ok(_json('form_new_music')) : _ok(_json('form_login')),
          'formpost:preview': (_, _) => (status: 503, data: '<html>503</html>'),
        });
        final repo = forum.repo();
        await repo.probe('11');
        await expectLater(
          repo.preview(fid: '11', template: 1, fields: const []),
          throwsA(
            isA<FormPostRequestFailed>()
                .having((e) => e.message, 'message', _json('form_login')['error'])
                .having((e) => e.code, 'code', 'login'),
          ),
        );
        expect(forms, 2);
        expect(forum.posts, hasLength(1));
        expect(forum.gets.last, endsWith('op=form&fid=11'));
      },
    );

    test(
      'the session ended meanwhile, a write in English: the form asked again in English, its refusal told so',
      () async {
        var forms = 0;
        final forum = _Forum({
          // The plugin's English (`en_out`) only when the request asks for it.
          'op=form': (url, _) => forms++ == 0
              ? _ok(_json('form_new_music'))
              : _ok({..._json('form_login'), if (url.endsWith('&fp_lang=en')) 'error': 'Please log in first'}),
          'formpost:preview': (_, _) => (status: 503, data: '<html>503</html>'),
        });
        final repo = forum.repo();
        await repo.probe('11');
        await expectLater(
          repo.preview(fid: '11', template: 1, fields: const [], en: true),
          throwsA(
            isA<FormPostRequestFailed>()
                .having((e) => e.message, 'message', 'Please log in first')
                .having((e) => e.code, 'code', 'login'),
          ),
        );
        expect(forum.gets, [endsWith('op=form&fid=11'), endsWith('op=form&fid=11&fp_lang=en')]);
        expect(forum.posts.single.$2['fp_lang'], 'en');
      },
    );

    test("a page that is not the plugin's (200, no JSON): no stale form hash, failed, never sent again", () async {
      var forms = 0;
      final forum = _Forum({
        'op=form': (_, _) {
          forms++;
          return _ok(_json('form_new_music'));
        },
        'formpost:app&op=tpl_save': (_, _) => (status: 200, data: '<html>Wi-Fi</html>'),
      });
      final repo = forum.repo();
      await repo.probe('11');
      await expectLater(repo.saveUserTemplate(name: 'n', content: 'c'), throwsA(isA<FormPostRequestFailed>()));
      expect(forms, 1);
      expect(forum.posts, hasLength(1));
    });

    test('no answer to a write: failed, never sent again', () async {
      final forum = _Forum({'op=form': (_, _) => _ok(_json('form_new_music')), 'formpost:fetch': (_, _) => null});
      final repo = forum.repo();
      await repo.probe('11');
      await expectLater(repo.fetch(fid: '11', template: 1, url: 'https://x'), throwsA(isA<FormPostRequestFailed>()));
      expect(forum.posts, hasLength(1));
    });

    test('English: the writes ask the plugin to answer in English', () async {
      final forum = _Forum({
        'op=form': (_, _) => _ok(_json('form_new_music')),
        'formpost:fetch': (_, _) => _ok(_json('fetch_ok')),
      });
      final repo = forum.repo();
      await repo.probe('11');
      await repo.fetch(fid: '11', template: 1, url: 'https://mora.jp/x', coverAids: const [5, 6], en: true);
      final body = forum.posts.single.$2;
      expect(body['fp_lang'], 'en');
      expect(body['url'], 'https://mora.jp/x');
      expect(body['cover_aids'], '5,6');
      expect(body['fp_tpl'], '1');
      expect(body['formhash'], 'XXXXXXXX');
    });
  });
}
