/// How the forum hands out an attachment, as seen on Discuz X5 (`source/app/forum/module/attachment.php`,
/// `child/attachment/check.php`, `child/misc/attachcredit.php`):
///
/// * The post links to `forum.php?mod=attachment&aid=<token>`, the token the base64 of `aid|key|time|uid|tid`. An
///   attachment the account has to buy links to `forum.php?mod=misc&action=attachpay&aid=…&tid=…` instead.
/// * The file comes with `Content-Disposition: attachment; filename="<rawurlencoded name>"` (and
///   `filename*=utf-8''<same>` when it is not plain ASCII). Everything else is a message page (`200 text/html`, the
///   words in `#messagetext > p`): no permission (`抱歉，只有特定用户可以下载本站附件`), the price not paid
///   (`附件需要付费，请您付费后下载`, its link the purchase), the attachment gone, the link expired.
/// * When a download costs credits, the forum answers `302` to `forum.php?mod=misc&action=attachcredit&aid=…&formhash=…`:
///   loading that page takes the credits, and it links to the download with a `ck` that is valid for an hour.
library;

import 'dart:convert';

import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/uri.dart';
import 'package:tsdm_client/features/blocking/utils/forum_url.dart' show safeQueryParameters;
import 'package:universal_html/html.dart' as uh;
import 'package:universal_html/parsing.dart';

/// Whether [url] is the download address of an attachment of this forum (`forum.php?mod=attachment&aid=…`, relative or
/// on the forum's host); the attachments of other forums are links as before.
///
/// Asked of every link of a post as it is built: an address that does not parse, or whose query does not decode (`%D6`
/// of an old GBK link), is none, read without an error or a log entry.
bool isAttachmentDownloadUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || (uri.hasScheme && uri.scheme != 'http' && uri.scheme != 'https') || !uri.isForumOrRelative) {
    return false;
  }
  final query = safeQueryParameters(uri);
  if (query == null || query['mod'] != 'attachment' || (query['aid'] ?? '').isEmpty || query.containsKey('findpost')) {
    return false;
  }
  // The forum's own script only: `forum.php` relative, `/forum.php` on the host, or the host itself.
  final path = uri.path.toLowerCase();
  return path.isEmpty || path == '/forum.php' || (!uri.hasAuthority && path == 'forum.php');
}

/// [url] as it is requested: a relative address or one on the forum's host (`http`, without `www`, any case) on the
/// canonical forum base url ([baseUrl]), so the account's cookie only goes to that host over https; any other address
/// trimmed, unchanged otherwise.
String canonicalAttachmentUrl(String url) {
  final s = url.trim();
  final Uri uri;
  try {
    uri = Uri.parse(s);
  } on FormatException {
    return s;
  }
  if (!uri.hasScheme && !uri.hasAuthority) {
    return '${Uri.parse('$baseUrl/').resolveUri(uri)}';
  }
  return uri.isForumHost ? '${uri.toCanonicalForumUri()}' : s;
}

/// Whether [url] is on the canonical forum base url ([baseUrl]): its scheme and host. Only such a request of a download
/// carries the account's session; a redirect to anywhere else (a storage host) goes without it.
bool isCanonicalForumUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  final base = Uri.parse(baseUrl);
  return uri != null && uri.scheme == base.scheme && uri.host.toLowerCase() == base.host;
}

/// The query of [url], a link of a post or an address the forum answered with; null when [url] does not parse or its
/// query does not decode (`%D6` of an old GBK link, a stray `%A0`).
///
/// Such a link is content as the member wrote it, not an error of the app: nothing is thrown or logged.
Map<String, String>? _queryOf(String url) => switch (Uri.tryParse(url)) {
  null => null,
  final uri => safeQueryParameters(uri),
};

/// Whether [url] is the page that takes the credits of a download (`mod=misc&action=attachcredit`).
bool isAttachCreditUrl(String url) {
  final query = _queryOf(url);
  return query != null && query['mod'] == 'misc' && query['action'] == 'attachcredit';
}

/// Whether [url] is the purchase of an attachment (`mod=misc&action=attachpay`).
bool isAttachPayUrl(String url) {
  final query = _queryOf(url);
  return query != null && query['mod'] == 'misc' && query['action'] == 'attachpay';
}

/// The parts of the token of the download address [url] (`aid|key|time|uid|tid`), null when it has none (a bare
/// numeric `aid`, no `aid`, not base64).
List<String>? _tokenPartsOf(String url) {
  try {
    final raw = _queryOf(url)?['aid'];
    if (raw == null || raw.isEmpty || int.tryParse(raw) != null) {
      return null;
    }
    final parts = utf8.decode(base64.decode(base64.normalize(raw)), allowMalformed: true).split('|');
    return parts.length < 5 ? null : parts;
  } on FormatException {
    return null;
  }
}

