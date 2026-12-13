import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/checkin/bloc/auto_checkin_bloc.dart';
import 'package:tsdm_client/features/checkin/models/models.dart';
import 'package:tsdm_client/features/checkin/utils/auto_checkin_summary.dart';
import 'package:tsdm_client/features/checkin/utils/checkin_day.dart';
import 'package:tsdm_client/features/multi_user/bloc/manage_account_bloc.dart';
import 'package:tsdm_client/features/multi_user/bloc/switch_user_bloc.dart';
import 'package:tsdm_client/features/multi_user/widgets/manage_user_dialog.dart';
import 'package:tsdm_client/features/notification/bloc/notification_sync_all_cubit.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/show_dialog.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/heroes.dart';
import 'package:tsdm_client/widgets/hour_ticker.dart';
import 'package:tsdm_client/widgets/indicator.dart';

/// Page to manage user account for multi-user target.
///
/// Lists every account saved on this device with its check-in state of today. A long press on an account, or the
/// select action in the app bar, enters selection mode where accounts can be deleted from this device together.
class ManageAccountPage extends StatefulWidget {
  /// Constructor.
  const ManageAccountPage({this.clock = DateTime.now, super.key});

  /// Current time, for the action that checks in the accounts left (tests pass a fake).
  final DateTime Function() clock;

  @override
  State<ManageAccountPage> createState() => _ManageAccountPageState();
}

