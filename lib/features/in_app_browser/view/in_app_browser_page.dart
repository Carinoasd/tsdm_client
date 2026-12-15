import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/attachment_download/utils/attachment_protocol.dart';
import 'package:tsdm_client/features/attachment_download/widgets/attachment_download_actions.dart';
import 'package:tsdm_client/features/in_app_browser/utils/forum_cookies.dart';
import 'package:tsdm_client/features/in_app_browser/utils/link_routing.dart';
import 'package:tsdm_client/features/in_app_browser/widgets/browser_host_title.dart';
import 'package:tsdm_client/features/keyboard/utils/focus_through_reload.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/utils/browser_launcher.dart';
import 'package:tsdm_client/utils/clipboard.dart';
import 'package:tsdm_client/utils/external_launch.dart';
import 'package:tsdm_client/utils/platform.dart';
import 'package:tsdm_client/utils/show_toast.dart';

enum _MenuAction { openExternal, copyUrl }

/// A web page in the app: the forum pages the app has no screen for, signed in with the account in use, and the other
/// links when the settings ask for it.
///
/// The web view's forum cookies are replaced by those of the account in use before the first page loads, so the page
/// is never shown as an earlier account. A forum page the app has a screen for, followed from here, opens in the app.
class InAppBrowserPage extends StatefulWidget {
  /// Constructor.
  const InAppBrowserPage(this.url, {this.guest = false, super.key});

  /// The page to open, absolute `http` or `https` ([isInAppBrowserUrl]); anything else is not loaded.
  final Uri? url;

  /// Open the page signed out: the forum cookies are removed and none is put back (the sign up and the lost password
  /// pages, which the forum does not show to an account).
  final bool guest;

  @override
  State<InAppBrowserPage> createState() => _InAppBrowserPageState();
}

class _InAppBrowserPageState extends State<InAppBrowserPage> {
  InAppWebViewController? _controller;

  /// The page in view.
  late Uri _url = widget.url ?? Uri();

  /// Loading progress, 0 to 100.
  int _progress = 0;

  bool _canGoBack = false;
  bool _canGoForward = false;

  /// The focus of the app bar's history buttons and of its refresh, for [_keepHistoryFocus]: held here, the focus a
  /// button turned off hands on goes to a node the page knows.
  final _backFocus = FocusNode(debugLabel: 'in-app browser back');
  final _forwardFocus = FocusNode(debugLabel: 'in-app browser forward');
  final _refreshFocus = FocusNode(debugLabel: 'in-app browser refresh');

  /// The page the browser was opened with has not loaded yet: its navigation (and redirects) is not taken to the app.
  bool _initialPending = true;

  @override
  void dispose() {
    _backFocus.dispose();
    _forwardFocus.dispose();
    _refreshFocus.dispose();
    super.dispose();
  }

  /// Replace the forum cookies of the web view with the session of the account in use, none for a [InAppBrowserPage.guest]
  /// page.
  Future<void> _prepareCookies() async {
    final manager = CookieManager.instance();
    try {
      for (final host in forumHosts) {
        for (final domain in forumCookieDomains) {
          await manager.deleteCookies(url: WebUri('https://$host/'), domain: domain);
        }
      }
      final provider = getIt.get<CookieProvider>();
      if (widget.guest || provider.userLoginInfo.uid == null) {
        return;
      }
      for (final c in await forumWebViewCookies(provider)) {
        await manager.setCookie(
          url: WebUri.uri(c.url),
          name: c.name,
          value: c.value,
          domain: c.domain,
          path: c.path,
          isSecure: c.secure,
          isHttpOnly: c.httpOnly,
        );
      }
    } on Object catch (e, st) {
      // The page still loads, as a guest.
      talker.handle(e, st, 'failed to prepare the forum cookies of the in-app browser');
    }
  }

  Future<void> _onCreated(InAppWebViewController controller) async {
    _controller = controller;
    await _prepareCookies();
    if (!mounted) {
      return;
    }
    await controller.loadUrl(urlRequest: URLRequest(url: WebUri.uri(_url)));
  }

