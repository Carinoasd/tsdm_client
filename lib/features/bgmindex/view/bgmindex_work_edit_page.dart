import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/features/authentication/widgets/account_reload_scope.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_item_tile.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_shared.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_edit_move.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';

/// The names and summaries an editor may set for a work, by the plugin's keys (`bgmindex_manage::OVERRIDE_KEYS`), in
/// the order of the web page's form.
const List<String> workEditOverrideKeys = [
  'name_cn',
  'name_tw',
  'name_hk',
  'name_en',
  'summary_cn',
  'summary_tw',
  'summary_en',
];

/// An editor's page of work [sid], the web page's subject panel (`mod.js` `S.open`): the names and summaries the index
/// shows for it instead of the fetched ones (修改译名), fetching its data from Bangumi again (重新获取资料), and moving
/// every thread of it to other works (整部搬移).
///
/// Each field shows the fetched text as its hint. The form sends every field as the web page does: a field written
/// sets the text, an emptied field drops what was set, so the fetched text shows again (the plugin unsets a key sent
/// empty). Saving and moving come with an undo; a refresh is no batch and has none. Each write is sent once: a write
/// without an answer is not sent again, the work is read again instead.
///
/// The page closes with `true` after something was written, with [BgmIndexMoved] after a move (at once when no text
/// is left unsaved); the pages that show the index read it again when it changed ([BgmIndexRepository.changes]). Built afresh for another account ([AccountReloadScope]); a write cut short
/// by the change says so.
class BgmIndexWorkEditPage extends StatefulWidget {
  /// Constructor.
  const BgmIndexWorkEditPage({required this.sid, this.fid, this.repository, super.key});

  /// The Bangumi subject.
  final int sid;

  /// The forum the page was opened from; null when unknown. The plugin's work is of every forum: kept for the route.
  final int? fid;

  /// Injected for tests (called again for another account); the account's network client otherwise.
  final BgmIndexRepository Function()? repository;

  @override
  State<BgmIndexWorkEditPage> createState() => _BgmIndexWorkEditPageState();
}

class _BgmIndexWorkEditPageState extends State<BgmIndexWorkEditPage> {
  // Built afresh for another account: the text written for the previous one goes with it.
  @override
  Widget build(BuildContext context) => AccountReloadScope(child: _BgmIndexWorkEditBody(page: widget));
}

class _BgmIndexWorkEditBody extends StatefulWidget {
  const _BgmIndexWorkEditBody({required this.page});

  final BgmIndexWorkEditPage page;

  @override
  State<_BgmIndexWorkEditBody> createState() => _BgmIndexWorkEditBodyState();
}

class _BgmIndexWorkEditBodyState extends State<_BgmIndexWorkEditBody> {
  late final BgmIndexRepository _repository =
      widget.page.repository?.call() ??
      BgmIndexRepository.network(getIt.get<NetClientProvider>(), currentUid: currentLoginUid);
  final Map<String, TextEditingController> _fields = {
    for (final key in workEditOverrideKeys) key: TextEditingController(),
  };
  final Map<String, FocusNode> _focus = {for (final key in workEditOverrideKeys) key: FocusNode()};

  BgmIndexModSubject? _info;

  /// Why reading the work failed. With the work shown, it stays while the work is read again ([_loading]), so the
  /// note with its retry keeps its place (and the focus) until the answer.
  Object? _loadError;
  bool _loading = false;
  int _loadSeq = 0;
  bool _writing = false;
  bool _changed = false;

  /// The work the threads were moved to as a whole (the first target), null before a move: what the page closes with.
  int? _movedTo;
  bool _disposed = false;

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
  String _setOf(BgmIndexModSubject? info, String key) => (info?.override[key] ?? '').trim();

  /// Whether the form differs from what was set.
  bool get _dirty => _info != null && workEditOverrideKeys.any((k) => _fields[k]!.text.trim() != _setOf(_info, k));

