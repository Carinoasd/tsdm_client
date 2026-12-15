import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tsdm_client/features/app_lock/cubit/app_lock_cubit.dart';
import 'package:tsdm_client/features/local_notice/take_back.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/features/update/widgets/forced_update_gate.dart';
import 'package:tsdm_client/instance.dart';

/// How long the notice page stays seen before what it shows counts as read ([SyncNoticeTakeBack]).
///
/// A page that only flashes in front is no read: during a resume whose tap pushes another page (a followed thread,
/// the notification of another account, a shortcut) the page under it is in front until the push has animated, as it
/// is in a quick pass through its tab or under a back gesture that was cancelled.
const syncNoticeSeenFor = Duration(milliseconds: 1500);

/// Takes back the notification of the auto sync about account [uid] ([takeBackSyncNotificationsInApp]) once the notice
/// page above [child] was seen for [syncNoticeSeenFor]: the lists on screen are that account's
/// ([NotificationState.ownerUid]), the page is in front (its route not covered by another page, its tab the selected
/// one of the home shell: both turn its [TickerMode] off), the app is resumed, and neither the app lock nor the screen
/// of a required update covers the app (the app stays mounted, its tickers on, under both).
///
/// What was posted before the page started to be seen announces what the lists show; what comes while it stays in
/// front is taken back the next time it starts to be seen, or by "mark all read". The first load of the lists, a switch
/// of the account (also while the page stays in front), an unlock, and a return from another page or from the
/// background all start it again. The tab of the page does not matter: its counters show the kinds that are unread.
class SyncNoticeTakeBack extends StatefulWidget {
  /// Constructor.
  const SyncNoticeTakeBack({required this.uid, required this.child, super.key});

  /// The account in use, null without one.
  final int? uid;

  /// The page.
  final Widget child;

  @override
  State<SyncNoticeTakeBack> createState() => _SyncNoticeTakeBackState();
}

class _SyncNoticeTakeBackState extends State<SyncNoticeTakeBack> {
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<bool>? _lockCovering;

  /// The account the page is seen for since the stretch began, null while it is not seen.
  int? _seenFor;

  /// Ends the stretch's [syncNoticeSeenFor].
  Timer? _dwell;

  AppLockCubit? get _lock => getIt.isRegistered<AppLockCubit>() ? getIt.get<AppLockCubit>() : null;

  /// Whether the app lock or the screen of a required update ([ForcedUpdateGate]) covers the app.
  bool get _covered => (_lock?.state.covering ?? false) || ForcedUpdateBackGuard.covering;

  bool get _resumed => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  void _rebuild() {
    if (mounted) {
      setState(() {});
    }
  }

  void _endStretch() {
    _seenFor = null;
    _dwell?.cancel();
    _dwell = null;
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        // Ended right away: no frame is built in the background to end it.
        if (state != AppLifecycleState.resumed) {
          _endStretch();
        }
        _rebuild();
      },
    );
    _lockCovering = _lock?.stream.map((e) => e.covering).distinct().listen((_) => _rebuild());
    TsdmAppApi.appRequired.addListener(_rebuild);
  }

  @override
  void dispose() {
    _endStretch();
    _lifecycle.dispose();
    unawaited(_lockCovering?.cancel());
    TsdmAppApi.appRequired.removeListener(_rebuild);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uid = widget.uid;
    final owner = context.select<NotificationBloc, int?>((bloc) => bloc.state.ownerUid);
    final seen = uid != null && owner == uid && TickerMode.valuesOf(context).enabled && _resumed && !_covered;
    if (!seen) {
      _endStretch();
    } else if (_seenFor != uid) {
      _endStretch();
      _seenFor = uid;
      final readAt = DateTime.now();
      _dwell = Timer(syncNoticeSeenFor, () {
        // Checked again: frames are off in the background, the stretch may have ended without a build.
        if (mounted && _seenFor == uid && _resumed && !_covered) {
          unawaited(takeBackSyncNotificationsInApp(uid, readAt: readAt));
        }
      });
    }
    return widget.child;
  }
}
