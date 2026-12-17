/// The app's request signature for the forum's plugin (`X-Tsdmapp-Sign`, 4.6.0; since 4.8.0 in format 2, whose own
/// tests are `test_1499_request_sign_v2_test.dart`) and the update it may require:
///
/// 1. the derived key is that of the plugin's test vector; the key comes as it is or masked;
/// 2. a build without the key sends no signature; one with it signs the forum's scripts and nothing else;
/// 3. the forum's time is learned from its answers; a signature refused for the time is sent again once with it
///    (an API request whatever it is, a page in the JSON mode only when it reads);
/// 4. any other refusal (`error: sign`, `error: browser`) is no answer for that request only: the API is not taken
///    for missing;
/// 5. `app_required` of `status` (or of a refusal) locks a build older than it, never an unknown one.
library;

import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/features/update/cubit/update_cubit.dart';
import 'package:tsdm_client/features/update/view/update_page.dart';
import 'package:tsdm_client/features/update/widgets/forced_update_gate.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/request_sign.dart';

import 'tsdmapp_v4_fake.dart';

// The plugin's published test vector (spec 4.6.0): a master key of bytes 0..31, build 188.
const _master = '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f';
const _key188 = '456cfa02a7a29ad5420cb9d464ea25077961d5e183d5056569c10c44eef951a0';
const _ts = 1796880000;

/// The signature header of [signer] for one fixed request: the same from two signers means the same key.
String _probe(RequestSigner signer) => signer.header(
  method: 'GET',
  uri: Uri.parse('$baseUrl/plugin.php?id=tsdmapp:api&action=notify'),
  body: RequestSigner.bodyOfBytes(null, const []),
  serverSeconds: _ts,
  nonce: '0123456789abcdef',
);

List<int> _bytes(String hex) => [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];

String _hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// One answer of [_Forum].
typedef _Reply = ({int status, Object body, Map<String, String> headers});

_Reply _json(Map<String, Object?> body, {Map<String, String> headers = const {}}) =>
    (status: 200, body: body, headers: headers);

_Reply _page(String html, {Map<String, String> headers = const {}}) => (status: 200, body: html, headers: headers);

/// Answers each request by [answer] and keeps what was sent.
final class _Forum implements HttpClientAdapter {
  _Forum(this.answer);

  final _Reply Function(RequestOptions options, int index) answer;
  final sent = <RequestOptions>[];

