import 'package:flutter/material.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

/// Fixing the index of the forum plugin 番剧索引 (`bgmindex`): the threads by state (unmatched, to confirm, queued,
/// matched, excluded) and the log of changes, with batch actions and undo.
///
/// A placeholder of the feature's skeleton, filled in by the pages' own commits.
class BgmIndexEditPage extends StatelessWidget {
  /// Constructor.
  const BgmIndexEditPage({this.fid, this.tab, super.key});

  /// One forum; null for every forum the member may edit.
  final int? fid;

  /// The tab to open: unmatched, doubt, queued, matched, excluded or log; null for the first.
  final String? tab;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(context.t.bgmIndex.edit.title)));
}
