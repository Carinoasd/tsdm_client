/// The rules of the forms plugin the app applies before the forum does: what the forum fills in before it checks a
/// form, which fields the conditions hide, the checks of a field, the fields a form posts. Ported from the plugin's
/// `formpost_core::share_normalize()`, `info_author_fill()`, `format_tidy()`, `cond()`, `validate_fields()` and
/// `clean_str()` (lib/core.php); the forum's preview has the last word.
library;

import 'package:tsdm_client/features/form_post/models/form_post.dart';

/// The characters PHP's `trim()` takes off: space, tab, line feed, carriage return, NUL and vertical tab. Not the
/// other white space Dart's [String.trim] takes (a full-width space, a no-break space), which the forum keeps.
const _phpTrimChars = ' \t\n\r\u0000\u000b';

/// [text] trimmed as PHP's `trim()` trims it.
String phpTrim(String text) {
  var start = 0;
  var end = text.length;
  while (start < end && _phpTrimChars.contains(text[start])) {
    start++;
  }
  while (end > start && _phpTrimChars.contains(text[end - 1])) {
    end--;
  }
  return text.substring(start, end);
}

final _controlRe = RegExp('[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]');

/// A value as the plugin cleans it before checking it (`clean_str`): line breaks as `\n`, control characters taken
/// out, one line unless [multiline], trimmed.
String formPostClean(String value, {required bool multiline}) {
  var s = value.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceAll(_controlRe, '');
  if (!multiline) {
    s = s.replaceAll('\n', ' ');
  }
  return phpTrim(s);
}

/// A value as a text (`value_str`): the choices of a list joined with `、` (empty ones left out), line breaks as `\n`.
String formPostValueStr(Object? value) {
  if (value is List) {
    return value.map((e) => '$e').where((e) => phpTrim(e).isNotEmpty).join('、');
  }
  if (value == null || value == false) {
    return '';
  }
  if (value == true) {
    return '1';
  }
  return '$value'.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
}

/// The white space of the plugin's patterns with the `u` flag (`\s` of PCRE2 with Unicode properties, as PHP sets
/// them): not U+FEFF, which `\s` of Dart takes; U+0085 and U+180E, which it does not.
const _phpSpace = r'[\t\n\v\f\r \u0085\u00a0\u1680\u180e\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]';

final _condKeyRe = RegExp('^(!?)$_phpSpace*([a-z_][a-z0-9_]*)\$', unicode: true);
final _condCmpRe = RegExp('^([a-z_][a-z0-9_]*)$_phpSpace*(!=|=)$_phpSpace*(.*)\$', unicode: true, dotAll: true);

/// Whether the condition [expr] holds for the values [vars] (`formpost_core::cond()`):
///
/// * `key`: the value is not empty; `!key`: it is;
/// * `key=value`, `key!=value`: the value is (not) the text, which may be quoted (`"…"`, `'…'`); for a list (a
///   checkbox) whether the choice is (not) among those checked;
/// * `_fid=1,2`: the forum is (not) one of these.
///
/// Anything else is false.
bool formPostCond(String expr, Map<String, Object?> vars) {
  final e = phpTrim(expr);
  final key = _condKeyRe.firstMatch(e);
  if (key != null) {
    final v = vars[key.group(2)!] ?? '';
    final empty = v is List ? formPostValueStr(v).isEmpty : phpTrim(formPostValueStr(v)).isEmpty;
    return key.group(1) == '!' ? empty : !empty;
  }
  final cmp = _condCmpRe.firstMatch(e);
  if (cmp == null) {
    return false;
  }
  var want = phpTrim(cmp.group(3)!);
  if (want.length >= 2 && (want[0] == '"' || want[0] == "'") && want[want.length - 1] == want[0]) {
    want = want.substring(1, want.length - 1);
  }
  final name = cmp.group(1)!;
  final v = vars[name] ?? '';
  final bool hit;
  if (name == '_fid') {
    hit = want.split(',').map(phpTrim).contains(phpTrim(formPostValueStr(v)));
  } else if (v is List) {
    hit = v.map((x) => '$x').contains(want);
  } else {
    hit = phpTrim(formPostValueStr(v)) == want;
  }
  return cmp.group(2) == '=' ? hit : !hit;
}

/// The key the condition [expr] reads ([formPostCond]), null for none (no condition, or one that never holds).
String? _condKey(String expr) {
  final e = phpTrim(expr);
  return _condKeyRe.firstMatch(e)?.group(2) ?? _condCmpRe.firstMatch(e)?.group(1);
}

/// The value of [field] as the plugin reads it from [raw] (`validate_fields`): the cleaned, distinct, non-empty
/// choices of a checkbox; the addresses of a multi-address field ([FormPostField.isMulti]) a line each, trimmed as PHP
/// trims, the empty ones left out, at most [FormPostField.multi] (`multi_lines()`; a list taken as its items a line
/// each, as PHP's `implode()` writes them); the cleaned text of any other field.
Object formPostCleanValue(FormPostField field, Object? raw) {
  if (field.isMulti) {
    final text = raw is List ? raw.map(formPostText).join('\n') : formPostText(raw);
    final lines = formPostClean(text, multiline: true).split(_lineRunRe).map(phpTrim);
    return lines.where((l) => l.isNotEmpty).take(field.multi).join('\n');
  }
  if (field.isList) {
    final items = raw is List ? raw : (raw == null || raw == '' ? const <Object?>[] : [raw]);
    final out = <String>[];
    for (final x in items) {
      if (x is String || x is num) {
        final c = formPostClean('$x', multiline: false);
        if (c.isNotEmpty && !out.contains(c)) {
          out.add(c);
        }
      }
    }
    return out;
  }
  return formPostClean(raw is String || raw is num ? '$raw' : '', multiline: field.isMultiline);
}

