/// Redaction of secrets in log text: the one place every log channel of the app goes through.
///
/// Logs (in-app viewer, log files, exported logs, console) must never carry session cookies, passwords, security
/// answers, captcha answers, `formhash` values, the forum's admin token, the device id of the app API, WebDAV
/// credentials, email addresses, the contents of private forms (replies, messages, notes) or who other members are
/// (their names and uids in urls and printed models, the uid in the path of an avatar, the row of a statement SQLite
/// refused): logs go into bug reports. Every log line passes
/// through [redactSensitive] before it is stored or written (`RedactingTalker`, `RedactingLogObserver`); a log text
/// written before (an older version of the app, a file of a previous run) goes through [redactLogText] before it is
/// shown or exported.
///
/// The value is replaced, the name stays: a line still tells the method, the path, the action, the status, the timing
/// and which fields were sent. The patterns cover the shapes those values take in this app:
///
/// * HTTP headers, as header lines (`Cookie: …`) or as entries of a printed headers map (`{cookie: [...], …}`);
/// * url query strings and url-encoded form bodies (`formhash=…&password=…`);
/// * Dart map dumps and JSON (`{password: …}`, `"token":"…"`, escaped quotes included);
/// * Discuz! html form inputs (`<input name="formhash" value="…">`, in either attribute order);
/// * credentials in a url (`https://user:pass@host/`), `Basic`/`Bearer` tokens anywhere, email addresses;
/// * the uid in the path of a forum avatar (`data/avatar/000/00/10/01_avatar_middle.jpg`);
/// * the uids of several members in one value (`uids=1000,1001`), the uid a window's handle ends in
///   (`handlekey=showmsg_1001`), the uid or name in the short address of a profile (`space-uid-1001.html`), and the
///   fields of members in an url-encoded url (`%26touid%3D1001`);
/// * the parameters `SqliteException` prints after the statement it refused (`Causing statement: …, parameters: …`).
///
/// Field names are matched conservatively: besides the known names (`authorid`, `noticeauthor`, …) and any name ending
/// in `uid`, `uids`, `username`, `usernames`, `uname` or `unames`, any name containing `pass`, `pwd`, `token`,
/// `secret`, `auth` (not `author…`), `cookie`, `hash`, `answer`, `seccode`, `secverify`, `saltkey`, `email` or
/// `clearance` (the cookie of the site in front of the forum, `cf_clearance`) is a secret ([sensitiveNamePattern]).
library;

import 'package:flutter/foundation.dart' show visibleForTesting;

/// What a redacted value is replaced with.
const redactionMask = '<redacted>';

/// Pieces of a field name that make it a secret, wherever they appear in the name (`newpassword2`, `secanswer`,
/// `answernew`, `x-csrf-token`, `seccodehash`, `emailnew`, …). Words that only look alike are left out: `author…`
/// (`author` alone is a word of prose; `authorid` is one of [_secretNameWords]), `passed`, `answered`.
const _secretNameParts =
    r'pass(?!ed\b|es\b|ing\b)|pwd|token|secret|auth(?!or)|cookie|hash|answer(?!ed\b|s\b)|seccode|secverify|'
    'saltkey|email|clearance';

/// Whole field names that are secrets (or tell who a member is), alone or behind a Discuz! cookie prefix
/// (`Ystv_2132_sid`), in any letter case: the session ids, the activity stamp, the security question picked; the
/// forum's `authorid` (a thread read as one member's floors) and `noticeauthor` (the author of the floor a reply
/// quotes, encrypted by the forum: a field of the reply form). Not the word `session` alone: log lines say "a previous
/// account or session: GET /forum.php". The `aid` of an attachment's download address is a token
/// (`base64(aid|key|time|uid|tid)`, see `attachment_protocol.dart`) that downloads the attachment as the account for an
/// hour.
const _secretNameWords = r'sid|authorid|noticeauthor|aid|ulastactivity|questionid\w*|session_?id|phpsessid';

/// Field names that tell who a member is by how they end: any name ending in `uid`, `username` or `uname`, or the
/// plural of one, in any letter case, whatever comes before (the forum's `uid`, `touid`, `fromuid`, `username`,
/// `tousername`, the `srchuname` of a search by author, and the `uids` and `usernames` of several members at once,
/// which the lookup of the admin tools sends together; the app's `viewerUid`, `authorUid`, `peerUid`, `peer_uid`,
/// `peerUsername`; a cookie's `Ystv_2132_uid`), so a model or a field added later is covered without its name listed
/// here. A list of uids in one value is [_uidListRe]'s. Not a flag of whether there is one (`hasUid`,
/// `hasPeerUsername`): its value tells what is missing, not who. A GUID or a UUID (`guid`, `uuid`) ends so too and is
/// masked as well, which costs a log nothing; `tid`, `pid`, `fid` and the `aid` of [_secretNameWords] are other names.
const _memberNameEnds = r'(?!has)[\w-]*?(?:uids?|usernames?|unames?)';

/// A field name that is a secret, see [_secretNameParts], [_secretNameWords] and [_memberNameEnds]. Exposed for tests.
const sensitiveNamePattern =
    '(?:[\\w-]*?(?:$_secretNameParts)[\\w-]*|(?:[\\w-]*_)?(?:$_secretNameWords)|$_memberNameEnds)';

/// Names of private form fields whose value is user content: replies, messages, notes, signatures.
///
/// Only matched as a form field (`message=`) or a map / JSON entry, never as a word of prose ("chat message: …").
/// `mirror_url` and `mirror_note` are the download link and the extraction code of an exchanged thread's mirror (the
/// exchange plugin's form): they open the paid content. `noticetrimstr` and `noticeauthormsg` are the fields of the
/// reply form that quote the floor replied to and an excerpt of it: another member's name and words.
const _contentNames =
    'message|pmmessage|subject|description|comment|note|sightml|signature|mirror_url|mirror_note|noticetrimstr|'
    'noticeauthormsg';

/// Form fields whose value is user content only when they are fields of a form (`?data=`, `&text=`, a form body at the
/// start of a line or after a space): the document of the cross-device sync, the text of a draft. As map keys these names are too common to be told apart.
const _formContentNames = 'data|text|content';

/// A JSON / Dart string value in double quotes, escaped quotes included.
///
/// Unrolled (plain characters, then each escape followed by plain characters), not a loop over a choice of a character
/// or an escape: in an AOT build the regexp engine keeps a backtracking entry for every turn of such a loop, and a value
/// of 50,000 characters (a post in a printed map, the document of the cross-device sync) overflowed its stack. A turn
/// is now an escape; a value of tens of thousands of them is left to the fallback of [redactSensitive].
const _doubleQuoted = r'"[^"\\\r\n]*(?:\\.[^"\\\r\n]*)*"';

