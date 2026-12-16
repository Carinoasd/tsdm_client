import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/points/stream.dart';
import 'package:tsdm_client/features/root/bloc/points_changes_cubit.dart';
import 'package:tsdm_client/features/root/bloc/root_location_cubit.dart';
import 'package:tsdm_client/features/root/view/root_page.dart';
import 'package:tsdm_client/features/update/cubit/update_cubit.dart';
import 'package:tsdm_client/features/update/models/latest_version_info.dart';
import 'package:tsdm_client/features/update/repository/skipped_update.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/app_routes.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/utils/git_info.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/custom_alert_dialog.dart';

/// What the user chose in the dialog of an available update. Closed any other way (cancel, the barrier, back) there
/// is no choice: the next check announces the same version again.
enum _UpdateNoticeChoice { skip, update }

/// The app wide singleton stands on top of all other pages to act on different events in app.
class RootSingleton extends StatefulWidget {
  /// Constructor.
  const RootSingleton({super.key});

  @override
  State<RootSingleton> createState() => _RootSingletonState();
}

class _RootSingletonState extends State<RootSingleton> with LoggerMixin {
  late final StreamSubscription<String> _pointsChangesSub;
  bool _updateDialogOpen = false;

  Future<void> _showAvailableUpdate(LatestVersionInfo info) async {
    // This singleton is outside MaterialApp. The root navigator's overlay provides the dialog's
    // Navigator, theme and localizations, while reward/check-in snackbars cannot erase the notice.
    final dialogContext = router.routerDelegate.navigatorKey.currentState?.overlay?.context;
    if (_updateDialogOpen || dialogContext == null || !dialogContext.mounted) {
      return;
    }
    _updateDialogOpen = true;
    final tr = context.t;
    var openUpdate = false;
    try {
      // Read with the flag already set: a check finishing meanwhile must not open a second dialog.
      if (await isUpdateSkipped(info)) {
        debug('update ${info.versionCode} was skipped by the user, not announced');
        return;
      }
      // The read left room for the page to change: the update page describes the version itself.
      if (!mounted || !dialogContext.mounted || context.read<RootLocationCubit>().isIn(ScreenPaths.update)) {
        return;
      }
      final choice = await showDialog<_UpdateNoticeChoice>(
        context: dialogContext,
        builder: (context) {
          final size = MediaQuery.sizeOf(context);
          return RootPage(
            DialogPaths.updateNotice,
            CustomAlertDialog.sync(
              title: AppDialogTitle(icon: Icons.system_update_outlined, title: tr.updatePage.availableDialog.title),
              content: SizedBox(
                width: math.min(size.width * 0.8, 800),
                height: math.min(size.height * 0.6, 600),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // The new version as a pill, then the changelog in its own scrolling block.
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(appInnerRadius),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          child: Text(
                            tr.updatePage.availableDialog.version(version: info.version),
                            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              color: Theme.of(context).colorScheme.onPrimaryContainer,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ),
                    sizedBoxW12H12,
                    AppSectionHeader(
                      tr.updatePage.availableDialog.changelog,
                      icon: Icons.history_outlined,
                      padding: const EdgeInsets.only(bottom: 8),
                    ),
                    Expanded(
                      child: AppInsetBlock(
                        outlined: true,
                        padding: EdgeInsets.zero,
                        child: Markdown(data: info.changelog),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(_UpdateNoticeChoice.skip),
                  child: Text(tr.updatePage.availableDialog.skipVersion),
                ),
                TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr.general.cancel)),
                // Stays a text button (tests find it by type); the tonal colors mark it as the main action.
                TextButton(
                  style: TextButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
                    foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
                  ),
                  onPressed: () => Navigator.of(context).pop(_UpdateNoticeChoice.update),
                  child: Text(tr.settingsPage.othersSection.update),
                ),
              ],
            ),
          );
        },
      );
      if (choice == _UpdateNoticeChoice.skip) {
        // Kept before the flag is released: a check finishing right now must not announce the version again.
        await skipUpdate(info);
      }
      openUpdate = choice == _UpdateNoticeChoice.update;
    } finally {
      _updateDialogOpen = false;
    }
    if (openUpdate && mounted && !context.read<RootLocationCubit>().isIn(ScreenPaths.update)) {
      unawaited(router.pushNamed<void>(ScreenPaths.update));
    }
  }

  /// Act on points changes events.
  ///
  /// Each event is a Discuz! `creditnotice` cookie value, parsed by
  /// [PointsChangesValue.fromCreditNotice] and forwarded to the cubit.
  void _onPointsChanges(String event) {
    final value = PointsChangesValue.fromCreditNotice(event);
    if (value == null) {
      // The last segment of a creditnotice value is the uid, and the `D`-separated shape is not something the log
      // redaction recognizes: only the shape goes to the log, enough to tell that the forum changed the format.
      info('ignore invalid points changes event: ${event.split('D').length} parts, ${event.length} chars');
      return;
    }
    context.read<PointsChangesCubit>().recordsChanges(value);
  }

  @override
  void initState() {
    super.initState();
    _pointsChangesSub = pointsChangesStream.stream.listen(_onPointsChanges);
  }

  @override
  void dispose() {
    unawaited(_pointsChangesSub.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocListener(
      listeners: [
        BlocListener<PointsChangesCubit, PointsChangesValue>(
          listenWhen: (prev, curr) => prev != curr && curr != PointsChangesValue.empty,
          listener: (context, state) {
            final tr = context.t.pointsChangesDialog;

            final kinds = <String>[];
            if (state.ww != 0) {
              kinds.add(tr.points.ww(value: state.ww.withSign()));
            }
            if (state.tsb != 0) {
              kinds.add(tr.points.tsb(value: state.tsb.withSign()));
            }
            if (state.xc != 0) {
              kinds.add(tr.points.xc(value: state.xc.withSign()));
            }
            if (state.tr != 0) {
              kinds.add(tr.points.tr(value: state.tr.withSign()));
            }
            if (state.fh != 0) {
              kinds.add(tr.points.fh(value: state.fh.withSign()));
            }
            if (state.jl != 0) {
              kinds.add(tr.points.jl(value: state.jl.withSign()));
            }
            if (state.specialAttr != 0) {
              kinds.add(tr.points.specialAttr(value: state.specialAttr.withSign()));
            }
            if (state.specialAttr2 != 0) {
              kinds.add(tr.points.specialAttr2(value: state.specialAttr2.withSign()));
            }
            showSnackBar(context: context, message: kinds.join(tr.sep), clearPrevious: true);
          },
        ),
        BlocListener<UpdateCubit, UpdateCubitState>(
          listenWhen: (prev, curr) => !curr.loading && prev.loading,
          listener: (context, state) {
            final info = state.latestVersionInfo;
            final tr = context.t.updatePage;
            if (info == null) {
              error('failed to check update state');
              if (state.notice) {
                showSnackBar(context: context, message: tr.failed);
              }
              return;
            }

            final inUpdatePage = context.read<RootLocationCubit>().isIn(ScreenPaths.update);

            if (info.versionCode <= appVersion.split('+').last.parseToInt()!) {
              // Only show the already latest message in update page.
              if (inUpdatePage) {
                showSnackBar(context: context, message: tr.alreadyLatest);
              }
            } else if (!inUpdatePage) {
              unawaited(_showAvailableUpdate(info));
            }
          },
        ),
      ],
      child: const SizedBox.shrink(),
    );
  }
}

extension _SignedInteger on int {
  String withSign() => this < 0
      ? '$this'
      : this > 0
      ? '+$this'
      : '0';
}