/// The keys of the fields of [fields] the conditions hide for the [values] the member gave in forum [fid]
/// (`validate_fields`): computed again and again until nothing changes, a hidden field counting as empty for the
/// conditions of the others (one hidden hides those that depend on it). Headings are no values.
Set<String> formPostHidden(List<FormPostField> fields, Map<String, Object?> values, {required int fid}) {
  final inputs = [
    for (final f in fields)
      if (f.isInput) f,
  ];
  final clean = {for (final f in inputs) f.key: formPostCleanValue(f, values[f.key])};
  final visible = {for (final f in inputs) f.key: true};
  for (var round = 0; round <= inputs.length; round++) {
    final cur = <String, Object?>{'_fid': '$fid'};
    for (final f in inputs) {
      final v = clean[f.key]!;
      cur[f.key] = visible[f.key]! ? v : (v is List ? const <String>[] : '');
    }
    var changed = false;
    for (final f in inputs) {
      final vis = f.showif.isEmpty || formPostCond(f.showif, cur);
      if (vis != visible[f.key]) {
        visible[f.key] = vis;
        changed = true;
      }
    }
    if (!changed) {
      break;
    }
  }
  return {
    for (final MapEntry(:key, :value) in visible.entries)
      if (!value) key,
  };
}

/// What is wrong with a field before the form is sent.
enum FormPostIssueKind {
  /// A required field is empty.
  required,

  /// The value is none of the choices.
  choice,

  /// Not a web address (`http://` or `https://`).
  url,

  /// Not a number.
  number,

  /// Longer than the forum takes.
  tooLong,
}

/// A problem of a field found before the form is sent ([formPostIssues]).
final class FormPostIssue {
  /// Constructor.
  const FormPostIssue(this.key, this.kind, {this.max = 0, this.length = 0});

  /// The field.
  final String key;

  /// What is wrong.
  final FormPostIssueKind kind;

  /// The limit of [FormPostIssueKind.tooLong].
  final int max;

  /// The length of [FormPostIssueKind.tooLong].
  final int length;
}

// Without the `u` flag in the plugin: `\s` is ASCII white space alone.
final _urlRe = RegExp(r'''^https?://[^\t\n\v\f\r <>"']+$''', caseSensitive: false);

// A line of a multi-address field (`validate_fields()` of 2.9.3): no square brackets either, as each goes into an
// `[img]`. No `u` flag in the plugin: `\s` is ASCII white space alone.
final _multiUrlRe = RegExp(r'''^https?://[^\t\n\v\f\r <>"'\[\]]+$''', caseSensitive: false);

// The breaks between the lines of a cleaned multi-address value (`multi_lines()`: `/\n+/`).
final _lineRunRe = RegExp(r'\n+');
final _numberRe = RegExp(r'^-?\d+(\.\d+)?$');

// The plugin's reading of a share text pasted into a link (lib/core.php: `SHARE_URL_RE`, `share_parse()`,
// `share_split()`, `drive_of_url()`). Its patterns without the `u` flag match bytes there and UTF-16 code units here:
// every boundary they find is an ASCII character either way, and a text is cut on the string it was searched, so the
// parts are the same.
const _shareMax = 5;
final _shareUrlRe = RegExp(r'https?://[A-Za-z0-9\-._~:/?#@!$&*+,;=%]+', caseSensitive: false);

// An address in a text, wider than the plugin's (`SHARE_URL_RE` wants `http://` or `https://` and an ASCII host): a
// scheme of the web with any host after it, written with a full-width colon or slashes too; a link of a download
// (magnet, ed2k, thunder, flashget, qqdl, ftp); a host with a path and no scheme (`pan.example.com/s/…`, also the
// address of a `[url=…]`), not one part of a longer name or of an email address. Such a host also with full-width or
// ideographic full stops between its labels and a full-width slash after it (`pan。example。com/s/…`), as written to
// get past a filter of links; a full stop ending a sentence before a host does not hide it, so those dots are not
// among what may not come before one.
final _linkRe = RegExp(
  r'https?[ \t　]*[:：][ \t　]*[/／]{2}|\b(?:magnet|ed2k|thunder|flashget|qqdl|ftp)[ \t　]*[:：]|'
  r'(?<![A-Za-z0-9.@\-])(?:[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?[.。．｡])+[A-Za-z]{2,}(?::\d+)?[/／]',
  caseSensitive: false,
);

/// Whether [text] holds an address that may be the link of a drive or of a download ([_linkRe]): a form keeps such a
/// link in its link fields, a part only buyers see where the thread has a price, so a text holding one goes into no
/// field everyone sees. Also an address the plugin does not read in a share text ([formPostShareKeepsAll]): the forum
/// does not make a link of it, but it is the link all the same.
bool formPostHasLink(String text) => _linkRe.hasMatch(text);

// Words naming an address, its drive or the share in a share text: they say nothing the link does not.
final _shareLabelRe = RegExp('链接|鏈接|連結|链结|鏈結|连接|連接|网址|網址|地址|网盘|網盤|分享|link|url', caseSensitive: false);

