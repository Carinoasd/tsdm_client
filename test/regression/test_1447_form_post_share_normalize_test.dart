/// What the forms plugin fills in and rewrites before it checks a form (`formpost` 2.9.2, `form_values()` before
/// `validate_fields()`), done by the app before its own checks ([formPostNormalized]):
///
/// * a share text pasted into a link of a drive (`share_normalize()`): the link becomes its first address, an empty
///   code the code named with that address (after it up to the next one, its `pwd=`, before it for the first one
///   alone; an archive's password is none), an empty drive the choice of its drive or else the choice for any other;
///   a further address of a drive the forum knows goes to the next empty link after the last one filled whose drive
///   offers it and is empty or that drive, never back; any other address is dropped, five at most are read;
/// * an empty author the production notes name (`info_author_fill()`);
/// * a file format written the plugin's way (`format_tidy()` of a text field `format`, `formatN` with suggestions).
///
/// The plugin's own results: test/data/formpost/share_normalize_cases.json, computed by running its functions on each
/// case (an answer's templates and drives with them); every value of the template as the plugin leaves it. The
/// `*_noshare` templates are answers without `share`: their results are the same functions run on the same fields with
/// the options of their drive fields taken out, which is how the app pairs the fields by their keys then (no drive
/// chosen, no address given to another link). The forum still knows the choices and may do both: the app leaves the
/// checks of what it may fill so to its preview (group C).
///
/// The app checks what the forum checks: the conditions and the required fields on those values, from what is sent
/// (as typed, the fields hidden left out, which the forum reads as empty). The form shows each link with its own
/// address alone: a link the forum would give a further address stays as it is while the member types. A field the
/// form hides gives the forum nothing (production notes hidden name no author): the form hides no field the forum
/// shows for what is sent, as the app fills it in. A store or a version that is none of the choices of its select is
/// left to the forum, which may map it onto one (`store_migrate()`, `ver_migrate()`), with the fields that mapping
/// may fill or show (group B).
///
/// Nothing leaves the test.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/utils/form_post_rules.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_controller.dart';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/formpost/$name.json').readAsStringSync()) as Map<String, dynamic>;

final Map<String, dynamic> _fixture = _json('share_normalize_cases');

/// The templates and drives of the cases as one answer of the plugin.
final FormPostDefinition _cases = FormPostDefinition.fromJson({
  'ok': 1,
  'api': 1,
  'templates': (_fixture['templates'] as Map<String, dynamic>).values.toList(),
  'drives': _fixture['drives'],
})!;

FormPostTemplate _template(String name) => _cases.templates.singleWhere((t) => t.name == name);

/// A form of [definition] with [typed] in its fields (the first template, or the one of [template]).
FormPostController _form(FormPostDefinition definition, Map<String, Object> typed, {int? template}) {
  final c = FormPostController(definition, fid: 11, en: false);
  if (template != null) {
    c.selectTemplate(template);
  }
  final t = c.template!;
  for (final MapEntry(:key, :value) in typed.entries) {
    c.setValue(t.field(key)!, value);
  }
  return c;
}

/// The music form with its other required fields filled.
FormPostController _music(Map<String, Object> typed, {FormPostDefinition? definition}) => _form(
  definition ?? FormPostDefinition.fromJson(_json('form_new_music'))!,
  {'title': 't', 'selfbuy': '否', 'intro': 'i', ...typed},
);

/// The problems of the fields of [c] by key, each told by its kind (the tags left out).
Map<String, String> _issues(FormPostController c) =>
    c.issues(describe: (i, _) => i.kind.name, required: (_) => 'tag', priceIssue: (_) => null, tags: false);

/// A form of one template of [fields] with its links of drives [share] (none: an answer without them), the forum's
/// drives those of the cases ([drives] false: an answer without them).
FormPostDefinition _one(List<Map<String, Object>> fields, List<Map<String, Object>>? share, {bool drives = true}) =>
    FormPostDefinition.fromJson({
      'ok': 1,
      'api': 1,
      'templates': [
        {'id': 9, 'name': 't', 'fields': fields, 'share': ?share},
      ],
      if (drives) 'drives': _fixture['drives'],
    })!;

const _driveChoices = ['百度网盘', 'MEGA', '其他'];
const _driveOptions = {'baidu': '百度网盘', 'mega': 'MEGA', '_other': '其他'};

/// Two addresses: Baidu's and MEGA's.
const _two = 'https://pan.baidu.com/s/1AbC https://mega.nz/file/x';

