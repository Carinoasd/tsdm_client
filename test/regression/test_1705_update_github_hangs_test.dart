/// The update check and the download do not wait for a GitHub that hangs once the mirror answered:
///
/// - The check on the automatic channel: GitHub's version when it answers first or within the grace after the
///   mirror's answer; the mirror's when GitHub failed or is still silent then; GitHub's however long it takes when
///   the mirror has nothing; a late answer from GitHub is dropped, its failure unheard.
/// - The download on Android, automatic channel: the mirror's listing of the release, asked at the same time as
///   GitHub, is taken once GitHub stays silent for the grace; GitHub answering before that (a 404 included) decides
///   as ever; the cancel token still ends everything.
/// - The two other channels and Windows (which never installs on the mirror's word) wait for GitHub as before.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/dart.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/update/cubit/update_cubit.dart';
import 'package:tsdm_client/features/update/cubit/update_download_cubit.dart';
import 'package:tsdm_client/features/update/models/latest_version_info.dart';
import 'package:tsdm_client/features/update/models/update_channel.dart';
import 'package:tsdm_client/features/update/repository/cloudreve_mirror.dart';
import 'package:tsdm_client/features/update/repository/release_update_repository.dart';
import 'package:tsdm_client/instance.dart';

const _info = LatestVersionInfo(version: '1.63.0', versionCode: 182, changelog: 'update');
const _githubUrl = 'https://github.com/Carinoasd/tsdm_client/releases/download/v1.63.0/';
const _signed = 'https://drive.noire.cc/api/v4/file/content/X/0/';
final _bytes = Uint8List.fromList(List<int>.generate(4096, (i) => i % 251));

/// The grace of the cases where it has to be over: a few dozen milliseconds where the app gives three seconds. In
/// those cases GitHub answers only after the result is in, or never, so how fast the machine is does not matter.
const _grace = Duration(milliseconds: 60);

/// The grace of the cases where GitHub has to answer within it: the test lets GitHub answer as soon as the mirror's
/// answer is taken in, so only a machine stalled for this long could make the grace run out first.
const _longGrace = Duration(seconds: 10);

/// The grace of the cases that start it late: long enough that GitHub, let through right after the mirror's answer
/// is taken in, is still well within it, and short enough to wait out in real time.
const _midGrace = Duration(seconds: 2);

/// A generous upper bound on work that does not wait for GitHub: far below what a hanging GitHub would cost, and the
/// bound that turns a wait for GitHub (a break of the code) into a failure rather than a hung test.
const _quick = Duration(seconds: 5);

class _Installer implements UpdateInstaller {
  _Installer(this.path, this.target);
  final String path;
  @override
  final UpdateTarget target;
  @override
  List<UpdateAsset> get assets => [target.asset];
  @override
  Future<String> directory() async => path;
  @override
  Future<bool> canInstall() async => true;
  @override
  Future<bool> openPermissionSettings() async => true;
  @override
  Future<UpdateDownloadFailure?> preflight() async => null;
  @override
  Future<bool> install(DownloadedUpdate update) async => true;
}

/// GitHub's release API and downloads, and the mirror's signed URLs, `version.json` and assets (as in test_1423),
/// with GitHub that can hang ([githubHangs]: no answer until the request is cancelled) or be held ([githubHeld]),
/// and a mirror that can hang or be held ([mirrorHeld]). Held answers come when the test completes them, so the test
/// decides which of the two comes first, not the timers of the machine.
class _Adapter implements HttpClientAdapter {
  _Adapter(this.digest);
  final String digest;
  bool githubHangs = false;
  bool githubDown = false;
  int githubStatus = 200;
  bool mirrorHangs = false;
  Map<String, Object?>? mirrorInfo;
  final fetched = <String>[];
  int githubRequests = 0;

  /// When set, the release API answers only once it completes.
  Completer<void>? githubHeld;

  /// When set, the mirror answers nothing before it completes.
  Completer<void>? mirrorHeld;

  /// Completes at the first request to GitHub, before it is answered (or refused).
  final githubAsked = Completer<void>();

  /// Completes when the mirror hands over its answer for `version.json` (the listing, or a 404).
  final mirrorAnswered = Completer<void>();

