/// The answers of the editor of the forum's music index plugin (`bgmmusic` 1.7.0, `bgmmusic:mod`): the editor's page
/// with its configuration, and the reads and writes of its `op`s.
///
/// Read as leniently as the plugin's other answers (`bgmmusic.dart`, and the Bangumi index's editor in
/// `lib/features/bgmindex/models/bgmindex.dart`, which these classes follow name for name): a missing or mistyped key
/// has its default, numbers and texts are both taken, unknown keys are ignored, an element that cannot be read is left
/// out. Nothing here throws on a strange answer.
///
/// Thread titles and board names come HTML-escaped as the forum stores them (`&amp;`); they are decoded once here
/// ([bgmIndexUnescape]). The names of releases and artists are not escaped and stay as they come.
library;

import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';

List<Object?> _list(Object? value) => value is List ? value : const <Object?>[];

/// The tabs of the editor's list (`BgmMusicModRepository.list`), by the plugin's names (`bgmmusic_manage::rows`),
/// which are sent as they are: a name the plugin does not know gives the unmatched tab. [BgmMusicModList.counts] uses
/// the same names, but has no `doubt`.
enum BgmMusicTab {
  /// No match found (status 3).
  unmatched,

  /// Automatic matches nobody confirmed that the plugin doubts (待确认; status 1, unchecked, with reasons: a score near
  /// the threshold, or three or more releases linked).
  doubt,

  /// Waiting for the plugin's matching (排队中; status 0).
  pending,

  /// Matched, automatically or by an editor (statuses 1 and 2).
  matched,

  /// Left out of the index: skipped automatically as "not a release" (status 4) or excluded by an editor (status 5).
  /// [BgmMusicModRow.status] tells which.
  excluded,
}

/// A music board the member may edit: its id and name.
final class BgmMusicForum {
  /// Constructor.
  const BgmMusicForum({required this.fid, required this.name});

  /// The board of the answer [json] (`{fid, name}`), null without a board id.
  static BgmMusicForum? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final fid = formPostInt(map['fid']);
    return fid == 0 ? null : BgmMusicForum(fid: fid, name: bgmIndexUnescape(formPostText(map['name'])));
  }

  /// The board's id.
  final int fid;

  /// The board's name, its HTML entities decoded; empty when the answer had none.
  final String name;
}

/// A source the editor's search can ask (`sources` of the configuration): `bgm`, `local`, `mb`, `mora`…
final class BgmMusicSource {
  /// Constructor.
  const BgmMusicSource({required this.key, required this.label});

  /// What `op=search` takes as `src`.
  final String key;

  /// Its name as the plugin words it (Simplified Chinese or the site's own name), to be shown through the member's
  /// script setting.
  final String label;
}

/// A group of search sources, as the web page's select groups them (`Bangumi`, `资料库`, `商店`).
final class BgmMusicSourceGroup {
  /// Constructor.
  const BgmMusicSourceGroup({required this.label, required this.sources});

  /// The group's name, the plugin's wording.
  final String label;

  /// Its sources, in the plugin's order.
  final List<BgmMusicSource> sources;
}

/// The source groups of the configuration's `sources` (`{group: {src: label}}`), in the order sent; a group that is
/// no object, or has no source, is left out.
List<BgmMusicSourceGroup> _sourceGroups(Object? value) {
  if (value is! Map) {
    return const [];
  }
  return [
    for (final MapEntry(key: group, value: list) in value.entries)
      if (list is Map)
        if ([
              for (final MapEntry(:key, :value) in list.entries)
                if ('$key'.isNotEmpty && (value is String || value is num))
                  BgmMusicSource(key: '$key', label: formPostText(value)),
            ]
            case final sources when sources.isNotEmpty)
          BgmMusicSourceGroup(label: '$group', sources: sources),
  ];
}

/// The editor's configuration (`data-conf` of the editor's page, `bgmmusic:mod` without `op`).
final class BgmMusicEditorConf {
  /// Constructor.
  const BgmMusicEditorConf({
    required this.formHash,
    this.forums = const [],
    this.fid = 0,
    this.tid = 0,
    this.sid = 0,
    this.tab = '',
    this.admin = false,
    this.sources = const [],
    this.hints = const {},
    this.idBase = defaultIdBase,
  });

