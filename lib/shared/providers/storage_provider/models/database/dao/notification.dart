part of 'dao.dart';

const _noticeFetchMaxCountLimit = 500;

/// DAO for all notification related tables.
@DriftAccessor(tables: [Notice, PersonalMessage, BroadcastMessage])
final class NotificationDao extends DatabaseAccessor<AppDatabase> with _$NotificationDaoMixin {
  /// Constructor.
  NotificationDao(super.attachedDatabase);

  /// Select notice for user [uid] since [timestamp].
  ///
  /// [timestamp] is in seconds.
  Future<List<NoticeEntity>> selectNoticeSince({required int uid, required int timestamp}) async {
    return (select(notice)
          ..where((e) => e.uid.equals(uid) & e.timestamp.isBiggerOrEqualValue(timestamp))
          ..orderBy([(e) => OrderingTerm(expression: e.timestamp, mode: OrderingMode.desc)])
          ..limit(_noticeFetchMaxCountLimit))
        .get();
  }

  /// Select personal messages for user [uid] since [timestamp].
  ///
  /// [timestamp] is in seconds.
  Future<List<PersonalMessageEntity>> selectPersonalMessageSince({required int uid, required int timestamp}) async {
    return (select(personalMessage)
          ..where((e) => e.uid.equals(uid) & e.timestamp.isBiggerOrEqualValue(timestamp))
          ..orderBy([(e) => OrderingTerm(expression: e.timestamp, mode: OrderingMode.desc)])
          ..limit(_noticeFetchMaxCountLimit))
        .get();
  }

  /// Select broadcast messages for user [uid] since [timestamp].
  ///
  /// [timestamp] is in seconds.
  Future<List<BroadcastMessageEntity>> selectBroadcastMessageSince({required int uid, required int timestamp}) async {
    return (select(broadcastMessage)
          ..where((e) => e.uid.equals(uid) & e.timestamp.isBiggerOrEqualValue(timestamp))
          ..orderBy([(e) => OrderingTerm(expression: e.timestamp, mode: OrderingMode.desc)])
          ..limit(_noticeFetchMaxCountLimit))
        .get();
  }

  /// What the unread counts of user [uid] are made of, without reading the bodies: the author of every unread notice,
  /// the peer of every unread conversation and the number of unread broadcast messages. A notice or a broadcast
  /// message without a read state counts as unread, as everywhere else.
  Future<({List<int?> noticeAuthors, List<int> personalMessagePeers, int broadcastMessages})> unreadOf(int uid) async {
    // The same window as the lists the unread badge is counted from ([selectNoticeSince] and the others): the newest
    // rows of each table, at most [_noticeFetchMaxCountLimit], so both counts agree.
    final noticeAuthors =
        await (selectOnly(notice)
              ..addColumns([notice.authorId, notice.alreadyRead])
              ..where(notice.uid.equals(uid))
              ..orderBy([OrderingTerm(expression: notice.timestamp, mode: OrderingMode.desc)])
              ..limit(_noticeFetchMaxCountLimit))
            .map((row) => (read: row.read(notice.alreadyRead) ?? false, author: row.read(notice.authorId)))
            .get();
    final peers =
        await (selectOnly(personalMessage)
              ..addColumns([personalMessage.peerUid, personalMessage.alreadyRead])
              ..where(personalMessage.uid.equals(uid))
              ..orderBy([OrderingTerm(expression: personalMessage.timestamp, mode: OrderingMode.desc)])
              ..limit(_noticeFetchMaxCountLimit))
            .map((row) => row.read(personalMessage.alreadyRead)! ? null : row.read(personalMessage.peerUid))
            .get();
    final broadcasts =
        await (selectOnly(broadcastMessage)
              ..addColumns([broadcastMessage.alreadyRead])
              ..where(broadcastMessage.uid.equals(uid))
              ..orderBy([OrderingTerm(expression: broadcastMessage.timestamp, mode: OrderingMode.desc)])
              ..limit(_noticeFetchMaxCountLimit))
            .map((row) => row.read(broadcastMessage.alreadyRead) ?? false)
            .get();
    return (
      noticeAuthors: [
        for (final e in noticeAuthors)
          if (!e.read) e.author,
      ],
      personalMessagePeers: [for (final p in peers) ?p],
      broadcastMessages: broadcasts.where((read) => !read).length,
    );
  }