/// Whether the forum keeps all of the share text [text] put into an empty link of a drive (`share_normalize()`,
/// [formPostNormalized]): one address the plugin reads (`http://` or `https://`, the whole of [text] when it is that
/// address alone) and the code it reads with it, which only an empty code field of that link takes ([code]: there is
/// one, shown and empty); the rest no more than words naming them ([_shareLabelRe]), punctuation, symbols and white
/// space. The forum makes the link that address and the code that code: anything else (the password of an archive, a
/// note, the name of a file, a second address or code, a code no field takes) would be lost from the thread.
bool formPostShareKeepsAll(String text, {required bool code}) {
  final v = phpTrim(text).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (_shareSplit(v, const []) case [final item] when item.url == v) {
    return true;
  }
  final found = _shareUrlRe.allMatches(v).toList();
  if (found.length != 1) {
    return false;
  }
  final start = found.single.start;
  final url = _trimEnd(found.single[0]!, '.,;:!?');
  if (!_shareHostRe.hasMatch(url)) {
    return false;
  }
  var before = v.substring(0, start);
  var after = v.substring(start + url.length);
  // The code read with it (`share_parse()`): the first named after it, else its `pwd=`, else the first named before.
  if (_shareCodeMatch(after) case final m?) {
    if (!code) return false;
    after = after.replaceRange(m.start, m.end, ' ');
  } else if (_sharePwd(url).isEmpty) {
    if (_shareCodeMatch(before) case final m?) {
      if (!code) return false;
      before = before.replaceRange(m.start, m.end, ' ');
    }
  }
  // The rest white space, punctuation and symbols alone: what a tag empty to the forum holds.
  return formPostTagEmpty('$before $after'.replaceAll(_shareLabelRe, ''));
}

final _shareCleanRe = RegExp(r'^https?://[A-Za-z0-9\-._~:/?#@!$&*+,;=%]+$', caseSensitive: false);
final _shareHostRe = RegExp('^https?://[^/?#]', caseSensitive: false);
final _shareAuthorityRe = RegExp('^https?://([^/?#]*)', caseSensitive: false);
final _sharePortRe = RegExp(r':\d*$');
final _shareHostNameRe = RegExp(r'^[A-Za-z0-9.\-]+$');

// A code named in a share text (`SHARE_CODE_RE`, with `u`: Unicode's case folding, as PCRE's; one named the password
// of an archive, 解压, is none), and the code of an address (`?pwd=`). Between the keyword and the code the plugin has
// `[ws]*[:：=]?[ws]*`; here the white space before the colon is in a group with it, which takes the same texts, so
// that a long run of white space naming no code fails in time linear in its length: the plugin's form tries every way
// of sharing the run between its two `[ws]*` (quadratic; PHP stops at its backtracking limit, see [_shareCodeIn]).
final _shareCodeRe = RegExp(
  '(解压|解壓)?(?:提取码|提取碼|访问码|訪問碼|密码|密碼|pwd|password|code)(?:[ \t\r\n\u3000]*[:：=])?[ \t\r\n\u3000]*([A-Za-z0-9]{1,16})',
  caseSensitive: false,
  unicode: true,
);
final _sharePwdRe = RegExp('[?&]pwd=([A-Za-z0-9]{1,16})', caseSensitive: false);

// The line of the production notes naming the author (`info_author_fill()`).
final _infoAuthorRe = RegExp('(?:^|\n)[ \t\u3000]*作者[：:][ \t\u3000]*([^\r\n]+)');

final _linkKeyRe = RegExp(r'^link([1-9][0-9]?)?$');

/// [text] without the characters of [chars] at its end, as PHP's `rtrim($text, $chars)` takes them off (and the
/// plugin's `[chars]+$`): a loop, as such a pattern takes time quadratic here in a long run of them not at the end
/// (PCRE makes the run possessive by itself).
String _trimEnd(String text, String chars) {
  var end = text.length;
  while (end > 0 && chars.contains(text[end - 1])) {
    end--;
  }
  return text.substring(0, end);
}

/// An address of a share text, the code named with it (empty for none) and its drive ([FormPostDrive.id], empty for
/// none).
typedef _ShareItem = ({String url, String code, String drive});

/// The drive of the address [url] among [drives] (`drive_of_url()`), empty for none: by its host exactly or by the end
/// of it ([FormPostDrive.suffixes]) after at least one more character, the port left out; none with a user before the
/// host (`@`), a host ending with a dot, or anything but ASCII letters, digits, dots and hyphens in it. The host is
/// compared in lower case (`strtolower()`, ASCII alone: the check before makes it all ASCII). An empty end is no end of
/// any host: PHP compares the whole host with it there (`substr($host, -0)`), where `endsWith('')` would hold.
String _driveOf(String url, List<FormPostDrive> drives) {
  final authority = _shareAuthorityRe.firstMatch(url)?[1] ?? '';
  if (authority.isEmpty || authority.contains('@')) {
    return '';
  }
  final host = authority.replaceFirst(_sharePortRe, '');
  if (!_shareHostNameRe.hasMatch(host) || host.endsWith('.')) {
    return '';
  }
  final lower = host.toLowerCase();
  for (final d in drives) {
    if (d.hosts.contains(lower) ||
        d.suffixes.any((s) => s.isNotEmpty && lower.length > s.length && lower.endsWith(s))) {
      return d.id;
    }
  }
  return '';
}

