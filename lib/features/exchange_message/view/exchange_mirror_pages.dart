import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/extensions/date_time.dart';
import 'package:tsdm_client/features/exchange_message/cubit/exchange_message_cubit.dart';
import 'package:tsdm_client/features/exchange_message/models/exchange_message.dart';
import 'package:tsdm_client/features/exchange_message/repository/exchange_message_repository.dart';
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

/// Send one write of the exchange plugin the member asked for ([run]) and tell what it came to; whether it was done
/// (null: not known).
///
/// When the answer tells nothing (`hhmsg_unknown`, a page that is not JSON, no answer at all) nothing is sent again:
/// [verify] reads the page again and tells whether it shows the write done (true), not done (false) or neither (null).
/// Without an answer the forum may still be carrying the write out, so "not done" is not told then, only "not known".
/// A dead-link report has nothing to read back ([verify] null): it is "not known", and sending it again is safe (the
/// plugin keeps one report per target). [onRefresh] is offered when it stays not known.
Future<bool?> sendExchangeWrite(
  BuildContext context, {
  required ExchangeMirrorWrite write,
  required Future<ExchangeWriteOutcome> Function() run,
  Future<bool?> Function()? verify,
  VoidCallback? onRefresh,
}) async {
  // Taken before anything is awaited: the page may be gone by the time the forum answers.
  final tr = context.t.exchangeMessage;
  final needLogin = context.t.general.needLogin;
  final success = switch (write) {
    ExchangeMirrorWrite.submit => tr.outcome.submitted,
    ExchangeMirrorWrite.report => tr.outcome.reported,
    ExchangeMirrorWrite.confirm || ExchangeMirrorWrite.staffConfirm => tr.outcome.confirmed,
    ExchangeMirrorWrite.cancel || ExchangeMirrorWrite.staffCancel => tr.outcome.cancelled,
    ExchangeMirrorWrite.repair => tr.outcome.repaired,
    ExchangeMirrorWrite.revoke => tr.outcome.revoked,
  };
  String message;
  bool? done = false;
  try {
    var unknown = false;
    var answered = true;
    try {
      switch (await run()) {
        case ExchangeWriteDone():
          done = true;
          message = success;
        case final ExchangeWriteRefused refused:
          message = exchangeRefusalText(tr, needLogin, refused);
        case ExchangeWriteUnknown(answered: final a):
          unknown = true;
          answered = a;
          message = tr.outcome.unknown;
      }
    } on IdentityChangedException {
      rethrow;
    } on Exception {
      // No answer (a timeout, no network): the write may be done, or still being done.
      unknown = true;
      answered = false;
      message = tr.outcome.unknown;
    }
    if (unknown) {
      if (verify == null) {
        done = null;
        message = tr.outcome.reportUnknown;
      } else {
        try {
          done = await verify();
          if (!answered && done == false) done = null;
        } on Exception {
          done = null;
        }
        message = switch (done) {
          true => success,
          false => tr.outcome.notDone,
          null => tr.outcome.unknown,
        };
      }
    }
  } on IdentityChangedException {
    done = false;
    message = tr.outcome.failed;
  }
  if (context.mounted) {
    showSnackBar(
      context: context,
      message: message,
      clearPrevious: true,
      action: done == null && onRefresh != null
          ? SnackBarAction(label: tr.outcome.refresh, onPressed: onRefresh)
          : null,
    );
  }
  return done;
}

/// What to tell the member about a refused write: the app's words for what the member can act on, the exchange
/// plugin's own words (the site's language) for the rest.
String exchangeRefusalText(TranslationsExchangeMessageEn tr, String needLogin, ExchangeWriteRefused refused) {
  if (refused.login) return needLogin;
  final own = switch (refused.key) {
    'hhmsg_mirror_url_invalid' => tr.mirrorUrlInvalid,
    'hhmsg_mirror_note_too_long' => tr.tooLong,
    'hhmsg_mirror_full' => tr.noMoreMirrors,
    'hhmsg_mirror_price_blocked' => tr.mirrorPriceBlocked,
    'hhmsg_mirror_closed' => tr.mirrorsClosed,
    'hhmsg_mirror_processed' => tr.outcome.processed,
    'hhmsg_mirror_was_confirmed' => tr.outcome.alreadyConfirmed,
    'hhmsg_mirror_was_cancelled' => tr.outcome.alreadyCancelled,
    'hhmsg_cancel_reason_required' => tr.outcome.reasonRequired,
    'hhmsg_form_expired' || 'submit_invalid' => tr.outcome.formExpired,
    'hhmsg_retry' => tr.outcome.retry,
    // Plugin 4.5.0: the dead-link reports received, the moderators' management.
    'hhmsg_alert_not_found' => tr.outcome.alertNotFound,
    'hhmsg_alert_mirror_gone' => tr.outcome.alertMirrorGone,
    'hhmsg_no_permission' => tr.outcome.noPermission,
    'hhmsg_staff_denied' => tr.outcome.staffDenied,
    'hhmsg_unavailable' => tr.outcome.unavailable,
    'hhmsg_invalid_operation' => tr.outcome.invalidOperation,
    'hhmsg_revoke_not_confirmed' => tr.outcome.revokeNotConfirmed,
    'hhmsg_revoke_too_early' => tr.outcome.revokeTooEarly,
    'hhmsg_revoke_log_mismatch' => tr.outcome.revokeLogMismatch,
    _ => null,
  };
  return own ?? (refused.message.isNotEmpty ? refused.message : tr.outcome.failed);
}