/// A JSON / Dart string value, escaped quotes included: [_doubleQuoted], or the same in single quotes.
const _quoted =
    '$_doubleQuoted|'
    r"'[^'\\\r\n]*(?:\\.[^'\\\r\n]*)*'";

/// Where a map / JSON key begins: the start of a line, after `{`, `[`, `(` or `,`, and the spaces after it (in the
/// match, not in the look-behind: a run of spaces is then scanned once, not from every position).
const _keyContext = r'(?<=^|[\r\n{\[(,])[ \t]*';

/// The unquoted value of a map / JSON entry: up to the next `key:`, the end of the map or the end of the line, so a
/// value with spaces or commas in it is redacted whole. Unrolled as [_doubleQuoted] is: a turn of its loop is a comma or
/// a semicolon no key follows, not each character.
const _mapValue = r'''[^,;}\]\r\n]*(?:(?![,;]\s*["']?[\w-]+["']?\s*[:=])[,;][^,;}\]\r\n]*)*''';

/// Header names whose whole value is a secret: cookies, authorization, the forum's app API headers (`X-Tsdmapp-Admin`
/// carries the admin token, `X-Tsdmapp-Device` the device id), CSRF and API keys.
const _headerNames = r'cookie|set-cookie|authorization|proxy-authorization|x-csrf-token|x-api-key|x-tsdmapp-[\w-]+';

/// What ends the value of a header ([_headerRe]) before its end of line: the next `key:`, not a `key=` (a cookie of
/// it).
const _headerNextKey = r'''[,;]\s*["']?[\w-]+["']?\s*:''';

/// The headers of [_headerNames], their values unrolled as [_mapValue] is.
final _headerRe = RegExp(
  '(?<key>(?<![\\w-])["\']?(?:$_headerNames)["\']?\\s*[:=]\\s*)'
  '(?<value>\\[[^\\]\\r\\n]*\\]|[^,;}\\r\\n]*(?:(?!$_headerNextKey)[,;][^,;}\\r\\n]*)*)',
  caseSensitive: false,
);

/// Credentials in a url: `https://user:pass@host`. The scheme starts after a character that cannot be part of it, so a
/// long run of letters and digits (base64 in a page) is scanned once, not from every position.
final _urlUserInfoRe = RegExp(
  r'(?<key>(?<![a-z0-9+.-])[a-z][a-z0-9+.-]*://)(?<value>[^\s/@:?#]+:[^\s/@?#]*)@',
  caseSensitive: false,
);

/// `Basic …` / `Bearer …` / `Token …` credentials outside a header line (a printed request, an exception text).
final _schemeTokenRe = RegExp(
  r'(?<key>\b(?:Basic|Bearer|Token)(?:\s+|\+|%20))(?<value>(?=[A-Za-z0-9+/=._~-]*[0-9+/=])[A-Za-z0-9+/=._~-]{8,})',
  caseSensitive: false,
);

/// `Digest username="…", …, response="…"` outside a header line: its `key=value` fields, what follows them stays.
final _digestRe = RegExp(
  r'(?<key>\bDigest\s+)(?<value>\w+=(?:"[^"\r\n]*"|[^\s,]*)(?:[ \t]*,[ \t]*\w+=(?:"[^"\r\n]*"|[^\s,]*))*)',
  caseSensitive: false,
);

/// The patterns of the secret fields named by [namePattern], in the order they are applied: html form inputs, form
/// bodies and url queries, map / JSON entries, then `name: value` after a word of prose. The first two take the names
/// of [formNamePattern] when given: names that are secrets as fields of a form, prose as words of a text.
List<RegExp> _secretFieldPatterns(String namePattern, {String? formNamePattern}) {
  final formNames = formNamePattern ?? namePattern;
  return [
    // Html form inputs of a secret field, the value before or after the name.
    RegExp(
      '(?<key><input\\b(?=[^<>]*\\bname=["\']$formNames["\'])[^<>]*?\\bvalue=["\'])(?<value>[^"\']*)',
      caseSensitive: false,
    ),
    // Secret fields of a form body or url query: `name=value`.
    RegExp('(?<key>(?<![\\w-])$formNames=)(?<value>$_quoted|[^&\\s;,}\\]]*)', caseSensitive: false),
    // Secret fields as map / JSON entries at the start of a key: the whole value, spaces and commas included.
    RegExp(
      '(?<key>$_keyContext["\']?$namePattern["\']?\\s*:\\s*)(?<value>$_quoted|\\[[^\\]\\r\\n]*\\]|$_mapValue)',
      caseSensitive: false,
    ),
    // Secret fields after a word of prose (`saved token: abc`): the next word.
    RegExp(
      '(?<key>(?<![\\w-])["\']?$namePattern["\']?\\s*:\\s*)(?<value>$_quoted|[^&;,\\s{}\\[\\]"\']+)',
      caseSensitive: false,
    ),
  ];
}

/// Secret fields of the logs, see [sensitiveNamePattern].
final List<RegExp> _secretFieldRes = _secretFieldPatterns(sensitiveNamePattern);

/// Field names that are secrets in a text the user wrote ([redactUserText]): passwords, tokens, secrets, cookies, the
/// `formhash`, the Discuz! cookie values that log in (`…_auth`, `…_saltkey`) and session ids. Narrower than
/// [sensitiveNamePattern]: the account ids (`uid`), `answer`, `email`, `hash` or `auth` as words of a description are
/// prose.
const _userSecretNamePattern =
    r'(?:[\w-]*?(?:pass(?!ed\b|es\b|ing\b|age|port)|pwd|token|secret|cookie(?!s\b)|formhash|saltkey)[\w-]*|'
    r'[\w-]*_auth|(?:[\w-]*_)?(?:session_?id|phpsessid))';

/// [_userSecretNamePattern] and the names that are secrets only as fields of a form (`answer=…` of a pasted login
/// request, `<input name="seccodeverify">`): the security answer, the captcha, a Discuz! session cookie (`…_sid`), the
/// `auth` of a link (the forum's RSS links carry one), the `aid` of an attachment's download address (a pasted link).
const _userSecretFormNamePattern =
    '(?:$_userSecretNamePattern|[\\w-]*?(?:answer(?!ed\\b|s\\b)|seccode|secverify)[\\w-]*|[\\w-]*_sid|auth|aid)';

/// Secret fields of a text the user wrote, see [_userSecretNamePattern] and [_userSecretFormNamePattern].
final List<RegExp> _userSecretFieldRes = _secretFieldPatterns(
  _userSecretNamePattern,
  formNamePattern: _userSecretFormNamePattern,
);

