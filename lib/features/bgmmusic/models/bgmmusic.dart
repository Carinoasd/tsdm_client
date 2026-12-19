/// The answers of the read endpoint of the forum's music index plugin (`bgmmusic` 1.7.0, `bgmmusic:api`): the music
/// wall of the music boards (`do=list`), a release's details (`do=release`) and an artist's (`do=artist`).
///
/// Read as leniently as the Bangumi index's answers (`lib/features/bgmindex/models/bgmindex.dart`): a missing or
/// mistyped key has its default, numbers and texts are both taken, unknown keys are ignored, an element that cannot
/// be read is left out, and an answer that is not a JSON object gives null. Nothing here throws on a strange answer.
///
/// The ids of releases reach ten digits (the plugin numbers the releases it imports from other sites from
/// 3000000000): they are plain Dart ints and must never go through a 32-bit field.
library;

import 'dart:convert';

import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';

/// The names by id of an answer [value] (`forums`, `types`), HTML entities decoded.
Map<int, String> _names(Object? value) => {
  for (final MapEntry(:key, :value) in bgmIndexNames(value).entries) key: bgmIndexUnescape(value),
};

/// What a thread of the music boards offers (`m`).
enum BgmMusicMedia {
  /// Music files.
  audio,

  /// A music video.
  mv,

  /// A concert or another filmed performance.
  live
  ;

  /// The media of the plugin's value [value]; audio for anything else, as the plugin's page takes it.
  static BgmMusicMedia of(Object? value) => switch (formPostText(value)) {
    'mv' => BgmMusicMedia.mv,
    'live' => BgmMusicMedia.live,
    _ => BgmMusicMedia.audio,
  };
}

/// What kind of release it is (`k`), as the plugin judged it (api.inc.php `bgmmusic_editions`).
enum BgmMusicKind {
  /// One song, or a few.
  single,

  /// An album.
  album,

  /// A soundtrack.
  ost,

  /// A concert (a real-world subject of Bangumi).
  live,

  /// Not known.
  none
  ;

  /// The kind of the plugin's value [value].
  static BgmMusicKind of(Object? value) => switch (formPostText(value)) {
    'single' => BgmMusicKind.single,
    'album' => BgmMusicKind.album,
    'ost' => BgmMusicKind.ost,
    'live' => BgmMusicKind.live,
    _ => BgmMusicKind.none,
  };
}

/// Who may edit the music index (`edit`): the editor's page and the boards the member may edit.
final class BgmMusicEdit {
  /// Constructor.
  const BgmMusicEdit({required this.url, required this.fids});

  /// The rights of the answer [json], null when the member may edit nothing (`edit: null`).
  static BgmMusicEdit? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    return BgmMusicEdit(url: formPostText(json['url']), fids: bgmIndexIntList(json['fids']));
  }

  /// The editor's page, relative to the forum (`plugin.php?id=bgmmusic:mod`). The app builds its own url; kept for
  /// completeness.
  final String url;

  /// The boards the member may edit.
  final List<int> fids;
}

/// What a wall's answer says of the boards it covers and of the member's rights.
final class BgmMusicWallInfo {
  /// Constructor.
  const BgmMusicWallInfo({this.fid = 0, this.name = '', this.forums = const {}, this.admin = false, this.edit});

  /// The information of the answer [json], null when it is no answer of the plugin's list (no `forum` object).
  static BgmMusicWallInfo? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final forum = map['forum'];
    if (forum is! Map<String, dynamic>) {
      return null;
    }
    return BgmMusicWallInfo(
      fid: formPostInt(forum['fid']),
      name: bgmIndexUnescape(formPostText(forum['name'])),
      forums: _names(map['forums']),
      admin: formPostFlag(map['admin']),
      edit: BgmMusicEdit.fromJson(map['edit']),
    );
  }

  /// The board asked (`forum.fid`): a music board, or a category or parent of music boards; 0 when every music board
  /// was asked for.
  final int fid;

  /// The board's name (`forum.name`): only when a board was asked for and exactly one board answers; empty otherwise.
  final String name;

  /// The boards the answer covers, names by id (`forums`): only when it covers more than one.
  final Map<int, String> forums;

  /// Whether the member may edit at least one of the boards of this answer (`admin`: the plugin's `$editFids ? 1 :
  /// 0`, so a board's own moderator has it too). The same as [canEdit].
  final bool admin;

  /// What the member may edit, null when nothing.
  final BgmMusicEdit? edit;

  /// Whether the member may edit the index of any board here.
  bool get canEdit => edit?.fids.isNotEmpty ?? false;
}

