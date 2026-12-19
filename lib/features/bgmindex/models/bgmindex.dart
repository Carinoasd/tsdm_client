/// The answers of the forum's Bangumi index plugin (`bgmindex` 1.4.0): its read endpoint (`bgmindex:api`: the poster
/// wall of a forum, a subject's summaries) and its editor (`bgmindex:mod`: the editor's page with its configuration,
/// the reads and writes of the `op`s).
///
/// Everything here reads those answers leniently, as the forms plugin's models do: a missing or mistyped key has its
/// default, numbers and texts are both taken (a number may come as a text), unknown keys are ignored, and an answer
/// that is not a JSON object gives null. Nothing here throws on a strange answer.
///
/// PHP encodes an empty array as `[]` and an array whose keys are 0, 1, 2… as a list, so every "object keyed by id"
/// of the plugin ([bgmIndexEntries]) is read from a list too, by index.
library;

import 'dart:convert';

import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';

/// The entries of an answer [value] that is an object keyed by number (`forums`, `subjects`, `series`, `music`): its
/// keys as numbers (keys that are none left out), or a list's indexes (how PHP encodes keys 0, 1, 2…). Empty for
/// anything else.
Iterable<(int, Object?)> bgmIndexEntries(Object? value) sync* {
  if (value is Map) {
    for (final MapEntry(:key, :value) in value.entries) {
      final id = int.tryParse('$key'.trim());
      if (id != null) {
        yield (id, value);
      }
    }
  } else if (value is List) {
    for (var i = 0; i < value.length; i++) {
      yield (i, value[i]);
    }
  }
}

/// A list of numbers of an answer [value] (`sids`, `fids`): every number or text holding one, in order; zero and what
/// is no number left out.
List<int> bgmIndexIntList(Object? value) => value is List
    ? [
        for (final e in value)
          if (formPostInt(e) case final n when n != 0) n,
      ]
    : const [];

/// The texts of an answer [value] that is an object of texts (`summary`, `src`, `auto`, `override`): every value that
/// is a text or a number, by its key. A list (PHP's empty array) gives nothing.
Map<String, String> bgmIndexTextMap(Object? value) => value is Map
    ? {
        for (final MapEntry(:key, :value) in value.entries)
          if (value is String || value is num) '$key': formPostText(value),
      }
    : const {};

final _entity = RegExp('&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|amp|quot|lt|gt|apos|nbsp);');

/// [text] with the HTML entities of a title decoded. The forum keeps thread subjects, forum names and thread type
/// names escaped (`&amp;`, `&quot;`, `&lt;`, `&gt;`, `&#039;`) and the plugin sends them as stored (its own page
/// writes them into the page as text, so a title reads `A&amp;B` there): shown as they come, `Rock & Roll` read
/// `Rock &amp; Roll` in the app too. Only what the forum writes is decoded (and numeric entities); any other `&…;`
/// stays. Decoded once: `&amp;lt;` becomes `&lt;`, as the member typed it.
String bgmIndexUnescape(String text) {
  if (!text.contains('&')) {
    return text;
  }
  return text.replaceAllMapped(_entity, (m) {
    final name = m[1]!;
    switch (name) {
      case 'amp':
        return '&';
      case 'quot':
        return '"';
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'apos':
        return "'";
      case 'nbsp':
        return ' ';
    }
    final hex = name.startsWith('#x') || name.startsWith('#X');
    final code = int.tryParse(name.substring(hex ? 2 : 1), radix: hex ? 16 : 10);
    // Surrogates and what is beyond Unicode are no characters: left as written.
    if (code == null || code <= 0 || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff)) {
      return m[0]!;
    }
    return String.fromCharCode(code);
  });
}

/// [names] (the forum's own: forum names, thread type names) with their HTML entities decoded ([bgmIndexUnescape]).
Map<int, String> _unescapedNames(Map<int, String> names) => {
  for (final MapEntry(:key, :value) in names.entries) key: bgmIndexUnescape(value),
};

/// The names by id of an answer [value]: an object `{fid: name}`, or a list of `{fid, name}` objects (the editor's
/// configuration lists its forums so). As they came: a name the forum stores is escaped ([bgmIndexUnescape]).
Map<int, String> bgmIndexNames(Object? value) {
  if (value is List && value.every((e) => e is Map)) {
    return {
      for (final e in value)
        if (BgmIndexForum.fromJson(e) case final forum?) forum.fid: forum.name,
    };
  }
  return {
    for (final (id, name) in bgmIndexEntries(value))
      if (name is String || name is num) id: formPostText(name),
  };
}

/// The kind of a subject, from its platform `pf` ([bgmIndexKindOf]).
enum BgmIndexKind {
  /// A TV series (`TV`).
  tv,

  /// A web series (`WEB`).
  web,

  /// A film (`剧场版`).
  movie,

  /// An OVA or OAD.
  ova,

  /// Anything else (a special, a music video, an unknown platform).
  other,
}

