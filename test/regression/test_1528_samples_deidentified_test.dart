// The samples and tests under `test/` are de-identified (CLAUDE.md, 隱私): no account of the local test forum, no
// uid of one, no formhash that looks real.
//
// Every text file under `test/` is read as it is, with its escapes undone (JSON `\uXXXX` and `\/`, HTML numeric
// entities, URL percent-encoding) and with its base64 runs decoded (attachment keys `aid|key|time|uid|tid`, the
// forum's `REPORTURL`). The test fails on:
// - a name of the test forum's accounts: `ag_` or `kb_` followed by letters and digits, `agperf` followed by digits,
//   in any case and in full-width letters too. The recordings name these accounts as authors, `username=` values, the
//   text of member links, @mentions, lists of moderators; there they are `Carlos`, `Chuck`, `Craig`, `Faythe`,
//   `Trudy`, `Vanna`, `Yves`, `Pal01` to `Pal25` and `Bulk01` to `Bulk25`;
// - a name of the other members the recordings named, members of the production forum and accounts of the test forum
//   whose names look real (`Nym001` to `Nym108` in the samples). They are written here as fingerprints only, looked
//   for as words, anywhere when they hold a character beyond ASCII, and where a member's name stands when they are
//   common words too;
// - an old uid of those accounts ([_oldUids]) where the value is a uid: a URL parameter (`uid=`, `touid=`, `fuid=`,
//   `authorid=` ...), `space-uid-N`, a JSON / Dart / JS key ending in `uid` (`authorid`, `lastposterid` too), a
//   property ending in `uid` checked against a value (`expect(page.uid, ...)`), an element id the templates build
//   from a uid (`friend_N_li`, `poke_N`), the report link of a space (`idtype=uid&id=N`), an avatar path built from
//   the uid, the uid field of an attachment key, the end of a `creditnotice` cookie. The uid of such an account is
//   its old uid plus 1000 (1031, 1035, 6979 ...), as in the red packet samples; 1000 and 1001 are the accounts of the
//   tests, other numbers from 1002 up the placeholder accounts of other samples;
// - in the same places, a uid of five digits or more but the made-up ones of [_madeUpUids]: the members of the
//   production forum have uids that long, and are 1401 to 1444 in the samples. The floors of
//   `test/data/render_regression` are left out: their numbers are made up already (test_234);
// - a formhash of eight hex digits where a formhash stands: `formhash=`, `'formhash': ...`, `formHash: ...`,
//   `name="formhash" value=...`, `fh: ...` of the forum's plugin scripts, `hash=` of the follow and recommend links.
//   A formhash is eight times one character: `XXXXXXXX`, and `YYYYYYYY` where a test or a recording needs a second,
//   different one (the recordings of the "s3" session, which carried a value of their own, and the tests that tell
//   two values apart); `AAAAAAAA`, `BBBBBBBB` ... where a test needs more.
//
// Kept on purpose: the element ids of the forum's @-group mention script recorded with the pages (`ag_win`,
// `ag_body` ..., [_scriptIds]), which are no member, and the hits of [_allowed].
//
// When a new recording trips this test, scrub it with the placeholders above: Alice, Bob, Carol for the accounts the
// test logs in with, the names above for those accounts, the next `Nym` number for any other member; the uids as
// above, a uid from 1002 up that no other sample uses for a member that is none of them. Only when a hit is needed on
// purpose, add it to [_allowed] with the reason: per file, rule and a piece of the line, never a whole file.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The uids of the test forum's accounts: 31 to 35, 37 to 61 (the numbered accounts), 70, 77, the 25 accounts made
/// for the member list (5979 to 6003), and 64, 83 to 85 (accounts whose names look real).
final _oldUids = <int>{
  for (var n = 31; n <= 35; n++) n,
  for (var n = 37; n <= 61; n++) n,
  64,
  70,
  77,
  83,
  84,
  85,
  for (var n = 5979; n <= 6003; n++) n,
};

/// The members the recordings name besides the test accounts: members of the production forum and accounts of the
/// test forum whose names look real. They are written here as fingerprints only ([_fingerprint]); in the samples
/// they are `Nym001` to `Nym108`.
///
/// Names of ASCII letters, digits, `_` and `-`, looked for as words ([_hasWordName]).
const _wordNames =
    '017c52c8f9867866 01dc2d605a374f66 0252200e372029fc 078cecee8a3f29fc 0dbd85268c0232b4 11c5f60bead89b9d '
    '11cb361081ac69d6 12a64363d9eb7c25 1b32199e8d0a750c 1c0d4784f41a8b7a 26bb3100564042ea 2fd6229049b2ca5e '
    '306afef3b7fcf8c1 322b8d22941b19ac 33568158212b958e 3fea8d832e8400c9 4a5699c5784e40af 4b416da8452d01b6 '
    '53a63b8ee120516c 564d069e494dde4c 612517a74679f41d 638388d6053bbbd8 746defec06642ff2 7583f57b0972fc41 '
    '7ae5e1cce21ab532 7b9a7914c605147a 7bf74d78598812ea 7d0edffac7975370 7f28c119023994e7 818c651d1214316f '
    '8bace9ea69d6d6d0 8c869d473d138b4d 90224c8cc580c6d2 971fee969487cc60 9b310f0b3c498101 9fd46f3bd38fa82d '
    'a044ad4b7653bf05 a42e7b5e2b7b80ac a4d8ab38cddffa8a a61ac22d81be4b1b a6567c099cd6de5f ac73f3c3708ffec5 '
    'b3a203a4578d8416 b607d66809e94656 bf55209148437707 c5170ce6529ec6ac c5627695a12a7e6f c5a25e5c3a2f3ca6 '
    'c756222ba9d1ef39 d0ec051db2719f6f d393aebf2dfc4bc9 d888f76fe26be23d d90062b6eeb33004 e214a01525ac8a73 '
    'e66c9fde1d126604 e99743b4364a53c6 f29cb1b3e8e6c465 f4e7b732c5ed1c68 f732add6017d4c50 fc8f50384f659c4e';