  /// Never answers; fails as cancelled when the request is.
  Future<ResponseBody> _hang(RequestOptions options, Future<void>? cancelFuture) {
    final hanging = Completer<ResponseBody>();
    unawaited(
      cancelFuture?.then((_) {
        if (!hanging.isCompleted) {
          hanging.completeError(DioException.requestCancelled(requestOptions: options, reason: 'cancelled'));
        }
      }),
    );
    return hanging.future;
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    ResponseBody json(Object? body, [int status = 200]) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
    if (uri.host == 'api.github.com' || uri.host == 'github.com') {
      githubRequests++;
      if (!githubAsked.isCompleted) githubAsked.complete();
      if (uri.host == 'api.github.com') {
        if (githubDown) throw DioException.connectionError(requestOptions: options, reason: 'down');
        if (githubHangs) return _hang(options, cancelFuture);
        await githubHeld?.future;
      }
      if (uri.host == 'api.github.com' && uri.path.endsWith('/contents/version.json')) {
        fetched.add('github version.json');
        return json({'version': '1.63.0', 'versionCode': 182, 'changelog': 'update'});
      }
      if (uri.host == 'api.github.com') {
        return json({
          'tag_name': 'v1.63.0',
          'draft': false,
          'prerelease': false,
          'assets': [
            for (final name in ['tsdm_client-universal.apk', 'tsdm_client-windows.zip'])
              {
                'name': name,
                'state': 'uploaded',
                'size': _bytes.length,
                'browser_download_url': '$_githubUrl$name',
                'digest': 'sha256:$digest',
              },
          ],
        }, githubStatus);
      }
      fetched.add('github ${uri.pathSegments.last}');
      return ResponseBody(Stream.value(_bytes), 200);
    }
    expect(uri.host, 'drive.noire.cc');
    if (mirrorHangs) return _hang(options, cancelFuture);
    await mirrorHeld?.future;
    if (uri.path == '/api/v4/file/url') {
      final path = ((options.data as Map)['uris'] as List).single as String;
      return json({
        'code': 0,
        'data': {
          'urls': [
            {'url': '$_signed${path.split('@share/').last}?sign=x'},
          ],
        },
      });
    }
    final name = uri.path.substring(Uri.parse(_signed).path.length);
    fetched.add('mirror $name');
    if (name == 'version.json') {
      if (!mirrorAnswered.isCompleted) mirrorAnswered.complete();
      if (mirrorInfo == null) return json(null, 404);
      return ResponseBody.fromBytes(utf8.encode(jsonEncode(mirrorInfo)), 200);
    }
    return ResponseBody(Stream.value(_bytes), 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory directory;
  late _Adapter adapter;
  late String digest;

  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('tsdm-github-hangs-test-');
    final hash = await const DartSha256().hash(_bytes);
    digest = hash.bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    adapter = _Adapter(digest);
  });
  tearDown(() => directory.delete(recursive: true));

  /// Returns once the mirror's answer to `version.json` is taken in: the adapter has handed it over, and what
  /// follows (Dio, the cubit or the repository, [githubAnswersInTime] up to the start of the grace) runs on microtasks
  /// and zero-length timers, which the pumped event queue drains. GitHub let through after this answers after the
  /// mirror, within the grace. Bounded, so that code that never asks the mirror fails here rather than hangs.
  Future<void> mirrorTakenIn() async {
    await adapter.mirrorAnswered.future.timeout(_quick);
    await pumpEventQueue();
  }

  /// Lets a grace started by an answer already handed over run out: the answer is taken in first (see
  /// [mirrorTakenIn]), so a grace timer set then is due before this wait's own timer, whatever the machine's speed.
  Future<void> graceRunOut() async {
    await pumpEventQueue();
    await Future<void>.delayed(_grace * 2);
  }

  Map<String, Object?> listing({String version = '1.63.0', String? sha256, String changelog = 'update'}) => {
    'version': version,
    'versionCode': 182,
    'changelog': changelog,
    'assets': {
      'tsdm_client-universal.apk': {'size': _bytes.length, 'sha256': sha256 ?? digest},
      'tsdm_client-windows.zip': {'size': _bytes.length, 'sha256': sha256 ?? digest},
    },
  };