/// A thread of the music wall (an element of `threads`). The keys are the plugin's short ones.
final class BgmMusicThread {
  /// Constructor.
  const BgmMusicThread({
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
    this.media = BgmMusicMedia.audio,
    this.hiRes = false,
    this.formats = const [],
    this.sids = const [],
    this.releaseDate = '',
    this.sizeMb = 0,
  });

  /// The thread of the answer [json], null without a thread id.
  static BgmMusicThread? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final tid = formPostInt(map['id']);
    if (tid == 0) {
      return null;
    }
    return BgmMusicThread(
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
      media: BgmMusicMedia.of(map['m']),
      hiRes: formPostFlag(map['hr']),
      formats: formPostTextList(map['fm']),
      sids: bgmIndexIntList(map['sids']),
      releaseDate: formPostText(map['rd']),
      sizeMb: formPostInt(map['mb']),
    );
  }

  /// The thread's id (`id`).
  final int tid;

  /// Its board (`f`).
  final int fid;

  /// Its thread type (`t`), 0 for none.
  final int typeId;

  /// Its title (`s`), HTML entities decoded.
  final String subject;

  /// Its author's name (`a`), empty for an anonymous thread.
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

  /// What it offers (`m`).
  final BgmMusicMedia media;

  /// Whether the title says high-resolution audio (`hr`).
  final bool hiRes;

  /// The formats the title names (`fm`, at most three: FLAC, MP3, 24bit/96kHz…).
  final List<String> formats;

  /// The releases the thread is linked to (`sids`); empty for a thread not matched yet, which only an editor gets.
  final List<int> sids;

  /// The release date the title names (`rd`, `YYYY-MM-DD`), empty when none: with [sizeMb], it tells which edition
  /// of a release was posted.
  final String releaseDate;

  /// The size the title names in megabytes (`mb`), 0 when none.
  final int sizeMb;
}

/// One known edition of a release (an element of `eds`): the plugin gathers them from Bangumi and the stores.
final class BgmMusicEdition {
  /// Constructor.
  const BgmMusicEdition({
    required this.download,
    this.date = '',
    this.tracks = 0,
    this.quality = '',
    this.sources = const [],
  });

  /// The edition of the answer [json], null when it is neither a CD (`cd`) nor a download (`dl`).
  static BgmMusicEdition? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final kind = formPostText(map['k']);
    if (kind != 'cd' && kind != 'dl') {
      return null;
    }
    return BgmMusicEdition(
      download: kind == 'dl',
      date: formPostText(map['d']),
      tracks: formPostInt(map['tn']),
      quality: formPostText(map['q']),
      sources: formPostTextList(map['src']),
    );
  }

  /// A download (`dl`) rather than a CD (`cd`).
  final bool download;

  /// When it came out (`d`), empty when not known.
  final String date;

  /// Its number of tracks (`tn`), 0 when not known.
  final int tracks;

  /// Its best quality (`q`): `CD`, `CD · 24bit/96kHz`, `24bit/96kHz`…; empty when not known.
  final String quality;

  /// Where it is known from (`src`): `bgm`, `mb`, `discogs`, `ototoy`, `mora`, `apple`…
  final List<String> sources;
}

/// The link of a release to a work it was made for (an element of `w`, `[work id, relation]`).
final class BgmMusicWorkLink {
  /// Constructor.
  const BgmMusicWorkLink({required this.sid, this.relation = ''});

  /// The link of the answer [json], null without a work id.
  static BgmMusicWorkLink? fromJson(Object? json) {
    if (json is! List || json.isEmpty) {
      return null;
    }
    final sid = formPostInt(json[0]);
    return sid == 0 ? null : BgmMusicWorkLink(sid: sid, relation: json.length > 1 ? formPostText(json[1]) : '');
  }

  /// The work.
  final int sid;

  /// How Bangumi relates the release to it (片头曲, 片尾曲, 插入歌, 原声集, 主题歌, 角色歌…), in Bangumi's words:
  /// compared, never shown.
  final String relation;
}

/// A release of the music wall (a value of `releases`): a single, an album, a soundtrack, a concert.
final class BgmMusicRelease {
  /// Constructor.
  const BgmMusicRelease({
    required this.id,
    this.type = 0,
    this.ja = '',
    this.cn = '',
    this.platform = '',
    this.date = '',
    this.image = '',
    this.source = 'bgm',
    this.url = '',
    this.tags = const [],
    this.artists = const [],
    this.works = const [],
    this.kind = BgmMusicKind.none,
    this.editions = const [],
    this.within = const [],
  });