/// Names holding a character beyond ASCII, looked for anywhere ([_hasWideName]).
const _wideNames =
    '01ee3ab653330ee4 042f665acef270a4 046995c75e52228d 12ee664304a87135 20aad5555c16b23b 2bddd28fbba5a8b9 '
    '31c82fd72ad9d581 3b3d3a8dc9163d4b 4061a5edc5a9160f 54fad58daf5f34d3 589cc4f24c8fde44 5bfe24aa50d916d8 '
    '5cde7686a7930250 5e31972f865c76b5 5f058d353413a9ab 67a8a31412ede316 6de43be3a75341e1 6f59554c45e783de '
    '72c3d8d3ac5f6391 81ef1e479d81d981 82c19f70083898ce 86d5f4eb2a2dbc49 91195fcd6da14983 a6685c9c2bf2dc5e '
    'af0ba634276fa6aa c440a5a939757e93 d82c7ca0f9acadbe d9c807936da811b1 dcf73a6dd1c2139b dec0c12b67574c71 '
    'dfd7e471d91201cf e94a7d63c3b550d5 eccbd3ac8210db02 f239fe7f9db452e1 f44a209cdf100d16 f53a9442f5c42918';

/// Names that are common words or numbers too, or hold a blank: only where a member's name stands
/// ([_hasInPlaceName]).
const _inPlaceNames =
    '2c38fad7cfeda03d 4c29816526978453 5074ca663a7adf24 5aa5530a7df0cdb0 5e279c04f3a8b8ce 910950542ae38d0a '
    'abc59d58641c853e af1018716e637983 c43c39086b6702ba d55c845a9020bd20 f0459945707a2b87 f6c6efef96bfcb8d';

/// The lengths of the longest names of [_wordNames] and [_wideNames], in characters.
const _wordLength = 13;
const _wideLength = 8;

/// Element ids of the @-group mention script some recorded pages carry (`<div id="ag_win">` ...).
const _scriptIds = {
  'ag_win',
  'ag_body',
  'ag_cbox',
  'ag_mask',
  'ag_cmask',
  'ag_fg',
  'ag_q',
  'ag_tm',
  'ag_tg',
  'ag_filter',
  'ag_cyes',
  'ag_ctext',
  'ag_cno',
};

/// A name of the test forum's accounts, matched on the folded text (lower case, full-width letters as ASCII).
final _accountName = RegExp('(?<![a-z])(?:ag_[a-z0-9]+|kb_[a-z0-9]+|agperf[0-9]+)(?![a-z0-9])');

const _q = '(?:\\\\?["\'])';
const _uidKey = '(?:[A-Za-z_]*[Uu]id|authorid|authorId|lastposterid|operatorid|msgfromid|msgtoid|userId)';
const _uidParam =
    '(?:uid|touid|fuid|buid|authorid|ss_uid|bu_uid|topmuid|replyuid|fromuid|founderuid|spaceuid|lastposterid)';

/// Element ids and handle keys the forum's templates build from a uid (`<li id="friend_1035_li">`,
/// `handlekey=showmsg_1035`); the id of a comment or a post (`comment_61`) is not one.
const _idUidPrefixes =
    '(?:friend|friend_note|interaction|a_friend|a_sendpm|a_poke|poke|poke_td|a_p_r|a_p_i|addfriendhk|adduserhk'
    '|followmod|a_followmod|followbkame|fbkname|followernum|a_specialfollow|specialfollow|propokehk|afr'
    '|quickcommentform|return_qcwall|qcwall|showmsg|qclear)';

