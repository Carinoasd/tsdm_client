import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/site_check/utils/site_check_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/site_check.dart';
import 'package:tsdm_client/widgets/app_surface.dart';

/// Key of the button closing a [SiteCheckDialog].
const ValueKey<String> siteCheckCloseKey = ValueKey('site-check-close');

/// The browser check of the site in front of the forum, in a web view over the page whose request was refused.
///
/// Loads [page] (a page of the forum the site refuses) and looks at what the web view shows: while it is the check,
/// the user (or the check itself, most of the time) passes it; once it gave way to the forum's page, the dialog pops
/// with what the web view got ([SiteClearance]: the cookie of the site and the User-Agent it was given to), for the
/// requests of the app to be sent again with. It pops with null when the user closes it.
///
/// When the forum's page loads without any check, the web view has nothing to pass: the dialog says so instead of
/// closing at once, since the requests of the app stay refused. So it does when the check was passed and the web
/// view holds no cookie of the site the app can read.
class SiteCheckDialog extends StatefulWidget {
  /// Constructor.
  const SiteCheckDialog(this.page, {super.key});

  /// The page to load: on the forum, https.
  final Uri page;

  @override
  State<SiteCheckDialog> createState() => _SiteCheckDialogState();
}

class _SiteCheckDialogState extends State<SiteCheckDialog> {
  InAppWebViewController? _controller;

  /// Looks at the page every second: the check may give way to the forum's page without a load the web view tells.
  Timer? _timer;

  /// Loading progress of the page, 0 to 100.
  int _progress = 0;

  /// The page could not be loaded; cleared by the next load.
  bool _loadFailed = false;

  /// The forum's page loaded with nothing for the app to take: the site asked for no check
  /// ([SiteCheckPageState.notAsked]), or the check left no cookie the app can read
  /// ([SiteCheckPageState.cookieMissing]). Null while the web view is looked at.
  SiteCheckPageState? _nothing;

  /// Times in a row the page was the forum's without a cookie of the site: told after the second one, a page that
  /// just replaced the check may not be settled yet.
  int _nothingSeen = 0;

  /// The check was seen in this web view.
  bool _challengeSeen = false;