/// The thread of the download address [url]: the last part of its token (`aid|key|time|uid|tid`), null when it has
/// none.
String? tidOfAttachmentUrl(String url) {
  final tid = int.tryParse(_tokenPartsOf(url)?[4] ?? '');
  return tid != null && tid > 0 ? '$tid' : null;
}

/// The account the download address [url] of this forum ([isAttachmentDownloadUrl]) was made for: the `uid` part of
/// its token (`aid|key|time|uid|tid`). Null for a guest's token (`uid` 0), a token without one and any other url.
///
/// The forum checks the permission of that account (`source/app/forum/module/attachment.php` takes the account from
/// the token), but a forum limiting who downloads attachments (`getattachperm`) checks its groups with the user group
/// of the session sending the request (`forumperm()` reads `$_G['groupid']`): without that account's cookie the
/// request is a guest's and is refused (`抱歉，您没有权限下载本附件`).
int? uidOfAttachmentUrl(String url) {
  if (!isAttachmentDownloadUrl(url)) {
    return null;
  }
  final uid = int.tryParse(_tokenPartsOf(url)?[3] ?? '');
  return uid != null && uid > 0 ? uid : null;
}

final _sizeRe = RegExp(r'(\d+(?:\.\d+)?)\s?(Bytes|Byte|B|KB|MB|GB|TB)\b', caseSensitive: false);

/// The size the forum prints next to an attachment (`153 Bytes`, `36.73 KB`, `1.2 GB`) in bytes, null when [text] has
/// none.
int? attachmentSizeOf(String? text) {
  final match = _sizeRe.firstMatch(text ?? '');
  if (match == null) {
    return null;
  }
  final value = double.tryParse(match.group(1)!);
  if (value == null) {
    return null;
  }
  final unit = switch (match.group(2)!.toUpperCase()) {
    'KB' => 1024,
    'MB' => 1024 * 1024,
    'GB' => 1024 * 1024 * 1024,
    'TB' => 1024 * 1024 * 1024 * 1024,
    _ => 1,
  };
  return (value * unit).round();
}

/// The file name of the `Content-Disposition` header [value]: `filename*` first, then `filename`, both percent-decoded
/// (the forum percent-encodes the quoted one too). Null when it names none.
String? filenameOfContentDisposition(String? value) {
  if (value == null || value.isEmpty) {
    return null;
  }
  String? decode(String raw) {
    try {
      return Uri.decodeComponent(raw);
      // A malformed escape (an argument error) or bytes that are no UTF-8: the name as sent.
    } on Object {
      return raw;
    }
  }

  final extended = RegExp(r"""filename\*\s*=\s*([^']*)'[^']*'([^;]+)""", caseSensitive: false).firstMatch(value);
  if (extended != null) {
    final name = decode(extended.group(2)!.trim());
    if (name != null && name.isNotEmpty) {
      return name;
    }
  }
  final plain = RegExp(r'filename\s*=\s*("([^"]*)"|[^;]+)', caseSensitive: false).firstMatch(value);
  if (plain == null) {
    return null;
  }
  final name = decode((plain.group(2) ?? plain.group(1)!).trim());
  return name == null || name.isEmpty ? null : name;
}

/// Whether the `Content-Disposition` header [value] hands a file out: the forum's message pages have none.
bool isFileDisposition(String? value) {
  final kind = value?.split(';').first.trim().toLowerCase();
  return kind == 'attachment' || kind == 'inline';
}

/// A message page of the forum: its `message` and the link it leads to (`link`, absolute), if any.
typedef ForumAnswer = ({String message, String? link});

final _redirectRe = RegExp(r"""(?:window\.location\.href\s*=\s*|succeedhandle_\w*\(\s*)'([^']+)'""");

