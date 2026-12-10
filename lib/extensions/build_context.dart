import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/map.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/friend/utils/approve_friend_link.dart';
import 'package:tsdm_client/features/friend/widgets/approve_friend_dialog.dart';
import 'package:tsdm_client/features/in_app_browser/utils/link_routing.dart';
import 'package:tsdm_client/features/purchase/utils/sales_history.dart';
import 'package:tsdm_client/features/purchase/widgets/sales_history_dialog.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/utils/clipboard.dart';
import 'package:tsdm_client/utils/external_launch.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/two_pane.dart';

/// Extension on [BuildContext] that provides ability to dispatch a [String]
/// as an url.
extension DispatchUrl<T> on BuildContext {
  /// If [url] is an valid url:
  /// * Try parse route and push route to the corresponding page.
  /// * If is an unrecognized forum (or relative) url, push the "Open in app" page with the url filled in; the browser
  ///   is only started from there, by the user.
  /// * If is a foreign url, launch url in external browser; a scheme other than those of web pages, mail and the
  ///   forum's downloads ([externalLaunchSchemes]: not `file:`, `intent:`, `javascript:`, `ms-*`…) is not launched.
  ///
  /// With [external] the url is launched in external browser directly.
  ///
  /// Where the in-app browser runs, the settings may send forum pages (the `inAppBrowserForForum` setting, on by
  /// default) or every web link (`inAppBrowserForAll`) to the in-app browser instead of the "Open in app" page or the
  /// external browser, the ones opened with [external] too.
  ///
  /// If current string is not an valid url:
  /// * Do nothing.
  Future<T?> dispatchAsUrl(
    String url, {
    bool external = false,
    Map<String, String>? extraPathParameters,
    Map<String, String>? extraQueryParameters,
  }) async {
    talker.debug('dispatch url: $url');
    if (url.isEmpty) {
      // Nothing to open: `Uri.tryParse('')` is a relative url that would resolve to the forum root.
      talker.error('failed to dispatch empty url');
      return null;
    }
    // An `ed2k://` link with `[` or `]` in its file name parses only escaped ([parseLinkForLaunch]): it is the link of
    // another app, never a page of the forum, and goes to the launch as written.
    final parsed = Uri.tryParse(url);
    final u = parsed ?? parseLinkForLaunch(url);
    if (u == null) {
      // Do nothing if is invalid url.
      talker.error('failed to dispatch invalid url: $url ');
      return null;
    }
    if (external) {
      // "Open in browser": a forum page goes to the in-app browser when the settings say so, signed in.
      if (await resolveLinkTarget(u, explicitBrowser: true) == LinkTarget.inAppBrowser) {
        return mounted ? _pushInAppBrowser(u) : null;
      }
      if (!await launchExternalUrl(absoluteForumUri(u), original: url)) {
        await _tellFailedLaunch(u, url);
      }
      return null;
    }
    // The "批准申请" link of a friend request notice: approve inside the app instead of the browser.
    final approveUid = friendApprovalUidOfUrl(url);
    if (approveUid != null) {
      await showApproveFriendDialog(this, targetUid: approveUid);
      return null;
    }
    // The forum's "记录" link of a paid or exchanged thread: the app's sales history instead of the web page.
    final salesTid = salesHistoryTidOfUrl(url);
    if (salesTid != null) {
      await showSalesHistoryDialog(this, salesTid);
      return null;
    }
    final route = parsed == null ? null : url.parseUrlToRoute();
    if (route != null) {
      // A thread linked from a pane of a wide list page stays in its detail pane.
      if (route.screenPath == ScreenPaths.threadV1 && openThreadInPane(this, route.queryParameters)) {
        return null;
      }
      // Push route to the page if is recognized route.
      return pushNamed<T>(
        route.screenPath,
        pathParameters: route.pathParameters.copyWith(extraPathParameters ?? {}),
        queryParameters: route.queryParameters.copyWith(extraQueryParameters ?? {}),
      );
    }
    final target = await resolveLinkTarget(u);
    if (!mounted) {
      return null;
    }
    if (target == LinkTarget.inAppBrowser) {
      return _pushInAppBrowser(u);
    }
    // An unsupported forum url never goes to the platform on its own: on Android another installed build of this app
    // may claim forum links and open before the user had a choice (#105). The "Open in app" page shows the link and
    // opens it in the browser only when asked to.
    if (target == LinkTarget.openInAppPage) {
      final router = GoRouter.maybeOf(this);
      if (router == null) {
        talker.error('no router to open unsupported forum url: $url');
        return null;
      }
      // Relative links are resolved on the forum host, keeping query and fragment.
      final absolute = u.hasScheme ? u : Uri.parse('$baseUrl/').resolveUri(u);
      return router.pushNamed<T>(ScreenPaths.openInApp, queryParameters: {'url': '$absolute', 'autoOpen': 'false'});
    }
    // Launch in external browser if is a foreign url; only the schemes of web pages, mail and the forum's downloads go
    // to another app ([mayLaunchExternally]).
    if (!await launchExternalUrl(absoluteForumUri(u), original: url)) {
      await _tellFailedLaunch(u, url);
    }
    return null;
  }