  /// The configuration of the answer [json], null when it is no object or has no form hash (no `op` could be sent).
  static BgmMusicEditorConf? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final hash = formPostText(json['hash']);
    if (hash.isEmpty) {
      return null;
    }
    final idBase = formPostInt(json['idBase']);
    return BgmMusicEditorConf(
      formHash: hash,
      forums: [for (final e in _list(json['forums'])) ?BgmMusicForum.fromJson(e)],
      fid: formPostInt(json['fid']),
      tid: formPostInt(json['tid']),
      sid: formPostInt(json['sid']),
      tab: formPostText(json['tab']),
      admin: formPostFlag(json['admin']),
      sources: _sourceGroups(json['sources']),
      hints: bgmIndexTextMap(json['hints']),
      idBase: idBase > 0 ? idBase : defaultIdBase,
    );
  }

  /// `bgmmusic_ext::ID_BASE` of 1.7.0, for a configuration that does not tell.
  static const defaultIdBase = 3000000000;

  /// The music boards the member may edit.
  final List<BgmMusicForum> forums;

  /// The board the page was opened for, 0 for all.
  final int fid;

  /// The thread the page was opened for, 0 for none.
  final int tid;

  /// The release the page was opened for, 0 for none.
  final int sid;

  /// The tab the page was opened on.
  final String tab;

  /// The form hash every `op` is sent with. A secret of the session: never logged.
  final String formHash;

  /// Whether the member is a site administrator: sees everyone's log and may undo anyone's operations. (A super
  /// moderator edits every board too, but is no administrator here.)
  final bool admin;

  /// The sources of the search, in their groups, in the plugin's order. Empty when the page sent none: the search
  /// then goes without a choice (the plugin's default source is `bgm`).
  final List<BgmMusicSourceGroup> sources;

  /// A hint for some sources, by source key (how to word a search there), the plugin's wording.
  final Map<String, String> hints;

  /// Release ids below it are Bangumi subject ids; ids from it up are releases the plugin imported from another site
  /// or that an editor typed in.
  final int idBase;

  /// Whether release [sid] is a Bangumi subject (and has a page there).
  bool isBangumi(int sid) => sid > 0 && sid < idBase;

  /// The label of source [key], [key] itself when the configuration does not list it.
  String sourceLabel(String key) {
    for (final group in sources) {
      for (final source in group.sources) {
        if (source.key == key) {
          return source.label;
        }
      }
    }
    return key;
  }

  @override
  String toString() => 'BgmMusicEditorConf(forums: ${forums.length}, admin: $admin, sources: ${sources.length})';
}

/// A release as the editor lists it (`bgmmusic_search::item`): a link of a thread, a candidate, a search result, a
/// related release.
///
/// Known by its id ([sid]) when it is a Bangumi subject or already in the index, or **only by its page** ([url],
/// [sid] 0) when it is a result of an outside source: such a release gets its id when it is saved
/// (`BgmMusicModRepository.assign` and `move` take it as a url and import it).
final class BgmMusicItem {
  /// Constructor.
  const BgmMusicItem({
    this.sid = 0,
    this.url = '',
    this.link = '',
    this.name = '',
    this.cn = '',
    this.artist = '',
    this.date = '',
    this.image = '',
    this.platform = '',
    this.summary = '',
    this.score,
  });

