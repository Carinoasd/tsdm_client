import 'package:dio/dio.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/utils/git_info.dart';
import 'package:tsdm_client/utils/platform.dart';

/// The header that marks a request of the app to the forum.
///
/// The site in front of the forum (Cloudflare) cannot run its browser check in the app: a rule of the site that
/// leaves requests with this header out of the check keeps the app working when the check is on for browsers. Named
/// `X-Tsdmapp-*` so it never follows a redirect to another host, as the app's other headers
/// (`NetClientProvider`'s redirect handling drops them).
///
/// Not a secret: it only tells the app's traffic apart from a browser's. The site limits how fast it may come.
const tsdmAppClientHeader = 'X-Tsdmapp-Client';

/// The value of [tsdmAppClientHeader]: the app, its version and the platform, e.g. `tsdm_client/1.64.1+184 (android)`.
///
/// Kept out of the User-Agent: Discuz derives its auth key (the session cookie, the formhash) from the User-Agent, so a
/// change of it may log every account out.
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
/// attachments of the forum and the background message service all carry it.
final class ClientMarkerInterceptor extends Interceptor {
  /// Constructor.
  const ClientMarkerInterceptor();

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    addTsdmAppClientHeader(options);
    handler.next(options);
  }
}

/// Add [tsdmAppClientHeader] to [options] when it goes to the forum or one of its hosts and does not have it yet.
void addTsdmAppClientHeader(RequestOptions options) {
  final host = options.uri.host.toLowerCase();
  if (host != baseHostAlt && !host.endsWith('.$baseHostAlt')) {
    return;
  }
  if (options.headers.keys.any((k) => k.toLowerCase() == tsdmAppClientHeader.toLowerCase())) {
    return;
  }
  options.headers[tsdmAppClientHeader] = tsdmAppClientValue;
}