/// The kind of a subject whose platform is [pf], as the plugin's web page (`static/app.js`) groups them. The platform
/// is Bangumi's, in Simplified Chinese; the comparison ignores the case and blanks around it.
BgmIndexKind bgmIndexKindOf(String pf) => switch (pf.trim().toUpperCase()) {
  'TV' => BgmIndexKind.tv,
  'WEB' => BgmIndexKind.web,
  '剧场版' => BgmIndexKind.movie,
  'OVA' || 'OAD' => BgmIndexKind.ova,
  _ => BgmIndexKind.other,
};

/// A forum of the index: its id and name.
final class BgmIndexForum {
  /// Constructor.
  const BgmIndexForum({required this.fid, required this.name});

  /// The forum of the answer [json] (`{fid, name}`), null without a forum id.
  static BgmIndexForum? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final fid = formPostInt(map['fid']);
    return fid == 0 ? null : BgmIndexForum(fid: fid, name: formPostText(map['name']));
  }

  /// The forum's id.
  final int fid;

  /// The forum's name, empty when the answer had none.
  final String name;
}

/// Who may edit the index of a forum (`edit`): the editor's page and the forums the member may edit.
final class BgmIndexEdit {
  /// Constructor.
  const BgmIndexEdit({required this.url, required this.fids});

  /// The rights of the answer [json], null when the member may edit nothing (`edit: null`).
  static BgmIndexEdit? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    return BgmIndexEdit(url: formPostText(json['url']), fids: bgmIndexIntList(json['fids']));
  }

  /// The editor's page, relative to the forum (`plugin.php?id=bgmindex:mod`). The app builds its own url of the
  /// editor; this is kept for completeness.
  final String url;

  /// The forums the member may edit.
  final List<int> fids;
}

/// What the plugin says of a forum: the fields of the answer of `do=list` that the probe (`typeid=-1`, no thread)
/// carries too.
final class BgmIndexForumInfo {
  /// Constructor.
  const BgmIndexForumInfo({required this.forum, this.forums = const {}, this.admin = false, this.edit});

  /// The information of the answer [json], null when it names no forum (no answer of the plugin's list).
  static BgmIndexForumInfo? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final forum = BgmIndexForum.fromJson(map['forum']);
    if (forum == null) {
      return null;
    }
    return BgmIndexForumInfo(
      forum: BgmIndexForum(fid: forum.fid, name: bgmIndexUnescape(forum.name)),
      forums: _unescapedNames(bgmIndexNames(map['forums'])),
      admin: formPostFlag(map['admin']),
      edit: BgmIndexEdit.fromJson(map['edit']),
    );
  }

  /// The forum asked: an indexed forum, or a parent forum or group of indexed forums.
  final BgmIndexForum forum;

  /// The indexed forums the answer covers, names by id (the subforums of a parent).
  final Map<int, String> forums;

  /// Whether the member may edit at least one of the forums of this answer (api.inc.php: `$editFids ? 1 : 0`), so a
  /// forum's own moderator has it too; the same as [canEdit]. Not the administrator flag: that is
  /// [BgmIndexEditorConf.admin].
  final bool admin;

  /// What the member may edit, null when nothing.
  final BgmIndexEdit? edit;

  /// Whether the member may edit the index of any forum here.
  bool get canEdit => edit?.fids.isNotEmpty ?? false;
}

/// A thread of the poster wall (an element of `threads`). The keys are the plugin's short ones.
final class BgmIndexThread {
  /// Constructor.
  const BgmIndexThread({
    required this.tid,
    this.fid = 0,
    this.typeId = 0,
    this.subject = '',
    this.author = '',
    this.dateline = 0,
    this.lastPost = 0,
    this.replies = 0,
    this.views = 0,
    this.price = 0,
    this.readPerm = 0,
    this.digest = 0,
    this.group = '',
    this.size = '',
    this.scope = '',
    this.resolution = '',
    this.sids = const [],
  });

  /// The thread of the answer [json], null without a thread id.
  static BgmIndexThread? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final tid = formPostInt(map['id']);
    if (tid == 0) {
      return null;
    }
    return BgmIndexThread(
      tid: tid,
      fid: formPostInt(map['f']),
      typeId: formPostInt(map['t']),
      subject: bgmIndexUnescape(formPostText(map['s'])),
      author: formPostText(map['a']),
      dateline: formPostInt(map['d']),
      lastPost: formPostInt(map['lp']),
      replies: formPostInt(map['r']),
      views: formPostInt(map['v']),
      price: formPostInt(map['p']),
      readPerm: formPostInt(map['rp']),
      digest: formPostInt(map['dg']),
      // Read from the title by the plugin, escaped as the title is.
      group: bgmIndexUnescape(formPostText(map['g'])),
      size: formPostText(map['sz']),
      scope: formPostText(map['sc']),
      resolution: formPostText(map['res']),
      sids: bgmIndexIntList(map['sids']),
    );
  }

  /// The thread's id (`id`).
  final int tid;

  /// Its forum (`f`).
  final int fid;

  /// Its thread type (`t`), 0 for none.
  final int typeId;

  /// Its title (`s`).
  final String subject;

  /// Its author's name (`a`).
  final String author;

  /// When it was posted, in seconds since the epoch (`d`).
  final int dateline;

  /// When it was last replied to, in seconds since the epoch (`lp`): the wall's default order.
  final int lastPost;

  /// Its replies (`r`).
  final int replies;

  /// Its views (`v`).
  final int views;

  /// Its price (`p`), 0 when free.
  final int price;

  /// The read permission it requires (`rp`), 0 for none.
  final int readPerm;

  /// Its digest level (`dg`), 0 for none.
  final int digest;

  /// The release group the title names (`g`), empty when none.
  final String group;

  /// The size the title names (`sz`), as written.
  final String size;

  /// The episodes the title names (`sc`, such as `TV 01-28 Fin`): a text, unlike a subject's score.
  final String scope;

  /// The resolution the title names (`res`).
  final String resolution;

  /// The subjects the thread is linked to (`sids`); empty for a thread not matched yet, which only an editor gets.
  final List<int> sids;
}

