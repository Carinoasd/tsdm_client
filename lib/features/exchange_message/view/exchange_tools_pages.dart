import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/extensions/date_time.dart';
import 'package:tsdm_client/extensions/list.dart';
import 'package:tsdm_client/features/exchange_message/cubit/exchange_message_cubit.dart';
import 'package:tsdm_client/features/exchange_message/cubit/exchange_tools_cubit.dart';
import 'package:tsdm_client/features/exchange_message/models/exchange_message.dart';
import 'package:tsdm_client/features/exchange_message/repository/exchange_message_repository.dart';
import 'package:tsdm_client/features/exchange_message/view/exchange_mirror_pages.dart';
import 'package:tsdm_client/features/in_app_browser/utils/link_routing.dart';
import 'package:tsdm_client/features/in_app_browser/utils/open_forum_page.dart';
import 'package:tsdm_client/features/medal_title_tools/widgets/common.dart' show showToolsConfirm;
import 'package:tsdm_client/features/need_login/view/need_login_page.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/browser_launcher.dart';
import 'package:tsdm_client/utils/clipboard.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/heroes.dart';
import 'package:tsdm_client/widgets/indicator.dart';
import 'package:tsdm_client/widgets/list_footer.dart';
import 'package:tsdm_client/widgets/list_skeleton.dart';
import 'package:tsdm_client/widgets/single_line_text.dart';

/// A page of the tools of the exchange messages (plugin 4.5.0).
enum ExchangeTool {
  /// The account's own mirrors ([ScreenPaths.exchangeMyMirrors]).
  myMirrors,

  /// The rankings ([ScreenPaths.exchangeRanking]).
  ranking,

  /// The dead-link reports the account received ([ScreenPaths.exchangeAlerts]).
  alerts,

  /// One of them ([ScreenPaths.exchangeAlertDetail]).
  alert,

  /// The moderators' management of the mirrors ([ScreenPaths.exchangeStaff]).
  staff,

  /// The history of an exchanged content ([ScreenPaths.exchangeHistory]).
  history,
}

/// The forum's web page of [tool] ([id] the report or the thread, [mode] the tab of the management).
String exchangeToolWebUrl(ExchangeTool tool, {int id = 0, ExchangeStaffMode mode = ExchangeStaffMode.pending}) =>
    switch (tool) {
      ExchangeTool.myMirrors => exchangeMyMirrorsWebUrl(),
      ExchangeTool.ranking => exchangeRankingWebUrl(),
      ExchangeTool.alerts => exchangeAlertsWebUrl(),
      ExchangeTool.alert => exchangeAlertsWebUrl(id),
      ExchangeTool.staff => exchangeStaffWebUrl(mode),
      ExchangeTool.history => exchangeHistoryWebUrl(id),
    };

/// Open the forum's web page [url] of a tool in a browser, signed in with the account in use where the in-app browser
/// runs.
Future<void> _openWeb(BuildContext context, String url) async {
  if (!await openForumPageInBrowser(GoRouter.of(context), url) && context.mounted) {
    showSnackBar(context: context, message: context.t.exchangeMessage.browserFailed);
  }
}

/// The open-in-browser action of a tool's page.
Widget _webAction(BuildContext context, String url) => IconButton(
  key: const ValueKey('exchange-tool-open-web'),
  icon: const Icon(Icons.open_in_new_outlined),
  tooltip: context.t.general.openInBrowser,
  onPressed: () async => _openWeb(context, url),
);

/// The page shown when the plugin gave no usable answer: the forum's web page offered instead.
Widget _webInstead(BuildContext context, String title, String url) => AppStateView(
  icon: Icons.public_outlined,
  message: title,
  action: FilledButton.tonalIcon(
    icon: const Icon(Icons.open_in_new_outlined),
    label: Text(context.t.general.openInBrowser),
    onPressed: () async => _openWeb(context, url),
  ),
);

/// The forum's words of a refused page, in the app's words when the plugin named them.
String _refusedText(BuildContext context, String key, String message) {
  final tr = context.t.exchangeMessage.outcome;
  return switch (key) {
        'hhmsg_alert_not_found' => tr.alertNotFound,
        'hhmsg_staff_denied' => tr.staffDenied,
        'hhmsg_history_denied' => tr.historyDenied,
        'hhmsg_unavailable' => tr.unavailable,
        'hhmsg_history_version_not_found' => tr.historyVersionNotFound,
        _ => null,
      } ??
      (message.isEmpty ? context.t.general.noData : message);
}

String _name(ExchangeSender s) => s.name.isEmpty ? '#${s.uid}' : s.name;

/// What a dead-link report is about, null for a kind the app does not know.
String? _alertKind(BuildContext context, ExchangeAlertKind kind) => switch (kind) {
  ExchangeAlertKind.mirror => context.t.exchangeMessage.alerts.kindMirror,
  ExchangeAlertKind.original => context.t.exchangeMessage.alerts.kindOriginal,
  ExchangeAlertKind.unknown => null,
};

String _subject(BuildContext context, String subject, int tid) =>
    subject.isEmpty ? context.t.exchangeMessage.threadFallback(tid: '$tid') : subject;

Future<void> _openThread(BuildContext context, int tid) async {
  if (tid > 0) {
    await context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': '$tid'});
  }
}

/// A download address: opened outside the app on tap, copied on long press.
Widget _link(BuildContext context, String url, {Key? key}) {
  final colorScheme = Theme.of(context).colorScheme;
  return InkWell(
    key: key,
    onTap: () async => context.dispatchAsUrl(url, external: true),
    onLongPress: () async => copyToClipboard(context, url),
    child: Text(
      url,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: colorScheme.primary,
        decoration: TextDecoration.underline,
      ),
    ),
  );
}

/// A page of the tools: shown by the app when the forum's plugin has them (`status` says so, asked first when not known
/// yet), the forum's web page in a browser in place of this page otherwise.
class ExchangeToolsGate extends StatefulWidget {
  /// Constructor.
  const ExchangeToolsGate(this.tool, {this.id = 0, this.mode = ExchangeStaffMode.pending, super.key});

  /// The page.
  final ExchangeTool tool;

  /// The report ([ExchangeTool.alert]) or the thread ([ExchangeTool.history]).
  final int id;

