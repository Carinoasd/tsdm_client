/// The conditions of the fields of a form of the forms plugin (`showif`), ported from `formpost_core::cond()` and the
/// loop of `validate_fields()` (plugin lib/core.php) as [formPostCond] and [formPostHidden].
///
/// `key` / `!key` (not empty / empty), `key=value` / `key!=value` (quoted or not; for a checkbox: among the choices
/// checked, compared exactly), `_fid=1,2` (the forum), anything else false. Values are cleaned and trimmed as PHP
/// trims (not a full-width space). The loop runs until nothing changes: a hidden field is empty for the others, so
/// one hidden hides those that depend on it. The forum's own answers (`hidden` of the preview) are matched exactly.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/utils/form_post_rules.dart';

FormPostTemplate _music() {
  final json = jsonDecode(File('test/data/formpost/form_new_music.json').readAsStringSync()) as Map<String, dynamic>;
  return FormPostDefinition.fromJson(json)!.templates.single;
}

Set<String> _hiddenOf(String name) => {
  ...((jsonDecode(File('test/data/formpost/$name.json').readAsStringSync()) as Map<String, dynamic>)['hidden'] as List)
      .cast<String>(),
};

FormPostField _f(String key, {String showif = '', FormPostFieldType type = FormPostFieldType.text}) =>
    FormPostField(key: key, type: type, label: key, showif: showif);

