import 'package:flutter/material.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

/// An editor's page of one work [sid]: its names and summary as the index shows them (override), fetching its data
/// again, and moving all its threads to another work.
///
/// A placeholder of the feature's skeleton, filled in by the pages' own commits.
class BgmIndexWorkEditPage extends StatelessWidget {
  /// Constructor.
  const BgmIndexWorkEditPage({required this.sid, this.fid, super.key});

  /// The Bangumi subject.
  final int sid;

  /// The forum the page was opened from; null when unknown.
  final int? fid;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(context.t.bgmIndex.workEdit.title)));
}
