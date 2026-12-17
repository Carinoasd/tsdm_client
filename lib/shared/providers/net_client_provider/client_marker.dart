import 'package:dio/dio.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/utils/git_info.dart';
import 'package:tsdm_client/utils/platform.dart';

/// The header that marks a request of the app to the forum.
///
/// The site in front of the forum (Cloudflare) cannot run its browser check in the app: a rule of the site that
/// leaves requests with this header out of the check keeps the app working when the check is on for browsers. Named
/// `X-Tsdmapp-*` so it never follows a redirect to another host, as the app's other headers (`PlainTransportGuard`
/// and the Kotlin client of Android drop them there).
///
/// Not a secret: it only tells the app's traffic apart from a browser's. The site limits how fast it may come.
const tsdmAppClientHeader = 'X-Tsdmapp-Client';

/// The value of [tsdmAppClientHeader]: the app, its version and the platform, e.g. `tsdm_client/1.64.1+184 (android)`.
///
/// Kept out of the User-Agent: that one is the user's setting, or the web view's once it passed the site's check
/// (`SiteCheck`), and the forum reads it for its own checks (robots); a header of its own is what a rule of the site
/// matches whatever the User-Agent is. (The forum's auth key, which the login cookie and the formhash depend on, is
/// made of its configured key and the `saltkey` cookie, not of the User-Agent.)
final String tsdmAppClientValue = 'tsdm_client/$appVersion ($_platform)';

String get _platform => isAndroid
    ? 'android'
    : isIOS
    ? 'ios'
    : isWindows
    ? 'windows'
    : isMacOS
    ? 'macos'
    : isLinux
    ? 'linux'
    : 'other';

/// Adds [tsdmAppClientHeader] to every request to the forum and its own hosts (`*.tsdm39.com`: the image host of
/// medals and titles is behind the same site), and to no other host.
///
/// Added to every client the app builds (`SettingsRepository.buildDefaultDio`), so the pages, the images and
/// attachments of the forum and the background message service all carry it. A redirect the app follows itself is
/// marked hop by hop ([markTsdmAppClientHop]).
final class ClientMarkerInterceptor extends Interceptor {
  /// Constructor.
  const ClientMarkerInterceptor();

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    addTsdmAppClientHeader(options);
    handler.next(options);
  }
}

/// Whether [host] is behind the site the marker is for: the forum's host or one of its own (`*.tsdm39.com`).
bool isTsdmAppClientHost(String host) {
  final h = host.toLowerCase();
  return h == baseHostAlt || h.endsWith('.$baseHostAlt');
}

bool _isMarker(String header) => header.toLowerCase() == tsdmAppClientHeader.toLowerCase();

/// Add [tsdmAppClientHeader] to [options] when it goes to the forum or one of its hosts and does not have it yet.
void addTsdmAppClientHeader(RequestOptions options) {
  if (!isTsdmAppClientHost(options.uri.host)) {
    return;
  }
  if (options.headers.keys.any(_isMarker)) {
    return;
  }
  options.headers[tsdmAppClientHeader] = tsdmAppClientValue;
}

/// Mark [hop], the next request of a redirect, by where it goes: with [tsdmAppClientHeader] over https to the forum
/// or one of its hosts, without it anywhere else.
///
/// A hop is sent with the headers of the request before it, less the session when it leaves the host that was asked
/// for; the marker goes with the session then, being one of the app's `X-Tsdmapp-*` headers. It is no part of the
/// session though: a redirect between the forum's hosts (`www.` to `img.`) without it would be taken for a browser
/// by the site, and a redirect that left the forum's hosts and came back as well. Called for every hop by the
/// transport that follows the redirects itself (`PlainTransportGuard`): over dart:io, and for the Kotlin client of
/// Android, whose requests to the forum are followed there hop by hop as well (each hop is signed for its own url,
/// `RequestSignTransport`).
void markTsdmAppClientHop(RequestOptions hop) {
  final uri = hop.uri;
  if (uri.scheme == 'https' && isTsdmAppClientHost(uri.host)) {
    addTsdmAppClientHeader(hop);
    return;
  }
  hop.headers.removeWhere((key, _) => _isMarker(key));
}
