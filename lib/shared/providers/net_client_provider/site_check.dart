import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/instance.dart';

/// What the web view of this device got by passing the browser check of the site in front of the forum (Cloudflare):
/// the cookie the site gave it, and the User-Agent the cookie was given to.
///
/// The site takes the cookie from the User-Agent that passed the check only, so the requests of the app to the forum
/// carry both for as long as the app holds one ([SiteCheck.apply]).
@immutable
final class SiteClearance {
  /// Constructor.
  const SiteClearance({required this.cookie, required this.userAgent});

  /// Value of the [SiteCheck.cookieName] cookie.
  final String cookie;

  /// The User-Agent of the web view that passed the check.
  final String userAgent;

  // What a cookie value may be made of (RFC 6265 `cookie-octet`): nothing that ends the pair or the header.
  static final _cookieValue = RegExp(r'^[\x21\x23-\x2B\x2D-\x3A\x3C-\x5B\x5D-\x7E]{1,4096}$');

  // Printable ASCII: nothing that ends the header.
  static final _headerValue = RegExp(r'^[\x20-\x7E]{1,1024}$');

  /// Whether both values can be sent as they are: a cookie value and a header value, nothing a header line ends with.
  ///
  /// Checked as they are sent ([SiteCheck.apply]), not trimmed first: a line break at the end of the User-Agent is one
  /// the client refuses to send, for every request to the forum and for as long as the value is held.
  bool get isValid => _cookieValue.hasMatch(cookie) && _headerValue.hasMatch(userAgent);

  /// As stored on this device ([SiteCheck.storageKey]).
  String encode() => jsonEncode({'cookie': cookie, 'userAgent': userAgent});

  /// What [encode] wrote, null for anything else.
  static SiteClearance? tryParse(String? stored) {
    if (stored == null || stored.isEmpty) {
      return null;
    }
    try {
      if (jsonDecode(stored) case {'cookie': final String cookie, 'userAgent': final String userAgent}) {
        final clearance = SiteClearance(cookie: cookie, userAgent: userAgent);
        return clearance.isValid ? clearance : null;
      }
    } on FormatException {
      // Not what this app stored: none.
    }
    return null;
  }
}

/// How an attempt to pass the browser check in the web view ended ([SiteCheckSolver]).
final class SiteCheckOutcome {
  /// The check was passed: what the web view got.
  const SiteCheckOutcome.passed(SiteClearance this.clearance) : shown = true;

  /// The web view was shown and the check not passed: closed by the user, the page not loaded, or the site asked the
  /// web view for no check at all. No check is started again on its own for a while ([SiteCheck.quietTime]).
  const SiteCheckOutcome.notPassed() : clearance = null, shown = true;

  /// The web view could not be shown now (the app is not in view, no web view on this device): nothing was asked of
  /// the user, the next refused request may ask.
  const SiteCheckOutcome.notShown() : clearance = null, shown = false;

  /// What the web view got, null when the check was not passed.
  final SiteClearance? clearance;

  /// Whether the web view was shown to the user.
  final bool shown;
}

/// Passes the browser check in a web view shown to the user: [page] is the page to load in it, on the forum.
typedef SiteCheckSolver = Future<SiteCheckOutcome> Function(Uri page);

/// The browser check of the site in front of the forum (Cloudflare), on the side of the app's requests.
///
/// The site answers a request it takes for a robot's with a page that only a browser can pass (`403` or `503` with
/// `cf-mitigated: challenge`). The app has a browser: its web view. When a request is refused this way, the check is
/// shown to the user in the web view once ([pass], through the [solver] of the app), the requests refused meanwhile
/// wait for it, and each is then sent again once with what the web view got ([SiteClearance], [apply]). A request that
/// is still refused is not sent a third time: what the web view got does not let the requests of the app through, and
/// no check is started on its own any more in this run of the app. Nor for [quietTime] after one the user closed.
/// The failure is then told as it was, with a button to try the check again.
///
/// Nothing here runs unless a request was refused by such a check, and nothing is added to a request unless the web
/// view passed one: without a check on the site, the requests leave as they always did.
///
/// While the app holds what the web view got, its requests to the forum carry the User-Agent of the web view instead
/// of the one of the settings. This takes the forum not to tie the session of an account to the User-Agent, which the
/// in-app browser already relies on: it signs in with the cookies the app's requests got, under the web view's own
/// User-Agent. The pages keep the desktop layout the app reads, asked for by `mobile=no` whatever the User-Agent.
///
/// One for the isolate, as the clients are many (`NetClientProvider.build`) and the web view is one. An isolate
/// without pages (the background message service) has no [solver]: it sends what the app stored ([restore]) and
/// takes a refusal as a failure.
abstract final class SiteCheck {
  /// The cookie the site gives a browser that passed its check.
  static const cookieName = 'cf_clearance';

