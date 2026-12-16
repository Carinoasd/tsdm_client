// Printing as output.
// ignore_for_file: avoid_print

import 'dart:io';

/// The comment, on the line before an `IconButton(`, of a button that needs no tooltip (one never shown).
const noTooltipMarker = '// extra_lints: no-tooltip';

/// Problems found so far.
var _problems = 0;

void report(String filePath, int lineNumber) {
  _problems++;
  print('[lint]: missing tooltip at $filePath:$lineNumber');
}

/// Whether the parenthesis opened by the `IconButton(` at [start] closes on the same [line].
///
/// Parentheses inside string literals are counted too; a source line rarely has them next to an `IconButton`.
bool _closesOnSameLine(String line, int start) {
  var depth = 0;
  for (var i = start; i < line.length; i++) {
    if (line[i] == '(') {
      depth++;
    } else if (line[i] == ')') {
      depth--;
      if (depth == 0) {
        return true;
      }
    }
  }
  return false;
}

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    print('invalid args');
    // Dart ignores the value `main` returns; only `exitCode` (or `exit`) sets the exit code.
    exitCode = 1;
    return;
  }

  final rootDir = args.first;
  _problems = 0;

  for (final entry in Directory(rootDir).listSync(recursive: true)) {
    if (entry.statSync().type != FileSystemEntityType.file) {
      continue;
    }
    final entryPath = entry.path;
    if (!entryPath.endsWith('.dart') || ['.g.dart', '.mapper.dart', '.freezed.dart'].any(entryPath.endsWith)) {
      continue;
    }

    final dartLines = await File(entryPath).readAsLines();
    int? targetLine;
    // Assume the start end end of `IconButton` lines have the same indent.
    int? indent;
    bool? hasTooltip;
    for (final (lineNumber, line) in dartLines.indexed) {
      if (line.contains('IconButton(') && (lineNumber == 0 || !dartLines[lineNumber - 1].contains(noTooltipMarker))) {
        // Single line: the call closes on this line (`IconButton(...)` in a ternary ends the line with `)`, not `,`).
        if (line.endsWith(',') || line.endsWith(';') || _closesOnSameLine(line, line.indexOf('IconButton('))) {
          if (!line.contains('tooltip:')) {
            report(entryPath, lineNumber + 1);
            targetLine = null;
            indent = null;
            hasTooltip = false;
          }
          continue;
        }

        // Prepare for check.
        targetLine = lineNumber + 1;
        indent = line.indexOf('IconButton(');
        hasTooltip = false;
      }

      // Multi line.

      if (targetLine == null) {
        continue;
      }

      if (line.trim().startsWith('tooltip:')) {
        hasTooltip = true;
        continue;
      }

      if (line.startsWith('${''.padLeft(indent!)})')) {
        // Leave scope of IconButton.
        if (hasTooltip == false) {
          report(entryPath, targetLine);
        }

        targetLine = null;
        indent = null;
        hasTooltip = false;
      }
    }
  }

  // A CI step runs this: a problem fails it, as only the exit code tells.
  if (_problems > 0) {
    print('[lint]: $_problems problem(s) found');
    exitCode = 1;
  }
}
