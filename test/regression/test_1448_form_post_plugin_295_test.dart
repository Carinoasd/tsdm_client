/// The form of the forms plugin read against plugin 2.9.5 (`formpost`), which gave the EPUB template:
///
/// * a web address field of several addresses (`multi`, the cover: up to 10), a box each, posted in one field a line
///   each, checked line by line as the forum checks it (`validate_fields()`: the plugin's own results for 53 values in
///   8 fields, test/data/formpost/multi_validate_cases.json);
/// * groups of fields shown one by one (`more`, the links 2 to 5 with their codes), still posted empty while not shown;
/// * a checkbox without a label (`has_sub`), drawn with its choice alone and named by its key in messages.
///
/// An answer of an older plugin (no `multi`, no `more`) gives the form as before. The plugin's answers of
/// test/data/formpost (made with the plugin's PHP); nothing leaves the test.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/form_post/utils/form_post_rules.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_controller.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_view.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/formpost/$name.json').readAsStringSync()) as Map<String, dynamic>;

/// The 2.9.5 answer of the EPUB form; [older]: as a plugin before 2.9.5 answers it, without `multi` and `more`.
FormPostDefinition _epub({bool older = false}) {
  final json = _json('form_new_epub295');
  if (older) {
    for (final f in ((json['templates'] as List).single as Map<String, dynamic>)['fields'] as List) {
      (f as Map<String, dynamic>)
        ..remove('multi')
        ..remove('more');
    }
  }
  return FormPostDefinition.fromJson(json)!;
}

/// The 2.9.5 answer with [fields] for the fields of its template (no links of drives to fill).
FormPostDefinition _with(List<Map<String, dynamic>> fields) {
  final json = _json('form_new_epub295');
  final t = (json['templates'] as List).single as Map<String, dynamic>;
  return FormPostDefinition.fromJson({
    ...json,
    'templates': [
      {...t, 'fields': fields, 'share': const <Object>[], 'driveKeys': const <Object>[]},
    ],
  })!;
}

/// The 2.9.5 answer with the EPUB template twice: id 2 and, a copy, id 3.
FormPostDefinition _twoTemplates() {
  final json = _json('form_new_epub295');
  final t = (json['templates'] as List).single as Map<String, dynamic>;
  return FormPostDefinition.fromJson({
    ...json,
    'templates': [
      t,
      {...t, 'id': 3, 'name': 'EPUB 3'},
    ],
  })!;
}

/// The EPUB template of the 2.9.5 answer (id 2: boxes and groups) and the music one of an older answer (id 1: none).
FormPostDefinition _epubAndMusic() {
  final json = _json('form_new_epub295');
  final music = (_json('form_new_music')['templates'] as List).single as Map<String, dynamic>;
  return FormPostDefinition.fromJson({
    ...json,
    'templates': [...json['templates'] as List, music],
  })!;
}

FormPostController _form({bool older = false}) => FormPostController(_epub(older: older), fid: 11, en: false);

FormPostField _f(FormPostController c, String key) => c.template!.field(key)!;

/// Whether [n] was disposed.
bool _disposed(ChangeNotifier n) {
  try {
    ChangeNotifier.debugAssertNotDisposed(n);
    return false;
    // The assertion reports a disposed notifier by this error alone.
    // ignore: avoid_catching_errors
  } on FlutterError {
    return true;
  }
}

/// The groups shown, by index.
List<bool> _shown(FormPostController c) => [for (var i = 0; i < c.more!.groups.length; i++) c.moreShown(i)];

Map<String, String> _sent(FormPostController c) => {for (final (k, v) in c.previewFields()) k: v};

List<FormPostIssueKind> _kinds(FormPostController c, String key) => [
  for (final i in formPostIssues(c.template!, c.values, c.hidden))
    if (i.key == key) i.kind,
];

const _a = 'https://example.com/a.jpg';
const _b = 'https://example.com/b.jpg';
const _c = 'https://example.com/c.jpg';
const _read = 'https://example.com/r.jpg';

/// The form of [c] drawn as the post page draws it, on a window tall enough for all of it; [uploading]: while an
/// image goes up.
Future<void> _pump(
  WidgetTester tester,
  FormPostController c, {
  bool enabled = true,
  bool uploading = false,
  TargetPlatform? platform,
}) async {
  tester.view.physicalSize = const Size(800, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    TranslationProvider(
      child: MaterialApp(
        theme: ThemeData(platform: platform),
        home: Scaffold(
          body: FormPostView(
            controller: c,
            repository: FormPostRepository(currentUid: () => 1001, get: (_) async => null, post: (_, _) async => null),
            fid: '11',
            enabled: enabled,
            uploading: uploading,
          ),
        ),
      ),
    ),
  );
}

/// The form taken off the screen, then [c] disposed.
Future<void> _done(WidgetTester tester, FormPostController c) async {
  await tester.pumpWidget(const SizedBox());
  c.dispose();
}

Finder _field(String key, {int tpl = 2}) => find.byKey(ValueKey('form-post-field-$tpl-$key'));

/// The box of the multi-address field holding [c].
Finder _box(TextEditingController c) => find.descendant(of: find.byKey(ObjectKey(c)), matching: find.byType(TextField));

/// Whether the text input under [of] has the focus.
bool _focused(WidgetTester tester, Finder of) => tester
    .widget<EditableText>(find.descendant(of: of, matching: find.byType(EditableText)).first)
    .focusNode
    .hasPrimaryFocus;

TextButton _textButton(WidgetTester tester, String text) => tester.widget<TextButton>(
  find.ancestor(of: find.text(text), matching: find.byWidgetPredicate((w) => w is TextButton)),
);

IconButton _iconButton(WidgetTester tester, String tooltip) =>
    tester.widget<IconButton>(find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(IconButton)).first);

const ValueKey<String> _addGroup = ValueKey('form-post-more-add');