  /// The release of the answer [json]; [key] is its key in `releases`, taken when the object has no `id`. Null
  /// without either.
  static BgmMusicRelease? fromJson(Object? json, {int key = 0}) {
    final map = tsdmAppMap(json);
    final id = switch (formPostInt(map['id'])) {
      0 => key,
      final n => n,
    };
    if (id == 0 || json is! Map) {
      return null;
    }
    final source = formPostText(map['src']);
    return BgmMusicRelease(
      id: id,
      type: formPostInt(map['tp']),
      ja: formPostText(map['ja']),
      cn: formPostText(map['cn']),
      platform: formPostText(map['pf']),
      date: formPostText(map['d']),
      image: formPostText(map['img']),
      source: source.isEmpty ? 'bgm' : source,
      url: formPostText(map['url']),
      tags: formPostTextList(map['tg']),
      artists: bgmIndexIntList(map['ar']),
      works: [
        for (final e in map['w'] is List ? map['w'] as List : const <Object?>[]) ?BgmMusicWorkLink.fromJson(e),
      ],
      kind: BgmMusicKind.of(map['k']),
      editions: [
        for (final e in map['eds'] is List ? map['eds'] as List : const <Object?>[]) ?BgmMusicEdition.fromJson(e),
      ],
      within: bgmIndexIntList(map['in']),
    );
  }

  /// The release's id (`id`): Bangumi's subject id, or one of the plugin's own from 3000000000 on for a release
  /// Bangumi does not have.
  final int id;

  /// Bangumi's subject type (`tp`): 3 music, 6 real world (a concert).
  final int type;

  /// Its name in the original (`ja`).
  final String ja;

  /// Its Chinese name (`cn`), empty when none.
  final String cn;

  /// Its platform, in Bangumi's words (`pf`).
  final String platform;

  /// Its release date (`d`, `YYYY-MM-DD`), empty when not known.
  final String date;

  /// Its cover (`img`), empty when none.
  final String image;

  /// Where its data comes from (`src`): `bgm` for Bangumi; else a database or store (`mb`, `discogs`, `ototoy`,
  /// `mora`, `apple`, `bandcamp`, `sonyselect`, `asobistore`, `steam`, `booth`, `shop`, `getchu`) or `manual` for one
  /// an editor typed in.
  final String source;

  /// Its page at [source] when that is not Bangumi (`url`), empty otherwise or when none.
  final String url;

  /// Bangumi's tags (`tg`): compared (OP, ED, OST, Album, Single…), never shown.
  final List<String> tags;

  /// Its artists (`ar`), ids of [BgmMusicWall.artists].
  final List<int> artists;

  /// The works it was made for (`w`).
  final List<BgmMusicWorkLink> works;

  /// What kind of release it is (`k`).
  final BgmMusicKind kind;

  /// Its known editions (`eds`), oldest first.
  final List<BgmMusicEdition> editions;

  /// The albums and soundtracks of the wall that hold this song (`in`), release ids.
  final List<int> within;

  /// Whether Bangumi has the release.
  bool get onBangumi => source == 'bgm';
}

/// An artist of the music wall (a value of `artists`).
final class BgmMusicArtist {
  /// Constructor.
  const BgmMusicArtist({required this.id, this.name = '', this.cn = '', this.image = ''});

  /// The artist of the answer [json]; [key] is its key in `artists`, taken when the object has no `id`. Null without
  /// either.
  static BgmMusicArtist? fromJson(Object? json, {int key = 0}) {
    final map = tsdmAppMap(json);
    final id = switch (formPostInt(map['id'])) {
      0 => key,
      final n => n,
    };
    if (id == 0 || json is! Map) {
      return null;
    }
    return BgmMusicArtist(
      id: id,
      name: formPostText(map['name']),
      cn: formPostText(map['cn']),
      image: formPostText(map['img']),
    );
  }

  /// The artist's id (`id`): Bangumi's person id.
  final int id;

  /// The artist's own name (`name`).
  final String name;

  /// The Chinese name (`cn`), empty when none.
  final String cn;

  /// A picture (`img`), empty when none.
  final String image;
}