/// Places where a number is a uid; the uid is the group. One expression each: joined, they are many times slower.
final _uidContexts = <RegExp>[
  for (final pattern in [
    '(?<![A-Za-z0-9_])$_uidParam(?:=|%3D|%3d)(\\d+)(?!\\d)',
    r'(?<![A-Za-z0-9_])(?:space-)?uid-(\d+)(?!\d)',
    '(?<![A-Za-z0-9_])$_uidKey$_q?\\s*(?::|=(?!=)|=>)\\s*$_q?(\\d+)(?!\\d)',
    "(?<=\\.)$_uidKey\\s*,\\s*'?(\\d+)(?!\\d)",
    // `(UID: 1033)` of a profile page, `UID 1077` of a label, `uid 1031` in a comment.
    r'(?<![A-Za-z0-9_])(?:uid|UID|Uid)s?(?:\s*:\s*|[ \t]+|&nbsp;)(\d+)(?!\d)',
    // `currentUid: () => 1031`, `currentUid: uid ?? () => 1033`.
    r'(?<![A-Za-z0-9_])[A-Za-z_]*[Uu]id\s*(?::|=)\s*(?:[A-Za-z_]\w*\s*\?\?\s*)?\(\)\s*=>\s*(\d+)(?!\d)',
    // `ModcpMemberQuery.uid(1077)`, `avatarUrlOfUid('1032')`.
    '(?<![A-Za-z0-9_])[A-Za-z_]*[Uu]id\\(\\s*$_q?(\\d+)(?=$_q?\\s*\\))',
    // `..['uid'] = 1077`, `uid == 1077`, `containsPair('authorid', '1035')`.
    '\\[\\s*$_q$_uidKey$_q\\s*\\]\\s*=\\s*(\\d+)(?!\\d)',
    r'(?<![A-Za-z0-9_])[A-Za-z_]*[Uu]id\s*[!=]=\s*(\d+)(?!\d)',
    '$_q$_uidKey$_q\\s*,\\s*$_q?(\\d+)(?!\\d)',
    '(?<![A-Za-z0-9_])${_idUidPrefixes}_(\\d+)(?!\\d)',
    r'(?<![A-Za-z0-9_])view_poke\((\d+)(?=\))',
    r'(?<![A-Za-z0-9_])idtype=uid&(?:amp;)?id=(\d+)(?!\d)',
    // The `creditnotice` cookie: the credit changes, each closed by `D`, then the uid (`0D1D1D0D0D0D0D0D0D1031`).
    r'(?<![A-Za-z0-9])(?:[0-9a-z]*D){7,}(\d+)(?![0-9A-Za-z])',
    // `<input type="hidden" name="uid" value="1077">`, `value="1035" name="buid"`.
    'name=$_q$_uidKey$_q[^<>]{0,40}?value=$_q(\\d+)(?!\\d)',
    'value=$_q(\\d+)$_q[^<>]{0,40}?name=$_q$_uidKey$_q',
  ])
    RegExp(pattern),
];

/// The uids a test expects of a list: `expect(items.map((e) => e.authorUid), everyElement(1035))`, `[1033, 1032]`,
/// `contains('1064')`.
final _uidsExpected = RegExp(
  r"[A-Za-z_]*[Uu]id\)\s*,\s*(?:everyElement\(|\[|equals\(\[|contains\()'?(\d+(?:'?\s*,\s*'?\d+)*)",
);

/// A list of uids in a URL (`uids=1041,1042`).
final _uidList = RegExp(r'(?<![A-Za-z0-9_])uids(?:=|%3D|%3d)(\d+(?:,\d+)*)');

/// An avatar path built from a uid: `avatar/000/00/10/35_avatar_small.jpg` is the uid 1035.
final _avatarPath = RegExp(r'avatar/(\d{3})/(\d{2})/(\d{2})/(\d{2})_avatar_');

/// An attachment key as the forum encodes it in base64: `aid|key|time|uid|tid`.
final _attachmentKey = RegExp(r'^\d*\|[0-9A-Za-z]{1,8}\|\d+\|(\d+)(?:\|\d+)?$');

/// Uids of five digits or more the samples and tests use that are no member's, with why.
const _madeUpUids = {
  12345: 'a link of a test',
  99999: 'a member of a test that is no account',
  123456: 'the avatar paths of a test',
  666555: 'the avatar in the header of the recorded pages, whose links give the uid 0',
  778899: 'the account of the diagnostics bundle test',
  999282: 'the made-up member of the plugin 2.8.2 recordings',
  999999: 'a uid no member has: a member not found, a grant to nobody',
  1234567: 'the avatar paths and the image cache of tests',
  2042122: "the maintainer's account, which the support dialog links to (support_development_dialog.dart)",
  9999991: 'who shared the threads the forum index links to (`fromuid`), as many digits as the uid it stands for',
  9999992: 'as 9999991',
  9999993: 'as 9999991',
  123456789: 'an account of a test with a long name and uid',
  2147483648: 'one past the largest 32-bit number, for the parsers',
};

const _hex8 = '([0-9a-fA-F]{8})(?![0-9A-Za-z])';