  /// The release of the answer [json], null when it has neither an id nor a page to import: nothing could be done
  /// with it (the web page refuses to save such a pick).
  static BgmMusicItem? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final sid = formPostInt(map['sid']);
    final url = formPostText(map['url']).trim();
    if (sid <= 0 && url.isEmpty) {
      return null;
    }
    return BgmMusicItem(
      sid: sid > 0 ? sid : 0,
      url: url,
      link: formPostText(map['link']).trim(),
      name: formPostText(map['name']),
      cn: formPostText(map['cn']),
      artist: formPostText(map['artist']),
      date: formPostText(map['date']),
      image: formPostText(map['img']),
      platform: formPostText(map['pf']),
      summary: formPostText(map['sum']),
      score: map['score'] is num || map['score'] is String ? formPostDouble(map['score']) : null,
    );
  }

  /// The release id (a Bangumi subject id, or one of the plugin's own from `idBase` up); 0 for a result that is not
  /// in the index yet. Reaches ten digits.
  final int sid;

  /// The page the release is imported from when it is saved; empty when [sid] is set.
  final String url;

  /// The page to open for a look, as sent; see [openLink].
  final String link;

  /// The name (the one an editor set, for a release of the index).
  final String name;

  /// The Chinese name, empty when none.
  final String cn;

  /// The artists as one text, empty when unknown.
  final String artist;

  /// The release date (`YYYY-MM-DD`, or a year), empty when unknown.
  final String date;

  /// The cover, empty when none.
  final String image;

  /// "Source · details" in the plugin's words (`pf`): `Bangumi · 专辑`, `mora · Hi-Res 24bit/96kHz · 12 首`; for a
  /// related release the detail is its relation (`Bangumi · 片头曲`).
  final String platform;

  /// The start of the summary (`sum`), for releases read from the index; empty elsewhere.
  final String summary;

  /// How well it matches the thread (`score`, 0 to 1) for a candidate, null where the list has no score.
  final double? score;

  /// Whether the release has an id: it can be sent in `sids`, and `related` can be asked of it.
  bool get hasId => sid != 0;

  /// What tells a picked release from another, as the web page's `key(it)`: its id, or its page when it has none.
  String get key => hasId ? 's$sid' : 'u$url';

  /// [link] when it is an http(s) address, else empty: the plugin's value is only ever opened as a web page.
  String get openLink => _httpUrl.hasMatch(link) ? link : '';

  /// The name to show first: the Chinese one when there is one (the web page's `title(it)`).
  String get title => cn.isNotEmpty ? cn : name;
}

final _httpUrl = RegExp('^https?://', caseSensitive: false);

List<BgmMusicItem> _items(Object? value) => [for (final e in _list(value)) ?BgmMusicItem.fromJson(e)];

/// The picked releases [items] as `assign` and `move` take them: the ids of those that have one, the pages of the
/// others, each once and in order (the web page's `saveWith`).
({List<int> sids, List<String> urls}) bgmMusicTargets(Iterable<BgmMusicItem> items) {
  final sids = <int>[];
  final urls = <String>[];
  for (final item in items) {
    if (item.hasId) {
      if (!sids.contains(item.sid)) {
        sids.add(item.sid);
      }
    } else if (!urls.contains(item.url)) {
      urls.add(item.url);
    }
  }
  return (sids: sids, urls: urls);
}

/// A thread of a tab of the editor (`op=list`).
final class BgmMusicModRow {
  /// Constructor.
  const BgmMusicModRow({
    required this.tid,
    this.fid = 0,
    this.forum = '',
    this.subject = '',
    this.author = '',
    this.date = '',
    this.status = 0,
    this.score = 0,
    this.title = '',
    this.artist = '',
    this.doubts = const [],
    this.links = const [],
    this.best,
    this.candidates = 0,
  });