/// A secret value (`{password: …}`, `password=…`, `password: …`, the names as in [_secretFieldPatterns]) that begins
/// with a quoted part and goes on after it: `{password: ''abc def, tid: 5}`, `password=''abc`, `password: 'ab'cd`.
/// Those patterns take the quoted part for the whole value: an empty one (`''`) left the value readable, another the
/// rest of it. Applied to a text they redacted, where [redactionMask] stands for such a part.
///
/// The rest ends where those patterns end a value of its shape: a map entry's, a form body's, a word of prose. A map
/// entry whose quoted part the next key, the end of the map or the end of the line follows right away is that part
/// alone. One pattern each, applied in this order: one pattern of the three choices was several times slower than the
/// three.
List<RegExp> _quotedStartPatterns(String namePattern, {String? formNamePattern}) {
  final start = '(?:$_quoted|${RegExp.escape(redactionMask)})';
  return [
    RegExp(
      '(?<key>$_keyContext["\']?$namePattern["\']?\\s*:\\s*)'
      '(?<value>$start(?![ \\t]*(?:[,;]\\s*["\']?[\\w-]+["\']?\\s*[:=]|[}\\]\\r\\n]|\$))$_mapValue)',
      caseSensitive: false,
    ),
    RegExp('(?<key>(?<![\\w-])${formNamePattern ?? namePattern}=)(?<value>$start[^&\\s;,}\\]]+)', caseSensitive: false),
    RegExp(
      '(?<key>(?<![\\w-])["\']?$namePattern["\']?\\s*:\\s*)(?<value>$start[^&;,\\s{}\\[\\]"\']+)',
      caseSensitive: false,
    ),
  ];
}

/// [text] with the values [patterns] ([_quotedStartPatterns]) find redacted.
String _maskQuotedStarts(String text, List<RegExp> patterns) {
  var out = text;
  for (final re in patterns) {
    out = out.replaceAllMapped(re, _keep);
  }
  return out;
}

/// [_quotedStartPatterns] of the logs.
final List<RegExp> _quotedStartRes = _quotedStartPatterns(sensitiveNamePattern);

/// [_quotedStartPatterns] of a text the user wrote.
final List<RegExp> _userQuotedStartRes = _quotedStartPatterns(
  _userSecretNamePattern,
  formNamePattern: _userSecretFormNamePattern,
);

/// The device id of the forum's app API (`"device":"<uuid>"`, `tsdmapp_device=<uuid>`, `device <uuid>`): a name with
/// `device` in it and a UUID value, so a device name or a word of prose is left alone.
final _deviceIdRe = RegExp(
  r'''(?<key>(?<![\w-])["']?[\w-]*device[\w-]*["']?(?:\s*[:=]\s*["']?|\s+))(?<value>[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})''',
  caseSensitive: false,
);

/// The download token of an attachment inside a url-encoded url (`url=forum.php%3Fmod%3Dattachment%26aid%3D…`, the
/// link handed to a page or the in-app browser), after an encoded `?` or `&`, encoded once or twice (`%2526aid%253D…`):
/// up to the next encoded `&` (its own `=` padding stays encoded in it).
final _encodedAidRe = RegExp(
  r'''(?<key>(?:(?<=%26|%3F|%2526|%253F)|(?<![\w-]))aid(?:%3D|%253D))(?<value>(?:(?!%26|%2526)[^&\s;,}\]"'])+)''',
  caseSensitive: false,
);

/// Private content fields of a form body: `message=…`.
final _contentFormRe = RegExp(
  '(?<key>(?<![\\w-])(?:$_contentNames)=)(?<value>[^&\\s]+)|(?<key2>(?<=^|[?&\\s:])(?:$_formContentNames)=)(?<value2>[^&\\s{\\[][^&\\s]*)',
  caseSensitive: false,
);

/// Private content fields as map / JSON entries.
final _contentMapRe = RegExp(
  '(?<key>$_keyContext["\']?(?:$_contentNames)["\']?\\s*:\\s*)(?<value>$_quoted|$_mapValue)',
  caseSensitive: false,
);

/// The same fields as JSON entries of an answer whose value is a string (`"data":"…"` of the sync's `pull`): only quoted
/// keys with a quoted value, an object or a number under these names is left alone.
final _formContentJsonRe = RegExp(
  '(?<key>"(?:$_formContentNames)"\\s*:\\s*)(?<value>$_doubleQuoted)',
  caseSensitive: false,
);

/// The fields of the forms plugin (`formpost`): the values of a new thread's form (`fp[key]`, `fp[key][0]`, url-encoded
/// `fp%5Bkey%5D`), its other fields (`fp_src`, `fp_meta`, `fp_price`, `fp_tpl`…) and the tags of a thread
/// (`fpbt_book`, `fpbt_author`): what the member writes, and signed product data.
///
/// A bracketed part holds at most 64 characters (the plugin's keys have 41 at most, a choice its index) and an encoded
/// one ends at its first `%5D`. Unbounded, an `fp[` never closed had the rest of the text scanned again from each `fp[`
/// before it, and `fp%5Ba%5D%5Ba%5D…` was tried cut at its `%5D` in every way: seconds on a long log, then far worse.
const _formPostNames = r'(?:fp(?:\[[^\]=&\s]{0,64}\])+|fp(?:%5B(?:(?!%5D)[^=&\s]){0,64}%5D)+|fp_\w+|fpbt_\w+)';

/// The fields of [_formPostNames] in a form body or a url query: `fp[intro]=…`.
final _formPostFormRe = RegExp('(?<key>(?<![\\w-])$_formPostNames=)(?<value>[^&\\s]+)', caseSensitive: false);

/// The keys of the fields of [_formPostNames] as map / JSON entries (`{fp[intro]: a, fp[link]: https://x}`,
/// `"fp[code]":"ab12"`), whose values [_maskMapValues] finds.
final _formPostMapKeyRe = RegExp('$_keyContext["\']?$_formPostNames["\']?\\s*:\\s*', caseSensitive: false);

/// A quoted value that is the whole value of its entry ([_quoted]): the next entry, the end of the map, of a list or of
/// the line follows it. A value of a printed map that only begins with a quoted word (`"Title" and more lines`) is not
/// one.
final _quotedValueRe = RegExp('(?:$_quoted)(?=[ \\t]*(?:[,;}\\]\\r\\n]|\$))');

/// [_quotedValueRe] for an entry of a printed map, whose value a line break does not end: only a next key (the shape of
/// [_nextKeyRe]), the `}` closing the map or the end of the text follows it. A member's text whose first line alone is
/// quoted (`'Line one'` then more lines), or whose quoted start a comma and more of their text follow (`"Hello", she
/// said`), is not one: the rest is the value's too.
final _quotedEntryRe = RegExp(
  '(?:$_quoted)'
  r'''(?=[ \t]*(?:[,;]\s*["']?[\w\[\]%-]+["']?\s*[:=]|\}|$))''',
);

/// A quoted part at the start of a value ([_quoted]), which [_maskMapValues] scans past: a `, word:` inside the quotes
/// is the member's text, not the next key.
final _quotedRe = RegExp(_quoted);

/// The next key after a value of a printed map or JSON, which may be bracketed itself: `, fp[link]:`, `; fid=`.
final _nextKeyRe = RegExp(r"""[,;]\s*["']?[\w\[\]%-]+["']?\s*[:=]""");

