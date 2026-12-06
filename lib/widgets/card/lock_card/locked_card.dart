import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/extensions/date_time.dart';
import 'package:tsdm_client/extensions/list.dart';
import 'package:tsdm_client/features/exchange_message/widgets/thread_exchange_tools_card.dart';
import 'package:tsdm_client/features/purchase/bloc/purchase_bloc.dart';
import 'package:tsdm_client/features/purchase/repository/purchase_repository.dart';
import 'package:tsdm_client/features/purchase/utils/sales_history.dart';
import 'package:tsdm_client/features/root/view/root_page.dart';
import 'package:tsdm_client/features/thread/v1/bloc/thread_bloc.dart';
import 'package:tsdm_client/features/thread/v1/utils/offline_floor.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/themes/app_surfaces.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/show_dialog.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/custom_alert_dialog.dart';
import 'package:tsdm_client/widgets/heroes.dart';
import 'package:tsdm_client/widgets/single_line_text.dart';
import 'package:tsdm_client/widgets/text_widget_span.dart';

// TODO: Separate purchase widget.
/// Widget shows a locked area in `post`.
class LockedCard extends StatefulWidget {
  /// Constructor.
  const LockedCard(this.locked, {this.elevation, this.onReplyToThread, super.key});

  /// Locked area model.
  final Locked locked;

  /// Nesting elevation given by the HTML renderer; a nested block gets a higher surface container, no shadow.
  final double? elevation;

  /// Open the reply to the thread: what an exchange that needs a reply first ([Locked.needsReply]) offers instead of
  /// the exchange. Null where the account cannot reply now (the button is not shown then).
  final VoidCallback? onReplyToThread;

  @override
  State<LockedCard> createState() => _LockedCardState();
}

class _LockedCardState extends State<LockedCard> with LoggerMixin {
  Future<void> _purchaseFetchConfirmInfo(BuildContext context) async {
    context.read<PurchaseBloc>().add(
      PurchaseFetchConfirmInfoRequested(tid: widget.locked.tid!, pid: widget.locked.pid!),
    );
  }