/// The first code [text] names (`share_code_in()`), empty for none.
///
/// PHP gives up on a code keyword followed by about 1000 (`pcre.jit` off) to 1400 (on) or more white-space characters
/// in a row with no code after them, on PHP 8.3 with PCRE2 10.42: `preg_match_all()` fails on PCRE's backtracking
/// limit, and the plugin reads that as no code in all of [text].
/// The forum may then miss a code the app reads there, or take the address's own `pwd=` instead. Not copied: where PHP
/// gives up depends on the server's PCRE (its version, JIT, `pcre.backtrack_limit`), and the forum's preview tells a
/// code it lacks.
String _shareCodeIn(String text) => _shareCodeMatch(text)?[2] ?? '';

/// Where [_shareCodeIn] finds its code in [text]: the keyword with it, null for none.
RegExpMatch? _shareCodeMatch(String text) {
  for (final m in _shareCodeRe.allMatches(text)) {
    if (m[1] == null) {
      return m;
    }
  }
  return null;
}

/// The code of the address [url] itself (`share_pwd()`: `?pwd=`, `&pwd=`), empty for none.
String _sharePwd(String url) => _sharePwdRe.firstMatch(url)?[1] ?? '';

/// The addresses of a share text [input] (`share_parse()`): at most [_shareMax], each once, in order, the end's
/// `.,;:!?` left out. The code of one is the first named after it up to the next address found (one seen already
/// too), else its `pwd=`, and for the first alone the one named before it.
List<_ShareItem> _shareParse(String input, List<FormPostDrive> drives) {
  final text = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final found = [
    for (final m in _shareUrlRe.allMatches(text))
      if (_trimEnd(m[0]!, '.,;:!?') case final url when _shareHostRe.hasMatch(url))
        (url: url, start: m.start, end: m.start + url.length),
  ];
  final out = <_ShareItem>[];
  final seen = <String>{};
  for (var i = 0; i < found.length && out.length < _shareMax; i++) {
    final (:url, :start, :end) = found[i];
    if (!seen.add(url)) {
      continue;
    }
    var code = _shareCodeIn(text.substring(end, i + 1 < found.length ? found[i + 1].start : text.length));
    if (code.isEmpty) {
      code = _sharePwd(url);
    }
    if (code.isEmpty && out.isEmpty) {
      code = _shareCodeIn(text.substring(0, start));
    }
    out.add((url: url, code: code, drive: _driveOf(url, drives)));
  }
  return out;
}

/// The addresses of the value [value] of a link (`share_split()`), trimmed as PHP trims: the whole value when it is
/// one address, of ASCII address characters alone, or of others too (an IRI) without ASCII white space or `<>"'`
/// (the plugin's pattern has no `u` flag: a full-width or a no-break space is kept in it), nothing after its ASCII
/// part naming a code and no other distinct address in it (a repeat of the same one is kept whole); its code then its
/// `pwd=` alone. Else the addresses of the text ([_shareParse]).
List<_ShareItem> _shareSplit(String value, List<FormPostDrive> drives) {
  final v = phpTrim(value);
  if (v.isEmpty) {
    return const [];
  }
  var clean = _shareCleanRe.hasMatch(v);
  if (!clean && _urlRe.hasMatch(v)) {
    final items = _shareParse(v, drives);
    clean =
        items.length == 1 &&
        v.startsWith(items.single.url) &&
        _shareCodeIn(v.substring(items.single.url.length)).isEmpty;
  }
  return clean ? [(url: v, code: _sharePwd(v), drive: _driveOf(v, drives))] : _shareParse(v, drives);
}

/// The links of drives of [template] with their codes and drives ([FormPostTemplate.share]). For an answer without
/// them, its fields paired by their keys as the plugin pairs them (`share_groups()`): `link`, `link2`… (a web address)
/// with `code`, `code2`… (a text) and `drive`, `drive2`… (a choice), in the order of their numbers. Without the
/// choices of the drives, which the plugin reads by their names: the app chooses no drive and gives no address to
/// another link then, and leaves the fields the forum may fill so to it ([formPostUndecided]: which links come after
/// one and which have a drive decides those).
List<FormPostShareGroup> formPostShareGroups(FormPostTemplate template) {
  if (template.share case final share?) {
    return share;
  }
  String paired(String key, Set<FormPostFieldType> types) => types.contains(template.field(key)?.type) ? key : '';
  return [
    for (final f in template.fields)
      if (_linkKeyRe.firstMatch(f.key) case final m? when f.type == FormPostFieldType.url)
        FormPostShareGroup(
          n: int.parse(m[1] ?? '1'),
          link: f.key,
          code: paired('code${m[1] ?? ''}', const {FormPostFieldType.text}),
          drive: paired('drive${m[1] ?? ''}', const {FormPostFieldType.select, FormPostFieldType.radio}),
        ),
  ]..sort((a, b) => a.n != b.n ? a.n - b.n : a.link.compareTo(b.link));
}

// A key naming what is not kept for the next thread ([formPostRememberable]): a password, a code or a key of any kind
// (their pinyin too: `mima`, `tqm`), a proof, a contact, an account. Anywhere in the key; `code` and `key` at its end
// or before `_` or a digit (`dlkey`, `zipcode`, `code2`, not `codec` or `keyword`); the short words as a word of their
// own between its ends, `_` and digits (not `spin`, `zipper`, `border`, `hotel`).
final _secretKeyRe = RegExp(
  'pass|pwd|secret|token|unzip|unrar|extract|auth(?!or)|cookie|hash|answer|captcha|verif|serial|licen[cs]|proof|'
  'receipt|invoice|mail|phone|mobile|addr|postal|account|qq|wechat|weixin|invit|mima|tiqu|jieya|tqm|jymm|'
  r'(?:code|key)(?=$|[_\d])|(?:^|[_\d])(?:pw|pin|zip|rar|otp|order|tel)(?=$|[_\d])',
  caseSensitive: false,
);

