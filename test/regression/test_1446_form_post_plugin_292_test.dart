/// The form of the forms plugin read again against plugin 2.9.2 (`formpost`), what was found:
///
/// * a text field of a new form shows the template's default, as the website fills it in, and keeps it until written
///   in: the forum takes what is sent, an empty field is no default to it;
/// * a product read takes up to 90 seconds (`FETCH_BUDGET` 50 s, `set_time_limit(90)`) and its answer changes the
///   form: the form tells when one is going on, so that nothing is sent meanwhile, and what it sends (`sending`) is
///   compared before and after the preview, as the forum makes the thread of the form's fields, not of the preview;
/// * a heading's help (`help`, `help_en`) is drawn under it, as the website prints it (who sees the part it heads).
///
/// The plugin's answers of test/data/formpost; nothing leaves the test.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_controller.dart';
import 'package:tsdm_client/features/form_post/widgets/form_post_view.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/formpost/$name.json').readAsStringSync()) as Map<String, dynamic>;

/// The music form, the fields named in [defaults] given these defaults.
FormPostDefinition _music({Map<String, String> defaults = const {}}) {
  final json = _json('form_new_music');
  final t = (json['templates'] as List).single as Map<String, dynamic>;
  return FormPostDefinition.fromJson({
    ...json,
    'templates': [
      {
        ...t,
        'fields': [
          for (final f in (t['fields'] as List).cast<Map<String, dynamic>>()) {...f, 'default': ?defaults[f['key']]},
        ],
      },
    ],
  })!;
}

