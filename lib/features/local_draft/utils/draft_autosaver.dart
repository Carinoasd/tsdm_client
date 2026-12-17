import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';

/// What an editor holds now, as the draft of the account `uid` for `key`: `draft` null when there is nothing to keep
/// (nothing typed, or what was loaded into the editor unchanged).
typedef DraftSnapshot = ({int uid, LocalDraftKey key, LocalDraft? draft});

/// A stored draft offered to the editor ("有未送出的草稿 — 恢復／捨棄"), of the account `uid`.
typedef DraftOffer = ({int uid, LocalDraft draft});

/// Keeps what an editor holds as its local draft ([LocalDraftStore]): written about every [interval] while the text
/// changes ([changed]), at once on [flush] (the editor collapses or closes, the app goes to the background).
///
/// [read] tells what the editor holds and for whom, every time something is to be written: the target can change
/// while the editor is open (another floor replied to, another account).
///
/// A draft is only deleted once this saver wrote it and the editor was emptied (the user cleared it), never because an
/// editor opened empty: the draft stored for the target is offered instead ([offer], [offerStored]) and stays until
/// the user restores or discards it. When something else is written for a target whose stored draft is still
/// offered, that draft is moved aside first ([LocalDraftKey.backupAt]): listed, still offered, never lost. So is the
/// stored draft of a target passed over for a version of it kept aside (one opened from the list, one arrived), before
/// the first write in its place.
final class DraftAutosaver implements DraftFlusher {
  /// Constructor.
  ///
  /// It writes while [attach]ed to an editor on screen, until [detach]ed or [dispose]d.
  DraftAutosaver({
    required this.read,
    LocalDraftStore? store,
    this.interval = defaultInterval,
    DateTime Function()? now,
  }) : _store = store ?? LocalDraftStore.app,
       _now = now ?? DateTime.now {
    _arrivals = _store?.arrived.listen((e) => unawaited(_offerArrived(e.uid, e.key)));
    _failures = _store?.writeFailures.listen(_onWriteFailed);
    _changes = _store?.changes.listen(_onWritten);
  }

  /// How long changes gather before they are written.
  static const defaultInterval = Duration(seconds: 2);

  /// What the editor holds, null when it has no target yet (nothing loaded, no account).
  final DraftSnapshot? Function() read;

  /// How long changes gather before they are written.
  final Duration interval;

  final LocalDraftStore? _store;
  final DateTime Function() _now;

  /// The stored draft offered to restore, null when none is.
  final offer = ValueNotifier<DraftOffer?>(null);

  /// The account, the test and the callback of the last [offerStored]: the drafts this editor offers.
  int? _offerUid;
  bool Function(LocalDraftKey key)? _offerTest;
  VoidCallback? _onOffered;

  /// A draft that arrived while [offerStored] was reading the store: offered once that read is done, not before (the
  /// draft found then would replace it).
  ({int uid, LocalDraftKey key})? _arrivedWhileChecking;

  StreamSubscription<({int uid, LocalDraftKey key})>? _arrivals;
  StreamSubscription<int>? _failures;
  StreamSubscription<int>? _changes;

  /// The account whose failed writes this editor already told, null when none: told once, not at every autosave of a
  /// full disk, again after a write of it went through or when the editor comes back on screen ([attach]).
  int? _toldUid;

  final _writeFailures = StreamController<void>.broadcast();

  /// The drafts of the account this editor writes for could not be written to the device
  /// ([LocalDraftStore.writeFailures]) while it is on screen: what it holds is kept in memory only, and lost when the
  /// app is closed. The editor tells the user (`tellDraftWriteFailures`).
  Stream<void> get writeFailures => _writeFailures.stream;

  void _onWriteFailed(int uid) {
    if (_disposed || !_attached || _toldUid == uid || read()?.uid != uid) {
      return;
    }
    _toldUid = uid;
    _writeFailures.add(null);
  }

  void _onWritten(int uid) {
    if (_toldUid == uid) {
      _toldUid = null;
    }
  }

  Timer? _timer;
  bool _paused = false;
  bool _attached = false;
  bool _disposed = false;

  /// The store is being read for a draft to offer ([offerStored]): nothing is written meanwhile, the offered draft
  /// would be written over before it is known.
  int _checking = 0;
  bool _flushWanted = false;

