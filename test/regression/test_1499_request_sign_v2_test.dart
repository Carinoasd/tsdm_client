/// The app's request signature in format 2 (plugin 4.8.0): `X-Tsdmapp-Sign: 2.<kid>.<ts>.<nonce>.<sig>`, the signature
/// over the request itself. A header of format 1 (the build and the time alone) taken off the wire opened every
/// entry of the plugin for five minutes; one of format 2 only sends the same request again.
///
/// 1. the canonical form of a query or a form and the whole header are those of the plugin's test vectors;
/// 2. what is signed is what leaves: the url after every interceptor, the bytes dio made of the data, the type of the
///    body; on Android the fields of the form the Kotlin client encodes itself, in whatever order and spelling;
/// 3. every hop of a redirect is signed for its own url, with a time and a nonce of its own: on dart:io, and on
///    Android, where the Kotlin client followed the redirects itself with the header of the first url;
/// 4. the redirects followed for the Kotlin client keep what it did: the session on the host asked for only, a POST
///    read with a GET (posted again on 307 and 308), a single attempt never followed.
library;

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/client_marker.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider_android.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/request_sign.dart';

import 'tsdmapp_v4_fake.dart';

// The plugin's published test vectors (spec 4.8.0): a master key of bytes 0..31, build 189.
const _master = '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f';
const _key189 = '9f8b66ca12b76bb2464431cbdbb6d4dd544d994a6d7e59ac2dac009977622542';
const _ts = 1797000000;
const _nonce = '0123456789abcdef';
const _emptyHash = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
const _form = 'application/x-www-form-urlencoded';

List<int> _bytes(String hex) => [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];

String _hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

String _c(String s) => RequestSigner.canonical(utf8.encode(s));

final _headerRe = RegExp(r'^2\.189\.([0-9]{1,12})\.([0-9a-f]{16})\.([0-9a-f]{64})$');

/// One request as a transport was handed it.
typedef _Sent = ({String method, Uri uri, Map<String, dynamic> headers, List<int> body});

String? _header(Map<String, dynamic> headers, String name) {
  for (final MapEntry(:key, :value) in headers.entries) {
    if (key.toLowerCase() == name.toLowerCase()) {
      return value as String?;
    }
  }
  return null;
}

String? _signOf(_Sent sent) => _header(sent.headers, tsdmAppSignHeader);

/// Whether the signature [sent] carries is the one the plugin computes from what it received: the method, the url,
/// the `Content-Type` and the bytes of the body.
void _expectSigned(RequestSigner signer, _Sent sent, {String? reason}) {
  final header = _signOf(sent);
  expect(header, isNotNull, reason: reason ?? '${sent.method} ${sent.uri}');
  final match = _headerRe.firstMatch(header!);
  expect(match, isNotNull, reason: header);
  expect(
    header,
    signer.header(
      method: sent.method,
      uri: sent.uri,
      body: RequestSigner.bodyOfBytes(_header(sent.headers, 'content-type'), sent.body),
      serverSeconds: int.parse(match!.group(1)!),
      nonce: match.group(2),
    ),
    reason: reason ?? '${sent.method} ${sent.uri}',
  );
}

typedef _Answer = ({int status, Map<String, String> headers});

/// Keeps what each request was sent with (its body read to the end) and answers by [answer]. An
/// [IOHttpClientAdapter], so the transport of the app follows the redirects itself as it does over dart:io
/// (`PlainTransportGuard`); nothing leaves the machine.
final class _Wire extends IOHttpClientAdapter {
  _Wire([this.answer]);

  final _Answer Function(_Sent sent)? answer;
  final sent = <_Sent>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = <int>[];
    if (requestStream != null) {
      await requestStream.forEach(body.addAll);
    }
    final request = (method: options.method, uri: options.uri, headers: Map.of(options.headers), body: body);
    sent.add(request);
    final reply = answer?.call(request) ?? (status: 200, headers: const <String, String>{});
    return ResponseBody.fromString(
      'ok',
      reply.status,
      headers: {
        Headers.contentTypeHeader: ['text/plain'],
        for (final MapEntry(:key, :value) in reply.headers.entries) key: [value],
      },
    );
  }
}

_Answer _to(String location, [int status = 302]) => (status: status, headers: {'location': location});

const _Answer _ok = (status: 200, headers: <String, String>{});