  /// Insert notice [message] into table [notice], or replace the stored copy unless that one is newer.
  ///
  /// A notice keeps its nid when Discuz merges a later reply into it and bumps its time. A response that was sent
  /// earlier and arrives later (two syncs at once, see `StorageProvider.exclusively`) carries the older copy: the
  /// condition keeps the newer row whatever order the writes land in.
  Future<int> insertNotice(NoticeCompanion message) async {
    return transaction(() async {
      final n = await _withRevisionMetadata(message);
      return into(notice).insert(n, onConflict: _newerOrSameNotice(n));
    });
  }

  /// Resolve the author metadata (`ignoreType`, `authorId`) and the metadata of the forum's app API (`author`,
  /// `fromId`, `fromIdType`) of [message] before it replaces a stored copy.
  ///
  /// A copy carrying the author metadata is stored as is. A copy without metadata (layout change, parse failure) keeps
  /// the stored metadata only when it is the same revision (same time and same body); a merged notice that got a newer
  /// time or another body may come from another author, so its metadata becomes unknown (null) instead of inheriting
  /// the old author. The same for the metadata of the app API, which the notice page does not print: a copy read from
  /// the page (an older plugin, a fetch that fell back to the pages) keeps the stored `fromId`, `fromIdType` (and
  /// `author`) of the same revision.
  Future<NoticeCompanion> _withRevisionMetadata(NoticeCompanion message) async {
    bool has<T>(Value<T?> v) => v.present && v.value != null;
    final hasMetadata = has(message.authorId) || has(message.ignoreType);
    final hasApiMetadata = has(message.author) && has(message.fromId) && has(message.fromIdType);
    if (hasMetadata && hasApiMetadata) {
      return message;
    }
    final old = await (select(
      notice,
    )..where((e) => e.uid.equals(message.uid.value) & e.nid.equals(message.nid.value))).getSingleOrNull();
    final sameRevision = old != null && old.timestamp == message.timestamp.value && old.data == message.data.value;
    var result = message;
    if (!hasMetadata) {
      result = result.copyWith(
        ignoreType: Value(sameRevision ? old.ignoreType : null),
        authorId: Value(sameRevision ? old.authorId : null),
      );
    }
    if (!hasApiMetadata) {
      result = result.copyWith(
        author: Value(has(message.author) ? message.author.value : (sameRevision ? old.author : null)),
        fromId: Value(has(message.fromId) ? message.fromId.value : (sameRevision ? old.fromId : null)),
        fromIdType: Value(has(message.fromIdType) ? message.fromIdType.value : (sameRevision ? old.fromIdType : null)),
      );
    }
    return result;
  }

  /// Insert personal message [message] into table [personalMessage], or replace the stored conversation unless that
  /// one is newer. Same reason as [insertNotice]; the same minute with another last message still replaces.
  Future<int> insertPersonalMessage(PersonalMessageCompanion message) async {
    return into(personalMessage).insert(message, onConflict: _newerOrSamePersonalMessage(message));
  }

  DoUpdate<$NoticeTable, NoticeEntity> _newerOrSameNotice(NoticeCompanion message) => DoUpdate(
    (_) => message,
    where: (old) => old.timestamp.isSmallerOrEqualValue(message.timestamp.value),
  );

  DoUpdate<$PersonalMessageTable, PersonalMessageEntity> _newerOrSamePersonalMessage(
    PersonalMessageCompanion message,
  ) => DoUpdate((_) => message, where: (old) => old.timestamp.isSmallerOrEqualValue(message.timestamp.value));

  /// Insert notice [message] into table [notice].
  ///
  /// Note that broadcast message is only generated by server and no modify is
  /// intend to be on it, so that only "insert" operation is planned, no upsert.
  Future<int> insertBroadcastMessage(BroadcastMessageCompanion message) async {
    return into(broadcastMessage).insertOnConflictUpdate(message);
  }