  group('the check', () {
    const github = {'version': '1.63.0', 'versionCode': 182, 'changelog': 'github'};

    UpdateCubit cubit(
      AsyncEither<Object?> Function() githubInfo, {
      UpdateChannel channel = UpdateChannel.auto,
      Duration grace = _grace,
    }) => UpdateCubit(
      download: UpdateDownloadCubit(supported: false),
      mirror: CloudreveMirror(dio: Dio()..httpClientAdapter = adapter),
      githubVersionInfo: githubInfo,
      channel: channel,
      githubGrace: grace,
    );

    /// GitHub's answer once [answer] completes: its version when with true, a failure when with false; never when
    /// [answer] never completes (GitHub hangs).
    AsyncEither<Object?> Function() githubOn(Future<bool> answer) =>
        () => TaskEither(
          () async => await answer ? const Right<AppException, Object?>(github) : Left(HttpRequestFailedException(503)),
        );

    test("GitHub hangs: the mirror's answer once the grace is over, well before GitHub would time out", () async {
      adapter.mirrorInfo = listing(changelog: 'mirror');
      final updates = cubit(githubOn(Completer<bool>().future));
      final watch = Stopwatch()..start();
      await updates.checkUpdate(notice: false).timeout(_quick);
      expect(watch.elapsed, lessThan(_quick));
      expect(updates.state.latestVersionInfo?.changelog, 'mirror');
      expect(updates.state.loading, isFalse);
      await updates.close();
    });

    test("GitHub answering within the grace after the mirror's answer decides", () async {
      adapter.mirrorInfo = listing(changelog: 'mirror');
      final answer = Completer<bool>();
      final updates = cubit(githubOn(answer.future), grace: _longGrace);
      final checking = updates.checkUpdate(notice: false);
      await mirrorTakenIn();
      answer.complete(true);
      await checking.timeout(_quick);
      expect(updates.state.latestVersionInfo?.changelog, 'github');
      await updates.close();
    });

    test("a slow mirror: the grace starts at the mirror's answer, not at the call", () async {
      // The mirror answers only after a wait longer than the grace; GitHub right after the mirror's answer is taken
      // in: within the grace counted from that answer, past a grace counted from the call.
      adapter
        ..mirrorHeld = Completer<void>()
        ..mirrorInfo = listing(changelog: 'mirror');
      final answer = Completer<bool>();
      final updates = cubit(githubOn(answer.future), grace: _midGrace);
      final checking = updates.checkUpdate(notice: false);
      await Future<void>.delayed(_midGrace + const Duration(milliseconds: 200));
      adapter.mirrorHeld!.complete();
      await mirrorTakenIn();
      answer.complete(true);
      await checking.timeout(_quick);
      expect(updates.state.latestVersionInfo?.changelog, 'github');
      await updates.close();
    });

    test("GitHub answering after the grace: the mirror's answer, the late one dropped (no second emit)", () async {
      adapter.mirrorInfo = listing(changelog: 'mirror');
      final answer = Completer<bool>();
      final updates = cubit(githubOn(answer.future));
      final shown = <String?>[];
      final heard = updates.stream.listen((s) => shown.add(s.latestVersionInfo?.changelog));
      await updates.checkUpdate(notice: false).timeout(_quick);
      expect(updates.state.latestVersionInfo?.changelog, 'mirror');
      // GitHub answers only now, after the result; nothing it does from here waits for a timer.
      answer.complete(true);
      await pumpEventQueue();
      expect(updates.state.latestVersionInfo?.changelog, 'mirror');
      expect(shown.whereType<String>(), ['mirror']);
      await heard.cancel();
      await updates.close();
    });

    test('GitHub failing late, after the mirror was taken, is no unhandled error', () async {
      adapter.mirrorInfo = listing(changelog: 'mirror');
      final goAway = Completer<void>();
      final updates = cubit(
        () => TaskEither(() async {
          await goAway.future;
          throw StateError('GitHub went away');
        }),
      );
      await updates.checkUpdate(notice: false).timeout(_quick);
      expect(updates.state.latestVersionInfo?.changelog, 'mirror');
      goAway.complete();
      // An unhandled error in this zone would fail the test; it would surface on the microtasks drained here.
      await pumpEventQueue();
      await updates.close();
    });

    test("GitHub failing within the grace: the mirror's answer", () async {
      adapter.mirrorInfo = listing(changelog: 'mirror');
      final answer = Completer<bool>();
      final updates = cubit(githubOn(answer.future), grace: _longGrace);
      final checking = updates.checkUpdate();
      await mirrorTakenIn();
      answer.complete(false);
      await checking.timeout(_quick);
      expect(updates.state.latestVersionInfo?.changelog, 'mirror');
      expect(updates.state.notice, isFalse);
      await updates.close();
    });

    test("nothing from the mirror: GitHub's answer, however long it takes", () async {
      // No `version.json` on the mirror. GitHub answers only once a grace started at the mirror's answer is over.
      final answer = Completer<bool>();
      final updates = cubit(githubOn(answer.future));
      final checking = updates.checkUpdate(notice: false);
      await mirrorTakenIn();
      await graceRunOut();
      answer.complete(true);
      await checking.timeout(_quick);
      expect(updates.state.latestVersionInfo?.changelog, 'github');
      await updates.close();
    });

    test('neither: the failure notice', () async {
      final updates = cubit(githubOn(Future.value(false)));
      await updates.checkUpdate().timeout(_quick);
      expect(updates.state.latestVersionInfo, isNull);
      expect(updates.state.notice, isTrue);
      expect(updates.state.loading, isFalse);
      await updates.close();
    });

    test('GitHub only: a hanging GitHub is waited for, the mirror never answers for it', () async {
      adapter.mirrorInfo = listing(changelog: 'mirror');
      final answer = Completer<bool>();
      final updates = cubit(githubOn(answer.future), channel: UpdateChannel.github);
      var done = false;
      final checking = updates.checkUpdate(notice: false).whenComplete(() => done = true);
      await graceRunOut();
      expect(done, isFalse, reason: 'waits for GitHub');
      answer.complete(true);
      await checking.timeout(_quick);
      expect(updates.state.latestVersionInfo?.changelog, 'github');
      expect(adapter.fetched, isEmpty);
      await updates.close();
    });

    test('mirror only: unchanged, GitHub is not asked', () async {
      adapter.mirrorInfo = listing(changelog: 'mirror');
      var asked = 0;
      final updates = cubit(() {
        asked++;
        return githubOn(Completer<bool>().future)();
      }, channel: UpdateChannel.mirror);
      await updates.checkUpdate(notice: false).timeout(_quick);
      expect(updates.state.latestVersionInfo?.changelog, 'mirror');
      expect(asked, 0);
      await updates.close();
    });
  });