void main() {
  group('A. one condition', () {
    test('key and !key: filled or empty, whitespace as PHP trims it', () {
      expect(formPostCond('a', {'a': 'x'}), isTrue);
      expect(formPostCond('a', {'a': ''}), isFalse);
      expect(formPostCond('a', {'a': ' \t\n'}), isFalse);
      expect(formPostCond('a', {}), isFalse, reason: 'an unknown key is empty');
      expect(formPostCond('!a', {'a': ''}), isTrue);
      expect(formPostCond('! a', {'a': 'x'}), isFalse);
      expect(formPostCond('  a  ', {'a': 'x'}), isTrue);
      // PHP's trim() keeps a full-width space: the value is not empty for the forum.
      expect(formPostCond('a', {'a': '　'}), isTrue);
      expect(formPostCond('a', {'a': ' '}), isTrue);
    });

    test('key=value and key!=value, quoted or not, the value trimmed', () {
      expect(formPostCond('store=其他', {'store': '其他'}), isTrue);
      expect(formPostCond('store = 其他', {'store': ' 其他 '}), isTrue);
      expect(formPostCond('store=其他', {'store': 'mora'}), isFalse);
      expect(formPostCond('store!=其他', {'store': 'mora'}), isTrue);
      expect(formPostCond('store!=其他', {}), isTrue);
      expect(formPostCond('store="CD（自抓）"', {'store': 'CD（自抓）'}), isTrue);
      expect(formPostCond("store='a b'", {'store': 'a b'}), isTrue);
      expect(formPostCond('store="a', {'store': '"a'}), isTrue, reason: 'one quote is part of the value');
      expect(formPostCond('store=', {'store': ''}), isTrue);
      expect(formPostCond('store=a=b', {'store': 'a=b'}), isTrue);
      expect(formPostCond('n=1', {'n': 1}), isTrue);
    });

    test('a checkbox: whether the choice is checked, compared exactly', () {
      expect(
        formPostCond('extras=CUE', {
          'extras': ['CUE', 'LOG'],
        }),
        isTrue,
      );
      expect(
        formPostCond('extras=BK', {
          'extras': ['CUE', 'LOG'],
        }),
        isFalse,
      );
      expect(
        formPostCond('extras!=BK', {
          'extras': ['CUE'],
        }),
        isTrue,
      );
      expect(
        formPostCond('extras=cue', {
          'extras': ['CUE'],
        }),
        isFalse,
      );
      expect(formPostCond('extras', {'extras': <String>[]}), isFalse);
      expect(
        formPostCond('extras', {
          'extras': ['', ' '],
        }),
        isFalse,
        reason: 'empty choices are no value',
      );
      expect(
        formPostCond('!extras', {
          'extras': ['x'],
        }),
        isFalse,
      );
    });

    test('_fid: the forum among those listed', () {
      expect(formPostCond('_fid=11', {'_fid': '11'}), isTrue);
      expect(formPostCond('_fid=7, 11 ,12', {'_fid': '11'}), isTrue);
      expect(formPostCond('_fid!=7,12', {'_fid': '11'}), isTrue);
      expect(formPostCond('_fid=7,12', {'_fid': '11'}), isFalse);
      expect(formPostCond('_fid', {'_fid': '11'}), isTrue);
    });

    test('anything else is false', () {
      for (final expr in ['', 'A', 'Store=x', '1a', 'a b', 'a==b', 'a>1', 'a=b || c', '!a=b', '-a']) {
        if (expr == 'a==b') {
          // `a` `=` `=b`: compared with "=b", as the plugin reads it.
          expect(formPostCond(expr, {'a': '=b'}), isTrue);
          continue;
        }
        expect(formPostCond(expr, {'a': 'b', 'A': 'b', 'Store': 'x', '1a': 'x'}), isFalse, reason: expr);
      }
    });
  });

  group('B. the fields hidden', () {
    test('chained: one hidden hides those that depend on it, until nothing changes', () {
      final fields = [
        _f('a'),
        _f('b', showif: 'a'),
        _f('c', showif: 'b'),
        _f('d', showif: '!c'),
        _f('h', type: FormPostFieldType.heading, showif: 'zzz'),
      ];
      expect(formPostHidden(fields, {'a': '', 'b': 'x', 'c': 'y'}, fid: 1), {'b', 'c'});
      expect(formPostHidden(fields, {'a': '1', 'b': 'x', 'c': 'y'}, fid: 1), {'d'});
      expect(formPostHidden(fields, {'a': '1', 'b': '', 'c': 'y'}, fid: 1), {'c'}, reason: 'd shown: c is empty');
    });

    test('a heading is no value and is never hidden; an unknown key in a condition is empty', () {
      final fields = [_f('h', type: FormPostFieldType.heading), _f('a', showif: 'h'), _f('b', showif: '!nothing')];
      expect(formPostHidden(fields, {'h': 'x'}, fid: 1), {'a'});
    });

    test('the forum: _fid', () {
      final fields = [_f('a', showif: '_fid=11'), _f('b', showif: '_fid!=11')];
      expect(formPostHidden(fields, {}, fid: 11), {'b'});
      expect(formPostHidden(fields, {}, fid: 7), {'a'});
    });

    test('values cleaned as the plugin cleans them: one line, control characters out, trimmed', () {
      final fields = [_f('a'), _f('b', showif: 'a=x y')];
      expect(formPostHidden(fields, {'a': ' x\ny\u0001 '}, fid: 1), isEmpty);
      final area = [_f('a', type: FormPostFieldType.textarea), _f('b', showif: 'a')];
      expect(formPostHidden(area, {'a': '\r\n'}, fid: 1), {'b'});
    });

    test('a cycle settles within the rounds the plugin allows', () {
      final fields = [_f('a', showif: '!b'), _f('b', showif: '!a')];
      // Both shown at first, both empty: each condition holds, nothing changes.
      expect(formPostHidden(fields, {}, fid: 1), isEmpty);
      final flip = [_f('a', showif: 'b'), _f('b', showif: '!a')];
      expect(() => formPostHidden(flip, {'a': 'x', 'b': 'y'}, fid: 1), returnsNormally);
    });

    test("the music template as the forum's preview hid it (preview_ok)", () {
      final hidden = formPostHidden(_music().fields, {
        'title': 'AP290 OK906077',
        'drive': '百度网盘',
        'selfbuy': '是',
        'store': 'mora',
        'store_other': '藏起来的',
        'cddate': '2026-01-01',
        'format': 'FLAC',
        'size': '300MB',
        'extras': ['CUE', 'LOG'],
        'intro': '介绍 OK906077\n第二行 [b]粗体[/b]',
        'link': 'https://pan.baidu.com/s/1ap290OK906077',
        'code': 'ab12',
        'proof': '[img]https://example.com/p.png[/img]',
      }, fid: 11);
      expect(hidden, _hiddenOf('preview_ok'));
    });

    test("the music template as the forum's preview hid it (preview_errors)", () {
      final hidden = formPostHidden(_music().fields, {
        'title': '',
        'drive': '百度网盘',
        'selfbuy': '是',
        'intro': '',
        'link': 'not a url',
      }, fid: 11);
      expect(hidden, _hiddenOf('preview_errors'));
    });

    test('the music template: the second drive shows its fields, CD shows its date', () {
      final t = _music();
      final hidden = formPostHidden(t.fields, {'drive2': 'MEGA', 'store': 'CD（自抓）', 'format': 'FLAC'}, fid: 11);
      expect(hidden.intersection({'link2', 'code2', 'drive3', 'cddate', 'format2'}), isEmpty);
      expect(hidden, containsAll(['link3', 'code3', 'store_other', 'size2', 'proof']));
    });
  });
}
