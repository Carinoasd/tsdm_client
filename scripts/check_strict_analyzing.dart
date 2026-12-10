// Printing as output.
// ignore_for_file: avoid_print

import 'dart:io';

const analysisOptionsLightweight = './analysis_options.yaml';
const analysisOptionsLightweightBackup = './analysis_options.yaml.bak';
const analysisOptionsStrict = './analysis_options.strict.yaml';

Future<void> main() async {
  final lightWeightOptionsFile = File(analysisOptionsLightweight);
  final strictOptionsFile = File(analysisOptionsStrict);
  if (!lightWeightOptionsFile.existsSync() || !strictOptionsFile.existsSync()) {
    print('failed to run strict check: analysis options file not exists');
    // Dart ignores the value `main` returns: this used to `return 1`, exit with 0 and pass CI's analyzing step.
    exitCode = 1;
    return;
  }

  // Backup options.
  await lightWeightOptionsFile.copy(analysisOptionsLightweightBackup);
  await strictOptionsFile.copy(analysisOptionsLightweight);

  // Analyzing
  final p = await Process.run('dart', ['analyze', '--fatal-warnings', '--fatal-infos', 'lib']);

  final ret = p.exitCode;
  stdout.write(p.stdout);
  stderr.write(p.stderr);
  if (ret != 0) {
    stderr.writeln('strict check no passed, ret=$ret');
  }

  // Restore options.
  await File(analysisOptionsLightweightBackup).rename(lightWeightOptionsFile.path);

  exit(ret);
}
