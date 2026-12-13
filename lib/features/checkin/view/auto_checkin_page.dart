import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/checkin/bloc/auto_checkin_bloc.dart';
import 'package:tsdm_client/features/checkin/models/models.dart';
import 'package:tsdm_client/features/checkin/utils/auto_checkin_summary.dart';
import 'package:tsdm_client/features/checkin/widgets/auto_checkin_user_card.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/hour_ticker.dart';

/// Page to display info about auto checkin status.
class AutoCheckinPage extends StatefulWidget {
  /// Constructor.
  const AutoCheckinPage({this.clock = DateTime.now, super.key});

  /// Current time, for the action that checks in the remaining accounts (tests pass a fake).
  final DateTime Function() clock;

  @override
  State<AutoCheckinPage> createState() => _AutoCheckinPageState();
}

class _AutoCheckinPageState extends State<AutoCheckinPage> {
  /// The saved accounts, for the action that checks in the remaining ones. The stream is made once rather than in every
  /// build, which would query again each time; the action subscribes to it again whenever it comes back.
  late final Stream<List<StoredAccount>> _accounts = getIt.get<StorageProvider>().allAccountsStream();

  /// The head of the summary card: holds the focus while a run started from the button goes, the button being gone.
  final _summaryFocus = FocusNode(debugLabel: 'auto check-in summary');

  /// The button that checks in the remaining accounts, the same node each time it comes back.
  final _buttonFocus = FocusNode(debugLabel: 'check in the remaining accounts');

  /// Whether the focus was handed to [_summaryFocus] by a press of the button.
  var _focusOnSummary = false;

  @override
  void dispose() {
    _summaryFocus.dispose();
    _buttonFocus.dispose();
    super.dispose();
  }

  static bool _running(AutoCheckinState state) =>
      state is AutoCheckinStatePreparing || state is AutoCheckinStateLoading;

  /// Starts the run again.
  ///
  /// The button goes while the run goes, and a focused button that goes hands the focus back to the control focused
  /// before it, often Back: the next Enter would leave the page. A press with the focus on the button leaves it to the
  /// summary card instead, which hands it back when the run ended ([_runEnded]).
  void _checkInRemaining() {
    if (_buttonFocus.hasPrimaryFocus) {
      _summaryFocus.requestFocus();
      _focusOnSummary = true;
    }
    context.read<AutoCheckinBloc>().add(const AutoCheckinStartRequested());
  }