/// The next key as [_mapValue] reads it, a bracketed name left out: where the value of a content field ends for
/// [_maskWholeValues], which goes over what [_contentMapRe] redacted. A name that pattern takes for a part of the value
/// (`, fp[x]:`) has to be one here too: ending there, the same text redacted again would lose that name to
/// [_contentMapRe], and redacting would not be idempotent.
final _plainNextKeyRe = RegExp(r"""[,;]\s*["']?[\w-]+["']?\s*[:=]""");

/// What follows a printed map inside a larger structure, after a comma or a semicolon: the next key ([_nextKeyRe]), or
/// the next map or list of a list.
final _afterStructureRe = RegExp(r"""[,;]\s*(?:["']?[\w\[\]%-]+["']?\s*[:=]|[{\[])""");

/// The head of an entry of a log file (`[debug] | 12:00:00 000ms | `, talker's): a value of several lines ends before
/// it, as [redactLogText] takes whole files.
final _logEntryHeadRe = RegExp(r'\[[^\]\r\n]{1,40}\] \| \d');

const _tab = 0x09;
const _lf = 0x0a;
const _cr = 0x0d;
const _space = 0x20;
const _parenOpen = 0x28;
const _parenClose = 0x29;
const _comma = 0x2c;
const _semicolon = 0x3b;
const _bracketClose = 0x5d;
const _braceOpen = 0x7b;
const _braceClose = 0x7d;

/// Where the unquoted value of a map / JSON entry from [start] in [text] ends: at the next key ([nextKey]); with
/// [balanced] also at the `}` closing the map, past the braces the value opens and closes itself (a smiley
/// `{:1_2:}`) and the [open] ones it opened before [start]; at the end of its line, or with [lines] (an entry of a
/// printed map, whose values keep their line breaks) at the end of its log entry ([_logEntryHeadRe]) or of [text].
///
/// Without [balanced] (the braces of the value do not balance, or its map was cut short) a `}` ends nothing: it may be
/// that of a smiley, and the member's text after it would be left in clear. Masking up to the next key, the end of the
/// line or of the log entry is the safe side.
///
/// Not `closed` when [balanced] and a brace was still open at the end of the line, or with [lines] when neither ended
/// the value (a brace it never closes, a map cut short); `end` is then where the scan stopped.
({int end, bool closed}) _valueEnd(
  String text,
  int start, {
  required bool lines,
  required bool balanced,
  required RegExp nextKey,
  int open = 0,
}) {
  var depth = open;
  for (var i = start; i < text.length; i++) {
    switch (text.codeUnitAt(i)) {
      case _braceOpen when balanced:
        depth++;
      case _braceClose when balanced:
        if (depth == 0) {
          return (end: i, closed: true);
        }
        depth--;
      case _comma || _semicolon when depth == 0 && nextKey.matchAsPrefix(text, i) != null:
        return (end: i, closed: true);
      case _cr || _lf when !lines:
        return (end: i, closed: depth == 0);
      case _cr || _lf when _logEntryHeadRe.matchAsPrefix(text, text.startsWith('\r\n', i) ? i + 2 : i + 1) != null:
        return (end: i, closed: !balanced);
    }
  }
  return (end: text.length, closed: !balanced || (!lines && depth == 0));
}

/// The end of the line of [index] in [text]: the index of its line break, the length of [text] on the last line.
int _lineEnd(String text, int index) {
  var i = index;
  while (i < text.length && text.codeUnitAt(i) != _lf && text.codeUnitAt(i) != _cr) {
    i++;
  }
  return i;
}

/// Where a value goes on in [text] when the `}` it ended at (at [end], after spaces) is one of its own, null when that
/// brace may close a printed map or no `}` is there.
///
/// A printed map does not tell a `}` of a value (an archive password `ab}cd`) from the one closing it. The brace closes
/// a map only when what comes after it, past the closing brackets and spaces behind it (`}})`, `} ]`), can come after
/// a printed structure: the end of [text] or of the line, or a comma or semicolon and the next key or structure
/// ([_afterStructureRe]). Anything else is the value going on (`ab}cd`, `ab} cd`, `ab}, cd`): text after a map on its
/// line is then redacted as the rest of its last value, the safe side of the two.
///
/// A `}` last in a value (`ab}, fid: 11`) or last on a line of one still reads as the end of the map.
int? _afterStrayBrace(String text, int end) {
  var i = end;
  while (i < text.length && (text.codeUnitAt(i) == _space || text.codeUnitAt(i) == _tab)) {
    i++;
  }
  if (i == text.length || text.codeUnitAt(i) != _braceClose) {
    return null;
  }
  for (i++; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (c != _space && c != _tab && c != _braceClose && c != _bracketClose && c != _parenClose) {
      break;
    }
  }
  if (i == text.length) {
    return null;
  }
  final c = text.codeUnitAt(i);
  if (c == _cr || c == _lf || ((c == _comma || c == _semicolon) && _afterStructureRe.matchAsPrefix(text, i) != null)) {
    return null;
  }
  return i;
}

