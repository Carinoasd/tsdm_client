import 'package:flutter/material.dart';
import 'package:tsdm_client/utils/html/html_muncher.dart';
import 'package:tsdm_client/utils/load_failure.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:universal_html/html.dart' as uh;

/// What the forum answered instead of the thread ([message], as it wrote it): the thread is gone or under review, the
/// board is for other members.
///
/// Told by what it is about ([forumMessageKind]): a plain message of the forum is the sentence itself; one about a
/// permission, a login or the forum being closed stands, with its links, under the sentence saying so. Nothing failed
/// here, so the last failed request of the app (another page's, a poll's) is never what the page says, and there is
/// no retry: the forum would answer the same.
class ThreadNoticeView extends StatelessWidget {
  /// Constructor.
  const ThreadNoticeView(this.message, {super.key});

  /// The forum's message.
  final uh.Element message;

  @override
  Widget build(BuildContext context) {
    final text = message.text?.trim() ?? '';
    // No words to tell what it is about (an image, a link only): the thread could not be read by this account.
    final failure = text.isEmpty ? LoadFailure(LoadFailureKind.noPermission) : LoadFailure.fromMessage(text);
    return FailureView(
      failure: failure,
      message: failure.kind == LoadFailureKind.forumMessage ? null : munchElement(context, message),
    );
  }
}