// The same in a label or a hint, Chinese or English: `密` alone (a password, a key, a secret, a code of a card), the
// codes and keys of every kind, an order and its proof, a contact, an account, an address or a link.
final _secretTextRe = RegExp(
  '密|钥|鑰|口令|暗号|暗號|提取|解压|解壓|激活|启用码|啟用碼|序号|序號|序列|注册码|註冊碼|兑换|兌換|验证|驗證|邀请|邀請|'
  '授权|授權|证明|證明|凭证|憑證|订单|訂單|发票|發票|收据|收據|邮箱|郵箱|信箱|电邮|電郵|手机|手機|电话|電話|号码|號碼|'
  '账号|帳號|賬號|帐号|帳戶|账户|賬戶|地址|网址|網址|链接|鏈接|連結|链结|鏈結|连接|連接|'
  r'pass|pwd|\bpw\b|\bpin\b|\bcodes?\b|\bkeys?\b|secret|token|unzip|extract|serial|licen[cs]e|activat|redeem|invit|'
  r'proof|receipt|invoice|order\s*(?:no|number|id|#)|e-?mail|phone|account|address|link|url',
  caseSensitive: false,
);

// The words of a secret itself in a help, which also names other fields ("its link box appears") and where a value
// comes from ("extracted from which platform"): a password, the code of a link, of a licence, of an invitation.
final _secretHelpRe = RegExp(
  '密码|密碼|口令|密钥|密鑰|秘钥|秘鑰|金钥|金鑰|卡密|提取码|提取碼|解压码|解壓碼|激活码|激活碼|序列号|序列號|注册码|註冊碼|'
  '兑换码|兌換碼|验证码|驗證碼|邀请码|邀請碼|授权码|授權碼|'
  r'password|passcode|passwd|\bpwd\b|licen[cs]e key|serial (?:number|key)|activation code|redeem(?:ption)? code|'
  'invit(?:e|ation) code|extraction code',
  caseSensitive: false,
);

/// Whether the value of [field] of [template] may be kept on this device once the thread is sent, to fill the next
/// form of the template in the forum ("fill in last values"). Decided by the field, never by its value, and on the side
/// of not keeping: never the title ([FormPostTemplate.titleKey]), a field of several lines, a web address (the links of
/// drives, covers, proofs, several in a field too), the links of drives, their codes and their drives
/// ([formPostShareGroups]: a drive goes with its link, which is not kept; left empty, the forum chooses it from the
/// address pasted, where one kept would stay on a link of another drive, and a drive after the first shows a link the
/// thread may not have), nor a field whose key, label or hint names a password, a code or a key, a proof, a contact or
/// an account, or whose hint shows an address ([formPostHasLink]), or whose help names a secret itself (a password,
/// the code of a link): a help also names other fields ("the link of the drive chosen here shows below") and the place
/// a value comes from ("extracted from which platform"), which keep it.
bool formPostRememberable(FormPostTemplate template, FormPostField field) {
  if (!field.isInput || field.key == template.titleKey || field.isMultiline || field.type == FormPostFieldType.url) {
    return false;
  }
  if (formPostShareGroups(template).any((g) => g.link == field.key || g.code == field.key || g.drive == field.key)) {
    return false;
  }
  if (_secretKeyRe.hasMatch(field.key)) {
    return false;
  }
  if (_secretHelpRe.hasMatch(field.help) || _secretHelpRe.hasMatch(field.helpEn)) {
    return false;
  }
  return ![
    field.label,
    field.labelEn,
    field.placeholder,
    field.placeholderEn,
  ].any((text) => _secretTextRe.hasMatch(text) || formPostHasLink(text));
}

// The writing of a file format the plugin makes the same before its checks (`format_tidy()`, on a text field
// `format`, `format2`… with suggestions): its white space (`[\s\x{3000}]` with `u`: [_phpSpace]) as one space,
// trimmed; the codecs it knows in capitals; a bit rate `320 kbps` as `320K`. The last two patterns have no `u`: ASCII
// word boundaries, digits and white space, ASCII case folding (as Dart's without `unicode`, which folds no other
// character onto an ASCII one).
final _formatKeyRe = RegExp(r'^format\d*$');
final _formatSpaceRe = RegExp('$_phpSpace+', unicode: true);
final _formatCodecRe = RegExp(
  r'\b(flac|wav|alac|aac|mp3|dsd|dsf|dff|ogg|opus|ape|tta|wv|m4a|aiff)\b',
  caseSensitive: false,
);
final _formatRateRe = RegExp(r'\b(\d{2,4})[\t\n\v\f\r ]*k(?:bps)?\b', caseSensitive: false);

/// The file format [value] as the plugin writes it ([_formatKeyRe]).
String _formatTidy(String value) {
  final spaced = phpTrim(value.replaceAll(_formatSpaceRe, ' '));
  return spaced
      .replaceAllMapped(_formatCodecRe, (m) => m[1]!.toUpperCase())
      .replaceAllMapped(_formatRateRe, (m) => '${m[1]}K');
}

