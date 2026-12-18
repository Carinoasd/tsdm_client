import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// The summaries asked in this run, by subject: a work page opened again shows its summary at once (app.js
/// `details`).
final Map<int, BgmIndexSubjectDetail?> _details = {};

/// [BgmIndexRepository.changes] when each summary of [_details] was asked for: a summary asked before the index
/// changed through the app (an override of the summary saved on the work's edit page, a refresh from Bangumi) is
/// asked again, as the web page does with the page load that follows its editor.
final Map<int, int> _askedAt = {};

/// Forget the summaries kept, for the tests.
@visibleForTesting
void resetWorkSummaries() {
  _details.clear();
  _askedAt.clear();
}

/// The summary of subject [sid] (app.js `summary`): asked of the plugin when first shown, in the app's language with
/// the Chinese one in its place and a note when there is none, cut to a few lines with a button showing all of it.
///
/// Nothing when the plugin has no such subject or no summary; a failure says so with a retry. An answer that came for
/// another account is dropped. Asked again when shown after the index changed through the app, the summary of before
/// staying until the answer comes.
class WorkSummary extends StatefulWidget {
  /// Constructor.
  const WorkSummary({required this.sid, required this.repository, super.key});

  /// The subject.
  final int sid;

  /// The plugin.
  final BgmIndexRepository repository;

  @override
  State<WorkSummary> createState() => _WorkSummaryState();
}

class _WorkSummaryState extends State<WorkSummary> {
  bool _loading = false;
  bool _failed = false;
  bool _open = false;

  /// The answer came for another account and was dropped: nothing is shown, rather than a loading text for good.
  bool _dropped = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(WorkSummary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sid != widget.sid) {
      _open = false;
      _failed = false;
      _dropped = false;
      unawaited(_load());
    } else if (_askedAt[widget.sid] != BgmIndexRepository.changes.value) {
      // The page read the index again after a change: the summary may have changed with it.
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final sid = widget.sid;
    final at = BgmIndexRepository.changes.value;
    if ((_details.containsKey(sid) && _askedAt[sid] == at) || _loading) {
      return;
    }
    // Set without a rebuild: called while building (a new subject) or followed by one (the retry). A failure stays
    // shown with its retry button until the answer comes, so that the focused button does not vanish meanwhile.
    _loading = true;
    var failed = false;
    var dropped = false;
    try {
      _details[sid] = await widget.repository.subject(sid);
      _askedAt[sid] = at;
    } on IdentityChangedException {
      // Another account now: nothing of this one is shown. Asking again would not help, this page's repository
      // belongs to the account before.
      dropped = true;
    } on BgmIndexException {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = failed;
      _dropped = dropped;
    });
    // Another subject may have been chosen meanwhile.
    if (widget.sid != sid) unawaited(_load());
  }

  /// Whether the Chinese text of another script shown as the fallback was converted into the script of the app's
  /// language, so that the note saying it is in the other script would be wrong (app.js shows it only while its
  /// converter is not ready). The mode of the scope is off until its dictionary is loaded.
  bool _converted(BuildContext context) =>
      switch ((TranslationProvider.of(context).locale, context.chineseDisplayMode)) {
        (AppLocale.zhTw, ChineseDisplayMode.traditional) || (AppLocale.zhCn, ChineseDisplayMode.simplified) => true,
        _ => false,
      };

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmIndex.work;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    if (!_details.containsKey(widget.sid)) {
      if (_dropped) {
        return const SizedBox.shrink();
      }
      if (_failed) {
        return Row(
          children: [
            Expanded(child: Text(context.t.bgmIndex.errors.failed, style: textTheme.bodyMedium)),
            TextButton(
              key: const ValueKey('bgmindex-summary-retry'),
              // Kept as it is while loading: a press then does nothing.
              onPressed: () {
                unawaited(_load());
                setState(() {});
              },
              child: Text(context.t.general.retry),
            ),
          ],
        );
      }
      return Text(
        tr.summaryLoading,
        key: const ValueKey('bgmindex-summary-loading'),
        style: textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
      );
    }
    final detail = _details[widget.sid];
    if (detail == null) {
      return const SizedBox.shrink();
    }
    final (:text, :fallback) = bgmIndexSummaryOf(detail.summary, TranslationProvider.of(context).locale);
    if (text.trim().isEmpty) {
      return const SizedBox.shrink();
    }
    final shown = context.displayText(text.trim());
    final style = textTheme.bodyMedium;
    const lines = 6;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: shown, style: style),
          maxLines: lines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final clamped = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              shown,
              key: const ValueKey('bgmindex-summary'),
              style: style,
              maxLines: clamped && !_open ? lines : null,
            ),
            if (clamped)
              TextButton(
                key: const ValueKey('bgmindex-summary-toggle'),
                onPressed: () => setState(() => _open = !_open),
                child: Text(_open ? tr.less : tr.more),
              ),
            if (fallback && !_converted(context))
              Text(
                tr.summaryFallback,
                key: const ValueKey('bgmindex-summary-fallback'),
                style: textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
          ],
        );
      },
    );
  }
}