  /// Start writing: the editor is on screen (also written when the app goes to the background).
  void attach() {
    if (_disposed || _attached) {
      return;
    }
    _attached = true;
    _toldUid = null;
    _store?.register(this);
  }

  /// Write what the editor holds and stop until [attach]ed again (the editor left the screen).
  ///
  /// While the content is being sent ([pause]) nothing more is written: it was written when sending began, and what
  /// the bloc does with it once the answer comes (deleted when stored) stands.
  void detach() {
    if (!_attached) {
      return;
    }
    if (!_paused) {
      flush();
    }
    _paused = false;
    _attached = false;
    _timer?.cancel();
    _timer = null;
    _store?.unregister(this);
  }

  /// What was written last for each `uid|key`, as [_signature]: what is unchanged is not written again, and only a
  /// key written here may be deleted when the editor empties.
  final _written = <String, String>{};

  /// What was sent for each `uid|key` ([sent]): not written again while the editor still holds it.
  final _sent = <String, String>{};

  /// The `uid|key` of the targets whose stored draft was passed over: a version of it kept aside was offered in its
  /// place (opened from the list, [LocalDraftStore.takePreferred]; arrived, [_offerArrived]) or held already. Nothing
  /// offers that draft then, and the editor writes for the target whatever becomes of the version (still offered,
  /// discarded): it is kept aside before this editor first writes in its place ([flush]), as a draft restored over is
  /// ([takeOffer]).
  final _passedOver = <String>{};

  static String _id(int uid, LocalDraftKey key) => '$uid|${key.value}';

  static String _signature(LocalDraft draft) =>
      '${draft.subject ?? ''}\u0000${draft.body}\u0000${draft.delta ?? ''}\u0000${draft.maybeSent}\u0000${draft.settings}';

  /// The text changed: write it once [interval] passed (the changes of that time together).
  void changed() {
    if (_store == null || _paused || !_attached || _disposed || _timer != null) {
      return;
    }
    _timer = Timer(interval, () {
      _timer = null;
      flush();
    });
  }

  /// Stop writing while the content is being sent ([resume] after the answer).
  ///
  /// What the editor holds is written first: the page may go while the reply is on its way.
  void pause() {
    if (!_paused) {
      flush();
    }
    _timer?.cancel();
    _timer = null;
    _paused = true;
  }

  /// Write again after [pause], what changed meanwhile now.
  void resume() {
    if (!_paused) {
      return;
    }
    _paused = false;
    flush();
  }

  @override
  void flush() {
    _timer?.cancel();
    _timer = null;
    final store = _store;
    if (store == null || _paused || !_attached || _disposed) {
      return;
    }
    if (_checking > 0) {
      _flushWanted = true;
      return;
    }
    final snap = read();
    if (snap == null) {
      return;
    }
    final id = _id(snap.uid, snap.key);
    final offered = offer.value;
    final offeredHere = offered != null && offered.uid == snap.uid && offered.draft.key == snap.key;
    final draft = snap.draft;
    if (draft == null || draft.isEmpty) {
      // Nothing to keep. The offered draft stays; a draft written here was cleared by the user.
      if (!offeredHere && _written.remove(id) != null) {
        store.delete(snap.uid, snap.key);
      }
      return;
    }
    final saved = LocalDraft(
      key: snap.key,
      body: draft.body,
      updatedAt: _now(),
      delta: draft.delta,
      subject: draft.subject,
      fid: draft.fid,
      tid: draft.tid,
      replyAction: draft.replyAction,
      hint: draft.hint,
      quote: draft.quote,
      title: draft.title,
      typeId: draft.typeId,
      maybeSent: draft.maybeSent,
      threadKind: draft.threadKind,
      rewardPrice: draft.rewardPrice,
      hongbao: draft.hongbao,
      formPost: draft.formPost,
      perm: draft.perm,
      price: draft.price,
    );
    final signature = _signature(saved);
    if (_written[id] == signature || _sent[id] == signature) {
      return;
    }
    _sent.remove(id);
    if (offeredHere) {
      if (offered.draft.sameContent(saved)) {
        return;
      }
      // Something else is written for the target while its stored draft is offered: keep that one aside.
      final aside = offered.draft.withKey(snap.key.backupAt(offered.draft.updatedAt.millisecondsSinceEpoch));
      store.save(snap.uid, aside);
      offer.value = (uid: snap.uid, draft: aside);
    }
    if (_passedOver.remove(id) && !_written.containsKey(id)) {
      // Not when this editor wrote it: that is the text it holds, newer.
      store.keepAside(snap.uid, snap.key, sameAs: [saved, ?offered?.draft]);
    }
    store.save(snap.uid, saved);
    _written[id] = signature;
  }