/// The values [values] of [template] as the forms plugin checks them: filled in and rewritten as it does before its
/// checks (`form_values()`, plugin lib/core.php), with the drives it knows ([drives], [FormPostDefinition.drives]). The
/// forum does this to what it is sent; the app sends the values as typed.
///
/// * A link holding a share text (`share_normalize()`, each link in the order of [FormPostTemplate.share]): the link
///   becomes its first address, its code the code named with it when the code is empty, its drive the choice of that
///   drive (else the choice for any other drive) when the drive is empty. Each further address of a drive the forum
///   knows goes to the first link after the last one filled that is empty and whose drive is empty or already that
///   drive and offers it; an address no such link takes is dropped, as is any address of no drive.
/// * An empty author the production notes name (`info_author_fill()`: the first line `作者：…` of the field `info`).
/// * A file format written as the plugin writes it (`format_tidy()`, a text field `format`, `format2`… with
///   suggestions): white space as one space, trimmed (white space alone becomes empty), `flac` as `FLAC`, `320 kbps` as
///   `320K`. This may change what the conditions show and how long a value is.
///
/// [later] false leaves the further addresses of a link out, each link taking its own first address alone: what the
/// form shows and sends (`FormPostController.hidden`). The forum still gives them to the links after it, which are
/// sent empty or, hidden here, not sent; a field shown only because the forum would fill it would go at the first
/// character typed into it.
///
/// A value of another kind than a text (a list of a checkbox) is read as an empty text, as the plugin reads it. Not
/// the plugin's `store_migrate()` and `ver_migrate()`, which put an old thread's store or version that is none of the
/// choices of its select among them (a store onto a known store's choice or a CD's, else either onto `其他` with the
/// text moved into an empty `store_other` or `ver_other`): a choice made in the app is one of them already, and so is
/// one the product reader fills. A value that is none (a draft kept before the choices changed) is read here as it is,
/// by the conditions too, where the forum reads the choice it maps it to; its checks, the choice among them, are left
/// to the preview with those of the fields the mapping may fill or show ([formPostUndecided]).
Map<String, Object?> formPostNormalized(
  FormPostTemplate template,
  List<FormPostDrive> drives,
  Map<String, Object?> values, {
  bool later = true,
}) {
  final input = {...values};
  String text(String key) => phpTrim(formPostText(input[key]));
  void fill(FormPostShareGroup group, _ShareItem item) {
    input[group.link] = item.url;
    if (group.code.isNotEmpty && item.code.isNotEmpty && text(group.code).isEmpty) {
      input[group.code] = item.code;
    }
    if (group.drive.isNotEmpty && text(group.drive).isEmpty) {
      final choice = (item.drive.isEmpty ? null : group.options[item.drive]) ?? group.options['_other'] ?? '';
      if (choice.isNotEmpty) {
        input[group.drive] = choice;
      }
    }
  }

  final groups = formPostShareGroups(template);
  for (final (i, group) in groups.indexed) {
    final items = _shareSplit(text(group.link), drives);
    if (items.isEmpty) {
      continue;
    }
    fill(group, items.first);
    if (!later) {
      continue;
    }
    var next = i + 1;
    for (final item in items.skip(1).where((e) => e.drive.isNotEmpty)) {
      for (var k = next; k < groups.length; k++) {
        final other = groups[k];
        final choice = other.options[item.drive];
        final chosen = text(other.drive);
        if (text(other.link).isNotEmpty ||
            choice == null ||
            other.drive.isEmpty ||
            (chosen.isNotEmpty && chosen != choice)) {
          continue;
        }
        fill(other, item);
        next = k + 1;
        break;
      }
    }
  }

  bool has(String key) => template.fields.any((f) => f.key == key);
  if (has('info') && has('author') && text('author').isEmpty) {
    if (_infoAuthorRe.firstMatch(formPostText(input['info'])) case final m?) {
      input['author'] = phpTrim(_trimEnd(m[1]!, ' \t\u3000'));
    }
  }

  for (final f in template.fields) {
    if (f.type == FormPostFieldType.text && f.options.isNotEmpty && _formatKeyRe.hasMatch(f.key)) {
      // A value PHP holds as a scalar (`is_scalar()`): not one left out, nor a list.
      if (input[f.key] case String() || num() || bool()) {
        input[f.key] = _formatTidy(formPostText(input[f.key]));
      }
    }
  }
  return input;
}

