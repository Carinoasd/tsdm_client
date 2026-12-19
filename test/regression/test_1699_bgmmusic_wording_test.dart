/// One thing has one name across the pages of the music index, in the three languages:
///
/// - Traditional Chinese calls an artist 藝人 everywhere, as the plugin's own zh-TW table does (music.js), the editor's
///   search and hand-typed form included.
/// - The single / album choice of the hand-typed form has the wall's name for it (music.js `f_kind`), and its medium
///   (CD, digital, vinyl…) a name of its own, not that of the wall's Audio / MV / Live filter.
/// - The way to the wall reads the same on every page that offers it; Show less, Skip and Cancel selection read the
///   same as their kin.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, dynamic> music(String locale) =>
      (jsonDecode(File('lib/i18n/$locale.i18n.json').readAsStringSync()) as Map<String, dynamic>)['bgmMusic']
          as Map<String, dynamic>;

  String at(Map<String, dynamic> tree, String path) {
    Object? node = tree;
    for (final key in path.split('.')) {
      node = (node! as Map<String, dynamic>)[key];
    }
    return node! as String;
  }

  Iterable<String> texts(Object? node) sync* {
    if (node is String) yield node;
    if (node is Map) {
      for (final value in node.values) {
        yield* texts(value);
      }
    }
  }

  const locales = ['en', 'zh-CN', 'zh-TW'];

  test('Traditional Chinese: 藝人, never 藝術家', () {
    final tw = music('zh-TW');
    expect(texts(tw).where((t) => t.contains('藝術家')), isEmpty);
    expect(at(tw, 'manual.artists'), '藝人');
    expect(at(tw, 'assign.searchHint'), contains('藝人'));
    expect(at(tw, 'assign.searchEmpty'), contains('藝人'));
  });

  for (final locale in locales) {
    test('$locale: the hand-typed form names its choices as the wall does, and apart from other things', () {
      final tr = music(locale);
      expect(at(tr, 'manual.kind'), at(tr, 'wall.filterKind'), reason: 'single / album');
      expect(at(tr, 'manual.kind'), isNot(at(tr, 'wall.filterRole')), reason: 'opening / ending is another thing');
      expect(at(tr, 'manual.media'), isNot(at(tr, 'wall.filterMedia')), reason: 'CD / vinyl is not Audio / MV');
    });

    test('$locale: one wording for one action', () {
      final tr = music(locale);
      final toWall = at(tr, 'release.toWall');
      for (final page in ['artist', 'work', 'unsorted']) {
        expect(at(tr, '$page.toWall'), toWall, reason: page);
      }
      expect(at(tr, 'assign.sameSkip'), at(tr, 'assign.skip'));
    });
  }

  test('Traditional Chinese: 收起 and 選取 as on the other pages', () {
    final tw = music('zh-TW');
    expect(at(tw, 'assign.showLess'), at(tw, 'labels.less'));
    expect(at(tw, 'edit.cancelSelection'), contains(at(tw, 'edit.select')));
  });
}