class _ManageAccountPageState extends State<ManageAccountPage> {
  /// Subscribed once: the drift stream queries again for every new subscriber.
  late final Stream<List<StoredAccount>> _users = getIt.get<StorageProvider>().allAccountsStream();

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider(create: (context) => SwitchUserBloc(context.repo())),
        BlocProvider(
          create: (context) => ManageAccountBloc(
            storageProvider: getIt.get<StorageProvider>(),
            authenticationRepository: context.repo(),
          ),
        ),
      ],
      child: MultiBlocListener(
        // The switch tells its result and resumes the notification sync itself (switchAccount), not a listener here:
        // a listener is gone with the page, and leaving the page while switching left the sync paused.
        listeners: [
          BlocListener<ManageAccountBloc, ManageAccountState>(
            listenWhen: (prev, curr) => prev.status != curr.status,
            listener: (context, state) {
              switch (state.status) {
                case ManageAccountStatus.deleted:
                  showSnackBar(
                    context: context,
                    message: context.t.manageAccountPage.selection.deleted(count: state.deletedCount),
                  );
                case ManageAccountStatus.failed:
                  showSnackBar(context: context, message: context.t.general.failedToLoad);
                case ManageAccountStatus.idle || ManageAccountStatus.deleting:
                  break;
              }
            },
          ),
        ],
        child: StreamBuilder(
          stream: _users,
          builder: (context, snapshot) {
            final users = (snapshot.data ?? const <StoredAccount>[])
                .where(
                  (e) =>
                      e.user.username != null && e.user.username!.isNotEmpty && e.user.uid != null && e.user.uid != 0,
                )
                .toList();
            return BlocBuilder<ManageAccountBloc, ManageAccountState>(
              builder: (context, selection) => BlocBuilder<SwitchUserBloc, SwitchUserBaseState>(
                builder: (context, state) => _buildPage(context, snapshot, users, selection, state),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildPage(
    BuildContext context,
    AsyncSnapshot<List<StoredAccount>> snapshot,
    List<StoredAccount> users,
    ManageAccountState selection,
    SwitchUserBaseState state,
  ) {
    final tr = context.t.manageAccountPage;
    final switching = state is SwitchUserLoading;
    final deleting = selection.status == ManageAccountStatus.deleting;
    // Also the account whose stored session was not verified yet (offline start, expired session).
    final currentUid = context.read<AuthenticationRepository>().effectiveCurrentUid;
    final busy = switching || deleting;

    final Widget body;
    if (snapshot.hasError) {
      // Unreachable.
      body = AppStateView(icon: Icons.error_outline, error: true, message: '${snapshot.error}');
    } else if (!snapshot.hasData) {
      body = const CenteredCircularIndicator();
    } else {
      // One group of accounts, centered like the other form pages; the add row sits apart under it so it is not
      // taken for an account.
      body = AppCenteredList(
        maxWidth: appFormMaxWidth,
        builder: (context, padding, _) => ListView(
          padding: padding.copyWith(top: 12, bottom: 24).add(context.safePadding()),
          children: [
            AppTileGroup(
              title: tr.allUsers,
              icon: Icons.people_outline,
              trailing: busy ? sizedCircularProgressIndicator : null,
              children: [
                // List all recorded users.
                ...users.map(
                  (e) => _UserInfoListTile(
                    userInfo: e.user,
                    lastCheckin: e.lastCheckin,
                    sessionExpiredAt: e.sessionExpiredAt,
                    currentUid: currentUid,
                    selecting: selection.selecting,
                    selected: selection.selectedUids.contains(e.user.uid),
                    enabled: !busy,
                  ),
                ),
              ],
            ),
            const SizedBox(height: appSurfaceGap),
            AppSurface(
              padding: EdgeInsets.zero,
              child: ListTile(
                leading: const AppIconTile(Icons.person_add_alt_outlined),
                title: Text(tr.addUser),
                trailing: const Icon(Icons.chevron_right),
                enabled: !busy && !selection.selecting,
                onTap: () async => context.pushNamed(ScreenPaths.login),
              ),
            ),
          ],
        ),
      );
    }

    return PopScope(
      canPop: !selection.selecting,
      onPopInvokedWithResult: (didPop, _) {
        // Back leaves selection mode first; while deleting it is swallowed like the disabled close button.
        if (!didPop && !deleting) {
          context.read<ManageAccountBloc>().add(const ManageAccountSelectionCleared());
        }
      },
      child: Scaffold(
        appBar: selection.selecting
            ? _buildSelectionAppBar(context, selection, users, currentUid)
            : AppBar(
                title: Text(tr.title),
                actions: [
                  // Checks in the accounts not checked in today, the automatic check-in switched off too (the bloc
                  // always exists). Off while a run is going, which the bloc would drop, and when a press could only
                  // fail or do nothing (hasAccountLeftToCheckIn); built again every hour, for check-in opens at 1:00.
                  BlocBuilder<AutoCheckinBloc, AutoCheckinState>(
                    builder: (context, checkinState) => HourTicker(
                      clock: widget.clock,
                      builder: (context, now) {
                        final running =
                            checkinState is AutoCheckinStatePreparing || checkinState is AutoCheckinStateLoading;
                        return IconButton(
                          icon: const Icon(Icons.domain_verification_outlined),
                          tooltip: context.t.autoCheckinPage.checkinRemaining,
                          onPressed: busy || running || !hasAccountLeftToCheckIn(users, now: now)
                              ? null
                              : () async {
                                  context.read<AutoCheckinBloc>().add(const AutoCheckinStartRequested());
                                  await context.pushNamed(ScreenPaths.autoCheckinDetail);
                                },
                        );
                      },
                    ),
                  ),
                  BlocBuilder<NotificationSyncAllCubit, NotificationSyncAllState>(
                    builder: (context, syncState) {
                      final syncing =
                          syncState is NotificationSyncAllStatePreparing ||
                          syncState is NotificationSyncAllStateRunning;
                      return IconButton(
                        icon: const Icon(Icons.sync_outlined),
                        tooltip: tr.syncAll.title,
                        onPressed: busy || syncing || users.isEmpty
                            ? null
                            : () async {
                                unawaited(context.read<NotificationSyncAllCubit>().start());
                                await context.pushNamed(ScreenPaths.notificationSyncAll);
                              },
                      );
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.checklist_outlined),
                    tooltip: tr.selection.enter,
                    onPressed: busy || users.isEmpty
                        ? null
                        : () => context.read<ManageAccountBloc>().add(const ManageAccountSelectionStarted()),
                  ),
                ],
              ),
        body: SafeArea(bottom: false, child: body),
      ),
    );
  }

  AppBar _buildSelectionAppBar(
    BuildContext context,
    ManageAccountState selection,
    List<StoredAccount> users,
    int? currentUid,
  ) {
    final tr = context.t.manageAccountPage.selection;
    final bloc = context.read<ManageAccountBloc>();
    final deleting = selection.status == ManageAccountStatus.deleting;
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close),
        tooltip: context.t.general.close,
        onPressed: deleting ? null : () => bloc.add(const ManageAccountSelectionCleared()),
      ),
      title: Text(tr.count(count: selection.selectedUids.length)),
      actions: [
        IconButton(
          icon: const Icon(Icons.select_all_outlined),
          tooltip: tr.selectAll,
          onPressed: deleting
              ? null
              : () => bloc.add(ManageAccountSelectAllRequested(users.map((e) => e.user.uid!).toList())),
        ),
        IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: tr.delete,
          onPressed: deleting || selection.selectedUids.isEmpty
              ? null
              : () async {
                  final includesCurrent = currentUid != null && selection.selectedUids.contains(currentUid);
                  final confirmed = await showQuestionDialog(
                    context: context,
                    title: tr.delete,
                    message: [
                      tr.confirm(count: selection.selectedUids.length),
                      if (includesCurrent) tr.currentHint,
                    ].join('\n\n'),
                    dangerous: true,
                  );
                  if (confirmed != true || !context.mounted) {
                    return;
                  }
                  bloc.add(const ManageAccountDeleteSelectedRequested());
                },
        ),
      ],
    );
  }
}