  /// Insert different types of many notice in one function call.
  Future<void> insertManyNotice({
    List<NoticeCompanion> noticeList = const [],
    List<PersonalMessageCompanion> personalMessageList = const [],
    List<BroadcastMessageCompanion> broadcastMessageList = const [],
  }) async {
    return transaction(() async {
      for (final message in noticeList) {
        final n = await _withRevisionMetadata(message);
        await into(notice).insert(n, onConflict: _newerOrSameNotice(n));
      }
      for (final p in personalMessageList) {
        await into(personalMessage).insert(p, onConflict: _newerOrSamePersonalMessage(p));
      }
      for (final b in broadcastMessageList) {
        await into(broadcastMessage).insertOnConflictUpdate(b);
      }
    });
  }

  /// Delete all [notice] for user [uid].
  Future<int> deleteNoticeByUid(int uid) async {
    return (delete(notice)..where((e) => e.uid.equals(uid))).go();
  }

  /// Delete all [personalMessage] for user [uid].
  Future<int> deletePersonalMessageByUid(int uid) async {
    return (delete(personalMessage)..where((e) => e.uid.equals(uid))).go();
  }

  /// Delete all [broadcastMessage] for user [uid].
  Future<int> deleteBroadcastMessageByUid(int uid) async {
    return (delete(broadcastMessage)..where((e) => e.uid.equals(uid))).go();
  }

  /// Delete all [notice] for user [uid].
  Future<int> deleteNotice({required int uid, required int nid}) async {
    return (delete(notice)..where((e) => e.uid.equals(uid) & e.nid.equals(nid))).go();
  }

  /// Delete all [personalMessage] for user [uid].
  Future<int> deletePersonalMessage({required int uid, required int peerUid}) async {
    return (delete(personalMessage)..where((e) => e.uid.equals(uid) & e.peerUid.equals(peerUid))).go();
  }

  /// Delete all [broadcastMessage] for user [uid].
  Future<int> deleteBroadcastMessage({required int uid, required int pmid}) async {
    return (delete(broadcastMessage)..where((e) => e.uid.equals(uid) & e.pmid.equals(pmid))).go();
  }

  /// Mark a given notice as [read].
  Future<int> markNoticeAsRead({required int uid, required int nid, required bool read}) async {
    return (update(
      notice,
    )..where((e) => e.uid.equals(uid) & e.nid.equals(nid))).write(NoticeCompanion(alreadyRead: Value(read)));
  }

  /// Mark given personal message notice as [read].
  Future<int> markPersonalMessageAsRead({required int uid, required int peerUid, required bool read}) async {
    return (update(personalMessage)..where((e) => e.uid.equals(uid) & e.peerUid.equals(peerUid))).write(
      PersonalMessageCompanion(alreadyRead: Value(read)),
    );
  }

  /// Mark given broadcast message notice as [read].
  ///
  /// Told by its id: its time only tells the minute, two messages of the same minute share it.
  Future<int> markBroadcastMessageAsRead({required int uid, required int pmid, required bool read}) async {
    return (update(broadcastMessage)..where((e) => e.uid.equals(uid) & e.pmid.equals(pmid))).write(
      BroadcastMessageCompanion(alreadyRead: Value(read)),
    );
  }

  /// Mark all messages of [notificationType] as [alreadyRead].
  Future<void> markTypeAsRead({
    required NotificationType notificationType,
    required bool alreadyRead,
    required int uid,
  }) async {
    await transaction(() async {
      switch (notificationType) {
        case NotificationType.notice:
          await (update(
            notice,
          )..where((e) => e.uid.equals(uid))).write(NoticeCompanion(alreadyRead: Value(alreadyRead)));
        case NotificationType.personalMessage:
          await (update(
            personalMessage,
          )..where((e) => e.uid.equals(uid))).write(PersonalMessageCompanion(alreadyRead: Value(alreadyRead)));
        case NotificationType.broadcastMessage:
          await (update(
            broadcastMessage,
          )..where((e) => e.uid.equals(uid))).write(BroadcastMessageCompanion(alreadyRead: Value(alreadyRead)));
      }
    });
  }
}