/// Places where a value is a formhash; the value is the first group.
final _formhashContexts = [
  RegExp('(?<![A-Za-z0-9])_?form_?hash$_q?\\s*(?::|=|,)\\s*$_q?$_hex8', caseSensitive: false),
  RegExp('name=\\\\?["\']formhash\\\\?["\'][^>]{0,80}?value=\\\\?["\']$_hex8', caseSensitive: false),
  RegExp('value=\\\\?["\']([0-9a-fA-F]{8})\\\\?["\'][^>]{0,80}?name=\\\\?["\']formhash', caseSensitive: false),
  RegExp('(?<![A-Za-z0-9_])$_q?fh$_q?\\s*:\\s*\\\\?["\']$_hex8'),
  RegExp('(?:[?&;]|&amp;)hash=$_hex8'),
];

/// One hit that is needed, with why.
final class _Allowed {
  const _Allowed(this.path, this.rule, this.lineContains, this.reason);

  final String path;
  final String rule;
  final String lineContains;
  final String reason;
}

const _checkinHash =
    "the check-in answers test_915 builds on: the check-in takes the plugin's form hash only when it is eight "
    'lowercase hex digits (do_checkin.dart)';

const _allowed = <_Allowed>[
  _Allowed(
    'test/regression/test_205_more_pages_json_mode_test.dart',
    'real-looking formhash',
    'a1b2c3d4',
    "the check-in takes the plugin's form hash only when it is eight lowercase hex digits (do_checkin.dart), and the "
        'tests compare it with the one of the check-in page',
  ),
  _Allowed(
    'test/regression/test_205_more_pages_json_mode_test.dart',
    'real-looking formhash',
    '0f0e0d0c',
    'a second form hash of the check-in answer, of eight lowercase hex digits for the same reason',
  ),
  _Allowed(
    'test/regression/test_221_write_result_api_test.dart',
    'real-looking formhash',
    "'f1f2f3f4'",
    "the check-in takes the plugin's form hash only when it is eight lowercase hex digits (do_checkin.dart)",
  ),
  _Allowed(
    'test/data/tsdmapp/write_by_key/checkin_after.json',
    'real-looking formhash',
    '"f1f2f3f4"',
    _checkinHash,
  ),
  _Allowed(
    'test/data/tsdmapp/write_by_key/checkin_post.json',
    'real-looking formhash',
    '"f1f2f3f4"',
    _checkinHash,
  ),
  _Allowed(
    'test/data/tsdmapp/write_by_key/checkin_post_again.json',
    'real-looking formhash',
    '"f1f2f3f4"',
    _checkinHash,
  ),
];

final class _Finding {
  _Finding(this.path, this.line, this.rule, this.how, this.text);

  final String path;
  final int line;
  final String rule;
  final String how;
  final String text;

  @override
  String toString() {
    final snippet = text.length > 160 ? '${text.substring(0, 160)}...' : text;
    return '$path:$line $rule ($how): ${snippet.trim()}';
  }
}

final _percentRun = RegExp('(?:%[0-9A-Fa-f]{2})+');
final _unicodeEscape = RegExp(r'\\u([0-9A-Fa-f]{4})');
final _decimalEntity = RegExp('&#([0-9]{1,7});');
final _hexEntity = RegExp('&#[xX]([0-9A-Fa-f]{1,6});');
final _base64Run = RegExp('[A-Za-z0-9+/_-]{16,}={0,2}');

String _charOrSelf(int code, String self) => code <= 0x10FFFF ? String.fromCharCode(code) : self;

/// Undoes the escapes samples come with: JSON (`\/`, `\uXXXX`), HTML numeric entities, URL percent-encoding.
String _unescape(String s) {
  var ret = s.replaceAll(r'\/', '/');
  ret = ret.replaceAllMapped(_unicodeEscape, (m) => String.fromCharCode(int.parse(m[1]!, radix: 16)));
  ret = ret.replaceAllMapped(_decimalEntity, (m) => _charOrSelf(int.parse(m[1]!), m[0]!));
  ret = ret.replaceAllMapped(_hexEntity, (m) => _charOrSelf(int.parse(m[1]!, radix: 16), m[0]!));
  return ret.replaceAllMapped(_percentRun, (m) {
    final bytes = [for (var i = 1; i < m[0]!.length; i += 3) int.parse(m[0]!.substring(i, i + 2), radix: 16)];
    return utf8.decode(bytes, allowMalformed: true);
  });
}

/// Text a base64 run stands for, or null when it is not base64 of UTF-8 text.
String? _decodeBase64(String run) {
  var s = run.replaceAll('-', '+').replaceAll('_', '/').replaceAll('=', '');
  s = s.padRight((s.length + 3) ~/ 4 * 4, '=');
  try {
    final text = utf8.decode(base64.decode(s));
    return text.runes.every((r) => r >= 0x20 && r != 0x7F) ? text : null;
  } on FormatException {
    return null;
  }
}

/// [text] as names are compared: escapes that end in a letter (`\n`) as a blank, full-width ASCII as ASCII, lower
/// case.
String _folded(String text) {
  final buffer = StringBuffer();
  for (final rune in text.replaceAll(RegExp(r'\\[nrtbf]'), ' ').runes) {
    buffer.writeCharCode(rune >= 0xFF01 && rune <= 0xFF5E ? rune - 0xFEE0 : rune);
  }
  return buffer.toString().toLowerCase();
}