void main() {
  group('A. the defaults of the text fields', () {
    FormPostController form() => FormPostController(
      _music(defaults: {'format': 'FLAC', 'intro': '曲目：\n'}),
      fid: 11,
      en: false,
    );

    test('shown in a new form and sent as shown; a new form is no content', () {
      final c = form();
      final t = c.template!;
      expect(c.textController(t.field('format')!).text, 'FLAC');
      expect(c.textController(t.field('intro')!).text, '曲目：\n');
      expect(c.previewFields(), containsAll([('fp[format]', 'FLAC'), ('fp[intro]', '曲目：\n')]));
      expect(c.hasContent, isFalse);
      c.dispose();
    });

    test('kept when the caret moves alone (a tap into the field); a text written replaces it', () {
      final c = form();
      final format = c.template!.field('format')!;
      final text = c.textController(format)..selection = const TextSelection.collapsed(offset: 2);
      expect(c.valueOf(format), 'FLAC');
      expect(c.values['format'], 'FLAC');
      expect(c.hasContent, isFalse);
      text.text = '';
      expect(c.valueOf(format), '');
      expect(c.previewFields(), contains(('fp[format]', '')));
      expect(c.hasContent, isTrue);
      c.dispose();
    });

    test('an image or a template put into a multi-line field goes into its default, not over it', () {
      final c = form();
      final intro = c.template!.field('intro')!;
      c.textController(intro).selection = const TextSelection.collapsed(offset: 4);
      c.insertInto('intro', '[attachimg]301[/attachimg]\n');
      expect(c.valueOf(intro), '曲目：\n[attachimg]301[/attachimg]\n');
      c.dispose();
    });

    test('a text put on a line of its own after the value: the caret after it, where the next image goes', () {
      final c = FormPostController(_music(), fid: 11, en: false)
        ..restoreDraft({
          'tpl': 1,
          'values': {'intro': 'abc'},
        })
        ..insertInto('intro', 'T', ownLine: true)
        ..insertInto('intro', '[attachimg]1[/attachimg]');
      expect(c.textController(c.template!.field('intro')!).text, 'abc\nT[attachimg]1[/attachimg]');
      c.dispose();
    });
  });

  group('B. a product read going on; what the form sends', () {
    test('a read told as it begins and as it ends, once each; its end after the form is gone told to no one', () {
      var told = 0;
      final c = FormPostController(_music(), fid: 11, en: false)
        ..addListener(() => told++)
        ..fetching = true
        ..fetching = true;
      expect((c.fetching, told), (true, 1));
      c.fetching = false;
      expect((c.fetching, told), (false, 2));
      // The page closed while the forum reads: the read ends on a form disposed of.
      c
        ..fetching = true
        ..dispose();
      expect(() => c.fetching = false, returnsNormally);
    });

    test('what is sent: changed by a value and by a read taken; not by the caret, nor by the post', () {
      final c = FormPostController(_music(), fid: 11, en: false);
      final title = c.template!.field('title')!;
      final empty = c.sending;
      c.textController(title).selection = const TextSelection.collapsed(offset: 0);
      expect(c.sending, empty);

      c.setValue(title, 'AP290');
      final written = c.sending;
      expect(written, isNot(empty));
      expect(jsonDecode(written), containsPair('fp[title]', 'AP290'));

      // The empty fields filled by the read: sent changed.
      expect(c.applyFetch(FormPostFetchResult.fromJson(_json('fetch_ok'))!, onlyEmpty: true), greaterThan(0));
      expect(c.sending, isNot(written));
      c.dispose();
    });

    test('not by the attachments the post shows: the cover read as an attachment goes with the post, apart', () {
      final c = FormPostController(_music(), fid: 11, en: false);
      expect(
        c.applyFetch(FormPostFetchResult.fromJson(_json('fetch_v292_cover_attach'))!, onlyEmpty: true),
        greaterThan(0),
      );
      expect(c.coverAids, {2001});
      // The post the forum makes shows the cover: its attachment is sent with the thread, not compared.
      expect(c.submitFields(message: '[attachimg]2001[/attachimg]'), containsPair('attachnew[2001][description]', ''));
      expect(c.sending, isNot(contains('attachnew')));
      c.dispose();
    });
  });

  group('C. a local draft of a template no longer offered', () {
    const draft = {
      'tpl': 99,
      'values': {'title': '旧模板的标题', 'format': 'MP3'},
      'src': 'SRC',
      'meta': 'META',
      'covers': [2001],
    };

    test('its values in the template now, by their keys; not what was read for the other one; told', () {
      final c = FormPostController(_music(), fid: 11, en: false);
      expect(c.restoreDraft(draft), (sameTemplate: false, leftOut: false));
      final t = c.template!;
      expect(c.valueOf(t.field('title')!), '旧模板的标题');
      expect(c.valueOf(t.field('format')!), 'MP3');
      expect((c.srcToken, c.metaToken), ('', ''));
      expect(c.coverAids, isEmpty);
      expect(c.submitFields(message: '[attachimg]2001[/attachimg]').keys, isNot(contains('fp_src')));
      c.dispose();
    });

    test('its own template still offered: all of it back', () {
      final c = FormPostController(_music(), fid: 11, en: false);
      expect(c.restoreDraft({...draft, 'tpl': 1}), (sameTemplate: true, leftOut: false));
      expect((c.srcToken, c.metaToken), ('SRC', 'META'));
      expect(c.coverAids, {2001});
      c.dispose();
    });

    test('a value of a key the template put back lacks, or tags where the forum asks for none: left out; an empty one '
        'is nothing', () {
      final c = FormPostController(_music(), fid: 11, en: false);
      // A field of the template gone; a field the forum removed or renamed in the template still offered.
      expect(
        c.restoreDraft({
          ...draft,
          'values': {'title': '旧模板的标题', 'oldkey': '只在旧模板的内容'},
        }),
        (sameTemplate: false, leftOut: true),
      );
      expect(c.valueOf(c.template!.field('title')!), '旧模板的标题');
      expect(
        c.restoreDraft({
          'tpl': 1,
          'values': {
            'title': '标题',
            'oldkey': ['选项'],
          },
        }),
        (sameTemplate: true, leftOut: true),
      );
      expect(
        c.restoreDraft({
          'tpl': 1,
          'values': {'title': '标题', 'oldkey': ' ', 'old2': <String>[]},
        }),
        (sameTemplate: true, leftOut: false),
      );
      c.dispose();

      final untagged = FormPostController(
        FormPostDefinition.fromJson({..._json('form_new_music'), 'booktag': null})!,
        fid: 11,
        en: false,
      );
      expect(
        untagged.restoreDraft({
          'tpl': 1,
          'values': <String, Object>{},
          'tags': ['书', ''],
        }),
        (
          sameTemplate: true,
          leftOut: true,
        ),
      );
      expect(
        untagged.restoreDraft({
          'tpl': 1,
          'values': <String, Object>{},
          'tags': ['', ' '],
        }),
        (
          sameTemplate: true,
          leftOut: false,
        ),
      );
      untagged.dispose();

      // The tags alone: none of a template's values goes anywhere, the caller keeps them all.
      final tagsOnly = FormPostController(
        FormPostDefinition.fromJson({..._json('form_new_music'), 'templates': <Object>[]})!,
        fid: 11,
        en: false,
      );
      expect(
        tagsOnly.restoreDraft({
          'tpl': 1,
          'values': {'title': '标题', 'oldkey': '只在旧模板的内容'},
          'tags': ['书', '作者'],
        }),
        (sameTemplate: false, leftOut: false),
      );
      expect((tagsOnly.bookTag1.text, tagsOnly.bookTag2.text), ('书', '作者'));
      tagsOnly.dispose();
    });
  });

  group('D. the help of a heading', () {
    // Set before any test: a locale loaded inside a widget test's fake time never ends.
    setUpAll(() => LocaleSettings.setLocale(AppLocale.zhTw));

    /// The music form drawn, its English texts when [en] (the app in English, the template offering them).
    Future<void> show(WidgetTester tester, FormPostDefinition definition, {bool en = false}) async {
      final form = FormPostController(definition, fid: 11, en: en);
      addTearDown(form.dispose);
      tester.view
        ..physicalSize = const Size(1000, 4000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: FormPostView(
                controller: form,
                repository: FormPostRepository(
                  currentUid: () => 1001,
                  get: (url) async => null,
                  post: (url, body) async => null,
                ),
                fid: '11',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    /// The texts drawn for the field [key] of the music template.
    List<String> textsOf(WidgetTester tester, String key) => [
      for (final t in tester.widgetList<Text>(
        find.descendant(of: find.byKey(ValueKey('form-post-field-1-$key')), matching: find.byType(Text)),
      ))
        t.data ?? '',
    ];

    testWidgets('drawn under its heading, above the fields it heads, in the colour of a help', (tester) async {
      await show(tester, _music());
      expect(textsOf(tester, 'h_free'), ['内容部分（免费内容）', '这一段所有人都看得到']);
      expect(textsOf(tester, 'h_paid'), ['网盘部分（收费内容）', '设了售价时，只有购买的人看得到这一段']);
      final help = find.text('这一段所有人都看得到');
      expect(tester.getTopLeft(help).dy, greaterThan(tester.getTopLeft(find.text('内容部分（免费内容）')).dy));
      expect(
        tester.getBottomLeft(help).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.byKey(const ValueKey('form-post-field-1-intro'))).dy),
      );
      final theme = Theme.of(tester.element(help));
      expect(tester.widget<Text>(help).style?.color, theme.colorScheme.onSurfaceVariant);
      expect(tester.widget<Text>(help).style?.fontSize, theme.textTheme.bodySmall?.fontSize);
      // From where its heading starts, as the website draws it, under a label of another width.
      final label = find.text('网盘部分（收费内容）');
      final paid = find.text('设了售价时，只有购买的人看得到这一段');
      expect(tester.getSize(paid).width, greaterThan(tester.getSize(label).width));
      expect(tester.getTopLeft(paid).dx, tester.getTopLeft(label).dx);
    });

    testWidgets('in English where the app is and the template offers it', (tester) async {
      await show(tester, _music(), en: true);
      expect(textsOf(tester, 'h_free'), ['Content (free)', 'Everyone can see this part']);
      expect(textsOf(tester, 'h_paid'), ['Drive section (paid)', 'When a price is set, only buyers can see this part']);
    });

    testWidgets('a heading without a help, or of an answer without helps: its label alone, as before', (tester) async {
      await show(tester, _music());
      expect(textsOf(tester, 'h_basic'), ['基本资料']);
      final json = _json('form_new_music');
      final t = (json['templates'] as List).single as Map<String, dynamic>;
      final older = FormPostDefinition.fromJson({
        ...json,
        'templates': [
          {
            ...t,
            'fields': [
              for (final f in (t['fields'] as List).cast<Map<String, dynamic>>())
                Map.of(f)
                  ..remove('help')
                  ..remove('help_en'),
            ],
          },
        ],
      })!;
      await show(tester, older);
      expect(textsOf(tester, 'h_free'), ['内容部分（免费内容）']);
      expect(textsOf(tester, 'h_paid'), ['网盘部分（收费内容）']);
      expect(find.text('这一段所有人都看得到'), findsNothing);
    });
  });
}