  Future<NavigationActionPolicy> _onNavigation(InAppWebViewController controller, NavigationAction action) async {
    final url = action.request.url;
    if (url == null) {
      return NavigationActionPolicy.ALLOW;
    }
    final uri = Uri.tryParse('$url');
    if (uri == null) {
      return NavigationActionPolicy.CANCEL;
    }
    final mainFrame = action.isForMainFrame;
    // The page asked for and its redirects stay here, also when the app has a screen for them.
    switch (browserNavigationOf(uri, mainFrame: mainFrame, initial: _initialPending)) {
      case BrowserNavigationAllow():
        return NavigationActionPolicy.ALLOW;
      // Signed out, the pages a guest goes on to (the new account the forum logged in after signing up) are not the
      // app's account: they stay here.
      case BrowserNavigationOpenInApp() when widget.guest:
        return NavigationActionPolicy.ALLOW;
      case BrowserNavigationOpenInApp():
        if (mounted) {
          unawaited(context.dispatchAsUrl('$uri'));
        }
        return NavigationActionPolicy.CANCEL;
      case BrowserNavigationExternal():
        // Only when the user followed the link: a page must not start other apps on its own.
        final byUser = userStartedNavigation(
          hasGesture: action.hasGesture,
          linkActivated: action.navigationType == NavigationType.LINK_ACTIVATED,
        );
        if (byUser) {
          unawaited(_launchOtherApp(controller, uri, original: url.rawValue));
        }
        return NavigationActionPolicy.CANCEL;
    }
  }

  void _update(VoidCallback change) {
    if (mounted) {
      setState(change);
    }
  }

  Future<void> _updateHistory(InAppWebViewController controller, WebUri? url) async {
    final back = await controller.canGoBack();
    final forward = await controller.canGoForward();
    if (!mounted) {
      return;
    }
    _keepHistoryFocus(back: back, forward: forward);
    setState(() {
      if (url != null) {
        _url = url.uriValue;
      }
      _canGoBack = back;
      _canGoForward = forward;
    });
  }

