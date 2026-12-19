import 'dart:async';

import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// Matching typed words against texts the device already has (the lists kept on it, the quick open box): nothing is
/// asked from the forum.
///
/// Texts are compared folded ([foldForSearch]): in lower case and in simplified Chinese, so "收藏" typed either way
/// finds a title written either way, whatever the display setting is.

final _whitespace = RegExp(r'\s+');

/// [text] as it is compared: lower case, traditional characters as their simplified ones.
///
/// The characters are folded once the dictionary is loaded ([ensureSearchFolding]); until then only the case is.
String foldForSearch(String text) => ChineseDisplay.instance.convert(ChineseDisplayMode.simplified, text).toLowerCase();

/// Kana as the converter knows it (`ChineseConverter._isKana`): a text holding one is Japanese to it and comes back
/// as it is.
bool _isKana(int c) =>
    (c >= 0x3040 && c <= 0x30ff && c != 0x30fb) || (c >= 0x31f0 && c <= 0x31ff) || (c >= 0xff66 && c <= 0xff9f);

/// CJK ideographs: the only characters the dictionary rewrites.
bool _isHan(int c) => (c >= 0x3400 && c <= 0x9fff) || (c >= 0xf900 && c <= 0xfaff);

/// [text] folded as [foldForSearch] does, run by run between kana, for texts that mix scripts (the names of a work
/// in several languages, the title of a resource thread: a Japanese name beside Chinese words).
///
/// [foldForSearch] leaves a whole text alone as soon as it holds one kana (it is Japanese to the converter, whose
/// kanji must not be rewritten on screen); for a search that keeps a Chinese word typed in the other script from
/// finding such a text. Here the kana stay and what lies between them is folded. A run without a Chinese character
/// is not sent to the converter: it would only fill the converter's small cache, which the texts on screen share.
/// While the dictionary is not loaded ([ensureSearchFolding]) only the case is folded.
String foldRunsForSearch(String text) {
  if (!ChineseDisplay.instance.isReady(ChineseDisplayMode.simplified)) {
    return text.toLowerCase();
  }
  StringBuffer? out;
  // The run being read: where it starts, and whether it holds a Chinese character.
  var start = 0;
  var han = false;
  for (var i = 0; i <= text.length; i++) {
    final c = i < text.length ? text.codeUnitAt(i) : -1;
    if (c >= 0 && !_isKana(c)) {
      han = han || _isHan(c);
      continue;
    }
    // A kana or the end: the run before it is folded, the kana kept.
    if (han) {
      (out ??= StringBuffer(text.substring(0, start).toLowerCase())).write(foldForSearch(text.substring(start, i)));
    } else {
      out?.write(text.substring(start, i).toLowerCase());
    }
    if (c >= 0) {
      out?.writeCharCode(c);
    }
    start = i + 1;
    han = false;
  }
  return out?.toString() ?? text.toLowerCase();
}

/// Load the dictionary [foldForSearch] folds the characters with; a search opened calls it without waiting (the
/// first letters typed are compared by case alone when it is not there yet). Never throws: without it the search
/// still works on the text as written.
Future<void> ensureSearchFolding() async {
  try {
    await ChineseDisplay.instance.load(ChineseDisplayMode.simplified);
  } on Object catch (_) {
    // The asset could not be read: compared as written.
  }
}

/// The words of [query], folded; empty when nothing is typed.
List<String> searchTokens(String query) => foldForSearch(query).split(_whitespace).where((e) => e.isNotEmpty).toList();

/// Whether every one of [tokens] ([searchTokens]) is in one of [fields]; each word may be in another field. True for
/// no tokens: nothing typed filters nothing.
bool matchesSearch(List<String> tokens, Iterable<String?> fields) {
  if (tokens.isEmpty) {
    return true;
  }
  final folded = [
    for (final field in fields)
      if (field != null && field.isNotEmpty) foldForSearch(field),
  ];
  return tokens.every((token) => folded.any((field) => field.contains(token)));
}