  /// The row of the answer [json], null without a thread id.
  static BgmMusicModRow? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final tid = formPostInt(map['tid']);
    if (tid == 0) {
      return null;
    }
    return BgmMusicModRow(
      tid: tid,
      fid: formPostInt(map['fid']),
      forum: bgmIndexUnescape(formPostText(map['forum'])),
      subject: bgmIndexUnescape(formPostText(map['subject'])),
      author: formPostText(map['author']),
      date: formPostText(map['date']),
      status: formPostInt(map['status']),
      score: formPostDouble(map['score']),
      title: formPostText(map['title']),
      artist: formPostText(map['artist']),
      doubts: formPostTextList(map['doubts']),
      links: _items(map['links']),
      best: BgmMusicItem.fromJson(map['best']),
      candidates: formPostInt(map['ncand']),
    );
  }

  /// The plugin's status of a thread it skipped by itself as "not a release" (`自动跳过`): on the excluded tab such a
  /// row is matched again (`rematch`), where one an editor excluded ([statusExcluded]) is put back in the queue.
  static const statusSkipped = 4;

  /// The plugin's status of a thread an editor excluded.
  static const statusExcluded = 5;

  /// The thread.
  final int tid;

  /// Its board.
  final int fid;

  /// Its board's name, HTML entities decoded.
  final String forum;

  /// Its title, HTML entities decoded.
  final String subject;

  /// Its author's name.
  final String author;

  /// When it was posted, in the forum's own date format.
  final String date;

  /// The plugin's status of the thread: 0 waiting for the matching, 1 matched automatically, 2 matched by an editor,
  /// 3 no match found, 4 skipped automatically ([statusSkipped]), 5 excluded by an editor ([statusExcluded]). Kept as
  /// the number, since a later plugin may add values. Not the Bangumi index's numbers (there 4 is excluded).
  final int status;

  /// The score of the match, 0 to 1.
  final double score;

  /// The release title the plugin read from the thread's title, empty when none.
  final String title;

  /// The artist the plugin read from the thread's title, empty when none.
  final String artist;

  /// Why the plugin doubts an automatic match, as its own Simplified Chinese sentences (`分数接近门槛`,
  /// `关联了 3 个发行`), to be shown as they are. Filled on the doubt tab only.
  final List<String> doubts;

  /// The releases the thread is linked to.
  final List<BgmMusicItem> links;

  /// The best candidate (with its [BgmMusicItem.score]), null when none is worth offering.
  final BgmMusicItem? best;

  /// How many candidates the plugin has (`ncand`).
  final int candidates;

  /// What to search with for this thread: the parsed title and artist (the web page's `[title, artist].join(' ')`).
  String get query => [title, artist].where((e) => e.isNotEmpty).join(' ');
}

/// A page of a tab of the editor (`op=list`).
final class BgmMusicModList {
  /// Constructor.
  const BgmMusicModList({this.total = 0, this.perPage = 30, this.rows = const [], this.counts = const {}});

  /// The page of the answer [json].
  factory BgmMusicModList.fromJson(Map<String, dynamic> json) => BgmMusicModList(
    total: formPostInt(json['total']),
    perPage: formPostInt(json['perpage']) > 0 ? formPostInt(json['perpage']) : 30,
    rows: [for (final e in _list(json['rows'])) ?BgmMusicModRow.fromJson(e)],
    counts: {
      for (final MapEntry(:key, :value) in tsdmAppMap(json['counts']).entries) key: formPostInt(value),
    },
  );

  /// The threads of the tab.
  final int total;

  /// The threads of a page.
  final int perPage;

  /// The threads of this page, newest first.
  final List<BgmMusicModRow> rows;

  /// The threads of each state, by the plugin's names (`unmatched`, `pending`, `matched`, `excluded`), which are the
  /// names of those tabs ([BgmMusicTab]). There is no `doubt` count: the doubtful matches are judged one by one, so
  /// their number is the [total] of an answer of the doubt tab only (the web page does the same).
  final Map<String, int> counts;
}

/// A thread or a release an operation of the log changed.
final class BgmMusicLogItem {
  /// Constructor.
  const BgmMusicLogItem({
    this.tid = 0,
    this.subject = '',
    this.sid = 0,
    this.releaseName = '',
    this.from = '',
    this.to = '',
  });

  /// The item of the answer [json], null when it is no object.
  static BgmMusicLogItem? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    return BgmMusicLogItem(
      tid: formPostInt(json['tid']),
      subject: bgmIndexUnescape(formPostText(json['subject'])),
      sid: formPostInt(json['sid']),
      releaseName: formPostText(json['sname']),
      from: formPostText(json['from']),
      to: formPostText(json['to']),
    );
  }

  /// The thread, 0 for a change of a release (`override`, `manual`).
  final int tid;

  /// Its title, HTML entities decoded; empty when the thread is gone.
  final String subject;

  /// The release changed (`override`, `manual`) or moved from (`move`), 0 for none.
  final int sid;

  /// The release's name (`sname`), empty when there is none or the index no longer has it.
  final String releaseName;

  /// The state before, in the plugin's words (`未匹配`, `人工：示例单曲`); empty for a change of a release.
  final String from;

  /// The state after, in the plugin's words.
  final String to;

  /// Whether the item is a change of a release, not of a thread (the web page then shows the release's name).
  bool get ofRelease => sid != 0 && tid == 0;
}

