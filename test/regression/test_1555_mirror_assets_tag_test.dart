// `scripts/mirror_release.sh` with a tag `assets-<name>`: the files the app downloads when it needs them (the font of
// the PDF export, release `assets-fonts-1`) are copied to the release mirror, and nothing else there is touched.
//
// The script took app versions only: it read `version.json` at the tag and required its version to be the tag's, so
// the font could not be put on the mirror, and where GitHub is unreachable the PDF export never got its font.
//
// `gh` and `curl` are stand-ins here: a release kept in a folder, and a WebDAV server that is a folder. No network.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _fakeGh = '''
#!/usr/bin/env python3
import os, shutil, sys
fake, args = os.environ["FAKE_DIR"], sys.argv[1:]
if args[0] == "api":
    sys.stdout.write(open(f"{fake}/release.json").read())
elif args[:2] == ["release", "download"]:
    target = args[args.index("-D") + 1]
    for name in os.listdir(f"{fake}/assets"):
        shutil.copy(f"{fake}/assets/{name}", target)
else:
    sys.exit(f"fake gh: {args}")
''';

const _fakeCurl = r'''
#!/usr/bin/env python3
import os, shutil, sys, urllib.parse
fake, args = os.environ["FAKE_DIR"], sys.argv[1:]
opts, url, i = {}, None, 0
while i < len(args):
    a = args[i]
    if a in ("-u", "-X", "-T", "-o", "-w", "--retry"):
        opts[a] = args[i + 1]; i += 2
    elif a == "-H":
        opts.setdefault("-H", []).append(args[i + 1]); i += 2
    elif a.startswith("-"):
        i += 1
    else:
        url = a; i += 1
method = opts.get("-X", "PUT" if "-T" in opts else "GET")
rel = urllib.parse.unquote(urllib.parse.urlparse(url).path)[len("/dav/"):]
depth = next((h.split(":")[1].strip() for h in opts.get("-H", []) if h.startswith("Depth")), "")
open(f"{fake}/log", "a").write(f"{method} {rel}{' depth ' + depth if depth else ''}\n")
path = os.path.join(fake, "dav", rel)
out, code = "", 200
if method == "PUT":
    shutil.copy(opts["-T"], path)
elif method == "MKCOL":
    os.makedirs(path, exist_ok=True)
elif method == "DELETE":
    shutil.rmtree(path) if os.path.isdir(path) else os.remove(path)
elif method == "PROPFIND" and depth == "0":
    out = f"<d:getcontentlength>{os.path.getsize(path)}</d:getcontentlength>"
elif method == "PROPFIND":
    names = [""] + [n + "/" * os.path.isdir(os.path.join(path, n)) for n in sorted(os.listdir(path))]
    out = "".join(f"<d:href>/dav/{rel}{urllib.parse.quote(n)}</d:href>" for n in names)
elif os.path.isfile(path):
    out = open(path).read()
else:
    code = 404
if "-o" in opts and opts["-o"] != "/dev/null":
    open(opts["-o"], "w").write(out)
elif "-o" not in opts:
    sys.stdout.write(out)
if "-w" in opts:
    sys.stdout.write(str(code))
elif code != 200:
    sys.exit(22)
