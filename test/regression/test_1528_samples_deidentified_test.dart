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
// - an old uid of those accounts ([_oldUids]) where the value is a uid: a URL parameter (`uid=`, `touid=`, `fuid=`,
//   `authorid=` ...), `space-uid-N`, a JSON / Dart / JS key ending in `uid` (`authorid`, `lastposterid` too), a
//   property ending in `uid` checked against a value (`expect(page.uid, ...)`), an element id the templates build
//   from a uid (`friend_N_li`, `poke_N`), the report link of a space (`idtype=uid&id=N`), an avatar path built from
//   the uid, the uid field of an attachment key. The uid of such an account is its old uid plus 1000 (1031, 1035,
//   6979 ...), as in the red packet samples; 1000 and 1001 are the accounts of the tests, other numbers from 1002 up
//   the placeholder accounts of other samples;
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
// test logs in with, the names above for those accounts, other placeholder names for the rest; the uids as above, a
// uid from 1002 up that no other sample uses for a member that is none of them. Only when a hit is needed on purpose,
// add it to [_allowed] with the reason: per file, rule and a piece of the line, never a whole file.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The uids of the test forum's accounts: 31 to 35, 37 to 61 (the numbered accounts), 70, 77, and the 25 accounts
/// made for the member list (5979 to 6003).
final _oldUids = <int>{
  for (var n = 31; n <= 35; n++) n,
  for (var n = 37; n <= 61; n++) n,
  70,
  77,
  for (var n = 5979; n <= 6003; n++) n,
};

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
    // `<input type="hidden" name="uid" value="1077">`, `value="1035" name="buid"`.
    'name=$_q$_uidKey$_q[^<>]{0,40}?value=$_q(\\d+)(?!\\d)',
    'value=$_q(\\d+)$_q[^<>]{0,40}?name=$_q$_uidKey$_q',
  ])
    RegExp(pattern),
];

/// The uids a test expects of a list: `expect(items.map((e) => e.authorUid), everyElement(1035))`, `[1033, 1032]`.
final _uidsExpected = RegExp(
  r'[A-Za-z_]*[Uu]id\)\s*,\s*(?:everyElement\(|\[|equals\(\[|contains\()(\d+(?:\s*,\s*\d+)*)',
);

/// A list of uids in a URL (`uids=1041,1042`).
final _uidList = RegExp(r'(?<![A-Za-z0-9_])uids(?:=|%3D|%3d)(\d+(?:,\d+)*)');

/// An avatar path built from a uid: `avatar/000/00/10/35_avatar_small.jpg` is the uid 1035.
final _avatarPath = RegExp(r'avatar/(\d{3})/(\d{2})/(\d{2})/(\d{2})_avatar_');

/// An attachment key as the forum encodes it in base64: `aid|key|time|uid|tid`.
final _attachmentKey = RegExp(r'^\d*\|[0-9A-Za-z]{1,8}\|\d+\|(\d+)(?:\|\d+)?$');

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

/// The rules [text] breaks.
Iterable<String> _rulesHit(String text) sync* {
  if (_accountName.allMatches(_folded(text)).any((m) => !_scriptIds.contains(m[0]))) {
    yield 'test account name';
  }
  final avatarUids = _avatarPath.allMatches(text).map((m) => int.parse(m[1]! + m[2]! + m[3]! + m[4]!));
  final listedUids = _uidList.allMatches(text).expand((m) => m[1]!.split(',').map(int.parse));
  final expectedUids = _uidsExpected.allMatches(text).expand((m) => m[1]!.split(RegExp(r'\D+')).map(int.parse));
  final contextUids = _uidContexts.expand((c) => c.allMatches(text)).map(_uidOf);
  final uids = [...contextUids, ...avatarUids, ...listedUids, ...expectedUids];
  if (uids.any(_oldUids.contains)) {
    yield 'test account uid';
  }
  for (final context in _formhashContexts) {
    if (context.allMatches(text).any((m) => m[1]!.split('').toSet().length > 1)) {
      yield 'real-looking formhash';
      break;
    }
  }
}

List<_Finding> _scanFile(String path, String content) {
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

    for (final rule in _rulesHit(raw)) {
      add(rule, 'plain');
    }
    final unescaped = _unescape(raw);
    if (unescaped != raw) {
      for (final rule in _rulesHit(unescaped)) {
        add(rule, 'escaped');
      }
    }
    for (final m in _base64Run.allMatches(unescaped)) {
      final decoded = _decodeBase64(m[0]!);
      if (decoded == null) {
        continue;
      }
      final key = _attachmentKey.firstMatch(decoded);
      if (key != null && _oldUids.contains(int.parse(key[1]!))) {
        add('test account uid', 'base64 attachment key');
      }
      for (final rule in _rulesHit(_unescape(decoded))) {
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
      expect(hits('<li id="friend_${30 + 1}_li">, view_poke(${30 + 5})'), 'test account uid|plain');
      expect(hits('ac=pm&amp;op=showmsg&amp;handlekey=showmsg_${30 + 5}'), 'test account uid|plain');
      expect(hits('ac=common&amp;op=report&amp;idtype=uid&amp;id=${30 + 1}'), 'test account uid|plain');
      expect(hits('<input type="hidden" name="uid" value="${70 + 7}" />'), 'test account uid|plain');
      expect(hits('<input type="radio" name="authorid" id="authorid1" value="${30 + 5}"'), 'test account uid|plain');
      expect(hits('<input type="hidden" value="${30 + 5}" name="buid" />'), 'test account uid|plain');
      expect(hits('tid=35&pid=35&fid=35, "views":35, store.save(_uid, 42, x)'), isEmpty);
      expect(hits('<input name="paid" value="35" /><input name="uid" /><input name="tid" value="35" />'), isEmpty);
      expect(hits('<li id="comment_61_li">, handlekey=delcommenthk_61, aimg_31, mc_medal40'), isEmpty);
      expect(hits('op=report&amp;idtype=comment&amp;id=61&amp;handlekey=reportcommenthk_61'), isEmpty);
      expect(hits('schema 55, the recycle bins (45), uids: [36], _attachmentUrl(31)'), isEmpty);
      expect(hits('home.php?mod=space&uid=1035, "authorid":1031, avatar/000/00/10/35_avatar_small.jpg'), isEmpty);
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

  test('no test account name, test account uid or real-looking formhash under test/', () {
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
