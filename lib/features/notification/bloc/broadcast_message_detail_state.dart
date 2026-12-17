part of 'broadcast_message_detail_cubit.dart';

/// Status.
enum BroadcastMessageDetailStatus {
  /// Initial.
  initial,

  /// Loading data.
  loading,

  /// Succeed.
  success,

  /// Failed.
  failed,
}

/// State of broadcast message detail page.
@MappableClass()
final class BroadcastMessageDetailState with BroadcastMessageDetailStateMappable {
  /// Constructor.
  const BroadcastMessageDetailState({
    this.status = BroadcastMessageDetailStatus.initial,
    this.messageNode,
    this.dateTime,
    this.failureReason,
  });

  /// Status
  final BroadcastMessageDetailStatus status;

  /// Detail message node.
  ///
  /// node:
  ///
  /// ```html
  /// <p class="pm_summary">
  ///   ...
  /// </p>
  /// ```
  final uh.Element? messageNode;

  /// Datetime of message.
  final DateTime? dateTime;

  /// Why the forum refused the message, in its own words, shown with the failure: null when it gave none, or when the
  /// failure is not the forum's refusal (no answer, a page that could not be read).
  final String? failureReason;
}
