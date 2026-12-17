import 'package:flutter/material.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// The search limits the web page offers, its default first in [assignDefaultLimit].
const List<int> assignLimits = [10, 25, 50, 100];

/// The web page's default search limit (`mod.js`: 25 selected).
const int assignDefaultLimit = 25;

/// The url of a picture the plugin gives: a Bangumi cover is absolute; an attachment of the first post may be a path
/// of the forum (Discuz's `attachurl` is relative by default), read on [baseUrl] then. Empty stays empty.
String assignImageUrl(String image) {
  final url = image.trim();
  if (url.isEmpty || url.startsWith('http://') || url.startsWith('https://')) return url;
  if (url.startsWith('//')) return 'https:$url';
  return '$baseUrl/${url.startsWith('/') ? url.substring(1) : url}';
}

/// The note above a page whose data is shown but could not be read again ([error]): [text] says it may be out of
/// date, with why, and a retry ([onRetry]). The page keeps what it showed: the member still sees the last state.
///
/// The note stays while the retry is on its way ([busy]: a spinner instead of the icon), so the focus on its button
/// is not lost; it goes when the data was read.
Widget assignReloadFailed(BuildContext context, Object error, String text, VoidCallback onRetry, {bool busy = false}) {
  final t = context.t;
  final theme = Theme.of(context);
  final why = error is BgmIndexException ? bgmIndexFailureText(t, error) : t.bgmIndex.errors.failed;
  return Card(
    key: const ValueKey('bgm-reload-failed'),
    color: theme.colorScheme.errorContainer,
    margin: const EdgeInsets.only(bottom: 8),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Row(
        children: [
          if (busy)
            SizedBox.square(
              dimension: 24,
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.onErrorContainer),
              ),
            )
          else
            Icon(Icons.sync_problem_outlined, color: theme.colorScheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              t.general.withNote(text: text, note: why),
              style: TextStyle(color: theme.colorScheme.onErrorContainer),
            ),
          ),
          TextButton(
            key: const ValueKey('bgm-reload-retry'),
            onPressed: onRetry,
            child: Text(t.general.retry),
          ),
        ],
      ),
    ),
  );
}

/// The line under the name of [item] (`mod.js` `meta()`): its relation, kind, date and episodes.
String assignMetaOf(BuildContext context, BgmIndexItem item) => [
  if (item.relation.isNotEmpty) context.displayText(item.relation),
  if (bgmIndexKindText(context, item) case final kind when kind.isNotEmpty) kind,
  if (item.date.isNotEmpty) item.date,
  if (item.episodes > 1) context.t.bgmIndex.assign.episodes(n: item.episodes),
].join(' · ');