/// A subject (one season of a work) of the poster wall (a value of `subjects`): one poster.
final class BgmIndexSubject {
  /// Constructor.
  const BgmIndexSubject({
    required this.id,
    this.ja = '',
    this.cn = '',
    this.tw = '',
    this.hk = '',
    this.en = '',
    this.romaji = '',
    this.platform = '',
    this.date = '',
    this.dateEnd = '',
    this.episodes = 0,
    this.score = 0,
    this.rank = 0,
    this.nsfw = false,
    this.image = '',
    this.tags = const [],
    this.seriesId = 0,
  });

  /// The subject of the answer [json]; [key] is its key in `subjects`, taken when the object has no `id`. Null
  /// without an id.
  static BgmIndexSubject? fromJson(Object? json, {int key = 0}) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final id = formPostInt(json['id']) == 0 ? key : formPostInt(json['id']);
    if (id == 0) {
      return null;
    }
    return BgmIndexSubject(
      id: id,
      ja: formPostText(json['ja']),
      cn: formPostText(json['cn']),
      tw: formPostText(json['tw']),
      hk: formPostText(json['hk']),
      en: formPostText(json['en']),
      romaji: formPostText(json['ro']),
      platform: formPostText(json['pf']),
      date: formPostText(json['d']),
      dateEnd: formPostText(json['de']),
      episodes: formPostInt(json['eps']),
      score: formPostDouble(json['sc']),
      rank: formPostInt(json['rk']),
      nsfw: formPostFlag(json['nsfw']),
      image: formPostText(json['img']),
      tags: formPostTextList(json['gn']),
      seriesId: formPostInt(json['se']),
    );
  }

  /// The Bangumi subject id (`id`).
  final int id;

  /// The original (Japanese) name (`ja`).
  final String ja;

  /// The Simplified Chinese name (`cn`), empty when none.
  final String cn;

  /// The Traditional Chinese name of Taiwan (`tw`), empty when none.
  final String tw;

  /// The Traditional Chinese name of Hong Kong (`hk`), empty when none.
  final String hk;

  /// The English name (`en`), empty when none.
  final String en;

  /// The romanized name (`ro`), empty when none.
  final String romaji;

  /// Bangumi's platform (`pf`): `TV`, `WEB`, `剧场版`, `OVA`…; see [kind].
  final String platform;

  /// The first air date (`d`, `YYYY-MM-DD`), empty when unknown.
  final String date;

  /// The last air date (`de`), empty when unknown or still airing.
  final String dateEnd;

  /// The episodes (`eps`), 0 when unknown.
  final int episodes;

  /// Bangumi's score (`sc`, a number unlike a thread's `sc`), 0 when none.
  final double score;

  /// Bangumi's rank (`rk`), 0 when none.
  final int rank;

  /// Whether the subject is for adults (`nsfw`): its cover is hidden by default.
  final bool nsfw;

  /// The cover (`img`), an absolute url of Bangumi's image server; empty when none.
  final String image;

  /// Bangumi's tags (`gn`), unfiltered: the wall drops the region and format tags itself.
  final List<String> tags;

  /// The series it belongs to (`se`): a key of [BgmIndexWall.series], 0 when none.
  final int seriesId;

  /// The kind of the subject, from [platform].
  BgmIndexKind get kind => bgmIndexKindOf(platform);
}

/// A music album linked to a subject (an element of a value of `music`, `[rsid, relation, name, img, n]`), from the
/// forum's music index plugin.
final class BgmIndexMusic {
  /// Constructor.
  const BgmIndexMusic({required this.rsid, this.relation = '', this.name = '', this.image = '', this.count = 0});

  /// The album of the answer [json] (a list of five), null when it is no list or names no album.
  static BgmIndexMusic? fromJson(Object? json) {
    if (json is! List) {
      return null;
    }
    Object? at(int i) => i < json.length ? json[i] : null;
    final rsid = formPostInt(at(0));
    if (rsid == 0) {
      return null;
    }
    return BgmIndexMusic(
      rsid: rsid,
      relation: formPostText(at(1)),
      name: formPostText(at(2)),
      image: formPostText(at(3)),
      count: formPostInt(at(4)),
    );
  }

