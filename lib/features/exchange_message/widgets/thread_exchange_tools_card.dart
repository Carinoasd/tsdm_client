import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/extensions/list.dart';
import 'package:tsdm_client/features/exchange_message/models/exchange_message.dart';
import 'package:tsdm_client/features/exchange_message/view/exchange_mirror_pages.dart';
import 'package:tsdm_client/features/thread/v1/utils/offline_floor.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/utils/clipboard.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/heroes.dart';
import 'package:tsdm_client/widgets/single_line_text.dart';

String _name(ExchangeSender s) => s.name.isEmpty ? '#${s.uid}' : s.name;

/// The tools of an exchanged thread on its first floor, for its author and the moderators (plugin 4.5.0): the summary
/// of the thread's [mirrors] opening their rows, the moderators' management, the [history] of the exchanged content.
class ThreadExchangeToolsCard extends StatelessWidget {
  /// Constructor.
  const ThreadExchangeToolsCard({
    required this.tid,
    required this.mirrors,
    required this.history,
    this.elevation,
    super.key,
  });

  /// The thread.
  final int tid;

  /// The thread's mirrors, null when the account may see none.
  final ThreadExchangeMirrors? mirrors;

  /// The account may read the history of the exchanged content.
  final bool history;

  /// Nesting elevation given by the HTML renderer.
  final double? elevation;

  Future<void> _openMirrors(BuildContext context, ThreadExchangeMirrors mirrors) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (sheet, controller) => _MirrorsSheet(mirrors: mirrors, controller: controller),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.exchangeMessage;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final offline = isOfflineFloor(context);
    final m = mirrors;
    Widget count(String label, int n) => Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '$n', style: textTheme.titleSmall),
          TextSpan(
            text: ' $label',
            style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
    final summary = m == null
        ? null
        : Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              count(tr.mirrorStatus.confirmed, m.totals.approved),
              count(tr.mirrorStatus.pending, m.totals.pending),
              count(tr.mirrorStatus.cancelled, m.totals.rejected),
            ],
          );
    final buttons = <Widget>[
      if (m != null && m.manage)
        OutlinedButton.icon(
          key: const ValueKey('thread-exchange-manage'),
          icon: const Icon(Icons.admin_panel_settings_outlined),
          label: Text(tr.staff.title),
          onPressed: () async => context.pushNamed(ScreenPaths.exchangeStaff),
        ),
      if (history)
        OutlinedButton.icon(
          key: const ValueKey('thread-exchange-history'),
          icon: const Icon(Icons.history_outlined),
          label: Text(tr.history.title),
          onPressed: () async => context.pushNamed(ScreenPaths.exchangeHistory, pathParameters: {'tid': '$tid'}),
        ),
    ];
    return AppEmbedCard(
      key: const ValueKey('thread-exchange-tools'),
      icon: m != null ? Icons.alt_route_outlined : Icons.history_outlined,
      title: m != null ? tr.mirrors : tr.history.title,
      color: appEmbedColor(context, elevation),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (summary != null)
            if (!offline && m!.items.isNotEmpty)
              InkWell(
                key: const ValueKey('thread-exchange-mirrors'),
                onTap: () async => _openMirrors(context, m),
                child: Row(
                  children: [
                    Expanded(child: summary),
                    const Icon(Icons.chevron_right_outlined),
                  ],
                ),
              )
            else
              summary,
          if (!offline && buttons.isNotEmpty) Wrap(spacing: 8, runSpacing: 8, children: buttons),
        ].insertBetween(sizedBoxW8H8),
      ),
    );
  }
}

/// The mirrors of a thread, as the web page's panel lists them: each with its provider, where it stands, its address
/// and note; the review of each for the thread's author.
class _MirrorsSheet extends StatelessWidget {
  const _MirrorsSheet({required this.mirrors, required this.controller});

  final ThreadExchangeMirrors mirrors;
  final ScrollController controller;

  Widget _row(BuildContext context, ThreadExchangeMirrorItem item) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final pending = item.status == ExchangeMirrorStatus.pending;
    return AppSurface(
      key: ValueKey('thread-exchange-mirror-${item.id}'),
      onTap: mirrors.author
          ? () async => context.pushNamed(
              ScreenPaths.exchangeMirrorReview,
              pathParameters: {'hhsubmission': '${item.id}'},
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HeroUserAvatar(username: _name(item.provider), avatarUrl: item.provider.avatarUrl, disableHero: true),
              sizedBoxW12H12,
              Expanded(child: SingleLineText(_name(item.provider), style: textTheme.titleSmall)),
              Text(
                exchangeMirrorStatusText(context.t.exchangeMessage, item.status),
                style: textTheme.labelMedium?.copyWith(
                  color: pending ? colorScheme.primary : colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (item.url.isNotEmpty) ...[
            sizedBoxW8H8,
            InkWell(
              onTap: () async => context.dispatchAsUrl(item.url, external: true),
              onLongPress: () async => copyToClipboard(context, item.url),
              child: Text(
                item.url,
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.primary,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],
          if (item.note.isNotEmpty) SelectableText(item.note, style: textTheme.bodyMedium),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.exchangeMessage;
    // Past the rows given: the author's received mirrors, or the moderators' management, list them all.
    final more = !mirrors.more
        ? null
        : mirrors.author
        ? ScreenPaths.exchangeMirrors
        : mirrors.manage
        ? ScreenPaths.exchangeStaff
        : null;
    return ListView(
      controller: controller,
      padding: edgeInsetsL16R16B12.add(context.safePadding()),
      children: [
        for (final item in mirrors.items) _row(context, item),
        if (more != null)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              key: const ValueKey('thread-exchange-mirrors-more'),
              onPressed: () async => context.pushNamed(more),
              child: Text(tr.threadMirrors.more),
            ),
          ),
      ].insertBetween(const SizedBox(height: appSurfaceGapCompact)),
    );
  }
}