/// The `application/x-www-form-urlencoded` body OkHttp's `FormBody` writes for [fields]: in the order given, a space
/// as `+`.
List<int> _okHttpForm(Iterable<MapEntry<String, String>> fields) =>
    utf8.encode(fields.map((f) => '${Uri.encodeQueryComponent(f.key)}=${Uri.encodeQueryComponent(f.value)}').join('&'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(registerV4TestServices);
  tearDownAll(resetV4TestServices);

  final signer = RequestSigner(189, _bytes(_key189));
  final deviceNow = DateTime.fromMillisecondsSinceEpoch(_ts * 1000, isUtc: true);

  setUp(() {
    ServerClock.reset();
    ServerClock.now = () => deviceNow;
    RequestSigner.current = signer;
  });

  tearDown(() {
    ServerClock.reset();
    RequestSigner.current = RequestSigner.fromEnvironment();
  });

  group('the canonical form', () {
    test("is the plugin's test vectors", () {
      expect(_c(''), '');
      expect(_c('b=2&a=1'), 'a=1&b=2');
      expect(_c('a=1&&a=0&b'), 'a=0&a=1&b=');
      expect(_c('q=%e4%b8%ad+%E6%96%87&x=a%20b&y=a+b'), 'q=%E4%B8%AD%20%E6%96%87&x=a%20b&y=a%20b');
      expect(_c("k=%zz&j=100%&m=a*b~c!(d)'e"), 'j=100%25&k=%25zz&m=a%2Ab~c%21%28d%29%27e');
      expect(_c('a=b=c&=v&id=tsdmapp:api&u[]=2&u[]=1'), '=v&a=b%3Dc&id=tsdmapp%3Aapi&u%5B%5D=1&u%5B%5D=2');
      expect(_c('n=中&e=%41%2f%2F'), 'e=A%2F%2F&n=%E4%B8%AD');
    });

    test('a % is only a byte when two hex digits follow it; bytes that are no UTF-8 stay bytes', () {
      expect(_c('a=%4'), 'a=%254');
      expect(_c('a=%'), 'a=%25');
      expect(_c('a=%4g%41'), 'a=%254gA');
      expect(_c('%61=%2B%26%3d'), 'a=%2B%26%3D');
      expect(RequestSigner.canonical([0x61, 0x3d, 0xff, 0x26, 0x25, 0x46, 0x46]), '%FF=&a=%FF');
      expect(_c('&&&'), '');
      expect(_c('a=1&a=1'), 'a=1&a=1');
      // By bytes, not by name then value: `a-=` (0x2d) before `a=` (0x3d), an upper case letter before a lower case.
      expect(_c('a=2&a-=1&B=0&a=10'), 'B=0&a-=1&a=10&a=2');
    });

    test('the fields of a form another encoder writes give the form it writes, in any order and spelling', () {
      final fields = {
        'message': '你好 world+1%41&x=y',
        'formhash': 'abcd1234',
        'tags[]': '~a.b-c_d*',
        '空 白': '',
        'emoji': '😀',
      };
      final body = RequestSigner.bodyOfFields(fields.entries);
      expect(body, RequestSigner.bodyOfBytes(_form, _okHttpForm(fields.entries)));
      expect(body, RequestSigner.bodyOfBytes(_form, _okHttpForm(fields.entries.toList().reversed)));
      // As a browser or dio spells it: %20 for a space.
      final rfc3986 = fields.entries.map((f) => '${Uri.encodeComponent(f.key)}=${Uri.encodeComponent(f.value)}');
      expect(body, RequestSigner.bodyOfBytes('$_form; charset=utf-8', utf8.encode(rfc3986.join('&'))));
      expect(RequestSigner.bodyOfFields(const []), _emptyHash);
    });
  });

  group('the header', () {
    String header(String method, String target, {String? type, String content = ''}) => signer.header(
      method: method,
      uri: Uri.parse('$baseUrl$target'),
      body: RequestSigner.bodyOfBytes(type, utf8.encode(content)),
      serverSeconds: _ts,
      nonce: _nonce,
    );

    test("is the plugin's test vectors", () {
      expect(_hex(RequestSigner.deriveKey(_bytes(_master), 189)), _key189);
      const prefix = '2.189.$_ts.$_nonce';
      expect(
        header('GET', '/plugin.php?id=tsdmapp:api&action=notify'),
        '$prefix.117d05c9163e63dd3858b2308496b4785ccdedd1c9807c74bd98bbc1dd49c525',
      );
      expect(
        header('GET', '/forum.php?mod=guide&view=hot&tsdmapp=json&tsdmv=4'),
        '$prefix.4dad9778471396ac650fe816b85af4d6734f50b9024fbb46dea2f04a0222ae6d',
      );
      expect(
        header('GET', '/source/plugin/tsdmapp/poll.php?action=notify'),
        '$prefix.0744f1baaaed61b4a5ceedb9ca4249d255203636756674c3b81cd152795630a0',
      );
      expect(
        header('POST', '/plugin.php?id=tsdmapp:api&action=seen', type: _form, content: 'formhash=abcd1234&ids=3,2,1'),
        '$prefix.feb34c007102a4485bf1cd16f39a2b74f45a6f5a5aa3d29356627c23f141e1ab',
      );
      expect(
        header(
          'POST',
          '/forum.php?mod=post&action=reply&fid=2&tid=5&replysubmit=yes&tsdmapp=json',
          type: _form,
          content: 'message=%E4%BD%A0%E5%A5%BD+world&formhash=abcd1234',
        ),
        '$prefix.97bd54fc05d003e11a6ee6212361ec5977934ff79076b4f5cf9a92763bd8f6f7',
      );
      expect(
        header('POST', '/home.php?mod=spacecp&ac=profile&tsdmapp=json', type: 'multipart/form-data; boundary=x'),
        '$prefix.80cc7bad69167dfbe3a7036b252f1637f377d6414b0f30912051d7e907237cc1',
      );
      expect(
        header('POST', '/plugin.php?id=tsdmapp:api&action=x', type: 'application/json', content: '{"a":1}'),
        '$prefix.522fdf9e21c59f1413eefcd2e6f2fcd3513e42287e6be0734afe37abf508a678',
      );
    });

    test('the body line: - for a multipart form, the hash of the canonical form or of the bytes otherwise', () {
      expect(RequestSigner.bodyOfBytes(null, const []), _emptyHash);
      expect(RequestSigner.bodyOfBytes(_form, const []), _emptyHash);
      expect(
        RequestSigner.bodyOfBytes(_form, utf8.encode('formhash=abcd1234&ids=3,2,1')),
        '196a2c4486b53db540837274dbb07358719943af81769a9d084a830a94633dd0',
      );
      expect(
        RequestSigner.bodyOfBytes(
          ' Application/X-WWW-Form-Urlencoded; charset=UTF-8',
          utf8.encode('ids=3%2C2%2c1&formhash=abcd1234'),
        ),
        '196a2c4486b53db540837274dbb07358719943af81769a9d084a830a94633dd0',
      );
      expect(
        RequestSigner.bodyOfBytes('application/json', utf8.encode('{"a":1}')),
        '015abd7f5cc57a2dd94b7590f04ad8084273905ee33ec5cebeae62276a97f862',
      );
      expect(RequestSigner.bodyOfBytes('Multipart/Form-Data; boundary=x', utf8.encode('anything')), '-');
    });

    test('the method in upper case, an empty path as /, the query in its canonical form', () {
      expect(
        header('get', '/plugin.php?action=notify&id=tsdmapp%3aapi'),
        header('GET', '/plugin.php?id=tsdmapp:api&action=notify'),
      );
      expect(
        signer.header(method: 'GET', uri: Uri.parse(baseUrl), body: _emptyHash, serverSeconds: _ts, nonce: _nonce),
        signer.header(method: 'GET', uri: Uri.parse('$baseUrl/'), body: _emptyHash, serverSeconds: _ts, nonce: _nonce),
      );
      expect(header('GET', '/forum.php?a=1#top'), header('GET', '/forum.php?a=1'));
      final other = {
        header('GET', '/plugin.php?id=tsdmapp:api&action=notify'),
        header('POST', '/plugin.php?id=tsdmapp:api&action=notify'),
        header('GET', '/forum.php?id=tsdmapp:api&action=notify'),
        header('GET', '/plugin.php?id=tsdmapp:api&action=pm'),
        header('GET', '/plugin.php?id=tsdmapp:api&action=notify', type: 'text/plain', content: 'x'),
      };
      expect(other, hasLength(5), reason: 'another request, another signature');
    });

    test('the nonce is 16 lower case hex digits, new for every header', () {
      final nonces = {
        for (var i = 0; i < 50; i++)
          signer
              .header(method: 'GET', uri: Uri.parse('$baseUrl/index.php'), body: _emptyHash, serverSeconds: _ts)
              .split('.')[3],
      };
      expect(nonces, hasLength(50));
      expect(nonces, everyElement(matches(RegExp(r'^[0-9a-f]{16}$'))));
    });
  });

  group('what leaves is what is signed', () {
    Dio dio(_Wire wire) {
      final dio = Dio(BaseOptions(baseUrl: baseUrl));
      return dio
        ..httpClientAdapter = RequestSignTransport(wire)
        ..interceptors.add(RequestSignInterceptor(dio));
    }

    test('a read: the url with the query the client put together', () async {
      final wire = _Wire();
      await dio(wire).get<dynamic>(
        '/forum.php?mod=viewthread&tid=5',
        queryParameters: {
          'tsdmapp': 'json',
          'q': '中 文+1',
          'list': [2, 1],
        },
      );
      await dio(wire).get<dynamic>('/source/plugin/tsdmapp/poll.php?action=notify');
      await dio(wire).head<dynamic>('/plugin.php?id=tsdmapp:api&action=status');
      expect(wire.sent, hasLength(3));
      for (final s in wire.sent) {
        _expectSigned(signer, s);
      }
      expect(wire.sent.map((s) => s.body), everyElement(isEmpty));
    });

    test('a form: the bytes dio made of the map, lists, nested maps and nulls as it writes them', () async {
      final wire = _Wire();
      await dio(wire).post<dynamic>(
        '/forum.php?mod=post&action=reply&tsdmapp=json',
        data: {
          'message': '你好 world+1%41&x=y',
          'formhash': 'abcd1234',
          'ids': [3, 2, 1],
          'nested': {'a': 'b c', 'd': null},
          'none': null,
          'empty': '',
        },
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      final sent = wire.sent.single;
      expect(sent.body, isNotEmpty);
      expect(_header(sent.headers, 'content-type'), startsWith(_form));
      _expectSigned(signer, sent);
      // Bound to the body: another one is another signature.
      final match = _headerRe.firstMatch(_signOf(sent)!)!;
      expect(
        _signOf(sent),
        isNot(
          signer.header(
            method: 'POST',
            uri: sent.uri,
            body: RequestSigner.bodyOfBytes(_form, utf8.encode('message=x')),
            serverSeconds: int.parse(match.group(1)!),
            nonce: match.group(2),
          ),
        ),
      );
    });

    test('a form written by hand, a JSON body, a string, bytes, a stream, no body at all', () async {
      final wire = _Wire();
      final d = dio(wire);
      await d.post<dynamic>(
        '/plugin.php?id=tsdmapp:api&action=seen',
        data: 'ids=3,2,1&formhash=abcd1234',
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      await d.post<dynamic>('/plugin.php?id=tsdmapp:api&action=x', data: {'a': 1, 'b': '中'});
      await d.post<dynamic>(
        '/plugin.php?id=x:y',
        data: '{"a":1}',
        options: Options(contentType: Headers.jsonContentType),
      );
      await d.post<dynamic>(
        '/misc.php?mod=x',
        data: 'plain 中',
        options: Options(contentType: 'text/plain'),
      );
      await d.post<dynamic>(
        '/misc.php?mod=bytes',
        data: Uint8List.fromList([0, 1, 2, 0xff]),
        options: Options(contentType: 'application/octet-stream'),
      );
      await d.post<dynamic>(
        '/misc.php?mod=stream',
        data: Stream.fromIterable([
          Uint8List.fromList([1, 2]),
          Uint8List.fromList([3]),
        ]),
        options: Options(contentType: 'application/octet-stream', headers: {Headers.contentLengthHeader: 3}),
      );
      await d.post<dynamic>('/forum.php?mod=misc&action=x');
      await d.post<dynamic>('/forum.php?mod=misc', options: Options(contentType: Headers.formUrlEncodedContentType));
      expect(wire.sent, hasLength(8));
      for (final s in wire.sent) {
        _expectSigned(signer, s);
      }
      expect(
        utf8.decode(wire.sent[0].body),
        'ids=3,2,1&formhash=abcd1234',
        reason: 'the body itself is sent as it was',
      );
      expect(wire.sent[2].body, utf8.encode('{"a":1}'));
      expect(wire.sent[4].body, [0, 1, 2, 0xff]);
      expect(wire.sent[5].body, [1, 2, 3], reason: 'a stream read for the signature is still sent');
      expect(wire.sent[6].body, isEmpty);
    });

    test('a multipart form is signed with - whatever its parts', () async {
      final wire = _Wire();
      await dio(wire).post<dynamic>(
        '/home.php?mod=spacecp&ac=profile&tsdmapp=json',
        data: FormData.fromMap({
          'formhash': 'abcd1234',
          'file': MultipartFile.fromBytes([1, 2, 3], filename: 'a.png'),
        }),
      );
      final sent = wire.sent.single;
      expect(_header(sent.headers, 'content-type'), startsWith('multipart/form-data; boundary='));
      expect(sent.body, isNotEmpty, reason: 'the parts are still sent');
      final match = _headerRe.firstMatch(_signOf(sent)!)!;
      expect(
        _signOf(sent),
        signer.header(
          method: 'POST',
          uri: sent.uri,
          body: '-',
          serverSeconds: int.parse(match.group(1)!),
          nonce: match.group(2),
        ),
      );
    });

    test('the url after the interceptors, and never a signature made before', () async {
      final wire = _Wire();
      final d = dio(wire)
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              // As the antitheft sign adds to the query, and a request sent again carries the header of its first send.
              options.queryParameters['sign'] = 'late';
              options.headers['x-tsdmapp-sign'] = '2.189.1.0000000000000000.${'0' * 64}';
              handler.next(options);
            },
          ),
        );
      await d.get<dynamic>('/forum.php?mod=attachment&aid=1');
      final sent = wire.sent.single;
      expect(sent.uri.queryParameters['sign'], 'late');
      expect(sent.headers.keys.where((k) => k.toLowerCase() == 'x-tsdmapp-sign'), hasLength(1));
      _expectSigned(signer, sent);
    });

    test('only the scripts of the forum; a build without the key signs nothing', () async {
      final wire = _Wire();
      final d = dio(wire);
      await d.get<dynamic>(
        '$baseUrl/data/attachment/forum/a.jpg',
        options: Options(headers: {tsdmAppSignHeader: 'stale'}),
      );
      await d.get<dynamic>('https://example.com/forum.php', options: Options(headers: {tsdmAppSignHeader: 'stale'}));
      RequestSigner.current = null;
      await d.get<dynamic>('$baseUrl/plugin.php?id=tsdmapp:api&action=notify');
      await d.post<dynamic>('$baseUrl/forum.php?mod=post', data: {'a': 'b'});
      expect(wire.sent.map(_signOf), everyElement(isNull));
      expect(wire.sent[3].body, isNotEmpty);
    });
  });

  group('each hop of a redirect over dart:io', () {
    NetClientProvider client(_Wire wire) {
      final dio = Dio(BaseOptions(baseUrl: baseUrl));
      dio
        ..httpClientAdapter = RequestSignTransport(wire)
        ..interceptors.add(const ClientMarkerInterceptor())
        ..interceptors.add(RequestSignInterceptor(dio));
      return NetClientProvider.buildNoCookie(dio: dio, cookie: CookieProvider.buildEmpty());
    }

    test('is signed for its own url, with its own time and nonce', () async {
      var clock = _ts;
      ServerClock.now = () => DateTime.fromMillisecondsSinceEpoch(clock * 1000, isUtc: true);
      final wire = _Wire((sent) {
        clock += 7;
        return switch (sent.uri.queryParameters['mod']) {
          'redirect' => _to('/forum.php?mod=viewthread&tid=5&tsdmapp=json&tsdmv=4'),
          'viewthread' => _to('$baseUrl/forum.php?mod=final&tsdmapp=json'),
          _ => _ok,
        };
      });
      final resp = await client(wire).get('$baseUrl/forum.php?mod=redirect&goto=lastpost&tid=5&tsdmapp=json').run();
      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(wire.sent.map((s) => s.uri.queryParameters['mod']), ['redirect', 'viewthread', 'final']);
      for (final s in wire.sent) {
        _expectSigned(signer, s);
      }
      final parts = [for (final s in wire.sent) _signOf(s)!.split('.')];
      expect(parts.map((p) => p[2]), ['$_ts', '${_ts + 7}', '${_ts + 14}']);
      expect(parts.map((p) => p[3]).toSet(), hasLength(3));
      expect(parts.map((p) => p[4]).toSet(), hasLength(3));
    });

    test('a form answered 303 is read with a GET signed as a GET without a body', () async {
      final wire = _Wire((sent) => sent.method == 'POST' ? _to('/forum.php?mod=result&tsdmapp=json', 303) : _ok);
      final resp = await client(
        wire,
      ).postForm('$baseUrl/forum.php?mod=post&action=reply', data: {'message': 'x', 'formhash': 'abcd1234'}).run();
      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(wire.sent.map((s) => s.method), ['POST', 'GET']);
      expect(wire.sent[0].body, isNotEmpty);
      expect(wire.sent[1].body, isEmpty);
      for (final s in wire.sent) {
        _expectSigned(signer, s);
      }
    });

    test('to another host or to a file goes without a signature; back on a script it is signed again', () async {
      final wire = _Wire(
        (sent) => switch ('${sent.uri.host}${sent.uri.path}') {
          '$baseHost/forum.php' => _to('https://cdn.example.com/file.php'),
          'cdn.example.com/file.php' => _to('$baseUrl/data/a.png'),
          '$baseHost/data/a.png' => _to('$baseUrl/back.php?x=1'),
          _ => _ok,
        },
      );
      final resp = await client(wire).get('$baseUrl/forum.php?mod=attachment&aid=1').run();
      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(wire.sent.map((s) => _signOf(s) != null), [true, false, false, true]);
      _expectSigned(signer, wire.sent[0]);
      _expectSigned(signer, wire.sent[3]);
    });

    test('a signature refused for the time is asked again from the first url, each hop signed anew', () async {
      var round = 0;
      final wire = _Wire((sent) {
        if (sent.uri.queryParameters['mod'] == 'redirect') {
          return _to('/forum.php?mod=viewthread&tid=5&tsdmapp=json');
        }
        return round++ == 0
            ? (status: 200, headers: {tsdmAppSignErrorHeader: 'time', tsdmAppTimeHeader: '${_ts + 900}'})
            : _ok;
      });
      final resp = await client(wire).get('$baseUrl/forum.php?mod=redirect&tid=5&tsdmapp=json').run();
      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      expect(wire.sent.map((s) => s.uri.queryParameters['mod']), ['redirect', 'viewthread', 'redirect', 'viewthread']);
      for (final s in wire.sent) {
        _expectSigned(signer, s);
      }
      expect(wire.sent.map((s) => _signOf(s)!.split('.')[2]), ['$_ts', '$_ts', '${_ts + 900}', '${_ts + 900}']);
      expect(wire.sent.map((s) => _signOf(s)!.split('.')[3]).toSet(), hasLength(4));
    });
  });

  group('the Kotlin client of Android', () {
    const channel = MethodChannel('kzs.th000.tsdm_client/httpChannel');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<MethodCall> calls;
    late Map<String, Object?> Function(MethodCall call) answer;

    Map<String, Object?> reply(int status, [Map<String, String> headers = const {}]) => {
      'statusCode': status,
      'headers': <String, List<String>>{
        'content-type': ['text/plain'],
        for (final MapEntry(:key, :value) in headers.entries) key: [value],
      },
      'body': Uint8List.fromList(utf8.encode('ok')),
      'isRedirect': status >= 300 && status < 400,
    };

    setUp(() {
      calls = [];
      answer = (_) => reply(200);
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return answer(call);
      });
    });

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Map<Object?, Object?> args(MethodCall call) => call.arguments as Map<Object?, Object?>;

    Map<String, dynamic> headersOf(MethodCall call) => (args(call)['headers']! as Map<Object?, Object?>).cast();

    /// [call] as OkHttp sends it: a form encoded from the map in an order of its own, a JSON body as UTF-8.
    _Sent wire(MethodCall call) {
      final a = args(call);
      final headers = headersOf(call);
      final (method, type, body) = switch (call.method) {
        'get' => ('GET', _header(headers, 'content-type'), const <int>[]),
        'postForm' => (
          'POST',
          _form,
          _okHttpForm((a['body']! as Map<Object?, Object?>).cast<String, String>().entries.toList().reversed),
        ),
        'postJson' => ('POST', 'application/json; charset=utf-8', utf8.encode(a['body']! as String)),
        'postMultipart' => ('POST', 'multipart/form-data; boundary=okhttp', utf8.encode('parts')),
        final m => throw StateError(m),
      };
      return (
        method: method,
        uri: Uri.parse(a['url']! as String),
        headers: {...headers..removeWhere((k, _) => k.toLowerCase() == 'content-type'), 'content-type': ?type},
        body: body,
      );
    }

    Dio kotlinDio() {
      final dio = Dio(BaseOptions(baseUrl: baseUrl));
      return dio
        ..httpClientAdapter = RequestSignTransport(KotlinHttpClientAdapter(KotlinHttpClient(android: true)))
        ..interceptors.add(const ClientMarkerInterceptor())
        ..interceptors.add(RequestSignInterceptor(dio));
    }

    NetClientProvider client() =>
        NetClientProvider.buildNoCookie(dio: kotlinDio(), cookie: CookieProvider.buildEmpty());

    const session = {'Cookie': 's_auth=synthetic'};

    test('a form is signed by its fields, whatever order and spelling OkHttp writes them in', () async {
      final resp = await client()
          .postForm(
            '$baseUrl/forum.php?mod=post&action=reply&fid=2',
            data: <String, String>{'message': '你好 world+1%41&x=y', 'formhash': 'abcd1234', 'empty': '', 'a[]': '1'},
          )
          .run();
      expect(resp.getOrElse((e) => throw e).statusCode, 200);
      final call = calls.single;
      expect(call.method, 'postForm');
      expect(args(call)['body'], isA<Map<Object?, Object?>>(), reason: 'the map itself goes to Kotlin');
      _expectSigned(signer, wire(call));
    });

    test('a read, a JSON body and a multipart form', () async {
      final c = client();
      await c.get('$baseUrl/forum.php?mod=viewthread&tid=5&tsdmapp=json', queryParameters: {'q': '中 文'}).run();
      await c.postJson('$baseUrl/plugin.php?id=pokemon:pokemon&endpoint=x', data: jsonEncode({'a': 1, 'b': '中'})).run();
      // As `postMultipartForm` posts on Android: the map itself, its parts written by OkHttp.
      await kotlinDio().post<dynamic>(
        '/home.php?mod=spacecp&ac=profile&tsdmapp=json',
        data: <String, Object?>{'formhash': 'XXXXXXXX'},
        options: Options(contentType: Headers.multipartFormDataContentType),
      );
      expect(calls.map((c) => c.method), ['get', 'postJson', 'postMultipart']);
      for (final c in calls) {
        _expectSigned(signer, wire(c));
      }
      expect(wire(calls[2]).uri.queryParameters, containsPair('tsdmapp', 'json'));
    });

    test('each hop of a redirect is a request of its own to Kotlin, signed for its own url', () async {
      answer = (call) => switch (Uri.parse(args(call)['url']! as String).queryParameters['mod']) {
        'redirect' => reply(302, {'location': '/forum.php?mod=viewthread&tid=5&tsdmapp=json&tsdmv=4'}),
        'viewthread' => reply(301, {'location': '$baseUrl/forum.php?mod=final&tsdmapp=json'}),
        _ => reply(200),
      };
      final resp = await client()
          .get('$baseUrl/forum.php?mod=redirect&goto=lastpost&tid=5&tsdmapp=json', options: Options(headers: session))
          .run();
      final value = resp.getOrElse((e) => throw e);
      expect(value.statusCode, 200);
      expect(value.isRedirect, isTrue);
      expect(calls.map((c) => c.method), ['get', 'get', 'get']);
      expect(calls.map((c) => args(c)['followRedirects']), everyElement(isFalse));
      expect(calls.map((c) => args(c)['singleAttempt']), everyElement(isFalse));
      for (final c in calls) {
        _expectSigned(signer, wire(c));
      }
      expect(calls.map((c) => _signOf(wire(c))!.split('.')[3]).toSet(), hasLength(3));
      expect(calls.map((c) => _header(headersOf(c), 'cookie')), everyElement('s_auth=synthetic'));
      expect(calls.map((c) => _header(headersOf(c), tsdmAppClientHeader)), everyElement(tsdmAppClientValue));
    });

    test('a redirected form is read with a GET, as OkHttp read it: no body, no type, signed as a GET', () async {
      for (final status in [301, 302, 303]) {
        calls.clear();
        answer = (call) =>
            call.method == 'postForm' ? reply(status, {'location': '/forum.php?mod=result&tsdmapp=json'}) : reply(200);
        final resp = await client().postForm('$baseUrl/forum.php?mod=post', data: <String, String>{'a': 'b'}).run();
        expect(resp.getOrElse((e) => throw e).statusCode, 200, reason: '$status');
        expect(calls.map((c) => c.method), ['postForm', 'get'], reason: '$status');
        expect(args(calls[0])['followRedirects'], isFalse);
        expect(args(calls[0])['singleAttempt'], isFalse);
        expect(_header(headersOf(calls[1]), 'content-type'), isNull);
        for (final c in calls) {
          _expectSigned(signer, wire(c), reason: '$status ${c.method}');
        }
      }
    });

    test('a form answered 307 or 308 is posted again to the new url, signed for it', () async {
      for (final status in [307, 308]) {
        calls.clear();
        answer = (call) => args(call)['url'].toString().contains('mod=post')
            ? reply(status, {'location': '/forum.php?mod=moved&tsdmapp=json'})
            : reply(200);
        final resp = await client().postForm('$baseUrl/forum.php?mod=post', data: <String, String>{'a': 'b c'}).run();
        expect(resp.getOrElse((e) => throw e).statusCode, 200, reason: '$status');
        expect(calls.map((c) => c.method), ['postForm', 'postForm'], reason: '$status');
        expect(args(calls[1])['body'], {'a': 'b c'});
        for (final c in calls) {
          _expectSigned(signer, wire(c), reason: '$status');
        }
      }
    });

    test('a single attempt is never followed, and stays one', () async {
      answer = (_) => reply(302, {'location': '/forum.php?mod=next'});
      final c = client();
      final form = await c
          .postForm('$baseUrl/forum.php?mod=post', data: <String, String>{'a': 'b'}, singleAttempt: true)
          .run();
      expect(form.isLeft() || form.getOrElse((e) => throw e).statusCode == 302, isTrue);
      await c.get('$baseUrl/forum.php?mod=misc&action=vote', singleAttempt: true).run();
      // A single attempt that did not say itself to follow none: Kotlin follows none for it either way.
      await kotlinDio().post<dynamic>(
        '/forum.php?mod=post2',
        data: <String, String>{'a': 'b'},
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          extra: {singleAttemptHttpRequestKey: true},
          validateStatus: (_) => true,
        ),
      );
      expect(calls.map((c) => c.method), ['postForm', 'get', 'postForm']);
      expect(calls.map((c) => args(c)['singleAttempt']), everyElement(isTrue));
      for (final c in calls) {
        _expectSigned(signer, wire(c));
      }
    });

    test(
      'the session stays on the host asked for, as Kotlin kept it; the answer of another host sets no cookie',
      () async {
        answer = (call) => switch (Uri.parse(args(call)['url']! as String).host) {
          baseHost => reply(302, {'location': 'https://$baseHostAlt/forum.php?mod=alt'}),
          baseHostAlt => reply(302, {'location': 'https://cdn.example.com/file'}),
          _ => reply(200, {'set-cookie': 's_auth=foreign'}),
        };
        final resp = await client()
            .get(
              '$baseUrl/forum.php?mod=attachment&aid=1',
              options: Options(headers: {...session, 'X-Tsdmapp-Device': 'd'}),
            )
            .run();
        final value = resp.getOrElse((e) => throw e);
        expect(value.statusCode, 200);
        expect(value.headers['set-cookie'], isNull);
        expect(calls.map((c) => Uri.parse(args(c)['url']! as String).host), [baseHost, baseHostAlt, 'cdn.example.com']);
        expect(_header(headersOf(calls[0]), 'cookie'), 's_auth=synthetic');
        // The forum's other host is another host to Kotlin's rule: no session, but the app's marker and a signature.
        expect(_header(headersOf(calls[1]), 'cookie'), isNull);
        expect(_header(headersOf(calls[1]), 'x-tsdmapp-device'), isNull);
        expect(_header(headersOf(calls[1]), tsdmAppClientHeader), tsdmAppClientValue);
        _expectSigned(signer, wire(calls[1]));
        expect(
          headersOf(
            calls[2],
          ).keys.where((k) => k.toLowerCase().startsWith('x-tsdmapp-') || k.toLowerCase() == 'cookie'),
          isEmpty,
        );
      },
    );

    test('a redirect without a place to go is the answer; too many hops fail', () async {
      answer = (_) => reply(302);
      final none = await client().get('$baseUrl/forum.php?mod=a', options: Options(validateStatus: (_) => true)).run();
      expect(none.getOrElse((e) => throw e).statusCode, 302);
      expect(calls, hasLength(1));

      calls.clear();
      var n = 0;
      answer = (_) => reply(302, {'location': '/forum.php?mod=hop${n++}'});
      final many = await client().get('$baseUrl/forum.php?mod=a').run();
      expect(many.isLeft(), isTrue);
      expect(calls, hasLength(21), reason: 'the request and the 20 redirects OkHttp follows');
    });

    test('a request without a session to another host is still followed by Kotlin itself', () async {
      await client().get('https://cdn.example.com/a.png').run();
      expect(args(calls.single).containsKey('followRedirects'), isFalse);
      expect(_signOf(wire(calls.single)), isNull);
    });
  });
}