  /// The album's id in the music index: the page is `musicUrl#r=rsid`.
  final int rsid;

  /// How it relates to the subject (an opening, an ending, a soundtrack…).
  final String relation;

  /// Its name.
  final String name;

  /// Its cover, empty when none.
  final String image;

  /// How many threads of the music index's forums carry this album (`n`, `COUNT(DISTINCT tid)`).
  final int count;
}

/// The poster wall of a forum (`bgmindex:api`, `do=list`).
final class BgmIndexWall {
  /// Constructor.
  const BgmIndexWall({
    required this.info,
    this.version = 0,
    this.generated = 0,
    this.typeId = 0,
    this.types = const {},
    this.pending = 0,
    this.threads = const [],
    this.subjects = const {},
    this.series = const {},
    this.music,
    this.musicUrl = '',
    this.dataVersion = 0,
  });

  /// The wall of the answer [json], null when it is no wall (no object, no `forum`).
  static BgmIndexWall? fromJson(Object? json) {
    final info = BgmIndexForumInfo.fromJson(json);
    if (info == null) {
      return null;
    }
    final map = tsdmAppMap(json);
    final music = map['music'];
    return BgmIndexWall(
      info: info,
      version: formPostInt(map['v']),
      generated: formPostInt(map['gen']),
      typeId: formPostInt(map['typeid']),
      types: _unescapedNames(bgmIndexNames(map['types'])),
      pending: formPostInt(map['pending']),
      threads: [
        for (final e in map['threads'] is List ? map['threads'] as List : const <Object?>[])
          ?BgmIndexThread.fromJson(e),
      ],
      subjects: {
        for (final subject in [
          for (final (key, value) in bgmIndexEntries(map['subjects'])) ?BgmIndexSubject.fromJson(value, key: key),
        ])
          subject.id: subject,
      },
      series: {
        for (final (key, value) in bgmIndexEntries(map['series']))
          if (bgmIndexIntList(value) case final sids when sids.isNotEmpty) key: sids,
      },
      // The plugin sends null both without a music index and with one that has no album for these subjects (PHP's
      // empty array is falsy); an empty object or list does not come from 1.4.0 but is read as no album.
      music: music is Map || music is List
          ? {
              for (final (key, value) in bgmIndexEntries(music))
                key: [
                  for (final e in value is List ? value : const <Object?>[]) ?BgmIndexMusic.fromJson(e),
                ],
            }
          : null,
      musicUrl: formPostText(map['musicUrl']),
      dataVersion: formPostInt(map['ver']),
    );
  }

  /// The forum, its indexed forums and the member's rights.
  final BgmIndexForumInfo info;

  /// The version of the answer's format (`v`).
  final int version;

  /// When the plugin built the answer, in seconds since the epoch (`gen`).
  final int generated;

  /// The thread type asked (`typeid`), 0 for all.
  final int typeId;

  /// The thread types of the forum, names by id (`types`).
  final Map<int, String> types;

  /// Threads waiting to be matched (`pending`).
  final int pending;

  /// The threads, as the plugin ordered them.
  final List<BgmIndexThread> threads;

  /// The subjects the threads link to, by id.
  final Map<int, BgmIndexSubject> subjects;

  /// The members of each series, subject ids in order, by the series id ([BgmIndexSubject.seriesId]).
  final Map<int, List<int>> series;

  /// The albums of each subject, by subject id; null when there is no album to show (`music: null`). That says
  /// nothing of whether the forum has a music index: [musicUrl] does.
  final Map<int, List<BgmIndexMusic>>? music;

  /// The music index's page, relative to the forum (`plugin.php?id=bgmmusic`); an album is `musicUrl#r=rsid`. Not
  /// empty when the forum has a music index, even with no album ([music] null); empty without one, and also when the
  /// wall has no subject (the plugin does not look then).
  final String musicUrl;

  /// The version of the index's data (`ver`): it changes with every change of the index.
  final int dataVersion;
}

/// The wall of an answer's text [text], null when it is no JSON object or no wall. A top-level function, so that it runs in
/// another isolate for a large wall (`Isolate.run`).
BgmIndexWall? decodeBgmIndexWall(String text) {
  try {
    return BgmIndexWall.fromJson(jsonDecode(text));
  } on FormatException {
    return null;
  }
}

/// A subject's details (`bgmindex:api`, `do=subject`).
final class BgmIndexSubjectDetail {
  /// Constructor.
  const BgmIndexSubjectDetail({
    required this.id,
    this.summary = const {},
    this.aliases = const [],
    this.tags = const [],
    this.sources = const {},
  });