  /// Called ahead of a history update, [back] and [forward] as it leaves the web view: Back (at the first page) or
  /// Forward (at the last) it turns off while that one holds the keyboard focus hands the focus, once the buttons are
  /// rebuilt, to the other one when that one is on, else to Refresh, so the next Enter goes on through the history, or
  /// reloads.
  ///
  /// Left to Flutter, a button turned off hands its focus to the control focused before it, often Close, where the
  /// next Enter closes the page. A click or a tap focuses none of the buttons: nothing changes then.
  void _keepHistoryFocus({required bool back, required bool forward}) {
    final FocusNode from;
    if (_canGoBack && !back && _backFocus.hasPrimaryFocus) {
      from = _backFocus;
    } else if (_canGoForward && !forward && _forwardFocus.hasPrimaryFocus) {
      from = _forwardFocus;
    } else {
      return;
    }
    final page = from.enclosingScope;
    if (page == null) {
      return;
    }
    final other = from == _backFocus ? _forwardFocus : _backFocus;
    // The page forgets the controls focused before, so the button turned off hands its focus to the page itself. Found
    // on the page after the rebuild, the focus is the button's to hand on; found anywhere else, the user moved it
    // meanwhile (a Tab before the rebuild) and it is left there.
    forgetEarlierFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // After the rebuild's own focus change, applied in a microtask scheduled during the build, before this one.
      scheduleMicrotask(() {
        if (!mounted || !page.hasPrimaryFocus) {
          return;
        }
        // The other one only when it is built and on: a button turned off cannot take the focus.
        (other.parent != null && other.canRequestFocus ? other : _refreshFocus).requestFocus();
      });
    });
  }

  /// Open [uri], a link of another app ([externalLaunchOf]), handed over as the page wrote it ([original], see
  /// `externalLaunchTarget`).
  Future<void> _launchOtherApp(InAppWebViewController controller, Uri uri, {String? original}) async {
    switch (externalLaunchOf(uri)) {
      case ExternalLaunchApp(:final uri):
        try {
          // The link of an app on a phone (`weixin://`, `market://`); on a desktop only the schemes of web pages, mail
          // and the forum's downloads: a Windows handler (`ms-*`) or a file is never started from a web page.
          await launchExternalUrl(uri, appSchemes: isAndroid || isIOS, original: original);
        } on Object catch (e, st) {
          talker.handle(e, st, 'failed to launch a link of another app (scheme=${uri.scheme})');
        }
      case ExternalLaunchFallback(:final uri):
        // A program load is not seen by the navigation check (Android): a page the app has opens in the app here,
        // but for a signed out page, which keeps every forum page in the web view.
        if (!widget.guest && browserNavigationOf(uri, mainFrame: true) is BrowserNavigationOpenInApp) {
          if (mounted) {
            await context.dispatchAsUrl('$uri');
          }
          return;
        }
        await controller.loadUrl(urlRequest: URLRequest(url: WebUri.uri(uri)));
      case ExternalLaunchNone():
        break;
    }
  }

  /// Open [uri], a web page, in the external browser.
  Future<void> _openExternal(Uri uri) async {
    var launched = false;
    try {
      launched = await openInExternalBrowser(uri);
    } on Object catch (e, st) {
      talker.handle(e, st, 'failed to open the in-app browser page externally');
    }
    if (!launched && mounted) {
      showSnackBar(context: context, message: context.t.openInAppPage.browserLaunchFailed, clearPrevious: true);
    }
  }

  /// The page in view again, as the app bar's refresh asks; nothing before the web view is created.
  Future<void> _reload() async => _controller?.reload();

  // F5 and Ctrl+R do what the refresh button of the app bar does.
  @override
  Widget build(BuildContext context) => KeyboardPageActions(onRefresh: _reload, child: _buildPage(context));

  Widget _buildPage(BuildContext context) {
    final tr = context.t.inAppBrowserPage;
    final valid = isInAppBrowserUrl(widget.url);
    return PopScope(
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) {
          await _controller?.goBack();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          // Closes the page at once; the back key and gesture go back in the web view first.
          leading: CloseButton(onPressed: () => Navigator.of(context).pop()),
          // The host of the page, never its title ([browserTitleOf]).
          title: BrowserHostTitle(browserTitleOf(_url)),
          actions: [
            if (valid) ...[
              IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: tr.back,
                focusNode: _backFocus,
                onPressed: _canGoBack ? () async => _controller?.goBack() : null,
              ),
              IconButton(
                icon: const Icon(Icons.arrow_forward),
                tooltip: tr.forward,
                focusNode: _forwardFocus,
                onPressed: _canGoForward ? () async => _controller?.goForward() : null,
              ),
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: tr.refresh,
                focusNode: _refreshFocus,
                onPressed: _reload,
              ),
              PopupMenuButton<_MenuAction>(
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: _MenuAction.openExternal,
                    child: ListTile(leading: const Icon(Icons.open_in_browser), title: Text(tr.openExternal)),
                  ),
                  PopupMenuItem(
                    value: _MenuAction.copyUrl,
                    child: ListTile(leading: const Icon(Icons.copy_outlined), title: Text(tr.copyUrl)),
                  ),
                ],
                onSelected: (action) async => switch (action) {
                  _MenuAction.openExternal => _openExternal(_url),
                  _MenuAction.copyUrl => copyToClipboard(context, '$_url'),
                },
              ),
            ],
          ],
          // The slot of the progress bar is kept while no page loads: an app bar with a bottom and one without are
          // built as different trees, and the buttons above it, made anew, would lose the keyboard focus (Close and
          // the menu have no focus node of the page's own). Kept, the page does not shift as loads come and go.
          bottom: valid
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: _progress < 100
                      ? LinearProgressIndicator(value: _progress == 0 ? null : _progress / 100, minHeight: 2)
                      : const SizedBox(height: 2),
                )
              : null,
        ),
        body: SafeArea(
          top: false,
          child: !valid
              ? Center(child: Text(context.t.openInAppPage.invalidBrowserLink))
              : InAppWebView(
                  initialSettings: InAppWebViewSettings(useShouldOverrideUrlLoading: true),
                  onWebViewCreated: _onCreated,
                  shouldOverrideUrlLoading: _onNavigation,
                  onProgressChanged: (_, progress) => _update(() => _progress = progress),
                  onLoadStop: (controller, url) async {
                    _initialPending = false;
                    await _updateHistory(controller, url);
                  },
                  // A page that failed to load may never stop loading on some platforms.
                  onReceivedError: (_, request, _) {
                    if (request.isForMainFrame ?? false) {
                      _initialPending = false;
                    }
                  },
                  onUpdateVisitedHistory: (controller, url, _) async => _updateHistory(controller, url),
                  // The web view does not save files, except on Windows: there WebView2 keeps its own download (signed
                  // in by the cookies `_prepareCookies` put in, saved to its default folder), because the Windows
                  // plugin has no download event and this is never called. Elsewhere an attachment of the forum goes
                  // to the app's downloads, sent with the account's session as a tap on it in a post is: the external
                  // browser has none. Any other download, and any of a guest page, goes to the external browser
                  // ([browserDownloadInApp]). On iOS and macOS the request carries the final URL after redirects, so a
                  // download the forum redirects to a storage host is not recognised and goes to the external browser,
                  // as before.
                  // Named by the answer's header first: before Android 14 the platform's guess
                  // (`URLUtil.guessFileName`) misreads the forum's `filename="%E6…"; filename*=…` as `forum.bin` or
                  // `forum.php`, or leaves the name percent-encoded. Its length lets the data saver ask first for a
                  // large one, as for a tap in a post.
                  onDownloadStartRequest: (_, request) async =>
                      browserDownloadInApp('${request.url}', guest: widget.guest)
                      ? downloadAttachment(
                          context,
                          '${request.url}',
                          filename:
                              filenameOfContentDisposition(request.contentDisposition) ?? request.suggestedFilename,
                          size: request.contentLength > 0 ? request.contentLength : null,
                        )
                      : _openExternal(request.url.uriValue),
                ),
        ),
      ),
    );
  }
}
