import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/features/in_app_browser/utils/link_routing.dart';
import 'package:tsdm_client/features/site_check/view/site_check_dialog.dart';
import 'package:tsdm_client/routes/app_routes.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/site_check.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';

/// The app's side of the browser check of the site in front of the forum ([SiteCheck]): shows the check in the web
/// view when a request was refused, and keeps what the web view got across the starts of the app.
///
/// Where the app has no web view (Linux), nothing is shown: a refused request fails as it did.
final class SiteCheckCoordinator with LoggerMixin {
  /// Constructor.
  SiteCheckCoordinator(this._storage);

  final StorageProvider _storage;

  /// Take what was stored, and from now on show the check and store what the web view gets.
  Future<void> start() async {
    SiteCheck.onChanged = _store;
    if (inAppBrowserSupported) {
      SiteCheck.solver = _solve;
    }
    try {
      final stored = await _storage.getString(SiteCheck.storageKey);
      // Not over what a check that ended meanwhile got.
      if (SiteCheck.clearance == null) {
        SiteCheck.restore(stored);
      }
    } on Object catch (e, st) {
      handleRaw(e, st);
    }
  }

  /// Stop showing the check and storing.
  void dispose() {
    if (SiteCheck.solver == _solve) {
      SiteCheck.solver = null;
    }
    if (SiteCheck.onChanged == _store) {
      SiteCheck.onChanged = null;
    }
  }

  void _store(SiteClearance? clearance) {
    unawaited(() async {
      try {
        if (clearance == null) {
          await _storage.deleteKey(SiteCheck.storageKey);
        } else {
          await _storage.saveString(SiteCheck.storageKey, clearance.encode());
        }
      } on Object catch (e, st) {
        // Held for this run all the same; the next start asks for the check again.
        handleRaw(e, st);
      }
    }());
  }

  /// Show the check for [page] over whatever page is in view.
  ///
  /// Not while the app is out of view: a request of a timer must not leave a dialog waiting for the user's return,
  /// nor count as a check the user gave up.
  Future<SiteCheckOutcome> _solve(Uri page) async {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.detached) {
      return const SiteCheckOutcome.notShown();
    }
    if (!await inAppBrowserAvailable()) {
      // No web view can be created on this machine (Windows without the WebView2 runtime), for this run of the app:
      // the check is offered no more, as where the app has no web view at all, instead of a button that does nothing.
      if (SiteCheck.solver == _solve) {
        SiteCheck.solver = null;
      }
      return const SiteCheckOutcome.notShown();
    }
    final context = router.routerDelegate.navigatorKey.currentState?.overlay?.context;
    if (context == null || !context.mounted) {
      return const SiteCheckOutcome.notShown();
    }
    info('showing the site check');
    final clearance = await showDialog<SiteClearance>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SiteCheckDialog(page),
    );
    return clearance == null ? const SiteCheckOutcome.notPassed() : SiteCheckOutcome.passed(clearance);
  }
}