/// The keys of the fields of [template] the forum may fill, or show or hide by what it fills, where the app cannot
/// tell how. Their checks are left to the forum's preview, so that the app refuses nothing the forum takes:
///
/// * with an answer without the links of drives ([FormPostTemplate.share] null: paired by their keys, without the
///   choices of the drives) or without the drives ([drives] empty: no address known to be a drive's): the empty drive
///   of a link holding an address (the forum may choose one), an empty link with a drive after a link holding several
///   addresses (the forum may give it one) with its drive and its code where they are empty (the forum changes neither
///   once filled);
/// * a select `store` or `ver` holding a text that is none of its choices (as PHP trims it; a draft kept before the
///   choices changed), which the forum may put among them first (`store_migrate()`, `ver_migrate()`; which choice
///   hangs on the plugin's reading of store names, not ported; `其他` moves the text into `store_other` or
///   `ver_other` where that is empty): the select, and that field where it is empty;
/// * every field whose condition reads one of these, over and over.
///
/// [values] are those sent (as typed, the hidden ones left out). Empty when the answer has both the links and the
/// drives, as every answer of the plugin's API has them (2.9.0 on: [formPostNormalized] then fills in what the forum
/// fills), and the store and the version are empty or among their choices.
Set<String> formPostUndecided(FormPostTemplate template, List<FormPostDrive> drives, Map<String, Object?> values) {
  String text(String key) => phpTrim(formPostText(values[key]));
  final out = <String>{};
  if (template.share == null || drives.isEmpty) {
    var several = false;
    for (final g in formPostShareGroups(template)) {
      final link = text(g.link);
      if (link.isEmpty) {
        // Given an address of a link before it, its drive chosen and its code filled where they are empty.
        if (several && g.drive.isNotEmpty) {
          out.addAll([
            g.link,
            if (text(g.drive).isEmpty) g.drive,
            if (g.code.isNotEmpty && text(g.code).isEmpty) g.code,
          ]);
        }
        continue;
      }
      final items = _shareSplit(link, drives);
      if (items.isNotEmpty && g.drive.isNotEmpty && text(g.drive).isEmpty) {
        out.add(g.drive);
      }
      several = several || items.length > 1;
    }
  }
  for (final key in const ['store', 'ver']) {
    final f = template.field(key);
    // Compared as the plugin compares it before mapping it: with the values of the choices, not their labels; trimmed,
    // not yet cleaned (`clean_str()` comes later).
    final v = text(key);
    if (f != null && f.type == FormPostFieldType.select && v.isNotEmpty && !f.options.any((o) => o.value == v)) {
      out.addAll([key, if (text('${key}_other').isEmpty) '${key}_other']);
    }
  }
  for (var grew = out.isNotEmpty; grew;) {
    grew = false;
    for (final f in template.fields) {
      if (!out.contains(f.key) && out.contains(_condKey(f.showif))) {
        out.add(f.key);
        grew = true;
      }
    }
  }
  return out;
}

/// The problems of the fields of [template] the conditions show ([hidden] left out) with [values], checked as the
/// plugin checks them (`validate_fields`) as far as the app knows: required fields, choices, web addresses, numbers,
/// lengths (in characters, as `mb_strlen`). [values] are those the forum checks: filled in as it fills them first
/// ([formPostNormalized]), [hidden] computed on them. Not the plugin's own rules (a drive the forum refuses, the cover
/// address, the title): the preview tells those. A select `store` or `ver` that is none of its choices is checked here
/// as it is, though the forum may map it onto one first: [formPostUndecided] names it with the fields that mapping
/// may fill or show, whose problems the caller leaves to the preview. In the order of the fields.
List<FormPostIssue> formPostIssues(FormPostTemplate template, Map<String, Object?> values, Set<String> hidden) {
  final issues = <FormPostIssue>[];
  for (final f in template.fields) {
    if (!f.isInput || hidden.contains(f.key)) {
      continue;
    }
    final v = formPostCleanValue(f, values[f.key]);
    final empty = v is List ? v.isEmpty : v == '';
    if (empty) {
      if (f.required) {
        issues.add(FormPostIssue(f.key, FormPostIssueKind.required));
      }
      continue;
    }
    if (f.isMulti) {
      // Line by line, one problem of a kind for the field, the length that of the first line too long
      // (`validate_fields()`); nothing else is checked of it.
      final lines = (v as String).split('\n');
      if (!lines.every(_multiUrlRe.hasMatch)) issues.add(FormPostIssue(f.key, FormPostIssueKind.url));
      final over = f.maxLength > 0 ? lines.map((l) => l.runes.length).where((n) => n > f.maxLength).firstOrNull : null;
      if (over != null) issues.add(FormPostIssue(f.key, FormPostIssueKind.tooLong, max: f.maxLength, length: over));
      continue;
    }
    final choices = f.options.map((o) => o.value).toSet();
    final kind = switch (f.type) {
      FormPostFieldType.select || FormPostFieldType.radio => choices.contains(v) ? null : FormPostIssueKind.choice,
      FormPostFieldType.checkbox => (v as List).every(choices.contains) ? null : FormPostIssueKind.choice,
      FormPostFieldType.url => _urlRe.hasMatch(v as String) ? null : FormPostIssueKind.url,
      FormPostFieldType.number => _numberRe.hasMatch(v as String) ? null : FormPostIssueKind.number,
      FormPostFieldType.heading || FormPostFieldType.text || FormPostFieldType.textarea => null,
    };
    if (kind != null) {
      issues.add(FormPostIssue(f.key, kind));
    }
    if (v is String && f.type != FormPostFieldType.number && f.maxLength > 0) {
      final length = v.runes.length;
      if (length > f.maxLength) {
        issues.add(FormPostIssue(f.key, FormPostIssueKind.tooLong, max: f.maxLength, length: length));
      }
    }
  }
  return issues;
}

/// The groups of fields of a template shown one by one ([formPostMoreGroups]): `groups`, the keys of each group in
/// the order of their digits; `base`, the keys of the fields always shown that the first group repeats.
typedef FormPostMoreGroups = ({List<String> base, List<List<String>> groups});

/// The groups of fields of [template] shown one by one (`more`, fp.js `moreSetup`): the input fields with
/// [FormPostField.more] whose keys end in the same digit 2 to 9 (`link2` and `code2`), in the order of their digits,
/// each in the order of the template; `base`, the fields always shown that the first group repeats (its keys without
/// the digit, those the template has: `link`, `code`), whose first one the website requires. Null for none.
FormPostMoreGroups? formPostMoreGroups(FormPostTemplate template) {
  final byDigit = <String, List<String>>{};
  for (final f in template.fields) {
    // A heading flagged so (an answer the admin page would not write) holds no value to move: no group's.
    if (!f.more || !f.isInput) continue;
    final m = _moreKeyRe.firstMatch(f.key);
    if (m != null) (byDigit[m.group(2)!] ??= []).add(f.key);
  }
  if (byDigit.isEmpty) return null;
  final digits = byDigit.keys.toList()..sort();
  final groups = [for (final d in digits) byDigit[d]!];
  final base = [
    for (final k in groups.first)
      if (template.field(k.substring(0, k.length - 1)) != null) k.substring(0, k.length - 1),
  ];
  return base.isEmpty || base.first != groups.first.first.substring(0, groups.first.first.length - 1)
      ? null
      : (base: base, groups: groups);
}

