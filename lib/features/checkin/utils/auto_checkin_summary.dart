import 'package:tsdm_client/features/checkin/bloc/auto_checkin_bloc.dart';
import 'package:tsdm_client/features/checkin/models/models.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

/// Whether [result] leaves the account not checked in today.
///
/// "Already checked in" is no failure: the account checked in somewhere else today, and its check-in time is recorded
/// like a success. The auto check-in still reports it among the failed accounts ([AutoCheckinStateFinished.failed]),
/// so every view of a run asks here: the bar at its end, its details page and the manage accounts page.
bool isCheckinFailure(CheckinResult result) =>
    result is! CheckinResultSuccess && result is! CheckinResultAlreadyChecked;

/// The text of the bar shown when the auto check-in ended in [state], in the language of [t].
///
/// One account: checked in, already checked in, or failed. Several: how many are checked in today and how many
/// failed. The forum's success sentence (rank and rewards, about fifty characters) and the reason of a failure (up to
/// a page of the forum's text) stay on the details page the bar links to: the bar is one short line beside its action
/// (issue #4).
String autoCheckinSummary(Translations t, AutoCheckinStateFinished state) {
  final tr = t.globalStatePage;
  final results = [
    for (final (_, result) in [...state.succeeded, ...state.failed]) result,
  ];
  final failed = results.where(isCheckinFailure).length;
  return switch (results) {
    // The bloc ends a run after one account at least: nothing to tell otherwise.
    [] => tr.autoCheckinFinished,
    [CheckinResultSuccess()] => tr.autoCheckinSucceeded,
    [CheckinResultAlreadyChecked()] => t.profilePage.checkin.failedAlreadyCheckedIn,
    [_] => tr.autoCheckinFailed,
    _ => tr.autoCheckinCounts(done: results.length - failed, failed: failed),
  };
}