/// Open the forum's web page of the mirrors an author received ([exchangeMirrorWebUrl], [id] one review) in a
/// browser, signed in with the account in use where the in-app browser runs.
Future<void> openExchangeMirrorWebPage(BuildContext context, [int? id]) async {
  if (!await openForumPageInBrowser(GoRouter.of(context), exchangeMirrorWebUrl(id)) && context.mounted) {
    showSnackBar(context: context, message: context.t.exchangeMessage.browserFailed);
  }
}

/// The mirrors an author received ([ScreenPaths.exchangeMirrors]), or the review of one ([id],
/// [ScreenPaths.exchangeMirrorReview]): shown by the app when the forum's plugin has them (`status` says so, asked
/// first when not known yet), the forum's web page in a browser in place of this page otherwise.
class ExchangeMirrorsGate extends StatefulWidget {
  /// Constructor.
  const ExchangeMirrorsGate({this.id, super.key});

  /// The mirror to review; the list when null.
  final int? id;

  @override
  State<ExchangeMirrorsGate> createState() => _ExchangeMirrorsGateState();
}

class _ExchangeMirrorsGateState extends State<ExchangeMirrorsGate> {
  /// Whether the plugin has the mirrors; null until `status` told.
  bool? _api = TsdmAppApi.knowsExchangeMirrors ? true : null;