final _moreKeyRe = RegExp(r'^(.*?)([2-9])$');

/// The fields of the values of [template] a form posts (`fp[key]`), the hidden ones ([hidden]) left out: each choice
/// of a checkbox by its index (`fp[key][0]`, `fp[key][1]`: the list PHP reads from `fp[key][]`, which a form posted as
/// a map cannot carry twice), any other field as typed.
List<(String, String)> formPostValueFields(FormPostTemplate template, Map<String, Object?> values, Set<String> hidden) {
  final out = <(String, String)>[];
  for (final f in template.fields) {
    if (!f.isInput || hidden.contains(f.key)) {
      continue;
    }
    final v = values[f.key];
    if (f.isList) {
      final list = v is List ? v.map((e) => '$e').toList() : const <String>[];
      for (final (i, x) in list.indexed) {
        out.add(('fp[${f.key}][$i]', x));
      }
    } else {
      out.add(('fp[${f.key}]', v is String ? v : (v == null ? '' : '$v')));
    }
  }
  return out;
}

final _attachRe = RegExp(r'\[attach(?:img)?\](\d+)\[/attach(?:img)?\]', caseSensitive: false);

/// The attachments of [aids] the post [message] shows (`[attachimg]aid[/attachimg]`, `[attach]aid[/attach]`), as the
/// website's form binds them (`attachnew[aid][description]`); in the order of [aids], each once.
List<int> formPostAttachmentsIn(String message, Iterable<int> aids) {
  final shown = {for (final m in _attachRe.allMatches(message)) int.parse(m.group(1)!)};
  final out = <int>[];
  for (final aid in aids) {
    if (shown.contains(aid) && !out.contains(aid)) {
      out.add(aid);
    }
  }
  return out;
}

/// The texts the forum refuses a new thread with when the forms plugin requires its form and the post came from the
/// forum's own editor (a plugin before 2.9.0, which the app cannot write in): Simplified, Traditional and English.
const formPostRequiredTexts = ['本版发帖请使用表单', '本版發帖請使用表單', 'Please use the form to post in this forum'];

/// Whether the forum's refusal [text] says the forum requires its form ([formPostRequiredTexts]).
bool isFormPostRequiredRefusal(String? text) =>
    text != null && formPostRequiredTexts.any((e) => text.toLowerCase().contains(e.toLowerCase()));

/// What the tags plugin takes out of a tag first (`formpost_booktag::clean()`): control characters, zero-width
/// characters and the marks of direction.
final _tagInvisibleRe = RegExp('[\u0000-\u001f\u007f\u200b-\u200f\u2028-\u202e\ufeff]');

/// What the tags plugin does not count in a tag (`formpost_booktag::key()`, `[\s\p{P}\p{S}\x{3000}]` with `u`, which
/// makes PHP's `\s` Unicode's white space, the next line `U+0085` with it): white space, punctuation and symbols.
final _tagUncountedRe = RegExp(r'[\s\u0085\p{P}\p{S}]', unicode: true);

/// Whether the forum finds the tag [value] empty (`formpost_booktag::check()`, on the key of the tag cleaned): nothing
/// in it but white space (a full-width space too), punctuation and symbols (`《》`, `……`), and the characters it takes
/// out first. Its length is no refusal: the forum cuts a tag too long.
bool formPostTagEmpty(String value) => value.replaceAll(_tagInvisibleRe, '').replaceAll(_tagUncountedRe, '').isEmpty;

final _titleBookRe = RegExp('《$_phpSpace*([^《》]+?)$_phpSpace*》', unicode: true);
final _titleAuthorRe = RegExp('^$_phpSpace*[\\[【［]$_phpSpace*([^\\]】］\\[【［]+?)$_phpSpace*[\\]】］]', unicode: true);

/// The tags the forum takes from a title written `《book》[author]…` (`formpost_booktag::title_parse()`): the book and
/// its author, empty when the title has none. The plugin also leaves out a book starting with a word of a kind
/// (`小说`, `动画`…); that is not checked here, the forum's refusal tells it.
(String, String) formPostTitleTags(String subject) {
  final book = _titleBookRe.firstMatch(subject);
  if (book == null) {
    return ('', '');
  }
  final author = _titleAuthorRe.firstMatch(subject.substring(book.end));
  return (book.group(1)!, author?.group(1) ?? '');
}

/// The words of the forms plugin's note on a thread sent again within minutes (`dup_guard`, plugin 2.5.1; Simplified and
/// Traditional Chinese, English of `lang_en.php`): it was not posted again, the note goes to the thread posted before.
const formPostResentTexts = ['已经发表过相同的主题', '已經發表過相同的主題', 'You just posted the same thread'];

/// Whether the forum's note [text] is the forms plugin's on a thread sent again ([formPostResentTexts]); not its note on
/// the same thread still being posted (`相同的主题正在发表中`), which goes to the forum and is no thread.
bool isFormPostResentNote(String? text) =>
    text != null && formPostResentTexts.any((e) => text.toLowerCase().contains(e.toLowerCase()));
