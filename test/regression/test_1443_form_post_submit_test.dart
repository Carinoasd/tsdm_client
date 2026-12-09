/// A new thread written in the form of the forms plugin (`formpost` 2.9.0): what the app checks first, what it posts,
/// and how it reads the forum's answers.
///
/// The app checks the required fields and the formats only ([formPostIssues]), on the values as the forum checks them:
/// filled in as it fills them first ([formPostNormalized]: a share text pasted into a link of a drive, the author the
/// production notes name; the plugin's own results in test_1447). The forum's preview has the last word, its errors
/// shown on their fields (`_price` the price, empty the form). The thread is posted through the forum's own form (the
/// post form of the app API) with the preview's title and post and the plugin's fields over it ([PostFormEdits.extra]):
/// `fp_submit`, `fp_tpl`, the values (a checkbox by index, hidden fields left out), the price, the product reader's
/// signatures, the attachments the post shows, the tags (once, over the served ones). Taken: `message_key`
/// `post_newthread_succeed`; the same thread sent again (the earlier attempt went through): the thread it points to,
/// whatever the app knows of the plugin's form, on the forum's web page as well; the form's mark missing (`本版发帖请使用表单`,
/// `ok` 1!) or a check of the plugin: refused.
/// A forum whose plugin is older than 2.9.0 refuses the forum's editor with that text: the browser is offered.
///
/// The plugin's answers of test/data/formpost; nothing is sent.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/form_post/utils/form_post_rules.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_controller.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/post/bloc/post_edit_bloc.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/models/post_form.dart';
import 'package:tsdm_client/features/post/repository/post_edit_repository.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/formpost/$name.json').readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> _tsdmapp(String name) =>
    jsonDecode(File('test/data/tsdmapp/$name.json').readAsStringSync()) as Map<String, dynamic>;

/// The thread a write result [name] goes to.
String _tidOf(String name) => RegExp(r'tid=(\d+)').firstMatch(_json(name)['url'] as String)!.group(1)!;

FormPostDefinition _music() => FormPostDefinition.fromJson(_json('form_new_music'))!;

Response<dynamic> _response(Object? data, {int status = 200}) =>
    Response<dynamic>(requestOptions: RequestOptions(), data: data, statusCode: status);

/// The music form filled as the test forum's accepted thread was.
FormPostController _filled({FormPostDefinition? definition}) {
  final c = FormPostController(definition ?? _music(), fid: 11, en: false);
  final t = c.template!;
  for (final (key, value) in <(String, Object)>[
    ('title', 'AP290 OK906077'),
    ('drive', '百度网盘'),
    ('selfbuy', '是'),
    ('store', 'mora'),
    ('store_other', '藏起来的'),
    ('format', 'FLAC'),
    ('size', '300MB'),
    ('extras', ['CUE', 'LOG']),
    ('intro', '介绍 OK906077\n第二行 [b]粗体[/b]'),
    ('link', 'https://pan.baidu.com/s/1ap290OK906077'),
    ('code', 'ab12'),
    ('proof', '[attachimg]301[/attachimg]'),
  ]) {
    c.setValue(t.field(key)!, value);
  }
  return c;
}

/// A new thread of forum 11 as the editor sends it.
const _info = ThreadPublishInfo(
  formHash: 'XXXXXXXX',
  postTime: '1700000000',
  delAttachOp: '0',
  wysiwyg: '1',
  fid: '11',
  threadType: null,
  checkbox: '0',
  subject: 'preview subject',
  message: 'preview message',
  price: null,
  perm: null,
  save: '',
  options: [],
);

/// The editor's repository over a forum answering the post form with [form] and a write with [write].
final class _Forum {
  _Forum({required this.form, required this.write});

  final Map<String, dynamic> form;
  final Object? Function() write;
  final posts = <(String, Map<String, String>)>[];

