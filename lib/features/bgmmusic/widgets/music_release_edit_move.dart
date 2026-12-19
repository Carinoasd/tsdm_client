import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_item_tile.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_pick_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

/// The source the targets of a move are searched in first (`mod.js` `D.open({move})`: the releases the index has).
const String musicReleaseEditMoveSource = 'local';

/// Ask which releases every thread of release [item] goes to (`mod.js` `D.open({move: sid})`): the pick page, which
/// searches the index for the release's own name (not its Chinese one, as the web page does) and cannot pick [item]
/// itself, then a confirmation that names both sides. The releases picked, in order, without [item]; null when the
/// member left either step.
///
/// The picks known only by their address were checked by the pick page, so `BgmMusicModRepository.move` refuses
/// none of them.
Future<List<BgmMusicItem>?> musicReleaseEditPickTargets(
  BuildContext context, {
  required BgmMusicModRepository repository,
  required BgmMusicEditorConf conf,
  required BgmMusicItem item,
  required int threads,
  required DataSaverMode dataSaver,
  void Function(String url)? openLink,
}) async {
  final tr = context.t.bgmMusic.releaseEdit;
  final name = musicAssignItemTitle(context, item);
  final picked = await Navigator.of(context).push<List<BgmMusicItem>>(
    MaterialPageRoute(
      builder: (context) => BgmMusicPickPage(
        repository: repository,
        conf: conf,
        source: musicReleaseEditMoveSource,
        keyword: item.name,
        leaveOut: item,
        threads: threads,
        title: tr.moveTitle,
        confirmLabel: (n) => tr.moveNext(n: n),
        noneText: tr.moveChoose,
        header: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            tr.moveFrom(n: threads, name: name),
            key: const ValueKey('bgmmusic-release-edit-move-from'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        dataSaver: dataSaver,
        openLink: openLink,
      ),
    ),
  );
  if (!context.mounted || picked == null) return null;
  final to = [
    for (final e in picked)
      if (!(e.hasId && e.sid == item.sid)) e,
  ];
  if (to.isEmpty) return null;
  final names = [for (final e in to) musicAssignItemTitle(context, e)].join(context.t.general.listSeparator);
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const ValueKey('bgmmusic-release-edit-move-confirm'),
      title: Text(tr.moveConfirmTitle(n: threads)),
      content: Text(tr.moveConfirmBody(from: name, to: names)),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.t.general.cancel)),
        FilledButton(
          key: const ValueKey('bgmmusic-release-edit-move-yes'),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(tr.moveConfirm),
        ),
      ],
    ),
  );
  return yes ?? false ? to : null;
}
