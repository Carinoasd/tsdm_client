import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

/// Prepares the request signing key of this build for `flutter build` (forum plugin tsdmapp 4.6.0, see
/// `lib/shared/providers/net_client_provider/request_sign.dart`).
///
/// Reads the forum's master key from `TSDMAPP_SIGN_MASTER` (64 hex digits, a secret of the repository) and the build
/// number from `pubspec.yaml`, derives the key of this build (`HMAC-SHA256(master, "tsdmapp-app-key-1\n" + kid)`) and
/// writes the dart defines to the file named by the first argument: `TSDMAPP_SIGN_KID`, and `TSDMAPP_SIGN_KEY` as a
/// random mask followed by the key xor the mask. Then adds `TSDMAPP_SIGN_ARGS=--dart-define-from-file=<file>` to
/// `GITHUB_ENV`, which the build steps put on their `flutter build`.
///
/// Without the secret (a manual test build in a fork, a repository without it) nothing is written and the build is
/// the same as before: an app that signs nothing; pull request builds do not run this at all (`test_build.yml` signs
/// manual runs only). With `--require` (the release build) a missing secret is an error instead: a release must not go
/// out unsigned because the secret was renamed or removed. Nothing of the keys is printed; each is masked in the log
/// anyway.
///
/// Every error ends the process with a non-zero exit code, which fails the step and so the build. What `main` returns
/// is not the exit code of a Dart program: when this returned its error codes from `main`, a mistyped secret or a
/// pubspec without a build number ended with 0, and the build went on without the key, green.
///
/// Usage: `dart scripts/ci_tsdmapp_sign.dart [--require] <defines.json>`
Future<void> main(List<String> args) async {
  exitCode = await writeSigningKey(args, Platform.environment);
}

/// The work of [main], returning its exit code: 0 when the key was written, or when there is no secret and
/// `--require` is not given; 1 for a missing secret with `--require`, a malformed secret or no build number; 2 for
/// wrong arguments.
///
/// [environment] gives `TSDMAPP_SIGN_MASTER` and `GITHUB_ENV`, [pubspec] the build number; [out] and [err] take what
/// is printed (tests pass their own).
Future<int> writeSigningKey(
  List<String> args,
  Map<String, String> environment, {
  File? pubspec,
  StringSink? out,
  StringSink? err,
}) async {
  final stdOut = out ?? stdout;
  final stdErr = err ?? stderr;
  final require = args.contains('--require');
  final paths = [
    for (final arg in args)
      if (arg != '--require') arg,
  ];
  if (paths.length != 1 || paths.single.startsWith('-')) {
    stdErr.writeln('usage: dart scripts/ci_tsdmapp_sign.dart [--require] <defines.json>');
    return 2;
  }
  final master = (environment['TSDMAPP_SIGN_MASTER'] ?? '').trim().toLowerCase();
  if (master.isEmpty) {
    if (require) {
      stdErr.writeln('TSDMAPP_SIGN_MASTER not set: a release must sign its requests');
      return 1;
    }
    stdOut.writeln('TSDMAPP_SIGN_MASTER not set: this build does not sign its requests');
    return 0;
  }
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(master)) {
    stdErr.writeln('TSDMAPP_SIGN_MASTER is not 64 hex digits');
    return 1;
  }
  final version = RegExp(
    r'^version:\s*\S+\+([0-9]+)\s*$',
    multiLine: true,
  ).firstMatch(await (pubspec ?? File('pubspec.yaml')).readAsString());
  final kid = version?.group(1);
  if (kid == null || !RegExp(r'^[1-9][0-9]{0,8}$').hasMatch(kid)) {
    stdErr.writeln('no build number in pubspec.yaml');
    return 1;
  }

  final key = (await const DartHmac(DartSha256()).calculateMac(
    utf8.encode('tsdmapp-app-key-1\n$kid'),
    secretKey: SecretKeyData(_bytes(master)),
  )).bytes;
  final random = Random.secure();
  final mask = List<int>.generate(32, (_) => random.nextInt(256));
  final packed = _hex([...mask, for (var i = 0; i < 32; i++) key[i] ^ mask[i]]);
  for (final secret in [master, _hex(key), packed, packed.substring(0, 64), packed.substring(64)]) {
    stdOut.writeln('::add-mask::$secret');
  }

  final defines = File(paths.single);
  await defines.writeAsString(jsonEncode({'TSDMAPP_SIGN_KID': kid, 'TSDMAPP_SIGN_KEY': packed}));
  final githubEnv = environment['GITHUB_ENV'];
  if (githubEnv != null && githubEnv.isNotEmpty) {
    await File(
      githubEnv,
    ).writeAsString('TSDMAPP_SIGN_ARGS=--dart-define-from-file=${defines.path}\n', mode: FileMode.append);
  }
  stdOut.writeln('request signing key of build $kid written');
  return 0;
}

List<int> _bytes(String hex) => [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];

String _hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
