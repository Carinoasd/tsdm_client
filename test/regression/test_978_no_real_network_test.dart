// The global guard of `test/flutter_test_config.dart` (`test/network_guard.dart`): no test reaches the real network.
//
// PR #408 had a test that built a repository without the injected `currentUserClientFactory`; it sent an anonymous
// read-only request to the live forum, locally and on CI. With the guard, such a request throws right away and the
// test fails at its end even when the code under test swallows the error.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../network_guard.dart';

const _forum = 'https://www.tsdm39.com/forum.php';

/// A client that connects straight to the host of its URL, whatever proxy the machine's environment names.
///
/// By default `HttpClient` asks `HttpClient.findProxyFromEnvironment` (`HTTPS_PROXY`, `HTTP_PROXY`, `NO_PROXY`), and
/// the guard judges and reports a proxied request by its proxy ('through a proxy' below). Left to that default, a
/// test of the direct connection is about whatever the developer's shell or a cloud container exports: the blocked
/// target is that proxy instead of the forum, and a value that does not parse fails the request before the guard
/// sees it.
HttpClient _directClient() => HttpClient()..findProxy = (_) => 'DIRECT';

/// The guard's error for a connection that was going to [hostAndPort].
///
/// A target reads `host:port (url)`, and only its start says where the connection was going: the URL in parentheses
/// still names the forum (or the loopback server) when the connection goes to a proxy, so `contains` would pass for
/// the wrong target.
Matcher _blockedTo(String hostAndPort) =>
    isA<RealNetworkBlocked>().having((e) => e.target, 'target', startsWith('$hostAndPort ('));

void main() {
  group('blocked', () {
    test('dart:io HttpClient', () async {
      final client = _directClient();
      addTearDown(() => client.close(force: true));
      await expectLater(client.getUrl(Uri.parse(_forum)), throwsA(_blockedTo('www.tsdm39.com:443')));
      expect(takeBlockedConnections(), [contains(_forum)]);
    });

    test('dio with the IO adapter, the message says what to do', () async {
      final dio = Dio()..httpClientAdapter = IOHttpClientAdapter(createHttpClient: _directClient);
      Object? error;
      try {
        await dio.get<String>(_forum);
      } on DioException catch (e) {
        error = e.error;
      }
      expect(error, _blockedTo('www.tsdm39.com:443'));
      expect('$error', allOf(contains('測試不得連真實網路'), contains('請注入假 client')));
      takeBlockedConnections();
    });

    test('through a proxy: what counts is the proxy', () async {
      final client = HttpClient()..findProxy = (_) => 'PROXY proxy.example:8080';
      addTearDown(() => client.close(force: true));
      await expectLater(
        client.getUrl(Uri.parse('http://forum.test/forum.php')),
        throwsA(_blockedTo('proxy.example:8080')),
      );
      takeBlockedConnections();
    });

    test('loopback too, unless the test asks for it', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final client = _directClient();
      addTearDown(() => client.close(force: true));
      await expectLater(
        client.getUrl(Uri.parse('http://${InternetAddress.loopbackIPv4.address}:${server.port}/')),
        throwsA(_blockedTo('${InternetAddress.loopbackIPv4.address}:${server.port}')),
      );
      takeBlockedConnections();
    });

    test('a swallowed error is still on record (the global tearDown fails the test with it)', () async {
      final dio = Dio()..httpClientAdapter = IOHttpClientAdapter(createHttpClient: _directClient);
      await dio.get<String>(_forum).then<void>((_) {}, onError: (_) {});
      expect(blockedConnections, [contains(_forum)]);
      takeBlockedConnections();
    });

    testWidgets('in widget tests as well, where the binding swaps in its own HttpClient mock', (tester) async {
      expect(HttpOverrides.current, isNotNull);
      final error = await tester.runAsync(() async {
        final client = _directClient();
        try {
          await client.getUrl(Uri.parse(_forum));
          return null;
        } on Object catch (e) {
          return e;
        } finally {
          client.close(force: true);
        }
      });
      expect(error, _blockedTo('www.tsdm39.com:443'));
      takeBlockedConnections();
      await tester.pumpWidget(const SizedBox());
    });
  });

  // Each of these fails only in a shell that names a proxy (say `HTTPS_PROXY` set to port 9 of the loopback address;
  // never one that answers): before the guard stopped reading those variables, the target was that proxy.
  group('the proxy variables of the machine', () {
    test('a client left to its default connects directly: blocked by the host of its URL', () async {
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      await expectLater(client.getUrl(Uri.parse(_forum)), throwsA(_blockedTo('www.tsdm39.com:443')));
      takeBlockedConnections();
    });

    test('a proxy on loopback named there is no way out for a test that allowed loopback', () async {
      allowLoopbackNetwork();
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      await expectLater(client.getUrl(Uri.parse(_forum)), throwsA(_blockedTo('www.tsdm39.com:443')));
      expect(takeBlockedConnections(), [contains(_forum)]);
    });

    test('only the variables of the machine are left unread: an environment the caller passes still counts', () {
      final url = Uri.parse('http://forum.test/forum.php');
      expect(HttpClient.findProxyFromEnvironment(url), 'DIRECT');
      expect(
        HttpClient.findProxyFromEnvironment(url, environment: {'http_proxy': 'proxy.example:8080'}),
        'PROXY proxy.example:8080',
      );
    });
  });

  group('allowed', () {
    test('a loopback server of the test, after allowLoopbackNetwork', () async {
      allowLoopbackNetwork();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.write('pong ${request.uri.path}');
        await request.response.close();
      });
      final client = _directClient();
      addTearDown(() => client.close(force: true));
      final response = await (await client.getUrl(
        Uri.parse('http://${InternetAddress.loopbackIPv4.address}:${server.port}/ping'),
      )).close();
      expect(await response.transform(utf8.decoder).join(), 'pong /ping');
      expect(blockedConnections, isEmpty);
    });

    test('the permission does not carry over to the next test', () async {
      final client = _directClient();
      addTearDown(() => client.close(force: true));
      await expectLater(
        client.getUrl(Uri.parse('http://${InternetAddress.loopbackIPv4.address}:9/')),
        throwsA(isA<RealNetworkBlocked>()),
      );
      takeBlockedConnections();
    });
  });
}