  /// The details of the answer [json], null when it is no object. The id is the one asked ([sid]) when the answer
  /// has none.
  static BgmIndexSubjectDetail? fromJson(Object? json, {int sid = 0}) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final id = formPostInt(json['id']);
    return BgmIndexSubjectDetail(
      id: id == 0 ? sid : id,
      summary: bgmIndexTextMap(json['summary']),
      aliases: formPostTextList(json['aliases']),
      tags: formPostTextList(json['tags']),
      sources: bgmIndexTextMap(json['src']),
    );
  }

  /// The subject's id.
  final int id;

  /// The summary by language (`cn`, `tw`, `en`…); a language without one is missing.
  final Map<String, String> summary;

  /// Other names.
  final List<String> aliases;

  /// Bangumi's tags.
  final List<String> tags;

  /// Where each summary came from, by language (`acg:115950`, `anilist:130003`).
  final Map<String, String> sources;
}

/// The editor's configuration (`data-conf` of the editor's page, `bgmindex:mod` without `op`).
final class BgmIndexEditorConf {
  /// Constructor.
  const BgmIndexEditorConf({
    required this.formHash,
    this.forums = const [],
    this.fid = 0,
    this.tid = 0,
    this.sid = 0,
    this.tab = '',
    this.admin = false,
  });

  /// The configuration of the answer [json], null when it is no object or has no form hash (no write could be sent).
  static BgmIndexEditorConf? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final hash = formPostText(json['hash']);
    if (hash.isEmpty) {
      return null;
    }
    return BgmIndexEditorConf(
      formHash: hash,
      forums: [
        for (final e in json['forums'] is List ? json['forums'] as List : const <Object?>[])
          if (BgmIndexForum.fromJson(e) case final forum?)
            BgmIndexForum(fid: forum.fid, name: bgmIndexUnescape(forum.name)),
      ],
      fid: formPostInt(json['fid']),
      tid: formPostInt(json['tid']),
      sid: formPostInt(json['sid']),
      tab: formPostText(json['tab']),
      admin: formPostFlag(json['admin']),
    );
  }

  /// The forums the member may edit.
  final List<BgmIndexForum> forums;

  /// The forum the page was opened for, 0 for all.
  final int fid;

  /// The thread the page was opened for, 0 for none.
  final int tid;

  /// The subject the page was opened for, 0 for none.
  final int sid;

  /// The tab the page was opened on.
  final String tab;

  /// The form hash every `op` is sent with. A secret of the session: never logged.
  final String formHash;

  /// Whether the member may edit every indexed forum and undo anyone's operations.
  final bool admin;

  @override
  String toString() => 'BgmIndexEditorConf(forums: ${forums.length}, admin: $admin)';
}

/// A Bangumi subject as the editor lists it: a link of a thread, a candidate, a search result, a related subject, a
/// member of a series. The fields that only some lists carry have their defaults elsewhere.
final class BgmIndexItem {
  /// Constructor.
  const BgmIndexItem({
    required this.sid,
    this.name = '',
    this.cn = '',
    this.date = '',
    this.platform = '',
    this.episodes = 0,
    this.image = '',
    this.summary = '',
    this.score,
    this.relation = '',
    this.threads = 0,
  });

  /// The subject of the answer [json], null without a subject id.
  static BgmIndexItem? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final sid = formPostInt(map['sid']);
    if (sid == 0) {
      return null;
    }
    return BgmIndexItem(
      sid: sid,
      name: formPostText(map['name']),
      cn: formPostText(map['cn']),
      date: formPostText(map['date']),
      platform: formPostText(map['pf']),
      episodes: formPostInt(map['eps']),
      image: formPostText(map['img']),
      summary: formPostText(map['sum']),
      score: map['score'] is num || map['score'] is String ? formPostDouble(map['score']) : null,
      relation: formPostText(map['rel']),
      threads: formPostInt(map['n']),
    );
  }

  /// The Bangumi subject id.
  final int sid;

  /// The original name.
  final String name;

  /// The Simplified Chinese name, empty when none.
  final String cn;

  /// The first air date, empty when unknown.
  final String date;

  /// Bangumi's platform (`pf`); see [kind].
  final String platform;

  /// The episodes, 0 when unknown.
  final int episodes;

  /// The cover, empty when none.
  final String image;

  /// The start of the summary (`sum`), empty when the list carries none.
  final String summary;

  /// How well it matches the thread (`score`, 0 to 1) for a candidate, null where the list has no score.
  final double? score;

  /// How it relates to the subject asked (`rel`: 续集, 前传, 总集篇…), for `BgmIndexRepository.related` only.
  final String relation;

  /// The threads linked to it (`n`), for the preview of a series only.
  final int threads;

  /// The kind of the subject, from [platform].
  BgmIndexKind get kind => bgmIndexKindOf(platform);
}

/// The season range of a list row's `se`: a list of two (the second may be null), null for anything else.
(int, int)? _seasons(Object? value) => value is List && value.length == 2 && formPostInt(value[0]) > 0
    ? (formPostInt(value[0]), formPostInt(value[1]))
    : null;

List<BgmIndexItem> _items(Object? value) => [
  for (final e in value is List ? value : const <Object?>[]) ?BgmIndexItem.fromJson(e),
];

