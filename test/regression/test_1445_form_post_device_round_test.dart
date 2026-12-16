/// The form of the forms plugin (`formpost` 2.9.0) after a round on a device and a review: what was found there.
///
/// * an error shown on a field goes once the field is edited (a text, a tag, the price);
/// * a new form is no content: the default price the template sets is not something written;
/// * an uploaded image goes into a multi-line field shown (the one worked in, else the first), never into the
///   forum's editor the form hides; a template chosen anew forgets the field worked in;
/// * the tags the forum fills from the title (`fromtitle`) are checked against that title, not before it is known; a
///   draft kept on the forum is not checked for them;
/// * the conditions and the web addresses read white space as the plugin's patterns do;
/// * the field list of a draft in English: `label: value`;
/// * "no form" is kept for an hour only when the forum said so (404, its "plugin not found" page, `code: off`), for
///   the account it was said to, and forgotten when the forum requires the form;
/// * the member's templates are asked again each time they are shown; the list kept when that fails;
/// * a refusal of the plugin other than an ended session is no form: the forum's own form decides;
/// * the note of a thread sent again is told by its words; the note of one still being posted is no thread;
/// * a template saved or a product page read: their name, content and address are not logged.
///
/// The plugin's answers of test/data/formpost; nothing leaves the test.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/form_post/utils/form_post_rules.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_controller.dart';
import 'package:tsdm_client/features/post/bloc/post_edit_bloc.dart';
import 'package:tsdm_client/features/post/models/post_form.dart';
import 'package:tsdm_client/features/post/repository/post_edit_repository.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/log_redaction.dart';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/formpost/$name.json').readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> _tsdmapp(String name) =>
    jsonDecode(File('test/data/tsdmapp/$name.json').readAsStringSync()) as Map<String, dynamic>;

Response<dynamic> _response(Object? data, {int status = 200}) =>
    Response<dynamic>(requestOptions: RequestOptions(), data: data, statusCode: status);

/// The music form; [price] the group's price settings, [template] over the template's settings.
FormPostDefinition _music({Map<String, dynamic>? price, Map<String, dynamic> template = const {}}) {
  final json = _json('form_new_music');
  final t = {...((json['templates'] as List).single as Map<String, dynamic>), ...template};
  return FormPostDefinition.fromJson({
    ...json,
    'templates': [t],
    'price': ?price,
  })!;
}