  /// The tab of the moderators' management.
  final ExchangeStaffMode mode;

  @override
  State<ExchangeToolsGate> createState() => _ExchangeToolsGateState();
}

class _ExchangeToolsGateState extends State<ExchangeToolsGate> {
  /// Whether the plugin has the tools; null until `status` told.
  bool? _api = TsdmAppApi.knowsExchangeTools ? true : null;

  @override
  void initState() {
    super.initState();
    if (_api == null) {
      unawaited(() async {
        await TsdmAppApi.ensureStatus(getIt.get<NetClientProvider>());
        if (!mounted) {
          return;
        }
        final api = TsdmAppApi.knowsExchangeTools;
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
    final url = exchangeToolWebUrl(widget.tool, id: widget.id, mode: widget.mode);
    if (await inAppBrowserAvailable()) {
      unawaited(router.pushReplacementNamed(ScreenPaths.inAppBrowser, queryParameters: {'url': url}));
      return;
    }
    try {
      await openInExternalBrowser(Uri.parse(url));
    } on Object catch (e, st) {
      talker.handle(e, st, 'failed to open the exchange tool externally');
    }
    if (mounted && router.canPop()) {
      router.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_api != true) {
      return Scaffold(
        appBar: AppBar(title: Text(context.t.exchangeMessage.title)),
        body: const CenteredCircularIndicator(),
      );
    }
    return switch (widget.tool) {
      ExchangeTool.myMirrors => const ExchangeMyMirrorsPage(),
      ExchangeTool.ranking => const ExchangeRankingPage(),
      ExchangeTool.alerts => const ExchangeAlertListPage(),
      ExchangeTool.alert => ExchangeAlertDetailPage(id: widget.id),
      ExchangeTool.staff => ExchangeStaffManagePage(mode: widget.mode),
      ExchangeTool.history => ExchangeHistoryPage(tid: widget.id),
    };
  }
}

/// The body of a paged list of the tools ([ExchangePagedCubit]) in its states: on success the rows of [state] ([row])
/// and what is above them ([header]).
class _PagedBody<A, R> extends StatelessWidget {
  const _PagedBody({
    required this.cubit,
    required this.state,
    required this.refresh,
    required this.scroll,
    required this.title,
    required this.webUrl,
    required this.emptyIcon,
    required this.emptyText,
    required this.row,
    this.header,
  });

  final ExchangePagedCubit<A, R> cubit;
  final ExchangePagedState<A, R> state;
  final EasyRefreshController refresh;
  final ScrollController scroll;
  final String title;
  final String webUrl;
  final IconData emptyIcon;
  final String emptyText;
  final Widget Function(BuildContext context, R row) row;
  final Widget Function(BuildContext context, A answer)? header;

  Widget _list(BuildContext context) => EasyRefresh.builder(
    controller: refresh,
    scrollController: scroll,
    header: const MaterialHeader(),
    onRefresh: cubit.load,
    childBuilder: (context, physics) => AppCenteredList(
      maxWidth: appReadingMaxWidth,
      builder: (context, side, _) {
        final padding = side.copyWith(top: 12, bottom: 12).add(context.safePadding());
        final answer = state.answer;
        final top = header != null && answer != null ? header!(context, answer) : null;
        if (state.rows.isEmpty) {
          return ListView(
            physics: physics,
            controller: scroll,
            padding: padding,
            children: [
              ?top,
              const SizedBox(height: 32),
              AppStateView(icon: emptyIcon, message: emptyText, scrollable: false),
            ],
          );
        }
        final lead = top == null ? 0 : 1;
        final count = state.rows.length;
        return ListView.separated(
          physics: physics,
          controller: scroll,
          padding: padding,
          itemCount: lead + count + 1,
          itemBuilder: (context, index) => index < lead
              ? top!
              : index == lead + count
              ? ListFooter(
                  status: listFooterStatus(
                    hasMore: state.hasMore,
                    loading: state.loadingMore || state.refreshing,
                    failed: state.loadMoreFailed,
                  ),
                  itemCount: count,
                  failure: state.failure,
                  onLoadMore: cubit.loadMore,
                  onRetry: cubit.loadMore,
                )
              : row(context, state.rows[index - lead]),
          separatorBuilder: (context, index) => const SizedBox(height: appSurfaceGapCompact),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) => switch (state.status) {
    ExchangeLoadStatus.initial || ExchangeLoadStatus.loading => const ThreadListSkeleton(),
    ExchangeLoadStatus.needLogin => NeedLoginPage(
      backUri: GoRouterState.of(context).uri,
      needPop: true,
      popCallback: (_) => cubit.load(),
    ),
    ExchangeLoadStatus.web => _webInstead(context, title, webUrl),
    ExchangeLoadStatus.notFound => AppStateView(
      icon: Icons.block_outlined,
      message: _refusedText(context, state.notFoundKey, state.notFoundMessage),
    ),
    ExchangeLoadStatus.failure => FailureView(failure: state.failure, onRetry: () async => cubit.load(fresh: true)),
    ExchangeLoadStatus.success => _list(context),
  };
}

/// The listener of a paged list: the end of a pull to refresh, and a refresh that failed said.
Widget _pagedListener<A, R>({
  required ExchangePagedCubit<A, R> cubit,
  required EasyRefreshController refresh,
  required Widget Function(BuildContext context, ExchangePagedState<A, R> state) builder,
}) => BlocConsumer<ExchangePagedCubit<A, R>, ExchangePagedState<A, R>>(
  bloc: cubit,
  listenWhen: (prev, curr) => prev.refreshing && !curr.refreshing,
  listener: (context, state) {
    refresh.finishRefresh();
    if (state.status == ExchangeLoadStatus.success && state.failure != null && !state.loadMoreFailed) {
      showRefreshFailedSnackBar(context, state.failure, onRetry: cubit.load);
    }
  },
  builder: builder,
);

// ---------------------------------------------------------------- my mirrors

/// The mirrors the account in use submitted, the latest first, page by page; their totals above them.
class ExchangeMyMirrorsPage extends StatefulWidget {
  /// Constructor.
  const ExchangeMyMirrorsPage({this.repository, super.key});

  /// Repository of the list; the forum's when null (tests inject their own).
  final ExchangeMessageRepository? repository;

  @override
  State<ExchangeMyMirrorsPage> createState() => _ExchangeMyMirrorsPageState();
}

class _ExchangeMyMirrorsPageState extends State<ExchangeMyMirrorsPage> {
  late final ExchangeMessageRepository _repository = widget.repository ?? ExchangeMessageRepository();
  late final _cubit = ExchangePagedCubit<ExchangeMyMirrors, ExchangeMyMirror>(
    fetch: (page) => _repository.myMirrors(page: page),
    rowsOf: (a) => a.mirrors,
    pageOf: (a) => a.page,
    hasMoreOf: (a) => a.hasMore,
    idOf: (r) => r.id,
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

  Widget _totals(BuildContext context, ExchangeMyMirrors answer) {
    final tr = context.t.exchangeMessage.mirrorStatus;
    final textTheme = Theme.of(context).textTheme;
    final muted = textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    Widget cell(String key, int n, String label) => Expanded(
      child: Column(
        children: [
          Text('$n', key: ValueKey('exchange-my-total-$key'), style: textTheme.titleLarge),
          Text(label, style: muted),
        ],
      ),
    );
    return AppSurface(
      child: Row(
        children: [
          cell('approved', answer.totals.approved, tr.confirmed),
          cell('rejected', answer.totals.rejected, tr.cancelled),
          cell('pending', answer.totals.pending, tr.pending),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, ExchangeMyMirror m) {
    final tr = context.t.exchangeMessage;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final muted = textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant);
    final time = m.confirmed ?? m.created;
    final pending = m.status == ExchangeMirrorStatus.pending;
    return AppSurface(
      key: ValueKey('exchange-my-mirror-${m.id}'),
      onTap: () async => m.hhid > 0
          ? context.pushNamed(ScreenPaths.exchangeMessageDetail, pathParameters: {'hhid': '${m.hhid}'})
          : _openThread(context, m.tid),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  _subject(context, m.subject, m.tid),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall,
                ),
              ),
              sizedBoxW8H8,
              Text(
                exchangeMirrorStatusText(tr, m.status),
                key: ValueKey('exchange-my-mirror-status-${m.id}'),
                style: textTheme.labelMedium?.copyWith(
                  color: pending ? colorScheme.primary : colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          sizedBoxW4H4,
          if (m.linkable)
            _link(context, m.url, key: ValueKey('exchange-my-mirror-url-${m.id}'))
          else
            SelectableText(m.url, style: textTheme.bodyMedium),
          if (m.note.isNotEmpty) SelectableText(m.note, style: textTheme.bodyMedium),
          if (m.cancelText.isNotEmpty)
            Text(m.cancelText, style: textTheme.bodySmall?.copyWith(color: colorScheme.error)),
          if (time != null) ...[sizedBoxW4H4, Text(time.yyyyMMDDHHMM(), style: muted)],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = context.t.exchangeMessage.myMirrors.title;
    final url = exchangeMyMirrorsWebUrl();
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: [_webAction(context, url)]),
      body: SafeArea(
        top: false,
        bottom: false,
        child: _pagedListener(
          cubit: _cubit,
          refresh: _refresh,
          builder: (context, state) => _PagedBody(
            cubit: _cubit,
            state: state,
            refresh: _refresh,
            scroll: _scroll,
            title: title,
            webUrl: url,
            emptyIcon: Icons.outbox_outlined,
            emptyText: context.t.exchangeMessage.myMirrors.empty,
            header: _totals,
            row: _row,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- ranking

/// The three rankings, one tab each.
class ExchangeRankingPage extends StatefulWidget {
  /// Constructor.
  const ExchangeRankingPage({this.repository, super.key});

  /// Repository of the rankings; the forum's when null (tests inject their own).
  final ExchangeMessageRepository? repository;

  @override
  State<ExchangeRankingPage> createState() => _ExchangeRankingPageState();
}

class _ExchangeRankingPageState extends State<ExchangeRankingPage> {
  late final ExchangeMessageRepository _repository = widget.repository ?? ExchangeMessageRepository();
  late final _cubit = ExchangeViewCubit<ExchangeRanking>(_repository.ranking);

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

  Widget _rank(BuildContext context, String board, List<ExchangeRankEntry> rows) {
    if (rows.isEmpty) {
      return AppStateView(icon: Icons.leaderboard_outlined, message: context.t.exchangeMessage.ranking.empty);
    }
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return RefreshIndicator(
      onRefresh: _cubit.refresh,
      child: AppCenteredList(
        maxWidth: appReadingMaxWidth,
        builder: (context, side, _) => ListView.separated(
          padding: side.copyWith(top: 12, bottom: 12).add(context.safePadding()),
          itemCount: rows.length,
          separatorBuilder: (context, index) => const SizedBox(height: appSurfaceGapCompact),
          itemBuilder: (context, index) {
            final r = rows[index];
            return AppSurface(
              key: ValueKey('exchange-rank-$board-${r.member.uid}'),
              onTap: () async => context.pushNamed(ScreenPaths.profile, queryParameters: {'uid': '${r.member.uid}'}),
              child: Row(
                children: [
                  SizedBox(
                    width: 32,
                    child: Text(
                      '${r.rank}',
                      textAlign: TextAlign.center,
                      style: textTheme.titleMedium?.copyWith(
                        color: r.rank <= 3 ? colorScheme.primary : colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  sizedBoxW8H8,
                  HeroUserAvatar(username: _name(r.member), avatarUrl: r.member.avatarUrl, disableHero: true),
                  sizedBoxW12H12,
                  Expanded(child: SingleLineText(_name(r.member), style: textTheme.titleSmall)),
                  if (r.pending > 0) ...[
                    Text(
                      '${context.t.exchangeMessage.mirrorStatus.pending} ${r.pending}',
                      key: ValueKey('exchange-rank-$board-pending-${r.member.uid}'),
                      style: textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                    sizedBoxW8H8,
                  ],
                  Text('${r.count}', style: textTheme.titleMedium),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.exchangeMessage.ranking;
    final url = exchangeRankingWebUrl();
    return DefaultTabController(
      length: 3,
      child: BlocBuilder<ExchangeViewCubit<ExchangeRanking>, ExchangeViewState<ExchangeRanking>>(
        bloc: _cubit,
        builder: (context, state) {
          final ranking = state.value;
          final shown = state.status == ExchangeLoadStatus.success && ranking != null;
          return Scaffold(
            appBar: AppBar(
              title: Text(tr.title),
              actions: [_webAction(context, url)],
              bottom: shown
                  ? TabBar(
                      tabs: [
                        Tab(text: tr.providers),
                        Tab(text: tr.authors),
                        Tab(text: tr.invalid),
                      ],
                    )
                  : null,
            ),
            body: SafeArea(
              top: false,
              bottom: false,
              child: switch (state.status) {
                ExchangeLoadStatus.initial || ExchangeLoadStatus.loading => const ThreadListSkeleton(),
                ExchangeLoadStatus.needLogin => NeedLoginPage(
                  backUri: GoRouterState.of(context).uri,
                  needPop: true,
                  popCallback: (_) => _cubit.load(),
                ),
                ExchangeLoadStatus.web => _webInstead(context, tr.title, url),
                ExchangeLoadStatus.notFound => AppStateView(
                  icon: Icons.block_outlined,
                  message: _refusedText(context, state.notFoundKey, state.notFoundMessage),
                ),
                ExchangeLoadStatus.failure => FailureView(failure: state.failure, onRetry: _cubit.load),
                ExchangeLoadStatus.success => TabBarView(
                  children: [
                    _rank(context, 'providers', ranking!.providers),
                    _rank(context, 'authors', ranking.authors),
                    _rank(context, 'invalid', ranking.invalid),
                  ],
                ),
              },
            ),
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------- dead-link reports

/// The dead-link reports the account in use received, the pending ones first, page by page.
class ExchangeAlertListPage extends StatefulWidget {
  /// Constructor.
  const ExchangeAlertListPage({this.repository, super.key});

  /// Repository of the list; the forum's when null (tests inject their own).
  final ExchangeMessageRepository? repository;

  @override
  State<ExchangeAlertListPage> createState() => _ExchangeAlertListPageState();
}

class _ExchangeAlertListPageState extends State<ExchangeAlertListPage> {
  late final ExchangeMessageRepository _repository = widget.repository ?? ExchangeMessageRepository();
  late final _cubit = ExchangePagedCubit<ExchangeAlerts, ExchangeAlertSummary>(
    fetch: (page) => _repository.alerts(page: page),
    rowsOf: (a) => a.alerts,
    pageOf: (a) => a.page,
    hasMoreOf: (a) => a.hasMore,
    idOf: (r) => r.id,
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

  Future<void> _open(int id) async {
    await context.pushNamed(ScreenPaths.exchangeAlertDetail, pathParameters: {'hhalert': '$id'});
    // The report may have been handled.
    if (mounted) {
      await _cubit.load();
    }
  }

  Widget _row(BuildContext context, ExchangeAlertSummary a) {
    final tr = context.t.exchangeMessage.alerts;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final time = a.created;
    return AppSurface(
      key: ValueKey('exchange-alert-${a.id}'),
      onTap: () async => _open(a.id),
      child: Row(
        children: [
          HeroUserAvatar(username: _name(a.reporter), avatarUrl: a.reporter.avatarUrl, disableHero: true),
          sizedBoxW12H12,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _subject(context, a.subject, a.tid),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(fontWeight: a.resolved ? FontWeight.normal : FontWeight.w700),
                ),
                sizedBoxW4H4,
                SingleLineText(
                  [
                    ?_alertKind(context, a.kind),
                    _name(a.reporter),
                    if (time != null) time.yyyyMMDDHHMM(),
                  ].join(context.t.general.listSeparator),
                  style: textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          sizedBoxW8H8,
          Text(
            a.resolved ? tr.resolved : tr.pending,
            key: ValueKey('exchange-alert-status-${a.id}'),
            style: textTheme.labelMedium?.copyWith(
              color: a.resolved ? colorScheme.onSurfaceVariant : colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = context.t.exchangeMessage.alerts.title;
    final url = exchangeAlertsWebUrl();
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: [_webAction(context, url)]),
      body: SafeArea(
        top: false,
        bottom: false,
        child: _pagedListener(
          cubit: _cubit,
          refresh: _refresh,
          builder: (context, state) => _PagedBody(
            cubit: _cubit,
            state: state,
            refresh: _refresh,
            scroll: _scroll,
            title: title,
            webUrl: url,
            emptyIcon: Icons.link_off_outlined,
            emptyText: context.t.exchangeMessage.alerts.empty,
            row: _row,
          ),
        ),
      ),
    );
  }
}

/// One dead-link report the account received, and the form handling it: the mirror's address corrected, or the
/// content marked repaired.
class ExchangeAlertDetailPage extends StatefulWidget {
  /// Constructor.
  const ExchangeAlertDetailPage({required this.id, this.repository, super.key});

  /// The report.
  final int id;

  /// Repository of the report; the forum's when null (tests inject their own).
  final ExchangeMessageRepository? repository;

  @override
  State<ExchangeAlertDetailPage> createState() => _ExchangeAlertDetailPageState();
}

class _ExchangeAlertDetailPageState extends State<ExchangeAlertDetailPage> {
  late final ExchangeMessageRepository _repository = widget.repository ?? ExchangeMessageRepository();
  late final _cubit = ExchangeViewCubit<ExchangeAlertDetail>(() => _repository.alert(widget.id));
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

  Future<void> _repair(ExchangeAlertDetail detail, ExchangeAlertRepairForm form) async {
    String? url;
    String? note;
    if (form.fillsMirror) {
      final filled = await showDialog<({String url, String note})>(
        context: context,
        builder: (context) => _RepairDialog(form: form),
      );
      if (filled == null || !mounted) return;
      url = filled.url;
      note = filled.note;
    }
    if (_writing.value) return;
    _writing.value = true;
    var verified = false;
    try {
      await sendExchangeWrite(
        context,
        write: ExchangeMirrorWrite.repair,
        run: () => _repository.repairAlert(detail.viewerUid, form, url: url ?? '', note: note ?? ''),
        verify: () async {
          verified = true;
          return exchangeAlertRepaired(await _cubit.refresh(), url: url, note: note);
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

  Widget _body(BuildContext context, ExchangeAlertDetail detail) {
    final tr = context.t.exchangeMessage;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final a = detail.alert;
    final time = a.created;
    final repair = detail.repair;
    return AppCenteredList(
      maxWidth: appReadingMaxWidth,
      builder: (context, side, _) => SingleChildScrollView(
        padding: side.copyWith(top: 8, bottom: 12).add(context.safePadding()),
        child: AppSurface(
          padding: edgeInsetsL16T16R16B16,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: a.tid > 0 ? () async => _openThread(context, a.tid) : null,
                child: Text(
                  _subject(context, a.subject, a.tid),
                  style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              sizedBoxW8H8,
              Row(
                children: [
                  HeroUserAvatar(username: _name(a.reporter), avatarUrl: a.reporter.avatarUrl, disableHero: true),
                  sizedBoxW12H12,
                  Expanded(
                    child: SingleLineText(
                      [
                        _name(a.reporter),
                        if (time != null) time.yyyyMMDDHHMM(),
                      ].join(context.t.general.listSeparator),
                      style: textTheme.labelMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  ),
                  Text(
                    a.resolved ? tr.alerts.resolved : tr.alerts.pending,
                    key: const ValueKey('exchange-alert-state'),
                    style: textTheme.labelMedium?.copyWith(
                      color: a.resolved ? colorScheme.onSurfaceVariant : colorScheme.primary,
                    ),
                  ),
                ],
              ),
              const Divider(height: 24),
              if (_alertKind(context, a.kind) case final kind?) Text(kind, style: textTheme.titleSmall),
              if (detail.url.isNotEmpty) ...[
                sizedBoxW4H4,
                _link(context, detail.url, key: const ValueKey('exchange-alert-url')),
              ],
              if (detail.note.isNotEmpty) SelectableText(detail.note, style: textTheme.bodyMedium),
              // The content marked repaired already has nothing more to send; a mirror's address can always be
              // corrected again.
              if (repair != null && (repair.fillsMirror || !a.resolved)) ...[
                sizedBoxW12H12,
                ValueListenableBuilder<bool>(
                  valueListenable: _writing,
                  builder: (context, writing, _) => FilledButton.tonalIcon(
                    key: const ValueKey('exchange-alert-repair'),
                    icon: Icon(repair.fillsMirror ? Icons.edit_outlined : Icons.done_outlined),
                    label: Text(repair.fillsMirror ? tr.alerts.repairMirror : tr.alerts.markRepaired),
                    onPressed: writing ? null : () async => _repair(detail, repair),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = context.t.exchangeMessage.alerts.title;
    final url = exchangeAlertsWebUrl(widget.id);
    return BlocBuilder<ExchangeViewCubit<ExchangeAlertDetail>, ExchangeViewState<ExchangeAlertDetail>>(
      bloc: _cubit,
      builder: (context, state) => Scaffold(
        appBar: AppBar(title: Text(title), actions: [_webAction(context, url)]),
        body: SafeArea(
          top: false,
          bottom: false,
          child: switch (state.status) {
            ExchangeLoadStatus.initial || ExchangeLoadStatus.loading => const CenteredCircularIndicator(),
            ExchangeLoadStatus.needLogin => NeedLoginPage(
              backUri: GoRouterState.of(context).uri,
              needPop: true,
              popCallback: (_) => _cubit.load(),
            ),
            ExchangeLoadStatus.notFound => AppStateView(
              icon: Icons.link_off_outlined,
              message: _refusedText(context, state.notFoundKey, state.notFoundMessage),
            ),
            ExchangeLoadStatus.web => _webInstead(context, title, url),
            ExchangeLoadStatus.failure => FailureView(failure: state.failure, onRetry: _cubit.load),
            ExchangeLoadStatus.success => _body(context, state.value!),
          },
        ),
      ),
    );
  }
}

/// The corrected address and note of a mirror reported dead, filled in before anything is sent; its values now
/// prefilled.
class _RepairDialog extends StatefulWidget {
  const _RepairDialog({required this.form});

  final ExchangeAlertRepairForm form;

  @override
  State<_RepairDialog> createState() => _RepairDialogState();
}

class _RepairDialogState extends State<_RepairDialog> {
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
      title: Text(tr.alerts.repairMirror),
      content: Form(
        key: _key,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('exchange-repair-url-field'),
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
              key: const ValueKey('exchange-repair-note-field'),
              controller: _note,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(labelText: tr.mirrorNote),
              inputFormatters: [LengthLimitingTextInputFormatter(form.noteMaxLength)],
              validator: (v) => (v ?? '').trim().length > form.noteMaxLength ? tr.tooLong : null,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t.general.cancel)),
        FilledButton(key: const ValueKey('exchange-repair-send'), onPressed: _send, child: Text(tr.send)),
      ],
    );
  }
}

// ---------------------------------------------------------------- moderators' management

/// The moderators' management of the mirrors: the pending ones and the ones reported dead, one tab each, in the order
/// chosen; each row with what the web page offers on it (approve, cancel with a reason, cancel taking the reward back).
class ExchangeStaffManagePage extends StatefulWidget {
  /// Constructor.
  const ExchangeStaffManagePage({this.mode = ExchangeStaffMode.pending, this.repository, super.key});

  /// The tab opened first.
  final ExchangeStaffMode mode;

  /// Repository of the pages; the forum's when null (tests inject their own).
  final ExchangeMessageRepository? repository;

  @override
  State<ExchangeStaffManagePage> createState() => _ExchangeStaffManagePageState();
}

class _ExchangeStaffManagePageState extends State<ExchangeStaffManagePage> with SingleTickerProviderStateMixin {
  late final ExchangeMessageRepository _repository = widget.repository ?? ExchangeMessageRepository();
  late final TabController _tabs = TabController(
    length: ExchangeStaffMode.values.length,
    vsync: this,
    initialIndex: widget.mode.index,
  );
  ExchangeStaffSort _sort = ExchangeStaffSort.oldest;
  late final Map<ExchangeStaffMode, ExchangePagedCubit<ExchangeStaffPage, ExchangeStaffMirror>> _cubits = {
    for (final mode in ExchangeStaffMode.values)
      mode: ExchangePagedCubit<ExchangeStaffPage, ExchangeStaffMirror>(
        fetch: (page) => _repository.staff(mode: mode, sort: _sort, page: page),
        rowsOf: (a) => a.mirrors,
        pageOf: (a) => a.page,
        hasMoreOf: (a) => a.hasMore,
        idOf: (r) => r.id,
      ),
  };
  late final Map<ExchangeStaffMode, EasyRefreshController> _refresh = {
    for (final mode in ExchangeStaffMode.values) mode: EasyRefreshController(controlFinishRefresh: true),
  };
  late final Map<ExchangeStaffMode, ScrollController> _scroll = {
    for (final mode in ExchangeStaffMode.values) mode: ScrollController(),
  };

  /// The counts of the tabs, of the last answer of either.
  final _counts = ValueNotifier<ExchangeStaffTabs?>(null);
  final _writing = ValueNotifier<bool>(false);
  final List<StreamSubscription<Object?>> _subscriptions = [];

  @override
  void initState() {
    super.initState();
    for (final cubit in _cubits.values) {
      _subscriptions.add(
        cubit.stream.listen((s) {
          if (s.answer case final a?) _counts.value = a.tabs;
        }),
      );
    }
    // A tab is read when it is first shown: both are asked of the same rate lock of the plugin, and one answer tells
    // the counts of both.
    _tabs.addListener(() => _loadShown(ExchangeStaffMode.values[_tabs.index]));
    _loadShown(widget.mode);
  }

  void _loadShown(ExchangeStaffMode mode) {
    final cubit = _cubits[mode]!;
    if (cubit.state.status == ExchangeLoadStatus.initial) {
      unawaited(cubit.load());
    }
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    for (final cubit in _cubits.values) {
      unawaited(cubit.close());
    }
    for (final c in _refresh.values) {
      c.dispose();
    }
    for (final c in _scroll.values) {
      c.dispose();
    }
    _tabs.dispose();
    _counts.dispose();
    _writing.dispose();
    super.dispose();
  }

  void _setSort(ExchangeStaffSort sort) {
    if (sort == _sort) return;
    setState(() => _sort = sort);
    // The tab not read yet is read in this order when shown.
    for (final cubit in _cubits.values) {
      if (cubit.state.status != ExchangeLoadStatus.initial) {
        unawaited(cubit.load(fresh: true));
      }
    }
  }

  /// Send a write on [row] of tab [mode] once; when its answer tells nothing, the tab is read again and the row looked
  /// for ([exchangeStaffRowGone]): a row of the first page gone is the write done. Both tabs are read again after it.
  Future<void> _send(
    ExchangeStaffMode mode,
    ExchangeStaffMirror row,
    ExchangeMirrorWrite write,
    Future<ExchangeWriteOutcome> Function() run,
  ) async {
    if (_writing.value) return;
    _writing.value = true;
    final cubit = _cubits[mode]!;
    // Only a row of the first page is told gone by the first page read again: the rows after it move.
    final onFirstPage = cubit.state.rows.take(cubit.state.firstPageRows).any((r) => r.id == row.id);
    var verified = false;
    try {
      await sendExchangeWrite(
        context,
        write: write,
        run: run,
        verify: () async {
          verified = true;
          final gone = exchangeStaffRowGone(await cubit.reread(), row.id);
          return (gone ?? false) && !onFirstPage ? null : gone;
        },
        onRefresh: () => unawaited(cubit.load()),
      );
    } finally {
      if (mounted) _writing.value = false;
    }
    if (!mounted) return;
    for (final e in _cubits.entries) {
      if ((e.key != mode || !verified) && e.value.state.status != ExchangeLoadStatus.initial) {
        await e.value.reread();
      }
    }
  }

  Future<void> _confirm(ExchangeStaffPage page, ExchangeStaffRowForm form, ExchangeStaffMirror row) async {
    final tr = context.t.exchangeMessage;
    final ok = await showToolsConfirm(
      context,
      title: tr.staff.confirmTitle,
      confirm: tr.staff.confirm,
      content: [
        if (row.rewards.isNotEmpty)
          Text(tr.review.providerReward(name: _name(row.provider), reward: exchangeRewardsText(row.rewards))),
      ],
    );
    if (!ok || !mounted) return;
    await _send(
      ExchangeStaffMode.pending,
      row,
      ExchangeMirrorWrite.staffConfirm,
      () => _repository.staffConfirm(page.viewerUid, form, row.id),
    );
  }

  Future<void> _cancel(ExchangeStaffPage page, ExchangeStaffCancelForm form, ExchangeStaffMirror row) async {
    final tr = context.t.exchangeMessage;
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => ExchangeCancelReasonDialog(
        form: form.reasons,
        tr: tr,
        notice: tr.staff.cancelNotice(name: _name(row.provider)),
      ),
    );
    if (reason == null || !mounted) return;
    await _send(
      ExchangeStaffMode.pending,
      row,
      ExchangeMirrorWrite.staffCancel,
      () => _repository.staffCancel(page.viewerUid, form, row.id, reason),
    );
  }

  Future<void> _revoke(ExchangeStaffPage page, ExchangeStaffRowForm form, ExchangeStaffMirror row) async {
    final tr = context.t.exchangeMessage;
    final ok = await showToolsConfirm(
      context,
      title: tr.staff.revokeTitle,
      confirm: tr.staff.revoke,
      destructive: true,
      content: [
        Text(
          row.rewards.isEmpty
              ? tr.staff.revokeNoticeAll(name: _name(row.provider))
              : tr.staff.revokeNotice(name: _name(row.provider), reward: exchangeRewardsText(row.rewards)),
        ),
      ],
    );
    if (!ok || !mounted) return;
    await _send(
      ExchangeStaffMode.invalid,
      row,
      ExchangeMirrorWrite.revoke,
      () => _repository.staffRevoke(page.viewerUid, form, row.id),
    );
  }

  Widget _row(BuildContext context, ExchangeStaffMode mode, ExchangeStaffPage page, ExchangeStaffMirror m) {
    final tr = context.t.exchangeMessage;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final muted = textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant);
    final queued = m.queued;
    final confirm = page.confirm;
    final cancel = page.cancel;
    final revoke = page.revoke;
    final reward = exchangeRewardsText(m.rewards);
    return AppSurface(
      key: ValueKey('exchange-staff-${mode.name}-${m.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: m.tid > 0 ? () async => _openThread(context, m.tid) : null,
            child: Text(
              _subject(context, m.subject, m.tid),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textTheme.titleSmall,
            ),
          ),
          sizedBoxW8H8,
          Row(
            children: [
              HeroUserAvatar(username: _name(m.provider), avatarUrl: m.provider.avatarUrl, disableHero: true),
              sizedBoxW12H12,
              Expanded(
                child: SingleLineText(
                  [_name(m.provider), if (queued != null) queued.yyyyMMDDHHMM()].join(context.t.general.listSeparator),
                  style: muted,
                ),
              ),
              Text(
                tr.staff.days(days: '${m.days}'),
                key: ValueKey('exchange-staff-days-${m.id}'),
                style: textTheme.labelMedium?.copyWith(
                  color: m.overdue ? colorScheme.error : colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          sizedBoxW8H8,
          if (m.url.isNotEmpty) _link(context, m.url, key: ValueKey('exchange-staff-url-${m.id}')),
          if (m.note.isNotEmpty) SelectableText(m.note, style: textTheme.bodyMedium),
          if (reward.isNotEmpty || m.reports > 0) ...[
            sizedBoxW4H4,
            SingleLineText(
              [
                if (reward.isNotEmpty)
                  mode == ExchangeStaffMode.pending
                      ? tr.mirrorReward(reward: reward)
                      : tr.staff.originalReward(reward: reward),
                if (m.reports > 0) tr.staff.reports(count: '${m.reports}'),
              ].join(context.t.general.listSeparator),
              style: muted,
            ),
          ],
          if (m.rewardError.isNotEmpty)
            Text(m.rewardError, style: textTheme.bodySmall?.copyWith(color: colorScheme.error))
          else if (mode == ExchangeStaffMode.pending && m.priceBlocked)
            Text(tr.mirrorPriceBlocked, style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
          if ((confirm != null && m.canConfirm) || cancel != null || (revoke != null && m.canRevoke)) ...[
            sizedBoxW8H8,
            ValueListenableBuilder<bool>(
              valueListenable: _writing,
              builder: (context, writing, _) => Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  if (cancel != null)
                    OutlinedButton(
                      key: ValueKey('exchange-staff-cancel-${m.id}'),
                      onPressed: writing ? null : () async => _cancel(page, cancel, m),
                      child: Text(tr.review.cancel),
                    ),
                  if (confirm != null && m.canConfirm)
                    FilledButton(
                      key: ValueKey('exchange-staff-confirm-${m.id}'),
                      onPressed: writing ? null : () async => _confirm(page, confirm, m),
                      child: Text(tr.staff.confirm),
                    ),
                  if (revoke != null && m.canRevoke)
                    FilledButton(
                      key: ValueKey('exchange-staff-revoke-${m.id}'),
                      style: FilledButton.styleFrom(
                        backgroundColor: colorScheme.error,
                        foregroundColor: colorScheme.onError,
                      ),
                      onPressed: writing ? null : () async => _revoke(page, revoke, m),
                      child: Text(tr.staff.revoke),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _tab(BuildContext context, ExchangeStaffMode mode) {
    final cubit = _cubits[mode]!;
    final title = context.t.exchangeMessage.staff.title;
    return _pagedListener(
      cubit: cubit,
      refresh: _refresh[mode]!,
      builder: (context, state) => _PagedBody(
        cubit: cubit,
        state: state,
        refresh: _refresh[mode]!,
        scroll: _scroll[mode]!,
        title: title,
        webUrl: exchangeStaffWebUrl(mode),
        emptyIcon: Icons.task_alt_outlined,
        emptyText: context.t.exchangeMessage.staff.empty,
        row: (context, m) => _row(context, mode, state.answer!, m),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.exchangeMessage.staff;
    String tab(String label, int? n) => n == null || n <= 0 ? label : '$label ($n)';
    return Scaffold(
      appBar: AppBar(
        title: Text(tr.title),
        actions: [
          PopupMenuButton<ExchangeStaffSort>(
            key: const ValueKey('exchange-staff-sort'),
            icon: const Icon(Icons.sort_outlined),
            initialValue: _sort,
            onSelected: _setSort,
            itemBuilder: (context) => [
              CheckedPopupMenuItem(
                value: ExchangeStaffSort.oldest,
                checked: _sort == ExchangeStaffSort.oldest,
                child: Text(tr.oldest),
              ),
              CheckedPopupMenuItem(
                value: ExchangeStaffSort.newest,
                checked: _sort == ExchangeStaffSort.newest,
                child: Text(tr.newest),
              ),
            ],
          ),
          // The web page of the tab shown.
          AnimatedBuilder(
            animation: _tabs,
            builder: (context, _) => _webAction(context, exchangeStaffWebUrl(ExchangeStaffMode.values[_tabs.index])),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(kTextTabBarHeight),
          child: ValueListenableBuilder<ExchangeStaffTabs?>(
            valueListenable: _counts,
            builder: (context, counts, _) => TabBar(
              controller: _tabs,
              tabs: [
                Tab(key: const ValueKey('exchange-staff-tab-pending'), text: tab(tr.pending, counts?.pending)),
                Tab(key: const ValueKey('exchange-staff-tab-invalid'), text: tab(tr.invalid, counts?.invalid)),
              ],
            ),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: TabBarView(
          controller: _tabs,
          children: [for (final mode in ExchangeStaffMode.values) _tab(context, mode)],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- history

/// The history of the exchanged content of a thread: its versions, and the text of the one chosen as it was kept
/// (Discuz! code, monospace, selectable).
class ExchangeHistoryPage extends StatefulWidget {
  /// Constructor.
  const ExchangeHistoryPage({required this.tid, this.repository, super.key});

  /// The thread.
  final int tid;

  /// Repository of the history; the forum's when null (tests inject their own).
  final ExchangeMessageRepository? repository;

  @override
  State<ExchangeHistoryPage> createState() => _ExchangeHistoryPageState();
}

class _ExchangeHistoryPageState extends State<ExchangeHistoryPage> {
  late final _cubit = ExchangeHistoryCubit(widget.repository ?? ExchangeMessageRepository(), widget.tid);

  /// Wide enough for the versions beside the text.
  static const _twoPaneWidth = 840.0;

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

  String _kind(TranslationsExchangeMessageEn tr, ExchangeHistoryVersion v) => switch (v.kind) {
    ExchangeHistoryKind.legacy => tr.history.kind.legacy,
    ExchangeHistoryKind.observed => tr.history.kind.observed,
    ExchangeHistoryKind.beforeEdit => tr.history.kind.beforeEdit,
    ExchangeHistoryKind.edit => tr.history.kind.edit,
    ExchangeHistoryKind.other => v.label,
  };

  String _line(BuildContext context, ExchangeHistoryVersion v) {
    final captured = v.captured;
    return [
      if (v.editor.name.isEmpty) context.t.exchangeMessage.history.unknownEditor else v.editor.name,
      if (captured != null) captured.yyyyMMDDHHMM(),
    ].join(context.t.general.listSeparator);
  }

  Widget _version(
    BuildContext context,
    ExchangeHistoryState state,
    ExchangeHistoryVersion v, {
    VoidCallback? onPicked,
  }) {
    final tr = context.t.exchangeMessage;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final selected = state.history?.selected?.id == v.id;
    return AppSurface(
      key: ValueKey('exchange-history-version-${v.id}'),
      color: selected ? colorScheme.secondaryContainer : null,
      onTap: () {
        onPicked?.call();
        unawaited(_cubit.select(v.id));
      },
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SingleLineText(_kind(tr, v), style: textTheme.titleSmall),
                SingleLineText(
                  _line(context, v),
                  style: textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (state.selecting == v.id)
            const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
          else if (state.history?.current == v.id)
            Text(tr.history.current, style: textTheme.labelMedium?.copyWith(color: colorScheme.primary)),
        ],
      ),
    );
  }

  List<Widget> _versions(BuildContext context, ExchangeHistoryState state, {VoidCallback? onPicked}) => [
    for (final v in state.versions) _version(context, state, v, onPicked: onPicked),
    if (state.hasMore || state.loadMoreFailed)
      ListFooter(
        status: listFooterStatus(hasMore: state.hasMore, loading: state.loadingMore, failed: state.loadMoreFailed),
        itemCount: state.versions.length,
        failure: state.failure,
        onLoadMore: _cubit.loadMore,
        onRetry: _cubit.loadMore,
      ),
  ];

  Future<void> _pick(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => BlocBuilder<ExchangeHistoryCubit, ExchangeHistoryState>(
        bloc: _cubit,
        builder: (sheet, state) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          builder: (sheet, controller) => ListView(
            controller: controller,
            padding: edgeInsetsL16R16B12.add(sheet.safePadding()),
            children: _versions(sheet, state, onPicked: () => Navigator.of(sheet).pop()).insertBetween(
              const SizedBox(height: appSurfaceGapCompact),
            ),
          ),
        ),
      ),
    );
  }

  Widget _text(BuildContext context, ExchangeHistory history, {required bool picker}) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final selected = history.selected;
    final tr = context.t.exchangeMessage;
    if (selected == null) {
      return AppStateView(icon: Icons.history_outlined, message: tr.history.empty, scrollable: false);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSurface(
          key: const ValueKey('exchange-history-selected'),
          onTap: picker ? () async => _pick(context) : null,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_kind(tr, selected), style: textTheme.titleSmall),
                    Text(
                      _line(context, selected),
                      style: textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (picker) const Icon(Icons.unfold_more_outlined),
            ],
          ),
        ),
        const SizedBox(height: appSurfaceGapCompact),
        AppSurface(
          padding: edgeInsetsL16T16R16B16,
          child: SelectableText(
            history.message,
            key: const ValueKey('exchange-history-message'),
            style: textTheme.bodyMedium?.copyWith(fontFamily: 'monospace', height: 1.4),
          ),
        ),
      ],
    );
  }

  Widget _body(BuildContext context, ExchangeHistoryState state) {
    final history = state.history!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12).add(context.safePadding());
        if (constraints.maxWidth < _twoPaneWidth) {
          return SingleChildScrollView(
            padding: padding,
            child: _text(context, history, picker: true),
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 320,
              child: ListView(
                padding: padding,
                children: _versions(context, state).insertBetween(
                  const SizedBox(height: appSurfaceGapCompact),
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: padding,
                child: _text(context, history, picker: false),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.exchangeMessage;
    final url = exchangeHistoryWebUrl(widget.tid);
    return BlocConsumer<ExchangeHistoryCubit, ExchangeHistoryState>(
      bloc: _cubit,
      // A version or a page of versions that failed: what is shown stays, the failure is said.
      listenWhen: (prev, curr) =>
          curr.status == ExchangeLoadStatus.success &&
          curr.failure != null &&
          (prev.selecting != null || prev.loadingMore) &&
          prev.failure != curr.failure,
      listener: (context, state) => showSnackBar(context: context, message: failureReason(context, state.failure!)),
      builder: (context, state) {
        final message = state.history?.message ?? '';
        return Scaffold(
          appBar: AppBar(
            title: Text(tr.history.title),
            actions: [
              if (state.status == ExchangeLoadStatus.success && message.isNotEmpty)
                IconButton(
                  key: const ValueKey('exchange-history-copy'),
                  icon: const Icon(Icons.copy_outlined),
                  tooltip: context.t.copyButton.copyTip,
                  onPressed: () async => copyToClipboard(context, message),
                ),
              _webAction(context, url),
            ],
          ),
          body: SafeArea(
            top: false,
            bottom: false,
            child: switch (state.status) {
              ExchangeLoadStatus.initial || ExchangeLoadStatus.loading => const CenteredCircularIndicator(),
              ExchangeLoadStatus.needLogin => NeedLoginPage(
                backUri: GoRouterState.of(context).uri,
                needPop: true,
                popCallback: (_) => _cubit.load(),
              ),
              ExchangeLoadStatus.notFound => AppStateView(
                icon: Icons.history_outlined,
                message: _refusedText(context, state.notFoundKey, state.notFoundMessage),
              ),
              ExchangeLoadStatus.web => _webInstead(context, tr.history.title, url),
              ExchangeLoadStatus.failure => FailureView(failure: state.failure, onRetry: _cubit.load),
              ExchangeLoadStatus.success => _body(context, state),
            },
          ),
        );
      },
    );
  }
}
