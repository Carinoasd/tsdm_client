import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/extensions/date_time.dart';
import 'package:tsdm_client/features/exchange_message/cubit/exchange_message_cubit.dart';
import 'package:tsdm_client/features/exchange_message/models/exchange_message.dart';
import 'package:tsdm_client/features/exchange_message/repository/exchange_message_repository.dart';
import 'package:tsdm_client/features/exchange_message/view/exchange_mirror_pages.dart';
import 'package:tsdm_client/features/in_app_browser/utils/link_routing.dart';
import 'package:tsdm_client/features/in_app_browser/utils/open_forum_page.dart';
import 'package:tsdm_client/features/medal_title_tools/widgets/common.dart' show showToolsConfirm;
import 'package:tsdm_client/features/need_login/view/need_login_page.dart';
import 'package:tsdm_client/features/netdisk/utils/netdisk_parser.dart' show netdiskTextOf, parseNetdiskLinks;
import 'package:tsdm_client/features/netdisk/widgets/netdisk_row.dart';
import 'package:tsdm_client/features/thread/v1/utils/post_export.dart' show PostExportFormat, postHtmlToText;
import 'package:tsdm_client/features/thread/v1/utils/thread_export_action.dart' show exportLabelsOf;
import 'package:tsdm_client/features/tsdmapp/small_form.dart' show currentLoginUid;
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/browser_launcher.dart';
import 'package:tsdm_client/utils/clipboard.dart';
import 'package:tsdm_client/utils/html/html_muncher.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/copy_content_dialog.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/heroes.dart';
import 'package:tsdm_client/widgets/indicator.dart';
import 'package:tsdm_client/widgets/list_footer.dart';
import 'package:tsdm_client/widgets/list_skeleton.dart';
import 'package:tsdm_client/widgets/single_line_text.dart';
import 'package:universal_html/parsing.dart';

/// Open the forum's web page of the exchange messages ([exchangeMessageWebUrl], [hhid] the one message) in a browser,
/// signed in with the account in use where the in-app browser runs; tells the user when no browser could start.
Future<void> openExchangeMessageWebPage(BuildContext context, [int? hhid]) async {
  if (!await openForumPageInBrowser(GoRouter.of(context), exchangeMessageWebUrl(hhid)) && context.mounted) {
    showSnackBar(context: context, message: context.t.exchangeMessage.browserFailed);
  }
}

/// The exchange messages ([ScreenPaths.exchangeMessages]), or one of them ([hhid], [ScreenPaths.exchangeMessageDetail]):
/// shown by the app when the forum's plugin has them (`status` says so, asked first when not known yet), the forum's
/// web page in a browser in place of this page otherwise.
class ExchangeMessagesGate extends StatefulWidget {
  /// Constructor.
  const ExchangeMessagesGate({this.hhid, super.key});

  /// The message to show; the list when null.
  final int? hhid;

  @override
  State<ExchangeMessagesGate> createState() => _ExchangeMessagesGateState();
}

class _ExchangeMessagesGateState extends State<ExchangeMessagesGate> {
  /// Whether the plugin has the exchange messages; null until `status` told.
  bool? _api = TsdmAppApi.knowsExchangeMessages ? true : null;

  @override
  void initState() {
    super.initState();
    if (_api == null) {
      unawaited(() async {
        await TsdmAppApi.ensureStatus(getIt.get<NetClientProvider>());
        if (!mounted) {
          return;
        }
        final api = TsdmAppApi.knowsExchangeMessages;
        setState(() => _api = api);
        if (!api) {
          await _openWebInstead();
        }
      }());
    }
  }

  /// The web page in place of this page: the in-app browser where it runs, the external browser elsewhere.
  Future<void> _openWebInstead() async {
    final router = GoRouter.of(context);
    final url = exchangeMessageWebUrl(widget.hhid);
    if (await inAppBrowserAvailable()) {
      unawaited(router.pushReplacementNamed(ScreenPaths.inAppBrowser, queryParameters: {'url': url}));
      return;
    }
    try {
      await openInExternalBrowser(Uri.parse(url));
    } on Object catch (e, st) {
      talker.handle(e, st, 'failed to open the exchange messages externally');
    }
    if (mounted && router.canPop()) {
      router.pop();
    }
  }