class _UserInfoListTile extends StatelessWidget with LoggerMixin {
  const _UserInfoListTile({
    required this.userInfo,
    required this.lastCheckin,
    required this.sessionExpiredAt,
    required this.currentUid,
    required this.selecting,
    required this.selected,
    required this.enabled,
  });

  /// User info displayed in this widget.
  final UserLoginInfo userInfo;

  /// When this account last checked in from this device, null when never.
  final DateTime? lastCheckin;

  /// When the app learned that the forum session of this account is dead, null while nothing is known (issue #25).
  final DateTime? sessionExpiredAt;

  /// Uid of the current account, see [AuthenticationRepository.effectiveCurrentUid].
  final int? currentUid;

  /// Whether the page is in selection mode.
  final bool selecting;

  /// Whether this account is selected.
  final bool selected;

  /// Whether the tile reacts to taps.
  final bool enabled;

  /// Why this account did not check in during the auto check-in of this app run, null when it did or when nothing
  /// is known.
  ///
  /// "Already checked in" is not a failure: it is recorded as checked in today like a success.
  String? _autoCheckinFailure(BuildContext context) {
    final state = context.watch<AutoCheckinBloc>().state;
    if (state is! AutoCheckinStateFinished) {
      return null;
    }
    for (final (user, result) in state.failed) {
      if (user.uid == userInfo.uid && isCheckinFailure(result)) {
        return CheckinResult.message(context, result);
      }
    }
    return null;
  }

  /// Open the login page with the name of this account filled in: the way to make an expired login work again.
  Future<void> _loginAgain(BuildContext context) async =>
      context.pushNamed(ScreenPaths.login, queryParameters: {'username': '${userInfo.username}'});

  @override
  Widget build(BuildContext context) {
    final tr = context.t.manageAccountPage;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isCurrentUser = userInfo.uid! == currentUid;
    final checkedIn = isCheckedInToday(lastCheckin);
    final failure = checkedIn ? null : _autoCheckinFailure(context);
    final expired = sessionExpiredAt != null;
    final bloc = context.read<ManageAccountBloc>();

    // An expired login shows the way to fix it right in the tile instead of the chip; the chip is back once the
    // account logged in again. Nothing in selection mode, where a tap on the tile selects it.
    final Widget? trailing;
    if (expired && !selecting) {
      trailing = TextButton.icon(
        onPressed: enabled ? () async => _loginAgain(context) : null,
        style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
        icon: const Icon(Icons.login_outlined, size: 18),
        label: Text(tr.sessionExpired.loginAgain),
      );
    } else if (isCurrentUser) {
      // Same rounded pill as the other status marks of the app.
      trailing = DecoratedBox(
        decoration: BoxDecoration(
          color: colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(appInnerRadius),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Text(
            tr.online,
            style: textTheme.labelMedium?.copyWith(
              color: colorScheme.onSecondaryContainer,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      );
    } else {
      trailing = null;
    }

    return ListTile(
      enabled: enabled,
      selected: selected,
      selectedTileColor: colorScheme.primaryContainer.withValues(alpha: 0.35),
      leading: selected
          ? CircleAvatar(
              backgroundColor: colorScheme.primary,
              foregroundColor: colorScheme.onPrimary,
              child: const Icon(Icons.check),
            )
          : HeroUserAvatar(username: userInfo.username!, avatarUrl: null, disableHero: true),
      title: Text(userInfo.username!, style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('UID ${userInfo.uid!}', style: textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant)),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                checkedIn ? Icons.check_circle_outline : Icons.radio_button_unchecked,
                size: 16,
                color: checkedIn ? colorScheme.primary : colorScheme.onSurfaceVariant,
              ),
              sizedBoxW4H4,
              Flexible(child: Text(checkedIn ? tr.checkin.today : tr.checkin.notYet)),
            ],
          ),
          if (failure != null) Text(failure, style: textTheme.bodySmall?.copyWith(color: colorScheme.error)),
          if (expired)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, size: 16, color: colorScheme.error),
                sizedBoxW4H4,
                Flexible(
                  child: Text(tr.sessionExpired.hint, style: textTheme.bodySmall?.copyWith(color: colorScheme.error)),
                ),
              ],
            ),
        ],
      ),
      trailing: trailing,
      onTap: !enabled
          ? null
          : selecting
          ? () => bloc.add(ManageAccountSelectionToggled(userInfo.uid!))
          : () async =>
                openManageUserDialog(context: context, userInfo: userInfo, heroTag: '', isCurrentUser: isCurrentUser),
      onLongPress: !enabled || selecting ? null : () => bloc.add(ManageAccountSelectionToggled(userInfo.uid!)),
    );
  }
}