/// What the forum's message page [body] says: a whole page (`#messagetext`) or the AJAX one (`<root><![CDATA[…]]>`).
/// Null when [body] is no message page.
ForumAnswer? forumAnswerOf(String body, {required Uri base}) {
  var html = body;
  final cdata = RegExp(r'<!\[CDATA\[([\s\S]*?)\]\]>').firstMatch(body);
  if (cdata != null) {
    html = cdata.group(1)!;
  }
  final uh.Document doc;
  try {
    doc = parseHtmlDocument(html);
  } on Object {
    return null;
  }
  final box =
      doc.querySelector('#messagetext') ??
      doc.querySelector('.alert_error') ??
      doc.querySelector('.alert_info') ??
      doc.querySelector('.alert_right');
  if (box == null) {
    return null;
  }
  // The script in the paragraph (the redirect) is not of the words.
  final scripts = box.querySelectorAll('script');
  final redirect = scripts.map((e) => _redirectRe.firstMatch(e.text ?? '')?.group(1)).nonNulls.firstOrNull;
  for (final e in scripts) {
    e.remove();
  }
  final paragraph = box.querySelector('p');
  final message = (paragraph ?? box).text?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
  if (message.isEmpty) {
    return null;
  }
  final href = box
      .querySelectorAll('.alert_btnleft a[href], p a[href]')
      .map((e) => e.attributes['href']!.trim())
      .where((e) => e.isNotEmpty && !e.startsWith('javascript:') && !e.startsWith('#'))
      .firstOrNull;
  final link = href ?? redirect;
  return (message: message, link: link == null ? null : _absolute(link, base));
}

String? _absolute(String link, Uri base) {
  final uri = Uri.tryParse(link.replaceAll('&amp;', '&'));
  return uri == null ? null : '${base.resolveUri(uri)}';
}

/// What a file name may not hold unseen: the controls (C0, delete, C1), the marks of the text direction (U+061C,
/// U+200E, U+200F, U+202A to U+202E, U+2066 to U+2069) that make `photo<U+202E>gpj.exe` read `photoexe.jpg`, and the
/// characters of no width or blank (U+00AD, U+200B, U+2060 to U+2064, U+206A to U+206F, U+2800, U+3164, U+FEFF) that
/// push the real extension out of sight. The joiners (U+200C, U+200D) stay: emoji are made of them.
final _hiddenInNameRe = RegExp(
  r'[\x00-\x1f\x7f-\x9f\xad\u061c\u200b\u200e\u200f\u202a-\u202e\u2060-\u2064\u2066-\u206f\u2800\u3164\ufeff]',
);

/// The names Windows keeps for its devices, whatever follows the first dot (`nul.tar.gz` is `NUL`).
final _reservedNameRe = RegExp(
  r'^(con|prn|aux|nul|com[0-9\u00b9\u00b2\u00b3]|lpt[0-9\u00b9\u00b2\u00b3]|conin\$|conout\$)$',
  caseSensitive: false,
);

/// The name of a download as shown: [name] without the controls and the marks of the text direction, its spaces
/// collapsed.
String displayDownloadName(String name) => name.replaceAll(_hiddenInNameRe, '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// The name a download is saved as: [name] without the controls and the marks of the text direction, what a file name
/// may not hold replaced, not one of the names Windows keeps, at most 180 characters (the extension kept); [fallback]
/// when nothing is left.
String safeDownloadFileName(String name, {required String fallback}) {
  var cleaned = displayDownloadName(name).replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
  // A leading dot hides the file, trailing dots and spaces are dropped by Windows.
  String trimmed(String s) => s.replaceFirst(RegExp(r'^\.+'), '').replaceFirst(RegExp(r'[. ]+$'), '');
  cleaned = trimmed(cleaned);
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return fallback;
  }
  final dot = cleaned.indexOf('.');
  if (_reservedNameRe.hasMatch((dot < 0 ? cleaned : cleaned.substring(0, dot)).trimRight())) {
    cleaned = '_$cleaned';
  }
  const max = 180;
  if (cleaned.length > max) {
    final dot = cleaned.lastIndexOf('.');
    final ext = dot > 0 && cleaned.length - dot <= 16 ? cleaned.substring(dot) : '';
    var end = max - ext.length;
    // Not between the two halves of a character.
    if (end > 0 && (cleaned.codeUnitAt(end - 1) & 0xfc00) == 0xd800) {
      end--;
    }
    cleaned = trimmed(cleaned.substring(0, end)) + ext;
    if (cleaned.isEmpty) {
      return fallback;
    }
  }
  return cleaned;
}

/// The name and the size text the forum prints with the attachment link [link]: its text, and the `(36.73 KB, 下载次数:
/// 0)` beside it (`em.xg1` in the post) or the line under it (`dd > p` in the list below the post).
({String filename, String? sizeText}) attachmentLinkInfoOf(uh.Element link) {
  final filename = (link.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  String? sizeText;
  final span = link.parent;
  if (span != null && span.localName == 'span') {
    sizeText = span.querySelector('em.xg1')?.text;
  }
  if (sizeText == null) {
    uh.Element? dd = link;
    while (dd != null && dd.localName != 'dd') {
      dd = dd.parent;
    }
    sizeText = dd?.querySelectorAll('p').map((e) => e.text ?? '').where((e) => attachmentSizeOf(e) != null).firstOrNull;
  }
  return (filename: filename, sizeText: sizeText);
}
