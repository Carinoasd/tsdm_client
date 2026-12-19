/// Links to the page of the music index plugin (`plugin.php?id=bgmmusic`) open the app's pages:
///
/// - The page itself is the music wall, of the forum named by `fid` (every music board without one), its thread-type
///   filter starting on `typeid`.
/// - The fragment `#r=<release>`, `#a=<artist>` or `#w=<work>` is the pop-up the plugin's page opens (music.js
///   `fromHash`): the release, artist or work page. An id of ten digits (a release imported from a store) is kept
///   exact.
/// - The plugin's editor (`bgmmusic:mod`), its API (`bgmmusic:api`) and the bare page of an embed (`embed=1`) are no
///   pages of the app; neither is anything on another host or under another script.
/// - The albums the Bangumi index links on its work page (`musicUrl#r=…`, `musicUrl#w=…`) therefore open the app's
///   pages instead of the web page.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/build_context.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';

/// The route a link opens, as `path {path parameters} {query parameters}`; null when it is no page of the app.
String? _route(String url) {
  final route = url.parseUrlToRoute();
  return route == null ? null : '${route.screenPath} ${route.pathParameters} ${route.queryParameters}';
}

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });

  group('the wall', () {
    test('every music board, one forum, a thread type', () {
      expect(_route('plugin.php?id=bgmmusic'), '${ScreenPaths.bgmMusicWall} {} {}');
      expect(_route('plugin.php?id=bgmmusic&fid=21'), '${ScreenPaths.bgmMusicWall} {} {fid: 21}');
      expect(
        _route('plugin.php?id=bgmmusic&fid=21&typeid=3'),
        '${ScreenPaths.bgmMusicWall} {} {fid: 21, typeid: 3}',
      );
      expect(_route('plugin.php?id=bgmmusic&typeid=3'), '${ScreenPaths.bgmMusicWall} {} {typeid: 3}');
    });

    test('absolute on the forum, with a leading slash', () {
      expect(_route('$baseUrl/plugin.php?id=bgmmusic&fid=21'), '${ScreenPaths.bgmMusicWall} {} {fid: 21}');
      expect(_route('/plugin.php?id=bgmmusic&fid=21'), '${ScreenPaths.bgmMusicWall} {} {fid: 21}');
    });

    test('a forum or a thread type that is no positive number is none, as the plugin reads it', () {
      for (final bad in ['abc', '', '0', '-3']) {
        expect(_route('plugin.php?id=bgmmusic&fid=$bad'), '${ScreenPaths.bgmMusicWall} {} {}', reason: 'fid=$bad');
        expect(
          _route('plugin.php?id=bgmmusic&fid=21&typeid=$bad'),
          '${ScreenPaths.bgmMusicWall} {} {fid: 21}',
          reason: 'typeid=$bad',
        );
      }
      // PHP's intval reads the leading digits.
      expect(_route('plugin.php?id=bgmmusic&fid=21abc'), '${ScreenPaths.bgmMusicWall} {} {fid: 21}');
    });

    test('a fragment that opens nothing on the page is the wall', () {
      for (final fragment in ['r=0', 'r=', 'r=abc', 'x=5', 'top', 'R=5', ' r=5']) {
        expect(
          _route('plugin.php?id=bgmmusic&fid=21#$fragment'),
          '${ScreenPaths.bgmMusicWall} {} {fid: 21}',
          reason: '#$fragment',
        );
      }
    });
  });

  group('the pop-ups', () {
    test('a release, an artist, a work', () {
      expect(_route('plugin.php?id=bgmmusic#r=77'), '${ScreenPaths.bgmMusicRelease} {sid: 77} {}');
      expect(_route('plugin.php?id=bgmmusic#a=12'), '${ScreenPaths.bgmMusicArtist} {aid: 12} {}');
      expect(_route('plugin.php?id=bgmmusic#w=34'), '${ScreenPaths.bgmMusicWork} {sid: 34} {}');
    });

    test("with the forum of the wall; the thread type is the wall's business only", () {
      expect(
        _route('plugin.php?id=bgmmusic&fid=21&typeid=3#r=77'),
        '${ScreenPaths.bgmMusicRelease} {sid: 77} {fid: 21}',
      );
      expect(
        _route('$baseUrl/plugin.php?id=bgmmusic&fid=21#a=12'),
        '${ScreenPaths.bgmMusicArtist} {aid: 12} {fid: 21}',
      );
    });

    test('an imported release: ten digits, kept exact', () {
      expect(
        _route('plugin.php?id=bgmmusic&fid=21#r=3000000123'),
        '${ScreenPaths.bgmMusicRelease} {sid: 3000000123} {fid: 21}',
      );
    });

    test('only the start of the fragment is read, as the page does', () {
      expect(_route('plugin.php?id=bgmmusic#r=77&x=1'), '${ScreenPaths.bgmMusicRelease} {sid: 77} {}');
    });
  });

  group('not pages of the app', () {
    test('the editor, the API, an embed', () {
      expect(_route('plugin.php?id=bgmmusic:mod'), isNull);
      expect(_route('plugin.php?id=bgmmusic:mod&fid=21&tid=5'), isNull);
      expect(_route('plugin.php?id=bgmmusic:api&do=list&fid=21'), isNull);
      expect(_route('plugin.php?id=bgmmusic&fid=21&embed=1&frame=app'), isNull);
    });

    test('another plugin, another script, another host', () {
      expect(_route('plugin.php?id=bgmmusicx&fid=21'), isNull);
      expect(_route('plugin.php?id=other&fid=21#r=7'), isNull);
      expect(_route('xplugin.php?id=bgmmusic'), isNull);
      expect(_route('/sub/plugin.php?id=bgmmusic'), isNull);
      expect(_route('https://example.com/plugin.php?id=bgmmusic&fid=21#r=7'), isNull);
    });
  });

  group('the Bangumi index', () {
    test('its links to an album and to the music of a work are the release and work pages', () {
      // What the Bangumi index's work page opens (`musicUrl` as its plugin sends it).
      expect(
        _route(bgmIndexMusicLink('plugin.php?id=bgmmusic', 'r=7001')),
        '${ScreenPaths.bgmMusicRelease} {sid: 7001} {}',
      );
      expect(
        _route(bgmIndexMusicLink('plugin.php?id=bgmmusic', 'w=900')),
        '${ScreenPaths.bgmMusicWork} {sid: 900} {}',
      );
    });

    testWidgets("opened the way its work page opens them: the app's page is pushed", (tester) async {
      final opened = <String>[];
      late BuildContext page;
      GoRoute recording(String path) => GoRoute(
        path: path,
        name: path,
        builder: (_, state) {
          opened.add(state.uri.toString());
          return const SizedBox();
        },
      );
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, _) {
              page = context;
              return const SizedBox();
            },
          ),
          recording(ScreenPaths.bgmMusicWall),
          recording(ScreenPaths.bgmMusicRelease),
          recording(ScreenPaths.bgmMusicArtist),
          recording(ScreenPaths.bgmMusicWork),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      // Not awaited: the push completes when the page is closed.
      page.dispatchAsUrl(bgmIndexMusicLink('plugin.php?id=bgmmusic', 'r=7001')).ignore();
      await tester.pumpAndSettle();
      expect(opened, ['/bgmMusicRelease/7001']);
    });
  });
}