/// A thread of a tab of the editor (`op=list`).
final class BgmIndexModRow {
  /// Constructor.
  const BgmIndexModRow({
    required this.tid,
    this.fid = 0,
    this.forum = '',
    this.subject = '',
    this.author = '',
    this.date = '',
    this.status = 0,
    this.score = 0,
    this.names = const [],
    this.seasons,
    this.movie = false,
    this.doubts = const [],
    this.links = const [],
    this.best,
    this.candidates = 0,
  });

  /// The row of the answer [json], null without a thread id.
  static BgmIndexModRow? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final tid = formPostInt(map['tid']);
    if (tid == 0) {
      return null;
    }
    return BgmIndexModRow(
      tid: tid,
      fid: formPostInt(map['fid']),
      forum: bgmIndexUnescape(formPostText(map['forum'])),
      subject: bgmIndexUnescape(formPostText(map['subject'])),
      author: formPostText(map['author']),
      date: formPostText(map['date']),
      status: formPostInt(map['status']),
      score: formPostDouble(map['score']),
      names: formPostTextList(map['names']),
      seasons: _seasons(map['se']),
      movie: formPostFlag(map['mv']),
      doubts: formPostTextList(map['doubts']),
      links: _items(map['links']),
      best: BgmIndexItem.fromJson(map['best']),
      candidates: formPostInt(map['ncand']),
    );
  }

  /// The thread.
  final int tid;

  /// Its forum.
  final int fid;

  /// Its forum's name.
  final String forum;

  /// Its title.
  final String subject;

  /// Its author's name.
  final String author;

  /// When it was posted, as the plugin writes it (`YYYY-MM-DD`).
  final String date;

  /// The plugin's status of the thread (`bgmindex_worker`'s `ST_*`): 0 waiting for the matching, 1 matched
  /// automatically, 2 matched by an editor, 3 no match found, 4 excluded by an editor. Kept as the number, since a
  /// later plugin may add values.
  final int status;

  /// The score of the match, 0 to 1.
  final double score;

  /// The names the plugin read from the title, to search with.
  final List<String> names;

  /// The season range the plugin parsed from the title (`se`, `[season, season_to]`): `(2, 3)` for seasons 2 to 3,
  /// `(2, 0)` for season 2 alone (the plugin sends `season_to` as null then). Null when the title names no season.
  /// Not a series id: the wall's subjects carry that under the same key.
  final (int, int)? seasons;

  /// Whether the plugin parsed the title as a theatrical film (`mv`).
  final bool movie;

  /// Why the plugin doubts an automatic match (`doubts`), as its own Simplified Chinese sentences (`分数接近门槛`,
  /// `关联了 3 个条目`…), to be shown as they are. Filled on the doubt tab only; empty elsewhere.
  final List<String> doubts;

  /// The subjects the thread is linked to.
  final List<BgmIndexItem> links;

  /// The best candidate, null when none.
  final BgmIndexItem? best;

  /// How many candidates the plugin has (`ncand`).
  final int candidates;
}

/// A page of a tab of the editor (`op=list`).
final class BgmIndexModList {
  /// Constructor.
  const BgmIndexModList({this.total = 0, this.perPage = 30, this.rows = const [], this.counts = const {}});

  /// The page of the answer [json].
  factory BgmIndexModList.fromJson(Map<String, dynamic> json) => BgmIndexModList(
    total: formPostInt(json['total']),
    perPage: formPostInt(json['perpage']) > 0 ? formPostInt(json['perpage']) : 30,
    rows: [
      for (final e in json['rows'] is List ? json['rows'] as List : const <Object?>[]) ?BgmIndexModRow.fromJson(e),
    ],
    counts: {
      for (final MapEntry(:key, :value) in tsdmAppMap(json['counts']).entries) key: formPostInt(value),
    },
  );

  /// The threads of the tab.
  final int total;

  /// The threads of a page.
  final int perPage;

  /// The threads of this page.
  final List<BgmIndexModRow> rows;

  /// The threads of each state, by the plugin's names (`unmatched`, `pending`, `matched`, `excluded`), which are
  /// the names of those tabs (`BgmIndexTab.name`). `matched` counts automatic and editors' matches alike, the doubtful
  /// ones among them. There is no `doubt` count: the doubtful matches are judged one by one, so their number is the
  /// [total] of an answer of the doubt tab only (the web page does the same).
  final Map<String, int> counts;
}

/// A thread an operation of the log changed.
final class BgmIndexLogItem {
  /// Constructor.
  const BgmIndexLogItem({
    required this.tid,
    this.subject = '',
    this.sid = 0,
    this.subjectName = '',
    this.from = '',
    this.to = '',
  });

  /// The item of the answer [json], null when it is no object.
  static BgmIndexLogItem? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    return BgmIndexLogItem(
      tid: formPostInt(json['tid']),
      subject: bgmIndexUnescape(formPostText(json['subject'])),
      sid: formPostInt(json['sid']),
      subjectName: formPostText(json['sname']),
      from: formPostText(json['from']),
      to: formPostText(json['to']),
    );
  }

  /// The thread, 0 for an operation on a subject.
  final int tid;

  /// Its title.
  final String subject;

  /// The subject, 0 for none.
  final int sid;

  /// The subject's name (`sname`).
  final String subjectName;

  /// The state before, in the plugin's words.
  final String from;

  /// The state after, in the plugin's words.
  final String to;
}

