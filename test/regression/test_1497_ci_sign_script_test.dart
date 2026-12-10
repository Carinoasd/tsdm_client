// The CI step that puts the request signing key into the builds (`scripts/ci_tsdmapp_sign.dart`, plugin tsdmapp
// 4.6.0): every error fails the step, a release build fails without the secret too (checked before the release is
// published), and only manual test builds sign.
//
// What `main` returns is not the exit code of a Dart program. The script used to return its error codes from `main`,
// so a malformed secret, or a pubspec without a build number, ended with 0: the release went on without the key, every
// check green.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../scripts/ci_tsdmapp_sign.dart' as sign;

// The plugin's published test vector (spec 4.6.0), as in test_1449: a master key of bytes 0..31, build 188.
const _master = '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f';
const _key188 = '456cfa02a7a29ad5420cb9d464ea25077961d5e183d5056569c10c44eef951a0';

String _hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

List<int> _bytes(String hex) => [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];

void main() {
  late Directory dir;
  late File pubspec;
  late File defines;
  late File githubEnv;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tsdmapp_sign_');
    pubspec = File('${dir.path}/pubspec.yaml')..writeAsStringSync('name: example\nversion: 1.67.0+188\n');
    defines = File('${dir.path}/defines.json');
    githubEnv = File('${dir.path}/github_env')..writeAsStringSync('');
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<int> run(List<String> args, {String? master}) => sign.writeSigningKey(
    args,
    {'GITHUB_ENV': githubEnv.path, 'TSDMAPP_SIGN_MASTER': ?master},
    pubspec: pubspec,
    out: out,
    err: err,
  );

  /// Nothing reached the build: no defines file, nothing added to `GITHUB_ENV`.
  void expectNothingWritten() {
    expect(defines.existsSync(), isFalse);
    expect(githubEnv.readAsStringSync(), isEmpty);
  }

  group('exit code', () {
    test('the key written: 0, the defines of the build and its flutter build arguments', () async {
      expect(await run([defines.path], master: _master), 0);

      final json = jsonDecode(defines.readAsStringSync()) as Map<String, dynamic>;
      expect(json['TSDMAPP_SIGN_KID'], '188');
      final packedHex = json['TSDMAPP_SIGN_KEY'] as String;
      final packed = _bytes(packedHex);
      expect(packed, hasLength(64), reason: 'a random mask, then the key xor the mask');
      expect(_hex([for (var i = 0; i < 32; i++) packed[i] ^ packed[i + 32]]), _key188);
      expect(githubEnv.readAsStringSync(), 'TSDMAPP_SIGN_ARGS=--dart-define-from-file=${defines.path}\n');
      expect(err.toString(), isEmpty);

      // GitHub hides a value in the log only once it was given to ::add-mask::, so each secret is masked before the
      // step says it is done: the master, the key, and the packed key of the defines file with both its halves.
      final printed = out.toString();
      final done = printed.indexOf('request signing key of build 188 written');
      expect(done, isNonNegative);
      final secrets = [_master, _key188, packedHex, packedHex.substring(0, 64), packedHex.substring(64)];
      for (final (i, secret) in secrets.indexed) {
        final mask = printed.indexOf('::add-mask::$secret\n');
        expect(mask, isNonNegative, reason: 'secret $i masked');
        expect(mask, lessThan(done), reason: 'secret $i masked first');
      }
      // Nothing else prints them.
      for (final line in printed.split('\n').where((line) => !line.startsWith('::add-mask::'))) {
        expect(secrets.where(line.contains), isEmpty, reason: line);
      }
    });

    test('the key written with --require: 0', () async {
      expect(await run(['--require', defines.path], master: _master.toUpperCase()), 0);
      expect(jsonDecode(defines.readAsStringSync()), containsPair('TSDMAPP_SIGN_KID', '188'));
    });

    test('no secret: 0 and an unsigned build, except with --require (a release): 1', () async {
      expect(await run([defines.path]), 0);
      expect(out.toString(), contains('TSDMAPP_SIGN_MASTER not set'));
      expectNothingWritten();

      expect(await run(['--require', defines.path]), 1);
      expect(await run(['--require', defines.path], master: '  '), 1, reason: 'blank is not set');
      expect(err.toString(), contains('a release must sign its requests'));
      expectNothingWritten();
    });

    test('a malformed secret: 1, with or without --require', () async {
      for (final master in [_master.substring(1), '0x$_master', '${_master.substring(2)}zz']) {
        expect(await run([defines.path], master: master), 1, reason: master);
        expect(await run(['--require', defines.path], master: master), 1, reason: master);
      }
      expect(err.toString(), contains('TSDMAPP_SIGN_MASTER is not 64 hex digits'));
      expect('$out$err', isNot(contains(_master.substring(2))), reason: 'nothing of a malformed secret printed');
      expectNothingWritten();
    });

    test('no build number in the pubspec: 1', () async {
      for (final version in ['1.67.0', '1.67.0+0', '1.67.0+abc']) {
        pubspec.writeAsStringSync('name: example\nversion: $version\n');
        expect(await run([defines.path], master: _master), 1, reason: version);
      }
      expect(err.toString(), contains('no build number in pubspec.yaml'));
      expect('$out$err', isNot(contains(_master)), reason: 'nothing of the secret printed');
      expectNothingWritten();
    });

    test('wrong arguments: 2', () async {
      for (final args in [
        <String>[],
        ['--require'],
        [defines.path, '${dir.path}/other.json'],
        ['--requir', defines.path],
        ['--force'],
      ]) {
        expect(await run(args, master: _master), 2, reason: '$args');
      }
      expect(err.toString(), contains('usage: dart scripts/ci_tsdmapp_sign.dart [--require] <defines.json>'));
      expect('$out$err', isNot(contains(_master)), reason: 'nothing of the secret printed');
      expectNothingWritten();
    });

    test('main sets the exit code of the process instead of returning it', () async {
      addTearDown(() => exitCode = 0);
      // Wrong arguments fail before the environment or the pubspec is read.
      await sign.main(const []);
      expect(exitCode, 2);
    });
  });

  group('workflows', () {
    test(
      'the release job checks the secret and the build number before it publishes the release',
      () {
        final lines = File('.github/workflows/release_build.yml').readAsLinesSync();
        int step(String name) => lines.indexWhere((line) => line.trim() == '- name: $name');
        final check = step('Check request signing inputs');
        expect(check, isNonNegative);
        expect(check, lessThan(step('Create release')), reason: 'the build jobs, which sign, run after the release');

        // The step's commands: the lines under its `run: |`, indented deeper than it. Run them as the runner does.
        final run = lines.indexWhere((line) => line.trim() == 'run: |', check);
        final indent = lines[run].indexOf('run:');
        final script = lines
            .skip(run + 1)
            .takeWhile((line) => line.trim().isEmpty || line.indexOf(RegExp(r'\S')) > indent)
            .join('\n');
        int exitOf(String? master, String version) {
          pubspec.writeAsStringSync('name: example\nversion: $version\n');
          return Process.runSync(
            'bash',
            ['-c', script],
            workingDirectory: dir.path,
            environment: {'PATH': Platform.environment['PATH'] ?? '/usr/bin:/bin', 'TSDMAPP_SIGN_MASTER': ?master},
            includeParentEnvironment: false,
          ).exitCode;
        }

        expect(exitOf(_master, '1.67.0+188'), 0);
        expect(exitOf(_master.toUpperCase(), '1.67.0+188'), 0);
        expect(exitOf(' $_master\n', '1.67.0+188'), 0, reason: 'the script trims the secret too');
        for (final master in [null, '', '  ', _master.substring(1), '0x$_master', '${_master.substring(2)}zz']) {
          expect(exitOf(master, '1.67.0+188'), 1, reason: '$master');
        }
        for (final version in ['1.67.0', '1.67.0+0', '1.67.0+abc', '1.67.0+0188']) {
          expect(exitOf(_master, version), 1, reason: version);
        }
      },
      skip: Platform.isWindows ? 'runs the step with bash' : false,
    );

    test('every release build requires the key', () {
      // Every line that names the script outside a comment runs it.
      final calls = File('.github/workflows/release_build.yml')
          .readAsLinesSync()
          .where((line) => line.contains('ci_tsdmapp_sign.dart') && !line.trimLeft().startsWith('#'))
          .toList();
      expect(calls, hasLength(4), reason: 'the jobs of linux, android, windows, and macos with ios');
      for (final call in calls) {
        expect(call, contains('dart scripts/ci_tsdmapp_sign.dart --require "'));
      }
    });

    test('test builds sign on manual runs only, and never require the key', () {
      final steps = File('.github/workflows/test_build.yml')
          .readAsStringSync()
          .split('      - name: Request signing key\n')
          .skip(1)
          .map((rest) => rest.split('      - ').first)
          .toList();
      expect(steps, hasLength(4), reason: 'the jobs of linux, android, windows, and macos with ios');
      for (final step in steps) {
        expect(step, contains(r"if: ${{ github.event_name == 'workflow_dispatch' }}"));
        expect(step, contains('dart scripts/ci_tsdmapp_sign.dart "'));
      }
    });
  });
}