/// [text] with the values of the map / JSON entries whose keys [keys] finds replaced with [redactionMask], an empty
/// one (`''`, `""`) kept: a quoted value ([_quotedValueRe], [_quotedEntryRe]), else the value up to its end
/// ([_valueEnd]), over its line breaks when the key follows `{` or `,` (an entry of a printed map:
/// `data={fp[cover]: a\nb, fid: 11}`, the addresses of a field of several, a description); a key at the start of a
/// line (prose, an indented JSON) takes its line. A key inside a value is part of it. A key after a comma outside a map
/// (`sent, fp_tpl: 2`) is taken for an entry of one too: its value may run over its line breaks to the end of the log
/// entry, the safe side.
///
/// [accept]: the keys to take, by where they start; also those on the rest of the line where a value of several lines
/// of one taken ends, as its map goes on there.
///
/// [whole], for a text the other passes have redacted ([_maskWholeValues]): a value goes on past a `}` of its own
/// ([_afterStrayBrace]), also after a quoted one; the first field of a printed model (`Foo(message: a\nb, id: 1)`, a
/// key after `(`) keeps its line breaks as an entry of a map does. No `)` ends a value: the one closing a model is not
/// told from one of the member's text (`:)`), so a last field runs to the end of its log entry. [nextKey]: what ends a
/// value as the next key, [_nextKeyRe] unless given. [open]: by where a key starts, the braces its value opened in a
/// part already redacted.
///
/// Linear in the length of [text]: once a scan for the braces of a value finds them not closed, the values starting
/// before where it stopped end at the first next key (or the end of their line or log entry), so that no part of
/// [text] is scanned twice for braces. A value going on past a brace of its own is scanned from after that brace and
/// the closing brackets behind it, each read once.
String _maskMapValues(
  String text,
  RegExp keys, {
  bool Function(int index)? accept,
  bool whole = false,
  RegExp? nextKey,
  Map<int, int> open = const {},
}) {
  final next = nextKey ?? _nextKeyRe;
  final out = StringBuffer();
  var copied = 0;
  var from = 0;
  var unbalancedTo = -1;
  var carriedTo = -1;
  for (;;) {
    final m = keys.allMatches(text, from).firstOrNull;
    if (m == null) {
      break;
    }
    from = m.end;
    if (accept != null && m.start >= carriedTo && !accept(m.start)) {
      continue;
    }
    final start = m.end;
    final before = m.start == 0 ? null : text.codeUnitAt(m.start - 1);
    final lines = before == _braceOpen || before == _comma || (whole && before == _parenOpen);
    final quoted = (lines ? _quotedEntryRe : _quotedValueRe).matchAsPrefix(text, start)?.end;
    var end = quoted ?? start;
    // In an entry of a printed map a quoted start is only a part of the value: scanned on from after it, so that
    // what looks like a next key inside the quotes does not end the value.
    var scanFrom = quoted != null
        ? (whole ? _afterStrayBrace(text, end) : null)
        : (lines ? (_quotedRe.matchAsPrefix(text, start)?.end ?? start) : start);
    var depth = open[m.start] ?? 0;
    while (scanFrom != null) {
      var found = scanFrom < unbalancedTo
          ? null
          : _valueEnd(text, scanFrom, lines: lines, balanced: true, nextKey: next, open: depth);
      if (found != null && !found.closed) {
        unbalancedTo = found.end;
        found = null;
      }
      end = (found ?? _valueEnd(text, scanFrom, lines: lines, balanced: false, nextKey: next)).end;
      // Past a brace of its own the value is outside every brace it opened.
      depth = 0;
      scanFrom = whole ? _afterStrayBrace(text, end) : null;
    }
    final value = text.substring(start, end);
    if (value.isEmpty || value == "''" || value == '""') {
      continue;
    }
    out
      ..write(text.substring(copied, start))
      ..write(redactionMask);
    copied = from = end;
    if (accept != null && (value.contains('\n') || value.contains('\r'))) {
      carriedTo = _lineEnd(text, end);
    }
  }
  return copied == 0 ? text : (out..write(text.substring(copied))).toString();
}

/// The form handling a dead-link report of the exchange plugin (`hhalert_repair`) sends the mirror's corrected address
/// as `url` (its code as `note`, a content name already): a name too common to redact everywhere (every request names
/// a url), so only on a line that is that form ([_redactRepairForm]).
const _repairFormMark = 'hhalert_repair';

/// The `url` field of the repair form ([_repairFormMark]): `url=…` of a form body, `url: …` of a map / JSON entry.
final _repairUrlRe = RegExp(
  '(?<key>(?<![\\w-])url=)(?<value>[^&\\s]+)|(?<key2>$_keyContext["\']?url["\']?\\s*:\\s*)(?<value2>$_quoted|$_mapValue)',
  caseSensitive: false,
);

/// A line, its line break left out: [_redactRepairForm] and [_redactFormPostLines] tell a form by its line.
final _lineRe = RegExp(r'[^\r\n]+');

/// [text] with the `url` of the lines carrying the repair form of a dead-link report redacted.
String _redactRepairForm(String text) => !text.contains(_repairFormMark)
    ? text
    : text.splitMapJoin(
        _lineRe,
        onMatch: (m) {
          final line = m[0]!;
          return line.contains(_repairFormMark) ? line.replaceAllMapped(_repairUrlRe, _keepContentForm) : line;
        },
        onNonMatch: (n) => n,
      );

/// The requests of the forms plugin's own templates (`op=tpl_save`: a template's `name` and `content`) and product
/// reader (`formpost:fetch`: the product page as `url`): names too common to redact everywhere, so only on a line of
/// such a request, told by the plugin's endpoint or by the fields only they send (`utid`, `fp_tpl`).
final _formPostLineMarkRe = RegExp(r'formpost(?::|%3a)|(?<![\w-])(?:utid|fp_tpl)(?![\w-])', caseSensitive: false);

/// The `name`, `content` and `url` fields of a form body or a url query on the lines of [_formPostLineMarkRe].
final _formPostLineFormRe = RegExp(r'(?<key>(?<![\w-])(?:name|content|url)=)(?<value>[^&\s]+)', caseSensitive: false);

/// The keys of the same fields as map / JSON entries, whose values [_maskMapValues] finds: a template's content runs
/// over its lines to the next key, a `]` of BBCode kept in it.
final _formPostLineKeyRe = RegExp('$_keyContext["\']?(?:name|content|url)["\']?\\s*:\\s*', caseSensitive: false);

/// [text] with the fields of [_formPostLineFormRe] and [_formPostLineKeyRe] redacted on the lines of the forms plugin's
/// requests.
String _redactFormPostLines(String text) {
  if (!_formPostLineMarkRe.hasMatch(text)) {
    return text;
  }
  final out = text.splitMapJoin(
    _lineRe,
    onMatch: (m) {
      final line = m[0]!;
      return _formPostLineMarkRe.hasMatch(line) ? line.replaceAllMapped(_formPostLineFormRe, _keepContentForm) : line;
    },
    onNonMatch: (n) => n,
  );
  // Told again in the text as it now is: a form value redacted moves the lines after it.
  return _maskMarkedLineMaps(out, _formPostLineKeyRe, _formPostLineMarkRe.hasMatch);
}

/// [text] with the values of the keys [keys] finds redacted ([_maskMapValues], [whole] and [nextKey] as there) on the
/// lines [marks] tells: those of the forms plugin's requests ([_formPostLineMarkRe]), of the repair form
/// ([_repairFormMark]).
String _maskMarkedLineMaps(
  String text,
  RegExp keys,
  bool Function(String line) marks, {
  bool whole = false,
  RegExp? nextKey,
}) {
  final marked = [
    for (final m in _lineRe.allMatches(text))
      if (marks(m[0]!)) m,
  ];
  var at = 0;
  return _maskMapValues(
    text,
    keys,
    whole: whole,
    nextKey: nextKey,
    accept: (index) {
      while (at < marked.length && marked[at].end <= index) {
        at++;
      }
      return at < marked.length && marked[at].start <= index;
    },
  );
}

/// The keys of [_contentMapRe], whose values [_maskWholeValues] goes over.
final _contentMapKeyRe = RegExp('$_keyContext["\']?(?:$_contentNames)["\']?\\s*:\\s*', caseSensitive: false);

/// The keys of the secret fields as map / JSON entries ([_secretFieldPatterns], [_headerRe]), whose values
/// [_maskWholeValues] goes over: a password, a cookie, an answer may hold a `}` or run over lines as a post does.
final _secretMapKeyRe = RegExp('$_keyContext["\']?$sensitiveNamePattern["\']?\\s*:\\s*', caseSensitive: false);