int? _uidOf(Match m) {
  for (var i = 1; i <= m.groupCount; i++) {
    if (m[i] != null) {
      return int.tryParse(m[i]!);
    }
  }
  return null;
}

const _basisA = 0x811C9DC5;
const _basisB = 0x050C5D1F;

int _step(int h, int byte) => ((h ^ byte) * 0x01000193) & 0xFFFFFFFF;

/// [h] after the UTF-8 bytes of [rune].
int _withRune(int h, int rune) {
  if (rune < 0x80) {
    return _step(h, rune);
  }
  if (rune < 0x800) {
    return _step(_step(h, 0xC0 | rune >> 6), 0x80 | rune & 0x3F);
  }
  if (rune < 0x10000) {
    return _step(_step(_step(h, 0xE0 | rune >> 12), 0x80 | rune >> 6 & 0x3F), 0x80 | rune & 0x3F);
  }
  final high = _step(_step(h, 0xF0 | rune >> 18), 0x80 | rune >> 12 & 0x3F);
  return _step(_step(high, 0x80 | rune >> 6 & 0x3F), 0x80 | rune & 0x3F);
}

/// The fingerprint of a folded name ([_folded]): two 32-bit FNV-1a of its UTF-8 bytes, as one number. A fingerprint
/// keeps a name from being read here; it does not hide a short name from someone who tries every spelling.
int _fingerprint(Iterable<int> runes) {
  var a = _basisA;
  var b = _basisB;
  for (final rune in runes) {
    a = _withRune(a, rune);
    b = _withRune(b, rune);
  }
  return a << 32 | b;
}

/// Fingerprints written as 16 hex digits each, separated by blanks.
Set<int> _keysOf(String fingerprints) => {
  for (final hex in fingerprints.split(' '))
    int.parse(hex.substring(0, 8), radix: 16) << 32 | int.parse(hex.substring(8), radix: 16),
};

final Set<int> _wordKeys = _keysOf(_wordNames);
final Set<int> _wideKeys = _keysOf(_wideNames);
final Set<int> _inPlaceKeys = _keysOf(_inPlaceNames);

final _word = RegExp('[a-z0-9_-]{2,}');

bool _isLetter(int c) => c >= 0x61 && c <= 0x7A;

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

bool _isJoiner(int c) => c == 0x5F || c == 0x2D;

/// Whether folded text names one of [keys] as a word: a whole word, or the part of one that follows a joiner or a
/// digit (`x_name`, `nc650591name`) and ends the word or comes before a joiner (`name_2`).
bool _hasWordName(String folded, Set<int> keys) {
  for (final m in _word.allMatches(folded)) {
    final word = m[0]!.codeUnits;
    final starts = [0];
    final ends = <int>[];
    for (var k = 1; k < word.length; k++) {
      if (_isJoiner(word[k - 1]) || (_isDigit(word[k - 1]) && _isLetter(word[k]))) {
        starts.add(k);
      }
      if (_isJoiner(word[k])) {
        ends.add(k);
      }
    }
    ends.add(word.length);
    for (final start in starts) {
      for (final end in ends) {
        final length = end - start;
        if (length >= 2 && length <= _wordLength && keys.contains(_fingerprint(word.sublist(start, end)))) {
          return true;
        }
      }
    }
  }
  return false;
}

/// Whether folded text holds one of [keys] anywhere: every run of at most [_wideLength] characters that holds a
/// character beyond ASCII is looked up.
bool _hasWideName(String folded, Set<int> keys) {
  if (!folded.codeUnits.any((c) => c > 0x7F)) {
    return false;
  }
  final runes = folded.runes.toList();
  // The index of the first character beyond ASCII at or after each index.
  final next = List<int>.filled(runes.length + 1, runes.length + _wideLength);
  for (var i = runes.length - 1; i >= 0; i--) {
    next[i] = runes[i] > 0x7F ? i : next[i + 1];
  }
  for (var i = 0; i < runes.length; i++) {
    if (next[i] - i >= _wideLength) {
      continue;
    }
    var a = _basisA;
    var b = _basisB;
    for (var j = i; j < runes.length && j < i + _wideLength; j++) {
      a = _withRune(a, runes[j]);
      b = _withRune(b, runes[j]);
      if (j >= next[i] && keys.contains(a << 32 | b)) {
        return true;
      }
    }
  }
  return false;
}

const _nameKeys = '(?:author|username|lastposter|tousername|msgfrom|operator|name)';

/// Where a member's name stands in folded text, the name being the group: a `username=` value, the text of a link,
/// a JSON or Dart name field, an @mention.
final _nameSpots = [
  RegExp(r'username(?:=|%3d)([^&\x22\x27\\\s<#]{1,40})'),
  RegExp(r'>([^<>]{1,40})(?:\s*<[^<>]{0,40}>)*\s*<\\?/a>'),
  RegExp('\\\\?"$_nameKeys\\\\?"\\s*:\\s*\\\\?"([^"\\\\]{1,40})\\\\?"'),
  RegExp("'$_nameKeys'\\s*:\\s*'([^']{1,40})'"),
  RegExp(r'@([^\s<,，。:：)）\]\x22\x27\\]{1,40})'),
];