/// An operation of the log (`op=log`).
final class BgmMusicLogEntry {
  /// Constructor.
  const BgmMusicLogEntry({
    required this.batch,
    this.time = '',
    this.user = '',
    this.action = '',
    this.undone = false,
    this.items = const [],
  });

  /// The entry of the answer [json], null without a batch.
  static BgmMusicLogEntry? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final batch = formPostInt(map['batch']);
    if (batch == 0) {
      return null;
    }
    return BgmMusicLogEntry(
      batch: batch,
      time: formPostText(map['time']),
      user: formPostText(map['user']),
      action: formPostText(map['action']),
      undone: formPostFlag(map['undone']),
      items: [for (final e in _list(map['items'])) ?BgmMusicLogItem.fromJson(e)],
    );
  }

  /// The action of the admin panel's cleanup of threads recorded in a board that is no music board: only a site
  /// administrator may undo it.
  static const actionCleanup = 'cleanup';

  /// The batch: what `BgmMusicModRepository.undo` takes.
  final int batch;

  /// When, as the plugin writes it (`YYYY-MM-DD HH:MM`).
  final String time;

  /// Who.
  final String user;

  /// What: `assign` (also "take the best candidate" and a release typed in by hand and linked), `exclude`, `requeue`,
  /// `confirm`, `rematch`, `move`, `override`, `manual` (a hand-typed release edited), `cleanup`. Kept as the text: a
  /// later plugin may add actions.
  final String action;

  /// Whether all of it was undone. A batch undone in part is not: it can be undone again.
  final bool undone;

  /// What it changed.
  final List<BgmMusicLogItem> items;
}

/// A page of the log (`op=log`).
final class BgmMusicModLog {
  /// Constructor.
  const BgmMusicModLog({this.total = 0, this.perPage = 30, this.rows = const []});

  /// The page of the answer [json].
  factory BgmMusicModLog.fromJson(Map<String, dynamic> json) => BgmMusicModLog(
    total: formPostInt(json['total']),
    perPage: formPostInt(json['perpage']) > 0 ? formPostInt(json['perpage']) : 30,
    rows: [for (final e in _list(json['rows'])) ?BgmMusicLogEntry.fromJson(e)],
  );

  /// The operations (batches).
  final int total;

  /// The operations of a page.
  final int perPage;

  /// The operations of this page, newest first.
  final List<BgmMusicLogEntry> rows;
}

/// The first post of a thread, as the editor previews it.
final class BgmMusicThreadPreview {
  /// Constructor.
  const BgmMusicThreadPreview({
    this.tid = 0,
    this.subject = '',
    this.author = '',
    this.date = '',
    this.replies = 0,
    this.views = 0,
    this.image = '',
    this.text = '',
  });

  /// The preview of the answer [json] (an empty one when it is no object: the plugin sends null for a thread that is
  /// gone).
  factory BgmMusicThreadPreview.fromJson(Object? json) {
    final map = tsdmAppMap(json);
    return BgmMusicThreadPreview(
      tid: formPostInt(map['tid']),
      subject: bgmIndexUnescape(formPostText(map['subject'])),
      author: formPostText(map['author']),
      date: formPostText(map['date']),
      replies: formPostInt(map['replies']),
      views: formPostInt(map['views']),
      image: formPostText(map['img']),
      text: formPostText(map['text']),
    );
  }

  /// The thread.
  final int tid;

  /// Its title, HTML entities decoded.
  final String subject;

  /// Its author's name.
  final String author;

  /// When it was posted, in the forum's own date format.
  final String date;

  /// Its replies.
  final int replies;

  /// Its views.
  final int views;

  /// The first image of the post, empty when none (or when the editor may not read the thread).
  final String image;

  /// The start of the post as plain text (the plugin decoded it), without its hidden and paid parts.
  final String text;
}