/// A work that music of the wall was made for (a value of `works`): an anime, a game, a drama, a film, a concert.
final class BgmMusicWork {
  /// Constructor.
  const BgmMusicWork({
    required this.id,
    this.type = 0,
    this.ja = '',
    this.cn = '',
    this.tw = '',
    this.hk = '',
    this.en = '',
    this.romaji = '',
    this.platform = '',
    this.date = '',
    this.image = '',
    this.animeFid = 0,
  });

  /// The work of the answer [json]; [key] is its key in `works`, taken when the object has no `id`. Null without
  /// either.
  static BgmMusicWork? fromJson(Object? json, {int key = 0}) {
    final map = tsdmAppMap(json);
    final id = switch (formPostInt(map['id'])) {
      0 => key,
      final n => n,
    };
    if (id == 0 || json is! Map) {
      return null;
    }
    return BgmMusicWork(
      id: id,
      type: formPostInt(map['tp']),
      ja: formPostText(map['ja']),
      cn: formPostText(map['cn']),
      tw: formPostText(map['tw']),
      hk: formPostText(map['hk']),
      en: formPostText(map['en']),
      romaji: formPostText(map['ro']),
      platform: formPostText(map['pf']),
      date: formPostText(map['d']),
      image: formPostText(map['img']),
      animeFid: formPostInt(map['idx']),
    );
  }

  /// The work's id (`id`): Bangumi's subject id.
  final int id;

  /// Bangumi's subject type (`tp`): 2 anime, 4 game, 6 real world (a drama, a film, a concert).
  final int type;

  /// Its name in the original (`ja`).
  final String ja;

  /// Its Simplified Chinese name (`cn`).
  final String cn;

  /// Its Taiwan name (`tw`): only anime works have one.
  final String tw;

  /// Its Hong Kong name (`hk`).
  final String hk;

  /// Its English name (`en`).
  final String en;

  /// Its romanized name (`ro`).
  final String romaji;

  /// Its platform, in Bangumi's words (`pf`): TV, 剧场版, 日剧, 电影, 演出…
  final String platform;

  /// Its first date (`d`, `YYYY-MM-DD`), empty when not known.
  final String date;

  /// Its poster (`img`), empty when none.
  final String image;

  /// A board of the Bangumi index that has threads of this work (`idx`), 0 when none: the work's page there can be
  /// opened.
  final int animeFid;
}

/// The music wall (`bgmmusic:api`, `do=list`).
final class BgmMusicWall {
  /// Constructor.
  const BgmMusicWall({
    required this.info,
    this.version = 0,
    this.generated = 0,
    this.types = const {},
    this.pending = 0,
    this.threads = const [],
    this.releases = const {},
    this.artists = const {},
    this.works = const {},
    this.dataVersion = '',
  });

  /// The wall of the answer [json], null when it is no wall (no object, no `forum`).
  static BgmMusicWall? fromJson(Object? json) {
    final info = BgmMusicWallInfo.fromJson(json);
    if (info == null) {
      return null;
    }
    final map = tsdmAppMap(json);
    return BgmMusicWall(
      info: info,
      version: formPostInt(map['v']),
      generated: formPostInt(map['gen']),
      types: _names(map['types']),
      pending: formPostInt(map['pending']),
      threads: [
        for (final e in map['threads'] is List ? map['threads'] as List : const <Object?>[])
          ?BgmMusicThread.fromJson(e),
      ],
      releases: {
        for (final release in [
          for (final (key, value) in bgmIndexEntries(map['releases'])) ?BgmMusicRelease.fromJson(value, key: key),
        ])
          release.id: release,
      },
      artists: {
        for (final artist in [
          for (final (key, value) in bgmIndexEntries(map['artists'])) ?BgmMusicArtist.fromJson(value, key: key),
        ])
          artist.id: artist,
      },
      works: {
        for (final work in [
          for (final (key, value) in bgmIndexEntries(map['works'])) ?BgmMusicWork.fromJson(value, key: key),
        ])
          work.id: work,
      },
      dataVersion: formPostText(map['ver']),
    );
  }

  /// The boards covered and the member's rights.
  final BgmMusicWallInfo info;

  /// The version of the answer's format (`v`).
  final int version;

  /// When the plugin built the answer, in seconds since the epoch (`gen`).
  final int generated;

  /// The thread types of the boards, names by id (`types`), HTML entities decoded.
  final Map<int, String> types;

  /// Threads waiting to be matched (`pending`): 0 for a member who edits nothing.
  final int pending;

  /// The threads, as the plugin ordered them (latest reply first, at most 5000).
  final List<BgmMusicThread> threads;

