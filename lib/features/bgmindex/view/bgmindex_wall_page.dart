import 'package:flutter/material.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

/// The poster wall of the forum plugin 番剧索引 (`bgmindex`) for forum [fid]: one poster per work (a Bangumi
/// subject) with the threads filed under it. A section or a forum above the indexed ones takes in every indexed forum
/// below it.
///
/// A placeholder of the feature's skeleton, filled in by the pages' own commits.
class BgmIndexWallPage extends StatelessWidget {
  /// Constructor.
  const BgmIndexWallPage({required this.fid, this.typeId, super.key});

  /// The forum (or a forum above the indexed ones) whose index is shown.
  final int fid;

  /// Only the threads of this thread type of the forum; null for all.
  final int? typeId;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(context.t.bgmIndex.wall.title)));
}
