import 'package:flutter/material.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

/// One work of a poster wall: a Bangumi subject [sid] with its names, summary, seasons, music and the threads filed
/// under it.
///
/// A placeholder of the feature's skeleton, filled in by the pages' own commits.
class BgmIndexWorkPage extends StatelessWidget {
  /// Constructor.
  const BgmIndexWorkPage({required this.sid, this.fid, this.initialData, super.key});

  /// The Bangumi subject.
  final int sid;

  /// The forum of the wall it was opened from; null when unknown.
  final int? fid;

  /// What the wall already loaded (passed as the route's extra), so the page need not ask again.
  final Object? initialData;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(context.t.bgmIndex.work.title)));
}
