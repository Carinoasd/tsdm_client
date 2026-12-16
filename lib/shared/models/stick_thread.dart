part of 'models.dart';

/// Pinned thread.
@MappableClass()
class StickThread extends NormalThread with StickThreadMappable {
  /// Constructor.
  const StickThread({
    required super.title,
    required super.url,
    required super.threadID,
    required super.author,
    required super.publishDate,
    required super.latestReplyAuthor,
    required super.latestReplyTime,
    required super.iconUrl,
    required super.threadType,
    required super.replyCount,
    required super.viewCount,
    required super.price,
    required super.privilege,
    required super.css,
    required super.stateSet,
    required super.isRecentThread,
    super.preview,
    super.bounty,
    super.bountySolved,
  });

  /// Build a [StickThread] from a sticky row [t] (`displayorder` > 0) of a structured forum page answer of the forum's
  /// app API, as [NormalThread.fromApi] builds it.
  factory StickThread.fromApi(
    Map<String, dynamic> t, {
    required int fid,
    required int typePrefix,
    num timeOffset = 8,
  }) => StickThread._of(NormalThread.fromApi(t, fid: fid, typePrefix: typePrefix, timeOffset: timeOffset));

  /// The normal thread [t] as a sticky one.
  ///
  /// Copies every field of [t]: a field left out here is lost on the pinned threads alone, while the other threads of
  /// the same list still show it, as the reward state (#516) was at first.
  StickThread._of(NormalThread t)
    : this(
        title: t.title,
        url: t.url,
        threadID: t.threadID,
        author: t.author,
        publishDate: t.publishDate,
        latestReplyAuthor: t.latestReplyAuthor,
        latestReplyTime: t.latestReplyTime,
        iconUrl: t.iconUrl,
        threadType: t.threadType,
        replyCount: t.replyCount,
        viewCount: t.viewCount,
        price: t.price,
        privilege: t.privilege,
        css: t.css,
        stateSet: t.stateSet,
        isRecentThread: t.isRecentThread,
        preview: t.preview,
        bounty: t.bounty,
        bountySolved: t.bountySolved,
      );

  /// Build a [StickThread] from [threadElement] <tbody id="stickthread_xxx">.
  ///
  /// As same as building a normal thread.
  static StickThread? fromTBody(uh.Element threadElement) {
    final t = NormalThread.fromTBody(threadElement);
    if (t == null) {
      return null;
    }
    return StickThread._of(t);
  }
}
