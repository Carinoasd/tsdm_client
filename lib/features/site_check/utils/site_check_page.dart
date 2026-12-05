import 'dart:convert';

import 'package:tsdm_client/shared/providers/net_client_provider/site_check.dart';

/// JavaScript evaluated in the page of the check's web view: where the page is, whether it finished loading, whether
/// it is the browser check itself, and the User-Agent of the web view; answered as a JSON text
/// ([SiteCheckProbe.tryParse]).
///
/// The page of the check defines `window._cf_chl_opt` (the options of Cloudflare's challenge platform) whatever kind
/// of check it runs; a page of the forum does not.
const siteCheckProbeScript = '''
(function () {
  try {
    return JSON.stringify({
      href: String(location.href),
      ready: document.readyState === 'complete',
      challenge: typeof window._cf_chl_opt !== 'undefined',
      userAgent: String(navigator.userAgent)
    });
  } catch (e) {
    return null;
  }
})();
''';

/// What [siteCheckProbeScript] told of the page in the web view.
final class SiteCheckProbe {
  /// Constructor.
  const SiteCheckProbe({
    required this.location,
    required this.ready,
    required this.challenge,
    required this.userAgent,
  });

  /// The address of the page.
  final Uri location;

  /// Whether the page finished loading.
  final bool ready;

  /// Whether the page is the browser check itself.
  final bool challenge;

  /// The User-Agent of the web view.
  final String userAgent;

  /// Whether the page is the browser check, on the forum's site.
  bool get isCheck => challenge && SiteCheck.appliesTo(location);

  /// Whether the page is one of the forum's, loaded, and not the check: what the check gives way to.
  bool get isForumPage => ready && !challenge && SiteCheck.appliesTo(location);

  /// The answer of the script as the web view hands it over: the JSON text (a platform may hand it over encoded once
  /// more) or the map itself. Null for anything else: a page that is going away, a script that failed.
  static SiteCheckProbe? tryParse(Object? raw) {
    var value = raw;
    for (var i = 0; i < 2 && value is String; i++) {
      try {
        value = jsonDecode(value);
      } on FormatException {
        return null;
      }
    }
    if (value case {
      'href': final String href,
      'ready': final bool ready,
      'challenge': final bool challenge,
      'userAgent': final String userAgent,
    }) {
      final location = Uri.tryParse(href);
      if (location == null) {
        return null;
      }
      return SiteCheckProbe(location: location, ready: ready, challenge: challenge, userAgent: userAgent);
    }
    return null;
  }
}

/// Where the web view stands with the browser check.
enum SiteCheckPageState {
  /// Nothing to tell yet: the page is loading, or is not one of the forum's.
  loading,

  /// The page is the check: running by itself, or waiting for the user.
  challenge,

  /// The check gave way to a page of the forum, and the web view holds the cookie of the site.
  passed,

  /// A page of the forum loaded and the web view holds no cookie of the site: the site asked the web view for no
  /// check, though it refused the request of the app.
  notAsked,

  /// The check was there and gave way to a page of the forum, yet the web view holds no cookie of the site the app
  /// can read: passed, with nothing for the requests of the app to carry.
  cookieMissing,
}

/// Where the web view stands, from what the page told ([probe], null when it told nothing), the [cookie] of the
/// site the web view holds for it (`SiteCheck.cookieName`, null when none), and whether the check was seen in this
/// web view before ([challengeSeen]).
///
/// A cookie alone says nothing: one of an earlier check stays in the web view while the site asks for a new check.
/// Only a page of the forum that is not the check tells that the cookie held now is one the site takes.
SiteCheckPageState siteCheckPageStateOf(
  SiteCheckProbe? probe, {
  required String? cookie,
  required bool challengeSeen,
}) {
  if (probe == null || !SiteCheck.appliesTo(probe.location)) {
    return SiteCheckPageState.loading;
  }
  if (probe.challenge) {
    return SiteCheckPageState.challenge;
  }
  if (!probe.ready) {
    return SiteCheckPageState.loading;
  }
  if (cookie != null && cookie.isNotEmpty) {
    return SiteCheckPageState.passed;
  }
  return challengeSeen ? SiteCheckPageState.cookieMissing : SiteCheckPageState.notAsked;
}

/// The value of the cookie of the site ([SiteCheck.cookieName]) in what the DevTools protocol of the web view answered
/// for its cookies (`Network.getCookies`, `Network.getAllCookies`: `{"cookies": [{"name", "value", "domain",
/// "expires", ...}]}`); null when it holds none for the forum's site, or the answer is not that.
///
/// The one that expires last when there are several: an earlier one may be left beside it.
String? siteCheckCookieOf(Object? answer) {
  if (answer case {'cookies': final List<dynamic> cookies}) {
    String? found;
    var foundExpires = 0.0;
    for (final cookie in cookies) {
      if (cookie case {
        'name': SiteCheck.cookieName,
        'value': final String value,
        'domain': final String domain,
      } when value.isNotEmpty && _isForumDomain(domain)) {
        // Seconds since the epoch; -1 for a cookie that lasts as long as the web view runs.
        final expires = switch (cookie['expires']) {
          final num n when n > 0 => n.toDouble(),
          _ => 0.0,
        };
        if (found == null || expires > foundExpires) {
          found = value;
          foundExpires = expires;
        }
      }
    }
    return found;
  }
  return null;
}

/// Whether a cookie of [domain] (a host, or a domain with a leading dot) is one of the forum's site.
bool _isForumDomain(String domain) {
  final host = domain.startsWith('.') ? domain.substring(1) : domain;
  return host.isNotEmpty && SiteCheck.appliesTo(Uri(scheme: 'https', host: host));
}
