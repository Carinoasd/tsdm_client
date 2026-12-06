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
import 'package:tsdm_client/features/in_app_browser/utils/link_routing.dart';
import 'package:tsdm_client/features/in_app_browser/utils/open_forum_page.dart';
import 'package:tsdm_client/features/need_login/view/need_login_page.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/browser_launcher.dart';
import 'package:tsdm_client/utils/html/html_muncher.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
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
          IconButton(
            key: const ValueKey('exchange-open-web'),
            icon: const Icon(Icons.open_in_new_outlined),
            tooltip: context.t.general.openInBrowser,
            onPressed: () async => openExchangeMessageWebPage(context),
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
  late final ExchangeMessageDetailCubit _cubit = ExchangeMessageDetailCubit(
    widget.repository ?? ExchangeMessageRepository(),
    widget.hhid,
  );

  @override
  void initState() {
    super.initState();
    unawaited(_cubit.load());
  }

  @override
  void dispose() {
    unawaited(_cubit.close());
    super.dispose();
  }

  Widget _buildMirrors(BuildContext context, ExchangeMirrors mirrors) {
    final tr = context.t.exchangeMessage;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final own = switch (mirrors.ownStatus) {
      null => null,
      ExchangeOwnMirrorStatus.pending => tr.ownMirror.pending,
      ExchangeOwnMirrorStatus.confirmed => tr.ownMirror.confirmed,
      ExchangeOwnMirrorStatus.cancelled => tr.ownMirror.cancelled(reason: mirrors.ownReason),
      ExchangeOwnMirrorStatus.revoked => tr.ownMirror.revoked(reason: mirrors.ownReason),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (mirrors.approved.isNotEmpty) ...[
          const Divider(height: 24),
          Text(tr.mirrors, style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          for (final m in mirrors.approved)
            Padding(
              padding: edgeInsetsT8,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SingleLineText(
                    [m.username, if (m.confirmedAt != null) m.confirmedAt!.yyyyMMDDHHMM()].join(
                      context.t.general.listSeparator,
                    ),
                    style: textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                  InkWell(
                    onTap: () async => context.dispatchAsUrl(m.url, external: true),
                    onLongPress: () async {
                      await Clipboard.setData(ClipboardData(text: m.url));
                      if (context.mounted) {
                        showSnackBar(context: context, message: context.t.general.copiedToClipboard);
                      }
                    },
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
              if (body != null) munchElement(context, body),
              if (detail.deliveryNotice.isNotEmpty) ...[
                sizedBoxW12H12,
                Text(detail.deliveryNotice, style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
              ],
              if (detail.mirrors case final mirrors?) _buildMirrors(context, mirrors),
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