void main() {
  setUpAll(() async {
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });

  group('A. the answer read', () {
    test('2.9.5: the cover takes 10 addresses, the links 2 to 5 come a group at a time, has_sub has no label', () {
      final c = _form();
      final t = c.template!;
      expect(_f(c, 'cover').multi, 10);
      expect(
        [
          for (final f in t.fields)
            if (f.isMulti) f.key,
        ],
        ['cover'],
      );
      expect(
        [
          for (final f in t.fields)
            if (f.more) f.key,
        ],
        [
          'link2',
          'code2',
          'link3',
          'code3',
          'link4',
          'code4',
          'link5',
          'code5',
        ],
      );
      expect(_f(c, 'has_sub').label, '');
      expect(_f(c, 'has_sub').nameIn(en: false), 'has_sub');
      expect(_f(c, 'cover').nameIn(en: false), '封面图片网址');
      expect(c.more!.base, ['link', 'code']);
      expect(c.more!.groups, [
        ['link2', 'code2'],
        ['link3', 'code3'],
        ['link4', 'code4'],
        ['link5', 'code5'],
      ]);
      expect(_shown(c), [false, false, false, false]);
      expect(c.lineControllers(_f(c, 'cover')).map((e) => e.text), ['']);
      c.dispose();
    });

    test('an older answer (no multi, no more) and the music answer: no boxes, no groups, every field sent', () {
      for (final def in [_epub(older: true), FormPostDefinition.fromJson(_json('form_new_music'))!]) {
        final c = FormPostController(def, fid: 11, en: false);
        expect(c.template!.fields.where((f) => f.isMulti || f.more), isEmpty);
        expect(c.more, isNull);
        expect(c.moreHidden, isEmpty);
        expect(c.openMoreGroup(), isNull);
        c.dispose();
      }
      final c = _form(older: true);
      final sent = _sent(c);
      expect(sent['fp[cover]'], '');
      expect(sent['fp[link5]'], '');
      c.dispose();
    });

    test('an older answer: the cover is one text, as typed, checked as one address, sent and summed up as before', () {
      final c = _form(older: true);
      final cover = _f(c, 'cover');
      const typed = ' $_a\n$_b ';
      c.textController(cover).text = typed;
      expect(c.valueOf(cover), typed);
      expect(formPostCleanValue(cover, typed), '$_a $_b');
      expect(_kinds(c, 'cover'), [FormPostIssueKind.url]);
      expect(_sent(c)['fp[cover]'], typed);
      expect(c.summary().split('\n'), contains('封面图片网址： $_a'));
      c.setValue(cover, ' $_a ');
      expect(c.valueOf(cover), ' $_a ');
      expect(c.textController(cover).text, ' $_a ');
      c.dispose();
    });

    test('odd values of multi and more', () {
      FormPostField field(Map<String, Object?> extra, {String type = 'url'}) =>
          FormPostField.fromJson({'key': 'x', 'type': type, 'label': 'X', ...extra})!;
      expect(field({'multi': '3'}).multi, 3);
      expect(field({'multi': '3'}).isMulti, isTrue);
      expect(field({'multi': 'x'}).multi, 0);
      expect(field({'multi': 'x'}).isMulti, isFalse);
      expect(field({'multi': -2}).isMulti, isFalse);
      expect(field({'multi': 5}, type: 'text').isMulti, isFalse);
      expect(field({}).multi, 0);
      expect(field({'more': '1'}).more, isTrue);
      expect(field({'more': 0}).more, isFalse);
      expect(field({}).more, isFalse);
    });

    test('a new form of a multi field: the lines of its default, trimmed, at most multi', () {
      FormPostField cover(String value) =>
          FormPostField.fromJson({'key': 'cover', 'type': 'url', 'label': 'C', 'multi': 10, 'default': value})!;
      expect(cover(' $_a \n\n $_b ').initialValue(), '$_a\n$_b');
      final twelve = [for (var i = 0; i < 12; i++) 'https://example.com/$i.jpg'];
      expect(cover(twelve.join('\n')).initialValue(), twelve.take(10).join('\n'));
    });

    test("groups: by the last digit 2 to 9 in its order; none without the base; a heading is no group's", () {
      Map<String, Object?> field(String key, {bool more = false}) => {
        'key': key,
        'type': 'text',
        'label': key,
        'more': more ? 1 : 0,
      };
      FormPostTemplate template(List<Map<String, Object?>> fields) =>
          FormPostTemplate.fromJson({'id': 1, 'name': 't', 'fields': fields})!;
      final g = formPostMoreGroups(
        template([
          field('a'),
          field('b'),
          field('a3', more: true),
          field('b3', more: true),
          field('a2', more: true),
          field('b2', more: true),
        ]),
      )!;
      expect(g.base, ['a', 'b']);
      expect(g.groups, [
        ['a2', 'b2'],
        ['a3', 'b3'],
      ]);
      expect(
        formPostMoreGroups(template([field('a'), field('a2', more: true), field('a9', more: true)]))!.groups,
        [
          ['a2'],
          ['a9'],
        ],
        reason: 'up to 9 (fp.js moreSetup: [2-9])',
      );
      expect(formPostMoreGroups(template([field('x2', more: true)])), isNull, reason: 'no base');
      expect(formPostMoreGroups(template([field('x'), field('x0', more: true), field('x1', more: true)])), isNull);
      expect(formPostMoreGroups(template([field('a'), field('a2')])), isNull, reason: 'not flagged');
      // The website drops every group unless the first key of the first one without its digit is a field (fp.js
      // `moreSetup`): b is one, a is not.
      expect(
        formPostMoreGroups(template([field('b'), field('a2', more: true), field('b2', more: true)])),
        isNull,
        reason: 'the first key of the first group has no base',
      );

      // A heading flagged `more` (an answer the admin page would not write) is in no group: a group removed moves
      // the values of the fields alone.
      final c = FormPostController(
        _with([
          field('a'),
          field('a2', more: true),
          {'key': 'h2', 'type': 'heading', 'label': 'H', 'more': 1},
          field('a3', more: true),
          {'key': 'h3', 'type': 'heading', 'label': 'H', 'more': 1},
        ]),
        fid: 11,
        en: false,
      );
      expect(c.more!.groups, [
        ['a2'],
        ['a3'],
      ]);
      c
        ..openMoreGroup()
        ..openMoreGroup()
        ..setValue(_f(c, 'a3'), 'x')
        ..removeMoreGroup(0);
      expect(c.valueOf(_f(c, 'a2')), 'x');
      expect(_shown(c), [true, false]);
      c.dispose();
    });
  });

  group('B. checked as the forum checks it (validate_fields() of plugin 2.9.5)', () {
    final d = _json('multi_validate_cases');
    final fields = d['fields'] as Map<String, dynamic>;
    final maxRe = RegExp(r'最多 (\d+) 个字（目前 (\d+) 个）$');
    FormPostIssueKind kindOf(String message) => message.endsWith('为必填')
        ? FormPostIssueKind.required
        : message.endsWith('开头的网址')
        ? FormPostIssueKind.url
        : maxRe.hasMatch(message)
        ? FormPostIssueKind.tooLong
        : fail('a message of the plugin not known here: $message');

    for (final c in (d['cases'] as List).cast<Map<String, dynamic>>()) {
      for (final MapEntry(key: variant, :value) in (c['results'] as Map<String, dynamic>).entries) {
        test('${c['name']} in $variant', () {
          final r = value as Map<String, dynamic>;
          final f = FormPostField.fromJson(fields[variant])!;
          // A PHP array with keys (a JSON object): its items in order, as `implode()` takes them. Absent: null.
          final raw = switch (c['in']) {
            final Map<String, dynamic> m => m.values.toList(),
            final other => other,
          };
          expect(formPostCleanValue(f, raw), r['value']);
          final t = FormPostTemplate.fromJson({
            'id': 1,
            'name': 't',
            'fields': [fields[variant]],
          })!;
          final issues = formPostIssues(t, {'cover': raw}, const {});
          // The drives the forum refuses are its own rule (no multi-address field has it): left to the preview.
          final php = [
            for (final e in (r['errors'] as List).cast<Map<String, dynamic>>())
              if (!(e['msg'] as String).contains('不能用')) e['msg'] as String,
          ];
          expect(issues.map((i) => i.kind).toList(), php.map(kindOf).toList());
          for (final (i, message) in php.indexed) {
            // The numbers the forum names: its limit, and the length of the first line too long.
            if (maxRe.firstMatch(message) case final hit?) {
              expect(issues[i].max, int.parse(hit[1]!));
              expect(issues[i].length, int.parse(hit[2]!));
            }
          }
        });
      }
    }

    /// The problems of [value] in the field [variant] of the cases, alone in its template.
    List<FormPostIssue> issuesIn(String variant, Object? value) => formPostIssues(
      FormPostTemplate.fromJson({
        'id': 1,
        'name': 't',
        'fields': [fields[variant]],
      })!,
      {'cover': value},
      const {},
    );

    // The plugin's own results for these (`validate_fields()` of 2.9.5): no error for the first two, the third too
    // long by 31 characters.
    test('a line of http:// passes as one of https://', () {
      expect(issuesIn('multi10_max0_req0', 'http://example.com/a.jpg\n$_b'), isEmpty);
    });

    test('the length of a line in characters, as mb_strlen counts them: an emoji is one, not two', () {
      final line = 'https://example.com/${'\u{1F600}' * 6}';
      expect((line.runes.length, line.length), (26, 32));
      expect(issuesIn('multi10_max30_req0', line), isEmpty);
      expect(
        issuesIn('multi10_max30_req0', 'https://example.com/${'\u{1F600}' * 11}').map((i) => (i.kind, i.max, i.length)),
        [(FormPostIssueKind.tooLong, 30, 31)],
      );
    });

    test('a field without a label is named by its key, as the forum names it', () {
      final c = FormPostController(
        _with([
          {
            'key': 'flag',
            'type': 'checkbox',
            'label': '',
            'required': 1,
            'options': [
              {'value': 'yes', 'label': 'yes'},
            ],
          },
          {'key': 'cover', 'type': 'url', 'label': 'Cover', 'multi': 10},
        ]),
        fid: 11,
        en: false,
      );
      Map<String, String> issues() => c.issues(
        describe: (issue, label) => '$label:${issue.kind.name}',
        required: (label) => label,
        priceIssue: (_) => null,
        tags: false,
      );
      expect(issues(), {'flag': 'flag:required'});
      c
        ..setValue(_f(c, 'flag'), ['no'])
        ..setValue(_f(c, 'cover'), 'ftp://example.com/x.jpg\n$_a');
      expect(issues(), {'flag': 'flag:choice', 'cover': 'Cover:url'});
      c.dispose();
    });

    test('the cover named in the EPUB form: a line not a web address', () {
      final c = _form();
      c.setValue(_f(c, 'cover'), 'ftp://example.com/x.jpg\n$_a');
      final issues = c.issues(
        describe: (issue, label) => '$label:${issue.kind.name}',
        required: (label) => label,
        priceIssue: (_) => null,
        tags: false,
      );
      expect(issues['cover'], '封面图片网址:url');
      c.dispose();
    });

    test('a condition on a multi field reads its lines as one text, as the forum does', () {
      final c = FormPostController(
        _with([
          {'key': 'cover', 'type': 'url', 'label': 'C', 'multi': 10},
          {'key': 'one', 'type': 'text', 'label': 'One', 'showif': 'cover=$_a'},
          {'key': 'any', 'type': 'text', 'label': 'Any', 'showif': 'cover'},
        ]),
        fid: 11,
        en: false,
      );
      final cover = _f(c, 'cover');
      expect(c.hidden, {'one', 'any'});
      c.setValue(cover, _a);
      expect(c.hidden, isEmpty);
      c.setValue(cover, '$_a\n$_b');
      expect(c.hidden, {'one'});
      c.dispose();
    });
  });

  group('C. the boxes of the cover', () {
    test('typing writes the address trimmed, once; the caret moving writes nothing', () {
      final c = _form();
      final cover = _f(c, 'cover');
      var told = 0;
      c.addListener(() => told++);
      final box = c.lineControllers(cover).single..text = '  $_a ';
      expect(c.valueOf(cover), _a);
      expect(told, 1);
      box.selection = const TextSelection.collapsed(offset: 3);
      expect(told, 1);
      expect(c.valueOf(cover), _a);
      c.dispose();
    });

    test('a box added changes neither the value nor what is sent; 10 boxes at most; the first is never removed', () {
      final c = _form();
      final cover = _f(c, 'cover');
      c.lineControllers(cover).single.text = _a;
      final sending = c.sending;
      expect(c.addLine(cover), isNotNull);
      expect(c.valueOf(cover), _a);
      expect(c.sending, sending);
      for (var i = 0; i < 12; i++) {
        c.addLine(cover);
      }
      expect(c.lineControllers(cover), hasLength(10));
      expect(c.addLine(cover), isNull);
      c.removeLine(cover, 0);
      expect(c.lineControllers(cover), hasLength(10));
      expect(c.lineControllers(cover).first.text, _a);
      c.dispose();
    });

    test(r'boxes " a ", "", "   ", "b": sent as "a\nb"', () {
      final c = _form();
      final cover = _f(c, 'cover');
      c.lineControllers(cover).single.text = ' $_a ';
      c.addLine(cover);
      c.addLine(cover)!.text = '   ';
      c.addLine(cover)!.text = _b;
      expect(_sent(c)['fp[cover]'], '$_a\n$_b');
      c.removeLine(cover, 1);
      expect(c.lineControllers(cover).map((e) => e.text), [' $_a ', '   ', _b]);
      expect(_sent(c)['fp[cover]'], '$_a\n$_b');
      c.dispose();
    });

    test('a box removed takes its address out of the value and of what is sent', () {
      final c = _form();
      final cover = _f(c, 'cover');
      c.lineControllers(cover).single.text = _a;
      c.addLine(cover)!.text = _b;
      c.removeLine(cover, 1);
      expect(c.valueOf(cover), _a);
      expect(_sent(c)['fp[cover]'], _a);
      c.dispose();
    });

    test('a value set from elsewhere goes into the boxes in place: the same boxes, an empty one added kept', () {
      final c = _form();
      final cover = _f(c, 'cover');
      final first = c.lineControllers(cover).single..text = _a;
      final second = c.addLine(cover)!..text = _b;
      final empty = c.addLine(cover)!;
      c.setValue(cover, _read);
      var lines = c.lineControllers(cover);
      expect(lines.map((e) => e.text), [_read, '']);
      expect(identical(lines[0], first), isTrue, reason: 'the box the member may be in');
      expect(identical(lines[1], empty), isTrue, reason: 'an empty box the member added stays');
      expect(lines.contains(second), isFalse, reason: 'a box holding an address no longer there goes');
      expect(c.valueOf(cover), _read);

      c.setValue(cover, '$_read\n$_a\n$_b');
      lines = c.lineControllers(cover);
      expect(lines.map((e) => e.text), [_read, _a, _b]);
      expect(identical(lines[0], first) && identical(lines[1], empty), isTrue);

      c.setValue(cover, '');
      lines = c.lineControllers(cover);
      expect(lines.map((e) => e.text), ['']);
      expect(identical(lines.single, first), isTrue, reason: 'the first box is emptied, never removed');
      expect(c.valueOf(cover), '');
      c.dispose();
    });

    test('a value the boxes show already rewrites none of them: an empty box keeps its place', () {
      final c = _form();
      final cover = _f(c, 'cover');
      c.lineControllers(cover).single.text = _a;
      c.addLine(cover);
      final third = c.addLine(cover)!..text = _read;
      c.applyFetch(const FormPostFetchResult(fills: {'cover': _a}), onlyEmpty: false);
      final lines = c.lineControllers(cover);
      expect(lines.map((e) => e.text), [_a, '', _read]);
      expect(lines.last, same(third), reason: 'the box the member may be in');
      c.dispose();
    });

    test('a read rewrites the box whose address changes alone: one with spaces around its address stays as typed', () {
      final c = _form();
      final cover = _f(c, 'cover');
      c.lineControllers(cover).single.text = _a;
      c.addLine(cover)!.text = ' $_b ';
      c.applyFetch(const FormPostFetchResult(fills: {'cover': _read}), onlyEmpty: false);
      expect(c.lineControllers(cover).map((e) => e.text), [_read, ' $_b ']);
      expect(c.valueOf(cover), '$_read\n$_b');
      c.dispose();
    });

    test('lines pasted into a box: a box each; lines past the last box stay in it, which the check reports', () {
      final c = _form();
      final cover = _f(c, 'cover');
      final box = c.lineControllers(cover).single..text = '$_a\r\n$_b\n';
      expect(c.valueOf(cover), '$_a\n$_b', reason: 'the lines before the split too');
      final last = c.splitLine(cover, box);
      var lines = c.lineControllers(cover);
      expect(lines.map((e) => e.text), [_a, _b]);
      expect(identical(last, lines[1]), isTrue);
      expect(c.valueOf(cover), '$_a\n$_b');
      expect(c.splitLine(cover, box), isNull, reason: 'no line break');

      for (var i = 0; i < 7; i++) {
        c.addLine(cover)!.text = 'https://example.com/$i.jpg';
      }
      final ninth = c.lineControllers(cover).last;
      expect(c.lineControllers(cover), hasLength(9));
      ninth.text = 'https://example.com/p.jpg\nhttps://example.com/q.jpg\nhttps://example.com/r.jpg';
      c.splitLine(cover, ninth);
      lines = c.lineControllers(cover);
      expect(lines, hasLength(10));
      expect(lines.skip(8).map((e) => e.text), ['https://example.com/p.jpg', 'https://example.com/q.jpg $_read']);
      expect(c.valueOf(cover), endsWith('\nhttps://example.com/p.jpg\nhttps://example.com/q.jpg $_read'));
      expect(_kinds(c, 'cover'), [FormPostIssueKind.url]);
      c.dispose();
    });

    test('lines pasted into a box before another: theirs come right after it, the other one after them', () {
      final c = _form();
      final cover = _f(c, 'cover');
      final first = c.lineControllers(cover).single..text = _a;
      c.addLine(cover)!.text = _b;
      first.text = '$_a\n$_read';
      c.splitLine(cover, first);
      expect(c.lineControllers(cover).map((e) => e.text), [_a, _read, _b]);
      expect(c.valueOf(cover), '$_a\n$_read\n$_b');
      c.dispose();
    });

    test('lines pasted with lone carriage returns, which the forum reads as line breaks: a box each', () {
      final c = _form();
      final cover = _f(c, 'cover');
      final box = c.lineControllers(cover).single..text = '$_a\r$_b';
      expect(c.splitLine(cover, box), isNotNull);
      expect(c.lineControllers(cover).map((e) => e.text), [_a, _b]);
      expect(c.valueOf(cover), '$_a\n$_b');
      c.dispose();
    });

    test('the error shown stays while a box is added or the caret moves, and goes once the address changes', () {
      final c = _form();
      final cover = _f(c, 'cover');
      final box = c.lineControllers(cover).single..text = 'ftp://example.com/x.jpg';
      c
        ..showIssues({'cover': 'bad'})
        ..addLine(cover);
      expect(c.errors['cover'], 'bad');
      box.selection = const TextSelection.collapsed(offset: 2);
      c.removeLine(cover, 1);
      expect(c.errors['cover'], 'bad');
      box.text = _a;
      expect(c.errors.containsKey('cover'), isFalse);
      c.dispose();
    });
  });

  group('D. the groups of links', () {
    test('not shown: off the screen only, still sent (empty) and checked', () {
      final c = _form();
      final keys = {'link2', 'code2', 'link3', 'code3', 'link4', 'code4', 'link5', 'code5'};
      expect(c.moreHidden, keys);
      expect(c.hidden.intersection(keys), isEmpty);
      final sent = _sent(c);
      for (final k in keys) {
        expect(sent['fp[$k]'], '', reason: k);
      }
      c.dispose();
    });

    test("shown one by one; a group removed takes the next one's values, trimmed; the last one shown goes", () {
      final c = _form();
      expect(c.openMoreGroup(), 'link2');
      expect(c.openMoreGroup(), 'link3');
      c.textController(_f(c, 'link2')).text = 'https://example.com/2';
      c.textController(_f(c, 'link3')).text = 'https://example.com/3';
      c.textController(_f(c, 'code3')).text = ' c3 ';
      c.removeMoreGroup(0);
      expect(c.valueOf(_f(c, 'link2')), 'https://example.com/3');
      expect(c.valueOf(_f(c, 'code2')), 'c3');
      expect(c.textController(_f(c, 'link2')).text, 'https://example.com/3');
      expect(c.valueOf(_f(c, 'link3')), '');
      expect(c.valueOf(_f(c, 'code3')), '');
      expect(_shown(c), [true, false, false, false]);

      // Emptied, typed or set, it stays: the website took a field away from under the member's typing.
      c.textController(_f(c, 'link2')).text = '';
      c.setValue(_f(c, 'code2'), '');
      expect(_shown(c), [true, false, false, false]);
      expect(c.openMoreGroup(), 'link3');
      c.removeMoreGroup(1);
      expect(_shown(c), [true, false, false, false]);
      for (var i = 0; i < 3; i++) {
        c.openMoreGroup();
      }
      expect(c.openMoreGroup(), isNull);
      expect(c.moreHidden, isEmpty);
      c.dispose();
    });

    test('a group removed while the last one holds values: each takes the next one, the last emptied and hidden', () {
      final c = _form();
      for (var i = 0; i < 4; i++) {
        c.openMoreGroup();
      }
      for (var n = 2; n <= 5; n++) {
        c
          ..setValue(_f(c, 'link$n'), 'https://example.com/$n')
          ..setValue(_f(c, 'code$n'), 'c$n');
      }
      c.removeMoreGroup(0);
      expect(
        [for (var n = 2; n <= 5; n++) c.valueOf(_f(c, 'link$n'))],
        [
          'https://example.com/3',
          'https://example.com/4',
          'https://example.com/5',
          '',
        ],
      );
      expect(c.valueOf(_f(c, 'code4')), 'c5');
      expect(c.valueOf(_f(c, 'code5')), '');
      expect(_sent(c)['fp[link5]'], '', reason: 'link 5 is sent once, as link 4');
      expect(_shown(c), [true, true, true, false]);
      c.dispose();
    });

    test('a checkbox of a group takes the choices of the next one when a group before it is removed', () {
      final options = [
        {'value': 'x', 'label': 'x'},
        {'value': 'y', 'label': 'y'},
      ];
      final c = FormPostController(
        _with([
          {'key': 'tag', 'type': 'checkbox', 'label': 'T', 'options': options},
          {'key': 'tag2', 'type': 'checkbox', 'label': 'T2', 'options': options, 'more': 1},
          {'key': 'tag3', 'type': 'checkbox', 'label': 'T3', 'options': options, 'more': 1},
        ]),
        fid: 11,
        en: false,
      );
      c
        ..setValue(_f(c, 'tag3'), ['x'])
        ..removeMoreGroup(0);
      expect(c.valueOf(_f(c, 'tag2')), ['x']);
      expect(c.valueOf(_f(c, 'tag3')), isEmpty);
      c.dispose();
    });

    test('a group whose field has a default is shown: the default is sent, so the member sees it', () {
      final c = FormPostController(
        _with([
          {'key': 'link', 'type': 'url', 'label': 'L'},
          {'key': 'link2', 'type': 'url', 'label': 'L2', 'more': 1, 'default': 'https://example.com/d'},
        ]),
        fid: 11,
        en: false,
      );
      expect(_shown(c), [true]);
      expect(_sent(c)['fp[link2]'], 'https://example.com/d');
      c.dispose();
    });

    test('a value of spaces alone in a draft shows no group', () {
      final c = _form()
        ..restoreDraft({
          'tpl': 2,
          'values': {'link2': '   '},
        });
      expect(_shown(c), [false, false, false, false]);
      c.dispose();
    });

    test('a draft shows the groups holding values; an error shows its group, one hidden by a condition the form', () {
      final c = _form()
        ..restoreDraft({
          'tpl': 2,
          'values': {'link4': 'https://example.com/4'},
        });
      expect(_shown(c), [false, false, true, false]);
      c.showIssues({'code5': 'x'});
      expect(_shown(c), [false, false, true, true]);
      c.showErrors([const FormPostError('code3', 'bad')]);
      expect(_shown(c), [false, true, true, true]);
      expect(c.errors['code3'], 'bad');
      // The subtitle, hidden while has_sub is not checked: no widget would show its error.
      c.showErrors([const FormPostError('subtitle', 'missing')]);
      expect(c.errors, {'': 'missing'});
      c.dispose();
    });

    test('an image goes into no textarea of a group not shown', () {
      final c = FormPostController(
        _with([
          {'key': 'x', 'type': 'text', 'label': 'X'},
          {'key': 'note', 'type': 'textarea', 'label': 'N', 'showif': 'x'},
          {'key': 'note2', 'type': 'textarea', 'label': 'N2', 'more': 1},
        ]),
        fid: 11,
        en: false,
      );
      expect(c.hidden, {'note'});
      expect(c.uploadTarget, isNull);
      c.openMoreGroup();
      expect(c.uploadTarget, 'note2');
      c.dispose();
    });

    test('an image put into a textarea of a group not shown shows the group: nothing is posted unseen', () {
      final c =
          FormPostController(
              _with([
                {'key': 'note', 'type': 'textarea', 'label': 'N'},
                {'key': 'note2', 'type': 'textarea', 'label': 'N2', 'more': 1},
                {'key': 'note3', 'type': 'textarea', 'label': 'N3', 'more': 1},
              ]),
              fid: 11,
              en: false,
            )
            ..openMoreGroup()
            // The group the image was asked for, removed while it went up.
            ..removeMoreGroup(0);
      expect(_shown(c), [false, false]);
      c.insertInto('note2', '[attachimg]5[/attachimg]\n');
      expect(_shown(c), [true, false]);
      expect(c.moreHidden, {'note3'});
      expect(_sent(c)['fp[note2]'], '[attachimg]5[/attachimg]\n');
      c.dispose();
    });
  });

  group('E. a product read', () {
    const read = FormPostFetchResult(fills: {'cover': _read});

    test('the address read takes the place of the first one, the others stay; nothing read changes nothing', () {
      final c = _form();
      final cover = _f(c, 'cover');
      c.setValue(cover, '$_a\n$_b');
      expect(c.fetchConflicts(read), ['封面图片网址']);
      expect(c.applyFetch(read, onlyEmpty: true), 0);
      expect(c.valueOf(cover), '$_a\n$_b');
      expect(c.applyFetch(read, onlyEmpty: false), 1);
      expect(c.valueOf(cover), '$_read\n$_b');
      expect(c.lineControllers(cover).map((e) => e.text), [_read, _b]);
      const none = FormPostFetchResult(fills: {'cover': '  '});
      expect(c.fetchConflicts(none), isEmpty);
      expect(c.applyFetch(none, onlyEmpty: false), 0);
      expect(c.valueOf(cover), '$_read\n$_b');
      c.dispose();
    });

    test('the first box empty, the second holding an address: the read replaces that address, after asking', () {
      final c = _form();
      final cover = _f(c, 'cover');
      c.addLine(cover)!.text = _a;
      expect(c.lineControllers(cover).map((e) => e.text), ['', _a]);
      expect(c.fetchConflicts(read), ['封面图片网址']);
      expect(c.applyFetch(read, onlyEmpty: false), 1);
      expect(c.valueOf(cover), _read);
      expect(c.lineControllers(cover).map((e) => e.text), [_read]);
      c.dispose();
    });

    test('a read the same as the first of several addresses asks nothing', () {
      final c = _form();
      c.setValue(_f(c, 'cover'), '$_read\n$_b');
      expect(c.fetchConflicts(read), isEmpty);
      c.dispose();
    });

    test('a read that fills a field of a group not shown shows the group', () {
      final c = _form();
      expect(c.applyFetch(const FormPostFetchResult(fills: {'link2': 'https://example.com/2'}), onlyEmpty: false), 1);
      expect(c.valueOf(_f(c, 'link2')), 'https://example.com/2');
      expect(_shown(c), [true, false, false, false]);
      c.dispose();
    });

    test('has_sub: a read without the choice unchecks it after asking, named by its key; one with it shows the '
        'subtitle', () {
      final c = _form();
      final hasSub = _f(c, 'has_sub');
      c.setValue(hasSub, ['有副标题']);
      const unchecked = FormPostFetchResult(fills: {'has_sub': <String>[]});
      expect(c.fetchConflicts(unchecked), ['has_sub']);
      c.applyFetch(unchecked, onlyEmpty: false);
      expect(c.valueOf(hasSub), isEmpty);
      expect(c.hidden, contains('subtitle'));
      c.applyFetch(
        const FormPostFetchResult(
          fills: {
            'has_sub': ['有副标题'],
            'subtitle': 'Sub',
          },
        ),
        onlyEmpty: false,
      );
      expect(c.hidden, isNot(contains('subtitle')));
      expect(c.valueOf(_f(c, 'subtitle')), 'Sub');
      c.dispose();
    });
  });

  group('F. local drafts', () {
    test('a draft comes back as it was written', () {
      final c = _form();
      c
        ..setValue(_f(c, 'cover'), '$_a\n$_b')
        ..openMoreGroup()
        ..setValue(_f(c, 'link2'), 'https://example.com/2');
      final draft = jsonEncode(c.toDraft());
      final back = _form();
      expect(back.restoreDraft(jsonDecode(draft) as Map<String, dynamic>), (sameTemplate: true, leftOut: false));
      expect(jsonEncode(back.toDraft()), draft);
      expect(_shown(back), [true, false, false, false]);
      expect(back.lineControllers(_f(back, 'cover')).map((e) => e.text), [_a, _b]);
      c.dispose();
      back.dispose();
    });

    test('a value as written stays so until a box changes', () {
      final c = _form();
      final cover = _f(c, 'cover');
      expect(
        c.restoreDraft({
          'tpl': 2,
          'values': {'cover': ' $_a'},
        }).leftOut,
        isFalse,
      );
      expect(c.valueOf(cover), ' $_a');
      final box = c.lineControllers(cover).single;
      expect(box.text, _a);
      box.selection = const TextSelection.collapsed(offset: 3);
      c.addLine(cover);
      expect(c.valueOf(cover), ' $_a', reason: 'neither the caret nor an empty box changes it');
      box.text = _b;
      expect(c.valueOf(cover), _b);
      c.dispose();
    });

    test('an address with a no-break, full-width or zero-width space around it: the value what its box shows', () {
      // Dart trims these, as the website's boxes do; PHP does not: kept, one would go into the `[img]` or fail the
      // check under a box that looks right.
      for (final (raw, shown) in [
        ('$_a ', _a),
        ('　$_a　', _a),
        ('$_a﻿', _a),
        ('$_a\n　$_b', '$_a\n$_b'),
      ]) {
        final c = _form();
        final cover = _f(c, 'cover');
        final reason = jsonEncode(raw);
        expect(
          c.restoreDraft({
            'tpl': 2,
            'values': {'cover': raw},
          }).leftOut,
          isFalse,
          reason: reason,
        );
        expect(c.valueOf(cover), shown, reason: reason);
        expect(_sent(c)['fp[cover]'], shown, reason: reason);
        expect(_kinds(c, 'cover'), isEmpty, reason: reason);
        c.dispose();
      }
    });

    test('10 addresses, as many as the boxes: nothing left out, the value as written', () {
      final c = _form();
      final cover = _f(c, 'cover');
      final ten = [for (var i = 0; i < 10; i++) 'https://example.com/$i.jpg'].join('\n');
      expect(
        c.restoreDraft({
          'tpl': 2,
          'values': {'cover': ten},
        }).leftOut,
        isFalse,
      );
      expect(c.lineControllers(cover), hasLength(10));
      expect(c.valueOf(cover), ten);
      c.dispose();
    });

    test('11 addresses: 10 boxes, the draft kept aside, the value the 10 the boxes show', () {
      final c = _form();
      final cover = _f(c, 'cover');
      final many = [for (var i = 0; i < 11; i++) 'https://example.com/$i.jpg'];
      expect(
        c.restoreDraft({
          'tpl': 2,
          'values': {'cover': many.join('\n')},
        }).leftOut,
        isTrue,
      );
      expect(c.lineControllers(cover), hasLength(10));
      expect(c.valueOf(cover), many.take(10).join('\n'));
      expect(_sent(c)['fp[cover]']!.split('\n'), hasLength(10));
      c.dispose();
    });

    test('the draft written after one of 11 addresses was restored: nothing left out again', () {
      final c = _form()
        ..restoreDraft({
          'tpl': 2,
          'values': {
            'cover': [for (var i = 0; i < 11; i++) 'https://example.com/$i.jpg'].join('\n'),
          },
        });
      // As the page writes its draft next, nothing typed.
      final next = _form();
      expect(next.restoreDraft(jsonDecode(jsonEncode(c.toDraft())) as Map<String, dynamic>).leftOut, isFalse);
      final cover = _f(next, 'cover');
      expect(next.lineControllers(cover), hasLength(10));
      expect(formPostValueStr(next.valueOf(cover)).split('\n'), hasLength(10));
      c.dispose();
      next.dispose();
    });

    test('one address into the 2.9.5 form: one box, nothing left out', () {
      final c = _form();
      expect(
        c.restoreDraft({
          'tpl': 2,
          'values': {'cover': _a},
        }).leftOut,
        isFalse,
      );
      expect(c.lineControllers(_f(c, 'cover')).map((e) => e.text), [_a]);
      c.dispose();
    });

    test('two addresses into the cover of an older answer: a space between, still reported, the draft kept aside', () {
      final c = _form(older: true);
      final cover = _f(c, 'cover');
      final r = c.restoreDraft({
        'tpl': 2,
        'values': {'cover': '$_a\r\n$_b', 'link2': 'https://example.com/2'},
      });
      expect(r.leftOut, isTrue);
      expect(c.valueOf(cover), '$_a $_b');
      expect(c.textController(cover).text, '$_a $_b');
      expect(_kinds(c, 'cover'), [FormPostIssueKind.url]);
      expect(c.valueOf(_f(c, 'link2')), 'https://example.com/2');
      expect(_sent(c)['fp[link2]'], 'https://example.com/2');
      c.dispose();
    });

    test('a value of one line ending in a line break, in a field of one line: nothing left out', () {
      final c = _form(older: true);
      final r = c.restoreDraft({
        'tpl': 2,
        'values': {'cover': '$_a\n', 'book': 'B\r\n'},
      });
      expect(r.leftOut, isFalse);
      expect(_kinds(c, 'cover'), isEmpty);
      c.dispose();
    });

    test('the summary: has_sub as its choice alone, several addresses a line each under the name, one as before', () {
      final c = _form();
      final cover = _f(c, 'cover');
      c
        ..setValue(_f(c, 'has_sub'), ['有副标题'])
        ..setValue(cover, _a);
      final lines = c.summary().split('\n');
      expect(lines, contains('有副标题'));
      expect(lines, contains('封面图片网址：$_a'));
      expect(lines.where((l) => l.contains('has_sub')), isEmpty);
      c.setValue(cover, '$_a\n$_b');
      expect(c.summary(), contains('封面图片网址：\n$_a\n$_b'));
      c.dispose();
    });
  });

  group('G. a share text pasted into a link of a group, as the plugin reads it', () {
    // Results of the plugin's own PHP (`share_normalize()`) on the EPUB fields.
    final cases = <String, (Map<String, String>, Map<String, String>)>{
      'share text with its code in link2': (
        {'link': 'https://example.com/first', 'link2': '链接: https://pan.baidu.com/s/1Two 提取码: tw02'},
        {'link2': 'https://pan.baidu.com/s/1Two', 'code2': 'tw02'},
      ),
      'two Baidu links in link3, link4 and link5 empty': (
        {'link3': 'https://pan.baidu.com/s/1aaa 提取码: aa11 https://pan.baidu.com/s/1bbb 提取码: bb22'},
        {'link3': 'https://pan.baidu.com/s/1aaa', 'code3': 'aa11'},
      ),
      'several links in link5: there is no next group': (
        {
          'link': 'https://example.com/first',
          'link5':
              '链接：https://pan.baidu.com/s/1AbCdEfGh 提取码：ab12\n备用 MEGA：https://mega.nz/folder/AbCdEf#KeyKeyKey\n'
              'Google Drive：https://drive.google.com/drive/folders/XyZ123\n说明：https://example.com/help',
        },
        {'link5': 'https://pan.baidu.com/s/1AbCdEfGh', 'code5': 'ab12'},
      ),
    };
    for (final MapEntry(key: name, value: (input, out)) in cases.entries) {
      test(name, () {
        final def = _epub();
        final c = FormPostController(def, fid: 11, en: false);
        for (final MapEntry(:key, :value) in input.entries) {
          c.setValue(_f(c, key), value);
        }
        final normalized = formPostNormalized(c.template!, def.drives, c.values);
        for (final MapEntry(:key, :value) in out.entries) {
          expect(normalized[key], value, reason: key);
        }
        c.dispose();
      });
    }
  });

  group('H. on the screen', () {
    testWidgets('a box added takes the cursor; a box removed gives it to the one above; 10 boxes turn add off', (
      tester,
    ) async {
      final c = _form();
      await _pump(tester, c);
      final cover = _f(c, 'cover');
      final add = find.text(t.formPost.addLine);
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pump();
      await tester.pump();
      final second = c.lineControllers(cover)[1];
      expect(_focused(tester, find.byKey(ObjectKey(second))), isTrue);
      await tester.enterText(_box(second), _b);
      await tester.pump();
      expect(_focused(tester, find.byKey(ObjectKey(second))), isTrue, reason: 'kept after the rebuild');
      await tester.tap(find.byTooltip(t.formPost.removeLine));
      await tester.pump();
      await tester.pump();
      final first = c.lineControllers(cover).single;
      expect(_focused(tester, find.byKey(ObjectKey(first))), isTrue);
      for (var i = 0; i < 9; i++) {
        await tester.tap(add);
        await tester.pump();
      }
      expect(c.lineControllers(cover), hasLength(10));
      expect(_textButton(tester, t.formPost.addLine).onPressed, isNull, reason: 'off at the limit, not gone');
      await _done(tester, c);
    });

    testWidgets('add off at 10, on again after a remove; the box it adds then takes the cursor', (tester) async {
      final c = _form();
      await _pump(tester, c);
      final cover = _f(c, 'cover');
      final add = find.text(t.formPost.addLine);
      for (var i = 0; i < 9; i++) {
        await tester.ensureVisible(add);
        await tester.tap(add);
        await tester.pump();
        await tester.pump();
      }
      expect(c.lineControllers(cover), hasLength(10));
      expect(_textButton(tester, t.formPost.addLine).onPressed, isNull);
      expect(find.byTooltip(t.formPost.removeLine), findsNWidgets(9));
      await tester.tap(find.byTooltip(t.formPost.removeLine).at(4));
      await tester.pump();
      await tester.pump();
      expect(c.lineControllers(cover), hasLength(9));
      expect(_textButton(tester, t.formPost.addLine).onPressed, isNotNull, reason: 'on again after a remove');
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pump();
      await tester.pump();
      expect(c.lineControllers(cover), hasLength(10));
      expect(_textButton(tester, t.formPost.addLine).onPressed, isNull);
      expect(_focused(tester, find.byKey(ObjectKey(c.lineControllers(cover).last))), isTrue);
      expect(tester.takeException(), isNull);
      await _done(tester, c);
    });

    // A second press of a remove button before the next frame (a double tap in a slow frame, a key repeated) finds
    // the row on the screen still: it removes nothing more, the box after it stays.
    testWidgets('the remove button of the last box tapped twice before the next frame: that box alone goes', (
      tester,
    ) async {
      final c = _form();
      final cover = _f(c, 'cover');
      c.setValue(cover, '$_a\n$_b\n$_c');
      await _pump(tester, c);
      final remove = find.byTooltip(t.formPost.removeLine).last;
      await tester.tap(remove);
      await tester.tap(remove);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(c.lineControllers(cover).map((e) => e.text), [_a, _b]);
      await _done(tester, c);
    });

    testWidgets('the remove button of a middle box tapped twice before the next frame: the box after it stays', (
      tester,
    ) async {
      final c = _form();
      final cover = _f(c, 'cover');
      c.setValue(cover, '$_a\n$_b\n$_c');
      await _pump(tester, c);
      final remove = find.byTooltip(t.formPost.removeLine).first;
      await tester.tap(remove);
      await tester.tap(remove);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(c.lineControllers(cover).map((e) => e.text), [_a, _c]);
      expect(c.valueOf(cover), '$_a\n$_c');
      await _done(tester, c);
    });

    testWidgets('Enter twice on the remove button of a middle box before the next frame: the box after it stays', (
      tester,
    ) async {
      final c = _form();
      final cover = _f(c, 'cover');
      c.setValue(cover, '$_a\n$_b\n$_c');
      await _pump(tester, c);
      await tester.tap(_box(c.lineControllers(cover)[1]));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<IconButton>()?.tooltip,
        t.formPost.removeLine,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(c.lineControllers(cover).map((e) => e.text), [_a, _c]);
      expect(_focused(tester, find.byKey(ObjectKey(c.lineControllers(cover).first))), isTrue);
      await _done(tester, c);
    });

    testWidgets('the remove button of a group tapped twice before the next frame: the group after it stays', (
      tester,
    ) async {
      final c = _form();
      for (final (key, value) in [
        ('link2', 'https://example.com/s/two'),
        ('code2', 'aaaa'),
        ('link3', 'https://example.com/s/three'),
        ('code3', 'bbbb'),
        ('link4', 'https://example.com/s/four'),
        ('code4', 'cccc'),
      ]) {
        c.setValue(_f(c, key), value);
      }
      await _pump(tester, c);
      final remove = find.byTooltip(t.formPost.removeGroup).first;
      await tester.ensureVisible(remove);
      await tester.pump();
      final at = tester.getCenter(remove);
      await tester.tapAt(at);
      await tester.tapAt(at);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        [
          for (final key in ['link2', 'code2', 'link3', 'code3', 'link4', 'code4']) c.valueOf(_f(c, key)),
        ],
        ['https://example.com/s/three', 'bbbb', 'https://example.com/s/four', 'cccc', '', ''],
      );
      expect(_shown(c), [true, true, false, false]);
      // The next press, after the frame, removes the group shown there now.
      await tester.tap(find.byTooltip(t.formPost.removeGroup).first);
      await tester.pump();
      await tester.pump();
      expect(c.valueOf(_f(c, 'link2')), 'https://example.com/s/four');
      expect(_shown(c), [true, false, false, false]);
      await _done(tester, c);
    });

    testWidgets('while an image goes up no group is removed: it may be for a field of one; one is still added', (
      tester,
    ) async {
      final c = _form();
      c.setValue(_f(c, 'link2'), 'https://example.com/s/two');
      await _pump(tester, c, uploading: true);
      expect(_iconButton(tester, t.formPost.removeGroup).onPressed, isNull);
      expect(tester.widget<TextButton>(find.byKey(_addGroup)).onPressed, isNotNull);
      await _pump(tester, c);
      expect(_iconButton(tester, t.formPost.removeGroup).onPressed, isNotNull);
      await _done(tester, c);
    });

    testWidgets('a box removed while the cursor is in another field: the cursor stays there', (tester) async {
      final c = _form();
      final cover = _f(c, 'cover');
      c.setValue(cover, '$_a\n$_b');
      await _pump(tester, c);
      await tester.showKeyboard(find.descendant(of: _field('book'), matching: find.byType(TextField)));
      await tester.pump();
      expect(_focused(tester, _field('book')), isTrue);
      await tester.tap(find.byTooltip(t.formPost.removeLine));
      await tester.pump();
      await tester.pump();
      expect(c.lineControllers(cover), hasLength(1));
      expect(_focused(tester, _field('book')), isTrue);
      await _done(tester, c);
    });

    testWidgets('two lines pasted into a box: two boxes, the cursor in the second', (tester) async {
      final c = _form();
      await _pump(tester, c);
      final cover = _f(c, 'cover');
      await tester.enterText(_box(c.lineControllers(cover).single), '$_a\n$_b');
      await tester.pump();
      await tester.pump();
      final lines = c.lineControllers(cover);
      expect(lines.map((e) => e.text), [_a, _b]);
      expect(find.descendant(of: _field('cover'), matching: find.byType(TextField)), findsNWidgets(2));
      expect(_focused(tester, find.byKey(ObjectKey(lines[1]))), isTrue);
      expect(c.valueOf(cover), '$_a\n$_b');
      await _done(tester, c);
    });

    testWidgets('two lines pasted into a middle box: they take its place, the box after it stays after them', (
      tester,
    ) async {
      final c = _form();
      final cover = _f(c, 'cover');
      c.setValue(cover, '$_a\n$_b\n$_c');
      await _pump(tester, c);
      final middle = c.lineControllers(cover)[1];
      await tester.enterText(_box(middle), 'https://example.com/x.jpg\nhttps://example.com/y.jpg');
      await tester.pump();
      await tester.pump();
      final lines = c.lineControllers(cover);
      expect(lines.map((e) => e.text), [_a, 'https://example.com/x.jpg', 'https://example.com/y.jpg', _c]);
      expect(lines[1], same(middle));
      expect(_focused(tester, find.byKey(ObjectKey(lines[2]))), isTrue);
      await _done(tester, c);
    });

    testWidgets('three lines pasted into the last of 10 boxes: they stay in it, a space between, reported', (
      tester,
    ) async {
      final c = _form();
      final cover = _f(c, 'cover');
      c.setValue(cover, [for (var i = 0; i < 10; i++) 'https://example.com/$i.jpg'].join('\n'));
      await _pump(tester, c);
      final last = c.lineControllers(cover).last;
      await tester.ensureVisible(_box(last));
      await tester.enterText(
        _box(last),
        'https://example.com/x.jpg\nhttps://example.com/y.jpg\nhttps://example.com/z.jpg',
      );
      await tester.pump();
      await tester.pump();
      final lines = c.lineControllers(cover);
      expect(lines, hasLength(10));
      expect(lines.last.text, 'https://example.com/x.jpg https://example.com/y.jpg https://example.com/z.jpg');
      expect(_focused(tester, find.byKey(ObjectKey(lines.last))), isTrue);
      expect(_kinds(c, 'cover'), contains(FormPostIssueKind.url));
      expect(_textButton(tester, t.formPost.addLine).onPressed, isNull);
      await _done(tester, c);
    });

    testWidgets('two lines pasted into a middle one of 10 boxes: they stay in it, a space between', (tester) async {
      final c = _form();
      final cover = _f(c, 'cover');
      c.setValue(cover, [for (var i = 0; i < 10; i++) 'https://example.com/$i.jpg'].join('\n'));
      await _pump(tester, c);
      final fifth = c.lineControllers(cover)[4];
      await tester.enterText(_box(fifth), 'https://example.com/x.jpg\nhttps://example.com/y.jpg');
      await tester.pump();
      await tester.pump();
      final lines = c.lineControllers(cover);
      expect(lines, hasLength(10));
      expect(lines[4].text, 'https://example.com/x.jpg https://example.com/y.jpg');
      expect(lines[5].text, 'https://example.com/5.jpg');
      expect(_focused(tester, find.byKey(ObjectKey(lines[4]))), isTrue);
      await _done(tester, c);
    });

    testWidgets('a product read while the cursor is in a box: the box and the cursor stay', (tester) async {
      final c = _form();
      await _pump(tester, c);
      final cover = _f(c, 'cover');
      final first = c.lineControllers(cover).single;
      await tester.enterText(_box(first), _a);
      await tester.pump();
      final editing = find.descendant(of: find.byKey(ObjectKey(first)), matching: find.byType(EditableText));
      final state = tester.state(editing);
      c.applyFetch(const FormPostFetchResult(fills: {'cover': _read}), onlyEmpty: false);
      await tester.pump();
      expect(c.lineControllers(cover).single, same(first));
      expect(first.text, _read);
      expect(tester.state(editing), same(state));
      expect(_focused(tester, find.byKey(ObjectKey(first))), isTrue);

      // In an empty box just added: it stays, with the cursor.
      await tester.tap(find.text(t.formPost.addLine));
      await tester.pump();
      await tester.pump();
      final added = c.lineControllers(cover).last;
      expect(_focused(tester, find.byKey(ObjectKey(added))), isTrue);
      c.applyFetch(const FormPostFetchResult(fills: {'cover': _b}), onlyEmpty: false);
      await tester.pump();
      expect(c.lineControllers(cover).map((e) => e.text), [_b, '']);
      expect(c.lineControllers(cover).last, same(added));
      expect(_focused(tester, find.byKey(ObjectKey(added))), isTrue);
      await _done(tester, c);
    });

    testWidgets('a group added takes the cursor; the last one removed while typing in it gives it to the one before', (
      tester,
    ) async {
      final c = _form();
      await _pump(tester, c);
      expect(_field('link2'), findsNothing);
      await tester.ensureVisible(find.byKey(_addGroup));
      await tester.tap(find.byKey(_addGroup));
      await tester.pump();
      await tester.pump();
      expect(_focused(tester, _field('link2')), isTrue);
      await tester.ensureVisible(find.byKey(_addGroup));
      await tester.tap(find.byKey(_addGroup));
      await tester.pump();
      await tester.pump();
      expect(_focused(tester, _field('link3')), isTrue);
      await tester.enterText(
        find.descendant(of: _field('link3'), matching: find.byType(TextField)),
        'https://example.com/3',
      );
      await tester.tap(find.byTooltip(t.formPost.removeGroup).last);
      await tester.pump();
      await tester.pump();
      expect(_field('link3'), findsNothing);
      expect(_focused(tester, _field('link2')), isTrue);
      // The only group shown removed while typing in it: the cursor goes to the first link.
      await tester.enterText(
        find.descendant(of: _field('link2'), matching: find.byType(TextField)),
        'https://example.com/2',
      );
      await tester.tap(find.byTooltip(t.formPost.removeGroup));
      await tester.pump();
      await tester.pump();
      expect(_field('link2'), findsNothing);
      expect(_focused(tester, _field('link')), isTrue);
      expect(c.valueOf(_f(c, 'link2')), '');
      await _done(tester, c);
    });

    testWidgets('a group removed before the one typed in: the cursor goes with its text, the caret at its end', (
      tester,
    ) async {
      final c = _form();
      await _pump(tester, c);
      for (var i = 0; i < 2; i++) {
        await tester.ensureVisible(find.byKey(_addGroup));
        await tester.tap(find.byKey(_addGroup));
        await tester.pump();
        await tester.pump();
      }
      await tester.enterText(
        find.descendant(of: _field('link2'), matching: find.byType(TextField)),
        'https://example.com/2',
      );
      await tester.enterText(find.descendant(of: _field('code3'), matching: find.byType(TextField)), 'c3');
      await tester.pump();
      expect(_focused(tester, _field('code3')), isTrue);
      await tester.tap(find.byTooltip(t.formPost.removeGroup).first);
      await tester.pump();
      await tester.pump();
      expect(c.valueOf(_f(c, 'code2')), 'c3');
      expect(c.valueOf(_f(c, 'link2')), '');
      expect(_field('code3'), findsNothing);
      expect(_focused(tester, _field('code2')), isTrue);
      final code2 = tester.widget<EditableText>(
        find.descendant(of: _field('code2'), matching: find.byType(EditableText)),
      );
      expect(code2.controller.selection, const TextSelection.collapsed(offset: 2), reason: 'the caret at the end');
      await _done(tester, c);
    });

    testWidgets('the group typed in removed while the one after it moves up into its place: the cursor stays', (
      tester,
    ) async {
      final c = _form();
      await _pump(tester, c);
      for (var i = 0; i < 2; i++) {
        await tester.ensureVisible(find.byKey(_addGroup));
        await tester.tap(find.byKey(_addGroup));
        await tester.pump();
        await tester.pump();
      }
      await tester.enterText(
        find.descendant(of: _field('link3'), matching: find.byType(TextField)),
        'https://example.com/3',
      );
      await tester.enterText(
        find.descendant(of: _field('link2'), matching: find.byType(TextField)),
        'https://example.com/2',
      );
      await tester.pump();
      expect(_focused(tester, _field('link2')), isTrue);
      await tester.tap(find.byTooltip(t.formPost.removeGroup).first);
      await tester.pump();
      await tester.pump();
      expect(c.valueOf(_f(c, 'link2')), 'https://example.com/3');
      expect(_field('link3'), findsNothing);
      expect(_focused(tester, _field('link2')), isTrue);
      await _done(tester, c);
    });

    testWidgets('the fields a condition hides: the add-group button stays, the remove button goes to the next field', (
      tester,
    ) async {
      final c = FormPostController(
        _with([
          {'key': 'x', 'type': 'text', 'label': 'X'},
          {'key': 'link', 'type': 'url', 'label': 'L', 'showif': 'x'},
          {'key': 'code', 'type': 'text', 'label': 'C'},
          {'key': 'link2', 'type': 'url', 'label': 'L2', 'more': 1, 'showif': 'x'},
          {'key': 'code2', 'type': 'text', 'label': 'C2', 'more': 1},
        ]),
        fid: 11,
        en: false,
      );
      await _pump(tester, c);
      expect(_field('link'), findsNothing);
      expect(find.byKey(_addGroup), findsOneWidget);
      await tester.tap(find.byKey(_addGroup));
      await tester.pump();
      await tester.pump();
      expect(_field('link2'), findsNothing);
      final besideCode2 = find.ancestor(of: _field('code2'), matching: find.byType(Row)).first;
      expect(find.descendant(of: besideCode2, matching: find.byTooltip(t.formPost.removeGroup)), findsOneWidget);
      await tester.enterText(find.descendant(of: _field('x'), matching: find.byType(TextField)), 'x');
      await tester.pump();
      final besideLink2 = find.ancestor(of: _field('link2'), matching: find.byType(Row)).first;
      expect(find.descendant(of: besideLink2, matching: find.byTooltip(t.formPost.removeGroup)), findsOneWidget);
      expect(find.byTooltip(t.formPost.removeGroup), findsOneWidget);
      expect(tester.widget<TextButton>(find.byKey(_addGroup)).onPressed, isNull, reason: 'every group shown');
      await _done(tester, c);
    });

    testWidgets('the last field of the base hidden by a condition: the add-group row is drawn all the same', (
      tester,
    ) async {
      final c = FormPostController(
        _with([
          {'key': 'x', 'type': 'text', 'label': 'X'},
          {'key': 'link', 'type': 'url', 'label': 'L'},
          {'key': 'code', 'type': 'text', 'label': 'C', 'showif': 'x'},
          {'key': 'link2', 'type': 'url', 'label': 'L2', 'more': 1},
          {'key': 'code2', 'type': 'text', 'label': 'C2', 'more': 1, 'showif': 'x'},
        ]),
        fid: 11,
        en: false,
      );
      await _pump(tester, c);
      expect(_field('code'), findsNothing);
      expect(find.byKey(_addGroup), findsOneWidget);
      await _done(tester, c);
    });

    testWidgets('has_sub: its choice alone, no label', (tester) async {
      final c = _form();
      await _pump(tester, c);
      final decorator = tester.widget<InputDecorator>(
        find.descendant(of: _field('has_sub'), matching: find.byType(InputDecorator)).first,
      );
      expect(decorator.decoration.labelText, isNull);
      expect(find.text('has_sub'), findsNothing);
      expect(find.descendant(of: _field('has_sub'), matching: find.text('有副标题')), findsOneWidget);
      await _done(tester, c);
    });

    testWidgets('an older answer: no add buttons, every link drawn, the cover one labelled field', (tester) async {
      final c = _form(older: true);
      await _pump(tester, c);
      expect(find.text(t.formPost.addLine), findsNothing);
      expect(find.byKey(_addGroup), findsNothing);
      expect(find.byTooltip(t.formPost.removeGroup), findsNothing);
      for (final k in ['link2', 'code2', 'link5', 'code5']) {
        expect(_field(k), findsOneWidget, reason: k);
      }
      final cover = find.descendant(of: _field('cover'), matching: find.byType(TextField));
      expect(cover, findsOneWidget);
      expect(tester.widget<TextField>(cover).decoration?.labelText, '封面图片网址');
      expect(tester.widget<TextField>(cover).maxLines, 1);
      await _done(tester, c);
    });

    testWidgets('a form not taking input: the four buttons off', (tester) async {
      final c = _form();
      c
        ..setValue(_f(c, 'cover'), '$_a\n$_b')
        ..openMoreGroup();
      await _pump(tester, c, enabled: false);
      expect(_textButton(tester, t.formPost.addLine).onPressed, isNull);
      expect(tester.widget<TextButton>(find.byKey(_addGroup)).onPressed, isNull);
      expect(_iconButton(tester, t.formPost.removeLine).onPressed, isNull);
      expect(_iconButton(tester, t.formPost.removeGroup).onPressed, isNull);
      await _done(tester, c);
    });

    testWidgets('the boxes and the links end at the same place, on a phone and on a desktop', (tester) async {
      for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
        final c = _form();
        c
          ..setValue(_f(c, 'cover'), '$_a\n$_b')
          ..openMoreGroup();
        await _pump(tester, c, platform: platform);
        final lines = c.lineControllers(_f(c, 'cover'));
        expect(tester.getTopRight(_box(lines[0])).dx, tester.getTopRight(_box(lines[1])).dx, reason: '$platform');
        // A gap between the boxes: outlined, they would touch.
        Rect frame(TextEditingController line) =>
            tester.getRect(find.descendant(of: _box(line), matching: find.byType(InputDecorator)));
        expect(frame(lines[1]).top - frame(lines[0]).bottom, 8, reason: '$platform');
        final link = find.descendant(of: _field('link'), matching: find.byType(TextField));
        final link2 = find.descendant(of: _field('link2'), matching: find.byType(TextField));
        expect(tester.getTopRight(link).dx, tester.getTopRight(link2).dx, reason: '$platform');
        await _done(tester, c);
      }
    });

    testWidgets('each box is named by the field; the remove button by its tooltip', (tester) async {
      final handle = tester.ensureSemantics();
      final c = _form();
      c.setValue(_f(c, 'cover'), '$_a\n$_b');
      await _pump(tester, c);
      for (final line in c.lineControllers(_f(c, 'cover'))) {
        final data = tester
            .getSemantics(find.descendant(of: find.byKey(ObjectKey(line)), matching: find.byType(EditableText)))
            .getSemanticsData();
        expect(data.label, startsWith('封面图片网址'));
        expect(data.flagsCollection.isTextField, isTrue);
      }
      expect(
        tester.getSemantics(find.byTooltip(t.formPost.removeLine)).getSemanticsData().tooltip,
        t.formPost.removeLine,
      );
      // The placeholder in the first box alone, as the website's.
      expect(
        [
          for (final line in c.lineControllers(_f(c, 'cover')))
            tester.widget<TextField>(_box(line)).decoration?.hintText,
        ],
        [_f(c, 'cover').placeholderIn(en: false), null],
      );
      await _done(tester, c);
      handle.dispose();
    });

    testWidgets('the keyboard: Tab to a remove button, Enter removes, the cursor goes on', (tester) async {
      final c = _form();
      await _pump(tester, c);
      final cover = _f(c, 'cover');
      await tester.tap(find.text(t.formPost.addLine));
      await tester.pump();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<IconButton>()?.tooltip,
        t.formPost.removeLine,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();
      expect(c.lineControllers(cover), hasLength(1));
      expect(_focused(tester, find.byKey(ObjectKey(c.lineControllers(cover).single))), isTrue);

      await tester.ensureVisible(find.byKey(_addGroup));
      await tester.tap(find.byKey(_addGroup));
      await tester.pump();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<IconButton>()?.tooltip,
        t.formPost.removeGroup,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();
      expect(c.moreShown(0), isFalse);
      expect(_focused(tester, _field('link')), isTrue);
      await _done(tester, c);
    });

    testWidgets('every group shown: the add-group button stays after the last one, off', (tester) async {
      final c = _form();
      await _pump(tester, c);
      for (var i = 0; i < 4; i++) {
        await tester.ensureVisible(find.byKey(_addGroup));
        await tester.tap(find.byKey(_addGroup));
        await tester.pump();
        await tester.pump();
      }
      expect(c.moreHidden, isEmpty);
      expect(tester.widget<TextButton>(find.byKey(_addGroup)).onPressed, isNull);
      expect(tester.getTopLeft(find.byKey(_addGroup)).dy, greaterThan(tester.getTopLeft(_field('code5')).dy));
      await _done(tester, c);
    });

    testWidgets('addresses too long: the error under the boxes gives the length of the first one, as the forum', (
      tester,
    ) async {
      final c = _form();
      // 264 and 304 characters, over the 255 of the field.
      c.setValue(_f(c, 'cover'), 'https://example.com/${'a' * 240}.jpg\nhttps://example.com/${'b' * 280}.jpg');
      await _pump(tester, c);
      final context = tester.element(_field('cover'));
      // As the post page checks the form before a preview.
      c.showIssues(
        c.issues(
          describe: (issue, label) => formPostIssueText(context, issue, label),
          required: (label) => t.formPost.required(label: label),
          priceIssue: (_) => null,
        ),
      );
      await tester.pump();
      expect(
        find.descendant(
          of: _field('cover'),
          matching: find.text(t.formPost.tooLong(label: '封面图片网址', max: 255, count: 264)),
        ),
        findsOneWidget,
      );
      await _done(tester, c);
    });

    testWidgets('a heading flagged as part of a group: groups added and removed as without it', (tester) async {
      final c = FormPostController(
        _with([
          {'key': 'a', 'type': 'text', 'label': 'A'},
          {'key': 'a2', 'type': 'text', 'label': 'A2', 'more': 1},
          {'key': 'h2', 'type': 'heading', 'label': 'H2', 'more': 1},
          {'key': 'a3', 'type': 'text', 'label': 'A3', 'more': 1},
          {'key': 'h3', 'type': 'heading', 'label': 'H3', 'more': 1},
        ]),
        fid: 11,
        en: false,
      );
      await _pump(tester, c);
      // In no group: shown before any group is.
      expect(find.text('H2'), findsOneWidget);
      expect(find.text('H3'), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(_addGroup));
        await tester.pump();
        await tester.pump();
      }
      await tester.enterText(find.descendant(of: _field('a3'), matching: find.byType(TextField)), 'x');
      await tester.tap(find.byTooltip(t.formPost.removeGroup).first);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(c.valueOf(_f(c, 'a2')), 'x');
      expect(_field('a3'), findsNothing);
      expect(find.byTooltip(t.formPost.removeGroup), findsOneWidget);
      expect(find.text('H3'), findsOneWidget);
      await _done(tester, c);
    });

    testWidgets('two addresses of a draft in the cover of an older answer: typing keeps them apart and reported', (
      tester,
    ) async {
      final c = _form(older: true);
      final cover = _f(c, 'cover');
      c.restoreDraft({
        'tpl': 2,
        'values': {'cover': '$_a\n$_b'},
      });
      await _pump(tester, c);
      final box = find.descendant(of: _field('cover'), matching: find.byType(TextField));
      expect(tester.widget<TextField>(box).controller!.text, '$_a $_b');
      // A key typed at the end: a line break would have been taken out of the line, the two addresses glued into one
      // passing the check.
      await tester.enterText(box, '$_a ${_b}x');
      await tester.pump();
      expect(c.valueOf(cover), '$_a ${_b}x');
      expect(_kinds(c, 'cover'), [FormPostIssueKind.url]);
      await _done(tester, c);
    });

    testWidgets('a read with the first box empty and an address in the second: one box, the address read', (
      tester,
    ) async {
      final c = _form();
      await _pump(tester, c);
      final cover = _f(c, 'cover');
      await tester.tap(find.text(t.formPost.addLine));
      await tester.pump();
      await tester.pump();
      await tester.enterText(_box(c.lineControllers(cover)[1]), _b);
      await tester.pump();
      const read = FormPostFetchResult(fills: {'cover': _read});
      expect(c.fetchConflicts(read), ['封面图片网址']);
      c.applyFetch(read, onlyEmpty: false);
      await tester.pump();
      final boxes = find.descendant(of: _field('cover'), matching: find.byType(TextField));
      expect(boxes, findsOneWidget);
      expect(tester.widget<TextField>(boxes).controller!.text, _read);
      expect(find.byTooltip(t.formPost.removeLine), findsNothing);
      expect(tester.takeException(), isNull);
      await _done(tester, c);
    });

    testWidgets('another template chosen with the cursor in a box and a group shown: the boxes kept until the form '
        'goes, their focus nodes let go', (tester) async {
      final c = FormPostController(_twoTemplates(), fid: 11, en: false);
      await _pump(tester, c);
      final cover2 = _f(c, 'cover');
      await tester.tap(find.text(t.formPost.addLine));
      await tester.pump();
      await tester.pump();
      final old = [...c.lineControllers(cover2)];
      await tester.enterText(_box(old[1]), _b);
      await tester.ensureVisible(find.byKey(_addGroup));
      await tester.tap(find.byKey(_addGroup));
      await tester.pump();
      await tester.pump();
      final oldNodes = [
        for (final line in old) tester.widget<TextField>(_box(line)).focusNode!,
        _iconButton(tester, t.formPost.removeLine).focusNode!,
      ];
      await tester.showKeyboard(_box(old[1]));
      await tester.pump();
      c.selectTemplate(3);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(_field('cover', tpl: 3), findsOneWidget);
      expect(_field('cover'), findsNothing);
      expect(_field('link2', tpl: 3), findsNothing);
      for (final o in old) {
        expect(_disposed(o), isFalse, reason: 'on the screen until the next frame: disposed with the form');
      }
      for (final n in oldNodes) {
        expect(_disposed(n), isTrue, reason: 'the focus nodes of the boxes gone');
      }
      final cover3 = _f(c, 'cover');
      expect(c.lineControllers(cover3).single.text, '');
      await tester.enterText(_box(c.lineControllers(cover3).single), '$_a\n$_b');
      await tester.pump();
      await tester.pump();
      expect(c.valueOf(cover3), '$_a\n$_b');
      c.selectTemplate(2);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(_field('cover'), findsOneWidget);
      await _done(tester, c);
      for (final o in old) {
        expect(_disposed(o), isTrue);
      }
    });

    testWidgets('from a template with boxes and groups to one without and back, the cursor in a field of a group', (
      tester,
    ) async {
      final c = FormPostController(_epubAndMusic(), fid: 11, en: false);
      expect(c.template!.id, 2);
      await _pump(tester, c);
      final cover = _f(c, 'cover');
      await tester.tap(find.text(t.formPost.addLine));
      await tester.pump();
      await tester.pump();
      await tester.enterText(_box(c.lineControllers(cover)[1]), _b);
      await tester.ensureVisible(find.byKey(_addGroup));
      await tester.tap(find.byKey(_addGroup));
      await tester.pump();
      await tester.pump();
      await tester.enterText(
        find.descendant(of: _field('link2'), matching: find.byType(TextField)),
        'https://example.com/2',
      );
      await tester.pump();
      expect(_focused(tester, _field('link2')), isTrue);
      c.selectTemplate(1);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(_field('link', tpl: 1), findsOneWidget);
      expect(find.byKey(_addGroup), findsNothing);
      expect(find.byTooltip(t.formPost.removeGroup), findsNothing);
      await tester.enterText(
        find.descendant(of: _field('link', tpl: 1), matching: find.byType(TextField)),
        'https://example.com/1',
      );
      await tester.pump();
      c.selectTemplate(2);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(_field('link'), findsOneWidget);
      expect(_field('link2'), findsNothing);
      expect(find.byKey(_addGroup), findsOneWidget);
      await tester.ensureVisible(find.byKey(_addGroup));
      await tester.tap(find.byKey(_addGroup));
      await tester.pump();
      await tester.pump();
      expect(_focused(tester, _field('link2')), isTrue);
      await tester.tap(find.byTooltip(t.formPost.removeGroup));
      await tester.pump();
      await tester.pump();
      expect(_focused(tester, _field('link')), isTrue);
      expect(tester.takeException(), isNull);
      await _done(tester, c);
    });

    testWidgets('a box removed: its focus nodes disposed after the frame, all of them once the form goes', (
      tester,
    ) async {
      final c = _form();
      final cover = _f(c, 'cover');
      c.setValue(cover, '$_a\n$_b\n$_c');
      await _pump(tester, c);
      final lines = [...c.lineControllers(cover)];
      final boxNodes = [for (final l in lines) tester.widget<TextField>(_box(l)).focusNode!];
      final removeNodes = [
        for (final l in lines.skip(1))
          tester
              .widget<IconButton>(find.descendant(of: find.byKey(ObjectKey(l)), matching: find.byType(IconButton)))
              .focusNode!,
      ];
      await tester.tap(find.byTooltip(t.formPost.removeLine).first);
      await tester.pump();
      expect(_disposed(boxNodes[1]), isTrue);
      expect(_disposed(removeNodes[0]), isTrue);
      expect(_disposed(boxNodes[0]), isFalse);
      expect(_disposed(lines[1]), isFalse, reason: 'the box itself is disposed with the form');
      await tester.pumpWidget(const SizedBox());
      for (final n in [...boxNodes, ...removeNodes]) {
        expect(_disposed(n), isTrue);
      }
      c.dispose();
      for (final l in lines) {
        expect(_disposed(l), isTrue);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('lines pasted, then the form taken off the screen in the same frame: nothing used after', (
      tester,
    ) async {
      final c = _form();
      await _pump(tester, c);
      final cover = _f(c, 'cover');
      await tester.enterText(_box(c.lineControllers(cover).single), '$_a\n$_b');
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(tester.takeException(), isNull);
      c.dispose();
    });
  });
}
