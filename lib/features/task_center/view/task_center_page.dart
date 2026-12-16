import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/authentication/utils/account_changes.dart';
import 'package:tsdm_client/features/authentication/utils/login_again.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/task_center/cubit/task_center_cubit.dart';
import 'package:tsdm_client/features/task_center/models/task_center.dart';
import 'package:tsdm_client/features/task_center/repository/task_center_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/retry_button.dart';
import 'package:tsdm_client/utils/show_dialog.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/indicator.dart';

/// The forum's task center: the tasks to apply for, in progress and completed.
class TaskCenterPage extends StatefulWidget {
  /// An injected [controller] is owned by its caller.
  const TaskCenterPage({super.key, this.controller});

  /// Optional controller for deterministic tests.
  final TaskCenterCubit? controller;

  @override
  State<TaskCenterPage> createState() => _TaskCenterPageState();
}

class _TaskCenterPageState extends State<TaskCenterPage> with SingleTickerProviderStateMixin {
  late final TaskCenterCubit _cubit;
  late final TabController _tabs;
  StreamSubscription<AuthStatus>? _authSubscription;

  TaskCenterTab get _tab => TaskCenterTab.values[_tabs.index];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: TaskCenterTab.values.length, vsync: this)
      ..addListener(() {
        if (_tabs.indexIsChanging) return;
        // The app bar's buttons follow the tab shown.
        setState(() {});
        unawaited(_cubit.ensureLoaded(_tab));
      });
    if (widget.controller case final controller?) {
      _cubit = controller;
    } else {
      final auth = context.read<AuthenticationRepository>();
      _cubit = TaskCenterCubit(
        currentUid: () => auth.effectiveCurrentUid,
        repository: () => TaskCenterRepository.network(getIt.get<NetClientProvider>()),
      );
      _authSubscription = listenAccountChanges(
        auth,
        onLoggingIn: _cubit.invalidate,
        onChanged: () {
          _cubit.invalidate();
          unawaited(_cubit.load(_tab));
        },
      );
    }
    unawaited(_cubit.load(_tab));
  }

  @override
  void dispose() {
    unawaited(_authSubscription?.cancel());
    _tabs.dispose();
    if (widget.controller == null) unawaited(_cubit.close());
    super.dispose();
  }

  /// The list of the tab shown again, as the app bar's refresh asks: nothing while that list loads or a task is being
  /// sent.
  void _refresh() {
    final state = _cubit.state;
    if (state.busyTaskId != null || state.tab(_tab).loading) return;
    unawaited(_cubit.load(_tab));
  }

  Widget _result(TaskCenterState state, TranslationsTaskCenterEn tr) {
    final result = state.result!;
    final name = context.displayText(state.resultName);
    final (text, tone, icon) = switch (result.outcome) {
      TaskActionOutcome.applied => (tr.applied(name: name), AppNoticeTone.info, Icons.check_circle_outline),
      TaskActionOutcome.rewarded => (tr.rewarded(name: name), AppNoticeTone.info, Icons.redeem_outlined),
      TaskActionOutcome.gaveUp => (tr.gaveUp(name: name), AppNoticeTone.info, Icons.check_circle_outline),
      TaskActionOutcome.inProgress => (tr.inProgress(name: name), AppNoticeTone.warning, Icons.timelapse),
      TaskActionOutcome.failed => (tr.failed(name: name), AppNoticeTone.error, Icons.error_outline),
      TaskActionOutcome.refused => (tr.refused(name: name), AppNoticeTone.error, Icons.block_outlined),
      // Never kept as a result (the cubit shows the login instead); listed for an exhaustive switch.
      TaskActionOutcome.loginRequired => (context.t.general.needLogin, AppNoticeTone.warning, Icons.login),
      TaskActionOutcome.unconfirmed => (tr.unconfirmed(name: name), AppNoticeTone.warning, Icons.help_outline),
    };
    final message = result.message;
    return Padding(
      padding: const EdgeInsets.only(bottom: appSurfaceGap),
      child: AppNoticeBanner(
        key: const ValueKey('task-center-result'),
        tone: tone,
        icon: icon,
        title: message != null ? text : null,
        message: context.displayTextOr(message, text),
        selectable: message != null,
        actions: [
          IconButton(
            key: const ValueKey('task-center-result-close'),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            icon: const Icon(Icons.close),
            onPressed: _cubit.dismissResult,
          ),
        ],
      ),
    );
  }

  /// Something sent from a task's page changes the lists: they are all loaded again.
  Future<void> _openDetail(ForumTask task) async {
    final acted = await context.pushNamed<bool>(ScreenPaths.taskDetail, pathParameters: {'taskId': '${task.id}'});
    if (acted ?? false) await _cubit.reloadAll(_tab);
  }

  /// The apply and the claim are GETs that write: sent only once the user confirmed, once.
  Future<void> _confirmAndAct(TaskCenterTab tab, ForumTask task, TranslationsTaskCenterEn tr) async {
    final name = context.displayText(task.name);
    final (title, message) = switch (task.action!) {
      TaskActionKind.apply => (tr.apply, tr.confirmApply(name: name)),
      TaskActionKind.draw => (tr.claim, tr.confirmClaim(name: name)),
      TaskActionKind.giveUp => (tr.giveUp, tr.confirmGiveUp(name: name)),
    };
    final ok = await showQuestionDialog(context: context, title: title, message: message);
    if (ok != true || !mounted) return;
    await _cubit.act(tab, task);
  }

  Widget _button(TaskCenterState state, TaskCenterTab tab, ForumTask task, TranslationsTaskCenterEn tr) {
    if (state.busyTaskId == task.id) {
      return const Padding(
        padding: EdgeInsets.all(8),
        child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    final onPressed = state.busyTaskId != null ? null : () => unawaited(_confirmAndAct(tab, task, tr));
    return switch (task.action!) {
      TaskActionKind.apply => FilledButton.tonalIcon(
        key: ValueKey('task-apply-${task.id}'),
        onPressed: onPressed,
        icon: const Icon(Icons.add_task),
        label: Text(tr.apply),
      ),
      TaskActionKind.draw when task.claimable => FilledButton.icon(
        key: ValueKey('task-claim-${task.id}'),
        onPressed: onPressed,
        icon: const Icon(Icons.redeem_outlined),
        label: Text(tr.claim),
      ),
      TaskActionKind.draw => OutlinedButton.icon(
        key: ValueKey('task-claim-${task.id}'),
        onPressed: onPressed,
        icon: const Icon(Icons.redeem_outlined),
        label: Text(tr.claim),
      ),
      // The lists never offer it (only a task's page does); listed for an exhaustive switch.
      TaskActionKind.giveUp => TextButton.icon(
        key: ValueKey('task-give-up-${task.id}'),
        onPressed: onPressed,
        icon: const Icon(Icons.close),
        label: Text(tr.giveUp),
      ),
    };
  }

  Widget _card(TaskCenterState state, TaskCenterTab tab, ForumTask task, TranslationsTaskCenterEn tr) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final muted = textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant);
    final progress = task.progress;
    return AppSurface(
      key: ValueKey('task-${tab.item}-${task.id}'),
      onTap: state.detailAvailable ? () => unawaited(_openDetail(task)) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.displayText(task.name), style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
          if (task.description.isNotEmpty) ...[sizedBoxW4H4, Text(context.displayText(task.description), style: muted)],
          if (task.reward.isNotEmpty) ...[
            sizedBoxW8H8,
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(Icons.card_giftcard_outlined, size: 16, color: colorScheme.primary),
                ),
                sizedBoxW4H4,
                Expanded(child: Text(context.displayText(task.reward), style: textTheme.bodyMedium)),
              ],
            ),
          ],
          if (progress != null) ...[
            sizedBoxW12H12,
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: progress / 100, minHeight: 8),
                  ),
                ),
                sizedBoxW8H8,
                Text(
                  tr.progress(percent: progress == progress.roundToDouble() ? progress.toInt() : progress),
                  style: textTheme.labelLarge,
                ),
              ],
            ),
          ],
          if (task.note case final note?) ...[sizedBoxW8H8, Text(context.displayText(note), style: muted)],
          if (task.action != null || task.blockedReason != null) ...[
            sizedBoxW12H12,
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: task.action != null
                  ? _button(state, tab, task, tr)
                  : FilledButton.tonal(onPressed: null, child: Text(context.displayText(task.blockedReason!))),
            ),
          ],
        ],
      ),
    );
  }

  Widget _list(TaskCenterState state, TaskCenterTab tab, TranslationsTaskCenterEn tr) {
    final tabState = state.tab(tab);
    final list = tabState.list;
    final result = state.result;
    if (list == null) {
      if (tabState.failed) {
        return buildRetryButton(context, () => unawaited(_cubit.load(tab)), message: context.t.general.failedToLoad);
      }
      return const CenteredCircularIndicator();
    }
    return RefreshIndicator(
      onRefresh: () => _cubit.load(tab),
      child: AppCenteredList(
        builder: (context, padding, width) {
          final columns = appColumnsFor(width);
          final gap = width < 600 ? appSurfaceGapCompact : appSurfaceGap;
          final tasks = list.tasks;
          return ListView(
            padding: padding.copyWith(top: 12, bottom: 12),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              if (result != null && state.resultTab == tab) _result(state, tr),
              if (list.message case final message?)
                AppStateView(icon: Icons.task_alt, message: context.displayText(message), scrollable: false)
              else if (tasks.isEmpty)
                AppStateView(icon: Icons.task_alt, message: tr.empty, scrollable: false),
              for (var row = 0; row < appRowCount(tasks.length, columns); row++)
                Padding(
                  padding: EdgeInsets.only(top: row == 0 ? 0 : gap),
                  child: AppColumnsRow(
                    row: row,
                    columns: columns,
                    count: tasks.length,
                    gap: gap,
                    itemBuilder: (context, index) => _card(state, tab, tasks[index], tr),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  // F5 and Ctrl+R do what the refresh button of the app bar does.
  @override
  Widget build(BuildContext context) => KeyboardPageActions(onRefresh: _refresh, child: _buildPage(context));

  Widget _buildPage(BuildContext context) => BlocBuilder<TaskCenterCubit, TaskCenterState>(
    bloc: _cubit,
    builder: (context, state) {
      final tr = context.t.taskCenter;
      final Widget body;
      if (state.loginRequired) {
        body = AppStateView(
          icon: Icons.login,
          message: tr.loginRequired,
          action: FilledButton.tonalIcon(
            onPressed: () async {
              await pushLoginAgain(context);
              if (mounted) await _cubit.load(_tab);
            },
            icon: const Icon(Icons.login),
            label: Text(context.t.loginPage.login),
          ),
        );
      } else {
        body = TabBarView(
          controller: _tabs,
          children: [for (final tab in TaskCenterTab.values) _list(state, tab, tr)],
        );
      }
      return Scaffold(
        appBar: AppBar(
          title: Text(tr.title),
          actions: [
            IconButton(
              tooltip: tr.refresh,
              // Never turned off: a button turned off hands the keyboard focus to the one before it (Back), where the
              // next Enter leaves the page. A press meanwhile does nothing (_refresh). The spinner shows the list
              // loading again while it stays on screen; without a list the body has its own.
              icon: state.tab(_tab).loading && state.tab(_tab).list != null
                  ? sizedCircularProgressIndicator
                  : const Icon(Icons.refresh),
              onPressed: _refresh,
            ),
            IconButton(
              tooltip: tr.openBrowser,
              icon: const Icon(Icons.open_in_browser_outlined),
              onPressed: () async => context.dispatchAsUrl(_tab.url, external: true),
            ),
          ],
          bottom: state.loginRequired
              ? null
              : TabBar(
                  controller: _tabs,
                  tabs: [
                    Tab(text: tr.tabAvailable),
                    Tab(text: tr.tabDoing),
                    Tab(text: tr.tabDone),
                  ],
                ),
        ),
        body: SafeArea(child: body),
      );
    },
  );
}
