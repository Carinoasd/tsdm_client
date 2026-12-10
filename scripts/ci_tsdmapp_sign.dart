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
/// Without the secret (a pull request from a fork, a repository without it) nothing is written and the build is the
/// same as before: an app that signs nothing. Nothing of the keys is printed; each is masked in the log anyway.
///
/// Usage: `dart scripts/ci_tsdmapp_sign.dart <defines.json>`
Future<int> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: dart scripts/ci_tsdmapp_sign.dart <defines.json>');
    return 2;
  }
  final master = (Platform.environment['TSDMAPP_SIGN_MASTER'] ?? '').trim().toLowerCase();
  if (master.isEmpty) {
    stdout.writeln('TSDMAPP_SIGN_MASTER not set: this build does not sign its requests');
    return 0;
  }
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(master)) {
    stderr.writeln('TSDMAPP_SIGN_MASTER is not 64 hex digits');
    return 1;
  }
  final version = RegExp(
    r'^version:\s*\S+\+([0-9]+)\s*$',
    multiLine: true,
  ).firstMatch(await File('pubspec.yaml').readAsString());
  final kid = version?.group(1);
  if (kid == null || !RegExp(r'^[1-9][0-9]{0,8}$').hasMatch(kid)) {
    stderr.writeln('no build number in pubspec.yaml');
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
    stdout.writeln('::add-mask::$secret');
  }

  final out = File(args.single);
  await out.writeAsString(jsonEncode({'TSDMAPP_SIGN_KID': kid, 'TSDMAPP_SIGN_KEY': packed}));
  final githubEnv = Platform.environment['GITHUB_ENV'];
  if (githubEnv != null && githubEnv.isNotEmpty) {
    await File(
      githubEnv,
    ).writeAsString('TSDMAPP_SIGN_ARGS=--dart-define-from-file=${out.path}\n', mode: FileMode.append);
  }
  stdout.writeln('request signing key of build $kid written');
  return 0;
}

List<int> _bytes(String hex) => [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];

String _hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