  /// Offer the newest stored draft of [uid] whose key [test] accepts (a draft moved aside is never offered), unless the
  /// editor already holds the same; [onOffered] runs when one is. A draft offered before is withdrawn first.
  ///
  /// A draft arriving later for a target [test] accepts ([LocalDraftStore.announceArrived], the text of a reply typed
  /// in a notification that was not sent) is offered the same way while the editor is open, a draft moved aside too,
  /// [onOffered] running then too. One arriving while this looks for the stored draft is offered once it is done.
  Future<void> offerStored(int uid, bool Function(LocalDraftKey key) test, {VoidCallback? onOffered}) async {
    _offerUid = uid;
    _offerTest = test;
    _onOffered = onOffered;
    try {
      await _offerStored(uid, test, onOffered: onOffered);
    } finally {
      // Taken once no look is left (two may overlap): offered for the target of then, [_offerArrived] checks it.
      final late = _checking == 0 ? _arrivedWhileChecking : null;
      if (late != null) {
        _arrivedWhileChecking = null;
        await _offerArrived(late.uid, late.key);
      }
    }
  }

  Future<void> _offerStored(int uid, bool Function(LocalDraftKey key) test, {VoidCallback? onOffered}) async {
    offer.value = null;
    final store = _store;
    if (store == null) {
      return;
    }
    final List<LocalDraft> drafts;
    _checking++;
    try {
      drafts = await store.list(uid);
    } finally {
      _checking--;
    }
    if (_checking == 0 && _flushWanted) {
      _flushWanted = false;
      // Written once the offer below is known.
      scheduleMicrotask(flush);
    }
    // A draft opened from the list comes first, also one kept aside.
    final preferred = store.takePreferred(uid, test);
    final stored = preferred != null
        ? drafts.where((e) => e.key == preferred).firstOrNull
        : drafts.where((e) => !e.key.isBackup && test(e.key)).firstOrNull;
    if (stored == null || _disposed) {
      return;
    }
    final snap = read();
    if (snap == null || snap.uid != uid) {
      return;
    }
    if (stored.key.isBackup) {
      _passedOver.add(_id(uid, stored.key.target));
    }
    final current = snap.draft;
    if (current != null && current.sameContent(stored)) {
      // The editor holds it already (the page kept it): it is this editor's draft.
      _written[_id(uid, stored.key)] = _signature(stored);
      return;
    }
    offer.value = (uid: uid, draft: stored);
    onOffered?.call();
  }

  /// Offer the draft of [uid] under [key] that just arrived ([LocalDraftStore.arrived]) when it is for this editor's
  /// target and holds something else than the editor: in place of the draft offered now, if any, which stays stored.
  Future<void> _offerArrived(int uid, LocalDraftKey key) async {
    final store = _store;
    final test = _offerTest;
    if (_disposed || store == null || test == null || _offerUid != uid || !test(key.target)) {
      return;
    }
    if (_checking > 0) {
      _arrivedWhileChecking = (uid: uid, key: key);
      return;
    }
    final arrived = await store.load(uid, key);
    if (arrived == null || _disposed) {
      return;
    }
    if (_checking > 0) {
      // A look began meanwhile: offered once it is done.
      _arrivedWhileChecking = (uid: uid, key: key);
      return;
    }
    if (_offerUid != uid || _offerTest != test) {
      // The editor looked again meanwhile (its target may have changed): judged again for what it looks for now.
      return _offerArrived(uid, key);
    }
    final snap = read();
    if (snap == null || snap.uid != uid) {
      return;
    }
    final current = snap.draft;
    if (current != null && current.sameContent(arrived)) {
      return;
    }
    if (arrived.key.isBackup) {
      _passedOver.add(_id(uid, arrived.key.target));
    }
    offer.value = (uid: uid, draft: arrived);
    _onOffered?.call();
  }

