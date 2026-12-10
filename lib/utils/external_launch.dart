import 'package:tsdm_client/instance.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:url_launcher/url_launcher_string.dart';

/// Schemes a link may be handed to another app with: web pages and mail, and the ones the forum itself takes in
/// `[url]` (the downloads and calls of a resource forum: `magnet:`, `ed2k://`, `thunder://`, `ftp://`…, see
/// `_urlSchemeRe` in `post_bbcode.dart`), opened by whatever the user installed for them.
const externalLaunchSchemes = {
  'http',
  'https',
  'mailto',
  'magnet',
  'ed2k',
  'thunder',
  'ftp',
  'tel',
  'gopher',
  'news',
  'telnet',
  'rtsp',
  'mms',
  'callto',
  'bctp',
  'qqdl',
  'synacast',
};

/// Schemes never handed to another app, even where the links of other apps are ([mayLaunchExternally] with
/// `appSchemes`): local files and shares, the platform's own intents and handlers, scripts and inline documents.
const _neverLaunchedSchemes = {
  'file',
  'content',
  'intent',
  'javascript',
  'vbscript',
  'data',
  'blob',
  'about',
  'smb',
  'jar',
  'shell',
  'search',
  'search-ms',
};

/// Whether [uri] may be handed to another app: an absolute url of a scheme in [externalLaunchSchemes].
///
/// With [appSchemes] (the in-app browser on a phone, where a web page links its app: `weixin://`, `market://`) any
/// other scheme is let through too, except [_neverLaunchedSchemes] and the Windows handlers (`ms-*`).
///
/// A url without a scheme is not: it is the forum's, and opens in the app.
bool mayLaunchExternally(Uri uri, {bool appSchemes = false}) {
  if (!uri.hasScheme) {
    return false;
  }
  final scheme = uri.scheme.toLowerCase();
  if (externalLaunchSchemes.contains(scheme)) {
    return true;
  }
  return appSchemes && !_neverLaunchedSchemes.contains(scheme) && !scheme.startsWith('ms-');
}

/// The scheme a written link starts with (`ed2k` of `ed2k://…`), in its first group.
final _leadingSchemeRe = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.\-]*):');

/// [link] as [Uri.tryParse] reads it; for a link of a scheme handed to another app ([externalLaunchSchemes]) that
/// [Uri.tryParse] refuses, the link with its square brackets escaped.
///
/// The file name of an `ed2k://` link often holds square brackets (`ed2k://|file|[Group] Name [1080p].mkv|…|/`), and
/// a `[` after `//` reads as the start of an IPv6 host, so the link does not parse at all. Escaped, it parses with its
/// scheme, which is all the parsed form decides (where the link goes); the link is still handed over as written
/// ([externalLaunchTarget]). A web page (`http`, `https`) is never changed this way: one that does not parse stays
/// unopened, as before.
Uri? parseLinkForLaunch(String link) {
  final uri = Uri.tryParse(link);
  if (uri != null) {
    return uri;
  }
  final scheme = _leadingSchemeRe.firstMatch(link.trim())?.group(1)?.toLowerCase();
  if (scheme == null || scheme == 'http' || scheme == 'https' || !externalLaunchSchemes.contains(scheme)) {
    return null;
  }
  return Uri.tryParse(link.trim().replaceAll('[', '%5B').replaceAll(']', '%5D'));
}

/// The link handed to another app for [uri], the parsed form of [original] (the link as written, when known).
///
/// A [Uri] lower-cases its host and percent-encodes what a host may not hold: `thunder://QUFodHRw…` (base64, its case
/// matters) became `thunder://qufodhrw…` and `ed2k://|file|Name.mkv|…|/` became `ed2k://%7Cfile%7Cname.mkv…`, which the
/// download apps cannot open. A link of another scheme than the web's is therefore handed over as written: [original]
/// trimmed, when it has the scheme of [uri] and no control character. A web page (`http`, `https`) is handed over as
/// [uri] says, as before.
String externalLaunchTarget(Uri uri, String? original) {
  final scheme = uri.scheme.toLowerCase();
  final s = original?.trim();
  if (s == null || scheme == 'http' || scheme == 'https' || s.codeUnits.any((c) => c < 0x20 || c == 0x7f)) {
    return '$uri';
  }
  final colon = s.indexOf(':');
  return colon > 0 && s.substring(0, colon).toLowerCase() == scheme ? s : '$uri';
}

/// Hand [uri] to the app that opens it ([LaunchMode.externalApplication]) when [mayLaunchExternally]; otherwise do
/// nothing (logged) and return false. [original] is the link as written, handed over instead of [uri] where the parsing
/// changed it ([externalLaunchTarget]).
///
/// Also false, never thrown, where no app took the link (none is installed for its scheme, or the system declined it);
/// a caller tells that apart from a link not handed over with [mayLaunchExternally].
Future<bool> launchExternalUrl(Uri uri, {bool appSchemes = false, String? original}) async {
  if (!mayLaunchExternally(uri, appSchemes: appSchemes)) {
    talker.warning('not launching a link of scheme "${uri.scheme}"');
    return false;
  }
  final target = externalLaunchTarget(uri, original);
  if (target == '$uri') {
    return _launchParsed(uri);
  }
  try {
    if (await launchUrlString(target, mode: LaunchMode.externalApplication)) {
      return true;
    }
    // A platform that cannot take the link as written (iOS and macOS parse it with `URL(string:)`, which refuses the
    // `|` of an `ed2k://` link): the parsed form, which opens even if changed.
  } on Object catch (e) {
    talker.warning('launching a link as written failed (scheme=${uri.scheme}): $e');
  }
  return _launchParsed(uri);
}

/// Hand [uri] as parsed to the app that opens it; false where none took it.
///
/// iOS, macOS and Windows answer false when nothing opens the scheme (a `magnet:` link with no download app), and throw
/// on other errors (a link they cannot read); Android and Linux throw for both (`ACTIVITY_NOT_FOUND`, `Launch Error`).
/// None of it is an error of the app: thrown out of a tap, it would reach the uncaught error handler, and the next
/// start would ask about an error of the last run. So whatever is thrown answers false, not one code of one platform.
Future<bool> _launchParsed(Uri uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } on Object catch (e) {
    talker.warning('launching a link failed (scheme=${uri.scheme}): $e');
    return false;
  }
}
