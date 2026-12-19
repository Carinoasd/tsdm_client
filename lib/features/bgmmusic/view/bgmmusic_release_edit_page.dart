import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/widgets/account_reload_scope.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart' show bgmIndexDataSaver;
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_item_tile.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_manual_form.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_release_edit_head.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_release_edit_move.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_shared.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

/// An editor's page of one release of the music index, the web page's release panel (`mod.js` `S.open`): what the
/// release is, the names and the summary the index shows for it instead of the fetched ones (修改名称), fetching its
/// data from its source again (重新获取资料) or, for a release typed in by hand, its hand-typed form (修改录入资料),
/// and moving every thread of it to other releases (整批搬移).
///
/// Each field of the names shows the fetched text as its hint. The form sends all three keys as the web page does: a
/// field written sets the text, an emptied field drops what was set, so the fetched text shows again (the plugin
/// unsets a key sent empty). Saving, the hand-typed form and moving come with an undo; a refresh is no batch and has
/// none. Each write is sent once: a write without an answer is not sent again, the release is read again instead.
///
/// The page closes with [BgmMusicMoved] after every thread of the release was moved (at once when nothing typed is
/// left unsaved), with `true` after another write, else with null. The pages that show the index read it again when it
/// changed ([bgmMusicChanges]); the release page under this one shows the release the threads went to.
///
/// Built afresh for another account ([AccountReloadScope]): the release shown stays, what was typed goes; a write
/// cut short by the change says so.
class BgmMusicReleaseEditPage extends StatefulWidget {
  /// Constructor.
  const BgmMusicReleaseEditPage({
    required this.sid,
    this.fid,
    this.origin,
    this.repository,
    this.dataSaver,
    this.openLink,
    super.key,
  });

  /// The page of a route: `sid`, the query `fid`, and the extra of the page that opened it. [repository],
  /// [dataSaver] and [openLink] are injected by tests.
  factory BgmMusicReleaseEditPage.fromRoute(
    GoRouterState state, {
    BgmMusicModRepository Function()? repository,
    DataSaverMode? dataSaver,
    void Function(String url)? openLink,
  }) => BgmMusicReleaseEditPage(
    sid: int.tryParse(state.pathParameters['sid'] ?? '') ?? 0,
    fid: int.tryParse(state.uri.queryParameters['fid'] ?? ''),
    origin: state.extra,
    repository: repository,
    dataSaver: dataSaver,
    openLink: openLink,
  );

  /// The release.
  final int sid;

  /// The board it was opened for; null for every board the member edits. The plugin's releases are shared between
  /// the boards: kept for the route.
  final int? fid;

  /// The route's extra: the `BgmMusicIndexSource` of the page that opened this one, when a page of the index did.
  final Object? origin;

  /// Injected for tests (called again for another account); the account's network client otherwise.
  final BgmMusicModRepository Function()? repository;

  /// When the covers are held back; the app's setting when null (tests set it).
  final DataSaverMode? dataSaver;

  /// Opens the page of a release outside the app; the app's link handling when null (tests record it).
  final void Function(String url)? openLink;

  @override
  State<BgmMusicReleaseEditPage> createState() => _BgmMusicReleaseEditPageState();
}

class _BgmMusicReleaseEditPageState extends State<BgmMusicReleaseEditPage> {
  // Built afresh for another account: what was typed for the previous one goes with it.
  @override
  Widget build(BuildContext context) => AccountReloadScope(child: _ReleaseEditBody(page: widget));
}

class _ReleaseEditBody extends StatefulWidget {
  const _ReleaseEditBody({required this.page});

  final BgmMusicReleaseEditPage page;

  @override
  State<_ReleaseEditBody> createState() => _ReleaseEditBodyState();
}

class _ReleaseEditBodyState extends State<_ReleaseEditBody> {
  late final BgmMusicModRepository _repository = bgmMusicModRepositoryOf(widget.page.repository);
  final Map<String, TextEditingController> _fields = {
    for (final key in BgmMusicModSubject.overrideKeys) key: TextEditingController(),
  };
  final Map<String, FocusNode> _focus = {for (final key in BgmMusicModSubject.overrideKeys) key: FocusNode()};