/// The form of a release typed in by hand (`m[…]` of `op=manual`), with the values the plugin prefills
/// (`bgmmusic_manual::values`): from the thread's title for a new release, the stored ones for an existing one.
///
/// Every field is a text as the member types it; the plugin does the reading (`bgmmusic_ext::from_manual`). An edit
/// replaces the whole release, so all twelve are always sent ([toFields]).
final class BgmMusicManual {
  /// Constructor.
  const BgmMusicManual({
    this.name = '',
    this.nameCn = '',
    this.artists = '',
    this.date = '',
    this.media = '',
    this.kind = '',
    this.url = '',
    this.image = '',
    this.label = '',
    this.catno = '',
    this.tracks = '',
    this.summary = '',
  });

  /// The form of the answer [json]; an empty form when it is no object.
  factory BgmMusicManual.fromJson(Object? json) {
    final map = tsdmAppMap(json);
    return BgmMusicManual(
      name: formPostText(map['name']),
      nameCn: formPostText(map['name_cn']),
      artists: formPostText(map['artists']),
      date: formPostText(map['date']),
      media: formPostText(map['media']),
      kind: formPostText(map['kind']),
      url: formPostText(map['url']),
      image: formPostText(map['image']),
      label: formPostText(map['label']),
      catno: formPostText(map['catno']),
      tracks: formPostText(map['tracks']),
      summary: formPostText(map['summary']),
    );
  }

  /// The values `media` may have, in the web form's order; the first (empty) is "not given". Anything else is read
  /// as not given.
  static const medias = ['', 'CD', 'Digital', 'Vinyl', 'Cassette', 'DVD', 'Blu-ray'];

  /// The values `kind` may have: by the number of tracks (empty: a single up to six, else an album), a single, an
  /// album.
  static const kinds = ['', 'single', 'album'];

  /// The release's name (`name`): required, the plugin refuses a form without (`no_name`).
  final String name;

  /// Its Chinese name (`name_cn`).
  final String nameCn;

  /// Its artists (`artists`), separated by a comma, `、`, a semicolon, a line break or ` / `.
  final String artists;

  /// Its date (`date`): `2009-08-16`, `2009-08` or `2009`. Anything else is kept as typed but gives no date.
  final String date;

  /// Its medium (`media`), one of [medias].
  final String media;

  /// Its kind (`kind`), one of [kinds]. A form saved with "by the number of tracks" comes back as the kind the plugin
  /// then chose.
  final String kind;

  /// Where the data came from (`url`), shown as the release's link; kept only when it is an http(s) address.
  final String url;

  /// The cover's address (`image`); kept only when it is an http(s) address.
  final String image;

  /// The circle or label (`label`).
  final String label;

  /// The catalogue number (`catno`).
  final String catno;

  /// The tracks (`tracks`), one a line: `Title`, `Title | 4:12`, with `2-01 ` in front for the first track of a
  /// second disc.
  final String tracks;

  /// The summary (`summary`).
  final String summary;

  /// Whether the form may be sent: it has a name (the plugin trims it).
  bool get hasName => name.trim().isNotEmpty;

  /// The twelve fields by the plugin's names, as `op=manual` reads them under `m[…]`.
  Map<String, String> toFields() => {
    'name': name,
    'name_cn': nameCn,
    'artists': artists,
    'date': date,
    'media': media,
    'kind': kind,
    'url': url,
    'image': image,
    'label': label,
    'catno': catno,
    'tracks': tracks,
    'summary': summary,
  };
}

/// A thread as the editor matches it (`op=thread`).
final class BgmMusicModThread {
  /// Constructor.
  const BgmMusicModThread({
    required this.preview,
    this.links = const [],
    this.candidates = const [],
    this.title = '',
    this.artist = '',
    this.status,
    this.manual = const BgmMusicManual(),
    this.limited = false,
  });

