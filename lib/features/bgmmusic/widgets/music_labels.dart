import 'package:flutter/widgets.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

/// The app's language, which decides the name shown for a release or a work. Registers [context] for a rebuild when
/// it changes.
AppLocale bgmMusicLocaleOf(BuildContext context) => TranslationProvider.of(context).locale;

/// What the names of the index depend on, for a memo of what is computed from them: the language and the member's
/// script setting. Registers [context] for a rebuild when either changes.
Object bgmMusicNamesKey(BuildContext context) => (bgmMusicLocaleOf(context), context.chineseDisplayMode);

/// [name] as shown: in the member's script (`displayText`) unless it is [original], the name in its own language.
///
/// The plugin's page converts the Chinese names only (music.js `relName`, `workName`, `artAlt`); a Japanese name is
/// never run through the Simplified/Traditional conversion, which would rewrite its kanji (紅蓮華 would read 红莲华).
String _shown(BuildContext context, String name, String original) =>
    name == original ? name : context.displayText(name);

/// The name of release [r] as shown (music.js `relName`).
String bgmMusicReleaseTitle(BuildContext context, BgmMusicRelease r) =>
    _shown(context, bgmMusicReleaseName(r, bgmMusicLocaleOf(context)), r.ja);

/// The other names of release [r] under its name.
List<String> bgmMusicReleaseAltTitles(BuildContext context, BgmMusicRelease r) => [
  for (final n in bgmMusicReleaseAltNames(r, bgmMusicLocaleOf(context))) _shown(context, n, r.ja),
];

/// The name of work [w] as shown (music.js `workName`).
String bgmMusicWorkTitle(BuildContext context, BgmMusicWork w) =>
    _shown(context, bgmMusicWorkName(w, bgmMusicLocaleOf(context)), w.ja);

/// The other names of work [w] under its name.
List<String> bgmMusicWorkAltTitles(BuildContext context, BgmMusicWork w) => [
  for (final n in bgmMusicWorkAltNames(w, bgmMusicLocaleOf(context))) _shown(context, n, w.ja),
];

/// The Chinese name of artist [a] shown beside its own name ([bgmMusicArtistName], never converted), empty for none.
String bgmMusicArtistAltTitle(BuildContext context, BgmMusicArtist a) {
  final alt = bgmMusicArtistAlt(a, bgmMusicLocaleOf(context));
  return alt.isEmpty ? alt : context.displayText(alt);
}

/// The label of [role] (music.js `r_*`).
String bgmMusicRoleLabel(BuildContext context, BgmMusicRole role) {
  final tr = context.t.bgmMusic.labels.roles;
  return switch (role) {
    BgmMusicRole.op => tr.op,
    BgmMusicRole.ed => tr.ed,
    BgmMusicRole.insert => tr.insert,
    BgmMusicRole.theme => tr.theme,
    BgmMusicRole.ost => tr.ost,
    BgmMusicRole.character => tr.character,
    BgmMusicRole.image => tr.image,
    BgmMusicRole.drama => tr.drama,
    BgmMusicRole.live => tr.live,
    BgmMusicRole.album => tr.album,
    BgmMusicRole.single => tr.single,
  };
}

/// The label of [kind] (music.js `k_*`), empty for no known kind.
String bgmMusicKindLabel(BuildContext context, BgmMusicKind kind) {
  final tr = context.t.bgmMusic.labels.kinds;
  return switch (kind) {
    BgmMusicKind.single => tr.single,
    BgmMusicKind.album => tr.album,
    BgmMusicKind.ost => tr.ost,
    BgmMusicKind.live => tr.live,
    BgmMusicKind.none => '',
  };
}

/// The label of [family], the kind of work music was made for (music.js `src_*`).
String bgmMusicFamilyLabel(BuildContext context, BgmMusicFamily family) {
  final tr = context.t.bgmMusic.labels.families;
  return switch (family) {
    BgmMusicFamily.anime => tr.anime,
    BgmMusicFamily.game => tr.game,
    BgmMusicFamily.drama => tr.drama,
    BgmMusicFamily.movie => tr.movie,
    BgmMusicFamily.live => tr.live,
    BgmMusicFamily.none => tr.none,
  };
}

/// The label of [media] (music.js `m_*`).
String bgmMusicMediaLabel(BuildContext context, BgmMusicMedia media) {
  final tr = context.t.bgmMusic.labels.media;
  return switch (media) {
    BgmMusicMedia.audio => tr.audio,
    BgmMusicMedia.mv => tr.mv,
    BgmMusicMedia.live => tr.live,
  };
}

/// The label of [view].
String bgmMusicViewLabel(BuildContext context, BgmMusicView view) {
  final tr = context.t.bgmMusic.labels.views;
  return switch (view) {
    BgmMusicView.release => tr.release,
    BgmMusicView.artist => tr.artist,
    BgmMusicView.work => tr.work,
  };
}

/// The name of an edition: a download or a CD (music.js `ed_dl`, `ed_cd`).
String bgmMusicEditionLabel(BuildContext context, {required bool download}) {
  final tr = context.t.bgmMusic.labels.editions;
  return download ? tr.download : tr.cd;
}

/// The known editions of release [r] in a few words, "CD 4曲 + 配信" (music.js `edSummary`); empty when none is known.
String bgmMusicEditionsText(BuildContext context, BgmMusicRelease r) {
  final tr = context.t.bgmMusic.labels;
  return [
    for (final (:download, :tracks) in bgmMusicEditionSummary(r))
      [
        bgmMusicEditionLabel(context, download: download),
        if (tracks > 0) tr.tracks(n: tracks),
      ].join(' '),
  ].join(' + ');
}

/// The tag on the card of release [e] (music.js `card`): what it is to its works and its kind, "片头曲 · 单曲"; the
/// kind is left out for a concert and when it says the same as the role.
String bgmMusicReleaseTag(BuildContext context, BgmMusicEntry e) {
  final role = switch (e.firstRole) {
    final role? => bgmMusicRoleLabel(context, role),
    null => '',
  };
  final kind = e.release.kind == BgmMusicKind.live ? '' : bgmMusicKindLabel(context, e.release.kind);
  return [
    if (role.isNotEmpty) role,
    if (kind.isNotEmpty && kind != role) kind,
  ].join(context.t.bgmMusic.labels.separator);
}

/// The name of the thread type [typeId] of [index]'s boards in the member's script, null when the boards have no
/// such type.
String? bgmMusicTypeName(BuildContext context, BgmMusicIndex index, int typeId) => switch (index.wall.types[typeId]) {
  final name? when name.isNotEmpty => context.displayText(name),
  _ => null,
};
