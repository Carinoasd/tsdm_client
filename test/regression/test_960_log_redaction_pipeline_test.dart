import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:talker/talker.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/login_device/login_device_identity.dart';
import 'package:tsdm_client/features/settings/repositories/webdav_client.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/utils/log_redaction.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/redacting_talker.dart';

/// P17: no secret reaches a log, whatever the channel.
///
/// The app's own logger ([buildRedactingTalker]: the console output, the lines of the log file, the history the debug
/// page shows and exports) takes requests, answers and exceptions carrying every kind of secret the app handles, sent
/// through the real forum client ([NetClientProvider.build] and its interceptors) and the WebDAV client; nothing of a
/// secret is in any of the three outputs, while the methods, paths, actions, statuses and field names still are.
/// Then every kind once more in each of the shapes a log line can carry it (a request, an answer, an exception), the
/// line format of the log files ([formatLogLine], the background isolates' too) and the redaction of a log written
/// by an older version ([redactLogText]). No live request, no real account.

// ---------------------------------------------------------------------------------------------------------------------
// Secrets: each one distinct, so a leak tells which kind leaked.

const _loginPassword = 'Login pass 7c1@x';
const _loginAnswer = 'Kyoto LoginAnswer 3f';
const _adminPassword = 'AdminPw-9d2e';
const _adminAnswer = 'AdminAnswer-5b7a';
const _adminToken = 'adm1nT0ken0123456789abcdef';
const _deviceId = '1b4e28ba-2fa1-41d2-883f-0016d3cca427';
const _requestSign =
    '2.189.1797000000.0123456789abcdef.117d05c9163e63dd3858b2308496b4785ccdedd1c9807c74bd98bbc1dd49c525';
const _authCookie = 'a7Fk2%09QxAuthCookieZ';
const _saltCookie = 'Sa1tKeyCk8';
const _sidCookie = 'S1dCookieQ4';
const _stCookie = 'StSign9a7c';
const _siteClearance = 'CfClear.7x-Q_9a1c';
const _formHash = 'YYYYYYYY';
const _webdavUser = 'davuser.secret';
const _webdavPassword = 'DavPass-31x!';
const _digestResponse = 'DigestResp6629fae4';
const _email = 'alice.secret@example.org';
const _newEmail = 'new.mailbox@example.net';
const _seccode = 'QK7P';
const _secanswer = 'SecAnswer-88';
const _secverify = 'SecVerify-0217';
const _oldPassword = 'OldPw-41aa';
const _newPassword = 'NewPw-52bb';
const _newAnswer = 'NewAnswer-63cc';
const _syncDocument = '{"drafts":[{"text":"SyncDraft-74dd"}]}';
const _pmText = 'PrivateMessage-85ee hello';
const _replyText = 'ReplyBody-96ff quote';
const _subjectText = 'ThreadSubject-07gg';

/// Every secret value above (the questionid is a choice, not a secret value of its own).
const _secrets = <String, String>{
  'login password': _loginPassword,
  'login security answer': _loginAnswer,
  'admin password': _adminPassword,
  'admin security answer': _adminAnswer,
  'admin token': _adminToken,
  'device id': _deviceId,
  'request signature': _requestSign,
  'forum cookie auth': _authCookie,
  'forum cookie saltkey': _saltCookie,
  'forum cookie sid': _sidCookie,
  'forum cookie other': _stCookie,
  'site clearance': _siteClearance,
  'formhash': _formHash,
  'webdav user': _webdavUser,
  'webdav password': _webdavPassword,
  'webdav digest': _digestResponse,
  'email': _email,
  'new email': _newEmail,
  'captcha': _seccode,
  'secqaa answer': _secanswer,
  'captcha check': _secverify,
  'old password': _oldPassword,
  'new password': _newPassword,
  'new security answer': _newAnswer,
  'sync document': 'SyncDraft-74dd',
  'private message': 'PrivateMessage-85ee',
  'reply body': 'ReplyBody-96ff',
  'thread subject': 'ThreadSubject-07gg',
};

/// The forms a secret can take in a log: as it is, url-encoded (form bodies, queries), base64 (basic authentication).
List<String> _formsOf(String secret) => {
  secret,
  Uri.encodeQueryComponent(secret),
  Uri.encodeComponent(secret),
  base64Encode(utf8.encode(secret)),
}.toList();

final String _webdavBasic = base64Encode(utf8.encode('$_webdavUser:$_webdavPassword'));

/// The lines of two values of a form of the forms plugin: the addresses of a field of several lines, a description.
const _formPostCovers = ['Cover-1a2b', 'Cover-3c4d', 'Cover-5e6f'];
const _formPostIntro = ['Intro-7a8b', 'Intro-9c0d', 'Intro-1e2f'];

// ---------------------------------------------------------------------------------------------------------------------
// What the logger wrote.

final _console = <String>[];
final _fileLines = <String>[];

/// Everything the three outputs of the logger hold.
String _allOutput() => [
  ..._console,
  ..._fileLines,
  ...talker.history.map((e) => e.generateTextMessage()),
].join('\n');

/// Expect no form of any secret in [output] (or only those of [kinds]).
void _expectNoSecret(String output, {Iterable<String>? kinds, String? reason}) {
  final checked = kinds == null ? _secrets : {for (final k in kinds) k: _secrets[k]!};
  for (final MapEntry(key: kind, value: secret) in checked.entries) {
    // A secret with spaces must not leak in part either: each longer word of it is looked for too.
    final words = secret.split(' ').where((w) => w.length >= 6 && w != secret);
    for (final form in [..._formsOf(secret), ...words]) {
      expect(output, isNot(contains(form)), reason: '${reason ?? ''} $kind leaked as "$form"');
    }
  }
  expect(output, isNot(contains(_webdavBasic)), reason: '${reason ?? ''} webdav basic credentials leaked');
}

// ---------------------------------------------------------------------------------------------------------------------
// A forum answering the requests of the test.

/// One request as the adapter received it: proves the secrets were really sent, and so went through the client.
typedef _Sent = ({String method, Uri uri, Map<String, dynamic> headers, String body});

final class _Forum implements HttpClientAdapter {
  final sent = <_Sent>[];

  static ResponseBody _text(String body, int status, {Map<String, List<String>> headers = const {}}) =>
      ResponseBody.fromString(
        body,
        status,
        headers: {
          Headers.contentTypeHeader: ['text/html; charset=utf-8'],
          ...headers,
        },
      );

  static ResponseBody _json(Object body, int status) => ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = <int>[];
    if (requestStream != null) {
      await requestStream.forEach(bytes.addAll);
    }
    sent.add((method: options.method, uri: options.uri, headers: Map.of(options.headers), body: utf8.decode(bytes)));
    final query = options.uri.queryParameters;
    final path = options.uri.path;
    switch ((path, query['mod'] ?? query['id'], query['action'] ?? query['ac'])) {
      case ('/member.php', 'logging', 'login') when options.method == 'GET':
        // The login page: session cookies, the form hash, the account's email.
        return _text(
          '<form><input type="hidden" name="formhash" value="$_formHash" /></form><p>$_email</p>',
          200,
          headers: {
            'set-cookie': [
              'Ystv_2132_auth=$_authCookie; path=/; httponly',
              'Ystv_2132_saltkey=$_saltCookie; expires=Wed, 21 Oct 2026 07:28:00 GMT; path=/',
              'Ystv_2132_sid=$_sidCookie; path=/',
            ],
          },
        );
      case ('/member.php', 'logging', 'login'):
        // A failing login answers with an error page echoing the form (as a broken theme might).
        return _text('<p>error</p><input name="password" value="$_loginPassword"><p>$_email</p>', 500);
      case ('/misc.php', 'secqaa', 'check'):
        // The connection drops: dart:io names the url in the exception.
        throw HttpException('Connection closed before full header was received', uri: options.uri);
      case ('/plugin.php', 'tsdmapp', 'admin'):
        return _json({'ok': 0, 'error': 'forbidden', 'token': _adminToken, 'formhash': _formHash}, 403);
      case ('/plugin.php', 'tsdmapp', 'notify'):
        return _json({'ok': 0, 'error': 'device_revoked', 'uid': 1031, 'device': _deviceId}, 200);
      case ('/plugin.php', 'tsdmapp', 'sync'):
        return _json({'ok': 0, 'error': 'too_large', 'data': _syncDocument, 'formhash': _formHash}, 413);
      case ('/home.php', 'spacecp', 'profile'):
        throw const SocketException('Connection reset by peer');
      default:
        return _text('<p>ok</p>', 200);
    }
  }

  @override
  void close({bool force = false}) {}
}