  /// The user restores the offered draft: what the editor held is moved aside when it is something else (listed, never
  /// lost), a draft offered from aside goes back to its target. The caller puts the returned draft into the editor and
  /// [flush]es; null when nothing is offered.
  ///
  /// A draft offered from aside (an earlier version, opened from the list) is written for its target from then on: the
  /// draft stored for the target is moved aside first ([LocalDraftStore.keepAside]), as every draft replaced is. Not
  /// one this editor wrote: what the editor holds is the newer text of it, moved aside here.
  LocalDraft? takeOffer() {
    final offered = offer.value;
    offer.value = null;
    final store = _store;
    if (offered == null || store == null) {
      return offered?.draft;
    }
    final snap = read();
    final current = snap?.draft;
    final restoredOver = offered.draft.key.target;
    final writtenHere = _written.containsKey(_id(offered.uid, restoredOver));
    if (snap != null && snap.uid == offered.uid && current != null && !current.isEmpty) {
      if (!current.sameContent(offered.draft)) {
        final now = _now();
        store.save(
          snap.uid,
          LocalDraft(
            key: snap.key.backupAt(now.millisecondsSinceEpoch),
            body: current.body,
            updatedAt: now,
            delta: current.delta,
            subject: current.subject,
            fid: current.fid,
            tid: current.tid,
            replyAction: current.replyAction,
            hint: current.hint,
            quote: current.quote,
            title: current.title,
            typeId: current.typeId,
            threadKind: current.threadKind,
            rewardPrice: current.rewardPrice,
            hongbao: current.hongbao,
            formPost: current.formPost,
            perm: current.perm,
            price: current.price,
          ),
        );
      }
      _written.remove(_id(snap.uid, snap.key));
    }
    if (offered.draft.key.isBackup) {
      // Kept aside here, not again when the restored draft is written ([flush]).
      _passedOver.remove(_id(offered.uid, restoredOver));
      if (!writtenHere) {
        store.keepAside(offered.uid, restoredOver, sameAs: [offered.draft, ?current]);
      }
      store.delete(offered.uid, offered.draft.key);
    }
    return offered.draft;
  }

  /// What the editor holds went to another target: the draft of [uid] for [key] written here goes.
  void moved(int uid, LocalDraftKey key) {
    if (_written.remove(_id(uid, key)) != null) {
      _store?.delete(uid, key);
    }
  }

  /// The user discards the offered draft: it is deleted. The offer discarded is returned, null when none was: the
  /// discard can be taken back with it ([undoDiscard]).
  DraftOffer? discardOffer() {
    final offered = offer.value;
    offer.value = null;
    if (offered != null) {
      _store?.delete(offered.uid, offered.draft.key);
    }
    return offered;
  }

  /// The user takes back the discard of [discarded] ([discardOffer]): the draft is stored again
  /// ([LocalDraftStore.restoreDeleted]: written now, kept aside when something else was written for its target
  /// meanwhile, which stays), and offered again as a draft arriving is: while the editor is open on its target and holds
  /// something else. It may come after the editor is gone: the draft is stored all the same.
  Future<void> undoDiscard(DraftOffer discarded) async {
    final kept = await _store?.restoreDeleted(discarded.uid, discarded.draft);
    if (kept != null) {
      await _offerArrived(discarded.uid, kept.key);
    }
  }

  /// The draft of [uid] for [key] was sent: delete it, and write nothing for it until the editor changes again.
  void sent(int uid, LocalDraftKey key) {
    _timer?.cancel();
    _timer = null;
    final id = _id(uid, key);
    _written.remove(id);
    final snap = read();
    final current = snap?.draft;
    if (snap != null && current != null && snap.uid == uid && snap.key == key) {
      _sent[id] = _signature(
        LocalDraft(
          key: key,
          body: current.body,
          updatedAt: current.updatedAt,
          delta: current.delta,
          subject: current.subject,
          threadKind: current.threadKind,
          rewardPrice: current.rewardPrice,
          hongbao: current.hongbao,
          formPost: current.formPost,
          perm: current.perm,
          price: current.price,
        ),
      );
    }
    final offered = offer.value;
    if (offered != null && offered.uid == uid && offered.draft.key == key) {
      offer.value = null;
    }
    _store?.delete(uid, key);
  }

  /// Write what the editor holds and stop for good.
  void dispose() {
    if (_disposed) {
      return;
    }
    detach();
    _disposed = true;
    unawaited(_arrivals?.cancel());
    unawaited(_failures?.cancel());
    unawaited(_changes?.cancel());
    unawaited(_writeFailures.close());
    offer.dispose();
  }
}