void main() {
  group("A. the plugin's own results", () {
    final cases = (_fixture['cases'] as List).cast<Map<String, dynamic>>();

    test('the cases: enough of them, on every template', () {
      expect(cases.length, greaterThanOrEqualTo(40));
      expect(cases.map((c) => c['tpl']).toSet(), {
        'music',
        'nomega',
        'links',
        'epub',
        'music_noshare',
        'links_noshare',
        'fmt',
      });
      expect(_template('music').share, hasLength(3));
      expect(_template('music_noshare').share, isNull, reason: 'the answer of these has no share');
    });

    for (final c in cases) {
      test('${c['tpl']}: ${c['name']}', () {
        final t = _template(c['tpl'] as String);
        final out = formPostNormalized(t, _cases.drives, c['in'] as Map<String, dynamic>);
        final want = c['out'] as Map<String, dynamic>;
        for (final f in t.fields) {
          expect(out[f.key], want[f.key], reason: f.key);
        }
        expect(out.keys.toSet(), want.keys.toSet(), reason: 'a value set where the plugin sets none, or none set');
      });
    }

    test('the values given are not changed', () {
      final typed = {'link': '链接: https://pan.baidu.com/s/1AbC 提取码: wxyz', 'format': ' flac '};
      formPostNormalized(_template('music'), _cases.drives, typed);
      expect(typed, {'link': '链接: https://pan.baidu.com/s/1AbC 提取码: wxyz', 'format': ' flac '});
    });

    test('each link with its own first address alone (later false): the further ones given to no link', () {
      final t = _template('music');
      final typed = {
        'link': '链接: https://pan.baidu.com/s/1AbC 提取码: wxyz https://mega.nz/file/x',
        'link2': 'https://drive.google.com/x',
      };
      expect(formPostNormalized(t, _cases.drives, typed, later: false), {
        'link': 'https://pan.baidu.com/s/1AbC',
        'code': 'wxyz',
        'drive': '百度网盘',
        'link2': 'https://drive.google.com/x',
        'drive2': 'Google Drive',
      });
      expect(formPostNormalized(t, _cases.drives, typed), containsPair('link3', 'https://mega.nz/file/x'));
    });
  });

  group('B. the checks follow', () {
    test('a second address of a drive the next link offers: the forum fills that link, the form leaves it hidden', () {
      const pasted = '链接: https://pan.baidu.com/s/1AbC 提取码: wxyz MEGA: https://mega.nz/file/AbC#k';
      final c = _music({'link': pasted});
      // drive2 is not chosen in the form: link2 and what drive2 shows stay hidden, and are not sent.
      expect(c.hidden, containsAll(['link2', 'code2', 'drive3', 'link3', 'code3']));
      // The drive (required): chosen by the forum. link2: given the MEGA address and drive2 chosen by the forum, which
      // shows link2 (required) filled, code2 and drive3 empty (not required).
      expect(_issues(c), isEmpty);
      // Sent as typed: the forum fills it in itself.
      final sent = c.previewFields();
      expect(sent, containsAll([('fp[link]', pasted), ('fp[drive]', ''), ('fp[drive2]', ''), ('fp[code]', '')]));
      expect(sent.map((e) => e.$1), isNot(contains('fp[link2]')));
      c.dispose();
    });

    test('a link the forum would fill stays shown while typed into, and the fields after it stay as they were', () {
      final c = _music({'link': _two});
      final link2 = c.template!.field('link2')!;
      final pasted = c.hidden;
      expect(pasted, containsAll(['link2', 'code2', 'drive3', 'link3']));
      // Not shown, so not typed into on screen; whatever it holds changes nothing of what is shown.
      c.setValue(link2, 'h');
      expect(c.hidden, pasted);
      // drive2 chosen: link2, code2 and drive3 shown, link2 empty (the forum gives it the MEGA address).
      c.setValue(c.template!.field('drive2')!, 'MEGA');
      final shown = c.hidden;
      expect(shown.intersection({'link2', 'code2', 'drive3'}), isEmpty);
      expect(shown, containsAll(['link3', 'code3']));
      for (final (typed, issues) in [
        ('', <String, String>{}),
        ('h', {'link2': 'url'}),
        ('ht', {'link2': 'url'}),
        // The forum then gives the MEGA address to link3 and chooses drive3, which shows link3 filled.
        ('https://mega.nz/file/y', <String, String>{}),
        ('', <String, String>{}),
      ]) {
        c.setValue(link2, typed);
        expect(c.hidden, shown, reason: 'typed "$typed"');
        expect(_issues(c), issues, reason: 'typed "$typed"');
      }
      c.dispose();
    });

    test("drive2 chosen as another drive: the MEGA address is not link2's, which is required", () {
      final other = _music({'link': _two, 'drive2': 'Google Drive'});
      // The third link takes it (drive3 offers MEGA), shown and filled by the forum; hidden in the form, not sent.
      expect(other.hidden, containsAll(['link3', 'code3']));
      expect(_issues(other), {'link2': 'required'});
      other.dispose();
      final same = _music({'link': _two, 'drive2': 'MEGA'});
      expect(_issues(same), isEmpty);
      same.dispose();
    });

    test('no drive among the fields: the next link is given nothing, its required check stays', () {
      final c = _form(_cases, {'link': 'https://pan.baidu.com/s/1abc?pwd=wxyz https://mega.nz/file/x'}, template: 3);
      expect(c.template!.name, 'links');
      expect(_issues(c), {'link2': 'required'}, reason: 'the code from ?pwd=');
      c.dispose();
    });

    test("a code named after another address is that address's, not the first's", () {
      final c = _form(_cases, {
        'link': 'https://pan.baidu.com/s/1AbC https://mega.nz/file/AbC 提取码: wxyz',
        'link2': 'https://mega.nz/file/AbC',
      }, template: 3);
      expect(_issues(c), {'code': 'required'});
      c.dispose();
      final named = _form(_cases, {
        'link': 'https://pan.baidu.com/s/1AbC 提取码: wxyz https://mega.nz/file/AbC',
        'link2': 'https://mega.nz/file/AbC',
      }, template: 3);
      expect(_issues(named), isEmpty);
      named.dispose();
      // Nor a code a later address holds in itself.
      final inside = _form(_cases, {
        'link': 'https://pan.baidu.com/s/1AbC https://example.com/?code=1234',
        'link2': 'https://mega.nz/file/AbC',
      }, template: 3);
      expect(_issues(inside), {'code': 'required'});
      inside.dispose();
    });

    test('a field hidden is not sent: the forum reads it as empty, and may fill it and show what it hid', () {
      // drive2 offers no choice for any other drive: link2's own address (of no drive) chooses none, as it would.
      final definition = _one(
        [
          {'key': 'link', 'type': 'url', 'required': 1},
          {'key': 'drive', 'type': 'select', 'options': _driveChoices},
          {
            'key': 'drive2',
            'type': 'select',
            'options': ['百度网盘', 'MEGA'],
          },
          {'key': 'link2', 'type': 'url', 'required': 1, 'showif': 'drive2'},
          {'key': 'code2', 'type': 'text', 'required': 1, 'showif': 'drive2'},
        ],
        [
          {'n': 1, 'link': 'link', 'code': '', 'drive': 'drive', 'opts': _driveOptions},
          {
            'n': 2,
            'link': 'link2',
            'code': 'code2',
            'drive': 'drive2',
            'opts': {'baidu': '百度网盘', 'mega': 'MEGA'},
          },
        ],
      );
      // link2 written while drive2 was chosen, drive2 then left empty: link2 is hidden and not sent.
      final c = _form(definition, {
        'link': 'https://pan.baidu.com/s/1AbC https://mega.nz/file/AbC',
        'drive2': 'MEGA',
        'link2': 'https://example.com/old',
      });
      c.setValue(c.template!.field('drive2')!, '');
      expect(c.hidden, {'link2', 'code2'});
      expect(c.previewFields().map((e) => e.$1), isNot(contains('fp[link2]')));
      // The forum gives the empty link2 the MEGA address and chooses drive2, which shows code2: required, empty. No
      // field of the form shows it: the form's own problem.
      expect(_issues(c), {'': 'required'});
      c.dispose();
    });

    test('the author the production notes name; notes hidden are not sent, nothing to take it from', () {
      final definition = _one(
        [
          {'key': 'author', 'type': 'text', 'required': 1},
          {
            'key': 'more',
            'type': 'radio',
            'options': ['是', '否'],
          },
          {'key': 'info', 'type': 'textarea', 'showif': 'more=是'},
        ],
        [],
      );
      final c = _form(definition, {'more': '是', 'info': '制作信息\n作者：Carol　\n插画：Bob'});
      expect(_issues(c), isEmpty);
      c.setValue(c.template!.field('more')!, '否');
      expect(c.hidden, {'info'});
      expect(_issues(c), {'author': 'required'});
      c.dispose();
    });

    // In the next tests, what the forum refuses is its own answer: the plugin's form_values() (2.9.2) run on exactly
    // what the form sends.
    test('notes hidden name no author to the forum: a field shown while the author is empty is shown and checked', () {
      final definition = _one(
        [
          {'key': 'author', 'type': 'text'},
          {'key': 'extra', 'type': 'text', 'required': 1, 'showif': '!author'},
          {
            'key': 'more',
            'type': 'radio',
            'options': ['是', '否'],
          },
          {'key': 'info', 'type': 'textarea', 'showif': 'more=是'},
          {'key': 'needauthor', 'type': 'text', 'required': 1, 'showif': 'author'},
        ],
        [],
      );
      final c = _form(definition, {'more': '是', 'info': '作者：Carol'});
      // The notes sent name the author: extra hidden, needauthor shown and required (the forum: errors [needauthor]).
      expect(c.hidden, {'extra'});
      expect(_issues(c), {'needauthor': 'required'});
      // The notes hidden are not sent: the forum reads no author, shows extra and hides needauthor. extra is shown here
      // too, its problem on it; needauthor stays shown (the form shows more than the forum, never less), not required.
      c.setValue(c.template!.field('more')!, '否');
      expect(c.hidden, {'info'});
      expect(_issues(c), {'extra': 'required'});
      c.setValue(c.template!.field('extra')!, 'x');
      expect(c.hidden, {'info'});
      expect(_issues(c), isEmpty);
      expect(c.previewFields(), [('fp[author]', ''), ('fp[extra]', 'x'), ('fp[more]', '否'), ('fp[needauthor]', '')]);
      c.dispose();
    });

    test('a field shown once the notes are not sent shows others in turn: computed again until none is shown', () {
      final definition = _one(
        [
          {'key': 'author', 'type': 'text'},
          {'key': 'extra', 'type': 'text', 'showif': '!author'},
          {
            'key': 'more',
            'type': 'radio',
            'options': ['是', '否'],
          },
          {'key': 'info', 'type': 'textarea', 'showif': 'more=是'},
          {'key': 'note', 'type': 'text', 'required': 1, 'showif': 'extra'},
        ],
        [],
      );
      final c = _form(definition, {'more': '是', 'info': '作者：Carol', 'extra': 'x'});
      expect(c.hidden, {'extra', 'note'});
      expect(_issues(c), isEmpty);
      // extra shown (no author sent), and with its text note: required, empty (the forum: errors [note]).
      c.setValue(c.template!.field('more')!, '否');
      expect(c.hidden, {'info'});
      expect(_issues(c), {'note': 'required'});
      c.setValue(c.template!.field('note')!, 'y');
      expect(_issues(c), isEmpty);
      c.dispose();
    });

    test('a store or a version none of the choices of its select: the forum may map it onto one, left to it', () {
      final music = FormPostDefinition.fromJson(_json('form_new_music'))!;
      final c = FormPostController(music, fid: 11, en: false);
      // A draft kept before the store's choices changed: the forum takes Bangumi as 其他 with the text in store_other.
      const draft = {
        'title': 't',
        'selfbuy': '否',
        'intro': 'i',
        'link': 'https://pan.baidu.com/s/1AbC',
        'store': 'Bangumi',
      };
      c.restoreDraft({'tpl': 1, 'values': draft});
      expect(c.valueOf(c.template!.field('store')!), 'Bangumi');
      expect(_issues(c), isEmpty);
      // Any other select is checked as before.
      c.restoreDraft({
        'tpl': 1,
        'values': {...draft, 'drive': 'Nope'},
      });
      expect(_issues(c), {'drive': 'choice'});
      c.dispose();
      // The forum maps a select alone: a radio keyed store is refused as typed.
      final radio = _form(
        _one([
          {
            'key': 'store',
            'type': 'radio',
            'options': ['mora', '其他'],
          },
          {'key': 'store_other', 'type': 'text', 'showif': 'store=其他'},
        ], []),
        {'store': 'Bangumi'},
      );
      expect(_issues(radio), {'store': 'choice'});
      radio.dispose();
      // A select may have a length limit: the forum applies it to the choice it maps the text to (其他 here), not to
      // the text. One of the choices is not mapped: its length checked as typed, as the forum checks it.
      FormPostController limited(String store, int max) => _form(
        _one([
          {
            'key': 'store',
            'type': 'select',
            'options': ['mora', 'OTOTOY', '其他'],
            'maxlength': max,
          },
          {'key': 'store_other', 'type': 'text', 'showif': 'store=其他'},
        ], []),
        {'store': store},
      );
      final mapped = limited('Bandcamp.com', 5);
      expect(_issues(mapped), isEmpty);
      mapped.dispose();
      final choice = limited('mora', 3);
      expect(_issues(choice), {'store': 'tooLong'});
      choice.dispose();
      // A version: 其他 with the text in ver_other.
      final ver = _form(
        _one([
          {
            'key': 'ver',
            'type': 'select',
            'options': ['台版', '其他'],
          },
          {'key': 'ver_other', 'type': 'text', 'showif': 'ver=其他'},
        ], []),
        {'ver': '日版'},
      );
      expect(_issues(ver), isEmpty);
      ver.dispose();
    });

    test('a store none of its choices: what the forum may fill or show by mapping it is left to it too', () {
      const others = [
        {'key': 'store_other', 'type': 'text', 'required': 1, 'maxlength': 40},
        {'key': 'shop', 'type': 'url', 'required': 1, 'showif': 'store!=其他'},
        {'key': 'note', 'type': 'text', 'required': 1, 'showif': '!store_other'},
      ];
      final definition = _one(
        [
          {
            'key': 'store',
            'type': 'select',
            'options': ['mora', 'OTOTOY', '其他'],
          },
          ...others,
        ],
        [],
      );
      Map<String, String> issues(Map<String, Object> typed, {FormPostDefinition? of}) {
        final c = _form(of ?? definition, typed);
        final out = _issues(c);
        c.dispose();
        return out;
      }

      // Bangumi becomes 其他 with the text in store_other, which hides shop and note (the forum: errors none).
      expect(issues({'store': 'Bangumi'}), isEmpty);
      expect(formPostUndecided(definition.templates.single, definition.drives, {'store': 'Bangumi'}), {
        'store',
        'store_other',
        'shop',
        'note',
      });
      // A choice, as PHP trims it, is mapped to nothing; neither is no store (errors store_other, shop, note).
      const all = {'store_other': 'required', 'shop': 'required', 'note': 'required'};
      expect(issues({'store': 'mora'}), all);
      expect(issues({'store': ' mora '}), all);
      expect(issues(const {}), all);
      // PHP's trim keeps a control character, which the checks take out later: mapped (errors none).
      expect(issues({'store': 'mora\u0001'}), isEmpty);
      // A text typed in store_other is kept, and checked as typed (errors store_other: too long).
      expect(issues({'store': 'Bangumi', 'store_other': 'x' * 41}), {'store_other': 'tooLong'});
      // Choices labelled other than their values (mora=mora (JP), 其他=Other): the plugin compares the values, so a
      // label is mapped as any other text is (errors none) and a value is not (errors store_other, shop, note).
      final labelled = _one(
        [
          {
            'key': 'store',
            'type': 'select',
            'options': [
              {'value': 'mora', 'label': 'mora (JP)'},
              {'value': '其他', 'label': 'Other'},
            ],
          },
          ...others,
        ],
        [],
      );
      expect(issues({'store': 'mora (JP)'}, of: labelled), isEmpty);
      expect(issues({'store': 'Other'}, of: labelled), isEmpty);
      expect(issues({'store': 'mora'}, of: labelled), all);
      // A version: 其他 with the text in ver_other, required there (errors none; a choice: errors ver_other).
      final ver = _one(
        [
          {
            'key': 'ver',
            'type': 'select',
            'options': ['台版', '其他'],
          },
          {'key': 'ver_other', 'type': 'text', 'required': 1},
        ],
        [],
      );
      final old = _form(ver, {'ver': '日版'});
      expect(_issues(old), isEmpty);
      old.dispose();
      final chosen = _form(ver, {'ver': '台版'});
      expect(_issues(chosen), {'ver_other': 'required'});
      chosen.dispose();
    });

    test('a file format of white space alone is empty to the forum: the fields it shows are hidden, not required', () {
      final json = _json('form_new_music');
      final t = (json['templates'] as List).single as Map<String, dynamic>;
      final definition = FormPostDefinition.fromJson({
        ...json,
        'templates': [
          {
            ...t,
            'fields': [
              for (final f in (t['fields'] as List).cast<Map<String, dynamic>>())
                f['key'] == 'format2' ? {...f, 'required': 1} : f,
            ],
          },
        ],
      })!;
      final c = _music({
        'drive': '百度网盘',
        'link': 'https://pan.baidu.com/s/1AbC',
        'format': '　',
      }, definition: definition);
      expect(c.hidden, containsAll(['format2', 'size2', 'format3', 'size3']));
      expect(_issues(c), isEmpty);
      c.setValue(c.template!.field('format')!, 'flac');
      expect(c.hidden, isNot(contains('format2')));
      expect(_issues(c), {'format2': 'required'});
      c.dispose();
    });
  });

  group('C. an answer without share or drives', () {
    /// The music form's answer, its template changed by [change], its drives left out with [drives] false.
    Map<String, dynamic> music({bool drives = true, void Function(Map<String, dynamic> template)? change}) {
      final json = _json('form_new_music');
      final t = {...(json['templates'] as List).single as Map<String, dynamic>};
      change?.call(t);
      return {
        ...json,
        'templates': [t],
        if (!drives) 'drives': null,
      };
    }

    const pasted = '链接: https://pan.baidu.com/s/1AbC 提取码: wxyz https://mega.nz/file/x';

    test('without share: the links paired by their keys; what the forum may choose and fill is left to it', () {
      for (final json in [
        music(change: (t) => t.remove('share')),
        music(change: (t) => t['share'] = null),
        music(change: (t) => t['share'] = 'link'),
      ]) {
        final d = FormPostDefinition.fromJson(json)!;
        expect(d.templates.single.share, isNull);
        final t = d.templates.single;
        // The address and its code taken (the pairing by keys is the plugin's), no drive chosen.
        expect(formPostNormalized(t, d.drives, {'link': pasted}), {
          'link': 'https://pan.baidu.com/s/1AbC',
          'code': 'wxyz',
        });
        final c = _music({'link': pasted}, definition: d);
        expect(c.hidden, containsAll(['link2', 'code2']), reason: 'no drive2 chosen');
        // The forum chooses the drive (required) and gives link2 the MEGA address: not refused here.
        expect(_issues(c), isEmpty);
        expect(formPostUndecided(t, d.drives, {'link': pasted}), {
          'drive',
          'link2',
          'code2',
          'drive2',
          'drive3',
          'link3',
          'code3',
        });
        // A link with no address, a required field the forum fills nothing into: checked.
        c.setValue(t.field('link')!, '提取码: wxyz');
        expect(_issues(c), {'drive': 'required', 'link': 'url'});
        // One address gives no other link anything: link2, which drive2 shows, is required.
        c
          ..setValue(t.field('link')!, 'https://pan.baidu.com/s/1AbC')
          ..setValue(t.field('drive2')!, 'MEGA');
        expect(_issues(c), {'link2': 'required'});
        c.dispose();
      }
    });

    test('without drives: no address is a drive, the first link takes the choice for any other; nothing refused', () {
      final d = FormPostDefinition.fromJson(music(drives: false))!;
      expect(d.drives, isEmpty);
      final values = formPostNormalized(d.templates.single, d.drives, {'link': pasted});
      expect(values, {'link': 'https://pan.baidu.com/s/1AbC', 'code': 'wxyz', 'drive': '其他'});
      final c = _music({'link': pasted}, definition: d);
      expect(_issues(c), isEmpty);
      c.dispose();
    });

    test('without drives: a field whose condition reads a drive the forum chooses is not checked', () {
      final fields = [
        {'key': 'link', 'type': 'url', 'required': 1},
        {
          'key': 'drive',
          'type': 'select',
          'options': ['百度网盘', '其他'],
        },
        {'key': 'other', 'type': 'text', 'required': 1, 'showif': 'drive=其他'},
      ];
      final share = [
        {
          'n': 1,
          'link': 'link',
          'code': '',
          'drive': 'drive',
          'opts': {'baidu': '百度网盘', '_other': '其他'},
        },
      ];
      // The forum chooses Baidu, which hides the other field; the app, knowing no drive, would choose Other.
      final without = _form(_one(fields, share, drives: false), {'link': 'https://pan.baidu.com/s/1AbC'});
      expect(_issues(without), isEmpty);
      without.dispose();
      // With the drives: Baidu chosen, the field hidden; another host: Other chosen, the field shown and required.
      final known = _form(_one(fields, share), {'link': 'https://pan.baidu.com/s/1AbC'});
      expect(_issues(known), isEmpty);
      known.setValue(known.template!.field('link')!, 'https://example.com/x');
      expect(_issues(known), {'other': 'required'});
      known.dispose();
    });

    test('without share: fields shown while a drive is empty, and those they show, left to the forum', () {
      final d = _one([
        {'key': 'link', 'type': 'url', 'required': 1},
        {
          'key': 'drive',
          'type': 'select',
          'options': ['百度网盘', '其他'],
        },
        // Before the field its condition reads: the fields are gone over again until none is added.
        {'key': 'more', 'type': 'text', 'required': 1, 'showif': 'note'},
        {'key': 'note', 'type': 'text', 'showif': '!drive'},
      ], null);
      const typed = {'link': 'https://pan.baidu.com/s/1AbC', 'note': 'x'};
      // The forum chooses Baidu, which hides the note and so the field the note shows.
      expect(formPostUndecided(d.templates.single, d.drives, typed), {'drive', 'note', 'more'});
      final c = _form(d, typed);
      expect(_issues(c), isEmpty);
      // No address: no drive chosen by the forum either, the note shown and the field it shows required.
      c.setValue(c.template!.field('link')!, 'x');
      expect(_issues(c), {'link': 'url', 'more': 'required'});
      c.dispose();
    });

    test('without share: the links in the order of their numbers, a drive paired only as a choice', () {
      const options = ['百度网盘', 'MEGA', '其他'];
      // link2 written before link: the forum gives link's MEGA address to link2 all the same.
      final order = _form(
        _one([
          {'key': 'link2', 'type': 'url', 'required': 1},
          {'key': 'drive2', 'type': 'select', 'options': options},
          {'key': 'link', 'type': 'url', 'required': 1},
          {'key': 'drive', 'type': 'select', 'options': options, 'required': 1},
        ], null),
        {'link': _two},
      );
      expect(_issues(order), isEmpty);
      order.dispose();
      // drive2 a checkbox: no drive of link2's for the forum, which gives it nothing.
      final checkbox = _form(
        _one([
          {'key': 'link', 'type': 'url', 'required': 1},
          {'key': 'drive', 'type': 'select', 'options': options, 'required': 1},
          {'key': 'link2', 'type': 'url', 'required': 1},
          {
            'key': 'drive2',
            'type': 'checkbox',
            'options': ['百度网盘', 'MEGA'],
          },
        ], null),
        {'link': _two},
      );
      expect(_issues(checkbox), {'link2': 'required'});
      checkbox.dispose();
      // drive2 a radio: paired as a select is. The forum gives link2 the MEGA address and chooses drive2 (required).
      final radio = _form(
        _one([
          {'key': 'link', 'type': 'url', 'required': 1},
          {'key': 'drive', 'type': 'select', 'options': options, 'required': 1},
          {'key': 'link2', 'type': 'url', 'required': 1},
          {'key': 'drive2', 'type': 'radio', 'options': options, 'required': 1},
        ], null),
        {'link': _two},
      );
      expect(_issues(radio), isEmpty);
      // link2 holding its own address: the forum chooses drive2 from it.
      radio
        ..setValue(radio.template!.field('link')!, 'https://pan.baidu.com/s/1AbC')
        ..setValue(radio.template!.field('link2')!, 'https://mega.nz/file/x');
      expect(_issues(radio), isEmpty);
      radio.dispose();
      // link1 and link both number 1: link first (`strcmp()` of their keys), wherever the fields are. link1 is given
      // link's MEGA address.
      final one = _form(
        _one([
          {'key': 'link1', 'type': 'url', 'required': 1},
          {'key': 'drive1', 'type': 'select', 'options': options},
          {'key': 'link', 'type': 'url', 'required': 1},
          {'key': 'drive', 'type': 'select', 'options': options},
        ], null),
        {'link': _two},
      );
      expect(_issues(one), isEmpty);
      one.dispose();
    });

    test("without share: a drive or a code already filled is the member's, checked", () {
      const options = ['百度网盘', 'MEGA', '其他'];
      final d = _one([
        {'key': 'link', 'type': 'url', 'required': 1},
        {'key': 'drive', 'type': 'select', 'options': options},
        {'key': 'link2', 'type': 'url', 'required': 1, 'showif': 'drive2'},
        {'key': 'code2', 'type': 'text', 'maxlength': 4},
        {'key': 'drive2', 'type': 'select', 'options': options},
      ], null);
      final t = d.templates.single;
      // Typed, the forum changes none of them: drive and drive2, none of the choices, and code2, too long, are refused.
      // Whether link2 gets the MEGA address hangs on which choice of drive2 is MEGA's, which only the forum knows.
      final typed = {'link': _two, 'drive': '115网盘', 'drive2': '115网盘', 'code2': 'abcdef'};
      final c = _form(d, typed);
      expect(formPostUndecided(t, d.drives, typed), {'link2'});
      expect(_issues(c), {'drive': 'choice', 'drive2': 'choice', 'code2': 'tooLong'});
      // Left empty, the forum may fill both, and link2 that drive2 shows: all left to it.
      c
        ..setValue(t.field('drive2')!, '')
        ..setValue(t.field('code2')!, '');
      expect(formPostUndecided(t, d.drives, {...typed, 'drive2': '', 'code2': ''}), {'link2', 'drive2', 'code2'});
      expect(_issues(c), {'drive': 'choice'});
      c.dispose();
    });

    test('without share: a link the form hides is not sent: the forum may fill it, and choose its drive', () {
      const options = ['百度网盘', 'MEGA', '其他'];
      final d = _one([
        {'key': 'link', 'type': 'url', 'required': 1},
        {'key': 'drive', 'type': 'select', 'options': options},
        {'key': 'link2', 'type': 'url', 'showif': 'drive2'},
        {'key': 'drive2', 'type': 'select', 'required': 1, 'options': options},
      ], null);
      // Typed into link2 while drive2 was chosen, drive2 emptied after: link2 hidden, its text kept and not sent.
      final c = _form(d, {'link': _two, 'drive': '百度网盘', 'link2': 'x', 'drive2': ''});
      expect(c.hidden, {'link2'});
      // The forum reads link2 empty, gives it the MEGA address and chooses drive2 (required) for it.
      expect(_issues(c), isEmpty);
      // One address: nothing for link2, drive2 stays empty.
      c.setValue(c.template!.field('link')!, 'https://pan.baidu.com/s/1AbC');
      expect(_issues(c), {'drive2': 'required'});
      c.dispose();
    });

    test('with share and drives, as every answer of the plugin has them: nothing left undecided', () {
      final d = FormPostDefinition.fromJson(music())!;
      expect(formPostUndecided(d.templates.single, d.drives, {'link': pasted}), isEmpty);
    });
  });

  group('D. where the app does what PHP does not', () {
    test('an empty end of a host matches no host (PHP compares the whole host with it)', () {
      FormPostDefinition withSuffix(String suffix) => FormPostDefinition.fromJson({
        'ok': 1,
        'api': 1,
        'templates': [(_fixture['templates'] as Map<String, dynamic>)['music']],
        'drives': [
          {
            'id': 'onedrive',
            'hosts': ['1drv.ms'],
            'sfx': [suffix],
          },
        ],
      })!;
      final empty = withSuffix('');
      expect(formPostNormalized(empty.templates.single, empty.drives, {'link': 'https://example.com/x'}), {
        'link': 'https://example.com/x',
        'drive': '其他',
      });
      final sharepoint = withSuffix('.sharepoint.com');
      for (final (host, drive) in [
        ('a.sharepoint.com', 'OneDrive'),
        ('sharepoint.com', '其他'),
        ('1drv.ms', 'OneDrive'),
      ]) {
        expect(
          formPostNormalized(sharepoint.templates.single, sharepoint.drives, {'link': 'https://$host/x'})['drive'],
          drive,
          reason: host,
        );
      }
    });

    test('a code after a long run of white space is read: PHP may give up there (its backtracking limit)', () {
      final t = _template('music');
      // PHP 8.3 with PCRE2 10.42 finds no code after about 1000 (pcre.jit off: from 998) to 1400 (on: from 1411) or
      // more white-space characters in a row; the app errs on the side of reading it.
      for (final n in [10, 997, 998, 1410, 1411, 5000]) {
        final text = 'https://pan.baidu.com/s/1AbC 提取码${' ' * n}。提取码: abcd';
        expect(formPostNormalized(t, _cases.drives, {'link': text})['code'], 'abcd', reason: '$n spaces');
      }
    });

    test('long runs of white space or punctuation are read in linear time', () {
      final t = _template('music');
      final epub = _template('epub');
      const n = 100000;
      final watch = Stopwatch()..start();
      final keyword = formPostNormalized(t, _cases.drives, {'link': 'https://pan.baidu.com/s/1 提取码${' ' * n}。'});
      final dots = formPostNormalized(t, _cases.drives, {'link': 'https://pan.baidu.com/s/${'.' * n}a x'});
      final author = formPostNormalized(epub, _cases.drives, {'info': '作者：Ca${' ' * n}rol　${'\t' * n}'});
      final format = formPostNormalized(t, _cases.drives, {'format': 'flac${'　 ' * n}320 kbps'});
      // Linear: well under a second here; the patterns before took tens of seconds on these.
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
      expect(keyword['code'], isNull);
      expect(dots['link'], 'https://pan.baidu.com/s/${'.' * n}a');
      expect(author['author'], 'Ca${' ' * n}rol');
      expect(format['format'], 'FLAC 320K');
    });

    test('a text with a link: a web address as the plugin finds one in a share text, or one it does not read, '
        'anywhere in it', () {
      for (final text in [
        'https://pan.example.com/s/1FakeLink',
        '链接：https://pan.example.com/s/1FakeLink 提取码：abcd',
        'first line\nHTTP://example.com',
        '見 http://example.com/a?pwd=abcd。',
        // Not read by the plugin, the link of a drive or a download all the same.
        'https://',
        'https://網盤.example/s/1',
        '链接：https：//pan.example.com/s/1FakeLink 提取码：abcd',
        'http:／／pan.example.com/s/1FakeLink',
        'http：//網盤.example/s/1',
        '链接：pan.example.com/s/1FakeLink 提取码：abcd',
        '[url=pan.example.com/s/1FakeLink]网盘[/url] 提取码：abcd',
        'www.example.com:8080/a',
        'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567',
        'ed2k://|file|a.flac|1|0123456789ABCDEF0123456789ABCDEF|/',
        'thunder://QUFodHRwOi8vZXhhbXBsZS5jb20vYS5mbGFjWlo=',
        'ftp://example.com/a',
        // Written to get past a filter of links: full-width or ideographic full stops, a full-width slash.
        'pan。example。com/s/1',
        'pan．example．com/s/1',
        'pan｡example｡com/s/1',
        'pan.example.com／s／1',
        '我分享了。pan。example。com/s/1',
      ]) {
        expect(formPostHasLink(text), isTrue, reason: text);
      }
      for (final text in [
        '',
        '提取码：abcd',
        'http:/x',
        '第 1.5/2 卷，Vol.1/2，AC/DC',
        'e.g. 這樣, i.e. 那樣',
        'alice@example.com',
        'example.com',
        // A sentence ended before Latin words, no slash after them; addresses of mail between full-width slashes.
        '這張專輯很好聽。Highly recommended.',
        '聯絡：alice@example.com／bob@mail.example.com',
      ]) {
        expect(formPostHasLink(text), isFalse, reason: text);
      }
    });

    test('a share text the forum keeps all of in a link: its address, its code where a code field takes it, words '
        'naming them', () {
      for (final text in [
        'https://pan.example.com/s/1FakeLink',
        'https://pan.example.com/s/1FakeLink?pwd=abcd',
        '链接：https://pan.example.com/s/1FakeLink 提取码：abcd',
        '链接: https://pan.example.com/s/1FakeLink 密码: abcd。',
        '提取码：abcd 链接：https://pan.example.com/s/1FakeLink',
        '网盘：https://pan.example.com/s/1FakeLink（提取碼 abcd）',
        'Link: https://pan.example.com/s/1FakeLink Code: abcd',
        // One value of an IRI: the link as it is.
        'https://example.com/路徑',
        // One value of the characters of an address alone (`share_split()`): the link as it is, even without a host.
        'https:///s/1FakeLink',
      ]) {
        expect(formPostShareKeepsAll(text, code: true), isTrue, reason: text);
      }
      for (final text in [
        // The password of an archive, a note, a name: dropped by the forum.
        '链接：https://pan.example.com/s/1FakeLink 提取码：abcd 解压密码：xyz',
        'https://pan.example.com/s/1FakeLink 提取码：abcd 备注：内含 flac 与 cue',
        '通过网盘分享的文件：专辑.zip 链接：https://pan.example.com/s/1FakeLink 提取码：abcd',
        '链接：https://pan.example.com/s/1FakeLink 提取码：abcd 复制这段内容后打开网盘 App',
        // A second code, a second address: the first alone kept.
        '链接：https://pan.example.com/s/1FakeLink 提取码：abcd 密码：efgh',
        '链接：https://pan.example.com/s/1FakeLink 第二卷另见 https://pan.example.com/s/2Other',
        'https://pan.example.com/s/1FakeLink https://pan.example.com/s/1FakeLink',
        // A code before an address with its own: not read.
        '提取码：abcd https://pan.example.com/s/1FakeLink?pwd=efgh',
        // No address the plugin reads.
        '链接：https：//pan.example.com/s/1FakeLink 提取码：abcd',
        '提取码：abcd',
        // An address without a host in a text: not one it reads there (a value of it alone is kept whole, above).
        '链接：https:///s/1FakeLink 提取码：abcd',
      ]) {
        expect(formPostShareKeepsAll(text, code: true), isFalse, reason: text);
      }
      // A code where no code field takes it: dropped; an address with its own code needs none.
      expect(formPostShareKeepsAll('链接：https://pan.example.com/s/1FakeLink 提取码：abcd', code: false), isFalse);
      expect(formPostShareKeepsAll('提取码：abcd https://pan.example.com/s/1FakeLink', code: false), isFalse);
      expect(formPostShareKeepsAll('链接：https://pan.example.com/s/1FakeLink?pwd=abcd', code: false), isTrue);
    });
  });
}
