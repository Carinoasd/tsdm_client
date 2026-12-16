/// The Dart scripts of the repository exit with a non-zero code when they fail, so the CI step that runs them fails:
///
/// 1. `Makefile.dart` (the Precompile step of every workflow): an unknown argument fails, as a failed build_runner,
///    gitsumu or drift schema dump does;
/// 2. `scripts/check_strict_analyzing.dart` (the analyzing step of test.yml): missing analysis options fail;
/// 3. `scripts/check_extra_lints.dart` (the extra lints step of test.yml): no arguments fail, and so does an
///    `IconButton` without a tooltip (no name for a screen reader); it found them and still ended with 0, and no workflow
///    ran it, so the buttons of the collection rating, the moderation date fields and others went unnamed.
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

  group('check_extra_lints.dart: an icon button without a tooltip', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('extra_lints_'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<int> check(String source) async {
      File('${dir.path}/a.dart').writeAsStringSync(source);
      exitCode = 0;
      await extra_lints.main([dir.path]);
      return exitCode;
    }

    test('exits non-zero', () async {
      expect(await check('final a = [\n  IconButton(\n    icon: icon,\n    onPressed: null,\n  ),\n];\n'), isNonZero);
      expect(await check('final a = IconButton(icon: icon, onPressed: null);\n'), isNonZero);
      // A one-line call in a ternary ends the line with `)`: it slipped past as the start of a multi-line call.
      expect(
        await check('final a = b\n    ? IconButton(icon: icon, onPressed: () => f(null))\n    : null;\n'),
        isNonZero,
      );
    });

    test('exits with 0 with a tooltip, or one marked as never shown', () async {
      expect(await check('final a = [\n  IconButton(\n    tooltip: name,\n    icon: icon,\n  ),\n];\n'), 0);
      expect(await check('final a = IconButton(icon: icon, tooltip: name);\n'), 0);
      expect(await check('final a = b\n    ? IconButton(icon: icon, tooltip: name)\n    : null;\n'), 0);
      expect(await check('${extra_lints.noTooltipMarker}\nfinal a = IconButton(icon: icon);\n'), 0);
    });

    test('every icon button in lib is named, as the CI step checks', () async {
      exitCode = 0;
      await extra_lints.main(['lib']);
      expect(exitCode, 0);
    });

    test('test.yml runs it on lib', () {
      expect(
        File('.github/workflows/test.yml').readAsStringSync(),
        contains('dart ./scripts/check_extra_lints.dart lib'),
      );
    });
  });
}