  /// Name of the settings row holding what the web view got ([SiteClearance.encode]). Of this device alone: never in
  /// an export of the database.
  static const storageKey = 'siteCheckClearance';

  /// How long no check is started on its own after one that was shown and not passed: the user is not asked again
  /// for every request that fails meanwhile.
  static const quietTime = Duration(minutes: 10);

  /// Key of the request's extra holding the cookie the request was sent with ([apply]).
  static const _sentWithKey = 'tsdm_site_clearance';

  /// Key of the request's extra marking a request sent again after a check: it is not sent a third time.
  static const _retriedKey = 'tsdm_site_check_retry';

  static SiteClearance? _clearance;
  static Future<bool>? _running;
  static DateTime? _quietUntil;
  static Uri? _lastRefused;

  /// A check was passed and its request refused all the same: the next one would end the same way.
  static bool _noHelp = false;

  /// What the web view got, null when it passed no check or what it got was refused since.
  static SiteClearance? get clearance => _clearance;

  /// Shows the check in the web view; set by the app where it has one (`SiteCheckCoordinator`), null otherwise.
  static SiteCheckSolver? solver;

  /// Told what [clearance] became, for the app to store it; null when it was dropped.
  static void Function(SiteClearance? clearance)? onChanged;

  /// The time, replaced by the tests.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// Whether a check can be shown in this isolate: the failure of a refused request offers to pass it.
  static bool get canPass => solver != null;

  /// Take what the app stored ([SiteClearance.encode]) as what the web view got; none for anything else.
  static void restore(String? stored) => _clearance = SiteClearance.tryParse(stored);

  /// Forget everything (tests).
  @visibleForTesting
  static void reset() {
    _clearance = null;
    _running = null;
    _quietUntil = null;
    _lastRefused = null;
    _noHelp = false;
    solver = null;
    onChanged = null;
    now = DateTime.now;
  }

  /// Whether [uri] is behind the site: https to the forum or one of its own hosts (`*.tsdm39.com`), which the cookie
  /// of the site is for.
  static bool appliesTo(Uri uri) {
    if (uri.scheme != 'https') {
      return false;
    }
    final host = uri.host.toLowerCase();
    return host == baseHostAlt || host.endsWith('.$baseHostAlt');
  }

  /// Whether [response] is the site asking for a browser check instead of answering.
  static bool isChallenge(Response<dynamic>? response) {
    final status = response?.statusCode;
    if (status != 403 && status != 503) {
      return false;
    }
    // Read as a list: `Headers.value` throws for a header the answer names twice, and this is asked of the failure
    // of every request.
    return response?.headers['cf-mitigated']?.any((v) => v.toLowerCase() == 'challenge') ?? false;
  }

  static bool _isCookiePair(String pair) => pair.startsWith('$cookieName=');

  /// Send [options] with what the web view got, when it goes to the forum: the cookie of the site next to the cookies
  /// it has, and the User-Agent the cookie was given to in place of its own. Applied to what leaves, after every
  /// interceptor, and to every hop of a redirect (`PlainTransportGuard`).
  ///
  /// A cookie of the site left in the request by an earlier send is replaced (or removed, when none is held any
  /// more), never sent twice. Without anything to add or remove the request is left exactly as it is.
  static void apply(RequestOptions options) {
    if (!appliesTo(options.uri)) {
      return;
    }
    final clearance = _clearance;
    final cookieKey = options.headers.keys.where((k) => k.toLowerCase() == 'cookie').firstOrNull;
    final sent = cookieKey == null ? null : options.headers[cookieKey]?.toString();
    if (clearance == null && (sent == null || !sent.contains('$cookieName='))) {
      return;
    }
    final pairs = [
      ...?sent?.split(';').map((e) => e.trim()).where((e) => e.isNotEmpty && !_isCookiePair(e)),
      if (clearance != null) '$cookieName=${clearance.cookie}',
    ];
    if (pairs.isEmpty) {
      options.headers.remove(cookieKey);
    } else {
      options.headers[cookieKey ?? 'cookie'] = pairs.join('; ');
    }
    if (clearance == null) {
      return;
    }
    options.headers
      ..removeWhere((key, _) => key.toLowerCase() == 'user-agent')
      ..['user-agent'] = clearance.userAgent;
    options.extra = {...options.extra, _sentWithKey: clearance.cookie};
  }