  /// Read the work. The fields the member edited keep their text (a refresh or a move reads it again under them);
  /// the others show what is set now.
  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      if (_info == null) _loadError = null;
      _loading = true;
    });
    try {
      final info = await _repository.subjectInfo(widget.page.sid);
      if (!mounted || seq != _loadSeq) return;
      final before = _info;
      setState(() {
        _loadError = null;
        _loading = false;
        for (final key in workEditOverrideKeys) {
          final field = _fields[key]!;
          if (before == null || field.text.trim() == _setOf(before, key)) field.text = _setOf(info, key);
        }
        _info = info;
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

  /// Run write [run] once, unless one is on its way; a failure is told, and when its outcome is unknown the work is
  /// read again (never sent again).
  Future<void> _write(Future<void> Function(Translations t) run) async {
    if (_writing) return;
    final t = context.t;
    setState(() => _writing = true);
    final changesBefore = BgmIndexRepository.changes.value;
    try {
      await run(t);
    } on IdentityChangedException {
      bgmIndexTellAccountChanged(t, changesBefore: changesBefore);
      return;
    } on BgmIndexException catch (e) {
      bgmIndexTell(bgmIndexFailureText(t, e, write: true));
      if (bgmIndexOutcomeUnknown(e)) {
        _changed = true;
        if (mounted) unawaited(_load());
      }
    } finally {
      if (!_disposed) setState(() => _writing = false);
    }
  }

  Future<void> _save() => _write((t) async {
    final tr = t.bgmIndex.workEdit;
    if (!_dirty) {
      bgmIndexTell(tr.unchanged);
      return;
    }
    // Every field, as the web page sends them: an empty one drops what was set.
    final ov = {for (final key in workEditOverrideKeys) key: _fields[key]!.text.trim()};
    final result = await _repository.override(widget.page.sid, ov);
    _changed = true;
    bgmIndexTellWrite(
      t: t,
      message: tr.saved,
      batch: result.batch,
      repository: _repository,
      onUndone: _undone,
    );
    // What was set now is what the form shows: read it so the form is clean again.
    if (mounted) {
      final info = _info!;
      setState(() {
        _info = BgmIndexModSubject(
          item: info.item,
          auto: info.auto,
          override: {
            for (final MapEntry(:key, :value) in ov.entries)
              if (value.isNotEmpty) key: value,
          },
          threads: info.threads,
        );
      });
      unawaited(_load());
    }
  });

  Future<void> _refresh() => _write((t) async {
    final tr = t.bgmIndex.workEdit;
    final result = await _repository.refresh(widget.page.sid);
    _changed = true;
    // Nothing fetched is mostly Bangumi limiting the plugin: then the editor is told to try later as well.
    final text = result.ok == false
        ? (result.limited
              ? t.general.withNote(text: tr.refreshNothing, note: t.bgmIndex.errors.limited)
              : tr.refreshNothing)
        : result.limited
        ? tr.refreshLimited
        : tr.refreshed;
    bgmIndexTell(text);
    if (mounted) unawaited(_load());
  });

  Future<void> _move() async {
    final info = _info;
    if (_writing || info == null) return;
    final item = info.item ?? BgmIndexItem(sid: widget.page.sid);
    final targets = await Navigator.of(context).push<List<BgmIndexItem>>(
      MaterialPageRoute(
        builder: (_) => WorkEditMovePage(repository: _repository, item: item),
      ),
    );
    if (!mounted || targets == null) return;
    final to = [
      for (final e in targets)
        if (e.sid != widget.page.sid) e,
    ];
    if (to.isEmpty) return;
    final tr = context.t.bgmIndex.workEdit;
    final names = [for (final e in to) bgmIndexItemTitle(context, e)].join(context.t.general.listSeparator);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('bgm-work-move-confirm'),
        title: Text(tr.moveConfirmTitle(n: info.threads)),
        content: Text(tr.moveConfirmBody(from: bgmIndexItemTitle(context, item), to: names)),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.t.general.cancel)),
          FilledButton(
            key: const ValueKey('bgm-work-move-yes'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr.moveConfirm),
          ),
        ],
      ),
    );
    if (!mounted || yes != true) return;
    var moved = false;
    await _write((t) async {
      final result = await _repository.move(widget.page.sid, [for (final e in to) e.sid]);
      _changed = true;
      _movedTo = to.first.sid;
      moved = true;
      bgmIndexTellWrite(
        t: t,
        message: t.bgmIndex.workEdit.moved(n: result.count),
        batch: result.batch,
        repository: _repository,
        onUndone: _undone,
      );
      if (mounted) unawaited(_load());
    });
    // The work has no thread left: the page closes, and the work page under it shows the work they went to. With
    // unsaved text the page stays, so it is not lost; leaving later still names the target.
    if (moved && mounted && !_dirty) Navigator.of(context).pop(BgmIndexMoved(_movedTo!));
  }

  /// Leave: with unsaved text, ask first; after a write, close with a result. While a write is on its way the page
  /// stays (its outcome decides whether the page under it reads the index again); Back works once it ended.
  Future<void> _leave() async {
    if (_writing) return;
    if (_dirty) {
      final tr = context.t.bgmIndex.workEdit;
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey('bgm-work-discard'),
          title: Text(tr.discardTitle),
          content: Text(tr.discardBody),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(context.t.general.cancel)),
            FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr.discard)),
          ],
        ),
      );
      if (discard != true) return;
    }
    if (mounted) {
      Navigator.of(context).pop(switch (_movedTo) {
        final sid? => BgmIndexMoved(sid),
        null => _changed ? true : null,
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bgmIndex.workEdit;
    return PopScope<Object?>(
      canPop: !_dirty && !_changed && !_writing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr.title),
          actions: [
            IconButton(
              key: const ValueKey('bgm-work-bangumi'),
              tooltip: tr.openBangumi,
              icon: const Icon(Icons.open_in_new),
              onPressed: () => unawaited(context.dispatchAsUrl(bgmIndexBangumiUrl(widget.page.sid), external: true)),
            ),
          ],
        ),
        body: _body(context),
        bottomNavigationBar: _info == null
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Row(
                    children: [
                      if (_writing)
                        const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                      const Spacer(),
                      // Stays enabled while a write is on its way (a press is ignored then): the focus stays on it.
                      FilledButton.icon(
                        key: const ValueKey('bgm-work-save'),
                        onPressed: () => unawaited(_save()),
                        icon: const Icon(Icons.check),
                        label: Text(tr.save),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final info = _info;
    if (info == null) {
      if (_loadError case final error?) return bgmIndexFailureView(context, error, () => unawaited(_load()));
      return const Center(child: CircularProgressIndicator());
    }
    final t = context.t;
    final tr = t.bgmIndex.workEdit;
    final theme = Theme.of(context);
    final item = info.item;
    final loadError = _loadError;
    final labels = {
      'name_cn': tr.fields.nameCn,
      'name_tw': tr.fields.nameTw,
      'name_hk': tr.fields.nameHk,
      'name_en': tr.fields.nameEn,
      'summary_cn': tr.fields.summaryCn,
      'summary_tw': tr.fields.summaryTw,
      'summary_en': tr.fields.summaryEn,
    };
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: ListView(
          key: const ValueKey('bgm-work-list'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            // Reading the work again failed (after a write without an answer, most likely the same network
            // trouble): what shows is the work as it was, so say so and offer to read it again.
            if (loadError != null)
              assignReloadFailed(
                context,
                loadError,
                tr.reloadFailed,
                () => _loading ? null : unawaited(_load()),
                busy: _loading,
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AssignCover(url: item?.image ?? '', width: 84, height: 120),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        item == null ? '#${widget.page.sid}' : bgmIndexItemTitle(context, item),
                        style: theme.textTheme.titleMedium,
                      ),
                      if (item != null && item.cn.isNotEmpty && item.cn != item.name)
                        SelectableText(item.name, style: theme.textTheme.bodySmall),
                      if (item != null && assignMetaOf(context, item).isNotEmpty)
                        Text(assignMetaOf(context, item), style: theme.textTheme.bodySmall),
                      Text(
                        tr.threads(n: info.threads),
                        key: const ValueKey('bgm-work-threads'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                // Both stay enabled while a write is on its way (a press is ignored then): the focus stays on them.
                OutlinedButton.icon(
                  key: const ValueKey('bgm-work-refresh'),
                  onPressed: () => unawaited(_refresh()),
                  icon: const Icon(Icons.refresh),
                  label: Text(tr.refresh),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('bgm-work-move'),
                  onPressed: () => unawaited(_move()),
                  icon: const Icon(Icons.drive_file_move_outline),
                  label: Text(tr.move),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 20, bottom: 4),
              child: Text(tr.names, style: theme.textTheme.titleSmall),
            ),
            Text(
              tr.namesHint,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            for (final key in workEditOverrideKeys) _field(context, key, labels[key]!, info),
          ],
        ),
      ),
    );
  }

  Widget _field(BuildContext context, String key, String label, BgmIndexModSubject info) {
    final tr = context.t.bgmIndex.workEdit;
    final controller = _fields[key]!;
    final long = key.startsWith('summary');
    // The web page shows at most 300 characters of the fetched text as the hint. It is shown as stored, not in the
    // member's 简繁 display: each field is of one script (name_cn Simplified, name_tw Traditional), and the editor
    // judges by what the index holds before setting another text.
    final fetched = (info.auto[key] ?? '').trim();
    final hint = fetched.isEmpty ? tr.nothingFetched : (fetched.length > 300 ? fetched.substring(0, 300) : fetched);
    final set = _setOf(info, key).isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextField(
        key: ValueKey('bgm-work-field-$key'),
        controller: controller,
        focusNode: _focus[key],
        minLines: long ? 3 : 1,
        maxLines: long ? 8 : 1,
        // The plugin keeps 200 characters of a name, 3000 of a summary.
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
                  key: ValueKey('bgm-work-clear-$key'),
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
