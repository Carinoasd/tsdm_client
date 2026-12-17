/// How long the app waits for the editor of the Bangumi index plugin (`bgmindex:mod`).
///
/// - Every `op`, read or write, is waited for [BgmIndexRepository.modTimeout], past the 120 s the plugin gives itself
///   (`set_time_limit(120)` of mod.inc.php): it fetches from Bangumi before it answers, up to 15 s a call and one or
///   more for every thread of a batch `best`. With the client's 60 s a write the plugin then carried out would be told
///   as of unknown outcome.
/// - The editor's page (no `op`) and the poster wall keep the client's time: the plugin answers them from its tables.
///
/// The requests go through the app's [NetClientProvider] to a fake transport that records each one's time.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';

String _sample(String name) => File('test/data/bgmindex/$name').readAsStringSync();

/// A forum with the plugin: the editor's page, `{"batch":1}` to every `op`, and the wall of an editor.
final class _Forum implements HttpClientAdapter {
  /// The receive time of each request, by its `op` (`page` for the editor's page, `wall` for the wall).
  final timeouts = <String, Duration?>{};

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    await requestStream?.drain<void>();
    final q = options.uri.queryParameters;
    final String key;
    final String body;
    if (q['id'] == 'bgmindex:api') {
      key = 'wall';
      body = _sample('list_editor.json');
    } else if (q['op'] case final op?) {
      key = op;
      body = op == 'search' ? _sample('mod_search.json') : '{"batch":1}';
    } else {
      key = 'page';
      body = _sample('mod_page.html');
    }
    timeouts[key] = options.receiveTimeout;
    return ResponseBody.fromBytes(
      utf8.encode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [if (key == 'page') 'text/html; charset=utf-8' else 'application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    // The client's error handler tells pages of the outcome of a forum's request through it.
    getIt.registerSingleton<NetErrorSaver>(NetErrorSaver());
  });
  tearDownAll(getIt.reset);
  setUp(BgmIndexRepository.resetMemory);

  test("every op waits past the plugin's own time; the page and the wall keep the client's", () async {
    final forum = _Forum();
    const clientTimeout = Duration(seconds: 60);
    final client = NetClientProvider.buildNoCookie(
      dio: Dio(BaseOptions(baseUrl: baseUrl, receiveTimeout: clientTimeout))..httpClientAdapter = forum,
      cookie: CookieProvider.buildEmpty(),
    );
    final repo = BgmIndexRepository.network(client, currentUid: () => 1000);

    expect((await repo.best([1001, 1002])).batch, 1);
    expect((await repo.search('示例', limit: 100)).items, isNotEmpty);
    await repo.wall(10);

    expect(forum.timeouts['best'], BgmIndexRepository.modTimeout);
    expect(forum.timeouts['search'], BgmIndexRepository.modTimeout);
    expect(BgmIndexRepository.modTimeout, greaterThan(const Duration(seconds: 120)));
    expect(forum.timeouts['page'], clientTimeout);
    expect(forum.timeouts['wall'], clientTimeout);
  });
}