  late final repo = PostEditRepository.withTransport(
    currentUid: () => 1001,
    getPage: (url) async =>
        url.contains('tsdmapp=json') ? right(_response(form)) : left(HttpRequestFailedException(502)),
    sendForm: (url, body) async {
      posts.add((url, body));
      return right(_response(write()));
    },
  );
}

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });
  setUp(() {
    TsdmAppApi.reset();
    FloodControl.reset();
    FormPostRepository.resetAbsence();
  });

  group('A. what the app checks before the preview', () {
    test('required fields of the fields shown; the hidden ones not', () {
      final t = _music().templates.single;
      final issues = formPostIssues(t, {}, formPostHidden(t.fields, {}, fid: 11));
      expect(issues.map((e) => (e.key, e.kind)), [
        ('title', FormPostIssueKind.required),
        ('drive', FormPostIssueKind.required),
        ('selfbuy', FormPostIssueKind.required),
        ('intro', FormPostIssueKind.required),
        ('link', FormPostIssueKind.required),
      ]);
      expect(issues.any((e) => e.key == 'link2'), isFalse, reason: 'required, but hidden');
    });

    test('choices, web addresses, numbers, lengths in characters', () {
      const t = FormPostTemplate(
        id: 1,
        name: 't',
        fields: [
          FormPostField(
            key: 's',
            type: FormPostFieldType.select,
            label: 'S',
            options: [FormPostOption(value: 'a', label: 'A')],
          ),
          FormPostField(
            key: 'c',
            type: FormPostFieldType.checkbox,
            label: 'C',
            options: [FormPostOption(value: 'a', label: 'A')],
          ),
          FormPostField(key: 'u', type: FormPostFieldType.url, label: 'U'),
          FormPostField(key: 'n', type: FormPostFieldType.number, label: 'N', maxLength: 1),
          FormPostField(key: 't', type: FormPostFieldType.text, label: 'T', maxLength: 3),
          FormPostField(key: 'ok', type: FormPostFieldType.text, label: 'OK', maxLength: 3),
        ],
      );
      final issues = formPostIssues(t, {
        's': 'b',
        'c': ['a', 'z'],
        'u': 'ftp://x',
        'n': '1.2.3',
        't': 'abcd',
        'ok': '🎵🎵🎵',
      }, const {});
      expect(issues.map((e) => (e.key, e.kind)), [
        ('s', FormPostIssueKind.choice),
        ('c', FormPostIssueKind.choice),
        ('u', FormPostIssueKind.url),
        ('n', FormPostIssueKind.number),
        ('t', FormPostIssueKind.tooLong),
      ]);
      expect(issues.last.max, 3);
      expect(issues.last.length, 4);
      expect(formPostIssues(t, {'u': 'https://example.com/a', 'n': '-1.5'}, const {}), isEmpty);
    });

    test('a share text pasted into a link: checked as the forum fills it in, address, code and drive taken out', () {
      final d = _music();
      final t = d.templates.single;
      List<(String, FormPostIssueKind)> issuesOf(Map<String, Object?> typed) {
        final values = formPostNormalized(t, d.drives, {'title': 't', 'selfbuy': '是', 'intro': 'i', ...typed});
        return [
          for (final i in formPostIssues(t, values, formPostHidden(t.fields, values, fid: 11))) (i.key, i.kind),
        ];
      }

      // As a drive's app copies it, no drive chosen, no code typed; over the 255 characters of the link as well.
      expect(issuesOf({'link': '链接: https://pan.baidu.com/s/1abc 提取码: wxyz 复制这段内容后打开百度网盘手机App'}), isEmpty);
      expect(issuesOf({'link': '链接: https://pan.baidu.com/s/1abc 提取码: wxyz ${'复制' * 130}'}), isEmpty);
      // An address with its code, or a clean one: the drive chosen from it.
      expect(issuesOf({'link': 'https://pan.baidu.com/s/1abc?pwd=wxyz'}), isEmpty);
      expect(issuesOf({'link': 'https://pan.baidu.com/s/1abc'}), isEmpty);
      // No address in it, or nothing at all: as typed, as the forum leaves them.
      expect(issuesOf({'link': '提取码: wxyz'}), [
        ('drive', FormPostIssueKind.required),
        ('link', FormPostIssueKind.url),
      ]);
      expect(issuesOf({}), [('drive', FormPostIssueKind.required), ('link', FormPostIssueKind.required)]);
      // A drive chosen is the member's: checked as typed.
      expect(issuesOf({'link': '链接: https://pan.baidu.com/s/1abc', 'drive': '115网盘'}), [
        ('drive', FormPostIssueKind.choice),
      ]);
    });

    test(
      'a share text: the code taken only when the text names it; no address given to a link whose drive offers none',
      () {
        const t = FormPostTemplate(
          id: 1,
          name: 't',
          fields: [
            FormPostField(key: 'link', type: FormPostFieldType.url, label: 'L', required: true),
            FormPostField(key: 'code', type: FormPostFieldType.text, label: 'C', required: true),
            FormPostField(key: 'link2', type: FormPostFieldType.url, label: 'L2', required: true),
            FormPostField(key: 'code2', type: FormPostFieldType.text, label: 'C2'),
            // Not a link of a drive by its key: checked as typed.
            FormPostField(key: 'mirror', type: FormPostFieldType.url, label: 'M'),
          ],
        );
        List<(String, FormPostIssueKind)> issuesOf(Map<String, Object?> values) => [
          for (final i in formPostIssues(t, formPostNormalized(t, _music().drives, values), const {})) (i.key, i.kind),
        ];

        expect(
          issuesOf({'link': '链接: https://pan.baidu.com/s/1abc 提取码: wxyz', 'link2': 'https://mega.nz/file/x'}),
          isEmpty,
        );
        // No code named (an archive's password is none): the code still required.
        expect(issuesOf({'link': '链接: https://pan.baidu.com/s/1abc 解压密码: 1234', 'link2': 'https://mega.nz/file/x'}), [
          ('code', FormPostIssueKind.required),
        ]);
        // Two addresses: the forum gives the second only to a link whose drive offers its drive, and this template has
        // no drive (`share_normalize()`; test_1447, "no drive fields: ?pwd= and a second address").
        expect(issuesOf({'link': 'https://pan.baidu.com/s/1abc?pwd=wxyz https://mega.nz/file/x'}), [
          ('link2', FormPostIssueKind.required),
        ]);
        expect(issuesOf({'link': 'https://pan.baidu.com/s/1abc?pwd=wxyz'}), [('link2', FormPostIssueKind.required)]);
        expect(
          issuesOf({
            'link': 'https://pan.baidu.com/s/1abc?pwd=wxyz',
            'link2': 'https://mega.nz/file/x',
            'mirror': '镜像: https://example.com/a',
          }),
          [
            ('mirror', FormPostIssueKind.url),
          ],
        );
      },
    );

    test('the author the production notes name: taken as the forum takes it; notes naming none, or none: required', () {
      const notes = FormPostField(key: 'info', type: FormPostFieldType.textarea, label: 'I');
      const author = FormPostField(key: 'author', type: FormPostFieldType.text, label: 'A', required: true);
      const t = FormPostTemplate(id: 1, name: 't', fields: [author, notes]);
      List<(String, FormPostIssueKind)> issuesOf(FormPostTemplate t, Map<String, Object?> values) => [
        for (final i in formPostIssues(t, formPostNormalized(t, const [], values), const {})) (i.key, i.kind),
      ];

      expect(issuesOf(t, {'info': '制作信息\n\u3000作者：Carol\n插画：Bob'}), isEmpty);
      expect(issuesOf(t, {'info': '作者:Carol'}), isEmpty);
      expect(issuesOf(t, {'info': '制作信息\n插画：Bob'}), [('author', FormPostIssueKind.required)]);
      expect(issuesOf(t, {'info': '作者：\u3000 '}), [('author', FormPostIssueKind.required)]);
      // No notes in the form: nothing to take the author from (nor from notes hidden, which are not posted: test_1447).
      expect(issuesOf(const FormPostTemplate(id: 1, name: 't', fields: [author]), {'info': '作者：Carol'}), [
        ('author', FormPostIssueKind.required),
      ]);
    });

    test('the tags the forum asks for, the price out of range', () {
      final definition = FormPostDefinition.fromJson({
        ..._json('form_new_music'),
        'price': {'max': 100, 'min': 2, 'tax': 0.2, 'unit': '天使币'},
      })!;
      final c = _filled(definition: definition);
      String? price(int? p) => p == null || p > 100 ? 'range' : (p > 0 && p < 2 ? 'min' : null);
      // The forum fills the tags from the title (`fromtitle`): checked against the title it gets.
      Map<String, String> issues() => c.issues(
        describe: (i, l) => '${i.kind.name}:$l',
        required: (l) => 'required:$l',
        priceIssue: price,
        subject: '[转载][BD] AP290',
      );
      expect(issues(), {'fpbt_book': 'required:书名', 'fpbt_author': 'required:小说作者'});
      c.bookTag1.text = '书';
      c.bookTag2.text = '作者';
      c.price.text = '1';
      expect(issues(), {'_price': 'min'});
      c.price.text = '101';
      expect(issues(), {'_price': 'range'});
      c.price.text = '5';
      expect(issues(), isEmpty);
      c.dispose();
    });
  });

  group('B. what is posted', () {
    test('the preview: the values shown, a checkbox by index, no price when the group may not sell', () {
      final c = _filled();
      final fields = c.previewFields();
      final names = fields.map((e) => e.$1).toList();
      expect(
        fields,
        containsAll(<(String, String)>[
          ('fp[title]', 'AP290 OK906077'),
          ('fp[extras][0]', 'CUE'),
          ('fp[extras][1]', 'LOG'),
          ('fp[intro]', '介绍 OK906077\n第二行 [b]粗体[/b]'),
        ]),
      );
      expect(names, isNot(contains('fp[store_other]')), reason: 'hidden by its condition');
      expect(names, isNot(contains('fp[extras][]')));
      expect(names, isNot(contains('fp_price')), reason: 'price.max 0');
      expect(names.toSet(), hasLength(names.length));
      c.dispose();
    });

    test('the thread: the form mark, the template, the values, the signatures, the attachments, the tags', () {
      final c = _filled(
        definition: FormPostDefinition.fromJson({
          ..._json('form_new_music'),
          'price': {'max': 100, 'min': 2, 'tax': 0.2, 'unit': '天使币'},
        }),
      );
      c.bookTag1.text = '书';
      c.bookTag2.text = '作者';
      c.price.text = '5';
      c.applyFetch(
        FormPostFetchResult.fromJson({
          ..._json('fetch_ok'),
          'cover': {'mode': 'attach', 'aid': 302, 'attached': 0},
        })!,
        onlyEmpty: true,
      );
      const message = '[attachimg]301[/attachimg] [attachimg]302[/attachimg] [attach]303[/attach]';
      final fields = c.submitFields(message: message, uploaded: [301, 303, 304]);
      expect(fields['fp_submit'], '1');
      expect(fields['fp_tpl'], '1');
      expect(fields['fp[title]'], 'AP290 OK906077', reason: 'filled before: only the empty fields were read');
      expect(fields['fp[extras][0]'], 'CUE');
      expect(fields['fp[extras][1]'], 'LOG');
      expect(fields.containsKey('fp[store_other]'), isFalse);
      expect(fields['fp_price'], '5');
      expect(fields['fp_src'], isNull, reason: 'the title is not the one read: no signature');
      expect(fields['fpbt_book'], '书');
      expect(fields['fpbt_author'], '作者');
      expect(
        fields.keys.where((k) => k.startsWith('attachnew')),
        [
          'attachnew[301][description]',
          'attachnew[303][description]',
          'attachnew[302][description]',
        ],
        reason: 'the uploads and the cover the post shows; 304 is not in it',
      );
      expect(fields.containsKey('fp_lang'), isFalse);
      c.dispose();
    });

    test("the forum's editor instead: the choice and the template, the tags", () {
      final c = FormPostController(
        FormPostDefinition.fromJson({
          ..._json('form_new_music'),
          'modbypass': 1,
        })!,
        fid: 11,
        en: false,
      )..bypass = true;
      expect(c.usesForm, isFalse);
      expect(c.submitFields(message: 'x'), {'fp_bypass': '1', 'fp_tpl': '1', 'fpbt_book': '', 'fpbt_author': ''});
      final none = FormPostController(_music(), fid: 11, en: false)..bypass = true;
      expect(none.bypass, isFalse, reason: 'the forum requires the form and nothing allows the editor');
      final tagsOnly = FormPostController(FormPostDefinition.fromJson(_json('form_new_booktag'))!, fid: 2, en: false);
      tagsOnly.bookTag1.text = '专辑';
      expect(tagsOnly.submitFields(message: 'x'), {'fpbt_book': '专辑', 'fpbt_author': ''});
      c.dispose();
      none.dispose();
      tagsOnly.dispose();
    });

    test('English: the template English texts, the forum asked to answer in English', () {
      final c = FormPostController(_music(), fid: 11, en: true);
      expect(c.en, isTrue);
      expect(c.submitFields(message: '')['fp_lang'], 'en');
      final zh = FormPostController(_music(), fid: 11, en: false);
      expect(zh.en, isFalse);
      c.dispose();
      zh.dispose();
    });

    test("over the forum's form: the tags once, a map the transport can carry", () {
      // The page of the forum gives the tags empty (hook_fields), the form sets them.
      final form = PostForm.fromJson(_json('post_v16_newthread_formpost'))!.withHookValues(const [
        ('fpbt_book', ''),
        ('fpbt_author', ''),
      ]);
      final c = _filled();
      c.bookTag1.text = '书';
      c.bookTag2.text = '作者';
      final body = form.bodyWith(
        PostFormEdits(
          message: 'post',
          subject: 'title',
          extra: c.submitFields(message: 'post'),
        ),
      );
      final pairs = body.pairs;
      expect(pairs.where((p) => p.$1 == 'fpbt_book'), [('fpbt_book', '书')]);
      expect(pairs.where((p) => p.$1 == 'fpbt_author'), [('fpbt_author', '作者')]);
      final map = body.toMap()!;
      expect(map['subject'], 'title');
      expect(map['message'], 'post');
      expect(map['fp[extras][1]'], 'LOG');
      expect(map['formhash'], 'XXXXXXXX');
      expect(map['topicsubmit'], 'true');
      c.dispose();
    });
  });

  group('C. the preview', () {
    test("its errors on their fields; one of a field not shown, or empty, is the form's; the price", () {
      final definition = FormPostDefinition.fromJson({
        ..._json('form_new_music'),
        'price': {'max': 100, 'min': 2, 'tax': 0.2, 'unit': '天使币'},
      })!;
      final c = FormPostController(definition, fid: 11, en: false);
      final preview = FormPostPreview.fromJson(_json('preview_errors'))!;
      expect(preview.errors.map((e) => e.key), ['title', 'intro', 'link']);
      c.showErrors([
        ...preview.errors,
        const FormPostError('_price', '售价扣掉交易税后是 0'),
        const FormPostError('', '产生的标题太长'),
        const FormPostError('nosuch', '?'),
      ]);
      expect(c.errors['title'], '「标题」为必填');
      expect(c.errors['link'], startsWith('「网盘链接」'));
      expect(c.errors['_price'], '售价扣掉交易税后是 0');
      expect(c.errors[''], '产生的标题太长\n?');
      expect(c.firstErrorKey, 'title');
      c.setValue(c.template!.field('title')!, 'x');
      expect(c.errors.containsKey('title'), isFalse, reason: 'cleared once the field changes');
      c.dispose();
    });

    test("an error of a field the form hides is the form's: no widget would show it", () {
      // The forum may show a field the form hides (it gives a later link an address, which shows the fields after it).
      final c = FormPostController(_music(), fid: 11, en: false);
      expect(c.hidden, contains('code2'));
      c.showErrors([const FormPostError('code2', 'm')]);
      expect(c.errors, {'': 'm'});
      expect(c.firstErrorKey, '');
      // drive2 chosen: code2 shown, its error on it.
      c
        ..setValue(c.template!.field('drive2')!, 'MEGA')
        ..showErrors([const FormPostError('code2', 'm')]);
      expect(c.errors, {'code2': 'm'});
      expect(c.firstErrorKey, 'code2');
      c.dispose();
    });

    test('a preview without errors: the title and the post to send', () {
      final preview = FormPostPreview.fromJson(_json('preview_ok'))!;
      expect(preview.errors, isEmpty);
      expect(preview.subject, _json('preview_ok')['subject']);
      expect(preview.subject, startsWith('[mora自购][BD] AP290'));
      expect(preview.message, startsWith('[free]'));
      expect(preview.price, 5);
      expect(FormPostPreview.fromJson({'ok': 0, 'error': '表单模板已停用'}), isNull);
    });
  });

  group('D. the product reader', () {
    test('what it fills; asked before replacing; the cover and the signatures kept', () {
      final c = FormPostController(_music(), fid: 11, en: false);
      final result = FormPostFetchResult.fromJson(_json('fetch_ok'))!;
      expect(result.coverAid, isNull, reason: 'a linked cover is no attachment');
      expect(result.fills.keys, ['title', 'store', 'format', 'size', 'intro']);
      expect(c.fetchConflicts(result), isEmpty);
      c.setValue(c.template!.field('size')!, '1MB');
      expect(c.fetchConflicts(result), ['文件大小']);
      expect(c.applyFetch(result, onlyEmpty: true), 4);
      expect(c.valueOf(c.template!.field('size')!), '1MB');
      expect(c.srcToken, result.srcToken, reason: 'the title is the one read');
      expect(c.metaToken, startsWith('m1.'));
      expect(c.applyFetch(result, onlyEmpty: false), 5);
      expect(c.valueOf(c.template!.field('size')!), '216.0MB');
      final attached = FormPostFetchResult.fromJson({
        ..._json('fetch_ok'),
        'cover': {'mode': 'attach', 'aid': 77, 'attached': 0},
      })!;
      expect(attached.coverAid, 77);
      expect(
        FormPostFetchResult.fromJson({
          ..._json('fetch_ok'),
          'cover': {'mode': 'attach', 'aid': 77, 'attached': 1},
        })!.coverAid,
        isNull,
        reason: 'already bound to a post',
      );
      expect(FormPostFetchResult.fromJson({'ok': 0, 'error': '读取太频繁'}), isNull);
      c.dispose();
    });

    test('the title filled differently: the signatures of another product are not taken', () {
      final c = FormPostController(_music(), fid: 11, en: false);
      c
        ..setValue(c.template!.field('title')!, '我自己的标题')
        ..applyFetch(FormPostFetchResult.fromJson(_json('fetch_ok'))!, onlyEmpty: true);
      expect(c.srcToken, isEmpty);
      expect(c.metaToken, isEmpty);
      c.dispose();
    });
  });

  group('E. the answer of the forum', () {
    final form = PostForm.fromJson(_json('post_v16_newthread_formpost'))!.withHookValues(const []);

    Future<Either<AppException, String>> send(String answer, {required bool resent}) =>
        _Forum(form: _json('post_v16_newthread_formpost'), write: () => _json(answer)).repo
            .submitForm(
              form,
              const PostFormEdits(message: 'm', subject: 's'),
              acceptsResent: resent,
            )
            .run();

    test('taken: the new thread', () async {
      expect(
        (await send('write_v13_formpost_ok', resent: true)).getRight().toNullable(),
        contains('tid=${_tidOf('write_v13_formpost_ok')}'),
      );
    });

    test('the same thread sent again: the thread published before', () async {
      expect(
        (await send('write_v13_formpost_dup', resent: true)).getRight().toNullable(),
        contains('tid=${_tidOf('write_v13_formpost_ok')}'),
      );
      final plain = await send('write_v13_formpost_dup', resent: false);
      expect(plain.getLeft().toNullable(), isA<PostEditFailedToUploadResult>(), reason: 'only for a new thread');
    });

    test('the same thread still being posted: refused with its words, whatever its link', () async {
      // The plugin's note (dup_guard, 2.5.1 to 2.9.2) and its English (lang_en.php). It goes to the forum's thread
      // list (test_1445 J); a thread's link here: its words decide, not the link.
      for (final text in const [
        '相同的主题正在发表中，请稍候到版块里确认，不要重复送出',
        'The same thread is being posted; check the forum in a moment and do not submit again',
      ]) {
        final busy = {..._json('write_v13_formpost_dup'), 'message': text};
        final answer = await _Forum(
          form: _json('post_v16_newthread_formpost'),
          write: () => busy,
        ).repo.submitForm(form, const PostFormEdits(message: 'm', subject: 's'), acceptsResent: true).run();
        expect((answer.getLeft().toNullable()! as PostEditFailedToUploadResult).errorText, text);
      }
    });

    test('the same words in a refusal (an error, a language key of another plugin): no thread taken', () async {
      final dup = _json('write_v13_formpost_dup');
      for (final refused in [
        {...dup, 'ok': 0, 'alert': 'error'},
        {...dup, 'message_key': 'someplugin:dup'},
      ]) {
        final answer = await _Forum(
          form: _json('post_v16_newthread_formpost'),
          write: () => refused,
        ).repo.submitForm(form, const PostFormEdits(message: 'm', subject: 's'), acceptsResent: true).run();
        expect(answer.getLeft().toNullable(), isA<PostEditFailedToUploadResult>(), reason: '$refused');
      }
    });

    test("the forum's web page (no app API): the note on the same thread sent again goes to the thread", () async {
      String page(String text, {String alert = 'alert_info'}) =>
          '''
<html><body><div id="messagetext" class="$alert"><p>$text</p>
<p class="alert_btnleft"><a href="forum.php?mod=viewthread&amp;tid=9203974">如果您的浏览器没有自动跳转，请点击此链接</a></p>
</div></body></html>''';
      Future<Either<AppException, String>> post(String answer) => PostEditRepository.withTransport(
        currentUid: () => 1001,
        getPage: (url) async => left(HttpRequestFailedException(502)),
        sendForm: (url, body) async => right(_response(answer)),
      ).postThread(_info).run();

      expect(
        (await post(page(_json('write_v13_formpost_dup')['message'] as String))).getRight().toNullable(),
        contains('tid=9203974'),
      );
      expect(
        (await post(
          page(
            'You just posted the same thread (same title and content), so it was not posted again. '
            'Going to that thread now',
          ),
        )).getRight().toNullable(),
        contains('tid=9203974'),
      );
      // Still being posted: its words decide, not the link (a thread's here, the forum's list in the plugin's note).
      const busyText = '相同的主题正在发表中，请稍候到版块里确认，不要重复送出';
      final busy = (await post(page(busyText))).getLeft().toNullable();
      expect((busy! as PostEditFailedToUploadResult).errorText, busyText);
      // The same words shown as an error: a refusal, no thread.
      final resent = _json('write_v13_formpost_dup')['message'] as String;
      final error = (await post(page(resent, alert: 'alert_error'))).getLeft().toNullable();
      expect((error! as PostEditFailedToUploadResult).errorText, resent);
    });

    test("the forum's editor chosen where the forum allows it: taken", () async {
      expect(
        (await send('write_v13_formpost_bypass', resent: true)).getRight().toNullable(),
        contains('tid=${_tidOf('write_v13_formpost_bypass')}'),
      );
    });

    test('the form mark missing (ok 1): refused, the text tells the form is required', () async {
      final refused = (await send('write_v13_formpost_nofp', resent: true)).getLeft().toNullable();
      expect(refused, isA<PostEditFailedToUploadResult>());
      final text = (refused! as PostEditFailedToUploadResult).errorText;
      expect(text, '本版发帖请使用表单');
      expect(isFormPostRequiredRefusal(text), isTrue);
    });

    test("a check of the plugin, the tags missing: refused with the forum's words", () async {
      for (final answer in ['write_v13_formpost_error', 'write_v13_booktag_missing']) {
        final refused = (await send(answer, resent: true)).getLeft().toNullable();
        expect((refused! as PostEditFailedToUploadResult).errorText, _json(answer)['message']);
      }
    });
  });

  group('F. the editor', () {
    test('from the event to the transport: the fields of the form posted, the resent thread taken', () async {
      final forum = _Forum(form: _json('post_v16_newthread_formpost'), write: () => _json('write_v13_formpost_dup'));
      final formRepo = FormPostRepository(
        currentUid: () => 1001,
        get: (url) async => (status: 200, data: _json('form_new_music')),
        post: (url, body) async => null,
      );
      final bloc = PostEditBloc(postEditRepository: forum.repo, formPostRepository: formRepo);
      addTearDown(bloc.close);
      bloc.add(const ThreadPubFetchInfoRequested(fid: '11'));
      final loaded = await bloc.stream.firstWhere((s) => s.status == PostEditStatus.editing);
      expect(loaded.formPost?.templates.single.id, 1);
      expect(loaded.content?.form?.hookValues, isEmpty, reason: "the tags are the form's to post");
      bloc.add(
        const ThreadPubPostThread(
          ThreadPublishInfo(
            formHash: 'XXXXXXXX',
            postTime: '1700000000',
            delAttachOp: '0',
            wysiwyg: '1',
            fid: '11',
            threadType: null,
            checkbox: '0',
            subject: 'preview subject',
            message: 'preview message',
            price: null,
            perm: null,
            save: '',
            options: [],
          ),
          extraFields: {'fp_submit': '1', 'fp_tpl': '1', 'fp[extras][0]': 'CUE', 'fpbt_book': '书'},
        ),
      );
      final done = await bloc.stream.firstWhere(
        (s) => s.status == PostEditStatus.success || s.status == PostEditStatus.failedToUpload,
      );
      expect(done.status, PostEditStatus.success);
      expect(done.redirectTid, _tidOf('write_v13_formpost_dup'));
      final body = forum.posts.single.$2;
      expect(body['subject'], 'preview subject');
      expect(body['message'], 'preview message');
      expect(body['fp_submit'], '1');
      expect(body['fp[extras][0]'], 'CUE');
      expect(body['fpbt_book'], '书');
    });

    test(
      'the same thread sent again where the app has no form of the plugin (an older one, none answered): taken',
      () async {
        final forum = _Forum(
          form: {..._tsdmapp('post_v16_newthread'), 'uid': 1001},
          write: () => _json('write_v13_formpost_dup'),
        );
        final bloc = PostEditBloc(
          postEditRepository: forum.repo,
          formPostRepository: FormPostRepository(
            currentUid: () => 1001,
            get: (url) async => (status: 404, data: '<html>not found</html>'),
            post: (url, body) async => null,
          ),
        );
        addTearDown(bloc.close);
        bloc.add(const ThreadPubFetchInfoRequested(fid: '11'));
        final loaded = await bloc.stream.firstWhere((s) => s.status == PostEditStatus.editing);
        expect(loaded.formPost, isNull);
        bloc.add(const ThreadPubPostThread(_info));
        final done = await bloc.stream.firstWhere(
          (s) => s.status == PostEditStatus.success || s.status == PostEditStatus.failedToUpload,
        );
        expect(done.status, PostEditStatus.success);
        expect(done.redirectTid, _tidOf('write_v13_formpost_dup'));
      },
    );

    test("the form's refusal from an older plugin offers the browser", () {
      for (final text in formPostRequiredTexts) {
        final state = PostEditState(status: PostEditStatus.failedToUpload, errorText: text);
        expect(state.offersBrowser, isTrue, reason: text);
      }
      expect(isFormPostRequiredRefusal('please use the form to post in this forum.'), isTrue);
      expect(const PostEditState(status: PostEditStatus.failedToUpload, errorText: '标题太长').offersBrowser, isFalse);
      expect(isFormPostRequiredRefusal(null), isFalse);
    });

    test('a forum without the form, or one refusing: the editor as before, or the ended session told', () async {
      final forum = _Forum(form: _tsdmapp('post_v16_newthread'), write: () => null);
      for (final (answer, status, error) in <(Map<String, dynamic>, PostEditStatus, String?)>[
        (_json('form_new_none'), PostEditStatus.editing, null),
        // The plugin's own reading of the permission: the forum's form decides (it was served).
        (_json('form_perm'), PostEditStatus.editing, null),
        (_json('form_login'), PostEditStatus.failedToLoad, '请先登录'),
      ]) {
        FormPostRepository.resetAbsence();
        final bloc = PostEditBloc(
          postEditRepository: PostEditRepository.withTransport(
            currentUid: () => 1001,
            getPage: (url) async => right(_response({..._tsdmapp('post_v16_newthread'), 'uid': 1001})),
            sendForm: (url, body) async => right(_response(null)),
          ),
          formPostRepository: FormPostRepository(
            currentUid: () => 1001,
            get: (url) async => (status: 200, data: answer),
            post: (url, body) async => null,
          ),
        );
        final state = await (bloc..add(const ThreadPubFetchInfoRequested(fid: '11'))).stream.firstWhere(
          (s) => s.status != PostEditStatus.loading,
        );
        expect(state.status, status);
        expect(state.formPost, isNull);
        expect(state.errorText, error);
        await bloc.close();
      }
      expect(forum.posts, isEmpty);
    });

    test("the form asked in the app's language: the ended session told in English when the app is", () async {
      final before = LocaleSettings.currentLocale;
      addTearDown(() => LocaleSettings.setLocale(before));
      final asked = <String>[];
      for (final (locale, error) in [(AppLocale.en, 'Please log in first'), (AppLocale.zhTw, '请先登录')]) {
        await LocaleSettings.setLocale(locale);
        FormPostRepository.resetAbsence();
        final bloc = PostEditBloc(
          postEditRepository: PostEditRepository.withTransport(
            currentUid: () => 1001,
            getPage: (url) async => right(_response({..._tsdmapp('post_v16_newthread'), 'uid': 1001})),
            sendForm: (url, body) async => right(_response(null)),
          ),
          formPostRepository: FormPostRepository(
            currentUid: () => 1001,
            // The plugin's English (`en_out`) only when the request asks for it.
            get: (url) async {
              asked.add(url);
              return (
                status: 200,
                data: {..._json('form_login'), if (url.endsWith('&fp_lang=en')) 'error': 'Please log in first'},
              );
            },
            post: (url, body) async => null,
          ),
        );
        final state = await (bloc..add(const ThreadPubFetchInfoRequested(fid: '11'))).stream.firstWhere(
          (s) => s.status != PostEditStatus.loading,
        );
        expect((state.status, state.errorText), (PostEditStatus.failedToLoad, error), reason: '$locale');
        await bloc.close();
      }
      expect(asked, [endsWith('op=form&fid=11&fp_lang=en'), endsWith('op=form&fid=11')]);
    });
  });

  group('G. the local draft', () {
    test('the form kept and put back, with the tags and the product data', () {
      final c = _filled();
      c.bookTag1.text = '书';
      c.applyFetch(FormPostFetchResult.fromJson(_json('fetch_ok'))!, onlyEmpty: true);
      final key = LocalDraftKey.newThread('11');
      final draft = LocalDraft(
        key: key,
        body: c.summary(),
        updatedAt: DateTime(2026, 12, 8),
        formPost: c.toDraft(),
      );
      final read = LocalDraft.fromJson(key, jsonDecode(jsonEncode(draft.toJson())))!;
      expect(read.isEmpty, isFalse);
      expect(read.sameContent(draft), isTrue);
      expect(read.body, contains('标题：AP290 OK906077'));
      expect(read.body, isNot(contains('藏起来的')), reason: 'hidden fields are no part of the thread');
      final back = FormPostController(_music(), fid: 11, en: false)..restoreDraft(read.formPost!);
      expect(back.valueOf(back.template!.field('extras')!), ['CUE', 'LOG']);
      expect(back.textController(back.template!.field('intro')!).text, '介绍 OK906077\n第二行 [b]粗体[/b]');
      expect(back.bookTag1.text, '书');
      expect(back.submitFields(message: ''), c.submitFields(message: ''));
      // Only the form: still a draft.
      expect(LocalDraft(key: key, body: '', updatedAt: DateTime(2026), formPost: const {'tpl': 1}).isEmpty, isFalse);
      expect(read.settings, contains('formPost'));
      c.dispose();
      back.dispose();
    });
  });

  group("H. the member's templates", () {
    test('listed once, saved, a name taken, full, deleted, used', () async {
      final posts = <(String, Map<String, String>)>[];
      var lists = 0;
      Object? saveAnswer = _json('tpl_save_ok');
      final repo = FormPostRepository(
        currentUid: () => 1001,
        get: (url) async {
          if (url.contains('op=form')) return (status: 200, data: _json('form_new_music'));
          lists++;
          return (status: 200, data: _json('tpl_list'));
        },
        post: (url, body) async {
          posts.add((url, body));
          if (url.contains('tpl_save')) return (status: 200, data: saveAnswer);
          return (status: 200, data: _json('tpl_delete_ok'));
        },
      );
      await repo.probe('11');
      final listed = [for (final i in _json('tpl_list')['items'] as List) (i as Map)['id'] as int];
      final items = await repo.userTemplates();
      expect(items.map((e) => e.id), listed);
      expect(items.first.content, isNotEmpty);
      expect((await repo.userTemplates()).length, 2);
      expect(lists, 1, reason: 'the plugin limits how often the list is asked');

      final saved = await repo.saveUserTemplate(name: '介绍排版', content: '[b]专辑介绍[/b]\n第二行', fieldKey: 'intro');
      expect(saved, isA<FormPostTemplateStored>());
      expect(posts.last.$1, contains('op=tpl_save'));
      expect(posts.last.$2, {
        'utid': '0',
        'name': '介绍排版',
        'content': '[b]专辑介绍[/b]\n第二行',
        'fkey': 'intro',
        'formhash': 'XXXXXXXX',
      });
      expect((saved as FormPostTemplateStored).item.id, (_json('tpl_save_ok')['item'] as Map)['id']);
      expect((await repo.userTemplates()).first.id, saved.item.id, reason: 'kept at the head of the list');
      expect(posts.last.$2.containsKey('id'), isFalse, reason: 'the id of plugin.php itself');

      saveAnswer = _json('tpl_save_exists');
      final taken = await repo.saveUserTemplate(name: 'テンプレ', content: 'x');
      expect(taken, isA<FormPostTemplateNameTaken>());
      expect((taken as FormPostTemplateNameTaken).id, _json('tpl_save_exists')['exists']);
      expect(taken.name, 'テンプレ');
      expect(taken.message, _json('tpl_save_exists')['error']);
      // An older answer without the name stored: the name asked.
      saveAnswer = {'ok': 0, 'code': 'arg', 'exists': 9, 'error': '已经有了'};
      expect((await repo.saveUserTemplate(name: 'n2', content: 'x') as FormPostTemplateNameTaken).name, 'n2');

      saveAnswer = _json('tpl_save_full');
      final full = await repo.saveUserTemplate(name: 'n', content: 'x');
      expect((full as FormPostTemplateRefused).full, isTrue);
      expect(full.message, '最多只能存 30 个模板，请先删掉不用的');

      await repo.deleteUserTemplate(listed.first);
      expect(posts.last.$2['utid'], '${listed.first}');
      expect((await repo.userTemplates()).map((e) => e.id), isNot(contains(listed.first)));

      await repo.noteUserTemplateUsed(listed.last);
      expect(posts.last.$1, contains('op=tpl_use'));
      expect(lists, 1);
    });

    test('a template put into a field at its cursor', () {
      final c = FormPostController(_music(), fid: 11, en: false);
      final intro = c.template!.field('intro')!;
      final text = c.textController(intro)
        ..text = 'ab'
        ..selection = const TextSelection.collapsed(offset: 1);
      c.insertInto('intro', 'X');
      expect(text.text, 'aXb');
      expect(c.valueOf(intro), 'aXb');
      c.dispose();
    });
  });
}