  WidgetSpan _buildUnderlineText(BuildContext context, String text) {
    // The word is in the text of the card: it follows the text scale once, with that text.
    return textWidgetSpan(
      DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.onSurface)),
        ),
        child: Text(text, style: Theme.of(context).textTheme.bodySmall),
      ),
    );
  }

  Widget _buildPurchaseBody(BuildContext context) {
    final tr = context.t.lockedCard.purchase;
    return MultiBlocProvider(
      providers: [
        RepositoryProvider(create: (_) => PurchaseRepository()),
        BlocProvider(create: (context) => PurchaseBloc(purchaseRepository: context.repo())),
      ],
      child: BlocListener<PurchaseBloc, PurchaseState>(
        listener: (context, state) async {
          if (state.status == PurchaseStatus.gotInfo) {
            // Ask the user.
            final info = state.confirmInfo!;

            final exchange = widget.locked.exchange;
            final purchase = await showQuestionDialog(
              context: context,
              title: exchange ? context.t.lockedCard.exchange.confirm : tr.confirmPurchase,
              message: exchange
                  ? context.t.lockedCard.exchange.confirmInfo(
                      author: info.author ?? '',
                      price: info.price ?? '',
                      authorProfit: info.authorProfit ?? '',
                      coinsLast: info.coinsLast ?? '',
                    )
                  : tr.confirmInfo(
                      author: info.author ?? '',
                      price: info.price ?? '',
                      authorProfit: info.authorProfit ?? '',
                      coinsLast: info.coinsLast ?? '',
                    ),
            );
            if (!context.mounted) {
              return;
            }

            if (purchase == null || !purchase) {
              // User canceled purchasing, reset purchase state.
              context.read<PurchaseBloc>().add(PurchasePurchasedCanceled());
            } else {
              context.read<PurchaseBloc>().add(PurchasePurchaseRequested());
            }
            return;
          } else if (state.status == PurchaseStatus.success) {
            showSnackBar(
              context: context,
              message: widget.locked.exchange ? context.t.lockedCard.exchange.success : tr.successPurchaseInfo,
            );
            if (!context.mounted) {
              return;
            }
            context.read<ThreadBloc>().add(ThreadRefreshRequested());
          } else if (state.status == PurchaseStatus.failed) {
            // The forum's own words when it gave them (bought already, not enough credits…).
            final reason = state.failedReason;
            showSnackBar(
              context: context,
              message: reason == null || reason.isEmpty ? tr.failedPurchase : tr.failedPurchaseMessage(message: reason),
            );
            if (!context.mounted) {
              return;
            }
            // Reset purchase state.
            context.read<PurchaseBloc>().add(PurchasePurchasedCanceled());
            // The exchange plugin refuses an account that exchanged the thread already (another device, the web):
            // the page shows it exchanged once reloaded.
            if (widget.locked.exchange) {
              context.readOrNull<ThreadBloc>()?.add(ThreadRefreshRequested());
            }
            return;
          }
        },
        child: BlocBuilder<PurchaseBloc, PurchaseState>(
          builder: (context, state) {
            if (state.status == PurchaseStatus.loading) {
              return const SizedBox(
                width: sizeButtonInCardMinWidth,
                child: Center(child: sizedCircularProgressIndicator),
              );
            }

            return SizedBox(
              width: sizeButtonInCardMinWidth,
              child: OutlinedButton.icon(
                icon: const Icon(FontAwesomeIcons.coins),
                label: Text('${widget.locked.price}'),
                onPressed: switch (state.status) {
                  PurchaseStatus.initial || PurchaseStatus.failed => () async => _purchaseFetchConfirmInfo(context),
                  PurchaseStatus.loading || PurchaseStatus.gotInfo || PurchaseStatus.success => null,
                },
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The tools of an exchanged thread (plugin 4.5.0): not a lock, a card of their own.
    if (widget.locked.lockedWithExchangeTools) {
      return ThreadExchangeToolsCard(
        tid: int.tryParse(widget.locked.tid ?? '') ?? 0,
        mirrors: widget.locked.exchangeMirrors,
        history: widget.locked.exchangeHistory,
        elevation: widget.elevation,
      );
    }
    final tr = context.t.lockedCard;
    final widgets = <Widget>[];

    final secondaryStyle = Theme.of(context).textTheme.bodySmall;

    final String title;

    if (widget.locked.lockedWithPoints) {
      title = tr.points.title;
      widgets.addAll([
        Text(
          widget.locked.points != null
              ? tr.points.detail(requiredPoints: '${widget.locked.requiredPoints!}', points: '${widget.locked.points!}')
              : tr.points.detailPassed(requiredPoints: '${widget.locked.requiredPoints!}'),
          style: secondaryStyle,
        ),
      ]);
    } else if (widget.locked.lockedWithPurchase && widget.locked.exchange) {
      // An exchange of the forum's exchange plugin: its buyers, and the exchange; a reply first when the plugin takes
      // no exchange before it.
      title = tr.exchange.title;
      widgets.addAll([
        if (widget.locked.purchasedCount != null)
          Text.rich(
            tr.exchange.buyers(num: _buildUnderlineText(context, '${widget.locked.purchasedCount!}')),
            style: secondaryStyle,
          ),
        // Read back from an offline copy of the thread: no exchange without network.
        if (!isOfflineFloor(context))
          if (widget.locked.needsReply) ...[
            if (widget.onReplyToThread != null) ...[
              sizedBoxW4H4,
              OutlinedButton.icon(
                key: const ValueKey('exchange-reply-first'),
                icon: const Icon(Icons.reply_outlined),
                label: Text(tr.exchange.replyFirst),
                onPressed: widget.onReplyToThread,
              ),
            ],
          ] else ...[
            sizedBoxW4H4,
            _buildPurchaseBody(context),
          ],
      ]);
    } else if (widget.locked.lockedWithExchanged) {
      title = tr.exchange.exchanged;
      final hhid = widget.locked.exchangeMessageId;
      widgets.addAll([
        if (!isOfflineFloor(context)) ...[
          sizedBoxW4H4,
          OutlinedButton.icon(
            key: const ValueKey('exchange-view-message'),
            icon: const Icon(Icons.mark_email_read_outlined),
            label: Text(tr.exchange.view),
            onPressed: () async => hhid > 0
                ? context.pushNamed(ScreenPaths.exchangeMessageDetail, pathParameters: {'hhid': '$hhid'})
                : context.pushNamed(ScreenPaths.exchangeMessages),
          ),
        ],
      ]);
    } else if (widget.locked.lockedWithPurchase) {
      title = tr.purchase.title;
      widgets.addAll([
        if (widget.locked.purchasedCount != null)
          Text.rich(
            tr.purchase.purchasedInfo(num: _buildUnderlineText(context, '${widget.locked.purchasedCount!}')),
            style: secondaryStyle,
          ),
        // Read back from an offline copy of the thread: no purchase without network.
        if (!isOfflineFloor(context)) ...[sizedBoxW4H4, _buildPurchaseBody(context)],
      ]);
    } else if (widget.locked.lockedWithReply) {
      title = tr.reply.title;
      widgets.addAll([
        Text.rich(tr.reply.detail(reply: _buildUnderlineText(context, tr.reply.detailReply)), style: secondaryStyle),
      ]);
    } else if (widget.locked.lockedWithAuthor) {
      title = tr.author.title;
      widgets.addAll([
        Text.rich(
          tr.author.detail(author: _buildUnderlineText(context, tr.author.detailAuthor)),
          style: secondaryStyle,
        ),
      ]);
    } else if (widget.locked.lockedWithBlocked) {
      title = tr.blocked.title;
      widgets.add(Text(tr.blocked.detail));
    } else if (widget.locked.lockedWithSale) {
      title = tr.sale.title;
      widgets.addAll([
        // Sales count is not available for moderators on Discuz X5, only show the price line in that case.
        Text(
          widget.locked.purchasedCount != null
              ? tr.sale.detail(price: '${widget.locked.price!}', count: '${widget.locked.purchasedCount!}')
              : tr.sale.detail(price: '${widget.locked.price!}', count: '').split('\n').first,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            icon: const Icon(Icons.receipt_long_outlined),
            label: Text(tr.sale.viewLog),
            onPressed: () async {
              await showDialog<void>(
                context: context,
                builder: (_) => RootPage(
                  DialogPaths.showThreadSalesHistory,
                  CustomAlertDialog.future(
                    title: Row(
                      children: [
                        const AppIconTile(Icons.receipt_long_outlined, size: 36),
                        sizedBoxW12H12,
                        Expanded(child: Text(tr.sale.dialog.title)),
                      ],
                    ),
                    future: fetchSalesHistory(widget.locked.tid!),
                    successBuilder: (context, snapshot) {
                      final salesHistory = snapshot;
                      if (salesHistory.isEmpty) {
                        return AppStateView(message: context.t.general.noData, scrollable: false);
                      }

                      final colorScheme = Theme.of(context).colorScheme;
                      final textTheme = Theme.of(context).textTheme;
                      // One tappable block per buyer: avatar, name and time, the price at the end.
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: salesHistory
                            .map(
                              (v) => Material(
                                color: AppSurfaces.of(context).inset,
                                borderRadius: BorderRadius.circular(appInnerRadius),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () async =>
                                      context.pushNamed(ScreenPaths.profile, queryParameters: {'uid': v.uid}),
                                  child: Padding(
                                    padding: edgeInsetsL12T8R12B8,
                                    child: Row(
                                      children: [
                                        HeroUserAvatar(username: v.username, avatarUrl: null, disableHero: true),
                                        sizedBoxW12H12,
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              SingleLineText(
                                                v.username,
                                                style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                                              ),
                                              SingleLineText(
                                                v.time.yyyyMMDDHHMMSS(),
                                                style: textTheme.labelSmall?.copyWith(
                                                  color: colorScheme.onSurfaceVariant,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        sizedBoxW8H8,
                                        Text(
                                          tr.sale.dialog.price(price: v.price),
                                          style: textTheme.labelLarge?.copyWith(color: colorScheme.primary),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ]);
    } else if (widget.locked.lockedWithUnknown) {
      // A notice of no known kind: what the forum wrote, in the box of a hidden section.
      final text = widget.locked.unknownText ?? '';
      title = text.isEmpty ? tr.unknown.title : text;
    } else {
      throw UnimplementedError('Widget for card type of locked card not implemented');
    }

    return AppEmbedCard(
      icon: widget.locked.lockedWithSale
          ? Icons.sell_outlined
          : widget.locked.lockedWithExchanged
          ? Icons.mark_email_read_outlined
          : widget.locked.exchange
          ? Icons.swap_horiz_outlined
          : Icons.lock_outlined,
      title: title,
      color: appEmbedColor(context, widget.elevation),
      child: widgets.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: widgets.insertBetween(sizedBoxW8H8),
            ),
    );
  }
}