  /// The run started from the focused button ended: the focus goes back to the button once it is built again, if the
  /// focus is still on the summary card (no Tab took it elsewhere meanwhile) and the button came back at all.
  void _runEnded() {
    _focusOnSummary = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // A node with no parent is not in the tree: a request would wait and take the focus whenever it comes back.
      if (mounted && _summaryFocus.hasPrimaryFocus && _buttonFocus.parent != null) {
        _buttonFocus.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.autoCheckinPage;
    return BlocConsumer<AutoCheckinBloc, AutoCheckinState>(
      listenWhen: (previous, current) => _focusOnSummary && _running(previous) && !_running(current),
      listener: (_, _) => _runEnded(),
      builder: (context, state) {
        var waitingList = <UserLoginInfo>[];
        var runningList = <UserLoginInfo>[];
        var succeededList = <(UserLoginInfo, CheckinResult)>[];
        var failedList = <(UserLoginInfo, CheckinResult)>[];
        switch (state) {
          case AutoCheckinStateInitial() || AutoCheckinStatePreparing():
            // Do nothing.
            break;
          case AutoCheckinStateLoading(:final info):
            waitingList = info.waiting;
            runningList = info.running;
            succeededList = info.succeeded;
            failedList = info.failed;
          case AutoCheckinStateFinished(succeeded: final s, failed: final f):
            succeededList = s;
            failedList = f;
        }
        // "Already checked in" comes in the failed list, yet the account is checked in today: it is counted and listed
        // with the successes.
        succeededList = [
          ...succeededList,
          for (final (user, result) in failedList)
            if (!isCheckinFailure(result)) (user, result),
        ];
        failedList = [
          for (final (user, result) in failedList)
            if (isCheckinFailure(result)) (user, result),
        ];
        final running = [for (final e in runningList) AutoCheckinUserCard(e, tr.user.running)];
        final waiting = [for (final e in waitingList) AutoCheckinUserCard(e, tr.user.waiting)];
        final succeeded = [
          for (final e in succeededList)
            AutoCheckinUserCard(
              // Ok to use record.
              // ignore: avoid_positional_fields_in_records
              e.$1,
              // Ok to use record.
              // ignore: avoid_positional_fields_in_records
              CheckinResult.message(context, e.$2),
              failure: false,
            ),
        ];
        final failed = [
          for (final e in failedList)
            AutoCheckinUserCard(
              // Ok to use record.
              // ignore: avoid_positional_fields_in_records
              e.$1,
              // Ok to use record.
              // ignore: avoid_positional_fields_in_records
              CheckinResult.message(context, e.$2),
              failure: true,
            ),
        ];
        final total = running.length + waiting.length + succeeded.length + failed.length;
        final done = succeeded.length + failed.length;
        final colorScheme = Theme.of(context).colorScheme;

        return Scaffold(
          appBar: AppBar(title: Text(tr.title)),
          body: SafeArea(
            bottom: false,
            child: AppCenteredList(
              builder: (context, side, width) {
                final columns = appColumnsFor(width);
                final gap = width < 600 ? appSurfaceGapCompact : appSurfaceGap;
                List<Widget> section(String title, IconData icon, List<Widget> cards) => [
                  if (cards.isNotEmpty) ...[
                    SizedBox(height: gap),
                    AppSectionHeader('$title · ${cards.length}', icon: icon),
                    for (var row = 0; row < appRowCount(cards.length, columns); row++)
                      Padding(
                        padding: EdgeInsets.only(top: row == 0 ? 0 : gap),
                        child: AppColumnsRow(
                          row: row,
                          columns: columns,
                          count: cards.length,
                          gap: gap,
                          itemBuilder: (context, index) => cards[index],
                        ),
                      ),
                  ],
                ];
                return ListView(
                  padding: side.copyWith(top: 12, bottom: 12).add(context.safePadding()),
                  children: [
                    AppSurface(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Takes the focus only when given it ([_checkInRemaining]): no stop of Tab, nothing for a
                          // screen reader.
                          Focus(
                            focusNode: _summaryFocus,
                            skipTraversal: true,
                            includeSemantics: false,
                            child: Row(
                              children: [
                                const AppIconTile(Icons.domain_verification_outlined),
                                sizedBoxW12H12,
                                Expanded(
                                  child: Text(
                                    tr.detail,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (total > 0) ...[
                            sizedBoxW12H12,
                            ClipRRect(
                              borderRadius: BorderRadius.circular(appInnerRadius),
                              child: LinearProgressIndicator(value: done / total, minHeight: 6),
                            ),
                            sizedBoxW8H8,
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                AppInfoPill(icon: Icons.sync, label: '${tr.user.running} ${running.length}'),
                                AppInfoPill(
                                  icon: Icons.schedule_outlined,
                                  label: '${tr.user.waiting} ${waiting.length}',
                                ),
                                AppInfoPill(
                                  icon: Icons.check_circle_outline,
                                  label: '${tr.user.success} ${succeeded.length}',
                                ),
                                AppInfoPill(icon: Icons.error_outline, label: '${tr.user.failure} ${failed.length}'),
                              ],
                            ),
                          ] else if (state is AutoCheckinStateLoading || state is AutoCheckinStatePreparing) ...[
                            sizedBoxW12H12,
                            const LinearProgressIndicator(),
                          ],
                          // Only once the run finished: the bloc drops a start while one is going. It starts again
                          // for every saved account not checked in today, the failed ones of this run among them.
                          if (state is AutoCheckinStateFinished && failed.isNotEmpty)
                            StreamBuilder(
                              stream: _accounts,
                              // Built again every hour: check-in opens at 1:00.
                              builder: (context, snapshot) => HourTicker(
                                clock: widget.clock,
                                builder: (context, now) {
                                  final accounts = snapshot.data;
                                  // Hidden, not disabled with no reason, when a press could only fail or do nothing;
                                  // there until the accounts are read, not flashing off on its first frame.
                                  if (accounts != null && !hasAccountLeftToCheckIn(accounts, now: now)) {
                                    return const SizedBox.shrink();
                                  }
                                  return Padding(
                                    padding: const EdgeInsets.only(top: 12),
                                    child: Align(
                                      alignment: AlignmentDirectional.centerStart,
                                      child: FilledButton.tonalIcon(
                                        focusNode: _buttonFocus,
                                        icon: const Icon(Icons.refresh_outlined),
                                        label: Text(tr.checkinRemaining),
                                        onPressed: _checkInRemaining,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                    ...section(tr.user.running, Icons.sync, running),
                    ...section(tr.user.waiting, Icons.schedule_outlined, waiting),
                    ...section(tr.user.failure, Icons.error_outline, failed),
                    ...section(tr.user.success, Icons.check_circle_outline, succeeded),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}
