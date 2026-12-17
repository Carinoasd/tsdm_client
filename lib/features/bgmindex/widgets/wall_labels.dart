import 'package:flutter/widgets.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/load_failure.dart';

/// What the texts of the index depend on: the memo key of the language and script, the title shown and the name
/// compared for a subject, the label of a tag and of a kind.
typedef WallLabels = ({
  Object key,
  String Function(BgmIndexSubject) titleOf,
  String Function(BgmIndexSubject) nameKey,
  String Function(String tag) tagLabel,
  String Function(BgmIndexKind kind) kindLabel,
});

/// The labels of the index in the language of [context], converted to the script the user chose (`displayText`).
/// Registers [context] for a rebuild when either changes.
WallLabels wallLabelsOf(BuildContext context) {
  final locale = TranslationProvider.of(context).locale;
  final mode = context.chineseDisplayMode;
  final tr = context.t.bgmIndex;
  return (
    key: (locale, mode),
    titleOf: (s) => context.displayText(bgmIndexTitle(s, locale)),
    nameKey: (s) => context.displayText(bgmIndexNameKey(s, locale)),
    // A tag the plugin's table does not name is shown as Bangumi wrote it (app.js converts it with OpenCC).
    tagLabel: (tag) => context.displayText(tr.wall.tags[tag] ?? tag),
    kindLabel: (kind) => wallKindLabel(context, kind),
  );
}

/// The label of [kind] (app.js `pfLabel`).
String wallKindLabel(BuildContext context, BgmIndexKind kind) {
  final tr = context.t.bgmIndex.kinds;
  return switch (kind) {
    BgmIndexKind.tv => tr.tv,
    BgmIndexKind.web => tr.web,
    BgmIndexKind.movie => tr.movie,
    BgmIndexKind.ova => tr.ova,
    BgmIndexKind.other => tr.other,
  };
}

/// The failure of a wall that could not be shown, for a `FailureView`: the plugin's reason in the index's words. A
/// guest refused a forum is asked to log in (the view's login button).
LoadFailure wallFailureOf(BuildContext context, BgmIndexAccess access) {
  final tr = context.t.bgmIndex.errors;
  return switch (access) {
    BgmIndexDisabled() => LoadFailure(LoadFailureKind.forumMessage, message: tr.disabled),
    BgmIndexForbidden(:final code, :final login) => LoadFailure(
      login ? LoadFailureKind.needLogin : LoadFailureKind.forumMessage,
      message: code == 'forum_password' ? tr.forumPassword : tr.noPermission,
    ),
    BgmIndexPluginAbsent() => LoadFailure(LoadFailureKind.forumMessage, message: tr.pluginMissing),
    BgmIndexUnanswered() || BgmIndexAvailable() => LoadFailure(LoadFailureKind.forumMessage, message: tr.failed),
  };
}

/// Whether a wall refused for [access] is worth asking again from its failure view: no answer came, or a guest may
/// log in.
bool wallFailureRetries(BgmIndexAccess access) =>
    access is BgmIndexUnanswered || (access is BgmIndexForbidden && access.login);