/// A JSON list of moderators; its names are the quoted values.
final _moderatorList = RegExp(r'\\?"moderators\\?"\s*:\s*\[([^\]]*)\]');
final _quoted = RegExp(r'\\?"([^"\\]{1,40})\\?"');

/// Whether folded text names one of [keys] where a member's name stands.
bool _hasInPlaceName(String folded, Set<int> keys) {
  bool known(String name) => keys.contains(_fingerprint(name.trim().runes));
  return _nameSpots.any((spot) => spot.allMatches(folded).any((m) => known(m[1]!))) ||
      _moderatorList.allMatches(folded).any((m) => _quoted.allMatches(m[1]!).any((q) => known(q[1]!)));
}

/// Whether [uid] can be a member's of the production forum: five digits or more, and not made up.
bool _isMemberUid(int? uid) => uid != null && uid >= 10000 && !_madeUpUids.containsKey(uid);

/// The rules [text] breaks; the uids of members only when [memberUids].
Iterable<String> _rulesHit(String text, {required bool memberUids}) sync* {
  final folded = _folded(text);
  if (_accountName.allMatches(folded).any((m) => !_scriptIds.contains(m[0]))) {
    yield 'test account name';
  }
  if (_hasWordName(folded, _wordKeys) || _hasWideName(folded, _wideKeys) || _hasInPlaceName(folded, _inPlaceKeys)) {
    yield 'member name';
  }
  final avatarUids = _avatarPath.allMatches(text).map((m) => int.parse(m[1]! + m[2]! + m[3]! + m[4]!));
  final listedUids = _uidList.allMatches(text).expand((m) => m[1]!.split(',').map(int.parse));
  final expectedUids = _uidsExpected.allMatches(text).expand((m) => m[1]!.split(RegExp(r'\D+')).map(int.parse));
  final contextUids = _uidContexts.expand((c) => c.allMatches(text)).map(_uidOf);
  final uids = [...contextUids, ...avatarUids, ...listedUids, ...expectedUids];
  if (uids.any(_oldUids.contains)) {
    yield 'test account uid';
  }
  if (memberUids && uids.any(_isMemberUid)) {
    yield 'member uid';
  }
  for (final context in _formhashContexts) {
    if (context.allMatches(text).any((m) => m[1]!.split('').toSet().length > 1)) {
      yield 'real-looking formhash';
      break;
    }
  }
}

List<_Finding> _scanFile(String path, String content) {
  final memberUids = !path.startsWith('test/data/render_regression/');
  final findings = <_Finding>[];
  final lines = const LineSplitter().convert(content);
  for (var i = 0; i < lines.length; i++) {
    final raw = lines[i];
    final hit = <String>{};
    void add(String rule, String how) {
      if (hit.add(rule)) {
        findings.add(_Finding(path, i + 1, rule, how, raw));
      }
    }

    for (final rule in _rulesHit(raw, memberUids: memberUids)) {
      add(rule, 'plain');
    }
    final unescaped = _unescape(raw);
    if (unescaped != raw) {
      for (final rule in _rulesHit(unescaped, memberUids: memberUids)) {
        add(rule, 'escaped');
      }
    }
    for (final m in _base64Run.allMatches(unescaped)) {
      final decoded = _decodeBase64(m[0]!);
      if (decoded == null) {
        continue;
      }
      final key = _attachmentKey.firstMatch(decoded);
      final keyUid = key == null ? null : int.parse(key[1]!);
      if (_oldUids.contains(keyUid)) {
        add('test account uid', 'base64 attachment key');
      }
      if (memberUids && _isMemberUid(keyUid)) {
        add('member uid', 'base64 attachment key');
      }
      for (final rule in _rulesHit(_unescape(decoded), memberUids: memberUids)) {
        add(rule, 'base64');
      }
    }
  }
  return findings;
}

const _binaryExtensions = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.avif', '.bmp', '.ico', '.sqlite', '.db', '.zip'};