  bool _looking = false;
  bool _closed = false;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onCreated(InAppWebViewController controller) {
    _controller = controller;
    // Once, whatever the platform does: a view it made anew is looked at by the same timer.
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_look()));
  }

  /// The cookie of the site the web view holds for [location], the forum's page it shows; null when none. Read from
  /// the cookie store: the page cannot read it (`HttpOnly`).
  ///
  /// The site gives it as a partitioned cookie (`Partitioned`): kept for the forum's site as the site of the page on
  /// top, and told only when asked from a page of that site. On Windows the cookie store of the plugin asks from a
  /// hidden web view of its own that shows no page, and is told nothing of it: there the web view of the dialog,
  /// with the forum's page on top, is asked itself through its DevTools protocol ([siteCheckCookieOf]). The cookies
  /// of the page first, the cookies the page sends; then every cookie of the web view.
  Future<String?> _cookie(InAppWebViewController controller, Uri location) async {
    if (defaultTargetPlatform == TargetPlatform.windows) {
      for (final (method, parameters) in [
        (
          'Network.getCookies',
          <String, dynamic>{
            'urls': ['$location'],
          },
        ),
        ('Network.getAllCookies', null),
      ]) {
        try {
          final value = siteCheckCookieOf(
            await controller.callDevToolsProtocolMethod(methodName: method, parameters: parameters),
          );
          if (value != null) {
            return value;
          }
        } on Object catch (e, st) {
          talker.handle(e, st, 'site check: failed to ask the web view for its cookies ($method)');
        }
      }
    }
    final cookies = await CookieManager.instance().getCookies(url: WebUri.uri(location));
    for (final cookie in cookies) {
      final value = '${cookie.value ?? ''}';
      if (cookie.name == SiteCheck.cookieName && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  /// Look at the page in the web view and act on where it stands ([siteCheckPageStateOf]).
  Future<void> _look() async {
    final controller = _controller;
    if (controller == null || _looking || _closed || _nothing != null || !mounted) {
      return;
    }
    _looking = true;
    try {
      final probe = SiteCheckProbe.tryParse(await controller.evaluateJavascript(source: siteCheckProbeScript));
      if (probe?.isCheck ?? false) {
        _challengeSeen = true;
      }
      // The cookie only matters once the forum's page is there.
      final cookie = (probe != null && probe.isForumPage) ? await _cookie(controller, probe.location) : null;
      if (!mounted || _closed) {
        return;
      }
      final state = siteCheckPageStateOf(probe, cookie: cookie, challengeSeen: _challengeSeen);
      switch (state) {
        case SiteCheckPageState.loading || SiteCheckPageState.challenge:
          _nothingSeen = 0;
        case SiteCheckPageState.passed:
          // Trimmed here, where the value is taken: it is checked and sent exactly as held ([SiteClearance.isValid]).
          _close(SiteClearance(cookie: cookie!, userAgent: probe!.userAgent.trim()));
        case SiteCheckPageState.notAsked || SiteCheckPageState.cookieMissing:
          if (++_nothingSeen >= 2) {
            // The state alone goes to the log, nothing of the page.
            talker.warning('site check: nothing to take from the web view (${state.name})');
            _timer?.cancel();
            setState(() => _nothing = state);
          }
      }
    } on Object catch (e, st) {
      // A page going away while it is asked: the next look tells.
      talker.handle(e, st, 'failed to look at the page of the site check');
    } finally {
      _looking = false;
    }
  }

  void _close([SiteClearance? clearance]) {
    if (_closed || !mounted) {
      return;
    }
    _closed = true;
    _timer?.cancel();
    Navigator.of(context).pop(clearance);
  }

  /// The check and the page it gives way to are on the forum's site: the dialog shows nothing else.
  Future<NavigationActionPolicy> _onNavigation(InAppWebViewController controller, NavigationAction action) async {
    if (!action.isForMainFrame) {
      // The frames of the check itself.
      return NavigationActionPolicy.ALLOW;
    }
    final uri = action.request.url?.uriValue;
    if (uri == null || uri.scheme == 'about') {
      return NavigationActionPolicy.ALLOW;
    }
    final host = uri.host.toLowerCase();
    return host == baseHostAlt || host.endsWith('.$baseHostAlt')
        ? NavigationActionPolicy.ALLOW
        : NavigationActionPolicy.CANCEL;
  }

  void _update(VoidCallback change) {
    if (mounted && !_closed) {
      setState(change);
    }
  }

  Widget _buildMessage(BuildContext context, String message) => Center(
    child: SingleChildScrollView(
      padding: edgeInsetsL24T24R24B24,
      child: Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final tr = context.t.siteCheck;
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final nothing = _nothing;
    final showProgress = nothing == null && _progress < 100;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _close();
        }
      },
      child: Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: edgeInsetsL16T16R16B16,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 520, maxHeight: math.min(640, size.height)),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 16, top: 12, end: 8, bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: AppDialogTitle(icon: Icons.verified_user_outlined, title: tr.title, singleLine: true),
                    ),
                    IconButton(
                      key: siteCheckCloseKey,
                      icon: const Icon(Icons.close),
                      tooltip: context.t.general.close,
                      onPressed: _close,
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 2,
                child: showProgress
                    ? LinearProgressIndicator(value: _progress == 0 ? null : _progress / 100, minHeight: 2)
                    : null,
              ),
              Expanded(
                child: nothing != null
                    ? _buildMessage(context, nothing == SiteCheckPageState.cookieMissing ? tr.noCookie : tr.notAsked)
                    : InAppWebView(
                        initialUrlRequest: URLRequest(url: WebUri.uri(widget.page)),
                        initialSettings: InAppWebViewSettings(useShouldOverrideUrlLoading: true),
                        onWebViewCreated: _onCreated,
                        shouldOverrideUrlLoading: _onNavigation,
                        onProgressChanged: (_, progress) => _update(() => _progress = progress),
                        onLoadStart: (_, _) => _update(() => _loadFailed = false),
                        onLoadStop: (_, _) => unawaited(_look()),
                        // The web view stays: a load given up for the next one (the check reloading the page) is
                        // told as an error on some platforms, and the user can load the page again.
                        onReceivedError: (_, request, _) {
                          if (request.isForMainFrame ?? false) {
                            _update(() => _loadFailed = true);
                          }
                        },
                      ),
              ),
              if (nothing == null)
                Padding(
                  padding: edgeInsetsL16T12R16B12,
                  child: _loadFailed
                      ? Row(
                          children: [
                            Expanded(
                              child: Text(
                                tr.loadFailed,
                                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
                              ),
                            ),
                            sizedBoxW8H8,
                            TextButton(
                              onPressed: () async => _controller?.reload(),
                              child: Text(context.t.general.retry),
                            ),
                          ],
                        )
                      : Text(
                          tr.hint,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
