part of 'models.dart';

/// Base class of all marks on all types of notification.
@MappableClass()
sealed class RecordMark with RecordMarkMappable {
  /// Constructor.
  const RecordMark();
}

/// Mark a notice.
@MappableClass()
final class RecordMarkNotice extends RecordMark with RecordMarkNoticeMappable {
  /// Constructor.
  const RecordMarkNotice({required this.uid, required this.nid, required this.alreadyRead});

  /// Uid of the notice.
  final int uid;

  /// Notice id of the notice.
  final int nid;

  /// Mark as read if true, or unread if false.
  final bool alreadyRead;
}

/// Mark a personal message.
@MappableClass()
final class RecordMarkPersonalMessage extends RecordMark with RecordMarkPersonalMessageMappable {
  /// Constructor.
  const RecordMarkPersonalMessage({required this.uid, required this.peerUid, required this.alreadyRead});

  /// Uid of the notice.
  final int uid;

  /// Uid of opposite user to chat with.
  final int peerUid;

  /// Mark as read if true, or unread if false.
  final bool alreadyRead;
}

/// Mark a personal message.
@MappableClass()
final class RecordMarkBroadcastMessage extends RecordMark with RecordMarkBroadcastMessageMappable {
  /// Constructor.
  const RecordMarkBroadcastMessage({required this.uid, required this.pmid, required this.alreadyRead});

  /// Uid of the notice.
  final int uid;

  /// Id of the message (`pmid`): its time only tells the minute, two messages of the same minute share it.
  final int pmid;

  /// Mark as read if true, or unread if false.
  final bool alreadyRead;
}