  @override
  void initState() {
    super.initState();
    if (_api == null) {
      unawaited(() async {
        await TsdmAppApi.ensureStatus(getIt.get<NetClientProvider>());
        if (!mounted) {
          return;
        }
        final api = TsdmAppApi.knowsExchangeMirrors;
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
    final url = exchangeMirrorWebUrl(widget.id);
    if (await inAppBrowserAvailable()) {
      unawaited(router.pushReplacementNamed(ScreenPaths.inAppBrowser, queryParameters: {'url': url}));
      return;
    }
    try {
      await openInExternalBrowser(Uri.parse(url));
    } on Object catch (e, st) {
      talker.handle(e, st, 'failed to open the received mirrors externally');
    }
    if (mounted && router.canPop()) {
      router.pop();
    }
  }

  @override
  Widget build(BuildContext context) => switch ((_api, widget.id)) {
    (true, final int id) => ExchangeMirrorReviewPage(id: id),
    (true, null) => const ExchangeMirrorListPage(),
    _ => Scaffold(
      appBar: AppBar(title: Text(context.t.exchangeMessage.received)),
      body: const CenteredCircularIndicator(),
    ),
  };
}

Widget _webInstead(BuildContext context, [int? id]) => AppStateView(
  icon: Icons.public_outlined,
  message: context.t.exchangeMessage.received,
  action: FilledButton.tonalIcon(
    icon: const Icon(Icons.open_in_new_outlined),
    label: Text(context.t.general.openInBrowser),
    onPressed: () async => openExchangeMirrorWebPage(context, id),
  ),
);

/// Where a mirror stands, in the app's words.
String exchangeMirrorStatusText(TranslationsExchangeMessageEn tr, ExchangeMirrorStatus status) => switch (status) {
  ExchangeMirrorStatus.pending => tr.mirrorStatus.pending,
  ExchangeMirrorStatus.confirmed => tr.mirrorStatus.confirmed,
  ExchangeMirrorStatus.cancelled => tr.mirrorStatus.cancelled,
  ExchangeMirrorStatus.revoked => tr.mirrorStatus.revoked,
};

/// The mirrors the account in use received as a thread author, the pending ones first, page by page.
class ExchangeMirrorListPage extends StatefulWidget {
  /// Constructor.
  const ExchangeMirrorListPage({this.repository, super.key});

  /// Repository of the list; the forum's when null (tests inject their own).
  final ExchangeMessageRepository? repository;

  @override
  State<ExchangeMirrorListPage> createState() => _ExchangeMirrorListPageState();
}

class _ExchangeMirrorListPageState extends State<ExchangeMirrorListPage> {
  late final ExchangeMirrorListCubit _cubit = ExchangeMirrorListCubit(widget.repository ?? ExchangeMessageRepository());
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
    await context.pushNamed(ScreenPaths.exchangeMirrorReview, pathParameters: {'hhsubmission': '$id'});
    // The review may have confirmed or cancelled it.
    if (mounted) {
      await _cubit.load();
    }
  }

  Widget _buildRow(BuildContext context, ExchangeReceivedMirror m) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final time = m.time;
    final pending = m.status == ExchangeMirrorStatus.pending;
    final name = m.provider.name.isEmpty ? '#${m.provider.uid}' : m.provider.name;
    return AppSurface(
      key: ValueKey('exchange-mirror-${m.id}'),
      onTap: () async => _open(m.id),
      child: Row(
        children: [
          HeroUserAvatar(username: name, avatarUrl: m.provider.avatarUrl, disableHero: true),
          sizedBoxW12H12,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  m.subject,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(fontWeight: pending ? FontWeight.w700 : FontWeight.normal),
                ),
                sizedBoxW4H4,
                SingleLineText(
                  [name, if (time != null) time.yyyyMMDDHHMM()].join(context.t.general.listSeparator),
                  style: textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          sizedBoxW8H8,
          Text(
            exchangeMirrorStatusText(context.t.exchangeMessage, m.status),
            key: ValueKey('exchange-mirror-status-${m.id}'),
            style: textTheme.labelMedium?.copyWith(color: pending ? colorScheme.primary : colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context, ExchangeMirrorListState state) => EasyRefresh.builder(
    controller: _refresh,
    scrollController: _scroll,
    header: const MaterialHeader(),
    onRefresh: _cubit.load,
    childBuilder: (context, physics) => AppCenteredList(
      maxWidth: appReadingMaxWidth,
      builder: (context, side, _) {
        final padding = side.copyWith(top: 12, bottom: 12).add(context.safePadding());
        if (state.mirrors.isEmpty) {
          return ListView(
            physics: physics,
            controller: _scroll,
            padding: padding,
            children: [
              const SizedBox(height: 32),
              AppStateView(
                icon: Icons.move_to_inbox_outlined,
                message: context.t.exchangeMessage.receivedEmpty,
                scrollable: false,
              ),
            ],
          );
        }
        final count = state.mirrors.length;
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
                  itemCount: count,
                  failure: state.failure,
                  onLoadMore: _cubit.loadMore,
                  onRetry: _cubit.loadMore,
                )
              : _buildRow(context, state.mirrors[index]),
          separatorBuilder: (context, index) => const SizedBox(height: appSurfaceGapCompact),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.t.exchangeMessage.received),
        actions: [
          IconButton(
            key: const ValueKey('exchange-mirrors-open-web'),
            icon: const Icon(Icons.open_in_new_outlined),
            tooltip: context.t.general.openInBrowser,
            onPressed: () async => openExchangeMirrorWebPage(context),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: BlocConsumer<ExchangeMirrorListCubit, ExchangeMirrorListState>(
          bloc: _cubit,
          listenWhen: (prev, curr) => prev.refreshing && !curr.refreshing,
          listener: (context, state) {
            _refresh.finishRefresh();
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

/// The review of one mirror of the account's threads: its link and note, what its provider gets and what the author
/// gets for confirming it, and the author's two answers (confirm, cancel with a reason).
class ExchangeMirrorReviewPage extends StatefulWidget {
  /// Constructor.
  const ExchangeMirrorReviewPage({required this.id, this.repository, super.key});

  /// The mirror.
  final int id;

  /// Repository of the review; the forum's when null (tests inject their own).
  final ExchangeMessageRepository? repository;

  @override
  State<ExchangeMirrorReviewPage> createState() => _ExchangeMirrorReviewPageState();
}

class _ExchangeMirrorReviewPageState extends State<ExchangeMirrorReviewPage> {
  late final ExchangeMessageRepository _repository = widget.repository ?? ExchangeMessageRepository();
  late final ExchangeMirrorReviewCubit _cubit = ExchangeMirrorReviewCubit(_repository, widget.id);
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

  String _name(ExchangeSender s) => s.name.isEmpty ? '#${s.uid}' : s.name;

  Future<void> _send(ExchangeMirrorWrite write, Future<ExchangeWriteOutcome> Function() run) async {
    if (_writing.value) return;
    _writing.value = true;
    var verified = false;
    try {
      await sendExchangeWrite(
        context,
        write: write,
        run: run,
        verify: () async {
          verified = true;
          return exchangeMirrorReviewed(await _cubit.refresh(), write);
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

  Future<void> _confirm(ExchangeMirrorReview review, ExchangeForm form) async {
    final tr = context.t.exchangeMessage.review;
    final ok = await showToolsConfirm(
      context,
      title: tr.confirmTitle,
      confirm: tr.confirm,
      content: [
        if (review.rewards.isNotEmpty)
          Text(tr.providerReward(name: _name(review.provider), reward: exchangeRewardsText(review.rewards))),
        if (review.authorRewards.isNotEmpty && !review.authorRewardPaid) ...[
          sizedBoxW8H8,
          Text(tr.authorReward(reward: exchangeRewardsText(review.authorRewards))),
        ] else if (review.authorRewardNotice.isNotEmpty) ...[
          sizedBoxW8H8,
          Text(review.authorRewardNotice),
        ],
      ],
    );
    if (!ok || !mounted) return;
    await _send(ExchangeMirrorWrite.confirm, () => _repository.confirmMirror(review.viewerUid, form));
  }

  Future<void> _cancel(ExchangeMirrorReview review, ExchangeCancelForm form) async {
    final tr = context.t.exchangeMessage;
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => ExchangeCancelReasonDialog(form: form, tr: tr),
    );
    if (reason == null || !mounted) return;
    await _send(ExchangeMirrorWrite.cancel, () => _repository.cancelMirror(review.viewerUid, form, reason));
  }

  Widget _buildBody(BuildContext context, ExchangeMirrorReview review) {
    final tr = context.t.exchangeMessage;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final muted = textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant);
    final time = review.time;
    final status = switch (review.status) {
      ExchangeMirrorStatus.pending when review.confirm != null => null,
      ExchangeMirrorStatus.pending => review.priceBlocked ? tr.review.priceBlocked : tr.review.noMoreTaken,
      ExchangeMirrorStatus.confirmed => review.confirmedByStaff ? tr.review.confirmedByStaff : tr.review.confirmed,
      ExchangeMirrorStatus.cancelled ||
      ExchangeMirrorStatus.revoked => tr.review.cancelled(reason: review.cancelReason),
    };
    final authorReward = review.authorRewardPaid && review.authorRewards.isNotEmpty
        ? tr.review.authorRewardPaid(reward: exchangeRewardsText(review.authorRewards))
        : review.status == ExchangeMirrorStatus.pending && review.authorRewards.isNotEmpty
        ? tr.review.authorReward(reward: exchangeRewardsText(review.authorRewards))
        : review.authorRewardNotice;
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
                onTap: review.tid > 0
                    ? () async => context.pushNamed(ScreenPaths.threadV1, queryParameters: {'tid': '${review.tid}'})
                    : null,
                child: Text(review.subject, style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              ),
              sizedBoxW8H8,
              Row(
                children: [
                  HeroUserAvatar(
                    username: _name(review.provider),
                    avatarUrl: review.provider.avatarUrl,
                    disableHero: true,
                  ),
                  sizedBoxW12H12,
                  Expanded(
                    child: SingleLineText(
                      [
                        _name(review.provider),
                        if (time != null) time.yyyyMMDDHHMM(),
                      ].join(context.t.general.listSeparator),
                      style: textTheme.labelMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
              const Divider(height: 24),
              InkWell(
                key: const ValueKey('exchange-mirror-url'),
                onTap: () async => context.dispatchAsUrl(review.url, external: true),
                onLongPress: () async => copyToClipboard(context, review.url),
                child: Text(
                  review.url,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.primary,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
              if (review.note.isNotEmpty) ...[sizedBoxW8H8, SelectableText(review.note, style: textTheme.bodyMedium)],
              const Divider(height: 24),
              if (review.rewards.isNotEmpty)
                Text(
                  tr.review.providerReward(name: _name(review.provider), reward: exchangeRewardsText(review.rewards)),
                ),
              if (review.rewardError.isNotEmpty)
                Text(review.rewardError, style: textTheme.bodyMedium?.copyWith(color: colorScheme.error)),
              if (authorReward.isNotEmpty) ...[sizedBoxW4H4, Text(authorReward, style: muted)],
              if (status != null) ...[
                sizedBoxW12H12,
                Text(status, key: const ValueKey('exchange-mirror-state'), style: muted),
              ],
              if (review.confirm != null || review.cancel != null) ...[
                sizedBoxW12H12,
                ValueListenableBuilder<bool>(
                  valueListenable: _writing,
                  builder: (context, writing, _) => Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      if (review.confirm case final form?)
                        FilledButton(
                          key: const ValueKey('exchange-mirror-confirm'),
                          onPressed: writing ? null : () async => _confirm(review, form),
                          child: Text(tr.review.confirm),
                        ),
                      if (review.cancel case final form?)
                        OutlinedButton(
                          key: const ValueKey('exchange-mirror-cancel'),
                          onPressed: writing ? null : () async => _cancel(review, form),
                          child: Text(tr.review.cancel),
                        ),
                    ],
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
    return BlocBuilder<ExchangeMirrorReviewCubit, ExchangeMirrorReviewState>(
      bloc: _cubit,
      builder: (context, state) {
        final review = state.review;
        final body = switch (state.status) {
          ExchangeLoadStatus.initial || ExchangeLoadStatus.loading => const CenteredCircularIndicator(),
          ExchangeLoadStatus.needLogin => NeedLoginPage(
            backUri: GoRouterState.of(context).uri,
            needPop: true,
            popCallback: (_) => _cubit.load(),
          ),
          ExchangeLoadStatus.notFound => AppStateView(
            icon: Icons.move_to_inbox_outlined,
            message: state.notFoundMessage.isEmpty ? context.t.general.noData : state.notFoundMessage,
          ),
          ExchangeLoadStatus.web => _webInstead(context, widget.id),
          ExchangeLoadStatus.failure => FailureView(failure: state.failure, onRetry: _cubit.load),
          ExchangeLoadStatus.success => _buildBody(context, review!),
        };
        return Scaffold(
          appBar: AppBar(
            title: Text(context.t.exchangeMessage.received),
            actions: [
              IconButton(
                key: const ValueKey('exchange-mirror-open-web'),
                icon: const Icon(Icons.open_in_new_outlined),
                tooltip: context.t.general.openInBrowser,
                onPressed: () async => openExchangeMirrorWebPage(context, widget.id),
              ),
            ],
          ),
          body: SafeArea(top: false, bottom: false, child: body),
        );
      },
    );
  }
}

/// The reason a mirror is cancelled for (by its thread's author, or a moderator): one of the form's, chosen before
/// anything is sent; [notice] above the reasons when given.
class ExchangeCancelReasonDialog extends StatefulWidget {
  /// Constructor.
  const ExchangeCancelReasonDialog({required this.form, required this.tr, this.notice, super.key});

  /// The form offering the reasons.
  final ExchangeCancelForm form;

  /// The texts.
  final TranslationsExchangeMessageEn tr;

  /// What cancelling does, shown above the reasons; nothing when null.
  final String? notice;

  @override
  State<ExchangeCancelReasonDialog> createState() => _CancelReasonDialogState();
}

class _CancelReasonDialogState extends State<ExchangeCancelReasonDialog> {
  String? _reason;

  String _label(ExchangeCancelReason r) => switch (r.value) {
    'earlier' => widget.tr.cancelReason.earlier,
    'invalid' => widget.tr.cancelReason.invalid,
    _ => r.label.isEmpty ? r.value : r.label,
  };

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.tr.review.cancelTitle),
    content: RadioGroup<String>(
      groupValue: _reason,
      onChanged: (v) => setState(() => _reason = v),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.notice case final notice?) ...[Text(notice), sizedBoxW8H8],
          for (final r in widget.form.reasons)
            RadioListTile<String>(
              key: ValueKey('exchange-cancel-reason-${r.value}'),
              value: r.value,
              title: Text(_label(r)),
              contentPadding: EdgeInsets.zero,
            ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t.general.cancel)),
      FilledButton(
        key: const ValueKey('exchange-cancel-send'),
        style: FilledButton.styleFrom(
          backgroundColor: Theme.of(context).colorScheme.error,
          foregroundColor: Theme.of(context).colorScheme.onError,
        ),
        onPressed: _reason == null ? null : () => Navigator.of(context).pop(_reason),
        child: Text(widget.tr.review.cancel),
      ),
    ],
  );
}