  /// The thread of the answer [json].
  factory BgmMusicModThread.fromJson(Map<String, dynamic> json) => BgmMusicModThread(
    preview: BgmMusicThreadPreview.fromJson(json['preview']),
    links: _items(json['links']),
    candidates: _items(json['cands']),
    title: formPostText(json['title']),
    artist: formPostText(json['artist']),
    status: switch (json['status']) {
      final num n when n.isFinite => n.toInt(),
      final String s => int.tryParse(s.trim()),
      _ => null,
    },
    manual: BgmMusicManual.fromJson(json['manual']),
    limited: formPostFlag(json['limited']),
  );

  /// The first post.
  final BgmMusicThreadPreview preview;

  /// The releases the thread is linked to.
  final List<BgmMusicItem> links;

  /// The candidates, best first, with their [BgmMusicItem.score].
  final List<BgmMusicItem> candidates;

  /// The release title the plugin read from the thread's title.
  final String title;

  /// The artist the plugin read from the thread's title.
  final String artist;

  /// The plugin's status of the thread ([BgmMusicModRow.status]), null when it has no record of it yet.
  final int? status;

  /// The hand-typed release form as the plugin prefills it for this thread: its name, artists and date from the
  /// title, the medium `CD`.
  final BgmMusicManual manual;

  /// Whether Bangumi limited the plugin's requests: some candidates may come without their cover and names.
  final bool limited;

  /// What to search with for this thread (the web page's `[title, artist].join(' ')`).
  String get query => [title, artist].where((e) => e.isNotEmpty).join(' ');
}

/// Releases found (`op=search`) or related to a release (`op=related`).
final class BgmMusicItems {
  /// Constructor.
  const BgmMusicItems({this.items = const [], this.limited = false, this.cached = false});

  /// The releases of the answer [json].
  factory BgmMusicItems.fromJson(Map<String, dynamic> json) => BgmMusicItems(
    items: _items(json['items']),
    limited: formPostFlag(json['limited']),
    cached: formPostFlag(json['cached']),
  );

  /// The releases, in the source's order.
  final List<BgmMusicItem> items;

  /// Whether an outside site limited the plugin's requests: the list may be incomplete; trying later may give more.
  final bool limited;

  /// Whether the plugin answered from what it kept of the same search (an hour).
  final bool cached;
}

/// A release as the editor edits it (`op=subject`).
final class BgmMusicModSubject {
  /// Constructor.
  const BgmMusicModSubject({
    this.item,
    this.source = '',
    this.auto = const {},
    this.override = const {},
    this.manual,
    this.threads = 0,
  });

  /// The release of the answer [json].
  factory BgmMusicModSubject.fromJson(Map<String, dynamic> json) => BgmMusicModSubject(
    item: BgmMusicItem.fromJson(json['item']),
    source: formPostText(json['src']),
    auto: bgmIndexTextMap(json['auto']),
    override: bgmIndexTextMap(json['override']),
    manual: json['manual'] is Map ? BgmMusicManual.fromJson(json['manual']) : null,
    threads: formPostInt(json['threads']),
  );

  /// The keys of [auto] and [override], and what `BgmMusicModRepository.override` may send: the original name, the
  /// Chinese name, the summary. (Not the Bangumi index's per-language keys.)
  static const overrideKeys = ['name', 'name_cn', 'summary'];

  /// The source of a release typed in by hand.
  static const sourceManual = 'manual';

  /// The release, null when the answer had none (the web page takes that as "no such release").
  final BgmMusicItem? item;

  /// Where the release came from (`src`): `bgm`, a store or database (`mb`, `mora`…), or [sourceManual].
  final String source;

  /// The names and summary as fetched ([overrideKeys]; the summary's first 300 characters): what shows when nothing
  /// is set, the form's placeholders.
  final Map<String, String> auto;

  /// What an editor set, by the same keys; a key that is absent is not set.
  final Map<String, String> override;

  /// The hand-typed form with the release's values when it was typed in by hand ([source] is [sourceManual]), else
  /// null. Such a release is edited with `BgmMusicModRepository.manualEdit` and cannot be fetched again.
  final BgmMusicManual? manual;

  /// The threads of the music boards linked to it.
  final int threads;
}

/// A thread of the same title and artist that is not matched yet, which a save offers to match the same way
/// (`same`).
final class BgmMusicSameThread {
  /// Constructor.
  const BgmMusicSameThread({required this.tid, this.subject = ''});