''';

/// Lowercase hex SHA-256 of [bytes], by the tool the runner has.
String _sha256(List<int> bytes) {
  final process = Process.runSync('python3', [
    '-c',
    'import hashlib,sys;print(hashlib.sha256(bytes.fromhex(sys.argv[1])).hexdigest())',
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
  ]);
  return (process.stdout as String).trim();
}

void main() {
  late Directory dir;
  late Directory dav;
  late Directory repo;

  String git(List<String> args) {
    final result = Process.runSync('git', [
      '-c',
      'user.name=Alice',
      '-c',
      'user.email=alice@example.com',
      ...args,
    ], workingDirectory: repo.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return result.stdout as String;
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mirror_assets_');
    dav = Directory('${dir.path}/dav')..createSync();
    Directory('${dir.path}/assets').createSync();
    final bin = Directory('${dir.path}/bin')..createSync();
    for (final MapEntry(key: name, value: body) in {'gh': _fakeGh, 'curl': _fakeCurl}.entries) {
      File('${bin.path}/$name').writeAsStringSync(body.trimLeft());
      Process.runSync('chmod', ['755', '${bin.path}/$name']);
    }
    // The checkout the script runs in: version.json of build 10 at tag v1.2.3, and no tag for the assets release
    // (the script must not need one).
    repo = Directory('${dir.path}/repo')..createSync();
    File(
      '${repo.path}/version.json',
    ).writeAsStringSync(jsonEncode({'version': '1.2.3', 'versionCode': 10, 'changelog': 'notes'}));
    git(['init', '-q']);
    git(['add', 'version.json']);
    git(['commit', '-q', '-m', 'release']);
    git(['tag', 'v1.2.3']);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// The release `gh` answers with: [files] by name, each with GitHub's size and digest of it.
  void release(String tag, Map<String, List<int>> files, {bool prerelease = false, bool draft = false}) {
    for (final MapEntry(key: name, value: bytes) in files.entries) {
      File('${dir.path}/assets/$name').writeAsBytesSync(bytes);
    }
    File('${dir.path}/release.json').writeAsStringSync(
      jsonEncode({
        'tag_name': tag,
        'draft': draft,
        'prerelease': prerelease,
        'published_at': '2026-01-01T00:00:00Z',
        'assets': [
          for (final MapEntry(key: name, value: bytes) in files.entries)
            {'name': name, 'size': bytes.length, 'digest': 'sha256:${_sha256(bytes)}'},
        ],
      }),
    );
  }

  ProcessResult mirror(String tag, {String keep = '5'}) => Process.runSync(
    'bash',
    ['${Directory.current.path}/scripts/mirror_release.sh', tag],
    workingDirectory: repo.path,
    environment: {
      'PATH': '${dir.path}/bin:${Platform.environment['PATH'] ?? '/usr/bin:/bin'}',
      'FAKE_DIR': dir.path,
      'WEBDAV_URL': 'https://dav.example.com/dav/',
      'WEBDAV_USER': 'user',
      'WEBDAV_PASS': 'pass',
      'KEEP': keep,
    },
  );

  List<String> requests() => File('${dir.path}/log').readAsLinesSync();

  /// Every file on the mirror, relative to its root.
  List<String> mirrored() =>
      dav
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => f.path.substring(dav.path.length + 1).replaceAll(r'\', '/'))
          .toList()
        ..sort();

  group('mirror_release.sh', () {
    test('an assets tag: its files are copied to the folder of the tag, nothing else is written or removed', () {
      // What a mirror of app releases holds already.
      Directory('${dav.path}/v1.2.2').createSync();
      File('${dav.path}/v1.2.2/tsdm_client-universal.apk').writeAsStringSync('old');
      File('${dav.path}/version.json').writeAsStringSync('{"versionCode": 9}');
      final font = List.generate(1000, (i) => i % 251);
      // Marked a pre-release so that it is never GitHub's latest release.
      release('assets-fonts-1', {'NotoSansSC-Regular.ttf': font}, prerelease: true);

      // KEEP=1: the folder of the only app release must still not count as "beyond the newest".
      final result = mirror('assets-fonts-1', keep: '1');
      expect(result.exitCode, 0, reason: '${result.stderr}');

      expect(File('${dav.path}/assets-fonts-1/NotoSansSC-Regular.ttf').readAsBytesSync(), font);
      expect(mirrored(), ['assets-fonts-1/NotoSansSC-Regular.ttf', 'v1.2.2/tsdm_client-universal.apk', 'version.json']);
      expect(File('${dav.path}/version.json').readAsStringSync(), '{"versionCode": 9}');
      expect(requests().where((r) => r.startsWith('DELETE') || r.startsWith('PUT')), [
        'PUT assets-fonts-1/NotoSansSC-Regular.ttf',
      ]);
    });

    test('an assets tag: a file that is not what GitHub published, a draft, or a release without files is refused', () {
      release('assets-fonts-1', {'NotoSansSC-Regular.ttf': List.filled(1000, 1)});
      File('${dir.path}/assets/NotoSansSC-Regular.ttf').writeAsBytesSync(List.filled(1000, 2));
      expect(mirror('assets-fonts-1').exitCode, isNot(0));
      expect(mirrored(), isEmpty);

      release('assets-fonts-1', {'NotoSansSC-Regular.ttf': List.filled(1000, 1)}, draft: true);
      expect(mirror('assets-fonts-1').exitCode, isNot(0));
      release('assets-fonts-1', {});
      File('${dir.path}/assets/NotoSansSC-Regular.ttf').deleteSync();
      expect(mirror('assets-fonts-1').exitCode, isNot(0));
      // A name that could leave the folder of the tag.
      expect(mirror('assets-../v1.2.3').exitCode, isNot(0));
      expect(mirrored(), isEmpty);
    });

    test('an app release is mirrored as before, and its pruning leaves the assets folder alone', () {
      Directory('${dav.path}/assets-fonts-1').createSync();
      File('${dav.path}/assets-fonts-1/NotoSansSC-Regular.ttf').writeAsStringSync('font');
      Directory('${dav.path}/v1.2.2').createSync();
      File('${dav.path}/v1.2.2/tsdm_client-universal.apk').writeAsStringSync('old');
      final apk = utf8.encode('apk of 1.2.3');
      release('v1.2.3', {'tsdm_client-universal.apk': apk});

      final result = mirror('v1.2.3', keep: '1');
      expect(result.exitCode, 0, reason: '${result.stderr}');

      expect(mirrored(), [
        'Android-universal/tsdm_client-1.2.3-universal.apk',
        'assets-fonts-1/NotoSansSC-Regular.ttf',
        'v1.2.3/tsdm_client-universal.apk',
        'version.json',
      ]);
      final info = jsonDecode(File('${dav.path}/version.json').readAsStringSync()) as Map<String, dynamic>;
      expect(info['version'], '1.2.3');
      expect(info['assets'], {
        'tsdm_client-universal.apk': {'size': apk.length, 'sha256': _sha256(apk)},
      });

      // A pre-release of an app version is still refused.
      release('v1.2.3', {'tsdm_client-universal.apk': apk}, prerelease: true);
      expect(mirror('v1.2.3').exitCode, isNot(0));
    });
  }, skip: Platform.isWindows ? 'runs the script with bash' : false);

  test('the workflow that runs the script by hand takes any tag, an assets tag included', () {
    final workflow = File('.github/workflows/mirror_release.yml').readAsStringSync();
    expect(workflow, contains(r'run: bash scripts/mirror_release.sh "$TAG"'));
    expect(workflow, contains('assets-fonts-1'));
  });
}