  @override
  Widget build(BuildContext context) => switch ((_api, widget.hhid)) {
    (true, final int hhid) => ExchangeMessageDetailPage(hhid: hhid),
    (true, null) => const ExchangeMessageListPage(),
    _ => Scaffold(
      appBar: AppBar(title: Text(context.t.exchangeMessage.title)),
      body: const CenteredCircularIndicator(),
    ),
  };
}

/// The page shown when the plugin gave no usable answer: the forum's web page offered instead.
Widget _webInstead(BuildContext context, [int? hhid]) => AppStateView(
  icon: Icons.public_outlined,
  message: context.t.exchangeMessage.title,
  action: FilledButton.tonalIcon(
    icon: const Icon(Icons.open_in_new_outlined),
    label: Text(context.t.general.openInBrowser),
    onPressed: () async => openExchangeMessageWebPage(context, hhid),
  ),
);

/// The exchange messages of the account in use, the latest first, page by page; the notices of the account's
/// cancelled mirrors above them.
class ExchangeMessageListPage extends StatefulWidget {
  /// Constructor.
  const ExchangeMessageListPage({this.repository, super.key});

  /// Repository of the list; the forum's when null (tests inject their own).
  final ExchangeMessageRepository? repository;

  @override
  State<ExchangeMessageListPage> createState() => _ExchangeMessageListPageState();
}

