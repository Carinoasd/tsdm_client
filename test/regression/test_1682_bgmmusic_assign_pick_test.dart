/// Picking releases on the assign page of the music index's editor (`mod.js` `D.toggle`, `pillsDraw`, `wallDraw`,
/// `D.related`):
///
/// - A tick picks a release, another takes it back, and so does the cross of its pill; the picks keep the order they
///   were made in, across the tabs.
/// - A pill reads "name (year)"; the preview shows a card for each of the first six picks with "+N" threads, and
///   "+N" for the picks beyond.
/// - A release known only by its address is picked and shown like any other.
/// - A pick the plugin would drop without a word is refused when made, with words: an address it does not take, and
///   an eleventh address.
/// - 同作品 lists the music of the works of the first pick that has an id (`op=related`), or says to pick a release
///   first; a tile's own button lists the music of that release's works. A late answer is dropped.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/instance.dart';

import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_s_assign.dart';

/// The keys of the pills, in the order shown.
List<String> _pills(WidgetTester tester) => [
  for (final chip in tester.widgetList<InputChip>(find.byType(InputChip)))
    (chip.key! as ValueKey<String>).value.substring('bgmmusic-assign-picked-'.length),
];

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('pick and take back, the order, the pills', (tester) async {
    final editor = AssignEditor();
    await AssignApp(editor).open(tester);
    final tr = assignT.bgmMusic.assign;
    expect(tester.widget<FilledButton>(assignKey('save')).onPressed, isNull);

    await assignPick(tester, 's3000000001');
    await assignPick(tester, 's7001');
    expect(_pills(tester), ['s3000000001', 's7001']);
    expect(find.descendant(of: assignKey('picked-s7001'), matching: find.text('示例单曲 (2024)')), findsOneWidget);
    expect(
      find.descendant(of: assignKey('picked-s3000000001'), matching: find.text('Sample Import (2022)')),
      findsOneWidget,
    );
    expect(find.text(tr.picked(n: 2)), findsOneWidget);
    expect(find.text(tr.save(n: 2)), findsOneWidget);
    expect(tester.widget<FilledButton>(assignKey('save')).onPressed, isNotNull);
    expect(assignKey('none-picked'), findsNothing);
    expect(assignKey('save-hint'), findsNothing);

    // The picks stay across the tabs; a result picked there comes last; one already picked shows ticked.
    await assignTab(tester, 'search');
    expect(tester.widget<Checkbox>(assignKey('check-s7001')).value, isTrue);
    await assignPick(tester, 's7002');
    expect(_pills(tester), ['s3000000001', 's7001', 's7002']);

    // Taken back by its tick, and by the cross of its pill.
    await assignPick(tester, 's7001');
    expect(_pills(tester), ['s3000000001', 's7002']);
    await tester.tap(
      find.descendant(
        of: assignKey('picked-s3000000001'),
        matching: find.byTooltip(tr.remove(name: 'Sample Import')),
      ),
    );
    await tester.pumpAndSettle();
    expect(_pills(tester), ['s7002']);
    // Picked again: last now.
    await assignPick(tester, 's7001');
    expect(_pills(tester), ['s7002', 's7001']);

    // A release without a date: its name alone.
    await assignTab(tester, 'candidates');
    await assignPick(tester, 's7009');
    expect(find.descendant(of: assignKey('picked-s7009'), matching: find.text('#7009')), findsOneWidget);
    // A tap on the tile itself picks too.
    await tester.tap(find.descendant(of: assignKey('item-s3000000001'), matching: find.text('Carol')));
    await tester.pumpAndSettle();
    expect(_pills(tester).last, 's3000000001');
    // Nothing was sent by picking.
    expect(editor.ops.where((op) => op != 'thread' && op != 'search'), isEmpty);
  });

  testWidgets('the preview: a card for each of the first six picks, the rest as a number', (tester) async {
    final items = [
      for (var i = 1; i <= 8; i++)
        {
          'sid': 8000 + i,
          'url': '',
          'link': '',
          'name': 'Release $i',
          'cn': '',
          'artist': 'Artist $i',
          'date': '20${10 + i}-01-02',
          'img': '',
          'pf': 'Bangumi',
        },
    ];
    final editor = AssignEditor(answer: (op, _) => op == 'search' ? assignJson({'items': items}) : null);
    await AssignApp(editor).open(tester, tids: [2002, 2003, 2004], query: 'Release');
    expect(assignKey('preview'), findsNothing);

    for (var i = 1; i <= 6; i++) {
      await assignPick(tester, 's${8000 + i}');
    }
    for (var i = 1; i <= 6; i++) {
      expect(assignKey('preview-s${8000 + i}'), findsOneWidget, reason: '$i');
    }
    Finder inCard(String text) => find.descendant(of: assignKey('preview-s8002'), matching: find.text(text));
    // The name (and again in place of the cover), the artist, the year, and the three threads it gains.
    expect(inCard('Release 2'), findsNWidgets(2));
    expect(inCard('Artist 2'), findsOneWidget);
    expect(inCard('2012'), findsOneWidget);
    expect(inCard('+3'), findsOneWidget);
    expect(assignKey('preview-more'), findsNothing);
    // In the order picked.
    expect(
      tester.getTopLeft(assignKey('preview-s8001')).dx,
      lessThan(tester.getTopLeft(assignKey('preview-s8002')).dx),
    );

    await assignPick(tester, 's8007');
    await assignPick(tester, 's8008');
    expect(assignKey('preview-s8007'), findsNothing);
    await tester.dragUntilVisible(assignKey('preview-more'), assignKey('preview'), const Offset(-200, 0));
    expect(tester.widget<Text>(assignKey('preview-more')).data, '+2');
    // Every pick has its pill all the same.
    expect(_pills(tester), hasLength(8));
  });

  testWidgets('a release known only by its address is picked and shown like any other', (tester) async {
    final editor = AssignEditor();
    await AssignApp(editor).open(tester);
    await assignTab(tester, 'search');
    await assignSource(tester, 'mora');
    const key = 'uhttps://store.example.com/package/102?a=1,2';
    await assignPick(tester, key);
    expect(tester.widget<Checkbox>(assignKey('check-$key')).value, isTrue);
    expect(
      find.descendant(of: assignKey('picked-$key'), matching: find.text('Sample Single (Instrumental) (2024)')),
      findsOneWidget,
    );
    expect(assignKey('preview-$key'), findsOneWidget);
    expect(find.descendant(of: assignKey('preview-$key'), matching: find.text('+1')), findsOneWidget);
    expect(find.text(assignT.bgmMusic.assign.save(n: 1)), findsOneWidget);
    await assignPick(tester, key);
    expect(_pills(tester), isEmpty);
  });

  testWidgets('an address the plugin would not take cannot be picked, and says why', (tester) async {
    final editor = AssignEditor(
      answer: (op, _) => op == 'search'
          ? assignJson({
              'items': [
                assignUrlItem('ftp://store.example.com/a', name: 'Not http'),
                assignUrlItem('https://store.example.com/with space', name: 'With a blank'),
                assignUrlItem('https://store.example.com/${'x' * 2000}', name: 'Too long'),
                assignUrlItem('https://store.example.com/fine', name: 'Fine'),
              ],
            })
          : null,
    );
    await AssignApp(editor).open(tester);
    final tr = assignT.bgmMusic.assign;
    await assignTab(tester, 'search');
    expect(find.text(tr.notImportable), findsNWidgets(3));
    for (final key in ['uftp://store.example.com/a', 'uhttps://store.example.com/with space']) {
      expect(find.descendant(of: assignKey('item-$key'), matching: find.text(tr.notImportable)), findsOneWidget);
      expect(tester.widget<Checkbox>(assignKey('check-$key')).onChanged, isNull);
      await tester.ensureVisible(assignKey('item-$key'));
      await tester.tap(assignKey('item-$key'), warnIfMissed: false);
      await tester.pumpAndSettle();
    }
    expect(_pills(tester), isEmpty);
    expect(tester.widget<FilledButton>(assignKey('save')).onPressed, isNull);

    await assignPick(tester, 'uhttps://store.example.com/fine');
    expect(_pills(tester), ['uhttps://store.example.com/fine']);
  });

  testWidgets('the eleventh address is refused with words; ids are not counted', (tester) async {
    final editor = AssignEditor(
      answer: (op, _) => op == 'search'
          ? assignJson({
              'items': [
                for (var i = 1; i <= 11; i++) assignUrlItem('https://store.example.com/p/$i', name: 'Outside $i'),
              ],
            })
          : null,
    );
    await AssignApp(editor).open(tester);
    final tr = assignT.bgmMusic.assign;
    await assignPick(tester, 's7001');
    await assignTab(tester, 'search');
    for (var i = 1; i <= 10; i++) {
      await assignPick(tester, 'uhttps://store.example.com/p/$i');
    }
    expect(_pills(tester), hasLength(11));
    expect(assignSnackText(tester), isNull);

    await assignPick(tester, 'uhttps://store.example.com/p/11');
    expect(_pills(tester), hasLength(11));
    expect(tester.widget<Checkbox>(assignKey('check-uhttps://store.example.com/p/11')).value, isFalse);
    expect(assignSnackText(tester), tr.tooManyUrls(n: 10));

    // One taken back makes room.
    await assignPick(tester, 'uhttps://store.example.com/p/3');
    await assignPick(tester, 'uhttps://store.example.com/p/11');
    expect(_pills(tester).last, 'uhttps://store.example.com/p/11');
    // What is saved then is what the repository takes: ten addresses.
    await tester.tap(assignKey('save'));
    await tester.pumpAndSettle();
    final sent = editor.bodiesOf('assign').single;
    expect(sent['sids'], '7001');
    expect(sent['urls']!.split('\n'), hasLength(10));
  });

  group('the same work', () {
    testWidgets('nothing picked: pick a release first, nothing asked', (tester) async {
      final editor = AssignEditor();
      await AssignApp(editor).open(tester);
      await assignTab(tester, 'related');
      expect(find.descendant(of: assignKey('pick-first'), matching: find.text('先选一个发行')), findsOneWidget);
      expect(editor.bodiesOf('related'), isEmpty);
      expect(assignKey('empty'), findsNothing);
    });

    testWidgets('the first pick that has an id is asked, also behind a pick known by its address', (tester) async {
      final editor = AssignEditor();
      await AssignApp(editor).open(tester);
      final tr = assignT.bgmMusic.assign;
      await assignTab(tester, 'search');
      await assignSource(tester, 'mora');
      await assignPick(tester, 'uhttps://store.example.com/package/101');
      // Only a pick known by its address: nothing to ask.
      await assignTab(tester, 'related');
      expect(assignKey('pick-first'), findsOneWidget);
      expect(editor.bodiesOf('related'), isEmpty);

      await assignTab(tester, 'candidates');
      await assignPick(tester, 's3000000001');
      await assignPick(tester, 's7001');
      await assignTab(tester, 'related');
      expect(editor.bodiesOf('related').single, {'sid': '3000000001'});
      expect(
        find.descendant(
          of: assignKey('related-of'),
          matching: find.text(tr.relatedOf(name: 'Sample Import')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: assignKey('item-s7004'), matching: find.text('Bangumi · 片头曲')),
        findsOneWidget,
      );
      await assignPick(tester, 's7005');
      expect(_pills(tester).last, 's7005');
    });

    testWidgets('a reload keeps 同作品 with its list, nothing searched', (tester) async {
      final editor = AssignEditor();
      await AssignApp(editor).open(tester);
      await assignPick(tester, 's7001');
      await assignTab(tester, 'related');
      expect(editor.bodiesOf('related').single, {'sid': '7001'});
      expect(assignKey('item-s7004'), findsOneWidget);
      // The rematch reads the thread again.
      await tester.tap(assignKey('menu'));
      await tester.pumpAndSettle();
      await tester.tap(assignKey('rematch'));
      await tester.pumpAndSettle();
      expect(editor.ops, ['thread', 'related', 'rematch', 'thread']);
      expect(tester.widget<ChoiceChip>(assignKey('tab-related')).selected, isTrue);
      expect(assignKey('item-s7004'), findsOneWidget);
    });

    testWidgets("a tile's own button lists the music of that release's works", (tester) async {
      final editor = AssignEditor();
      await AssignApp(editor).open(tester);
      await tester.tap(assignKey('related-s7009'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('related').single, {'sid': '7009'});
      expect(tester.widget<ChoiceChip>(assignKey('tab-related')).selected, isTrue);
      expect(
        find.descendant(
          of: assignKey('related-of'),
          matching: find.text(assignT.bgmMusic.assign.relatedOf(name: '#7009')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a failure with a retry of the same release; limited told', (tester) async {
      var fails = true;
      final editor = AssignEditor(
        answer: (op, _) => op != 'related'
            ? null
            : fails
            ? AssignEditor.none
            : assignJson({...assignSample('mod_related.json'), 'limited': true}),
      );
      await AssignApp(editor).open(tester);
      await assignPick(tester, 's7001');
      await assignTab(tester, 'related');
      expect(find.descendant(of: assignKey('error'), matching: find.text(assignT.bgmMusic.errors.failed)), findsOne);
      fails = false;
      await tester.tap(assignKey('retry'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('related'), [
        {'sid': '7001'},
        {'sid': '7001'},
      ]);
      expect(assignKey('items-limited'), findsOneWidget);
      expect(assignKey('item-s7004'), findsOneWidget);
    });

    testWidgets('an answer that comes after the tab changed is dropped', (tester) async {
      final held = Completer<void>();
      final editor = AssignEditor(hold: (op, _) => op == 'related' ? held.future : null);
      await AssignApp(editor).open(tester);
      await assignPick(tester, 's7001');
      await tester.tap(assignKey('tab-related'));
      await tester.pump();
      await tester.tap(assignKey('tab-candidates'));
      await tester.pump();
      held.complete();
      await tester.pumpAndSettle();
      expect(assignKey('item-s7004'), findsNothing);
      expect(assignKey('item-s7009'), findsOneWidget);
    });
  });
}
