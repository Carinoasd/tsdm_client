part of 'schema.dart';

/// Table for local stored broadcast messages, aka public messages.
///
/// This type of message is generated when receiving system broadcast messages.
// The list reads an account's messages newest first: the primary key {uid, pmid} no longer serves that order (schema
// 22, see `from21To22`).
@TableIndex(name: 'broadcast_message_uid_time', columns: {#uid, #timestamp})
@DataClassName('BroadcastMessageEntity')
class BroadcastMessage extends Table {
  /// Uid of the user who owns the notice.
  IntColumn get uid => integer()();

  /// Notice timestamp in seconds.
  IntColumn get timestamp => integer()();

  /// Notice body in plain text.
  TextColumn get data => text()();

  /// Notice id.
  IntColumn get pmid => integer()();

  /// User already read this message or not.
  BoolColumn get alreadyRead => boolean().nullable().withDefault(const Constant(true))();

  /// Told apart by the message id (schema 22): the time only tells the minute (the page and the forum's app API both
  /// print it so), and two messages of the same minute overwrote each other under `{uid, timestamp}`.
  @override
  Set<Column<Object>> get primaryKey => {uid, pmid};
}
