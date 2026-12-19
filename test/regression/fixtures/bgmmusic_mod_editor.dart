/// A fake editor of the music index plugin (`bgmmusic:mod`) for `BgmMusicModRepository`: the page and the `op`s
/// answered from the samples of test/data/bgmmusic, every request recorded.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';

/// The text of sample [name] of test/data/bgmmusic.
String bgmMusicSample(String name) => File('test/data/bgmmusic/$name').readAsStringSync();

/// The editor's page with the form hash [hash] instead of the sample's.
String bgmMusicModPage(String hash) => bgmMusicSample('mod_page.html').replaceAll('XXXXXXXX', hash);

/// The editor of a forum: the page answers [pages] in turn (the last one again), each POST what [answer] gives for
/// its `op` and body (a plain `{"batch":1}` by default).
final class BgmMusicFakeEditor {
  /// Constructor.
  BgmMusicFakeEditor({List<String>? pages, BgmMusicHttp? Function(String op, Map<String, String> body)? answer})
    : pages = pages ?? [bgmMusicSample('mod_page.html')],
      answer = answer ?? ((_, _) => (status: 200, data: '{"batch":1}'));

  /// The pages, in the order they are answered.
  final List<String> pages;

  /// What an `op` is answered.
  final BgmMusicHttp? Function(String op, Map<String, String> body) answer;

  /// The account logged in; change it to log another in.
  int? uid = 1000;

  /// The urls asked with GET.
  final gets = <String>[];

  /// The POSTs: the `op` and the body.
  final posts = <(String, Map<String, String>)>[];

  /// A repository of the account logged in now.
  BgmMusicModRepository repo() => BgmMusicModRepository(
    currentUid: () => uid,
    get: (url) async {
      gets.add(url);
      return (status: 200, data: pages[(gets.length - 1).clamp(0, pages.length - 1)]);
    },
    post: (url, body) async {
      expect(url, startsWith('$bgmMusicModUrl&op='));
      expect(url, isNot(contains('tsdmapp')));
      final op = url.substring('$bgmMusicModUrl&op='.length);
      posts.add((op, body));
      return answer(op, body);
    },
  );

  /// The bodies sent, without their form hash.
  List<Map<String, String>> get bodies => [
    for (final (_, body) in posts) {...body}..remove('formhash'),
  ];
}

/// Throws a [BgmMusicException] of [kind], with [code], [status] and [limited] when given.
Matcher bgmMusicFails(BgmMusicFailure kind, {String? code, int? status, bool? limited}) {
  var m = isA<BgmMusicException>().having((e) => e.kind, 'kind', kind);
  if (code != null) m = m.having((e) => e.code, 'code', code);
  if (status != null) m = m.having((e) => e.status, 'status', status);
  if (limited != null) m = m.having((e) => e.limited, 'limited', limited);
  return throwsA(m);
}