  /// The thread of the answer [json]: the plugin sends `{tid, subject}` (`bgmmusic_manage::samename`); a bare thread
  /// id is read too. Null without a thread id.
  static BgmMusicSameThread? fromJson(Object? json) {
    if (json is Map<String, dynamic>) {
      final tid = formPostInt(json['tid']);
      return tid == 0 ? null : BgmMusicSameThread(tid: tid, subject: bgmIndexUnescape(formPostText(json['subject'])));
    }
    final tid = formPostInt(json);
    return tid == 0 ? null : BgmMusicSameThread(tid: tid);
  }

  /// The thread.
  final int tid;

  /// Its title, HTML entities decoded; empty when the plugin gave none.
  final String subject;
}

/// What a write of the editor did: the [batch] to undo it, and what each write tells besides.
final class BgmMusicWriteResult {
  /// Constructor.
  const BgmMusicWriteResult({
    this.batch = 0,
    this.count = 0,
    this.sids = const [],
    this.sid = 0,
    this.same = const [],
    this.partial = false,
    this.score,
    this.limited = false,
    this.ok,
  });

  /// The result of the answer [json].
  factory BgmMusicWriteResult.fromJson(Map<String, dynamic> json) => BgmMusicWriteResult(
    batch: formPostInt(json['batch']),
    count: formPostInt(json['n']),
    sids: bgmIndexIntList(json['sids']),
    sid: formPostInt(json['sid']),
    same: [for (final e in _list(json['same'])) ?BgmMusicSameThread.fromJson(e)],
    partial: formPostFlag(json['partial']),
    score: json['score'] is num || json['score'] is String ? formPostDouble(json['score']) : null,
    limited: formPostFlag(json['limited']),
    ok: json.containsKey('ok') ? formPostFlag(json['ok']) : null,
  );

  /// The batch of the operation, for `BgmMusicModRepository.undo`; 0 when the answer had none (`refresh`).
  final int batch;

  /// The threads changed (`n`) where the answer tells; only the threads the member may edit are counted. `rematch`
  /// tells none.
  final int count;

  /// The releases the threads were linked to (`assign`, a new hand-typed release, `rematch`): the ids as the index
  /// has them now, those of the pages just imported among them. What the "same title" step sends on.
  final List<int> sids;

  /// The hand-typed release created or edited (`manual`), 0 elsewhere.
  final int sid;

  /// The threads of the same title and artist not matched yet (`assign`, a new hand-typed release): offered only
  /// when one thread was linked, empty otherwise.
  final List<BgmMusicSameThread> same;

  /// Whether fewer releases were linked than given (`assign`: one was not found, its page could not be read, or the
  /// same release was given twice); the threads were linked to the others ([sids]).
  final bool partial;

  /// The score of the new match (`rematch`), null when none.
  final double? score;

  /// Whether an outside site limited the plugin's requests (`rematch`, `refresh`): some data will come later.
  final bool limited;

  /// The plugin's `ok` (`override`, `refresh`); null when the answer has none.
  final bool? ok;
}

/// What undoing an operation did (`op=undo`).
final class BgmMusicUndoResult {
  /// Constructor.
  const BgmMusicUndoResult({this.count = 0, this.skipped = 0, this.left = 0});

  /// The result of the answer [json]. The plugin sends `skip` as a number; a list is read as its length.
  factory BgmMusicUndoResult.fromJson(Map<String, dynamic> json) => BgmMusicUndoResult(
    count: formPostInt(json['n']),
    skipped: json['skip'] is List ? (json['skip'] as List).length : formPostInt(json['skip']),
    left: formPostInt(json['left']) > 0 ? formPostInt(json['left']) : 0,
  );

  /// The log rows restored (one per thread, or per release for a change of a release).
  final int count;

  /// The log rows left as they are: changed again since, or not the member's own to undo.
  final int skipped;

  /// The log rows not reached yet: the plugin works some twenty seconds a call. While it is above 0 the same batch
  /// is to be undone again (the web page keeps its undo button).
  final int left;
}
