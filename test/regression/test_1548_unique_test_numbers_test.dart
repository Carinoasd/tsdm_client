// Every regression test has a number of its own: `test/regression/test_<number>_<topic>_test.dart`.
//
// A reference such as "test_<number>" in a commit message, a comment or a report names one file only while no other
// file carries that number, and the next free number can be told across branches only then. Numbers are compared as
// integers: leading zeros do not make a number of their own. Only the files directly in test/regression are
// numbered; helpers and fixtures there carry no number and are left out.
//
// When this fails after a merge, keep the number on the file added first and give the other one the next free
// number with `git mv`, updating every reference to it (comments, `_about` of samples, docs).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final _numbered = RegExp(r'^test_(\d+)_.+_test\.dart$');

/// The numbered test files of [dir], by number.
Map<int, List<String>> _filesByNumber(Directory dir) {
  final ret = <int, List<String>>{};
  for (final entity in dir.listSync(followLinks: false)) {
    if (entity is! File) {
      continue;
    }
    final name = entity.uri.pathSegments.last;
    final match = _numbered.firstMatch(name);
    if (match == null) {
      continue;
    }
    ret.putIfAbsent(int.parse(match[1]!), () => []).add(name);
  }
  return ret;
}

void main() {
  test('no two files of test/regression share a number', () {
    final byNumber = _filesByNumber(Directory('test/regression'));
    // A wrong directory or pattern would find nothing and pass for the wrong reason.
    expect(byNumber.length, greaterThan(100));

    final shared = byNumber.entries.where((e) => e.value.length > 1).toList()..sort((a, b) => a.key - b.key);
    expect(
      [for (final e in shared) '${e.key}: ${(e.value..sort()).join(', ')}'],
      isEmpty,
      reason: 'these numbers are used by more than one file; see the head of this file',
    );
  });
}