/// Every text file under `test/`, untracked ones included; the drift migration files `Makefile.dart` writes are
/// skipped (git ignores them).
List<File> _testFiles() {
  final files = <File>[];
  for (final entity in Directory('test').listSync(recursive: true, followLinks: false)) {
    if (entity is! File) {
      continue;
    }
    final path = entity.path.replaceAll(r'\', '/');
    if (path.startsWith('test/data/generated_migrations/')) {
      continue;
    }
    final dot = path.lastIndexOf('.');
    if (dot >= 0 && _binaryExtensions.contains(path.substring(dot).toLowerCase())) {
      continue;
    }
    files.add(entity);
  }
  files.sort((a, b) => a.path.compareTo(b.path));
  return files;
}

void main() {
  group('helpers', () {
    String hits(String text) => _scanFile('x', text).map((f) => '${f.rule}|${f.how}').join(',');

    test('the names of the test accounts, in any spelling, but not the script ids', () {
      expect(hits('"author":"ag_${'qz7'}"'), 'test account name|plain');
      expect(hits('<a href="x">AG_${'ZED'}</a>'), 'test account name|plain');
      expect(
        hits(
          '"text":"NC650591ag_'
          r'qz7\nag_'
          'zed"',
        ),
        'test account name|plain',
      );
      expect(hits('username=${String.fromCharCodes([0xFF41, 0xFF47])}_q09'), 'test account name|plain');
      expect(hits('newest: agp${'erf'}9'), 'test account name|plain');
      expect(
        hits(
          r'"\u0040kb_'
          'qz"',
        ),
        'test account name|plain',
      );
      expect(hits('<div id="ag_win"><select id="ag_fg">'), isEmpty);
      expect(hits('flag_qz7, tag_zed, Trudy, Pal01'), isEmpty);
    });

    test('an old uid where it is a uid, and only there', () {
      expect(hits('home.php?mod=space&amp;uid=${30 + 5}&do=profile'), 'test account uid|plain');
      expect(hits('"authorid":${30 + 1},"author":"Carlos"'), 'test account uid|plain');
      expect(
        hits(
          r'\"uid\":\"'
          '${30 + 3}'
          r'\"',
        ),
        'test account uid|plain',
      );
      expect(hits('viewerUid: ${30 + 2},'), 'test account uid|plain');
      expect(hits('expect(page.servedUid, ${30 + 5});'), 'test account uid|plain');
      expect(hits('space-uid-${70 + 7}.html'), 'test account uid|plain');
      expect(hits('<img src="avatar/000/00/00/${30 + 5}_avatar_small.jpg">'), 'test account uid|plain');
      expect(hits('grantlookup&uids=${40 + 4},999'), 'test account uid|plain');
      final key = base64.encode(utf8.encode('36|XXXXXXXX|1700000000|${30 + 5}|9199072'));
      expect(hits('forum.php?mod=attachment&aid=$key'), 'test account uid|base64 attachment key');
      expect(hits('<span class="xw0">(UID: ${30 + 3})</span>'), 'test account uid|plain');
      expect(hits("expect(inMenu('UID ${70 + 7}'), findsOneWidget);"), 'test account uid|plain');
      expect(hits('/// served to uid ${30 + 5}, whose first floor'), 'test account uid|plain');
      expect(hits('currentUid: () => ${30 + 1},'), 'test account uid|plain');
      expect(hits('currentUid: uid ?? () => ${30 + 3},'), 'test account uid|plain');
      expect(hits('lookupMember(const ModcpMemberQuery.uid(${70 + 7}))'), 'test account uid|plain');
      expect(hits("v4Json('task_view.json')..['uid'] = ${70 + 7}"), 'test account uid|plain');
      expect(hits("'username': uid == ${70 + 7} ? '' : 'Trudy'"), 'test account uid|plain');
      expect(hits("containsPair('authorid', '${30 + 5}')"), 'test account uid|plain');
      expect(hits('expect(given.entries.first.userId, ${30 + 3});'), 'test account uid|plain');
      expect(hits('expect(items.map((e) => e.authorUid), everyElement(${30 + 5}));'), 'test account uid|plain');
      expect(hits('expect(log.records.map((e) => e.operatorUid), [1033, ${30 + 2}]);'), 'test account uid|plain');
      expect(hits("expect(page.items.map((e) => e.uid), contains('${60 + 4}'));"), 'test account uid|plain');
      expect(hits('<li id="friend_${30 + 1}_li">, view_poke(${30 + 5})'), 'test account uid|plain');
      expect(hits('ac=pm&amp;op=showmsg&amp;handlekey=showmsg_${30 + 5}'), 'test account uid|plain');
      expect(hits('ac=common&amp;op=report&amp;idtype=uid&amp;id=${30 + 1}'), 'test account uid|plain');
      expect(hits('<input type="hidden" name="uid" value="${70 + 7}" />'), 'test account uid|plain');
      expect(hits('<input type="radio" name="authorid" id="authorid1" value="${30 + 5}"'), 'test account uid|plain');
      expect(hits('<input type="hidden" value="${30 + 5}" name="buid" />'), 'test account uid|plain');
      expect(hits("fromCreditNotice('0D1D1D0D0D0D0D0D0D${30 + 1}')"), 'test account uid|plain');
      expect(hits('tid=35&pid=35&fid=35, "views":35, store.save(_uid, 42, x)'), isEmpty);
      expect(hits('<input name="paid" value="35" /><input name="uid" /><input name="tid" value="35" />'), isEmpty);
      expect(hits('<li id="comment_61_li">, handlekey=delcommenthk_61, aimg_31, mc_medal40'), isEmpty);
      expect(hits('op=report&amp;idtype=comment&amp;id=61&amp;handlekey=reportcommenthk_61'), isEmpty);
      expect(hits('schema 55, the recycle bins (45), uids: [36], _attachmentUrl(31)'), isEmpty);
      expect(hits('home.php?mod=space&uid=1035, "authorid":1031, avatar/000/00/10/35_avatar_small.jpg'), isEmpty);
    });

    test('the names of other members, kept as fingerprints: as words, anywhere, or where a name stands', () {
      // The fingerprints of the Python scrub script, an ASCII name and one beyond ASCII.
      expect(_fingerprint('alice'.runes), 0x872213e7 << 32 | 0x00063049);
      expect(_fingerprint('假名'.runes), 0xe28b2ff4 << 32 | 0x759898fa);
      // Made-up names stand for the real ones here.
      final word = {_fingerprint('zq-fake'.runes)};
      expect(_hasWordName(_folded('by ZQ-Fake, '), word), isTrue);
      expect(_hasWordName(_folded('NC650591zq-fake_2'), word), isTrue);
      expect(_hasWordName(_folded(r'"text":"\nzq-fake"'), word), isTrue);
      expect(_hasWordName(_folded('xzq-fake, zq-faker, zq-fake2'), word), isFalse);
      final wide = {_fingerprint('假名'.runes)};
      expect(_hasWideName(_folded('回复假名的帖子'), wide), isTrue);
      expect(_hasWideName(_folded('假的名字'), wide), isFalse);
      final inPlace = {_fingerprint('dream'.runes)};
      for (final spot in [
        'home.php?mod=space&username=Dream&x=1',
        '<a href="space-uid-1001.html"><b>Dream</b></a>',
        '"author":"Dream"',
        r'\"username\":\"Dream\"',
        "'lastposter': 'Dream'",
        '@Dream 你好',
        '"moderators":["Bob","Dream"]',
      ]) {
        expect(_hasInPlaceName(_folded(spot), inPlace), isTrue, reason: spot);
      }
      expect(_hasInPlaceName(_folded('a dream of <a href="x">Bob</a>, "title":"Dream"'), inPlace), isFalse);
    });

    test('a uid of five digits or more where it is a uid, but the made-up ones', () {
      expect(hits('home.php?mod=space&uid=${54000 + 321}'), 'member uid|plain');
      expect(hits('"authorid":"${54000 + 321}","author":"Nym001"'), 'member uid|plain');
      expect(hits('<img src="avatar/000/05/43/${'21'}_avatar_small.jpg">'), 'member uid|plain');
      expect(hits("const cookie = '0D1D1D0D0D0D0D0D0D${54000 + 321}';"), 'member uid|plain');
      final key = base64.encode(utf8.encode('36|XXXXXXXX|1700000000|${54000 + 321}|9199072'));
      expect(hits('forum.php?mod=attachment&aid=$key'), 'member uid|base64 attachment key');
      expect(hits('space-uid-1401.html, fromuid=9999991, "uid": 2042122, tid=${54000 + 321}'), isEmpty);
      expect(_scanFile('test/data/render_regression/floors/c001.html', 'space-uid-${54000 + 321}.html'), isEmpty);
    });

    test('a formhash that looks real, where a formhash stands', () {
      expect(hits('<input type="hidden" name="formhash" value="${'1a2b'}3c4d" />'), 'real-looking formhash|plain');
      expect(hits("{'formhash': '${'9f8e'}7d6c'}"), 'real-looking formhash|plain');
      expect(hits("var HB={fh:'${'0a1b'}2c3d'};"), 'real-looking formhash|plain');
      expect(hits('ac=follow&amp;op=add&amp;hash=${'5e6f'}7a8b&amp;fuid=1031'), 'real-looking formhash|plain');
      expect(hits('formhash=XXXXXXXX, "formhash":"YYYYYYYY", formHash: AAAAAAAA'), isEmpty);
      expect(hits('https://pan.example.com/s/${'abcd'}1234, "hash": "${'a1b2'}c3d4e5f6a7b8"'), isEmpty);
    });
  });

  test('no name or uid of a test account or a member, no real-looking formhash under test/', () {
    final findings = <_Finding>[];
    for (final file in _testFiles()) {
      final String content;
      try {
        content = file.readAsStringSync();
      } on FileSystemException {
        continue; // not UTF-8 text
      }
      findings.addAll(_scanFile(file.path.replaceAll(r'\', '/'), content));
    }

    final used = <_Allowed>{};
    final left = <_Finding>[];
    for (final f in findings) {
      final allowed = _allowed.where((a) => a.path == f.path && a.rule == f.rule && f.text.contains(a.lineContains));
      if (allowed.isEmpty) {
        left.add(f);
      } else {
        used.addAll(allowed);
      }
    }
    expect(left, isEmpty, reason: 'De-identify these (see the head of this file):\n${left.join('\n')}');
    expect(
      _allowed.where((a) => !used.contains(a)).map((a) => '${a.path} ${a.rule} "${a.lineContains}"'),
      isEmpty,
      reason: 'allow-list entries that match nothing any more; remove them',
    );
  });
}
