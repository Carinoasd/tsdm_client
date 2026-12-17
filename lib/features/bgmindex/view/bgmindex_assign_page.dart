import 'package:flutter/material.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

/// Assigning thread [tid] to works: the plugin's candidates, a search, works of the same series, and the first floor
/// of the thread to judge by.
///
/// A placeholder of the feature's skeleton, filled in by the pages' own commits.
class BgmIndexAssignPage extends StatelessWidget {
  /// Constructor.
  const BgmIndexAssignPage({required this.tid, this.fid, super.key});

  /// The thread.
  final int tid;

  /// The forum of the thread; null when unknown.
  final int? fid;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(context.t.bgmIndex.assign.title)));
}