  /// The releases the threads link to, by id.
  final Map<int, BgmMusicRelease> releases;

  /// The artists of those releases, by id.
  final Map<int, BgmMusicArtist> artists;

  /// The works those releases were made for, by id.
  final Map<int, BgmMusicWork> works;

  /// The version of the index's data (`ver`, `<music>.<anime>`): it changes with every change of either index.
  final String dataVersion;
}

/// The wall of an answer's text [text], null when it is no JSON object or no wall. A top-level function, so that it
/// runs in another isolate for a large wall (`Isolate.run`).
BgmMusicWall? decodeBgmMusicWall(String text) {
  try {
    return BgmMusicWall.fromJson(jsonDecode(text));
  } on FormatException {
    return null;
  }
}

/// Someone credited on a release (an element of a value of `credits`).
final class BgmMusicCredit {
  /// Constructor.
  const BgmMusicCredit({required this.id, this.name = '', this.cn = ''});

  /// The credit of the answer [json], null when it has neither an id nor a name.
  static BgmMusicCredit? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final id = formPostInt(map['id']);
    final name = formPostText(map['name']);
    final cn = formPostText(map['cn']);
    return id == 0 && name.isEmpty && cn.isEmpty ? null : BgmMusicCredit(id: id, name: name, cn: cn);
  }

  /// Bangumi's person id: an artist of the wall when [BgmMusicWall.artists] has it.
  final int id;

  /// The name.
  final String name;

  /// The Chinese name, empty when none.
  final String cn;
}

/// A track of a release (an element of `tracks`, `[disc, number, name, Chinese name, duration]`).
final class BgmMusicTrack {
  /// Constructor.
  const BgmMusicTrack({this.disc = 1, this.number = 0, this.name = '', this.cn = '', this.duration = ''});

  /// The track of the answer [json], null when it is no list or too short to be one.
  ///
  /// A track without a name is kept: the plugin stores one when its source has no title (lib/ext.php writes
  /// `(string)($t['title'] ?? '')`), and its page lists and counts every track (music.js `releaseExtra`), so dropping
  /// it would leave a gap in the numbers and a count that differs from the web page's.
  static BgmMusicTrack? fromJson(Object? json) {
    if (json is! List || json.length < 3) {
      return null;
    }
    return BgmMusicTrack(
      disc: formPostInt(json[0]),
      number: formPostInt(json[1]),
      name: formPostText(json[2]),
      cn: json.length > 3 ? formPostText(json[3]) : '',
      duration: json.length > 4 ? formPostText(json[4]) : '',
    );
  }

  /// The disc it is on.
  final int disc;

  /// Its number on the disc.
  final int number;

  /// Its name, empty when its source gave none.
  final String name;

  /// Its Chinese name, empty when none.
  final String cn;

  /// Its duration as written (`4:05`), empty when not known.
  final String duration;
}

/// One quality a store sells a release in (an element of mora's `editions`).
final class BgmMusicOffer {
  /// Constructor.
  const BgmMusicOffer({this.quality = '', this.price = ''});

  /// The offer of the answer [json], null when it says nothing.
  static BgmMusicOffer? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final quality = formPostText(map['q']);
    final price = formPostText(map['price']);
    return quality.isEmpty && price.isEmpty ? null : BgmMusicOffer(quality: quality, price: price);
  }

  /// The quality (`AAC`, `FLAC 16bit`, `Hi-Res 24bit/96kHz`).
  final String quality;

  /// The price, as the store gives it (mora: a number of yen).
  final String price;
}

/// What a store or a database knows of a release (a value of `stores`, by `apple`, `mb`, `discogs`, `mora`, `ototoy`,
/// `bandcamp`, `sonyselect`…). Each of them fills only some of the fields.
final class BgmMusicStore {
  /// Constructor.
  const BgmMusicStore({
    this.url = '',
    this.quality = '',
    this.price = '',
    this.tracks = 0,
    this.date = '',
    this.codecs = const [],
    this.offers = const [],
    this.trackNames = const [],
    this.catalogNo = '',
    this.barcode = '',
    this.media = '',
  });

