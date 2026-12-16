// The GitHub workflows: what runs in them, read from their text (they cannot run here).
//
// The release packed its Linux tarball and Windows zip with a third-party action taken from its moving master branch,
// in a job holding a token that may write the release and after the request signing key of the build was written to
// the runner: whatever that branch held next ran with both. The archives are made with the runner's own tar and
// 7-Zip now, and the test build packs them on pull requests too, so a change to the packing is tried before a
// release needs it.
//
// Six of the Kotlin test classes ran only in test_build's Build Android, which pull requests never run: every class
// runs on pull requests now, in scripts/browser-routing-tests or, when it needs Flutter, in the app's own project.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) => File(path).readAsStringSync();

/// The step named [name] of [workflow]: from its `- name:` line to the next step or job.
String _step(String workflow, String name) {
  final start = workflow.indexOf('      - name: $name\n');
  expect(start, isNonNegative, reason: 'step $name not found');
  final next = RegExp(r'\n {0,6}- |\n  [a-z]').firstMatch(workflow.substring(start + 1));
  return next == null ? workflow.substring(start) : workflow.substring(start, start + 1 + next.start);
}

void main() {
  final workflows = Directory('.github/workflows').listSync().whereType<File>().where((f) => f.path.endsWith('.yml'));

  test('no action is taken from a branch: a tag or a commit, or the repository itself', () {
    expect(workflows, isNotEmpty);
    for (final file in workflows) {
      for (final line in file.readAsLinesSync()) {
        final uses = RegExp(r'^\s*-?\s*uses:\s*(\S+)').firstMatch(line)?.group(1);
        if (uses == null || uses.startsWith('./')) {
          continue;
        }
        expect(uses, contains('@'), reason: '${file.path}: $line');
        expect(uses.split('@').last, isNot(anyOf('master', 'main')), reason: '${file.path}: $line');
      }
    }
  });

  for (final path in ['.github/workflows/release_build.yml', '.github/workflows/test_build.yml']) {
    group(path, () {
      final workflow = _read(path);

      test("packs with the runner's own tools, the archives named and rooted as before", () {
        expect(workflow, isNot(contains('zip-release')));
        final linux = _step(workflow, 'Pack Linux tarball');
        expect(linux, contains('working-directory: build/linux/x64/release\n'));
        expect(linux, contains('tar -czf tsdm_client-linux.tar.gz tsdm_client\n'));
        final windows = _step(workflow, 'Pack Windows tarball');
        expect(windows, contains('shell: pwsh\n'));
        expect(windows, contains('working-directory: build/windows/x64/runner\n'));
        expect(windows, contains('7z a -tzip tsdm_client-windows.zip tsdm_client\n'));
        expect(windows, contains(r'if ($LASTEXITCODE -ne 0)'));
      });
    });
  }

  test('the test build packs on pull requests too', () {
    final workflow = _read('.github/workflows/test_build.yml');
    for (final name in ['Pre Packing', 'Pack Linux tarball', 'Pack Windows tarball']) {
      final step = _step(workflow, name);
      final condition = RegExp(r'\n\s+if: (.*)\n').firstMatch(step)?.group(1);
      if (condition != null) {
        expect(condition, contains("github.event_name == 'pull_request'"), reason: name);
      }
    }
  });

  group('every Kotlin test runs on pull requests', () {
    final workflow = _read('.github/workflows/browser_routing_test.yml');
    final gradle = _read('scripts/browser-routing-tests/build.gradle');

    test('each test class is copied into the browser routing project or run by the app unit tests job', () {
      final testLine = gradle.split('\n').firstWhere((l) => l.contains("from('../../android/app/src/test/kotlin')"));
      final copied = RegExp(
        r"'\*\*/([^']+)'",
      ).allMatches(testLine).map((m) => RegExp('^${RegExp.escape(m.group(1)!).replaceAll(r'\*', '.*')}\$')).toList();
      final step = _step(workflow, 'Test background sync guard, shortcuts, pinned shortcuts and app icon');
      final inApp = RegExp(r'--tests kzs\.th000\.tsdm_client\.(\w+)').allMatches(step).map((m) => m.group(1)).toSet();
      expect(step, contains('gradle :app:testDebugUnitTest'));

      final classes = Directory(
        'android/app/src/test/kotlin/kzs/th000/tsdm_client',
      ).listSync().whereType<File>().map((f) => f.uri.pathSegments.last).where((name) => name.endsWith('Test.kt'));
      expect(classes, isNotEmpty);
      for (final file in classes) {
        final name = file.substring(0, file.length - '.kt'.length);
        expect(
          copied.any((p) => p.hasMatch(file)) || inApp.contains(name),
          isTrue,
          reason: '$name runs on no pull request',
        );
      }
      for (final name in inApp) {
        expect(classes, contains('$name.kt'), reason: 'the app unit tests job names $name, which is not a test class');
      }
    });

    test('runs for every Kotlin source and test, on pull requests and on master', () {
      final pull = workflow.substring(workflow.indexOf('  pull_request:'), workflow.indexOf('  push:'));
      final push = workflow.substring(workflow.indexOf('  push:'), workflow.indexOf('  workflow_dispatch:'));
      for (final paths in [pull, push]) {
        expect(paths, contains("- 'android/app/src/main/kotlin/**'"));
        expect(paths, contains("- 'android/app/src/test/kotlin/**'"));
        expect(paths, contains("- '.github/workflows/browser_routing_test.yml'"));
        // The app job builds the plugins' Android projects: a change of the submodule's pointer, or of a dependency.
        expect(paths, contains("- 'pubspec.yaml'"));
        expect(paths, contains("- 'packages/flutter_avif'"));
      }
    });

    test('builds with the Flutter of the other workflows', () {
      String version(String workflow) => RegExp('CI_FLUTTER_VERSION: "([^"]+)"').firstMatch(workflow)!.group(1)!;
      expect(version(workflow), version(_read('.github/workflows/test.yml')));
    });
  });
}