String _required(String label) => 'required:$label';

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });
  setUp(() {
    TsdmAppApi.reset();
    FloodControl.reset();
    FormPostRepository.resetAbsence();
  });

  group('A. the errors shown', () {
    test('go once their field is edited: a text, a tag, the price', () {
      final c = FormPostController(
        _music(price: {'max': 20, 'min': 2, 'tax': 0.2, 'unit': '天使币'}),
        fid: 11,
        en: false,
      );
      final title = c.template!.field('title')!;
      c
        ..textController(title)
        ..showIssues({'title': 'x', 'fpbt_book': 'x', 'fpbt_author': 'x', '_price': 'x', 'intro': 'x'});
      c.textController(title).text = 'APPFP';
      expect(c.errors.containsKey('title'), isFalse);
      c.bookTag1.text = '书';
      expect(c.errors.containsKey('fpbt_book'), isFalse);
      expect(c.errors.containsKey('fpbt_author'), isTrue, reason: 'not edited');
      c.price.text = '5';
      expect(c.errors.containsKey('_price'), isFalse);
      expect(c.errors.keys, unorderedEquals(['fpbt_author', 'intro']));
      c.dispose();
    });

    test('a text field of a template no longer chosen writes nothing into the form', () {
      final c = FormPostController(_music(), fid: 11, en: false);
      final title = c.template!.field('title')!;
      final old = c.textController(title);
      c.restoreDraft({'tpl': 1, 'values': <String, Object>{}});
      old.text = 'gone';
      expect(c.valueOf(title), '');
      c.dispose();
    });
  });

  group('B. a new form', () {
    test('is no content, the default price of the template included', () {
      final c = FormPostController(
        _music(price: {'max': 20, 'min': 2, 'tax': 0.2, 'unit': '天使币'}, template: {'price_default': 3}),
        fid: 11,
        en: false,
      );
      expect(c.asksPrice, isTrue);
      expect(c.price.text, '3');
      expect(c.hasContent, isFalse);
      c.price.text = '4';
      expect(c.hasContent, isTrue);
      c.price.text = '3';
      expect(c.hasContent, isFalse);
      c.dispose();
    });
  });

  group('C. where an uploaded image goes', () {
    test('the field worked in while shown, else the first shown; forgotten with a template chosen anew', () {
      final c = FormPostController(_music(), fid: 11, en: false);
      expect(c.uploadTarget, 'intro', reason: 'none worked in: the first multi-line field shown');
      // `proof` shows only for a self-bought album.
      c.lastTextArea = 'proof';
      expect(c.uploadTarget, 'intro', reason: 'hidden now');
      c.setValue(c.template!.field('selfbuy')!, '是');
      expect(c.uploadTarget, 'proof');
      c.restoreDraft({'tpl': 1, 'values': <String, Object>{}});
      expect(c.lastTextArea, isNull);
      c.dispose();
    });

    test('a form without a multi-line field: none', () {
      final c = FormPostController(
        FormPostDefinition.fromJson({
          ..._json('form_new_music'),
          'templates': [
            {
              ...((_json('form_new_music')['templates'] as List).single as Map<String, dynamic>),
              'fields': [
                {'key': 'title', 'type': 'text', 'label': '标题', 'required': 1},
              ],
            },
          ],
        })!,
        fid: 11,
        en: false,
      );
      expect(c.uploadTarget, isNull);
      c.dispose();
    });
  });

  group('D. the tags', () {
    String? price(int? p) => null;

    test('filled from the title where the forum does it: checked against that title only', () {
      final c = FormPostController(_music(), fid: 11, en: false);
      expect(c.definition.bookTag!.fromTitle, isTrue);
      Map<String, String> issues({String? subject, bool tags = true}) => {
        ...c.issues(describe: (i, l) => l, required: _required, priceIssue: price, subject: subject, tags: tags),
      }..removeWhere((k, _) => !k.startsWith('fpbt_'));
      expect(issues(), isEmpty, reason: 'the title is not known yet');
      expect(issues(subject: '[转载][BD] 某专辑'), {'fpbt_book': _required('书名'), 'fpbt_author': _required('小说作者')});
      expect(issues(subject: '《某书》[某作者][1]'), isEmpty);
      expect(issues(subject: '《某书》[1]'), isEmpty, reason: '[1] is taken as the author, as the forum does');
      expect(issues(subject: '《某书》'), {'fpbt_author': _required('小说作者')});
      expect(issues(subject: '[转载] x', tags: false), isEmpty, reason: 'a draft');
      c.dispose();
    });

    test('without it: the tags required as typed', () {
      final json = _json('form_new_music');
      final c = FormPostController(
        FormPostDefinition.fromJson({
          ...json,
          'booktag': {...json['booktag'] as Map<String, dynamic>, 'fromtitle': 0},
        })!,
        fid: 11,
        en: false,
      );
      expect(c.tagIssues(required: _required), {'fpbt_book': _required('书名'), 'fpbt_author': _required('小说作者')});
      expect(c.tagIssues(required: _required, subject: '《某书》[某作者]'), hasLength(2));
      c.dispose();
    });

    test('empty as the forum finds a tag empty: white space (a full-width one), punctuation, symbols, invisible', () {
      final json = _json('form_new_music');
      final c = FormPostController(
        FormPostDefinition.fromJson({
          ...json,
          'booktag': {...json['booktag'] as Map<String, dynamic>, 'fromtitle': 0},
        })!,
        fid: 11,
        en: false,
      )..bookTag2.text = '作者';
      for (final empty in ['\u3000', '《》', '……', '\u200b', ' 「」 ', '\u00a0']) {
        c.bookTag1.text = empty;
        expect(c.tagIssues(required: _required), {'fpbt_book': _required('书名')}, reason: empty);
      }
      for (final filled in ['某书', '《某书》', 'a', '1']) {
        c.bookTag1.text = filled;
        expect(c.tagIssues(required: _required), isEmpty, reason: filled);
      }
      c.dispose();
    });

    test('from the title where the forum does it: a tag sent empty (a full-width space is sent as nothing) only', () {
      final c = FormPostController(_music(), fid: 11, en: false)
        ..bookTag1.text = '\u3000'
        ..bookTag2.text = '作者';
      expect(c.bookTagFields()['fpbt_book'], '');
      expect(c.tagIssues(required: _required, subject: '《某书》[某作者]'), isEmpty);
      expect(c.tagIssues(required: _required, subject: '《 》'), {'fpbt_book': _required('书名')});
      c.bookTag1.text = '《》';
      expect(
        c.tagIssues(required: _required, subject: '《某书》[某作者]'),
        {'fpbt_book': _required('书名')},
        reason: 'not sent empty: not taken from the title',
      );
      c.dispose();
    });

    test('the title read as the forum reads it', () {
      expect(formPostTitleTags('《 某书 》 【某作者】[1]'), ('某书', '某作者'));
      expect(formPostTitleTags('前《某书》后'), ('某书', ''));
      expect(formPostTitleTags('[转载] 某书'), ('', ''));
      expect(formPostTitleTags('《》[a]'), ('', ''));
    });
  });

  group('E. white space as the plugin reads it', () {
    test('conditions: U+3000 and U+00A0 are white space, U+FEFF is not (PHP, the u flag)', () {
      expect(formPostCond('!　a', {'a': ''}), isTrue);
      expect(formPostCond('a = x', {'a': 'x'}), isTrue);
      expect(formPostCond('a\u0085=x', {'a': 'x'}), isTrue);
      expect(formPostCond('!﻿a', {'a': ''}), isFalse, reason: 'not a condition the plugin reads');
    });

    test('web addresses: only ASCII white space refused (the plugin has no u flag there)', () {
      const t = FormPostTemplate(
        id: 1,
        name: 't',
        fields: [FormPostField(key: 'u', type: FormPostFieldType.url, label: 'u')],
      );
      List<FormPostIssueKind> kinds(String v) => [
        for (final i in formPostIssues(t, {'u': v}, const {})) i.kind,
      ];
      expect(kinds('https://a.com/x　y'), isEmpty);
      expect(kinds('https://a.com/x y'), isEmpty);
      expect(kinds('https://a.com/x\ty'), [FormPostIssueKind.url]);
      expect(kinds('https://a.com/x y'), [FormPostIssueKind.url]);
    });
  });

  test('F. the list of fields of a draft in English: "label: value"', () {
    final c = FormPostController(_music(), fid: 11, en: true);
    c.setValue(c.template!.field('title')!, 'T');
    expect(c.summary(), contains(': T'));
    expect(c.summary(), isNot(contains('：')));
    c.dispose();
    final zh = FormPostController(_music(), fid: 11, en: false);
    zh.setValue(zh.template!.field('title')!, 'T');
    expect(zh.summary(), '标题：T');
    zh.dispose();
  });

  test('F. the list of fields as the app in the other language makes it (a draft of another device): its labels and '
      'colons', () {
    for (final (en, template, inEnglish, inChinese) in [
      (false, const <String, dynamic>{}, 'Title: T\nIntro: \nI', '标题：T\n介绍：\nI'),
      (true, const <String, dynamic>{}, 'Title: T\nIntro: \nI', '标题：T\n介绍：\nI'),
      // A template without English texts: its labels as they are, the colons the app's.
      (false, const <String, dynamic>{'en': 0}, '标题: T\n介绍: \nI', '标题：T\n介绍：\nI'),
    ]) {
      final c = FormPostController(_music(template: template), fid: 11, en: en);
      c
        ..setValue(c.template!.field('title')!, 'T')
        ..setValue(c.template!.field('intro')!, 'I');
      expect((c.summary(appEn: true), c.summary(appEn: false)), (inEnglish, inChinese), reason: '$en $template');
      expect(c.summary(), en ? inEnglish : inChinese);
      c.dispose();
    }
  });

  group('G. no form', () {
    Future<FormPostProbe> probe(FormPostHttp? answer, {int uid = 1001}) => FormPostRepository(
      currentUid: () => uid,
      get: (url) async => answer,
      post: (url, body) async => null,
    ).probe('11');

    var asked = 0;
    Future<FormPostProbe> probeCounting(FormPostHttp? answer, {int uid = 1001}) => FormPostRepository(
      currentUid: () => uid,
      get: (url) async {
        asked++;
        return answer;
      },
      post: (url, body) async => null,
    ).probe('11');

    test('kept for an hour when the forum says so, for that account', () async {
      for (final missing in <FormPostHttp>[
        (status: 404, data: null),
        (status: 200, data: '<div id="messagetext"><p>插件不存在或已关闭</p></div>'),
        (status: 200, data: '<p>插件不存在或已關閉</p>'),
        (status: 200, data: '<p>Plugin does not exist or is disabled</p>'),
        // A plugin before 2.9.0: its file of the endpoint is not there.
        (status: 200, data: '<p>指定的插件模块文件(formpost/app.inc.php)不存在或存在语法错误，请检查是否已将插件完整上传</p>'),
        (status: 200, data: '<p>The specified plugin module file (formpost/app.inc.php) does not exist</p>'),
        (status: 200, data: {'ok': 0, 'code': 'off', 'error': '已关闭'}),
      ]) {
        FormPostRepository.resetAbsence();
        asked = 0;
        expect(await probeCounting(missing), isA<FormPostAbsent>());
        expect(await probeCounting(_jsonAnswer()), isA<FormPostAbsent>(), reason: '$missing: kept');
        expect(asked, 1);
        expect(
          await probeCounting((status: 200, data: {..._json('form_new_music'), 'uid': 1000}), uid: 1000),
          isA<FormPostAvailable>(),
          reason: 'another account asks',
        );
        expect(asked, 2);
      }
    });

    test('this time only for anything else', () async {
      for (final other in <FormPostHttp?>[
        null,
        (status: 502, data: null),
        (status: 200, data: '<html>站点维护中</html>'),
        (status: 200, data: '<html>Wi-Fi sign in</html>'),
        (status: 200, data: {'ok': 0, 'error': 'x'}),
        (status: 200, data: {'ok': 1, 'api': 1}),
      ]) {
        FormPostRepository.resetAbsence();
        expect(await probe(other), isA<FormPostUnanswered>(), reason: '$other');
        expect(await probe(_jsonAnswer()), isA<FormPostAvailable>(), reason: '$other: asked again');
      }
    });

    test('forgotten when the forum requires the form', () async {
      expect(await probe((status: 404, data: null)), isA<FormPostAbsent>());
      FormPostRepository.forgetAbsence();
      expect(await probe(_jsonAnswer()), isA<FormPostAvailable>());
    });
  });

  test("H. the member's templates asked again each time shown; the list kept when that fails", () async {
    var lists = 0;
    var fail = false;
    final repo = FormPostRepository(
      currentUid: () => 1001,
      get: (url) async {
        if (url.contains('op=form')) return _jsonAnswer();
        lists++;
        return fail
            ? (status: 200, data: {'ok': 0, 'code': 'rate', 'error': '太频繁'})
            : (status: 200, data: _json('tpl_list'));
      },
      post: (url, body) async => null,
    );
    await repo.probe('11');
    await repo.userTemplates(refresh: true);
    await repo.userTemplates(refresh: true);
    expect(lists, 2);
    fail = true;
    expect(await repo.userTemplates(refresh: true), hasLength(2));
    expect(lists, 3);
    final fresh = FormPostRepository(
      currentUid: () => 1001,
      get: (url) async => (status: 200, data: {'ok': 0, 'code': 'rate', 'error': '太频繁'}),
      post: (url, body) async => null,
    );
    expect(() => fresh.userTemplates(refresh: true), throwsA(isA<FormPostRequestFailed>()));
  });

  test(
    'I. a refusal of the plugin: an ended session told; another one (perm, arg, rate) leaves the forum to decide',
    () async {
      for (final (answer, status, error) in <(Map<String, dynamic>, PostEditStatus, String?)>[
        (_json('form_login'), PostEditStatus.failedToLoad, _json('form_login')['error'] as String?),
        (_json('form_perm'), PostEditStatus.editing, null),
        ({'ok': 0, 'code': 'arg', 'error': 'x'}, PostEditStatus.editing, null),
        ({'ok': 0, 'code': 'rate', 'error': 'x'}, PostEditStatus.editing, null),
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
        expect(state.status, status, reason: '${answer['code']}');
        expect(state.formPost, isNull);
        expect(state.errorText, error);
        await bloc.close();
      }
    },
  );

  group('J. the note of a thread sent again', () {
    final form = PostForm.fromJson(_json('post_v16_newthread_formpost'))!.withHookValues(const []);

    Future<Either<AppException, String>> send(Map<String, dynamic> answer) => PostEditRepository.withTransport(
      currentUid: () => 1001,
      getPage: (url) async => left(HttpRequestFailedException(502)),
      sendForm: (url, body) async => right(_response(answer)),
    ).submitForm(form, const PostFormEdits(message: 'm', subject: 's'), acceptsResent: true).run();

    test('told by its words (Chinese, Traditional, English)', () async {
      final dup = _json('write_v13_formpost_dup');
      for (final words in [
        dup['message'],
        '你剛剛已經發表過相同的主題（標題與內容完全一樣），這次沒有重複發表。將前往剛才發表的主題',
        'You just posted the same thread (same title and content), so it was not posted again. Going to that thread now',
      ]) {
        expect((await send({...dup, 'message': words})).isRight(), isTrue, reason: '$words');
      }
    });

    test('another note going to a thread, or the one of a thread still being posted: refused', () async {
      final dup = _json('write_v13_formpost_dup');
      expect((await send({...dup, 'message': '感谢您的支持'})).getLeft().toNullable(), isA<PostEditFailedToUploadResult>());
      final posting = await send({
        ...dup,
        'message': '相同的主题正在发表中，请稍候到版块里确认，不要重复送出',
        'url': 'forum.php?mod=forumdisplay&fid=11',
      });
      expect(posting.getLeft().toNullable(), isA<PostEditFailedToUploadResult>());
      expect(isFormPostResentNote('相同的主题正在发表中，请稍候到版块里确认，不要重复送出'), isFalse);
    });
  });

  test("K. the logs: a template's name and content, a product page read; other requests' names kept", () {
    final save = redactSensitive(
      'POST http://example.com/plugin.php?id=formpost:app&op=tpl_save\n'
      '{utid: 0, name: 我的排版, content: [b]私人内容[/b], fkey: intro}',
    );
    expect(save, isNot(contains('我的排版')));
    expect(save, isNot(contains('私人内容')));
    expect(save, contains('fkey: intro'));
    final form = redactSensitive('utid=0&name=%E6%88%91&content=%E7%A7%81&fkey=intro');
    expect(form, 'utid=0&name=<redacted>&content=<redacted>&fkey=intro');
    final fetch = redactSensitive('{fid: 11, tid: 0, fp_tpl: 1, url: https://example.com/album/123, cover_aids: }');
    expect(fetch, isNot(contains('album/123')));
    expect(redactSensitive('{name: Alice, url: https://example.com/x}'), '{name: Alice, url: https://example.com/x}');
  });
}

FormPostHttp _jsonAnswer() => (status: 200, data: _json('form_new_music'));