  group('the download', () {
    ReleaseUpdateRepository repository(UpdateTarget target, {Duration grace = _grace}) => ReleaseUpdateRepository(
      dio: Dio()..httpClientAdapter = adapter,
      installer: _Installer(directory.path, target),
      mirror: CloudreveMirror(dio: Dio()..httpClientAdapter = adapter),
      githubGrace: grace,
    );

    Future<DownloadedUpdate> download(
      UpdateTarget target, {
      UpdateChannel channel = UpdateChannel.auto,
      Duration grace = _grace,
      CancelToken? cancelToken,
    }) => (repository(target, grace: grace)..channel = channel).download(
      _info,
      cancelToken: cancelToken ?? CancelToken(),
      onProgress: (_, _) {},
      onVerifying: () {},
    );

    Matcher fails(UpdateDownloadFailure failure) =>
        throwsA(isA<UpdateDownloadException>().having((error) => error.failure, 'failure', failure));

    test("Android, GitHub hangs: the mirror's listing once the grace is over, quickly", () async {
      adapter
        ..githubHangs = true
        ..mirrorInfo = listing();
      final watch = Stopwatch()..start();
      final result = await download(UpdateTarget.android).timeout(_quick);
      expect(watch.elapsed, lessThan(_quick));
      expect(adapter.fetched, ['mirror version.json', 'mirror v1.63.0/tsdm_client-universal.apk']);
      expect(await File(result.path).readAsBytes(), _bytes);
    });

    test("Android, GitHub answering within the grace: GitHub's size and digest", () async {
      // The listing names a digest the bytes do not have: taken, it would fail the download.
      adapter
        ..githubHeld = Completer<void>()
        ..mirrorInfo = listing(sha256: '0' * 64);
      final pending = download(UpdateTarget.android, grace: _longGrace);
      await mirrorTakenIn();
      adapter.githubHeld!.complete();
      final result = await pending.timeout(_quick);
      expect(await File(result.path).readAsBytes(), _bytes);
    });

    test("Android, a slow mirror: the grace starts at the listing's answer, not at the call", () async {
      // The listing comes only after a wait longer than the grace; GitHub right after it is taken in: within the
      // grace counted from the listing. The listing's digest is wrong: taken, it would fail the download.
      adapter
        ..mirrorHeld = Completer<void>()
        ..githubHeld = Completer<void>()
        ..mirrorInfo = listing(sha256: '0' * 64);
      final pending = download(UpdateTarget.android, grace: _midGrace);
      await Future<void>.delayed(_midGrace + const Duration(milliseconds: 200));
      adapter.mirrorHeld!.complete();
      await mirrorTakenIn();
      adapter.githubHeld!.complete();
      final result = await pending.timeout(_quick);
      expect(await File(result.path).readAsBytes(), _bytes);
    });

    test("Android, GitHub answering after the grace: the mirror's listing was taken", () async {
      // GitHub is held for good: whatever the download ends with came without it.
      adapter
        ..githubHeld = Completer<void>()
        ..mirrorInfo = listing(sha256: '0' * 64);
      await expectLater(download(UpdateTarget.android).timeout(_quick), fails(UpdateDownloadFailure.integrity));
    });

    test('Android, GitHub answering 404 within the grace: no such release, the listing notwithstanding', () async {
      adapter
        ..githubHeld = Completer<void>()
        ..githubStatus = 404
        ..mirrorInfo = listing();
      final pending = download(UpdateTarget.android, grace: _longGrace);
      await mirrorTakenIn();
      adapter.githubHeld!.complete();
      await expectLater(pending.timeout(_quick), fails(UpdateDownloadFailure.releaseUnavailable));
      expect(adapter.fetched, ['mirror version.json']);
    });

    test('Android, GitHub refusing before the listing came: the listing, as the fallback always took it', () async {
      // The long grace: GitHub's refusal is heard while the grace runs too, whichever way the two cross.
      adapter
        ..githubDown = true
        ..mirrorHeld = Completer<void>()
        ..mirrorInfo = listing();
      final pending = download(UpdateTarget.android, grace: _longGrace);
      await adapter.githubAsked.future.timeout(_quick);
      await pumpEventQueue();
      adapter.mirrorHeld!.complete();
      final result = await pending.timeout(_quick);
      expect(await File(result.path).readAsBytes(), _bytes);
      expect(adapter.fetched, ['mirror version.json', 'mirror v1.63.0/tsdm_client-universal.apk']);
    });

    test('Android, the mirror lists another release: GitHub is waited for, however long', () async {
      adapter
        ..githubHeld = Completer<void>()
        ..mirrorInfo = listing(version: '1.62.3');
      final pending = download(UpdateTarget.android);
      await mirrorTakenIn();
      await graceRunOut();
      adapter.githubHeld!.complete();
      final result = await pending.timeout(_quick);
      expect(await File(result.path).readAsBytes(), _bytes);
      expect(adapter.fetched, ['mirror version.json', 'mirror v1.63.0/tsdm_client-universal.apk']);
    });

    test('the cancel token ends the wait for both', () async {
      adapter
        ..githubHangs = true
        ..mirrorHangs = true;
      final cancel = CancelToken();
      final pending = download(UpdateTarget.android, cancelToken: cancel);
      await adapter.githubAsked.future.timeout(_quick);
      await pumpEventQueue();
      cancel.cancel();
      await expectLater(
        pending.timeout(_quick),
        throwsA(isA<DioException>().having(CancelToken.isCancel, 'cancelled', isTrue)),
      );
      // Nothing left behind surfaces as an unhandled error: it would on the microtasks drained here.
      await pumpEventQueue();
    });

    test('the cancel token still ends a download that took the listing while GitHub hangs', () async {
      adapter
        ..githubHangs = true
        ..mirrorInfo = listing();
      final cancel = CancelToken();
      final result = await download(UpdateTarget.android, cancelToken: cancel).timeout(_quick);
      expect(await File(result.path).readAsBytes(), _bytes);
      // The request to GitHub left behind ends with the token, its error unheard.
      cancel.cancel();
      await pumpEventQueue();
    });

    /// The download is not over once any listing the mirror handed over was taken in and a grace started then ran
    /// out; then [cancel] ends it.
    Future<void> stillWaiting(Future<DownloadedUpdate> pending, CancelToken cancel) async {
      var done = false;
      unawaited(pending.then((_) => done = true, onError: (Object _) => done = true));
      await graceRunOut();
      expect(done, isFalse, reason: 'waits for GitHub');
      cancel.cancel();
      await expectLater(pending, throwsA(isA<DioException>()));
    }

    test('Windows waits for GitHub: never on the listing alone', () async {
      adapter
        ..githubHangs = true
        ..mirrorInfo = listing();
      final cancel = CancelToken();
      await stillWaiting(download(UpdateTarget.windows, cancelToken: cancel), cancel);
      expect(adapter.fetched, isEmpty, reason: 'the listing is not even asked');
    });

    test('GitHub only: a hanging GitHub is waited for', () async {
      adapter
        ..githubHangs = true
        ..mirrorInfo = listing();
      final cancel = CancelToken();
      await stillWaiting(download(UpdateTarget.android, channel: UpdateChannel.github, cancelToken: cancel), cancel);
      expect(adapter.fetched, isEmpty);
    });

    test('mirror only on Android: unchanged, GitHub is not asked', () async {
      adapter
        ..githubHangs = true
        ..mirrorInfo = listing();
      await download(UpdateTarget.android, channel: UpdateChannel.mirror).timeout(_quick);
      expect(adapter.githubRequests, 0);
    });
  });
}