/// An operation of the log (`op=log`).
final class BgmIndexLogEntry {
  /// Constructor.
  const BgmIndexLogEntry({
    required this.batch,
    this.time = '',
    this.user = '',
    this.action = '',
    this.undone = false,
    this.items = const [],
  });

  /// The entry of the answer [json], null without a batch.
  static BgmIndexLogEntry? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final batch = formPostInt(map['batch']);
    if (batch == 0) {
      return null;
    }
    return BgmIndexLogEntry(
      batch: batch,
      time: formPostText(map['time']),
      user: formPostText(map['user']),
      action: formPostText(map['action']),
      undone: formPostFlag(map['undone']),
      items: [
        for (final e in map['items'] is List ? map['items'] as List : const <Object?>[]) ?BgmIndexLogItem.fromJson(e),
      ],
    );
  }

  /// The batch: what `BgmIndexRepository.undo` takes.
  final int batch;

  /// When, as the plugin writes it (`YYYY-MM-DD HH:MM`).
  final String time;

  /// Who.
  final String user;

  /// What: `assign`, `exclude`, `confirm`, `move`, `override`, `cleanup`…
  final String action;

  /// Whether it was undone.
  final bool undone;

  /// What it changed.
  final List<BgmIndexLogItem> items;
}

/// A page of the log (`op=log`).
final class BgmIndexModLog {
  /// Constructor.
  const BgmIndexModLog({this.total = 0, this.perPage = 30, this.rows = const []});

  /// The page of the answer [json].
  factory BgmIndexModLog.fromJson(Map<String, dynamic> json) => BgmIndexModLog(
    total: formPostInt(json['total']),
    perPage: formPostInt(json['perpage']) > 0 ? formPostInt(json['perpage']) : 30,
    rows: [
      for (final e in json['rows'] is List ? json['rows'] as List : const <Object?>[]) ?BgmIndexLogEntry.fromJson(e),
    ],
  );

  /// The operations.
  final int total;

  /// The operations of a page.
  final int perPage;

  /// The operations of this page, newest first.
  final List<BgmIndexLogEntry> rows;
}

/// The first post of a thread, as the editor previews it.
final class BgmIndexThreadPreview {
  /// Constructor.
  const BgmIndexThreadPreview({
    this.tid = 0,
    this.subject = '',
    this.author = '',
    this.date = '',
    this.replies = 0,
    this.views = 0,
    this.image = '',
    this.text = '',
  });

