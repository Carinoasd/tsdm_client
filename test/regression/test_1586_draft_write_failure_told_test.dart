/// A local draft that could not be written to the device (the disk full, no permission, the storage removed) was only
/// logged: the editors save every couple of seconds without waiting, the list showed the draft from memory, and the
/// user believed it kept until the app was closed and it was gone.
///
/// Now the store tells the account of every failed write ([LocalDraftStore.writeFailures]); the autosaver of an editor
/// on screen for that account passes it on ([DraftAutosaver.writeFailures]) once until a write of it goes through
/// again, and the editor shows a message ([tellDraftWriteFailures]). Each editor counts on its own: one opened after a
/// failure nobody was shown is still told. What is kept in memory stays as before.
///
/// The failure is real: the drafts directory is asked under a regular file, so creating it fails.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/local_draft/utils/draft_autosaver.dart';
import 'package:tsdm_client/features/local_draft/widgets/draft_offer_banner.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

const _uid = 1000;

LocalDraft _draft(String body) =>
    LocalDraft(key: LocalDraftKey.threadReply('1000'), body: body, updatedAt: DateTime(2026, 12, 1, 8, 30));

void main() {
  late Directory tmp;
  late bool broken;
  late LocalDraftStore store;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tsdm_drafts_');
    // A regular file where the drafts directory's parent should be: the directory cannot be created.
    final blocker = File('${tmp.path}/blocker')..writeAsStringSync('');
    broken = true;
    store = LocalDraftStore(
      directory: () async => Directory(broken ? '${blocker.path}/drafts' : '${tmp.path}/drafts'),
    );
  });

  tearDown(() async {
    await store.dispose();
    tmp.deleteSync(recursive: true);
  });

  /// Every write asked so far done, and what it told delivered.
  Future<void> settle() async {
    await store.pendingWrites;
    await Future<void>.delayed(Duration.zero);
  }

  test('an editor tells a failed write once until a write goes through; the draft stays in memory', () async {
    var body = 'Hello Bob';
    final saver = DraftAutosaver(
      store: store,
      read: () => (uid: _uid, key: LocalDraftKey.threadReply('1000'), draft: _draft(body)),
    )..attach();
    addTearDown(saver.dispose);
    var told = 0;
    final sub = saver.writeFailures.listen((_) => told++);
    addTearDown(sub.cancel);
    saver.flush();
    await settle();
    expect(told, 1);
    expect((await store.list(_uid)).single.body, 'Hello Bob', reason: 'kept in memory as before');
    body = 'Hello Bob, again';
    saver.flush();
    await settle();
    expect(told, 1, reason: 'not told at every autosave');
    broken = false;
    body = 'Hello Bob, written';
    saver.flush();
    await settle();
    expect(File('${tmp.path}/drafts/$_uid.json').existsSync(), isTrue);
    broken = true;
    body = 'Hello Bob, failing again';
    saver.flush();
    await settle();
    expect(told, 2, reason: 'told again after a write went through');
  });

  test('an editor opened after a failure nobody was shown is told of its own failing writes', () async {
    // A write with no editor told of it: the flush of an editor closing, a draft kept aside from the list.
    store.save(_uid, _draft('Hello Bob'));
    await settle();
    final saver = DraftAutosaver(
      store: store,
      read: () => (uid: _uid, key: LocalDraftKey.threadReply('1000'), draft: _draft('Hello Carol')),
    )..attach();
    addTearDown(saver.dispose);
    var told = 0;
    final sub = saver.writeFailures.listen((_) => told++);
    addTearDown(sub.cancel);
    saver.flush();
    await settle();
    expect(told, 1);
  });

  testWidgets('the editor on screen says the draft is not kept on the device', (tester) async {
    var body = '';
    final saver = DraftAutosaver(
      store: store,
      read: () => (uid: _uid, key: LocalDraftKey.threadReply('1000'), draft: body.isEmpty ? null : _draft(body)),
    );
    addTearDown(saver.dispose);
    StreamSubscription<void>? told;
    addTearDown(() => told?.cancel());
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          scaffoldMessengerKey: snackbarKey,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                told ??= tellDraftWriteFailures(context, saver);
                return const Text('editor');
              },
            ),
          ),
        ),
      ),
    );
    saver.attach();
    body = 'Hello Bob';
    // Written in the real zone: the files are real.
    await tester.runAsync(() async {
      saver.flush();
      await settle();
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(t.localDraft.writeFailed), findsOneWidget);
  });

  testWidgets('a sheet over the editor: told on a dialog above it, not on a bar drawn under it', (tester) async {
    // The emoji, colour and mention pickers are modal sheets; the editor stays attached and writes while one is open.
    var body = '';
    final saver = DraftAutosaver(
      store: store,
      read: () => (uid: _uid, key: LocalDraftKey.threadReply('1000'), draft: body.isEmpty ? null : _draft(body)),
    );
    addTearDown(saver.dispose);
    StreamSubscription<void>? told;
    addTearDown(() => told?.cancel());
    late BuildContext editor;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          scaffoldMessengerKey: snackbarKey,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                editor = context;
                told ??= tellDraftWriteFailures(context, saver);
                return const Text('editor');
              },
            ),
          ),
        ),
      ),
    );
    unawaited(
      showModalBottomSheet<void>(
        context: editor,
        builder: (_) => const SizedBox(height: 400, child: Center(child: Text('emoji'))),
      ),
    );
    await tester.pumpAndSettle();
    saver.attach();
    body = 'Hello Bob';
    await tester.runAsync(() async {
      saver.flush();
      await settle();
    });
    await tester.pumpAndSettle();
    expect(find.text(t.localDraft.writeFailed).hitTestable(), findsOneWidget);
  });

  test('an editor of another account, or not on screen, is not told', () async {
    final told = <String>[];
    DraftAutosaver saverOf(int uid, String name) {
      final saver = DraftAutosaver(
        store: store,
        read: () => (uid: uid, key: LocalDraftKey.threadReply('1000'), draft: _draft('Hello')),
      );
      addTearDown(saver.dispose);
      final sub = saver.writeFailures.listen((_) => told.add(name));
      addTearDown(sub.cancel);
      return saver;
    }

    final writing = saverOf(_uid, 'writing')..attach();
    saverOf(1001, 'other account').attach();
    saverOf(_uid, 'not on screen');
    writing.flush();
    await settle();
    expect(told, ['writing']);
  });
}