  /// Open [url], a web link, in the in-app browser; a relative link is resolved on the forum host.
  Future<T?> _pushInAppBrowser(Uri url) async {
    final router = GoRouter.maybeOf(this);
    if (router == null) {
      talker.error('no router to open the in-app browser');
      return null;
    }
    return router.pushNamed<T>(ScreenPaths.inAppBrowser, queryParameters: {'url': '${absoluteForumUri(url)}'});
  }

  /// What follows a [launchExternalUrl] of [url] ([u] as parsed) that answered false: no app took the link (none is
  /// installed for its scheme, or the system declined it), or it was never handed over.
  ///
  /// A link of another app than the browser (`magnet:`, `ed2k://`, `thunder://`: the downloads of a resource post) is
  /// copied as written, to be pasted where it opens, and the member is told so; never as parsed, which changes a
  /// `thunder://` or an `ed2k://` link ([externalLaunchTarget]). A web page is told as the "Open in app" page tells it,
  /// and is not copied. A link never handed over (a file, a script: not [mayLaunchExternally]) failed nothing: nothing
  /// is copied or told.
  ///
  /// The texts are those of the app's language (`t`), not of [TranslationProvider]: a link may be dispatched from a
  /// context without one.
  Future<void> _tellFailedLaunch(Uri u, String url) async {
    final uri = absoluteForumUri(u);
    if (!mayLaunchExternally(uri) || !mounted) {
      return;
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'http' || scheme == 'https') {
      showSnackBar(context: this, message: t.openInAppPage.browserLaunchFailed, clearPrevious: true);
      return;
    }
    try {
      await setClipboardText(url.trim());
    } on PlatformException catch (e, st) {
      // Refused (on Windows while another program holds the clipboard open): no bar telling of a copy not made.
      talker.handle(e, st, 'failed to copy a link no app opened');
      return;
    }
    if (mounted) {
      showSnackBar(context: this, message: t.openInAppPage.noAppLinkCopied, clearPrevious: true);
    }
  }
}

/// Extension on [BuildContext] provides methods to access the widget tree.
extension AccessContext on BuildContext {
  /// Try to read the bloc type [T] on context.
  ///
  /// * Return [T] if bloc found.
  /// * Return null if bloc not found.
  T? readOrNull<T>() {
    try {
      return read<T>();
      // This catch clause intends to be a safe accessor on providers.
      // ignore: avoid_catches_without_on_clauses
    } catch (e) {
      return null;
    }
  }

  /// Get the repository on current context.
  T repo<T>() => RepositoryProvider.of<T>(this);

  /// Return the safe padding here.
  EdgeInsets safePadding() {
    final padding = MediaQuery.paddingOf(this).copyWith(top: 0, left: 0, right: 0);
    if (padding.bottom >= 4) {
      return padding;
    }

    return const EdgeInsets.only(bottom: 4);
  }
}
