import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tsdm_client/features/checkin/bloc/auto_checkin_bloc.dart';
import 'package:tsdm_client/features/checkin/bloc/checkin_bloc.dart';
import 'package:tsdm_client/features/checkin/utils/auto_checkin_summary.dart';
import 'package:tsdm_client/features/checkin/utils/checkin_day.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/logger.dart';

/// Keeps the check-in of an app that stays open across days up to date.
///
/// The check-in button and the auto check-in only looked at the day when the app started or the homepage loaded: a
/// desktop app left open overnight still showed yesterday's "checked in" the next morning and never checked in again
/// by itself. Just after the forum's midnight (UTC+8, whatever the zone of the device) the button state is asked again
/// (it is no longer checked), and once check-in opens at the forum's 1:00 the auto check-in runs again when it is
/// enabled. Timers do not run while the computer sleeps, so the same
/// check is made whenever the app comes back to the foreground.
///
/// The bloc drops a start while a run is going (the one of the app start, begun before check-in opened, or one started
/// by hand), and the day would count as run though the accounts that run reached before 1:00 only got "not open yet".
/// So the run of the day waits for that run to end, and is left out when that run left no account to check in: a start
/// with nothing to do would erase the result it shows.
class CheckinDayWatcher extends StatefulWidget {
  /// Constructor.
  const CheckinDayWatcher({required this.autoCheckinStarted, this.clock = DateTime.now, super.key});

  /// Whether the auto check-in was started when the app launched.
  final bool autoCheckinStarted;

  /// Current time (tests pass a fake).
  final DateTime Function() clock;

  @override
  State<CheckinDayWatcher> createState() => _CheckinDayWatcherState();
}

class _CheckinDayWatcherState extends State<CheckinDayWatcher> with WidgetsBindingObserver, LoggerMixin {
  Timer? _timer;
  DateTime? _autoCheckinRun;

  /// Whether the run of the day came due while another run was going: started when that run ends ([_runEnded]).
  var _putOff = false;

  /// Whether the run going when the run of the day came due skipped an account, found checked in on the day that run
  /// began: the day before, since it began before this check-in day did.
  var _runSkipped = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.autoCheckinStarted) {
      _autoCheckinRun = widget.clock();
    }
    _schedule();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _check(resumed: true);
    }
  }

  void _schedule() {
    _timer?.cancel();
    final now = widget.clock();
    _timer = Timer(nextCheckinDayBoundary(now).difference(now), () {
      _check();
      _schedule();
    });
  }

  void _check({bool resumed = false}) {
    if (!mounted) {
      return;
    }
    final now = widget.clock();
    context.read<CheckinBloc>().add(const CheckinStatusRequested());
    final enabled =
        getIt.isRegistered<SettingsRepository>() && getIt.get<SettingsRepository>().currentSettings.autoCheckin;
    final bloc = context.read<AutoCheckinBloc>();
    if (enabled && !bloc.isClosed && autoCheckinDue(_autoCheckinRun, now)) {
      if (_running(bloc.state)) {
        // Not recorded as run: put off until the run going ends.
        info('new check-in day${resumed ? ' (resumed)' : ''}: auto check-in waits for the run going');
        _putOff = true;
        _runSkipped = _skipsAny(bloc.state);
      } else {
        info('new check-in day${resumed ? ' (resumed)' : ''}: start auto check-in again');
        _putOff = false;
        _autoCheckinRun = now;
        bloc.add(const AutoCheckinStartRequested());
      }
    }
    if (resumed) {
      // A sleep may have skipped the boundary the timer waited for.
      _schedule();
    }
  }

  static bool _running(AutoCheckinState state) =>
      state is AutoCheckinStatePreparing || state is AutoCheckinStateLoading;

  static bool _skipsAny(AutoCheckinState state) => state is AutoCheckinStateLoading && state.info.skipped.isNotEmpty;

  /// The run going when the run of the day came due ended in [state].
  void _runEnded(AutoCheckinState state) {
    _putOff = false;
    if (state is AutoCheckinStateFinished &&
        !_runSkipped &&
        ![for (final (_, result) in state.failed) result].any(isCheckinFailure)) {
      // It skipped no account, and every account it ran for is checked in today: nothing is left for the run of the day.
      _autoCheckinRun = widget.clock();
      return;
    }
    _check();
  }

  @override
  Widget build(BuildContext context) => BlocListener<AutoCheckinBloc, AutoCheckinState>(
    // Only after a start put off by [_check]: the automatic run does not follow every run started by hand.
    listenWhen: (previous, current) => _putOff && _running(previous),
    listener: (_, state) {
      if (_running(state)) {
        // A run lists the accounts it skipped once its reads are done: the run of the day may have been put off while
        // it was still preparing.
        _runSkipped = _runSkipped || _skipsAny(state);
      } else {
        _runEnded(state);
      }
    },
    child: const SizedBox.shrink(),
  );
}
