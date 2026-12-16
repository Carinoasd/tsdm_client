import 'package:flutter/material.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/widgets/card/error_card.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

/// A page, or a part of one, that failed to load, with a button to load it again ([onPressed]).
///
/// With a [message] (the forum's own words, or what the page says about its failure) the message is shown as it is,
/// in a card. Without one the failure of the last request of the app to the forum is told ([FailureView]): what went
/// wrong in one sentence, what to do about it, the wait of a rate limit counted down, the technical details to report.
/// It is read once, when the page fails: a request that fails later (another page's, a poll) does not change what a
/// page on screen says.
Widget buildRetryButton(BuildContext context, VoidCallback onPressed, {String? message}) {
  if (message == null) {
    return FailureView(onRetry: onPressed);
  }
  return ErrorCard(message: message, child: _RetryButton(onPressed));
}

/// The retry button of a card with a message, handing the keyboard focus on as it retries ([runRetry]).
class _RetryButton extends StatefulWidget {
  const _RetryButton(this.onPressed);

  final VoidCallback onPressed;

  @override
  State<_RetryButton> createState() => _RetryButtonState();
}

class _RetryButtonState extends State<_RetryButton> {
  final _focus = FocusNode(debugLabel: 'retry');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FilledButton(
    focusNode: _focus,
    onPressed: () => runRetry(context, _focus, widget.onPressed),
    child: Text(context.t.general.retry),
  );
}