  /// The editor's configuration (the sources a move searches), read once with the release.
  BgmMusicEditorConf? _conf;

  BgmMusicModSubject? _info;

  /// Why reading the release failed. With the release shown, it stays while the release is read again ([_loading]),
  /// so the note with its retry keeps its place (and the focus) until the answer.
  Object? _loadError;
  bool _loading = false;
  int _loadSeq = 0;
  bool _writing = false;
  bool _changed = false;

  /// The release the threads went to after every one of them was moved (the first target known by its id), null
  /// before: what the page closes with.
  int? _movedTo;

  /// The hand-typed form shows instead of the names (a release typed in by hand only), started from [_manualStart];
  /// [_manualNow] is the form as typed since, null while untouched.
  bool _manualOpen = false;
  BgmMusicManual _manualStart = const BgmMusicManual();
  BgmMusicManual? _manualNow;

  /// Another form each time it is opened: what was typed before is not carried over.
  int _manualRound = 0;

  bool _disposed = false;

  DataSaverMode get _dataSaver => widget.page.dataSaver ?? bgmIndexDataSaver();

  @override
  void initState() {
    super.initState();
    for (final c in _fields.values) {
      c.addListener(_onEdit);
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _disposed = true;
    for (final c in _fields.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    super.dispose();
  }

  void _onEdit() {
    if (mounted) setState(() {});
  }

  /// What was set for [key], as the form shows it.
  String _setOf(BgmMusicModSubject? info, String key) => (info?.override[key] ?? '').trim();

  /// Whether a name field differs from what was set.
  bool get _namesDirty =>
      _info != null && BgmMusicModSubject.overrideKeys.any((k) => _fields[k]!.text.trim() != _setOf(_info, k));

  /// Whether the hand-typed form differs from the release's data.
  bool get _manualDirty =>
      _manualOpen &&
      _manualNow != null &&
      !const MapEquality<String, String>().equals(_manualNow!.toFields(), _manualStart.toFields());

  bool get _dirty => _namesDirty || _manualDirty;

  /// Whether the release was typed in by hand: its form replaces the fetch, which the plugin refuses for it.
  bool get _isManual => _info?.manual != null;

  /// Read the release (and the configuration before it, once). The name fields the member edited keep their text (a
  /// refresh or a move reads the release again under them); the others show what is set now.
  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      if (_info == null) _loadError = null;
      _loading = true;
    });
    try {
      if (_conf == null) {
        final conf = await _repository.editorConf();
        // The forum's message page instead of the editor: not an editor (or the plugin is not upgraded yet).
        if (conf == null) throw const BgmMusicException(BgmMusicFailure.notEditor);
        _conf = conf;
      }
      final info = await _repository.subjectInfo(widget.page.sid);
      // The web page takes an answer without the release as "no such release" (mod.js).
      if (info.item == null) throw const BgmMusicException(BgmMusicFailure.noSubject);
      if (!mounted || seq != _loadSeq) return;
      final before = _info;
      setState(() {
        _loadError = null;
        _loading = false;
        for (final key in BgmMusicModSubject.overrideKeys) {
          final field = _fields[key]!;
          if (before == null || field.text.trim() == _setOf(before, key)) field.text = _setOf(info, key);
        }
        _info = info;
        // No longer typed in by hand (another editor's change): there is no form to show.
        if (info.manual == null) _manualOpen = false;
      });
    } on Exception catch (e) {
      // Refused for another account too ([IdentityChangedException]): no endless spinner meanwhile.
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loadError = e;
        _loading = false;
      });
    }
  }

  void _undone() {
    if (mounted) unawaited(_load());
  }

  /// The move was undone (or its undo got no readable answer): the threads are back here, or may be, so leaving no
  /// longer points the page under this one at the target; it closes with `true` as after any other write. Also when
  /// the page is gone: only this page's own state is touched.
  void _moveUndone() {
    _movedTo = null;
    _undone();
  }

  /// Run write [run] once, unless one is on its way; a failure is told, and when its outcome is unknown the release is
  /// read again (never sent again). False when it did not end with an answer of the plugin that carried it out.
  Future<bool> _write(Future<void> Function(Translations t) run) async {
    if (_writing) return false;
    final t = context.t;
    setState(() => _writing = true);
    final changesBefore = bgmMusicChanges.value;
    try {
      await run(t);
      return true;
    } on IdentityChangedException {
      bgmMusicTellAccountChanged(t, changesBefore: changesBefore);
    } on BgmMusicException catch (e) {
      bgmMusicTell(bgmMusicFailureText(t, e, write: true));
      if (bgmMusicOutcomeUnknown(e)) {
        _changed = true;
        if (mounted) unawaited(_load());
      }
    } finally {
      if (!_disposed) setState(() => _writing = false);
    }
    return false;
  }

  Future<void> _save() => _write((t) async {
    final tr = t.bgmMusic.releaseEdit;
    if (!_namesDirty) {
      bgmMusicTell(tr.unchanged);
      return;
    }
    // All three keys, as the web page sends them: an empty one drops what was set.
    final ov = {for (final key in BgmMusicModSubject.overrideKeys) key: _fields[key]!.text.trim()};
    final result = await _repository.override(widget.page.sid, ov);
    _changed = true;
    bgmMusicTellWrite(t: t, message: tr.saved, batch: result.batch, repository: _repository, onUndone: _undone);
    // What was set now is what the form shows: the form is clean at once, then read again.
    if (mounted) {
      final info = _info!;
      setState(() {
        _info = BgmMusicModSubject(
          item: info.item,
          source: info.source,
          auto: info.auto,
          override: {
            for (final MapEntry(:key, :value) in ov.entries)
              if (value.isNotEmpty) key: value,
          },
          manual: info.manual,
          threads: info.threads,
        );
      });
      unawaited(_load());
    }
  });

  Future<void> _refresh() => _write((t) async {
    final tr = t.bgmMusic.releaseEdit;
    final result = await _repository.refresh(widget.page.sid);
    _changed = true;
    final text = result.ok == false
        ? (result.limited
              ? t.general.withNote(text: tr.refreshNothing, note: t.bgmMusic.errors.limited)
              : tr.refreshNothing)
        : result.limited
        ? tr.refreshLimited
        : tr.refreshed;
    bgmMusicTell(text);
    if (mounted) unawaited(_load());
  });

  void _openManual() {
    final manual = _info?.manual;
    if (_writing || manual == null) return;
    setState(() {
      _manualOpen = true;
      _manualStart = manual;
      _manualNow = null;
      _manualRound++;
    });
  }

  Future<void> _closeManual() async {
    if (_manualDirty && !await _askDiscard()) return;
    if (mounted) setState(() => _manualOpen = false);
  }

  /// Replace the release typed in by hand with [form] (`op=manual` with `sid`). Unlike a new hand-typed release, an
  /// edit sent again replaces the same release, so after a send without an answer the form may be sent again once the
  /// member looked: it stays usable, the release is read again under it.
  Future<BgmMusicManualSent> _saveManual(BgmMusicManual form) async {
    var sent = BgmMusicManualSent.refused;
    await _write((t) async {
      final result = await _repository.manualEdit(widget.page.sid, form);
      _changed = true;
      sent = BgmMusicManualSent.done;
      bgmMusicTellWrite(
        t: t,
        message: t.bgmMusic.releaseEdit.saved,
        batch: result.batch,
        repository: _repository,
        onUndone: _undone,
      );
      // Saved: the form gives way to the release as it is now (the web page closes its panel).
      if (mounted) {
        setState(() => _manualOpen = false);
        unawaited(_load());
      }
    });
    return sent;
  }

  Future<void> _move() async {
    final info = _info;
    final conf = _conf;
    if (_writing || info == null || conf == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final item = info.item ?? BgmMusicItem(sid: widget.page.sid);
    final to = await musicReleaseEditPickTargets(
      context,
      repository: _repository,
      conf: conf,
      item: item,
      threads: info.threads,
      dataSaver: _dataSaver,
      openLink: widget.page.openLink,
    );
    if (!mounted || to == null) return;
    final targets = bgmMusicTargets(to);
    var all = false;
    await _write((t) async {
      final tr = t.bgmMusic.releaseEdit;
      final result = await _repository.move(widget.page.sid, toSids: targets.sids, toUrls: targets.urls);
      _changed = true;
      // The plugin moves the threads of the boards the member edits: the others stay with this release.
      final left = info.threads - result.count;
      all = result.count > 0 && left <= 0;
      final text = tr.moved(n: result.count);
      bgmMusicTellWrite(
        t: t,
        message: left > 0
            ? t.general.withNote(
                text: text,
                note: tr.movedSome(n: left),
              )
            : text,
        batch: result.batch,
        repository: _repository,
        onUndone: _moveUndone,
      );
      // A target known only by its address got its id from the plugin, which the answer does not tell: the page
      // under this one can only be pointed at a target that had one.
      if (all) _movedTo = targets.sids.firstOrNull;
      if (mounted) unawaited(_load());
    });
    // The release has no thread left: the page closes, and the release page under it shows the release they went to.
    // With unsaved text the page stays, so it is not lost; leaving later still names the target.
    if (all && _movedTo != null && mounted && !_dirty) Navigator.of(context).pop(BgmMusicMoved(_movedTo!));
  }

  Future<bool> _askDiscard() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final tr = context.t.bgmMusic.releaseEdit;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('bgmmusic-release-edit-discard'),
        title: Text(tr.discardTitle),
        content: Text(tr.discardBody),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.t.general.cancel)),
          FilledButton(
            key: const ValueKey('bgmmusic-release-edit-discard-yes'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr.discard),
          ),
        ],
      ),
    );
    return discard ?? false;
  }

  /// Leave: with unsaved text, ask first; after a write, close with a result. While a write is on its way the page
  /// stays (its outcome decides what the page under it shows); Back works once it ended.
  Future<void> _leave() async {
    if (_writing) return;
    if (_dirty && !await _askDiscard()) return;
    if (mounted) {
      Navigator.of(context).pop(switch (_movedTo) {
        final sid? => BgmMusicMoved(sid),
        null => _changed ? true : null,
      });
    }
  }

  void _openLink(String url) {
    FocusManager.instance.primaryFocus?.unfocus();
    final open = widget.page.openLink;
    if (open != null) {
      open(url);
    } else {
      unawaited(context.dispatchAsUrl(url, external: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmMusic.releaseEdit;
    final link = _info?.item?.openLink ?? '';
    return PopScope<Object?>(
      canPop: !_dirty && !_changed && !_writing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr.title),
          actions: [
            // The web page's 查看 ↗: only an http(s) page.
            if (link.isNotEmpty)
              IconButton(
                key: const ValueKey('bgmmusic-release-edit-view'),
                tooltip: tr.view,
                icon: const Icon(Icons.open_in_new),
                onPressed: () => _openLink(link),
              ),
          ],
        ),
        body: _body(context),
        bottomNavigationBar: _info == null || _manualOpen ? null : _saveBar(context),
      ),
    );
  }

  Widget _saveBar(BuildContext context) => Padding(
    // Above the on-screen keyboard: the save stays in reach while a name is typed.
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      // Under the content, not at the far side of a wide window.
      child: Align(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                if (_writing) const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                const Spacer(),
                // Stays enabled while a write is on its way (a press is ignored then): the focus stays on it.
                FilledButton.icon(
                  key: const ValueKey('bgmmusic-release-edit-save'),
                  onPressed: () => unawaited(_save()),
                  icon: const Icon(Icons.check),
                  label: Text(context.t.bgmMusic.releaseEdit.save),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _body(BuildContext context) {
    final info = _info;
    if (info == null) {
      if (_loadError case final error?) return bgmMusicFailureView(context, error, () => unawaited(_load()));
      return const Center(child: CircularProgressIndicator());
    }
    final t = context.t;
    final tr = t.bgmMusic.releaseEdit;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final loadError = _loadError;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: ListView(
          key: const ValueKey('bgmmusic-release-edit-list'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            // Reading the release again failed (after a write without an answer, most likely the same network
            // trouble): what shows is the release as it was, so say so and offer to read it again.
            if (loadError != null)
              musicAssignReloadFailed(
                context,
                loadError,
                tr.reloadFailed,
                () => _loading ? null : unawaited(_load()),
                busy: _loading,
              ),
            MusicReleaseEditHead(
              sid: widget.page.sid,
              item: info.item,
              threads: info.threads,
              manual: _isManual,
              dataSaver: _dataSaver,
            ),
            if (!_manualOpen) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  // Both stay enabled while a write is on its way (a press is ignored then): the focus stays on them.
                  if (_isManual)
                    OutlinedButton.icon(
                      key: const ValueKey('bgmmusic-release-edit-manual'),
                      onPressed: _openManual,
                      icon: const Icon(Icons.edit_note_outlined),
                      label: Text(tr.manualEdit),
                    )
                  else
                    OutlinedButton.icon(
                      key: const ValueKey('bgmmusic-release-edit-refresh'),
                      onPressed: () => unawaited(_refresh()),
                      icon: const Icon(Icons.refresh),
                      label: Text(tr.refresh),
                    ),
                  // Nothing to move from a release without a thread of the music boards.
                  OutlinedButton.icon(
                    key: const ValueKey('bgmmusic-release-edit-move'),
                    onPressed: info.threads > 0 ? () => unawaited(_move()) : null,
                    icon: const Icon(Icons.drive_file_move_outline),
                    label: Text(tr.move),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(info.threads > 0 ? tr.moveHint : tr.moveNone, style: small),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 20, bottom: 4),
                child: Semantics(
                  header: true,
                  child: Text(tr.names, style: theme.textTheme.titleSmall),
                ),
              ),
              Text(tr.namesHint, style: small),
              for (final key in BgmMusicModSubject.overrideKeys) _field(context, key, info),
            ] else ...[
              Padding(
                padding: const EdgeInsets.only(top: 20, bottom: 4),
                child: Semantics(
                  header: true,
                  child: Text(t.bgmMusic.actions.manual, style: theme.textTheme.titleSmall),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(tr.manualIntro, key: const ValueKey('bgmmusic-release-edit-manual-intro'), style: small),
              ),
              BgmMusicManualForm(
                key: ValueKey('bgmmusic-release-edit-manual-form-$_manualRound'),
                initial: _manualStart,
                saveLabel: tr.manualSave,
                enabled: !_writing,
                onSave: _saveManual,
                onChanged: (form) => setState(() => _manualNow = form),
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  key: const ValueKey('bgmmusic-release-edit-manual-cancel'),
                  onPressed: _writing ? null : () => unawaited(_closeManual()),
                  child: Text(tr.manualCancel),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _field(BuildContext context, String key, BgmMusicModSubject info) {
    final tr = context.t.bgmMusic.releaseEdit;
    final label = switch (key) {
      'name' => tr.fields.name,
      'name_cn' => tr.fields.nameCn,
      _ => tr.fields.summary,
    };
    final controller = _fields[key]!;
    final long = key == 'summary';
    // The web page shows at most 300 characters of the fetched text as the hint. It is shown as stored, not in the
    // member's 简繁 display: the original name is often Japanese, and the editor judges by what the index holds
    // before setting another text.
    final fetched = (info.auto[key] ?? '').trim();
    final hint = fetched.isEmpty ? tr.nothingFetched : (fetched.length > 300 ? fetched.substring(0, 300) : fetched);
    final set = _setOf(info, key).isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextField(
        key: ValueKey('bgmmusic-release-edit-field-$key'),
        controller: controller,
        focusNode: _focus[key],
        minLines: long ? 3 : 1,
        maxLines: long ? 8 : 1,
        // The plugin keeps 200 characters of a name, 3000 of the summary.
        maxLength: long ? 3000 : 200,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          hintMaxLines: long ? 6 : 1,
          floatingLabelBehavior: FloatingLabelBehavior.always,
          helperText: set ? tr.set : null,
          border: const OutlineInputBorder(),
          counterText: '',
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  key: ValueKey('bgmmusic-release-edit-clear-$key'),
                  tooltip: tr.clear(field: label),
                  icon: const Icon(Icons.clear),
                  // The button goes with the text: the field takes the focus first, so it is not lost.
                  onPressed: () {
                    _focus[key]!.requestFocus();
                    controller.clear();
                  },
                ),
        ),
      ),
    );
  }
}
