import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/uri.dart';
import 'package:tsdm_client/features/in_app_browser/utils/link_routing.dart';

/// Base URL of the forum's game center plugin (`plugin.php?id=gamecenter`).
const gameCenterBaseUrl = '$baseUrl/plugin.php?id=gamecenter';

/// Safe pattern for a game key (`snake`, `angel_survivors`, `merge1024`, etc.).
final _gameKeyRe = RegExp(r'^[a-zA-Z0-9_-]{1,64}$');

/// Safe pattern for a rank period (`d`, `w`, `a`, `c`, or short alphanumeric token).
final _periodRe = RegExp(r'^[a-zA-Z0-9_-]{1,16}$');

/// Safe pattern for a numeric or alphanumeric identifier (`cat`, `ghost`, `pkey`, `room`).
final _tokenRe = RegExp(r'^[a-zA-Z0-9_-]{1,32}$');

/// Whether [key] is a valid game center game key.
bool isValidGameKey(String? key) => key != null && _gameKeyRe.hasMatch(key);

/// Whether [value] is a safe short query token.
bool isValidGameCenterToken(String? value) => value != null && _tokenRe.hasMatch(value);

/// Build the lobby URL for optional category [cat].
String gameCenterLobbyUrl({String? cat}) {
  final query = <String, String>{
    'id': 'gamecenter',
    if (isValidGameCenterToken(cat)) 'cat': cat!,
  };
  return Uri.parse('$baseUrl/plugin.php').replace(queryParameters: query).toString();
}

/// Build the play page URL for [game], optionally targeting [mode] (`daily`), [ghost] record id, or [room] code.
String gameCenterPlayUrl({required String game, String? mode, String? ghost, String? room}) {
  final query = <String, String>{
    'id': 'gamecenter',
    'mod': 'play',
    'game': game,
    if (isValidGameCenterToken(mode)) 'mode': mode!,
    if (isValidGameCenterToken(ghost)) 'ghost': ghost!,
    if (isValidGameCenterToken(room)) 'room': room!,
  };
  return Uri.parse('$baseUrl/plugin.php').replace(queryParameters: query).toString();
}

/// Build the rank page URL for [game], optionally selecting [period] (`d`, `w`, `a`, `c`) and history [pkey].
String gameCenterRankUrl({required String game, String? period, String? pkey}) {
  final query = <String, String>{
    'id': 'gamecenter',
    'mod': 'rank',
    'game': game,
    if (period != null && _periodRe.hasMatch(period)) 'period': period,
    if (isValidGameCenterToken(pkey)) 'pkey': pkey!,
  };
  return Uri.parse('$baseUrl/plugin.php').replace(queryParameters: query).toString();
}

/// Resolve a relative asset URL from game center HTML (icon or avatar) against [baseUrl].
String? resolveGameCenterAssetUrl(String? raw) {
  final trimmed = raw?.trim() ?? '';
  if (trimmed.isEmpty) {
    return null;
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null) {
    return null;
  }
  if (uri.hasScheme) {
    return (uri.scheme == 'http' || uri.scheme == 'https') ? uri.toString() : null;
  }
  return Uri.parse('$baseUrl/').resolveUri(uri).toString();
}

/// Whether [uri] points to the forum's game center plugin (`plugin.php?id=gamecenter...`).
bool isGameCenterUri(Uri uri) {
  final host = uri.host.toLowerCase();
  if (uri.hasAuthority && host != baseHost && host != baseHostAlt) {
    return false;
  }
  final path = uri.path.toLowerCase();
  if (path != '/plugin.php' && path != 'plugin.php') {
    return false;
  }
  return uri.queryParameters['id'] == 'gamecenter';
}

/// What the embedded player does with a main-frame navigation that is not one of the game center's own pages.
enum GamePlayNavigation {
  /// Load it in the player.
  stay,

  /// A forum page the app has a screen for: open that screen.
  openInApp,

  /// A web page of another site: the external browser, the player has no address bar to tell the site.
  openExternal,

  /// A link of another app (`intent:`, `weixin:`...): not opened from a game.
  block,
}

/// What the player does with [uri], followed in its main frame. [initial] is the navigation of the game page itself,
/// before it has loaded (its redirects too): a forum page is then loaded even when the app has a screen for it.
GamePlayNavigation gamePlayNavigationOf(Uri uri, {bool initial = false}) {
  switch (browserNavigationOf(uri, mainFrame: true, initial: initial)) {
    case BrowserNavigationExternal():
      return GamePlayNavigation.block;
    case BrowserNavigationOpenInApp():
      return GamePlayNavigation.openInApp;
    case BrowserNavigationAllow():
      return isInAppBrowserUrl(uri) && !uri.isForumOrRelative
          ? GamePlayNavigation.openExternal
          : GamePlayNavigation.stay;
  }
}

/// CSS injected into the embedded game player to hide Discuz forum chrome and keep the game stage clean and responsive.
const String gameCenterCleanCss = '''
#toptb, #hd, #vmq, #pt, #ft, #frt, #scrolltop, #qmenu_menu, #plugin_menu,
.gc-foot, .gc-hero .gc-nav, .gc-note, #client_change_links {
  display: none !important;
}
html, body {
  margin: 0 !important;
  padding: 0 !important;
  min-width: 0 !important;
  width: 100% !important;
  overflow-x: hidden !important;
  overscroll-behavior: none !important;
  background: transparent !important;
}
#wp, .wp, #ct {
  width: 100% !important;
  max-width: 100% !important;
  min-width: 0 !important;
  margin: 0 !important;
  padding: 0 !important;
  border: 0 !important;
  box-shadow: none !important;
}
.gc {
  padding: 8px 10px 16px !important;
  max-width: 100% !important;
  box-sizing: border-box !important;
}
.gc-hero.gc-hero-sm {
  padding: 8px 12px !important;
  margin-bottom: 8px !important;
}
.gc-cols {
  display: flex !important;
  flex-direction: column !important;
  gap: 12px !important;
}
.gc-main, .gc-side {
  width: 100% !important;
  max-width: 100% !important;
  min-width: 0 !important;
}
#gc-stage {
  max-width: 100% !important;
  overflow-x: auto !important;
  overscroll-behavior: contain !important;
  -webkit-user-select: none;
  user-select: none;
}
''';

/// JavaScript that injects [gameCenterCleanCss] and ensures a mobile viewport meta tag exists on the game page.
const String gameCenterCleanScript = '''
(function() {
  try {
    var vp = document.querySelector('meta[name="viewport"]');
    if (!vp) {
      vp = document.createElement('meta');
      vp.name = 'viewport';
      vp.content = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no';
      (document.head || document.documentElement).appendChild(vp);
    }
    var styleId = 'tsdm-app-gc-clean';
    if (!document.getElementById(styleId)) {
      var style = document.createElement('style');
      style.id = styleId;
      style.textContent = __GC_CSS__;
      (document.head || document.documentElement).appendChild(style);
    }
  } catch (e) {}
})();
''';

/// Build the executable JS snippet for cleaning the game page chrome.
String buildGameCenterCleanScript() {
  final escaped = gameCenterCleanCss.replaceAll(r'\', r'\\').replaceAll('`', r'\`').replaceAll(r'$', r'\$');
  return gameCenterCleanScript.replaceFirst('__GC_CSS__', '`$escaped`');
}