/// The keys of [_headerRe] as map / JSON entries, whose values [_maskWholeValues] goes over.
final _headerMapKeyRe = RegExp('$_keyContext["\']?(?:$_headerNames)["\']?\\s*:\\s*', caseSensitive: false);

/// [_headerNextKey], where [_maskWholeValues] ends a value of [_headerMapKeyRe] as [_headerRe] does.
final _headerNextKeyRe = RegExp(_headerNextKey);

/// The key of the repair form's `url` as a map / JSON entry ([_repairUrlRe]), whose value [_maskWholeValues] goes over on
/// the lines of that form.
final _repairUrlKeyRe = RegExp('$_keyContext["\']?url["\']?\\s*:\\s*', caseSensitive: false);

/// [text], redacted by the passes of [redactSensitive], with what they leave of a value of a printed map redacted too:
/// the rest of a value after a `}` of its own (`{fp[unzip]: ab}cd, fid: 11}`, [_afterStrayBrace]); of a content field
/// ([_contentMapRe] ends at the line, at a `]`, at a closing quote), the lines after its first
/// (`{message: a\nb, tid: 5}`), the text after a `]` of BBCode or after a quoted start. The same for the secret fields
/// ([_secretMapKeyRe]: `{password: ab}cd, tid: 5}`, `{password: ''ab, tid: 5}`) and the url of the repair form
/// ([_repairUrlKeyRe]); and the rest of a secret value of a form body or of prose after a quoted start
/// ([_quotedStartPatterns]: `password=''ab`).
///
/// Passes of their own over the redacted text, not a wider reading of the values where they are first redacted: these
/// only put [redactionMask] over more of the text, so whatever the text, nothing the passes before redact is left
/// readable by them. A wider reading in place could: `{message: a\nnote: "b, k: c", tid: 5}` read over its lines ends
/// at `, k:`, inside the quotes [_contentMapRe] redacts whole at `note:`.
///
/// [opened]: the braces each match of [_contentMapRe] left open in the value it redacted, in their order. A smiley
/// last on its line (`{message: Hi {:1_2:}\nb, tid: 5}`) is redacted up to its `}`: read without its `{`, that brace
/// would close the map and leave the lines after it. Used only while [text] has as many keys of content fields as
/// [opened] has values, which are then the same keys (a later pass may redact one inside a value of its own, none
/// makes one); otherwise every value is read as holding no open brace, as the passes before left it.
String _maskWholeValues(String text, List<int> opened) {
  var open = const <int, int>{};
  if (opened.any((braces) => braces > 0)) {
    final keys = _contentMapKeyRe.allMatches(text).toList();
    if (keys.length == opened.length) {
      open = {
        for (final (i, key) in keys.indexed)
          if (opened[i] > 0) key.start: opened[i],
      };
    }
  }
  var out = _maskMapValues(text, _contentMapKeyRe, whole: true, nextKey: _plainNextKeyRe, open: open);
  out = _maskMapValues(out, _formPostMapKeyRe, whole: true);
  if (_formPostLineMarkRe.hasMatch(out)) {
    out = _maskMarkedLineMaps(out, _formPostLineKeyRe, _formPostLineMarkRe.hasMatch, whole: true);
  }
  out = _maskSecretMapValues(out);
  final quoted = _maskQuotedStarts(out, _quotedStartRes);
  // An empty quoted start the pass above kept as the whole value (`password: ""; } more`: [_quotedValueRe] ends it at
  // the `;`) has the rest redacted here only up to the `}`, which may be one of the value's own: going over the secret
  // values again takes it on past that brace ([_afterStrayBrace]), as redacting the text again would.
  return quoted == out ? out : _maskSecretMapValues(quoted);
}

/// The passes of [_maskWholeValues] over the values of the secret fields, the headers and the url of the repair form.
String _maskSecretMapValues(String text) {
  // Ending at a next key where [_mapValue] does, as the patterns that redacted them read these values; a header's
  // then where [_headerRe] does, which a `key=` does not end.
  var out = _maskMapValues(text, _secretMapKeyRe, whole: true, nextKey: _plainNextKeyRe);
  out = _maskMapValues(out, _headerMapKeyRe, whole: true, nextKey: _headerNextKeyRe);
  if (out.contains(_repairFormMark)) {
    out = _maskMarkedLineMaps(
      out,
      _repairUrlKeyRe,
      (line) => line.contains(_repairFormMark),
      whole: true,
      nextKey: _plainNextKeyRe,
    );
  }
  return out;
}

/// Email addresses, also url-encoded (`a%40b.com`). A file name such as `avatar@2x.png` is not one.
final _emailRe = RegExp(
  r'(?<![\w.%+-])[\w.+-]+(?:@|%40)[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?!(?:png|jpe?g|gif|webp|avif|bmp|svg|ico)\b)[a-z]{2,}\b',
  caseSensitive: false,
);

/// The directories and file name of a member's avatar on the forum (`data/avatar/000/00/10/01_avatar_middle.jpg`, also
/// url-encoded): the nine digits of the member's uid, spread over them. Replaced with `…`; the size stays.
final _avatarPathRe = RegExp(
  r'(?<key>(?:(?<![\w-])|(?<=%2F))data(?:/|%2F)avatar(?:/|%2F))\d{3}(?:/|%2F)\d{2}(?:/|%2F)\d{2}(?:/|%2F)\d{2}(?=_)',
  caseSensitive: false,
);

/// The uids of several members in one value of a field ending in `uids` ([_memberNameEnds]): `uids=1000,1001` of a url
/// or a form, `uids%3D1000%2C1001` in an url-encoded one, `uids: 1000, 1001` printed. The field patterns end a value at
/// its first comma, which left the uids after it; the list is redacted whole first.
final _uidListRe = RegExp(
  '(?<key>(?:(?<=%26|%3F)|(?<![\\w-]))["\']?[\\w-]*?uids["\']?(?:\\s*[:=]\\s*|%3D))'
  r'(?<value>\d+(?:\s*(?:,|%2C)\s*\d+)+)',
  caseSensitive: false,
);

/// A window of the forum whose handle ends in the uid of the member it is about: `handlekey=showmsg_1001` of a chat,
/// also in an url-encoded url, encoded once or twice (`%26handlekey%3Dshowmsg_1001`, `%2526handlekey%253Dshowmsg_1001`),
/// and printed (`handleKey: showmsg_1001` of a model,
/// `"handlekey":"showmsg_1001"`). The uid is masked; the name of the window stays (`handlekey=login`, a handle of no
/// member, is left as it is). A handle the forum is known to number by something else keeps its number
/// ([_handleKeysOfOtherIds]); any other handle is masked, as its number may be a uid.
final _handleKeyUidRe = RegExp(
  '(?<key>(?:(?<=%26|%3F|%2526|%253F)|(?<![\\w-]))["\']?handlekey["\']?(?:\\s*[:=]\\s*|%3D|%253D)["\']?(?<name>[a-z_]*_))'
  r'(?<value>\d+)(?![\w-])',
  caseSensitive: false,
);

