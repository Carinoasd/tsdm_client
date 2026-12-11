/// The Dart scripts of the repository exit with a non-zero code when they fail, so the CI step that runs them fails:
///
/// 1. `Makefile.dart` (the Precompile step of every workflow): an unknown argument fails, as a failed build_runner,
///    gitsumu or drift schema dump does;
/// 2. `scripts/check_strict_analyzing.dart` (the analyzing step of test.yml): missing analysis options fail;
/// 3. `scripts/check_extra_lints.dart` (no workflow runs it): no arguments fail.
///
/// What `main` returns is not the exit code of a Dart program: only `exitCode` (or `exit`) sets it. These scripts
/// returned their failures from `main`, so they all ended with 0: a code generation failure showed up later as
/// compile errors, a failed drift schema export nowhere.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../Makefile.dart' as make;
import '../../scripts/check_extra_lints.dart' as extra_lints;
import '../../scripts/check_strict_analyzing.dart' as strict_analyzing;

void main() {
  // `exitCode` belongs to this test process: left set, it would be the next test's result before its script ran, and
  // the process's own exit code.
  tearDown(() => exitCode = 0);

  test('Makefile.dart: an unknown argument exits non-zero', () async {
    await make.main(['bogus']);
    expect(exitCode, isNonZero);
  });

  test('check_strict_analyzing.dart: missing analysis options exit non-zero', () async {
    // The script reads its options relative to the working directory: an empty one has neither, and nothing is
    // copied or analyzed.
    final dir = Directory.systemTemp.createTempSync('strict_analyzing_');
    final cwd = Directory.current;
    Directory.current = dir;
    try {
      await strict_analyzing.main();
    } finally {
      Directory.current = cwd;
      dir.deleteSync(recursive: true);
    }
    expect(exitCode, isNonZero);
  });

  test('check_extra_lints.dart: no arguments exit non-zero', () async {
    await extra_lints.main([]);
    expect(exitCode, isNonZero);
  });
}