  /// The store of the answer [json], null when it is no object.
  static BgmMusicStore? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    return BgmMusicStore(
      url: formPostText(json['url']),
      quality: formPostText(json['q']),
      price: formPostText(json['price']),
      tracks: formPostInt(json['tracks']),
      date: formPostText(json['date']),
      codecs: formPostTextList(json['codecs']),
      offers: [
        for (final e in json['editions'] is List ? json['editions'] as List : const <Object?>[])
          ?BgmMusicOffer.fromJson(e),
      ],
      trackNames: formPostTextList(json['list']),
      catalogNo: formPostText(json['catno']),
      barcode: formPostText(json['barcode']),
      media: formPostText(json['media']),
    );
  }

  /// The release's page there (`url`), empty when the store was not resolved.
  final String url;

  /// The best quality sold (`q`: OTOTOY, 索尼精选).
  final String quality;

  /// The price as the store gives it (`price`: Apple Music, Bandcamp, 索尼精选).
  final String price;

  /// The number of tracks (`tracks`), 0 when not known.
  final int tracks;

  /// The release date there (`date`).
  final String date;

  /// The formats sold (`codecs`: OTOTOY).
  final List<String> codecs;

  /// The qualities sold with their prices (`editions`: mora).
  final List<BgmMusicOffer> offers;

  /// The track names (`list`: OTOTOY), used when Bangumi has no track list.
  final List<String> trackNames;

  /// The catalogue number (`catno`: MusicBrainz).
  final String catalogNo;

  /// The barcode (`barcode`: MusicBrainz).
  final String barcode;

  /// The medium (`media`: MusicBrainz and Discogs, `CD` or `Digital Media`).
  final String media;
}

/// A release's details (`bgmmusic:api`, `do=release`).
final class BgmMusicReleaseDetail {
  /// Constructor.
  const BgmMusicReleaseDetail({
    required this.id,
    this.summary = '',
    this.info = const {},
    this.credits = const {},
    this.tracks = const [],
    this.stores = const {},
    this.aliases = const [],
  });

  /// The details of the answer [json], null when it is no object. The id is the one asked ([sid]) when the answer has
  /// none.
  static BgmMusicReleaseDetail? fromJson(Object? json, {int sid = 0}) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final id = formPostInt(json['id']);
    final info = json['info'];
    final credits = json['credits'];
    final stores = json['stores'];
    return BgmMusicReleaseDetail(
      id: id == 0 ? sid : id,
      summary: formPostText(json['summary']),
      info: {
        if (info is Map)
          for (final MapEntry(:key, :value) in info.entries)
            if (value is List ? formPostTextList(value) : [if (formPostText(value) case final t when t.isNotEmpty) t]
                case final texts when texts.isNotEmpty)
              '$key': texts,
      },
      credits: {
        if (credits is Map)
          for (final MapEntry(:key, :value) in credits.entries)
            if ([for (final e in value is List ? value : const <Object?>[]) ?BgmMusicCredit.fromJson(e)]
                case final people when people.isNotEmpty)
              '$key': people,
      },
      tracks: [
        for (final e in json['tracks'] is List ? json['tracks'] as List : const <Object?>[]) ?BgmMusicTrack.fromJson(e),
      ],
      stores: {
        if (stores is Map)
          for (final MapEntry(:key, :value) in stores.entries) '$key': ?BgmMusicStore.fromJson(value),
      },
      aliases: formPostTextList(json['aliases']),
    );
  }

  /// The release's id.
  final int id;

  /// Its summary, empty when none.
  final String summary;

  /// Bangumi's info box, values by key in Bangumi's words (厂牌, 版本特性, 价格, 播放时长, 会场…), in the plugin's order.
  final Map<String, List<String>> info;

  /// Who made it, by role in Bangumi's words (艺术家, 作曲, 作词, 编曲, 厂牌…), in the plugin's order.
  final Map<String, List<BgmMusicCredit>> credits;

  /// Its tracks, empty when Bangumi has none (a store may: [BgmMusicStore.trackNames] of `ototoy`).
  final List<BgmMusicTrack> tracks;

  /// What the stores and databases know of it, by their key.
  final Map<String, BgmMusicStore> stores;

  /// Other names.
  final List<String> aliases;
}

/// An artist's details (`bgmmusic:api`, `do=artist`).
final class BgmMusicArtistDetail {
  /// Constructor.
  const BgmMusicArtistDetail({required this.id, this.summary = ''});

  /// The details of the answer [json], null when it is no object. The id is the one asked ([aid]) when the answer has
  /// none.
  static BgmMusicArtistDetail? fromJson(Object? json, {int aid = 0}) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final id = formPostInt(json['id']);
    return BgmMusicArtistDetail(id: id == 0 ? aid : id, summary: formPostText(json['summary']));
  }

  /// The artist's id.
  final int id;

  /// The summary, empty when none.
  final String summary;
}