  /// The preview of the answer [json] (an empty one when it is no object).
  factory BgmIndexThreadPreview.fromJson(Object? json) {
    final map = tsdmAppMap(json);
    return BgmIndexThreadPreview(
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

  /// Its title.
  final String subject;

  /// Its author's name.
  final String author;

  /// When it was posted.
  final String date;

  /// Its replies.
  final int replies;

  /// Its views.
  final int views;

  /// The first image of the post, empty when none.
  final String image;

  /// The start of the post, as plain text.
  final String text;
}

/// A thread as the editor matches it (`op=thread`).
final class BgmIndexModThread {
  /// Constructor.
  const BgmIndexModThread({
    required this.preview,
    this.links = const [],
    this.candidates = const [],
    this.names = const [],
    this.limited = false,
  });

  /// The thread of the answer [json].
  factory BgmIndexModThread.fromJson(Map<String, dynamic> json) => BgmIndexModThread(
    preview: BgmIndexThreadPreview.fromJson(json['preview']),
    links: _items(json['links']),
    candidates: _items(json['cands']),
    names: formPostTextList(json['names']),
    limited: formPostFlag(json['limited']),
  );

  /// The first post.
  final BgmIndexThreadPreview preview;

  /// The subjects the thread is linked to.
  final List<BgmIndexItem> links;

  /// The candidates, best first, with their [BgmIndexItem.score].
  final List<BgmIndexItem> candidates;

  /// The names the plugin read from the title.
  final List<String> names;

  /// Whether Bangumi limited the plugin's requests: the candidates may be incomplete.
  final bool limited;
}

/// Subjects found (`op=search`) or related to a subject (`op=related`).
final class BgmIndexItems {
  /// Constructor.
  const BgmIndexItems({this.items = const [], this.limited = false});

  /// The subjects of the answer [json].
  factory BgmIndexItems.fromJson(Map<String, dynamic> json) =>
      BgmIndexItems(items: _items(json['items']), limited: formPostFlag(json['limited']));

  /// The subjects.
  final List<BgmIndexItem> items;

  /// Whether Bangumi limited the plugin's requests: the list may be incomplete.
  final bool limited;
}

/// The series of subjects as they would be once saved (`op=series`): the members of each, with their threads
/// ([BgmIndexItem.threads]), by the subject asked.
final class BgmIndexSeriesPreview {
  /// Constructor.
  const BgmIndexSeriesPreview({this.series = const {}});

  /// The preview of the answer [json].
  factory BgmIndexSeriesPreview.fromJson(Map<String, dynamic> json) => BgmIndexSeriesPreview(
    series: {for (final (key, value) in bgmIndexEntries(json['series'])) key: _items(value)},
  );

  /// The members of each series, by the subject asked.
  final Map<int, List<BgmIndexItem>> series;
}

/// A subject as the editor edits it (`op=subject`).
final class BgmIndexModSubject {
  /// Constructor.
  const BgmIndexModSubject({this.item, this.auto = const {}, this.override = const {}, this.threads = 0});

  /// The subject of the answer [json].
  factory BgmIndexModSubject.fromJson(Map<String, dynamic> json) => BgmIndexModSubject(
    item: BgmIndexItem.fromJson(json['item']),
    auto: bgmIndexTextMap(json['auto']),
    override: bgmIndexTextMap(json['override']),
    threads: formPostInt(json['threads']),
  );

  /// The subject, null when the answer had none.
  final BgmIndexItem? item;

  /// The names and summaries as fetched (`name_cn`, `name_tw`, `name_en`, `name_hk`, `summary_cn`, `summary_tw`,
  /// `summary_en`).
  final Map<String, String> auto;

  /// The names and summaries an editor set, by the same keys; what `BgmIndexRepository.override` sends.
  final Map<String, String> override;

  /// The threads linked to it.
  final int threads;
}

/// A thread of the same name that is not matched yet, which an assignment offers to match the same way (`same`).
final class BgmIndexSameThread {
  /// Constructor.
  const BgmIndexSameThread({required this.tid, this.subject = ''});

  /// The thread of the answer [json]: the plugin sends `{tid, subject}` (`bgmindex_manage::samename`); a bare thread
  /// id is read too. Null without a thread id.
  static BgmIndexSameThread? fromJson(Object? json) {
    if (json is Map<String, dynamic>) {
      final tid = formPostInt(json['tid']);
      return tid == 0 ? null : BgmIndexSameThread(tid: tid, subject: bgmIndexUnescape(formPostText(json['subject'])));
    }
    final tid = formPostInt(json);
    return tid == 0 ? null : BgmIndexSameThread(tid: tid);
  }

  /// The thread.
  final int tid;

  /// Its title, empty when the plugin gave none.
  final String subject;
}

/// What a write of the editor did: the [batch] to undo it, and what each write tells besides.
final class BgmIndexWriteResult {
  /// Constructor.
  const BgmIndexWriteResult({
    this.batch = 0,
    this.count = 0,
    this.sids = const [],
    this.same = const [],
    this.partial = false,
    this.score,
    this.limited = false,
    this.ok,
  });

  /// The result of the answer [json].
  factory BgmIndexWriteResult.fromJson(Map<String, dynamic> json) => BgmIndexWriteResult(
    batch: formPostInt(json['batch']),
    count: formPostInt(json['n']),
    sids: bgmIndexIntList(json['sids']),
    same: [
      for (final e in json['same'] is List ? json['same'] as List : const <Object?>[]) ?BgmIndexSameThread.fromJson(e),
    ],
    partial: formPostFlag(json['partial']),
    score: json['score'] is num || json['score'] is String ? formPostDouble(json['score']) : null,
    limited: formPostFlag(json['limited']),
    ok: json.containsKey('ok') ? formPostFlag(json['ok']) : null,
  );

  /// The batch of the operation, for `BgmIndexRepository.undo`; 0 when the answer had none.
  final int batch;

  /// The threads changed (`n`) where the answer tells.
  final int count;

  /// The subjects the threads were linked to (`assign`, `rematch`).
  final List<int> sids;

  /// The threads of the same name not matched yet (`assign`): offered only when one thread was linked to subjects,
  /// empty otherwise.
  final List<BgmIndexSameThread> same;

  /// Whether some of the subjects given could not be used (`assign`: not found, or Bangumi limited the fetch); the
  /// threads were linked to the others ([sids]).
  final bool partial;

  /// The score of the new match (`rematch`), null when none.
  final double? score;

  /// Whether Bangumi limited the plugin's requests (`rematch`, `refresh`): some data will come later.
  final bool limited;

  /// The plugin's `ok` (`refresh`, `override`); null when the answer has none. A refresh answered false could not
  /// fetch the subject, or the plugin does not have it: nothing was refreshed.
  final bool? ok;
}

/// What undoing an operation did (`op=undo`).
final class BgmIndexUndoResult {
  /// Constructor.
  const BgmIndexUndoResult({this.count = 0, this.skipped = 0});

  /// The result of the answer [json]. The plugin sends `skip` as a number; a list is read as its length.
  factory BgmIndexUndoResult.fromJson(Map<String, dynamic> json) => BgmIndexUndoResult(
    count: formPostInt(json['n']),
    skipped: json['skip'] is List ? (json['skip'] as List).length : formPostInt(json['skip']),
  );

  /// The log rows restored (one per thread, or per subject for a change of names).
  final int count;

  /// The log rows left as they are: changed again since, or not the member's own (a member who is no administrator
  /// undoes only their own rows).
  final int skipped;
}