/// A logger interceptor printing whole requests and answers, as a debugging session might add: put after the app's
/// own, it shows that even a full dump of the headers and bodies leaves no secret in a log.
final class _DumpInterceptor extends Interceptor with LoggerMixin {
  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    debug('request ${options.method} ${options.uri} headers=${options.headers} data=${options.data}');
    handler.next(options);
  }

  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    debug('answer ${response.statusCode} ${response.requestOptions.uri}\n${response.headers}body=${response.data}');
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    error(
      'failed ${err.requestOptions.method} ${err.requestOptions.uri} headers=${err.requestOptions.headers} '
      'data=${err.requestOptions.data} answer=${err.response?.data}',
      err,
      err.stackTrace,
    );
    handler.next(err);
  }
}

/// A log entry made outside the talker methods, whose text has a field of its own.
final class _HttpLog extends TalkerLog {
  _HttpLog(super.message, this.headers) : super(logLevel: LogLevel.info);

  final Map<String, String> headers;

  @override
  String generateTextMessage({TimeFormat timeFormat = TimeFormat.timeAndSeconds}) =>
      '${super.generateTextMessage(timeFormat: timeFormat)} headers=$headers';
}

final class _Repository with LoggerMixin {}

void main() {
  setUpAll(() {
    talker = buildRedactingTalker(console: _console.add, writeLine: _fileLines.add);
  });

  setUp(() {
    _console.clear();
    _fileLines.clear();
    talker.cleanHistory();
  });

  group('the whole pipeline', () {
    late _Forum forum;
    late NetClientProvider client;

    setUp(() {
      getIt
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerSingleton<NetErrorSaver>(NetErrorSaver());
      LoginDeviceIdentity.id = _deviceId;
      TsdmAppApi.pluginInfo.value = const TsdmAppPluginInfo(version: '3.9.0', api: 16, nodoc: true, device: true);
      forum = _Forum();
      final dio = Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum;
      client = NetClientProvider.build(dio: dio);
      dio.interceptors.add(_DumpInterceptor());
    });

    tearDown(() async {
      LoginDeviceIdentity.reset();
      TsdmAppApi.pluginInfo.value = null;
      await getIt.reset();
    });

    test('requests, answers and failures carrying every secret leave none in any output', () async {
      final repo = _Repository();
      Future<void> send(AsyncEither<Response<dynamic>> request, String what) async {
        final result = await request.run();
        // As the repositories do with a failure: handled, or put in a line.
        if (result.getLeft().toNullable() case final failure?) {
          talker.handle(failure, StackTrace.current, 'while $what');
          repo.error('$what failed: $failure');
        }
      }

      // The login page sets the session cookies; every later request sends them.
      await send(client.get('$baseUrl/member.php?mod=logging&action=login'), 'login page');
      await send(
        client.postForm(
          '$baseUrl/member.php?mod=logging&action=login&loginsubmit=yes&inajax=1',
          data: {
            'formhash': _formHash,
            'username': 'Alice',
            'password': _loginPassword,
            'questionid': '3',
            'answer': _loginAnswer,
          },
          tsdmAppJson: false,
        ),
        'login',
      );
      // The security question check of a post form: the answer is in the query.
      await send(
        client.get('$baseUrl/misc.php?mod=secqaa&action=check&inajax=1&idhash=qS0&secverify=$_secverify'),
        'secqaa check',
      );
      await send(
        client.postForm(
          '$baseUrl/plugin.php?id=tsdmapp&action=admin&op=login',
          data: {
            'formhash': _formHash,
            'admintoken': _adminToken,
            'password': _adminPassword,
            'questionid': '2',
            'answer': _adminAnswer,
          },
          headers: {'X-Tsdmapp-Admin': _adminToken},
        ),
        'admin login',
      );
      await send(client.get('$baseUrl/plugin.php?id=tsdmapp&action=notify&tsdmapp_device=$_deviceId'), 'notify');
      await send(
        client.postForm(
          '$baseUrl/plugin.php?id=tsdmapp&action=sync&formhash=$_formHash',
          data: {'formhash': _formHash, 'data': _syncDocument},
        ),
        'sync push',
      );
      await send(
        client.postForm(
          '$baseUrl/forum.php?mod=post&action=reply&tid=1&replysubmit=yes',
          data: {
            'formhash': _formHash,
            'subject': _subjectText,
            'message': _replyText,
            'seccodeverify': _seccode,
            'secanswer': _secanswer,
          },
        ),
        'reply',
      );
      await send(
        client.postForm(
          '$baseUrl/home.php?mod=spacecp&ac=pm&op=send&touid=5&pmid=0',
          data: {'formhash': _formHash, 'message': _pmText},
        ),
        'private message',
      );
      await send(
        client.postForm(
          '$baseUrl/home.php?mod=spacecp&ac=profile&op=password',
          data: {
            'formhash': _formHash,
            'oldpassword': _oldPassword,
            'newpassword': _newPassword,
            'newpassword2': _newPassword,
            'emailnew': _newEmail,
            'questionidnew': '4',
            'answernew': _newAnswer,
          },
        ),
        'password change',
      );

      // WebDAV: its own bare client; a failing check is logged as the backup repository does.
      final webdav = WebdavClient(
        baseUrl: Uri.parse('https://$_webdavUser:$_webdavPassword@dav.example.com/dav/'),
        username: _webdavUser,
        password: _webdavPassword,
        dio: Dio()..httpClientAdapter = forum,
      );
      repo.info('webdav: backing up to ${webdav.baseUrl}');
      final check = await webdav.check();
      repo.warning('webdav: check answered $check');

      // A log entry made with logCustom.
      talker.logCustom(
        _HttpLog('custom POST /forum.php formhash=$_formHash', {'Cookie': 'Ystv_2132_auth=$_authCookie'}),
      );

      // The secrets were really sent: the outputs below could have carried them.
      final sentText = forum.sent.map((s) => '${s.method} ${s.uri} ${s.headers} ${s.body}').join('\n');
      for (final secret in [_loginPassword, _adminToken, _deviceId, _authCookie, _secverify, _pmText, _webdavBasic]) {
        expect(
          sentText.contains(secret) || sentText.contains(Uri.encodeQueryComponent(secret)),
          isTrue,
          reason: secret,
        );
      }
      expect(forum.sent.any((s) => '${s.headers['cookie']}'.contains(_authCookie)), isTrue);
      expect(forum.sent.any((s) => s.headers['X-Tsdmapp-Device'] == _deviceId), isTrue);

      final console = _console.join('\n');
      final file = _fileLines.join();
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (name, output) in [('console', console), ('log file', file), ('history', history)]) {
        expect(output, contains(redactionMask), reason: name);
        _expectNoSecret(output, reason: name);
        // What a log is for stays.
        for (final kept in [
          'POST',
          'GET',
          '/member.php',
          'action=login',
          'mod=secqaa',
          'secverify=',
          'action=admin',
          'X-Tsdmapp-Admin',
          'X-Tsdmapp-Device',
          'tsdmapp_device=',
          'action=sync',
          'action=reply',
          'tid=1',
          'ac=pm',
          'op=password',
          'formhash',
          'password',
          'answer',
          'oldpassword',
          'newpassword',
          'emailnew',
          'seccodeverify',
          'secanswer',
          'message',
          'subject',
          'cookie',
          '500',
          '403',
          '413',
          'dav.example.com',
        ]) {
          expect(output, contains(kept), reason: '$name lost "$kept"');
        }
      }
    });

    test('a form of the forms plugin with values of several lines leaves no line of them in any output', () async {
      await client
          .postForm(
            '$baseUrl/plugin.php?id=formpost:preview',
            data: {
              'formhash': _formHash,
              'fp_tpl': '2',
              // The addresses of a field of plugin 2.9.5, one a line; a description with a blank line.
              'fp[cover]': [for (final c in _formPostCovers) 'https://example.com/$c.jpg'].join('\n'),
              'fp[intro]': '${_formPostIntro[0]} one\n${_formPostIntro[1]} two\n\n${_formPostIntro[2]} four',
              'fid': '11',
            },
          )
          .run();
      // Sent with its line breaks: the dump of the request could have carried every line.
      expect(forum.sent.last.body, allOf(contains(_formPostCovers.last), contains('%0A')));
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (name, output) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final line in [..._formPostCovers, ..._formPostIntro]) {
          expect(output, isNot(contains(line)), reason: '$name leaked "$line"');
        }
        _expectNoSecret(output, kinds: ['formhash'], reason: name);
        for (final kept in ['formpost:preview', 'fp[cover]: $redactionMask', 'fp[intro]: $redactionMask', 'fid: 11']) {
          expect(output, contains(kept), reason: '$name lost "$kept"');
        }
      }
    });

    test('a template of the forms plugin with a content of several lines leaves no line of it in any output', () async {
      await client
          .postForm(
            '$baseUrl/plugin.php?id=formpost:app&op=tpl_save',
            data: {
              'utid': '0',
              'name': 'Template-3a4b',
              // The text a field of several lines starts with: its lines after the first carry no mark of the plugin.
              'content': '[b]${_formPostIntro[0]}[/b]\n${_formPostIntro[1]}\n\n${_formPostIntro[2]}',
              'fkey': 'intro',
            },
          )
          .run();
      expect(forum.sent.last.body, allOf(contains(_formPostIntro.last), contains('%0A')));
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (name, output) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final secret in ['Template-3a4b', ..._formPostIntro]) {
          expect(output, isNot(contains(secret)), reason: '$name leaked "$secret"');
        }
        for (final kept in ['op=tpl_save', 'name: $redactionMask', 'content: $redactionMask', 'fkey: intro']) {
          expect(output, contains(kept), reason: '$name lost "$kept"');
        }
      }
    });

    test('form values holding a closing brace leave nothing of them in any output', () async {
      await client
          .postForm(
            '$baseUrl/plugin.php?id=formpost:preview',
            data: {
              'formhash': _formHash,
              'fp_tpl': '2',
              // An archive password with a brace, a code with several, a note of two lines; the last one ends the map.
              'fp[unzip]': 'Unzip-1a2b}Unzip-3c4d',
              'fp[code]': 'Code-5e6f}Code-7a8b}}Code-9c0d',
              'fid': '11',
              'fp[note]': 'Note-1e2f} Note-3a4b\nNote-5c6d}Note-7e8f',
            },
          )
          .run();
      // Sent with its braces: the dump of the request could have carried what follows them.
      expect(forum.sent.last.body, allOf(contains('Unzip-3c4d'), contains('Note-7e8f')));
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (name, output) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final secret in [
          'Unzip-1a2b',
          'Unzip-3c4d',
          'Code-5e6f',
          'Code-7a8b',
          'Code-9c0d',
          'Note-1e2f',
          'Note-3a4b',
          'Note-5c6d',
          'Note-7e8f',
        ]) {
          expect(output, isNot(contains(secret)), reason: '$name leaked "$secret"');
        }
        _expectNoSecret(output, kinds: ['formhash'], reason: name);
        for (final kept in [
          'formpost:preview',
          'fp[unzip]: $redactionMask, fp[code]: $redactionMask, fid: 11, fp[note]: $redactionMask}',
          '<p>ok</p>',
        ]) {
          expect(output, contains(kept), reason: '$name lost "$kept"');
        }
      }
    });

    test('a post body and a private message of several lines leave no line of them in any output', () async {
      await client
          .postForm(
            '$baseUrl/forum.php?mod=post&action=reply&tid=1&replysubmit=yes',
            data: {
              'formhash': _formHash,
              'subject': 'Title-1a2b',
              // A smiley last on the first line, BBCode and a brace in the second, a blank line.
              'message': 'Body-3c4d {:1_2:}\n[b]Body-5e6f[/b] }Body-7a8b\n\nBody-9c0d',
              'usesig': '1',
            },
          )
          .run();
      // The message is the last field of the form; Windows line breaks.
      await client
          .postForm(
            '$baseUrl/home.php?mod=spacecp&ac=pm&op=send&touid=1001&pmid=0',
            data: {'formhash': _formHash, 'message': 'Pm-1e2f\r\nPm-3a4b\r\nPm-5c6d'},
          )
          .run();
      expect(forum.sent.map((s) => s.body).join('\n'), allOf(contains('Body-9c0d'), contains('Pm-5c6d')));
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (name, output) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final secret in [
          'Title-1a2b',
          'Body-3c4d',
          'Body-5e6f',
          'Body-7a8b',
          'Body-9c0d',
          'Pm-1e2f',
          'Pm-3a4b',
          'Pm-5c6d',
        ]) {
          expect(output, isNot(contains(secret)), reason: '$name leaked "$secret"');
        }
        _expectNoSecret(output, kinds: ['formhash'], reason: name);
        for (final kept in [
          'action=reply',
          'subject: $redactionMask, message: $redactionMask, usesig: 1}',
          'ac=pm',
          'message: $redactionMask}',
          '<p>ok</p>',
        ]) {
          expect(output, contains(kept), reason: '$name lost "$kept"');
        }
      }
    });

    test('an exception and its stack trace after a redacted map stay in every output', () {
      talker.error(
        r'reply failed: {"status":0,"tid":5,"message":"Reply-1a2b\nReply-3c4d"}',
        const FormatException('status code of 500'),
        StackTrace.fromString('#0      main (file:///reply_test.dart:1:1)'),
      );
      _Repository().error(
        'pm failed: {touid: 1001, message: Pm-1e2f\nPm-3a4b}',
        const FormatException('status code of 502'),
        StackTrace.fromString('#0      main (file:///pm_test.dart:1:1)'),
      );
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (name, output) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final secret in ['Reply-1a2b', 'Reply-3c4d', 'Pm-1e2f', 'Pm-3a4b']) {
          expect(output, isNot(contains(secret)), reason: '$name leaked "$secret"');
        }
        for (final kept in [
          '"message":$redactionMask}',
          'status code of 500',
          'reply_test.dart',
          'message: $redactionMask}',
          'status code of 502',
          'pm_test.dart',
        ]) {
          expect(output, contains(kept), reason: '$name lost "$kept"');
        }
      }
    });

    test('a closing brace in a nested map, in a list of maps, after a quoted start or last in a value: '
        'nothing of the value in any output', () {
      // As Dart prints them into a debugging line: a form kept inside another map, forms in a list.
      final nested = {
        'form': {'fid': 11, 'fp[unzip]': 'Unzip-1a2b}Unzip-3c4d'},
        'tid': 5,
      };
      final drafts = [
        {'fid': 11, 'fp[code]': 'Code-5e6f}Code-7a8b'},
        {'fid': 12, 'fp[code]': 'Code-9c0d}Code-1e2f'},
      ];
      // The member's own quotes around the first word; a value JSON quotes whole; a brace last in a value.
      final quoted = {'fp[link]': "'Link-7e8f'}Link-9a0b", 'fid': 11};
      final json = jsonEncode({'fp[note]': 'Note-3a4b}Note-5c6d', 'fid': 11});
      final last = {'fp[unzip]': 'Unzip-5c6d}', 'fid': 11};
      // Post bodies in a list: a brace in one of one line; a smiley last on the first line of one of two, then a brace.
      final replies = [
        {'pid': 1, 'message': 'Reply-1a2b}Reply-3c4d'},
        {'pid': 2, 'message': 'Reply-5e6f {:1_2:}\nReply-7a8b}Reply-9c0d'},
      ];
      talker
        ..debug('draft kept: $nested')
        ..debug('draft kept: $quoted')
        ..debug('draft sent: $json')
        ..debug('draft kept: $last');
      _Repository()
        ..debug('drafts kept: $drafts')
        ..error(
          'replies not kept: $replies',
          const FormatException('status code of 500'),
          StackTrace.fromString('#0      main (file:///reply_test.dart:1:1)'),
        );
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (name, output) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final secret in [
          'Unzip-1a2b',
          'Unzip-3c4d',
          'Code-5e6f',
          'Code-7a8b',
          'Code-9c0d',
          'Code-1e2f',
          'Link-7e8f',
          'Link-9a0b',
          'Note-3a4b',
          'Note-5c6d',
          'Unzip-5c6d',
          'Reply-1a2b',
          'Reply-3c4d',
          'Reply-5e6f',
          'Reply-7a8b',
          'Reply-9c0d',
        ]) {
          expect(output, isNot(contains(secret)), reason: '$name leaked "$secret"');
        }
        // Every map still closes, and what follows it stays: the other map of the list, the exception of the entry.
        for (final kept in [
          '{form: {fid: 11, fp[unzip]: $redactionMask}, tid: 5}',
          '[{fid: 11, fp[code]: $redactionMask}, {fid: 12, fp[code]: $redactionMask}]',
          '{fp[link]: $redactionMask, fid: 11}',
          '{"fp[note]":$redactionMask,"fid":11}',
          '{fp[unzip]: $redactionMask}, fid: 11}',
          '[{pid: 1, message: $redactionMask}, {pid: 2, message: $redactionMask}]',
          'status code of 500',
          'reply_test.dart',
        ]) {
          expect(output, contains(kept), reason: '$name lost "$kept"');
        }
      }
    });

    test('secret values going on past a brace, a line break or a quoted start, and the url of a repair form: nothing '
        'of them in any output', () {
      talker
        ..debug('login sent: {username: Alice, password: Secret-5}More-1a2b, tid: 5}')
        ..debug('login sent: {password: Line-1a2b\nLine-3c4d, tid: 5}')
        ..info("login sent: {password: ''Empty-1a2b, tid: 5}")
        ..info("POST member.php password=''Empty-3c4d&answer=x")
        ..warning("saved password: ''Empty-5e6f and more")
        ..debug('repair sent: action=hhalert_repair {url: https://example.com/s/Leak-1a2b}Leak-3c4d, tid: 5}');
      _Repository().error(
        'repair failed: action=hhalert_repair {url: https://example.com/s/Leak-5e6f\nLeak-7a8b, tid: 5}',
        const FormatException('status code of 500'),
        StackTrace.fromString('#0      main (file:///repair_test.dart:1:1)'),
      );
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (name, output) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final secret in [
          'Secret-5',
          'More-1a2b',
          'Line-1a2b',
          'Line-3c4d',
          'Empty-1a2b',
          'Empty-3c4d',
          'Empty-5e6f',
          'Leak-1a2b',
          'Leak-3c4d',
          'Leak-5e6f',
          'Leak-7a8b',
        ]) {
          expect(output, isNot(contains(secret)), reason: '$name leaked "$secret"');
        }
        for (final kept in [
          '{username: $redactionMask, password: $redactionMask, tid: 5}',
          '{password: $redactionMask, tid: 5}',
          'POST member.php password=$redactionMask&answer=$redactionMask',
          'saved password: $redactionMask and more',
          'action=hhalert_repair {url: $redactionMask, tid: 5}',
          'status code of 500',
          'repair_test.dart',
        ]) {
          expect(output, contains(kept), reason: '$name lost "$kept"');
        }
      }
    });

    test('a message or an exception whose redaction fails is withheld in every output, the other entries kept', () {
      addTearDown(() => redactionFaultForTest = null);
      // What an AOT build throws on some texts of tens of thousands of separators (see log_redaction.dart).
      redactionFaultForTest = (text) {
        if (text.contains('Fault-1a2b')) {
          throw const StackOverflowError();
        }
      };
      const message = 'sent: {message: Fault-1a2b Body-3c4d}';
      const exception = FormatException('Fault-1a2b Body-5e6f');
      talker
        ..debug(message)
        ..info('next entry kept: tid=5');
      _Repository().error(
        'failed: tid=5',
        exception,
        StackTrace.fromString('#0      main (file:///fault_test.dart:1:1)'),
      );
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (name, output) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final secret in ['Fault-1a2b', 'Body-3c4d', 'Body-5e6f']) {
          expect(output, isNot(contains(secret)), reason: '$name leaked "$secret"');
        }
        for (final kept in [
          '<withheld: ${message.length} characters, redaction failed>',
          '<withheld: ${'$exception'.length} characters, redaction failed>',
          'next entry kept: tid=5',
          'failed: tid=5',
          'fault_test.dart',
        ]) {
          expect(output, contains(kept), reason: '$name lost "$kept"');
        }
      }
    });
  });

  // -------------------------------------------------------------------------------------------------------------------
  // Each kind of secret in each shape: a request, an answer, an exception.

  /// A request carrying [secret] as [field] in the query, the headers and the body (a form and JSON).
  RequestOptions requestWith(String field, String secret, {String path = '/forum.php'}) => RequestOptions(
    method: 'POST',
    baseUrl: baseUrl,
    path: '$path?mod=x&$field=${Uri.encodeQueryComponent(secret)}',
    headers: {field: secret, 'accept': '*/*'},
    data: {field: secret, 'tid': '1'},
  );

  /// Log [options] as a request, an answer echoing it and the exception of its failure, through every channel.
  void logAllShapes(RequestOptions options, {Map<String, List<String>> answerHeaders = const {}, Object? answer}) {
    final response = Response<dynamic>(
      requestOptions: options,
      statusCode: 500,
      headers: Headers.fromMap(answerHeaders),
      data: answer ?? jsonEncode(options.data),
    );
    final exception = DioException(
      requestOptions: options,
      response: response,
      type: DioExceptionType.badResponse,
      message: 'failed ${options.uri} with ${options.data}',
      error: HttpException('closed', uri: options.uri),
    );
    final repo = _Repository();
    // The request.
    talker
      ..debug('${options.method} ${options.uri} headers=${options.headers} data=${options.data}')
      ..info('form: ${Transformer.urlEncodeMap(options.data as Map<String, dynamic>)}');
    // The answer.
    repo.warning('answered ${response.statusCode}:\n${response.headers}body=${response.data}');
    // The exception.
    talker.handle(exception, StackTrace.current, 'request failed');
    repo
      ..error('request failed: $exception', exception)
      ..handleRaw(exception, StackTrace.current);
    talker.log('raw: ${exception.message}', logLevel: LogLevel.critical, exception: exception.error);
  }

  final kinds = <String, ({RequestOptions request, Map<String, List<String>> headers, Object? answer, String name})>{
    'login password': (
      request: requestWith('password', _loginPassword, path: '/member.php'),
      headers: const {},
      answer: null,
      name: 'password',
    ),
    'login security answer': (
      request: requestWith('answer', _loginAnswer, path: '/member.php'),
      headers: const {},
      answer: null,
      name: 'answer',
    ),
    'admin password': (
      request: requestWith('password', _adminPassword, path: '/plugin.php'),
      headers: const {},
      answer: null,
      name: 'password',
    ),
    'admin security answer': (
      request: requestWith('answer', _adminAnswer, path: '/plugin.php'),
      headers: const {},
      answer: null,
      name: 'answer',
    ),
    'admin token': (
      request: requestWith('admintoken', _adminToken, path: '/plugin.php')..headers['X-Tsdmapp-Admin'] = _adminToken,
      headers: const {},
      answer: '{"ok":1,"token":"$_adminToken","expires":600}',
      name: 'admintoken',
    ),
    'device id': (
      request: requestWith('tsdmapp_device', _deviceId, path: '/plugin.php')..headers['X-Tsdmapp-Device'] = _deviceId,
      headers: const {},
      answer: '{"ok":0,"error":"device_revoked","uid":1031,"device":"$_deviceId"}',
      name: 'tsdmapp_device',
    ),
    'request signature': (
      request: RequestOptions(
        method: 'GET',
        path: '$baseUrl/plugin.php?id=tsdmapp:api&action=notify',
        headers: {'X-Tsdmapp-Sign': _requestSign, 'accept': '*/*'},
        data: <String, dynamic>{'tid': '1'},
      ),
      headers: const {},
      answer: '',
      name: 'X-Tsdmapp-Sign',
    ),
    'forum cookie auth': (
      request: requestWith('Ystv_2132_auth', _authCookie)..headers['Cookie'] = 'Ystv_2132_auth=$_authCookie; a=1',
      headers: {
        'set-cookie': ['Ystv_2132_auth=$_authCookie; path=/', 'Ystv_2132_lastvisit=1; path=/'],
      },
      answer: null,
      name: 'Ystv_2132_auth',
    ),
    'forum cookie saltkey': (
      request: requestWith('Ystv_2132_saltkey', _saltCookie),
      headers: {
        'set-cookie': ['Ystv_2132_lastvisit=1; expires=Wed, 21 Oct 2026 07:28:00 GMT, Ystv_2132_saltkey=$_saltCookie'],
      },
      answer: null,
      name: 'Ystv_2132_saltkey',
    ),
    'forum cookie sid': (
      request: requestWith('Ystv_2132_sid', _sidCookie),
      headers: {
        'set-cookie': ['Ystv_2132_sid=$_sidCookie; path=/'],
      },
      answer: null,
      name: 'Ystv_2132_sid',
    ),
    'forum cookie other': (
      request: RequestOptions(
        method: 'GET',
        baseUrl: baseUrl,
        path: '/home.php?mod=space',
        headers: {'Cookie': 'Ystv_2132_lastvisit=1; Ystv_2132_st_t=31|1700000000|$_stCookie'},
        data: <String, dynamic>{'tid': '1'},
      ),
      headers: {
        'set-cookie': ['Ystv_2132_st_t=31|1700000000|$_stCookie; path=/'],
      },
      answer: '',
      name: 'Cookie',
    ),
    'site clearance': (
      request: requestWith('cf_clearance', _siteClearance)..headers['Cookie'] = 'a=1; cf_clearance=$_siteClearance',
      headers: {
        'set-cookie': ['cf_clearance=$_siteClearance; path=/; HttpOnly'],
      },
      answer: null,
      name: 'cf_clearance',
    ),
    'formhash': (
      request: requestWith('formhash', _formHash),
      headers: const {},
      answer: '<input type="hidden" value="$_formHash" name="formhash" />',
      name: 'formhash',
    ),
    'webdav user': (
      request: RequestOptions(
        method: 'PROPFIND',
        path: 'https://$_webdavUser:$_webdavPassword@dav.example.com/dav/',
        headers: {'Authorization': 'Basic $_webdavBasic'},
        data: {'user': 'Basic $_webdavBasic'},
      ),
      headers: const {},
      answer: 'auth Basic $_webdavBasic refused',
      name: 'Authorization',
    ),
    'webdav password': (
      request: RequestOptions(
        method: 'PUT',
        path: 'https://dav.example.com/dav/backup.db',
        headers: {'authorization': 'Basic $_webdavBasic', 'webdav_password': _webdavPassword},
        data: {'webdavPassword': _webdavPassword},
      ),
      headers: const {},
      answer: '{"password":"$_webdavPassword"}',
      name: 'webdavPassword',
    ),
    'webdav digest': (
      request: RequestOptions(
        method: 'PROPFIND',
        path: 'https://dav.example.com/dav/',
        headers: {'Authorization': 'Digest username="dav", realm="dav", response="$_digestResponse"'},
        data: <String, dynamic>{'depth': '1'},
      ),
      headers: const {},
      answer: '',
      name: 'Authorization',
    ),
    'email': (
      request: requestWith('email', _email),
      headers: const {},
      answer: '<p>Bound to $_email</p>',
      name: 'email',
    ),
    'new email': (
      request: requestWith('emailnew', _newEmail),
      headers: const {},
      answer: '{"emailnew":"$_newEmail"}',
      name: 'emailnew',
    ),
    'captcha': (
      request: requestWith('seccodeverify', _seccode),
      headers: const {},
      answer: null,
      name: 'seccodeverify',
    ),
    'secqaa answer': (
      request: requestWith('secanswer', _secanswer),
      headers: const {},
      answer: null,
      name: 'secanswer',
    ),
    'captcha check': (
      request: requestWith('secverify', _secverify, path: '/misc.php'),
      headers: const {},
      answer: null,
      name: 'secverify',
    ),
    'old password': (
      request: requestWith('oldpassword', _oldPassword, path: '/home.php'),
      headers: const {},
      answer: null,
      name: 'oldpassword',
    ),
    'new password': (
      request: requestWith('newpassword2', _newPassword, path: '/home.php'),
      headers: const {},
      answer: null,
      name: 'newpassword2',
    ),
    'new security answer': (
      request: requestWith('answernew', _newAnswer, path: '/home.php'),
      headers: const {},
      answer: null,
      name: 'answernew',
    ),
    'sync document': (
      request: requestWith('data', _syncDocument, path: '/plugin.php'),
      headers: const {},
      answer: '{"ok":1,"updated":1700000000,"data":${jsonEncode(_syncDocument)}}',
      name: 'data',
    ),
    'private message': (
      request: requestWith('message', _pmText, path: '/home.php'),
      headers: const {},
      answer: '{"pmmessage":"he said \\"$_pmText\\" twice","touid":5}',
      name: 'message',
    ),
    'reply body': (
      request: requestWith('message', _replyText),
      headers: const {},
      answer: null,
      name: 'message',
    ),
    'thread subject': (
      request: requestWith('subject', _subjectText),
      headers: const {},
      answer: null,
      name: 'subject',
    ),
  };

  test('every kind of secret is listed once', () {
    expect(kinds.keys.toSet(), _secrets.keys.toSet());
  });

  group('each kind, as a request, an answer and an exception', () {
    for (final MapEntry(key: kind, value: c) in kinds.entries) {
      test(kind, () {
        final secret = _secrets[kind]!;
        // The inputs do carry the secret.
        final input = '${c.request.uri} ${c.request.headers} ${c.request.data} ${c.headers} ${c.answer}';
        expect(
          _formsOf(secret).any(input.contains) || input.contains(_webdavBasic),
          isTrue,
          reason: 'the case must carry its secret',
        );

        logAllShapes(c.request, answerHeaders: c.headers, answer: c.answer);

        final output = _allOutput();
        _expectNoSecret(output, kinds: [kind]);
        expect(output, contains(c.name));
        expect(output, contains(c.request.method));
        expect(output, contains(c.request.uri.path));
        expect(output, contains('500'));
        expect(output, contains('DioException'));
      });
    }
  });

  // -------------------------------------------------------------------------------------------------------------------
  // The log files.

  group('the line format of the log files', () {
    test('an entry built outside the talker methods is redacted as it is written', () {
      final entries = <TalkerData>[
        TalkerLog(
          'POST /member.php password=${Uri.encodeQueryComponent(_loginPassword)}&answer=${Uri.encodeQueryComponent(_loginAnswer)}',
          logLevel: LogLevel.info,
        ),
        TalkerException(
          Exception('X-Tsdmapp-Admin: $_adminToken'),
          message: 'device $_deviceId failed: {"device":"$_deviceId","formhash":"$_formHash"}',
        ),
        TalkerError(ArgumentError('Cookie: Ystv_2132_auth=$_authCookie'), message: 'mail $_email'),
        // An authorization header of a scheme no other rule knows.
        TalkerLog('Authorization: Custom $_digestResponse'),
        // Prose naming a secret field: the next word goes.
        TalkerLog('saved admintoken: $_adminToken for 600 s, client secret: $_formHash'),
      ];
      final lines = entries.map(formatLogLine).join();
      _expectNoSecret(lines);
      expect(lines, contains('/member.php'));
      expect(lines, contains('X-Tsdmapp-Admin'));
      expect(lines.split('\n').where((l) => l.isNotEmpty), isNotEmpty);
    });

    test('the observer of the app and of the background isolates writes those lines', () {
      final written = <String>[];
      final observer = RedactingLogObserver(written.add);
      final log = TalkerLog('sync push formhash=$_formHash&data=${Uri.encodeQueryComponent(_syncDocument)}');
      observer
        ..onLog(log)
        ..onException(TalkerException(Exception('secverify=$_secverify')))
        ..onError(TalkerError(StateError('emailnew=$_newEmail')));
      expect(written, hasLength(3));
      expect(written.first, formatLogLine(log));
      expect(written.every((l) => l.endsWith('\n')), isTrue);
      _expectNoSecret(written.join(), kinds: ['formhash', 'sync document', 'captcha check', 'new email']);
    });
  });

  // -------------------------------------------------------------------------------------------------------------------
  // Logs written by an older version, before redaction: shown and exported only through redactLogText.

  group('a log written before', () {
    /// A line as an older version wrote it, unredacted.
    String old(String level, String message) => '[$level] | 12:00:00 000ms | $message';

    final lines = <String, String>{
      'login password': old('info', 'POST member.php formhash=x&password=${Uri.encodeQueryComponent(_loginPassword)}'),
      'login security answer': old('debug', '{questionid: 3, answer: $_loginAnswer, username: Alice}'),
      'admin password': old('debug', '{"op":"login","password":"$_adminPassword"}'),
      'admin security answer': old('debug', 'op=login&questionid=2&answer=$_adminAnswer'),
      'admin token': old('debug', 'headers: {X-Tsdmapp-Admin: $_adminToken, accept: */*}'),
      'device id': old('debug', 'X-Tsdmapp-Device: $_deviceId'),
      'request signature': old('debug', 'headers: {X-Tsdmapp-Sign: $_requestSign, accept: */*}'),
      'forum cookie auth': old('debug', 'build cookie: {Ystv_2132_auth: $_authCookie, Ystv_2132_lastvisit: 1}'),
      'forum cookie saltkey': old('debug', 'set-cookie: [Ystv_2132_saltkey=$_saltCookie; path=/, a=1]'),
      'forum cookie sid': old('debug', 'Cookie: Ystv_2132_sid=$_sidCookie; Ystv_2132_lastvisit=1'),
      'forum cookie other': old('debug', 'headers: {cookie: [Ystv_2132_st_t=31|1700000000|$_stCookie], accept: */*}'),
      'site clearance': old('debug', 'kept: {cf_clearance: $_siteClearance, userAgent: Mozilla/5.0}'),
      'formhash': old('error', '<input type="hidden" name="formhash" value="$_formHash" />'),
      'webdav user': old('info', 'webdav: https://$_webdavUser:x@dav.example.com/dav/'),
      'webdav password': old('debug', 'Authorization: Basic $_webdavBasic'),
      'webdav digest': old('debug', 'authorization: Digest username="dav", response="$_digestResponse"'),
      'email': old('debug', 'bound email $_email'),
      'new email': old('debug', 'emailnew=${Uri.encodeQueryComponent(_newEmail)}&formhash=x'),
      'captcha': old('debug', 'seccodeverify=$_seccode&seccodehash=cS0'),
      'secqaa answer': old('debug', 'secqaahash=qS0&secanswer=$_secanswer'),
      'captcha check': old('error', 'misc.php?mod=secqaa&action=check&idhash=qS0&secverify=$_secverify'),
      'old password': old('debug', 'oldpassword=$_oldPassword'),
      'new password': old('debug', '{newpassword: $_newPassword, newpassword2: $_newPassword}'),
      'new security answer': old('debug', 'answernew=$_newAnswer&questionidnew=4'),
      'sync document': old('debug', '{"ok":1,"data":${jsonEncode(_syncDocument)}}'),
      'private message': old('debug', 'pm send: {"message":"$_pmText","touid":"5"}'),
      'reply body': old('debug', 'message=${Uri.encodeQueryComponent(_replyText)}&replysubmit=yes'),
      'thread subject': old('debug', '{subject: $_subjectText, fid: 2}'),
    };

    test('every kind is covered', () => expect(lines.keys.toSet(), _secrets.keys.toSet()));

    for (final MapEntry(key: kind, value: line) in lines.entries) {
      test(kind, () {
        expect(_formsOf(_secrets[kind]!).any(line.contains) || line.contains(_webdavBasic), isTrue);
        final out = redactLogText(line);
        _expectNoSecret(out, kinds: [kind]);
        expect(out, contains('12:00:00'));
        expect(out, contains(redactionMask));
      });
    }

    test('a whole file at once, twice changes nothing more', () {
      final file = lines.values.join('\n');
      final once = redactLogText(file);
      _expectNoSecret(once);
      expect(redactLogText(once), once);
      expect(once.split('\n'), hasLength(lines.length));
    });

    test('emails and IP addresses as asked', () {
      const line = 'login from 203.0.113.77 via proxy 127.0.0.1:7890, mail $_email, version 1.54.1.169x';
      expect(
        redactLogText(line),
        'login from 203.0.x.x via proxy 127.0.x.x:7890, mail $redactionMask, version 1.54.1.169x',
      );
      expect(redactLogText(line, maskEmail: false, ip: IpRedaction.keep), line);
      expect(
        redactLogText(line, ip: IpRedaction.mask),
        'login from $redactionMask via proxy $redactionMask:7890, mail $redactionMask, version 1.54.1.169x',
      );
      // An address that is not one stays.
      expect(redactLogText('999.1.2.3 and 1.2.3'), '999.1.2.3 and 1.2.3');
      // Secret fields stay redacted whatever the email setting.
      expect(redactLogText('emailnew=$_newEmail', maskEmail: false), 'emailnew=$redactionMask');
    });
  });

  group('review follow-ups', () {
    test('the repair form of a dead-link report: its url redacted on its line only, idempotent', () {
      const text =
          'GET /in?url=https://example.com/page\nhhalert_repair=1&alertid=3&url=https://example.com/s/Fix-9&note=N';
      final once = redactSensitive(text);
      expect(
        once,
        'GET /in?url=https://example.com/page\nhhalert_repair=1&alertid=3&url=$redactionMask&note=$redactionMask',
      );
      expect(redactSensitive(once), once);
    });

    test('the form of the forms plugin: every value redacted, the names kept, idempotent', () {
      const text =
          'POST /plugin.php?id=formpost:preview {formhash: XXXXXXXX, fp_preview: 1, fid: 11, fp[title]: Title-1a2b, '
          'fp[extras][0]: CUE, fp[extras][1]: LOG, fp[intro]: Line [b]Bold-3c4d[/b], fp_price: 5}';
      final once = redactSensitive(text);
      for (final secret in ['Title-1a2b', 'CUE', 'LOG', 'Bold-3c4d', 'XXXXXXXX']) {
        expect(once, isNot(contains(secret)), reason: secret);
      }
      expect(once, contains('fp[extras][1]: $redactionMask'));
      expect(once, contains('fid: 11'));
      expect(redactSensitive(once), once);
      expect(
        redactLogText('fp%5Bproof%5D%5B0%5D=Proof-5e6f&fpbt_book=B'),
        'fp%5Bproof%5D%5B0%5D=$redactionMask&fpbt_book=$redactionMask',
      );
    });

    test('a form value of several lines: every line redacted in a log file and in a log written before', () {
      final data = {
        'fp_tpl': '2',
        'fp[cover]': [for (final c in _formPostCovers) 'https://example.com/$c.jpg'].join('\n'),
        'fp[intro]': '${_formPostIntro[0]}\n${_formPostIntro[1]}\n\n${_formPostIntro[2]}',
        'fid': '11',
      };
      final line = formatLogLine(TalkerLog('request POST /plugin.php?id=formpost:preview data=$data'));
      // A log file of an older version, unredacted: the entry, then the next one.
      const next = '[info] | 12:00:01 000ms | next entry: {tid: 5}, kept';
      final once = redactLogText(
        '[debug] | 12:00:00 000ms | request POST /plugin.php?id=formpost:preview data=$data\n$next',
      );
      for (final out in [line, once]) {
        for (final secret in [..._formPostCovers, ..._formPostIntro]) {
          expect(out, isNot(contains(secret)), reason: secret);
        }
        expect(
          out,
          contains('data={fp_tpl: $redactionMask, fp[cover]: $redactionMask, fp[intro]: $redactionMask, fid: 11}'),
        );
      }
      expect(once, endsWith('fid: 11}\n$next'));
      expect(redactLogText(once), once);
    });

    test('a form value of several lines whose first line is quoted: no line of it in any output', () {
      talker.debug(
        "request POST /plugin.php?id=formpost:preview data={fp_tpl: 2, fp[intro]: 'Line-1a'\nSecret-2b\nSecret-3c, "
        'fid: 11}',
      );
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (name, output) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final secret in ['Line-1a', 'Secret-2b', 'Secret-3c']) {
          expect(output, isNot(contains(secret)), reason: '$name leaked "$secret"');
        }
        expect(output, contains('fp[intro]: $redactionMask, fid: 11}'), reason: name);
      }
    });

    test('a quoted start holding a next key, or followed by a comma and more text: no line of it in any output', () {
      talker
        ..debug(
          "request POST /plugin.php?id=formpost:preview data={fp_tpl: 2, fp[intro]: 'Hello, said: Secret-2b'\n"
          'Secret-3c, fid: 11}',
        )
        ..debug(
          'request POST /plugin.php?id=formpost:preview data={fp_tpl: 2, fp[intro]: "Hello", she said\nSecret-4d\n'
          'Secret-5e, fid: 12}',
        );
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (name, output) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final secret in ['Secret-2b', 'Secret-3c', 'she said', 'Secret-4d', 'Secret-5e']) {
          expect(output, isNot(contains(secret)), reason: '$name leaked "$secret"');
        }
        expect(output, contains('fp[intro]: $redactionMask, fid: 11}'), reason: name);
        expect(output, contains('fp[intro]: $redactionMask, fid: 12}'), reason: name);
      }
    });

    test('a form value with lines starting with BBCode: every line redacted, the next log entry kept', () {
      const next = '[info] | 12:00:01 000ms | next entry: {tid: 5}, kept';
      for (final (written, redacted) in [
        (
          'data={fp[intro]: Intro-1\n[b]Intro-2[/b]\n[img]https://example.com/x.jpg[/img], fid: 11}',
          'data={fp[intro]: $redactionMask, fid: 11}',
        ),
        // The map cut short: the value ends where the next entry starts.
        ('data={fp[intro]: Intro-1\n[b]Intro-2[/b]', 'data={fp[intro]: $redactionMask'),
      ]) {
        final once = redactLogText('[debug] | 12:00:00 000ms | $written\n$next');
        expect(once, '[debug] | 12:00:00 000ms | $redacted\n$next');
        expect(redactLogText(once), once);
      }
    });

    test('form values of many lines, or a field on each of many lines, are redacted in linear time', () {
      final inputs = [
        // One value of many lines: up to the end of its map, or with no end.
        '{fp[intro]: a${'\nb' * 100000}}',
        '{fp[intro]: a${'\nb' * 100000}',
        // A map with a field on each line, none closed.
        '{fp[a]: x\n' * 50000,
        '{fp[a]: x\n, fp[b]: y' * 50000,
      ];
      final watch = Stopwatch()..start();
      inputs.forEach(redactLogText);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('form field names and values of the shapes a backtracking pattern stalls on are redacted in linear time', () {
      // Each took seconds with a pattern the redaction once had (an `fp[` never closed was scanned again from every
      // one before it, an encoded name cut at its `%5D` in every way) or one tried for values of several lines.
      final inputs = [
        // Field names never closed, after a brace, a comma, or url-encoded.
        '{fp[' * 30000,
        ',fp[' * 30000,
        '{fp%5B' * 20000,
        // Encoded names of many brackets.
        'fp${'%5Ba%5D' * 28}=&',
        '{fp${'%5Ba%5D' * 2000} x',
        // A value of several lines after a long run of spaces, with keys of other shapes in its lines, after many maps
        // on its first line, or with braces it never closes.
        '{fp[a]:${' ' * 20000}x\n${'y\n' * 20000}',
        '{fp[a]: x\n${', fp[a.b]: y\n' * 20000}',
        '{fp[a]: x${'{fp[b]: y' * 3000}\n${'z\n' * 20000}',
        '{fp[a]: {x}' * 30000,
        // The content of a template of the forms plugin, a key on each of its lines.
        'op=tpl_save utid=0 {content: x\n${'y, content: z\n' * 20000}}',
      ];
      final watch = Stopwatch()..start();
      inputs.forEach(redactLogText);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('a content value of several lines: every line redacted in a log file and in a log written before', () {
      final data = {
        'subject': 'Title-1a2b',
        'message': 'Body-3c4d {:1_2:}\nBody-5e6f}Body-7a8b\n\nBody-9c0d',
        'usesig': '1',
      };
      final line = formatLogLine(TalkerLog('request POST /forum.php?mod=post&action=reply data=$data'));
      // A log file of an older version, unredacted: the entry, then the next one.
      const next = '[info] | 12:00:01 000ms | next entry: {tid: 5}, kept';
      final once = redactLogText(
        '[debug] | 12:00:00 000ms | request POST /forum.php?mod=post&action=reply data=$data\n$next',
      );
      for (final out in [line, once]) {
        for (final secret in ['Title-1a2b', 'Body-3c4d', 'Body-5e6f', 'Body-7a8b', 'Body-9c0d']) {
          expect(out, isNot(contains(secret)), reason: secret);
        }
        expect(out, contains('data={subject: $redactionMask, message: $redactionMask, usesig: 1}'));
      }
      expect(once, endsWith('usesig: 1}\n$next'));
      expect(redactLogText(once), once);
      // A log file of a version that redacted the first line only, or up to a brace: what it left is redacted now.
      for (final (written, redacted) in [
        ('data={tid: 5, message: $redactionMask\nBody-5e6f\nBody-9c0d}', 'data={tid: 5, message: $redactionMask}'),
        ('data={message: $redactionMask}Body-7a8b, tid: 5}', 'data={message: $redactionMask, tid: 5}'),
        ('data={fp[unzip]: $redactionMask}Unzip-3c4d, fid: 11}', 'data={fp[unzip]: $redactionMask, fid: 11}'),
      ]) {
        final again = redactLogText('[debug] | 12:00:00 000ms | $written\n$next');
        expect(again, '[debug] | 12:00:00 000ms | $redacted\n$next');
        expect(redactLogText(again), again);
      }
    });

    test('values with many closing braces, or a brace after each of many keys, are redacted in linear time', () {
      final inputs = [
        // One value with a brace before text, a space, a comma, a key, other closing brackets; a long run of braces.
        '{fp[a]: x${'}y' * 100000}, fid: 11}',
        '{fp[a]: x${'} y' * 100000}}',
        '{fp[a]: x${'},y' * 100000}',
        '{fp[a]: x${'}, k: y' * 50000}}',
        '{fp[a]: x${'})] ' * 50000}y}',
        '{fp[a]: x${'}' * 200000}y, fid: 11}',
        // A long run of spaces, of line breaks or of letters after a brace and a comma.
        '{fp[a]: x},${' ' * 100000}y',
        '{fp[a]: x},${'\n' * 100000}y: 1',
        '{fp[a]: x${'},${'w' * 50}' * 10000}',
        // A key before each brace, in one line or one a line; a run of braces at each key.
        '{fp[a]: x}y, ' * 30000,
        '{fp[a]: x}y\n' * 30000,
        '{fp[a]: ${'}' * 300}y, ' * 1000,
        // Quotes never closed, a quoted value before each brace.
        '{fp[a]: "x}y, ' * 30000,
        "{fp[a]: 'x'}y, " * 30000,
        // A very long value around a brace.
        '{fp[a]: ${'x' * 200000}}y${'z' * 200000}, fid: 11}',
        // The fields of a template of the forms plugin, a brace in each.
        'formpost:app {name: x}y, content: a}b\nc, url: u}v}\n' * 10000,
      ];
      final watch = Stopwatch()..start();
      inputs.forEach(redactLogText);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('content values of many lines, or a content key on each of many lines, are redacted in linear time', () {
      final inputs = [
        // One value of many lines: up to the end of its map, or with no end; many braces in it.
        '{tid: 5, message: a${'\nb' * 100000}}',
        '{tid: 5, message: a${'\nb' * 100000}',
        '{message: x${'}y' * 100000}, tid: 5}',
        '{message: x${'{\n' * 100000}',
        // A map with a content key on each line, none closed; a brace after each value; braces each value leaves open,
        // at the end of its line or before the next key.
        '{message: x\n' * 30000,
        '{message: x\n, note: y' * 30000,
        '{message: x}y, ' * 30000,
        '{message: x {y\n' * 30000,
        '{message: {x, k: 1, ' * 30000,
        // A printed model on each line, its message the first field or the last.
        'Foo(message: x\ny)\n' * 30000,
        'Foo(a: 1, message: x\ny)\n' * 30000,
      ];
      final watch = Stopwatch()..start();
      inputs.forEach(redactLogText);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('the mirror form of the exchange plugin: link and code redacted, the rest kept', () {
      expect(
        redactSensitive('mirror_url=https://example.com/s/Mirror-3b7a&mirror_note=Code-7c1e&hhmirror_submit=1&tid=5'),
        'mirror_url=$redactionMask&mirror_note=$redactionMask&hhmirror_submit=1&tid=5',
      );
    });

    test('unencoded content starting with bbcode or braces is redacted', () {
      expect(
        redactSensitive(
          'message=[quote]ReplyBody-96ff[/quote] pmmessage=[b]PrivateMessage-85ee[/b]&formhash=1 subject={$_subjectText}',
        ),
        'message=$redactionMask pmmessage=$redactionMask&formhash=$redactionMask subject=$redactionMask',
      );
    });

    test('digest and lowercase bearer credentials outside a header line', () {
      final out = redactSensitive(
        'auth Digest username="dav", realm="r", response="$_digestResponse" sent; then bearer $_adminToken',
      );
      expect(out, isNot(contains(_digestResponse)));
      expect(out, isNot(contains(_adminToken)));
      expect(out, contains('Digest'));
      expect(out, contains('sent; then'));
    });

    test('a url with a port and an @ in its query keeps its host', () {
      expect(redactSensitive('https://dav.example.com:8443/dav?x=1'), 'https://dav.example.com:8443/dav?x=1');
      expect(
        redactSensitive('https://user:$_webdavPassword@dav.example.com:8443/dav/'),
        'https://$redactionMask@dav.example.com:8443/dav/',
      );
    });

    test('an error of a custom log carrying a secret is not shown as it is', () {
      talker.logCustom(TalkerLog('custom', error: ArgumentError('formhash=$_formHash'), logLevel: LogLevel.error));
      final entry = talker.history.last;
      expect(entry.error, isNull);
      expect('${entry.exception}', isNot(contains(_formHash)));
      expect('${entry.exception}', contains('formhash'));
      talker.logCustom(TalkerLog('custom', error: ArgumentError('nothing secret')));
      expect(talker.history.last.error, isA<ArgumentError>());
    });

    test('a text that looks like the email placeholder stays as it is', () {
      const text = 'a \u0000email7\u0000 b';
      expect(redactLogText(text, maskEmail: false), text);
    });

    test('an html input without its closing bracket is scanned once', () {
      final watch = Stopwatch()..start();
      redactSensitive('<input ' * 40000);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('long runs of base64, letters or spaces are redacted in linear time', () {
      final random = Random(7);
      final inputs = [
        'data:image/png;base64,${base64Encode(List.generate(150000, (_) => random.nextInt(256)))}',
        'x' * 200000,
        'a${' ' * 100000}b: c',
        'https://${'a' * 100000}',
        '${'1.' * 50000}1',
      ];
      final watch = Stopwatch()..start();
      inputs.forEach(redactLogText);
      // Linear: well under a second here; the quadratic patterns took tens of seconds on these.
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('secret values with braces, lines or quoted starts, and repair forms, are redacted in linear time', () {
      final inputs = [
        // One secret value with many braces of its own or many lines; a secret key after each of many braces or on
        // each of many lines.
        '{password: x${'}y' * 100000}, tid: 5}',
        '{password: x${'\ny' * 100000}, tid: 5}',
        '{password: x}y, ' * 30000,
        '{password: x\n' * 30000,
        // Quoted starts: empty before each value, or never closed.
        "{password: ''x, " * 30000,
        "password=''x&" * 50000,
        "saved password: ''x " * 30000,
        '{password: "x}y, ' * 30000,
        // The repair form on each of many lines, its url with a brace or a line break.
        'hhalert_repair {url: x}y, tid: 5}\n' * 20000,
        'hhalert_repair {url: x\ny, ' * 20000,
        // Very long values: a cookie, a JSON string, a quoted post body.
        '{cookie: ${'a' * 300000}}b',
        '{"data":"${'a' * 300000}"}',
        '{message: "${'a' * 300000}"}',
      ];
      // Each pass is timed on its own: the 26 passes take about 3.5 s together, over 5 s beside other test files, while
      // a pass that scans the rest of the input again from each of its braces or quotes takes 17 s to a minute on them.
      final outputs = <String>[];
      for (final input in inputs) {
        for (final redact in [redactLogText, redactUserText]) {
          final watch = Stopwatch()..start();
          outputs.add(redact(input));
          expect(watch.elapsed, lessThan(const Duration(seconds: 5)), reason: input.substring(0, 24));
        }
      }
      // Redacted, not withheld: no pass failed on them.
      for (final output in outputs) {
        expect(output, isNot(startsWith('<withheld:')));
      }
    });
  });

  group('a statement SQLite refused', () {
    /// What SQLite throws when a trigger refuses a row of a member's draft, its text on two lines.
    (SqliteException, StackTrace) refusedInsert() {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      db
        ..execute('CREATE TABLE draft (uid INTEGER, peer TEXT, text TEXT)')
        ..execute(
          "CREATE TRIGGER refuse BEFORE INSERT ON draft BEGIN SELECT RAISE(ABORT, 'drafts are read only'); END",
        );
      try {
        db.execute('INSERT INTO draft (uid, peer, text) VALUES (?, ?, ?)', [1001, 'Bob', 'Draft-1a2b\nDraft-3c4d']);
      } on SqliteException catch (e, st) {
        return (e, st);
      }
      fail('the trigger let the row in');
    }

    const row = ['1001', 'Bob', 'Draft-1a2b', 'Draft-3c4d'];

    test('its parameters are in no output; the statement, the reason and the stack trace stay', () {
      final (error, stackTrace) = refusedInsert();
      expect(error.toString(), contains('parameters: 1001, Bob, Draft-1a2b\nDraft-3c4d'));
      talker.handle(error, stackTrace, 'saving a draft failed');
      _Repository().error('saving a draft failed', error, stackTrace);
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (name, output) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final value in row) {
          expect(output, isNot(contains(value)), reason: '$name leaked "$value"');
        }
        for (final kept in [
          'SqliteException',
          'drafts are read only',
          'INSERT INTO draft (uid, peer, text) VALUES (?, ?, ?), parameters: $redactionMask',
          'test_960_log_redaction_pipeline_test.dart',
        ]) {
          expect(output, contains(kept), reason: '$name lost "$kept"');
        }
      }
    });

    test('in a log written before: its parameters redacted, the stack trace and the next entry kept', () {
      final (error, stackTrace) = refusedInsert();
      final frames = stackTrace.toString().trimRight();
      for (final file in [
        '[exception] | 12:00:00 000ms | saving a draft failed\n$error\nStackTrace: $frames\n[info] | 12:00:01 000ms | next',
        '[exception] | 12:00:00 000ms | saving a draft failed\n$error\n$frames\n[info] | 12:00:01 000ms | next',
      ]) {
        final out = redactLogText(file);
        for (final value in row) {
          expect(out, isNot(contains(value)), reason: 'leaked "$value"');
        }
        expect(out, contains('parameters: $redactionMask\n'));
        expect(out, contains(frames.split('\n').first));
        expect(out, contains('test_960_log_redaction_pipeline_test.dart'));
        expect(out, endsWith('[info] | 12:00:01 000ms | next'));
        expect(redactLogText(out), out);
      }
    });
  });

  group('what a log is for stays', () {
    test('names, paths, statuses and harmless values are not redacted', () {
      for (final line in [
        'GET https://www.tsdm39.com/forum.php?mod=viewthread&tid=1264928&page=2 answered 200 in 120 ms',
        'drop request of a previous account or session: GET /forum.php',
        'the forum answered a message: ok',
        'check passed: true',
        'failed to build chat message: author not found',
        'avatar@2x.png not found',
        'removing gzip encoding in request: POST https://www.tsdm39.com/forum.php?mod=post&action=reply&tid=1',
        'device register refused: busy',
        'reply stored: {"status":1,"tid":5,"pid":7} in 120 ms',
        'state {page: 2, loading: false} changed: {tid: 5} done',
        'request POST https://example.com/forum.php?mod=post data={tid: 5, fid: 2} status=200\nnext line: {kept}',
      ]) {
        expect(redactSensitive(line), line);
      }
    });
  });

  group('names ending in uid or username', () {
    const names = [
      'viewerUid',
      'targetUid',
      'authorUid',
      'servedUid',
      'fromuid',
      'touid',
      'peerUid',
      'peer_uid',
      'tousername',
      'peerUsername',
      'uids',
    ];

    /// A value of its own for each of [names], telling which one leaked.
    String valueOf(int i) => 'Member-${i}x9';

    test('their values are in no output, as a form field, a printed model and JSON; tid, pid, fid and prose stay', () {
      for (final (i, name) in names.indexed) {
        talker
          ..debug('GET https://www.example.com/home.php?mod=space&$name=${valueOf(i)}&tid=123')
          ..info('Target(pid: 123, $name: ${valueOf(i)}, fid: 123)')
          ..warning('{"$name": "${valueOf(i)}", "tid": 123}');
      }
      talker.info('the uid of the account is not known yet, the guest page is shown');
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (output, text) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final (i, name) in names.indexed) {
          expect(text, isNot(contains(valueOf(i))), reason: '$output leaked $name');
          for (final masked in ['&$name=$redactionMask&tid=123', '(pid: 123, $name: $redactionMask, fid: 123)']) {
            expect(text, contains(masked), reason: '$output: $masked');
          }
          expect(text, contains('{"$name": $redactionMask, "tid": 123}'), reason: output);
        }
        expect(text, contains('the uid of the account is not known yet, the guest page is shown'), reason: output);
      }
    });

    test('in a log written before as well, twice changing nothing more', () {
      final file = [
        for (final (i, name) in names.indexed) '[debug] | 12:00:00 000ms | GET /home.php?$name=${valueOf(i)}&tid=123',
      ].join('\n');

      final out = redactLogText(file);

      for (final (i, name) in names.indexed) {
        expect(out, isNot(contains(valueOf(i))), reason: name);
        expect(out, contains('?$name=$redactionMask&tid=123'));
      }
      expect(redactLogText(out), out);
    });

    test('a list of uids, the handle of a chat window and the short address of a profile are in no output', () {
      talker
        ..warning('GET https://www.example.com/plugin.php?id=medal&uids=1000,1001,7001&mids=3 answered 503')
        ..info('admin form: op=credit&uids=1000%2C1001%2C7002&amount=5')
        ..error('GET https://www.example.com/home.php?mod=spacecp&ac=pm&handlekey=showmsg_7003&touid=7003 answered 503')
        ..debug('open link: https://www.example.com/space-uid-7004.html, then space-username-Member7005.html');
      final history = talker.history.map((e) => e.generateTextMessage()).join('\n');
      for (final (output, text) in [
        ('console', _console.join('\n')),
        ('log file', _fileLines.join()),
        ('history', history),
      ]) {
        for (final uid in ['1001', '7001', '7002', '7003', '7004', '7005']) {
          expect(text, isNot(contains(uid)), reason: '$output leaked $uid');
        }
        for (final kept in [
          'uids=$redactionMask&mids=3',
          'uids=$redactionMask&amount=5',
          'handlekey=showmsg_$redactionMask&touid=$redactionMask',
          'space-uid-$redactionMask.html',
          'space-username-$redactionMask.html',
        ]) {
          expect(text, contains(kept), reason: '$output: $kept');
        }
      }
    });

    test('the same in a log written before, twice changing nothing more', () {
      const file =
          '[warning] | 12:00:00 000ms | GET /plugin.php?uids=1000,7001&mids=3\n'
          '[error] | 12:00:01 000ms | GET /home.php?handlekey=showmsg_7003&touid=7003\n'
          '[debug] | 12:00:02 000ms | url=https%3A%2F%2Fwww.example.com%2Fspace-uid-7004.html';

      final out = redactLogText(file);

      for (final uid in ['7001', '7003', '7004']) {
        expect(out, isNot(contains(uid)));
      }
      expect(out, contains('uids=$redactionMask&mids=3'));
      expect(out, contains('handlekey=showmsg_$redactionMask&touid=$redactionMask'));
      expect(out, contains('%2Fspace-uid-$redactionMask.html'));
      expect(redactLogText(out), out);
    });

    test(
      'lists of uids, handles and profile addresses of the shapes a backtracking pattern stalls on: linear time',
      () {
        final inputs = [
          // Long lists, many keys with no list after them, a key after a long word.
          'uids=${'1,' * 100000}1',
          'uids: ${'1, ' * 100000}x',
          'uids%3D${'1%2C' * 100000}1',
          'uids: ' * 50000,
          '${'a' * 200000}uids=1,2',
          '%26uids%3D1%2C' * 30000,
          // Handles with long names, many handles, a handle after many spaces.
          'handlekey=${'a_' * 100000}x',
          'handlekey=a_' * 30000,
          'handlekey:${' ' * 100000}x',
          '%2526handlekey%253D${'a_' * 100000}x',
          // Encoded fields of members with no `&` after them, many of them.
          '%26authorid%3D${'1' * 200000}',
          '%2526authorid%253D1' * 30000,
          // Profile addresses with no `.html` after them, many of them in one run of characters.
          'space-uid-${'a' * 200000}',
          '.space-uid-a' * 30000,
          '%2Fspace-uid-a' * 30000,
          '%252Fspace-uid-a' * 30000,
          '/space-username-a' * 30000,
        ];
        // Each pass is timed on its own, as the other tests of linear time are: well under a second each here.
        for (final input in inputs) {
          for (final redact in [redactLogText, redactSensitive]) {
            final watch = Stopwatch()..start();
            final output = redact(input);
            expect(watch.elapsed, lessThan(const Duration(seconds: 5)), reason: input.substring(0, 24));
            expect(output, isNot(startsWith('<withheld:')), reason: input.substring(0, 24));
          }
        }
      },
    );
  });
}
