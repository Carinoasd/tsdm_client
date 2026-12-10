import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/features/update/cubit/update_cubit.dart';
import 'package:tsdm_client/features/update/view/update_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/git_info.dart';
import 'package:tsdm_client/utils/method_channel.dart';
import 'package:tsdm_client/utils/platform.dart';

/// The build number of the running app (`1.66.0+187` is 187), 0 when it cannot be read.
int get runningBuildNumber => appVersion.split('+').last.parseToInt() ?? 0;

/// Whether a build [current] must be updated before anything else, the forum taking builds from [required] on
/// (`app_required`, plugin 4.6.0). Never when either is unknown (0): a build number that could not be read does not
/// lock the app.
bool isUpdateRequired({required int required, required int current}) =>
    required > 0 && current > 0 && current < required;

/// Navigator of the update screen: the update page opens above it, not in the app it covers.
final _gateNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'forced update');

/// Covers the whole app with a screen that only leads to the update page while the forum no longer takes this build
/// ([TsdmAppApi.appRequired]). Cannot be dismissed; whether the forum requires the request signature does not matter.
///
/// Wraps the root navigator like the app lock (inside it: a locked app shows the lock first). The app stays mounted
/// underneath with pointers, focus and semantics cut off; the back button is taken by [ForcedUpdateBackGuard].
class ForcedUpdateGate extends StatelessWidget {
  /// Constructor.
  const ForcedUpdateGate({required this.child, this.currentBuild, super.key});

  /// The app.
  final Widget child;

  /// The build number of this app, [runningBuildNumber] by default (tests).
  final int? currentBuild;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: TsdmAppApi.appRequired,
    builder: (context, required, _) {
      final covering = isUpdateRequired(required: required, current: currentBuild ?? runningBuildNumber);
      return Stack(
        fit: StackFit.expand,
        children: [
          ExcludeSemantics(
            excluding: covering,
            child: IgnorePointer(
              ignoring: covering,
              child: ExcludeFocus(excluding: covering, child: child),
            ),
          ),
          if (covering)
            ScaffoldMessenger(
              child: HeroControllerScope.none(
                child: Navigator(
                  key: _gateNavigatorKey,
                  onGenerateRoute: (_) =>
                      PageRouteBuilder<void>(pageBuilder: (_, _, _) => const _UpdateRequiredScreen()),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _UpdateRequiredScreen extends StatelessWidget {
  const _UpdateRequiredScreen();

  Future<void> _openUpdatePage(BuildContext context) async {
    final cubit = context.read<UpdateCubit>();
    if (!cubit.state.loading && cubit.state.latestVersionInfo == null) {
      unawaited(cubit.checkUpdate());
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UpdatePage()));
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.updatePage.required;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: edgeInsetsL24R24,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.system_update_outlined, size: 56),
                  sizedBoxW24H24,
                  Text(tr.title, style: textTheme.headlineSmall, textAlign: TextAlign.center),
                  sizedBoxW12H12,
                  Text(tr.detail, style: textTheme.bodyMedium, textAlign: TextAlign.center),
                  sizedBoxW24H24,
                  FilledButton.icon(
                    icon: const Icon(Icons.download_outlined),
                    label: Text(tr.action),
                    onPressed: () async => _openUpdatePage(context),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Takes the system back button (and the predictive back gesture) while [ForcedUpdateGate] covers the app, before
/// the app's router gets it: registered before `runApp`, after the app lock's guard.
///
/// Closes the update page opened from the screen; on the screen itself Android moves the app to the background,
/// elsewhere nothing happens.
final class ForcedUpdateBackGuard with WidgetsBindingObserver {
  /// Whether the gate covers the app now.
  static bool get covering => isUpdateRequired(required: TsdmAppApi.appRequired.value, current: runningBuildNumber);

  @override
  Future<bool> didPopRoute() async {
    if (!covering) {
      return false;
    }
    final navigator = _gateNavigatorKey.currentState;
    if (navigator != null && navigator.canPop()) {
      navigator.pop();
      return true;
    }
    if (isAndroid) {
      unawaited(androidExitApp());
    }
    return true;
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) => covering;

  @override
  void handleCommitBackGesture() => unawaited(didPopRoute());

  @override
  void handleCancelBackGesture() {}

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {}
}