/// The names of the forum's windows ([_handleKeyUidRe]) whose number is not a uid, as the forum and the plugin build
/// them: a feed (`qreply_704`, `qrelay_704` with `feedid=704`, or the thread in the relay the app sends,
/// `c_delete_709`), a comment (`editcommenthk_61` with `cid=61`), a doing and its comments (`doinghk_3`, `doing_3` with
/// `doid=3`, `msg_1` with `docid=1`), a blog
/// (`delbloghk_15` with `blogid=15`), a group of friends (`edithk_1` with `group=1`), a message (`pmreporthk_878` with
/// `pmid=878`, `pmignorehk_172` with `plid=172`). Only names whose number is never a member's and never masked itself:
/// `reportbloghk_` (a report of a member's space), `followbkame_` (`fuid`), `pmdeletehk_` (whose number is not always a
/// message) and `savephoto_` (an `aid`, masked as a field) are not here, nor is any name not seen yet.
const _handleKeysOfOtherIds = {
  'qreply_',
  'qrelay_',
  'c_delete_',
  'replycommenthk_',
  'editcommenthk_',
  'delcommenthk_',
  'reportcommenthk_',
  'doinghk_',
  'doing_',
  'msg_',
  'lsbloghk_',
  'delbloghk_',
  'stickbloghk_',
  'ignorehk_',
  'edithk_',
  'pmreporthk_',
  'pmignorehk_',
};

/// [_keep] for [_handleKeyUidRe], keeping the number of a handle in [_handleKeysOfOtherIds].
String _keepHandleKey(Match m) {
  final name = (m as RegExpMatch).namedGroup('name')!.toLowerCase();
  return _handleKeysOfOtherIds.contains(name) ? m[0]! : _keep(m);
}

/// A field of a member ([_memberNameEnds], and the forum's `authorid` and `noticeauthor`) in an url-encoded url (`url=…%3Fmod%3Dspacecp%26touid%3D1001%26pmid%3D0`, a
/// chat handed to a page or the in-app browser), after an encoded `?` or `&`, encoded once or twice
/// (`%2526touid%253D1001`): up to the next encoded `&`. The field patterns read a field only before a plain `=` or `:`,
/// and every url the app builds with a handle ending in a uid ([_handleKeyUidRe]) carries that uid in such a field too.
final _encodedMemberRe = RegExp(
  '(?<key>(?<=%26|%3F|%2526|%253F)(?:$_memberNameEnds|authorid|noticeauthor)(?:%3D|%253D))'
  r'''(?<value>(?:(?!%26|%2526)[^&\s;,}\]"'])+)''',
  caseSensitive: false,
);

/// The short address of a member's profile (`space-uid-1001.html`, `space-username-Bob.html`, also after an url-encoded
/// `/`, once or twice): its uid or name, which the field patterns do not read as a field.
///
/// The value is looked for in the 200 characters after the head, more than a name of the forum url-encoded takes: an
/// unbounded value with no `.html` after it would be scanned again from each head before it in the same run of
/// characters (`.space-uid-a.space-uid-a…`).
final _spaceLinkRe = RegExp(
  r'(?<key>(?:(?<=%2F|%252F)|(?<![\w-]))space-(?:uid|username)-)(?<value>[^\s/?#&]{1,200}?)(?=\.html)',
  caseSensitive: false,
);

/// The statement `SqliteException` prints with its text (`Causing statement: INSERT …, parameters: 1001, Bob`).
final _sqlStatementRe = RegExp(r'Causing statement(?: \(at position \d+\))?: ');

/// What `SqliteException` prints between the statement and its parameters.
const _sqlParametersMark = ', parameters: ';

/// Where the parameters of a statement ([_maskSqlParameters]) end before the end of the text: a line break before a
/// stack trace (talker's `StackTrace: `, a frame such as `#0      main (package:…)`) or before the head of the next
/// log entry ([_logEntryHeadRe]).
final _sqlParametersEndRe = RegExp(
  r'\r?\n(?=StackTrace: |#\d+ +[^\r\n]*\((?:dart|package|file|org-dartlang-sdk):[^\r\n]*\)[ \t]*(?:\r?\n|$)|'
  r'\[[^\]\r\n]{1,40}\] \| \d)',
);

/// [text] with the parameters of the statements SQLite refused redacted: the values of the row, printed raw (a
/// member's name, a draft or a post kept offline, over as many lines as it has). The statement stays: it tells the
/// table and the columns. A statement without parameters, or whose parameters are already redacted, is left as it is.
String _maskSqlParameters(String text) {
  if (!text.contains('Causing statement')) {
    return text;
  }
  final out = StringBuffer();
  var copied = 0;
  var from = 0;
  for (;;) {
    final statement = _sqlStatementRe.allMatches(text, from).firstOrNull;
    if (statement == null) {
      break;
    }
    final stop = _sqlParametersEndRe.allMatches(text, statement.end).firstOrNull?.start ?? text.length;
    from = stop;
    // The line breaks ending the text (the last entry of a file) stay.
    var end = stop;
    while (end > statement.end && (text.codeUnitAt(end - 1) == _lf || text.codeUnitAt(end - 1) == _cr)) {
      end--;
    }
    // Searched up to that end only: a statement without parameters is not given those of a later log entry, and no
    // part of the text is searched twice.
    final at = text.substring(statement.end, end).indexOf(_sqlParametersMark);
    if (at < 0) {
      continue;
    }
    final start = statement.end + at + _sqlParametersMark.length;
    final value = text.substring(start, end);
    if (value.isEmpty || value == redactionMask) {
      continue;
    }
    out
      ..write(text.substring(copied, start))
      ..write(redactionMask);
    copied = end;
  }
  return copied == 0 ? text : (out..write(text.substring(copied))).toString();
}

/// IPv4 addresses (each part checked to be at most 255 when replacing).
final _ipv4Re = RegExp(r'(?<![\w.])(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?![\w.]|\.\d)');

String _keep(Match m) => '${(m as RegExpMatch).namedGroup('key')}$redactionMask';

String _keepNonEmpty(Match m) {
  final match = m as RegExpMatch;
  final value = match.namedGroup('value') ?? '';
  if (value.isEmpty || value == "''" || value == '""') {
    return match.group(0)!;
  }
  return '${match.namedGroup('key')}$redactionMask';
}

String _keepContentForm(Match m) {
  final match = m as RegExpMatch;
  final key = match.namedGroup('key') ?? match.namedGroup('key2')!;
  final value = match.namedGroup('value') ?? match.namedGroup('value2') ?? '';
  return value.isEmpty ? match.group(0)! : '$key$redactionMask';
}