  List<String?> get signatures => [for (final o in sent) o.headers[tsdmAppSignHeader] as String?];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (requestStream != null) {
      await requestStream.drain<void>();
    }
    sent.add(options);
    final reply = answer(options, sent.length - 1);
    final body = reply.body;
    final json = body is Map;
    return ResponseBody.fromString(
      json ? jsonEncode(body) : '$body',
      reply.status,
      headers: {
        Headers.contentTypeHeader: [if (json) 'application/json; charset=utf-8' else 'text/html; charset=utf-8'],
        for (final MapEntry(:key, :value) in reply.headers.entries) key: [value],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// A dio with the app's signing, answered by [forum].
Dio _dio(_Forum forum) {
  final dio = Dio(BaseOptions(baseUrl: baseUrl));
  return dio
    ..httpClientAdapter = RequestSignTransport(forum)
    ..interceptors.add(RequestSignInterceptor(dio));
}

/// A client of the app (cookies, the error handler…) over [_dio].
NetClientProvider _client(_Forum forum) => NetClientProvider.buildNoCookie(dio: _dio(forum));

/// An HTTP date of the Unix second [seconds].
String _httpDate(int seconds) => HttpDate.format(DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true));

/// The `ts` of a signature header.
int _tsOf(String header) => int.parse(header.split('.')[2]);

/// The nonce of a signature header.
String _nonceOf(String header) => header.split('.')[3];

void main() {
  setUpAll(registerV4TestServices);
  tearDownAll(resetV4TestServices);

  final signer = RequestSigner(188, _bytes(_key188));
  // Device clock: fixed. The forum is told to be [_ts] in most tests.
  final deviceNow = DateTime.fromMillisecondsSinceEpoch((_ts - 1000) * 1000, isUtc: true);

  setUp(() {
    TsdmAppApi.reset();
    TsdmAppApi.quietEntry = false;
    ServerClock.reset();
    ServerClock.now = () => deviceNow;
    RequestSigner.current = signer;
  });

  tearDown(() {
    TsdmAppApi.reset();
    TsdmAppApi.quietEntry = true;
    ServerClock.reset();
    RequestSigner.current = RequestSigner.fromEnvironment();
  });

  group('the signature', () {
    test("the key of a build is derived as the plugin's test vector", () {
      expect(_hex(RequestSigner.deriveKey(_bytes(_master), 188)), _key188);
      expect(_probe(signer), matches(RegExp(r'^2\.188\.[0-9]{1,12}\.[0-9a-f]{16}\.[0-9a-f]{64}$')));
    });

    test('the key comes as it is or masked, either case; anything else is no key', () {
      final mask = List<int>.generate(32, (i) => (i * 37 + 11) & 0xff);
      final masked = _hex([...mask, for (var i = 0; i < 32; i++) _bytes(_key188)[i] ^ mask[i]]);
      expect(_probe(RequestSigner.parse('188', _key188)!), _probe(signer));
      expect(_probe(RequestSigner.parse('188', masked)!), _probe(signer));
      expect(_probe(RequestSigner.parse('188', _key188.toUpperCase())!), _probe(signer));
      expect(_probe(RequestSigner.parse('189', _key188)!), isNot(_probe(signer)));
      for (final (kid, key) in [
        ('', _key188),
        ('0', _key188),
        ('0188', _key188),
        ('1234567890', _key188),
        ('18a', _key188),
        ('188', ''),
        ('188', _key188.substring(2)),
        ('188', '${_key188}00'),
        ('188', 'zz${_key188.substring(2)}'),
      ]) {
        expect(RequestSigner.parse(kid, key), isNull, reason: '"$kid" "$key"');
      }
    });

    test('a build without the dart defines has no signer; with them, the one they name', () {
      // Run once with `--dart-define=TSDMAPP_SIGN_KID=188 --dart-define=TSDMAPP_SIGN_KEY=<the masked test key>`.
      if (const String.fromEnvironment('TSDMAPP_SIGN_KID').isEmpty) {
        expect(RequestSigner.fromEnvironment(), isNull);
      } else {
        expect(_probe(RequestSigner.fromEnvironment()!), _probe(signer));
      }
    });
  });

  group('which requests are signed', () {
    test('a build without the key sends no signature', () async {
      RequestSigner.current = null;
      final forum = _Forum((_, _) => _json({'ok': 1}));
      final dio = _dio(forum);
      await dio.get<dynamic>('$baseUrl/plugin.php?id=tsdmapp:api&action=notify');
      await dio.get<dynamic>('$baseUrl/forum.php?mod=viewthread&tid=1&tsdmapp=json');
      expect(forum.signatures, [null, null]);
    });

    test("the forum's scripts, nothing else", () async {
      final forum = _Forum((_, _) => _page('ok'));
      final dio = _dio(forum);
      await dio.get<dynamic>('$baseUrl/plugin.php?id=tsdmapp:api&action=notify');
      await dio.get<dynamic>('$baseUrl/source/plugin/tsdmapp/poll.php?action=notify');
      await dio.post<dynamic>('https://$baseHostAlt/forum.php?mod=post&action=reply', data: {'message': 'x'});
      await dio.get<dynamic>('$baseUrl/data/attachment/forum/a.jpg');
      await dio.get<dynamic>('https://img.$baseHostAlt/img01/a.php');
      await dio.get<dynamic>('https://example.com/forum.php');
      expect(forum.signatures.map((s) => s != null), [true, true, true, false, false, false]);
    });

    test('nothing that tells a browser is sent', () async {
      final forum = _Forum((_, _) => _json({'ok': 1}));
      await _dio(forum).get<dynamic>('$baseUrl/plugin.php?id=tsdmapp:api&action=notify');
      final names = forum.sent.single.headers.keys.map((k) => k.toLowerCase());
      expect(names.where((k) => k == 'origin' || k.startsWith('sec-fetch-')), isEmpty);
    });
  });

  group("the forum's time", () {
    test('is learned from Date and X-Tsdmapp-Time', () async {
      final forum = _Forum(
        (_, i) => _page(
          'ok',
          headers: {
            'date': _httpDate(_ts + i * 10),
            if (i == 1) tsdmAppTimeHeader: '${_ts + 500}',
          },
        ),
      );
      final dio = _dio(forum);
      await dio.get<dynamic>('$baseUrl/index.php');
      expect(_tsOf(forum.signatures[0]!), _ts - 1000, reason: 'the device clock before any answer');
      await dio.get<dynamic>('$baseUrl/index.php');
      expect(_tsOf(forum.signatures[1]!), _ts, reason: 'the Date of the first answer');
      await dio.get<dynamic>('$baseUrl/index.php');
      expect(_tsOf(forum.signatures[2]!), _ts + 500, reason: 'X-Tsdmapp-Time over Date');
      expect(ServerClock.offsetSeconds, 1020, reason: 'the Date of the last answer');
    });

    test('an API request refused for the time is sent again once, with the time the refusal named', () async {
      final forum = _Forum(
        (o, i) => i == 0
            ? _json({'ok': 0, 'error': 'sign', 'reason': 'time', 'time': _ts, 'app_required': 0})
            : _json({'ok': 1, 'version': '4.6.0', 'uid': 1000, 'notices': <Object>[]}),
      );
      final answer = await TsdmAppApi.ask(_client(forum), 'notify');
      expect(answer, isNotNull);
      expect(answer!['ok'], 1);
      expect(forum.sent, hasLength(2));
      expect(_tsOf(forum.signatures[0]!), _ts - 1000);
      expect(_tsOf(forum.signatures[1]!), _ts);
      expect(_nonceOf(forum.signatures[1]!), isNot(_nonceOf(forum.signatures[0]!)), reason: 'signed anew');
    });

    test('a POST of the API refused for the time is sent again as well: refused before the action ran', () async {
      final forum = _Forum(
        (o, i) => i == 0 ? _json({'ok': 0, 'error': 'sign', 'reason': 'time', 'time': _ts}) : _json({'ok': 1}),
      );
      final answer = await TsdmAppApi.post(_client(forum), 'seen', {'formhash': 'XXXXXXXX', 'ids': '1'});
      expect(answer?['ok'], 1);
      expect(forum.sent.map((o) => o.method), ['POST', 'POST']);
    });

    test('refused for the time again: no answer, and the API is not taken for missing', () async {
      final forum = _Forum((_, _) => _json({'ok': 0, 'error': 'sign', 'reason': 'time', 'time': _ts}));
      expect(await TsdmAppApi.ask(_client(forum), 'notify'), isNull);
      expect(forum.sent, hasLength(2));
      expect(TsdmAppApi.knownUnavailable, isFalse);
    });

    test('a page of the JSON mode refused for the time is asked again when it reads, never when it writes', () async {
      final forum = _Forum(
        (o, i) => i == 0 || o.method == 'POST'
            ? _page('<html>web page</html>', headers: {tsdmAppSignErrorHeader: 'time', tsdmAppTimeHeader: '$_ts'})
            : _json({'type': 'thread'}),
      );
      final dio = _dio(forum);
      final read = await dio.get<dynamic>('$baseUrl/forum.php?mod=viewthread&tid=1&tsdmapp=json');
      expect((read.data as Map)['type'], 'thread');
      expect(forum.sent, hasLength(2));
      expect(_tsOf(forum.signatures[1]!), _ts);

      forum.sent.clear();
      await dio.post<dynamic>('$baseUrl/forum.php?mod=post&action=reply&tsdmapp=json', data: {'message': 'x'});
      await dio.get<dynamic>('$baseUrl/forum.php?mod=misc&action=x&formhash=XXXXXXXX&tsdmapp=json');
      expect(forum.sent.map((o) => o.method), ['POST', 'GET'], reason: 'a write is never sent twice');
    });

    test('a page refused for another reason is not asked again', () async {
      final forum = _Forum((_, _) => _page('<html>web page</html>', headers: {tsdmAppSignErrorHeader: 'bad'}));
      await _dio(forum).get<dynamic>('$baseUrl/forum.php?mod=viewthread&tid=1&tsdmapp=json');
      expect(forum.sent, hasLength(1));
    });
  });

  group('other refusals', () {
    for (final refusal in [
      {'ok': 0, 'error': 'sign', 'reason': 'bad', 'time': _ts, 'app_required': 0},
      {'ok': 0, 'error': 'sign', 'reason': 'missing', 'time': _ts, 'app_required': 0},
      {'ok': 0, 'error': 'browser'},
    ]) {
      test('${refusal['error']} ${refusal['reason'] ?? ''}: no answer, asked once, the API still there', () async {
        final forum = _Forum((_, _) => _json(refusal));
        final client = _client(forum);
        expect(await TsdmAppApi.ask(client, 'notify'), isNull);
        expect(await TsdmAppApi.askWaiting(client, 'titleshop'), isNull);
        expect(await TsdmAppApi.post(client, 'seen', {'formhash': 'XXXXXXXX'}), isNull);
        expect(forum.sent, hasLength(3));
        expect(TsdmAppApi.knownUnavailable, isFalse);
      });
    }
  });

  group('app_required', () {
    test('the predicate: only a known build older than a required one', () {
      expect(isUpdateRequired(required: 200, current: 188), isTrue);
      expect(isUpdateRequired(required: 188, current: 188), isFalse);
      expect(isUpdateRequired(required: 100, current: 188), isFalse);
      expect(isUpdateRequired(required: 0, current: 188), isFalse);
      expect(isUpdateRequired(required: 200, current: 0), isFalse, reason: 'a build number that could not be read');
    });

    test('is told by status, and by a refused signature', () async {
      var required = 190;
      final forum = _Forum(
        (o, _) => o.uri.queryParameters['action'] == 'status'
            ? _json(
                v4Status({
                  'version': '4.6.0',
                  'sign': {'v': 1, 'required': 0, 'min': required},
                  'app_required': required,
                }),
              )
            : _json({'ok': 0, 'error': 'sign', 'reason': 'old', 'time': _ts, 'app_required': 195}),
      );
      final client = _client(forum);
      expect(TsdmAppApi.appRequired.value, 0);
      await TsdmAppApi.ensureStatus(client);
      expect(TsdmAppApi.appRequired.value, 190);
      expect(await TsdmAppApi.ask(client, 'notify'), isNull);
      expect(TsdmAppApi.appRequired.value, 195);
      required = 0;
      TsdmAppApi.pluginInfo.value = null;
      await TsdmAppApi.ensureStatus(client);
      expect(TsdmAppApi.appRequired.value, 0, reason: 'lowered again by the forum');
    });

    test('a status of an older plugin, without it, requires nothing', () async {
      final forum = _Forum((_, _) => _json(v4Status()));
      await TsdmAppApi.ensureStatus(_client(forum));
      expect(TsdmAppPluginInfo.fromAnswer(v4Status()), isNotNull);
      expect(TsdmAppApi.appRequired.value, 0);
    });

    testWidgets('the gate covers the app only while this build is older, and leads to the update page', (
      tester,
    ) async {
      final updates = UpdateCubit();
      addTearDown(updates.close);
      // A check in progress: nothing is asked of the network when the page opens.
      updates.emit(const UpdateCubitState(loading: true));
      await tester.pumpWidget(
        TranslationProvider(
          child: BlocProvider.value(
            value: updates,
            child: Builder(
              builder: (context) => MaterialApp(
                locale: TranslationProvider.of(context).flutterLocale,
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                supportedLocales: AppLocaleUtils.supportedLocales,
                builder: (context, child) => ForcedUpdateGate(currentBuild: 188, child: child!),
                home: const Scaffold(body: Text('the app')),
              ),
            ),
          ),
        ),
      );
      expect(find.text('the app'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);

      TsdmAppApi.appRequired.value = 200;
      await tester.pump();
      expect(find.byType(FilledButton), findsOneWidget);
      // Still mounted, out of reach.
      expect(find.text('the app', skipOffstage: false), findsOneWidget);

      await tester.tap(find.byType(FilledButton));
      // The check in progress spins: no settling.
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.byType(UpdatePage), findsOneWidget);

      // Back leaves the update page for the gate, never the gate itself.
      expect(await ForcedUpdateBackGuard().didPopRoute(), isTrue);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(UpdatePage), findsNothing);
      expect(find.byType(FilledButton), findsOneWidget);

      TsdmAppApi.appRequired.value = 188;
      await tester.pump();
      expect(find.byType(FilledButton), findsNothing);
      // The guard goes by the running build: nothing required, the back button is the router's.
      TsdmAppApi.appRequired.value = 0;
      expect(await ForcedUpdateBackGuard().didPopRoute(), isFalse);
    });
  });
}
