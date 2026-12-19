import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/features/authentication/widgets/account_reload_scope.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart' show bgmIndexDataSaver;
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_picker.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_scope.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

/// Picking releases without a thread and without a save: the search of the plugin's sources and the music of the
/// same work, the picks with their preview, and a button that closes the page with them. It is what moving every
/// thread of a release needs (`mod.js` `D.open({move: …})`): the caller sends the `op` with what the page closed with.
///
/// The page closes with the picked releases in the order picked (a `List<BgmMusicItem>`; split them with
/// `bgmMusicTargets`: the picks known only by their address are checked as on the assign page, so
/// `BgmMusicModRepository.move` refuses none of them), or with null when the member left without confirming.
///
/// [leaveOut] (the release being moved) is listed but cannot be picked, and the tab 同作品 shows the music of its
/// works while nothing picked has an id. The hand-typed form is not offered: a move goes to releases that exist.
///
/// The page is of the account [repository] is bound to: for another account it closes (with null), since the page
/// under it starts over for that account.
class BgmMusicPickPage extends StatefulWidget {
  /// Constructor.
  const BgmMusicPickPage({
    required this.repository,
    required this.conf,
    this.source = musicAssignDefaultSource,
    this.keyword = '',
    this.leaveOut,
    this.threads = 0,
    this.title,
    this.confirmLabel,
    this.noneText,
    this.header,
    this.dataSaver,
    this.openLink,
    super.key,
  });

  /// The plugin, of the account of the page that opens this one.
  final BgmMusicModRepository repository;

  /// The editor's configuration (the sources of the search), which the opener has read.
  final BgmMusicEditorConf conf;

  /// The source searched first (`local` for a move: the releases the index has).
  final String source;

  /// The search to start with, sent at once (for a move: the release's own name); empty for none.
  final String keyword;

  /// The release that cannot be picked; null for none.
  final BgmMusicItem? leaveOut;

  /// How many threads each picked release gains, shown on the preview ("+N").
  final int threads;

  /// The page's title; "pick releases" when null.
  final String? title;

  /// The text of the button that closes with the picks, given how many there are; "done (n)" when null.
  final String Function(int n)? confirmLabel;

  /// What shows with nothing picked; "nothing picked" when null.
  final String? noneText;

  /// Shown above the picks (the release the threads are moved from); nothing when null.
  final Widget? header;

  /// When the covers are held back; the app's setting when null (tests set it).
  final DataSaverMode? dataSaver;

  /// Opens the page of a release; the app's link handling when null (tests record it).
  final void Function(String url)? openLink;

  @override
  State<BgmMusicPickPage> createState() => _BgmMusicPickPageState();
}

class _BgmMusicPickPageState extends State<BgmMusicPickPage> {
  @override
  Widget build(BuildContext context) => AccountReloadScope(child: _PickBody(page: widget));
}

class _PickBody extends StatefulWidget {
  const _PickBody({required this.page});

  final BgmMusicPickPage page;

  @override
  State<_PickBody> createState() => _PickBodyState();
}

class _PickBodyState extends State<_PickBody> {
  late final MusicAssignScope _scope = MusicAssignScope(
    repository: widget.page.repository,
    conf: widget.page.conf,
    source: widget.page.source,
    leaveOut: widget.page.leaveOut,
  );
  late final TextEditingController _query = TextEditingController(text: widget.page.keyword);

  @override
  void initState() {
    super.initState();
    if (!widget.page.repository.isCurrent) {
      // Built again for another account: the repository and the picks are the old account's.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(Navigator.of(context).maybePop());
      });
      return;
    }
    unawaited(_scope.start(_query.text));
  }

  @override
  void dispose() {
    _query.dispose();
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.assign;
    final page = widget.page;
    final dataSaver = page.dataSaver ?? bgmIndexDataSaver();
    return ListenableBuilder(
      listenable: _scope,
      builder: (context, _) {
        final n = _scope.picked.length;
        return Scaffold(
          appBar: AppBar(title: Text(page.title ?? tr.pickTitle)),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: ListView(
                key: const ValueKey('bgmmusic-pick-list'),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                children: [
                  ?page.header,
                  MusicAssignPickedSection(
                    scope: _scope,
                    threads: page.threads,
                    dataSaver: dataSaver,
                    noneText: page.noneText ?? tr.pickNone,
                  ),
                  const SizedBox(height: 16),
                  MusicAssignOffered(
                    scope: _scope,
                    query: _query,
                    tabs: const [MusicAssignTab.search, MusicAssignTab.related],
                    dataSaver: dataSaver,
                    openLink: page.openLink,
                  ),
                ],
              ),
            ),
          ),
          bottomNavigationBar: Padding(
            // Above the on-screen keyboard, as the assign page's save bar.
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      key: const ValueKey('bgmmusic-pick-cancel'),
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(tr.pickCancel),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: FilledButton.icon(
                        key: const ValueKey('bgmmusic-pick-done'),
                        onPressed: n == 0 ? null : () => Navigator.of(context).pop([..._scope.picked]),
                        icon: const Icon(Icons.check),
                        label: Text(
                          page.confirmLabel?.call(n) ?? tr.pickDone(n: n),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