/// The credentials in [text]: headers, credentials in a url, `Basic` / `Bearer` / `Digest` tokens, the device id of
/// the app API, and the secret fields of [fieldRes] ([_secretFieldPatterns]).
String _redactCredentials(String text, List<RegExp> fieldRes) {
  var out = text;
  out = out.replaceAllMapped(_headerRe, _keepNonEmpty);
  out = out.replaceAllMapped(_urlUserInfoRe, (m) => '${(m as RegExpMatch).namedGroup('key')}$redactionMask@');
  out = out.replaceAllMapped(_schemeTokenRe, _keep);
  out = out.replaceAllMapped(_digestRe, _keep);
  out = out.replaceAllMapped(fieldRes[0], _keep);
  out = out.replaceAllMapped(_deviceIdRe, _keep);
  out = out.replaceAllMapped(_encodedAidRe, _keep);
  for (final re in fieldRes.skip(1)) {
    out = out.replaceAllMapped(re, _keepNonEmpty);
  }
  return out;
}

/// Called with each text about to be redacted, to make its redaction fail in a test: what it throws stands for a
/// failure of the regexp engine (an AOT build overflows its stack on some texts of tens of thousands of separators, see
/// [_doubleQuoted]). Null in the app.
@visibleForTesting
void Function(String text)? redactionFaultForTest;

/// [redact] of [text], never throwing: when a pass fails, [text] is withheld whole and a marker with its length takes
/// its place. Neither the text unredacted nor a part of it is given instead, and a log call does not fail for its text.
String _guarded(String text, String Function(String text) redact) {
  try {
    redactionFaultForTest?.call(text);
    return redact(text);
  } on Object {
    return '<withheld: ${text.length} characters, redaction failed>';
  }
}

/// Redact a text the user wrote themselves (the description of a problem on the feedback page), for the diagnostics
/// bundle and the reply to the feedback thread alike: only what is surely a secret, the credentials of
/// [redactSensitive] (cookies, `formhash`, password and token fields, `Basic` / `Bearer` tokens, credentials in a url)
/// and email addresses.
///
/// Not the rest of [redactLogText], made for log lines: their content fields would take a line of the description
/// that starts with `message:` or `note:`, their IPv4 addresses a version number such as `1.57.1.173`. Idempotent;
/// never throws ([_guarded]).
String redactUserText(String text) {
  if (text.isEmpty) {
    return text;
  }
  return _guarded(
    text,
    (text) => _maskQuotedStarts(
      _redactCredentials(text, _userSecretFieldRes).replaceAllMapped(_emailRe, (_) => redactionMask),
      _userQuotedStartRes,
    ),
  );
}

/// Replace every secret in [text] with [redactionMask]; the names, methods, paths, statuses and timings stay.
///
/// Applied to every log line as it is made. Idempotent: redacting a redacted text changes nothing. Never throws: a text
/// whose redaction fails is withheld whole ([_guarded]).
String redactSensitive(String text) => text.isEmpty ? text : _guarded(text, _redactSensitive);

/// [redactSensitive], which can throw.
String _redactSensitive(String text) {
  // First, so that the parameters of a statement are redacted whole: the passes below read their text as fields.
  var out = _maskSqlParameters(text);
  // Before the field patterns, which would end the value at its first comma.
  out = out.replaceAllMapped(_uidListRe, _keep);
  out = _redactCredentials(out, _secretFieldRes);
  out = out.replaceAllMapped(_handleKeyUidRe, _keepHandleKey);
  out = out.replaceAllMapped(_encodedMemberRe, _keep);
  out = out.replaceAllMapped(_spaceLinkRe, _keep);
  out = out.replaceAllMapped(_formPostFormRe, _keepContentForm);
  out = _maskMapValues(out, _formPostMapKeyRe);
  out = out.replaceAllMapped(_contentFormRe, _keepContentForm);
  // The braces each content value opens in the part redacted here (an unquoted one holds no `}`), for the pass over
  // its other lines: see [_maskWholeValues].
  final opened = <int>[];
  out = out.replaceAllMapped(_contentMapRe, (m) {
    final value = (m as RegExpMatch).namedGroup('value')!;
    opened.add(_quotedRe.matchAsPrefix(value) == null ? '{'.allMatches(value).length : 0);
    return _keepNonEmpty(m);
  });
  out = out.replaceAllMapped(_formContentJsonRe, _keepNonEmpty);
  out = _redactRepairForm(out);
  out = _redactFormPostLines(out);
  out = out.replaceAllMapped(_emailRe, (_) => redactionMask);
  out = out.replaceAllMapped(_avatarPathRe, (m) => '${(m as RegExpMatch).namedGroup('key')}…');
  return _maskWholeValues(out, opened);
}

/// What [redactLogText] does with IPv4 addresses.
enum IpRedaction {
  /// Left as they are.
  keep,

  /// The first two parts kept (`192.168.x.x`): the network is still told apart (a LAN proxy, a loopback address).
  keepFirstTwo,

  /// Replaced whole.
  mask,
}

/// Redact a log text written before, for showing or exporting it: a log file of an older version of the app (which
/// may predate redaction, or a field added since), the logs packed into a diagnostics export.
///
/// Everything [redactSensitive] redacts; email addresses unless [maskEmail] is false; IPv4 addresses as [ip] says.
/// A pure function of its arguments, for `compute`; idempotent; never throws ([_guarded]).
String redactLogText(String text, {bool maskEmail = true, IpRedaction ip = IpRedaction.keepFirstTwo}) {
  if (text.isEmpty) {
    return text;
  }
  return _guarded(text, (text) => _redactLogText(text, maskEmail: maskEmail, ip: ip));
}

/// [redactLogText], which can throw.
String _redactLogText(String text, {required bool maskEmail, required IpRedaction ip}) {
  var out = text;
  if (!maskEmail) {
    // Kept out of the way of the field patterns, put back after them.
    final emails = <String>[];
    out = out.replaceAllMapped(_emailRe, (m) {
      emails.add(m.group(0)!);
      return '\u0000email${emails.length - 1}\u0000';
    });
    out = _redactSensitive(out);
    out = out.replaceAllMapped(RegExp('\u0000email(\\d+)\u0000'), (m) {
      final i = int.parse(m.group(1)!);
      return i < emails.length ? emails[i] : m.group(0)!;
    });
  } else {
    out = _redactSensitive(out);
  }
  if (ip != IpRedaction.keep) {
    out = out.replaceAllMapped(_ipv4Re, (m) {
      final parts = [for (var i = 1; i <= 4; i++) int.parse(m.group(i)!)];
      if (parts.any((p) => p > 255)) {
        return m.group(0)!;
      }
      return ip == IpRedaction.mask ? redactionMask : '${parts[0]}.${parts[1]}.x.x';
    });
  }
  return out;
}

/// Whether [text] still contains something [redactSensitive] would change.
bool containsSensitive(String text) => redactSensitive(text) != text;