class _ExchangeMessageListPageState extends State<ExchangeMessageListPage> {
  late final ExchangeMessageListCubit _cubit = ExchangeMessageListCubit(
    widget.repository ?? ExchangeMessageRepository(),
  );
  final _refresh = EasyRefreshController(controlFinishRefresh: true);
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    unawaited(_cubit.load());
  }

  @override
  void dispose() {
    _refresh.dispose();
    _scroll.dispose();
    unawaited(_cubit.close());
    super.dispose();
  }

  Future<void> _open(int hhid) async {
    await context.pushNamed(ScreenPaths.exchangeMessageDetail, pathParameters: {'hhid': '$hhid'});
    if (ExchangeCountsStore.wasOpened(hhid)) {
      _cubit.markOpened(hhid);
    }
  }

  Widget _buildRow(BuildContext context, ExchangeMessageSummary m) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final time = m.time;
    return AppSurface(
      key: ValueKey('exchange-message-${m.hhid}'),
      onTap: () async => _open(m.hhid),
      child: Row(
        children: [
          HeroUserAvatar(username: m.sender.name, avatarUrl: m.sender.avatarUrl, disableHero: true),
          sizedBoxW12H12,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  m.subject,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(fontWeight: m.read ? FontWeight.normal : FontWeight.w700),
                ),
                sizedBoxW4H4,
                SingleLineText(
                  [m.sender.name, if (time != null) time.yyyyMMDDHHMM()].join(context.t.general.listSeparator),
                  style: textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (!m.read) ...[
            sizedBoxW8H8,
            Badge(key: ValueKey('exchange-unread-${m.hhid}'), smallSize: 8, backgroundColor: colorScheme.primary),
          ],
        ],
      ),
    );
  }

  Widget _buildNotice(BuildContext context, ExchangeCancelNotice n) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return AppSurface(
      key: ValueKey('exchange-cancel-${n.hhid}'),
      color: colorScheme.errorContainer,
      onTap: () async => _open(n.hhid),
      child: Row(
        children: [
          Icon(Icons.link_off_outlined, color: colorScheme.onErrorContainer),
          sizedBoxW12H12,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleLineText(n.subject, style: textTheme.titleSmall?.copyWith(color: colorScheme.onErrorContainer)),
                Text(
                  context.t.exchangeMessage.mirrorCancelled(reason: n.reason),
                  style: textTheme.bodySmall?.copyWith(color: colorScheme.onErrorContainer),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context, ExchangeMessageListState state) => EasyRefresh.builder(
    controller: _refresh,
    scrollController: _scroll,
    header: const MaterialHeader(),
    onRefresh: _cubit.load,
    childBuilder: (context, physics) => AppCenteredList(
      maxWidth: appReadingMaxWidth,
      builder: (context, side, _) {
        final padding = side.copyWith(top: 12, bottom: 12).add(context.safePadding());
        if (state.messages.isEmpty && state.cancelNotices.isEmpty) {
          return ListView(
            physics: physics,
            controller: _scroll,
            padding: padding,
            children: [
              const SizedBox(height: 32),
              AppStateView(
                icon: Icons.mark_email_read_outlined,
                message: context.t.exchangeMessage.empty,
                scrollable: false,
              ),
            ],
          );
        }
        final notices = state.cancelNotices;
        final count = notices.length + state.messages.length;
        return ListView.separated(
          physics: physics,
          controller: _scroll,
          padding: padding,
          itemCount: count + 1,
          itemBuilder: (context, index) => index == count
              ? ListFooter(
                  status: listFooterStatus(
                    hasMore: state.hasMore,
                    loading: state.loadingMore || state.refreshing,
                    failed: state.loadMoreFailed,
                  ),
                  itemCount: state.messages.length,
                  failure: state.failure,
                  onLoadMore: _cubit.loadMore,
                  onRetry: _cubit.loadMore,
                )
              : index < notices.length
              ? _buildNotice(context, notices[index])
              : _buildRow(context, state.messages[index - notices.length]),
          separatorBuilder: (context, index) => const SizedBox(height: appSurfaceGapCompact),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t.exchangeMessage.title),
        actions: [
          // The mirrors the account received as a thread author, with how many wait for it (plugin 4.4.0).
          if (TsdmAppApi.knowsExchangeMirrors)
            ValueListenableBuilder<({int uid, ExchangeCounts counts})?>(
              valueListenable: ExchangeCountsStore.latest,
              builder: (context, latest, _) {
                final pending = latest != null && latest.uid == currentLoginUid() ? latest.counts.mirrorPending : 0;
                return IconButton(
                  key: const ValueKey('exchange-open-mirrors'),
                  tooltip: context.t.exchangeMessage.received,
                  icon: Badge(
                    isLabelVisible: pending > 0,
                    label: Text('$pending'),
                    child: const Icon(Icons.move_to_inbox_outlined),
                  ),
                  onPressed: () async => context.pushNamed(ScreenPaths.exchangeMirrors),
                );
              },
            ),
          // The tools (plugin 4.5.0) with a number stay in the bar: the dead-link reports the account received with how
          // many wait, the moderators' management for an account that manages a forum's mirrors. The others are in the
          // menu, so the title keeps its room on a phone.
          if (TsdmAppApi.knowsExchangeTools) ...[
            ValueListenableBuilder<({int uid, ExchangeCounts counts})?>(
              valueListenable: ExchangeCountsStore.latest,
              builder: (context, latest, _) {
                final pending = latest != null && latest.uid == currentLoginUid() ? latest.counts.alertPending : 0;
                return IconButton(
                  key: const ValueKey('exchange-open-alerts'),
                  tooltip: context.t.exchangeMessage.alerts.title,
                  icon: Badge(
                    isLabelVisible: pending > 0,
                    label: Text('$pending'),
                    child: const Icon(Icons.link_off_outlined),
                  ),
                  onPressed: () async => context.pushNamed(ScreenPaths.exchangeAlerts),
                );
              },
            ),
            BlocBuilder<ExchangeMessageListCubit, ExchangeMessageListState>(
              bloc: _cubit,
              buildWhen: (prev, curr) => prev.staff != curr.staff,
              builder: (context, state) {
                final staff = state.staff;
                if (staff == null) {
                  return const SizedBox.shrink();
                }
                return IconButton(
                  key: const ValueKey('exchange-open-staff'),
                  tooltip: context.t.exchangeMessage.staff.title,
                  icon: Badge(
                    isLabelVisible: staff.total > 0,
                    label: Text('${staff.total}'),
                    child: const Icon(Icons.admin_panel_settings_outlined),
                  ),
                  onPressed: () async {
                    await context.pushNamed(ScreenPaths.exchangeStaff);
                    // What waits there changed with what was handled.
                    if (mounted) {
                      await _cubit.load();
                    }
                  },
                );
              },
            ),
          ],
          PopupMenuButton<VoidCallback>(
            key: const ValueKey('exchange-open-more'),
            onSelected: (open) => open(),
            itemBuilder: (context) => [
              if (TsdmAppApi.knowsExchangeTools) ...[
                PopupMenuItem(
                  key: const ValueKey('exchange-open-my-mirrors'),
                  value: () => unawaited(context.pushNamed(ScreenPaths.exchangeMyMirrors)),
                  child: Text(context.t.exchangeMessage.myMirrors.title),
                ),
                PopupMenuItem(
                  key: const ValueKey('exchange-open-ranking'),
                  value: () => unawaited(context.pushNamed(ScreenPaths.exchangeRanking)),
                  child: Text(context.t.exchangeMessage.ranking.title),
                ),
              ],
              PopupMenuItem(
                key: const ValueKey('exchange-open-web'),
                value: () => unawaited(openExchangeMessageWebPage(context)),
                child: Text(context.t.general.openInBrowser),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: BlocConsumer<ExchangeMessageListCubit, ExchangeMessageListState>(
          bloc: _cubit,
          listenWhen: (prev, curr) => prev.refreshing && !curr.refreshing,
          listener: (context, state) {
            _refresh.finishRefresh();
            // A refresh that failed keeps the list on screen and says so.
            if (state.status == ExchangeLoadStatus.success && state.failure != null && !state.loadMoreFailed) {
              showRefreshFailedSnackBar(context, state.failure, onRetry: _cubit.load);
            }
          },
          builder: (context, state) => switch (state.status) {
            ExchangeLoadStatus.initial || ExchangeLoadStatus.loading => const ThreadListSkeleton(),
            ExchangeLoadStatus.needLogin => NeedLoginPage(
              backUri: GoRouterState.of(context).uri,
              needPop: true,
              popCallback: (_) => _cubit.load(),
            ),
            ExchangeLoadStatus.web || ExchangeLoadStatus.notFound => _webInstead(context),
            ExchangeLoadStatus.failure => FailureView(failure: state.failure, onRetry: _cubit.load),
            ExchangeLoadStatus.success => _buildList(context, state),
          },
        ),
      ),
    );
  }
}

/// One exchange message: the exchanged content as the forum renders it, the forum's notice under it, the confirmed
/// mirrors and where the account's own mirror stands. Opening it marks it read on the forum, as the web page does.
class ExchangeMessageDetailPage extends StatefulWidget {
  /// Constructor.
  const ExchangeMessageDetailPage({required this.hhid, this.repository, super.key});

  /// The message.
  final int hhid;

  /// Repository of the message; the forum's when null (tests inject their own).
  final ExchangeMessageRepository? repository;

  @override
  State<ExchangeMessageDetailPage> createState() => _ExchangeMessageDetailPageState();
}

class _ExchangeMessageDetailPageState extends State<ExchangeMessageDetailPage> {
  late final ExchangeMessageRepository _repository = widget.repository ?? ExchangeMessageRepository();
  late final ExchangeMessageDetailCubit _cubit = ExchangeMessageDetailCubit(_repository, widget.hhid);
  final _writing = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    unawaited(_cubit.load());
  }

  @override
  void dispose() {
    _writing.dispose();
    unawaited(_cubit.close());
    super.dispose();
  }

  /// Send [write] once and read the message again (what it shows after the write); [verify] tells a write whose
  /// answer told nothing from the message read again.
  Future<void> _send(
    ExchangeMirrorWrite write,
    Future<ExchangeWriteOutcome> Function() run, {
    bool? Function(ExchangeMessageDetail? after)? verify,
  }) async {
    if (_writing.value) return;
    _writing.value = true;
    var verified = false;
    try {
      await sendExchangeWrite(
        context,
        write: write,
        run: run,
        verify: verify == null
            ? null
            : () async {
                verified = true;
                return verify(await _cubit.refresh());
              },
        onRefresh: () => unawaited(_cubit.refresh()),
      );
    } finally {
      if (mounted) _writing.value = false;
    }
    if (!verified && mounted) {
      await _cubit.refresh();
    }
  }

  Future<void> _submit(ExchangeMessageDetail detail, ExchangeMirrorSubmitForm form) async {
    final filled = await showDialog<({String url, String note})>(
      context: context,
      builder: (context) => _MirrorSubmitDialog(form: form),
    );
    if (filled == null || !mounted) return;
    await _send(
      ExchangeMirrorWrite.submit,
      () => _repository.submitMirror(detail.viewerUid, form, filled.url, filled.note),
      verify: (after) => exchangeMirrorSubmitted(after, filled.url),
    );
  }

  Future<void> _report(ExchangeMessageDetail detail, ExchangeAlertForm form, ExchangeMirror? mirror) async {
    final tr = context.t.exchangeMessage;
    final ok = await showToolsConfirm(
      context,
      title: tr.reportDeadLink,
      confirm: tr.send,
      content: [
        Text(
          mirror == null
              ? tr.reportOriginalConfirm
              : tr.reportMirrorConfirm(name: mirror.username.isEmpty ? '#${mirror.uid}' : mirror.username),
        ),
      ],
    );
    if (!ok || !mounted) return;
    // Nothing of a report is read back: when its answer tells nothing, the member is told sending it again is safe.
    await _send(
      ExchangeMirrorWrite.report,
      () => _repository.reportDeadLink(detail.viewerUid, form, mirrorId: mirror?.id),
    );
  }

  Widget _buildMirrors(BuildContext context, ExchangeMessageDetail detail, ExchangeMirrors mirrors) {
    final tr = context.t.exchangeMessage;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final own = switch (mirrors.ownStatus) {
      null => null,
      ExchangeMirrorStatus.pending => tr.ownMirror.pending,
      ExchangeMirrorStatus.confirmed => tr.ownMirror.confirmed,
      ExchangeMirrorStatus.cancelled => tr.ownMirror.cancelled(reason: mirrors.ownReason),
      ExchangeMirrorStatus.revoked => tr.ownMirror.revoked(reason: mirrors.ownReason),
    };
    final alert = detail.alert;
    final submit = mirrors.submit;
    final own0 = mirrors.ownStatus;
    // Why no form is offered, as the web page says it (plugin 4.4.0 only: an older one offers none anyway).
    final closed = !mirrors.formsKnown || submit != null || (own0 != null && own0 != ExchangeMirrorStatus.pending)
        ? null
        : mirrors.remaining <= 0
        ? tr.noMoreMirrors
        : mirrors.priceBlocked
        ? tr.mirrorPriceBlocked
        : tr.mirrorsClosed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (mirrors.limit > 0 || mirrors.approved.isNotEmpty) ...[
          const Divider(height: 24),
          Row(
            children: [
              Expanded(
                child: Text(tr.mirrors, style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              ),
              if (mirrors.limit > 0)
                Text(
                  tr.mirrorQuota(accepted: mirrors.accepted, limit: mirrors.limit),
                  key: const ValueKey('exchange-mirror-quota'),
                  style: textTheme.labelMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
            ],
          ),
          for (final m in mirrors.approved)
            Padding(
              padding: edgeInsetsT8,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SingleLineText(
                          [m.username, if (m.confirmedAt != null) m.confirmedAt!.yyyyMMDDHHMM()].join(
                            context.t.general.listSeparator,
                          ),
                          style: textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                      ),
                      if (alert != null && m.alertable)
                        ValueListenableBuilder<bool>(
                          valueListenable: _writing,
                          builder: (context, writing, _) => TextButton.icon(
                            key: ValueKey('exchange-report-mirror-${m.id}'),
                            icon: const Icon(Icons.link_off_outlined, size: 18),
                            label: Text(tr.reportDeadLink),
                            onPressed: writing ? null : () async => _report(detail, alert, m),
                          ),
                        ),
                    ],
                  ),
                  InkWell(
                    onTap: () async => context.dispatchAsUrl(m.url, external: true),
                    onLongPress: () async => copyToClipboard(context, m.url),
                    child: Text(
                      m.url,
                      style: textTheme.bodyMedium?.copyWith(
                        color: colorScheme.primary,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                  ),
                  if (m.note.isNotEmpty) SelectableText(m.note, style: textTheme.bodyMedium),
                ],
              ),
            ),
        ],
        if (own != null) ...[
          const Divider(height: 24),
          Text(own, style: textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant)),
        ],
        if (mirrors.rewardError.isNotEmpty) ...[
          sizedBoxW8H8,
          Text(mirrors.rewardError, style: textTheme.bodyMedium?.copyWith(color: colorScheme.error)),
        ],
        if (submit != null) ...[
          if (own == null) const Divider(height: 24) else sizedBoxW12H12,
          if (mirrors.rewards.isNotEmpty) ...[
            Text(
              tr.mirrorReward(reward: exchangeRewardsText(mirrors.rewards)),
              key: const ValueKey('exchange-mirror-reward'),
              style: textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
            ),
            sizedBoxW8H8,
          ],
          ValueListenableBuilder<bool>(
            valueListenable: _writing,
            builder: (context, writing, _) => FilledButton.tonalIcon(
              key: const ValueKey('exchange-mirror-submit'),
              icon: Icon(submit.update ? Icons.edit_outlined : Icons.add_link_outlined),
              label: Text(submit.update ? tr.updateMirror : tr.submitMirror),
              onPressed: writing ? null : () async => _submit(detail, submit),
            ),
          ),
        ] else if (closed != null) ...[
          if (own == null) const Divider(height: 24) else sizedBoxW8H8,
          Text(
            closed,
            key: const ValueKey('exchange-mirror-closed'),
            style: textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
        ],
      ],
    );
  }

  Widget _buildBody(BuildContext context, ExchangeMessageDetail detail) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final body = parseHtmlDocument('<div>${detail.bodyHtml}</div>').body?.children.firstOrNull;
    final time = detail.time;
    return AppCenteredList(
      maxWidth: appReadingMaxWidth,
      builder: (context, side, _) => SingleChildScrollView(
        padding: side.copyWith(top: 8, bottom: 12).add(context.safePadding()),
        child: AppSurface(
          padding: edgeInsetsL16T16R16B16,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(detail.subject, style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              sizedBoxW8H8,
              Row(
                children: [
                  HeroUserAvatar(username: detail.sender.name, avatarUrl: detail.sender.avatarUrl, disableHero: true),
                  sizedBoxW12H12,
                  Expanded(
                    child: SingleLineText(
                      [detail.sender.name, if (time != null) time.yyyyMMDDHHMM()].join(context.t.general.listSeparator),
                      style: textTheme.labelMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
              const Divider(height: 24),
              if (body != null) ...[
                munchElement(context, body),
                // Each share's chips (its codes, the open button): the muncher gives them to a post's links only.
                for (final link in parseNetdiskLinks(netdiskTextOf(body)))
                  Padding(
                    padding: edgeInsetsT8,
                    child: NetdiskRow(link: link),
                  ),
              ],
              if (detail.deliveryNotice.isNotEmpty) ...[
                sizedBoxW12H12,
                Text(detail.deliveryNotice, style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
              ],
              if (detail.alert case final alert?)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _writing,
                    builder: (context, writing, _) => TextButton.icon(
                      key: const ValueKey('exchange-report-original'),
                      icon: const Icon(Icons.link_off_outlined, size: 18),
                      label: Text(context.t.exchangeMessage.reportDeadLink),
                      onPressed: writing ? null : () async => _report(detail, alert, null),
                    ),
                  ),
                ),
              if (detail.mirrors case final mirrors?) _buildMirrors(context, detail, mirrors),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ExchangeMessageDetailCubit, ExchangeMessageDetailState>(
      bloc: _cubit,
      builder: (context, state) {
        final detail = state.detail;
        final body = switch (state.status) {
          ExchangeLoadStatus.initial || ExchangeLoadStatus.loading => const CenteredCircularIndicator(),
          ExchangeLoadStatus.needLogin => NeedLoginPage(
            backUri: GoRouterState.of(context).uri,
            needPop: true,
            popCallback: (_) => _cubit.load(),
          ),
          ExchangeLoadStatus.notFound => AppStateView(
            icon: Icons.mark_email_unread_outlined,
            message: state.notFoundMessage.isEmpty ? context.t.general.noData : state.notFoundMessage,
          ),
          ExchangeLoadStatus.web => _webInstead(context, widget.hhid),
          ExchangeLoadStatus.failure => FailureView(failure: state.failure, onRetry: _cubit.load),
          ExchangeLoadStatus.success => _buildBody(context, detail!),
        };
        return Scaffold(
          appBar: AppBar(
            title: Text(context.t.exchangeMessage.title),
            actions: [
              if (detail != null)
                IconButton(
                  key: const ValueKey('exchange-copy-text'),
                  icon: const Icon(Icons.content_copy_outlined),
                  tooltip: context.t.postCard.copyText,
                  // The text a floor's copy gives: an attachment's address (signed for the account) is left out.
                  onPressed: () async => showCopySelectContentDialog(
                    context: context,
                    data: postHtmlToText(
                      detail.bodyHtml,
                      format: PostExportFormat.plainText,
                      labels: exportLabelsOf(context),
                    ),
                  ),
                ),
              if (detail != null && detail.tid > 0)
                IconButton(
                  key: const ValueKey('exchange-open-thread'),
                  icon: const Icon(Icons.article_outlined),
                  tooltip: context.t.exchangeMessage.openThread,
                  onPressed: () async =>
                      context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': '${detail.tid}'}),
                ),
              IconButton(
                key: const ValueKey('exchange-open-web'),
                icon: const Icon(Icons.open_in_new_outlined),
                tooltip: context.t.general.openInBrowser,
                onPressed: () async => openExchangeMessageWebPage(context, widget.hhid),
              ),
            ],
          ),
          body: SafeArea(top: false, bottom: false, child: body),
        );
      },
    );
  }
}

/// The download address and the note of the account's mirror, filled in before anything is sent; the values of the
/// mirror waiting when it is an update.
class _MirrorSubmitDialog extends StatefulWidget {
  const _MirrorSubmitDialog({required this.form});

  final ExchangeMirrorSubmitForm form;

  @override
  State<_MirrorSubmitDialog> createState() => _MirrorSubmitDialogState();
}

class _MirrorSubmitDialogState extends State<_MirrorSubmitDialog> {
  final _key = GlobalKey<FormState>();
  late final _url = TextEditingController(text: widget.form.url);
  late final _note = TextEditingController(text: widget.form.note);

  @override
  void dispose() {
    _url.dispose();
    _note.dispose();
    super.dispose();
  }

  void _send() {
    if (_key.currentState?.validate() ?? false) {
      Navigator.of(context).pop((url: _url.text.trim(), note: _note.text.trim()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.exchangeMessage;
    final form = widget.form;
    return AlertDialog(
      scrollable: true,
      title: Text(form.update ? tr.updateMirror : tr.submitMirror),
      content: Form(
        key: _key,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('exchange-mirror-url-field'),
              controller: _url,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(labelText: tr.mirrorUrl, hintText: 'https://'),
              inputFormatters: [LengthLimitingTextInputFormatter(form.urlMaxLength)],
              validator: (v) =>
                  exchangeMirrorUrlValid(v ?? '', maxLength: form.urlMaxLength) ? null : tr.mirrorUrlInvalid,
            ),
            sizedBoxW12H12,
            TextFormField(
              key: const ValueKey('exchange-mirror-note-field'),
              controller: _note,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(labelText: tr.mirrorNote),
              inputFormatters: [LengthLimitingTextInputFormatter(form.noteMaxLength)],
              // The exchange plugin takes up to 4000 bytes.
              validator: (v) => (v ?? '').trim().length > form.noteMaxLength ? tr.tooLong : null,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t.general.cancel)),
        FilledButton(key: const ValueKey('exchange-mirror-send'), onPressed: _send, child: Text(tr.send)),
      ],
    );
  }
}
