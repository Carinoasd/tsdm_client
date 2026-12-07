import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/date_time.dart';
import 'package:tsdm_client/features/purchase/utils/sales_history.dart';
import 'package:tsdm_client/features/root/view/root_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/themes/app_surfaces.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/custom_alert_dialog.dart';
import 'package:tsdm_client/widgets/heroes.dart';
import 'package:tsdm_client/widgets/single_line_text.dart';

/// Show who bought (or exchanged for) thread [tid]: the forum's sales history, one tappable row per buyer.
///
/// Opened from the price block of a paid thread and from the forum's own "记录" link wherever it is printed (the
/// exchange plugin prints it in the first floor), see `salesHistoryTidOfUrl`.
Future<void> showSalesHistoryDialog(BuildContext context, String tid) async {
  final tr = context.t.lockedCard;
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
        future: fetchSalesHistory(tid),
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
                      onTap: () async => context.pushNamed(ScreenPaths.profile, queryParameters: {'uid': v.uid}),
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
}