  /// The request of [err] to send again, once: its answer was the site asking for a browser check, and the check is
  /// passed now. Null when the request is not to be sent again: the answer was something else, the check was not
  /// passed, or the request was sent again already.
  ///
  /// The check is passed by another request's check that ended meanwhile, by the one running (waited for), or by one
  /// started here ([pass]) unless the request is for a picture (a page full of pictures does not ask the user by
  /// itself), the user closed one lately ([quietTime]), one did not let the requests through, or the isolate has no
  /// web view.
  ///
  /// A request the site refused never reached the forum: sending it again writes nothing twice, a form included. A
  /// request whose body cannot be sent again (a stream) is not, though its check still runs for the next attempt.
  static Future<RequestOptions?> retryOf(DioException err) async {
    final options = err.requestOptions;
    if (!isChallenge(err.response) || !appliesTo(options.uri)) {
      return null;
    }
    final sentWith = options.extra[_sentWithKey];
    if (options.extra[_retriedKey] == true) {
      // Passed, and refused all the same: what the web view got does not let the requests of the app through.
      talker.warning('site check: still refused after the check, not sent again');
      if (_clearance != null && _clearance?.cookie == sentWith) {
        _set(null);
      }
      _noHelp = true;
      return null;
    }
    // Any path of the forum the site refuses will do for the check. Without the query the web view asks the forum
    // for the page of that path only: the query may name a vote or the address of a form.
    final uri = options.uri;
    _lastRefused = Uri(scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null, path: uri.path);
    var held = _clearance;
    if (held == null || held.cookie == sentWith) {
      if (held != null) {
        // Sent with it and refused: it ran out, or was given to another address of this device.
        talker.info('site check: what the web view got is refused, dropped');
        _set(null);
      }
      final running = _running;
      final passed = running != null ? await running : (_startsCheckFor(options) && await pass());
      held = _clearance;
      if (!passed || held == null) {
        return null;
      }
    }
    final data = _againOf(options.data);
    if (data == _notAgain) {
      return null;
    }
    return options.copyWith(data: data, extra: {...options.extra, _retriedKey: true});
  }

  static const _notAgain = Object();

  /// The body of a request as it can be sent a second time, [_notAgain] when it cannot.
  static Object? _againOf(Object? data) => switch (data) {
    // A form is read once: a copy of it reads its fields and files again.
    final FormData form => form.clone(),
    Stream<dynamic>() => _notAgain,
    _ => data,
  };

  /// Whether the refusal of [options] starts a check on its own.
  static bool _startsCheckFor(RequestOptions options) {
    if (solver == null || _noHelp) {
      return false;
    }
    if (_quietUntil case final until? when now().isBefore(until)) {
      return false;
    }
    // A picture is asked for with an `Accept` that starts with an image type (`NetClientProvider.getImage`); the
    // `Accept` of the pages names image types too, after `text/html` (the default of the settings, as a browser's).
    final accept = options.headers.entries
        .where((e) => e.key.toLowerCase() == 'accept')
        .map((e) => '${e.value}')
        .firstOrNull;
    return accept == null || !accept.trimLeft().toLowerCase().startsWith('image/');
  }

  /// Show the browser check to the user in the web view and take what it got; true when the check was passed.
  ///
  /// One at a time: while one runs, its end is what every caller gets. [byUser]: asked by the user (the button of a
  /// failure), so started whatever the earlier ones came to. [page] is the page to load, by default the path of the
  /// forum that was refused last.
  static Future<bool> pass({Uri? page, bool byUser = false}) {
    final running = _running;
    if (running != null) {
      return running;
    }
    final solve = solver;
    if (solve == null) {
      return Future.value(false);
    }
    if (!byUser) {
      if (_noHelp) {
        return Future.value(false);
      }
      if (_quietUntil case final until? when now().isBefore(until)) {
        return Future.value(false);
      }
    }
    final target = page ?? _lastRefused ?? Uri.parse('$baseUrl/forum.php');
    return _running = _solve(solve, target).whenComplete(() => _running = null);
  }

  static Future<bool> _solve(SiteCheckSolver solve, Uri page) async {
    SiteCheckOutcome outcome;
    try {
      outcome = await solve(page);
    } on Object catch (e, st) {
      talker.handle(e, st, 'site check: the web view failed');
      outcome = const SiteCheckOutcome.notShown();
    }
    final clearance = outcome.clearance;
    if (clearance == null || !clearance.isValid) {
      if (outcome.shown) {
        _quietUntil = now().add(quietTime);
      }
      talker.info('site check: not passed (shown: ${outcome.shown})');
      return false;
    }
    talker.info('site check: passed in the web view');
    _quietUntil = null;
    _set(clearance);
    return true;
  }

  static void _set(SiteClearance? clearance) {
    _clearance = clearance;
    try {
      onChanged?.call(clearance);
    } on Object catch (e, st) {
      talker.handle(e, st, 'site check: failed to store what the web view got');
    }
  }
}
