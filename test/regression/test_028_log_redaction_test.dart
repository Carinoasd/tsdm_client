import 'package:flutter_test/flutter_test.dart';
import 'package:talker/talker.dart';
import 'package:tsdm_client/utils/log_redaction.dart';
import 'package:tsdm_client/utils/redacting_talker.dart';

/// Logs must never carry cookies, passwords, form hashes or private form contents.
void main() {
  group('redactSensitive', () {
    test('bank passwords are removed from forms, maps, JSON and HTML', () {
      for (final sample in [
        'bankpass=bank%20secret&banknum=100',
        '{bankpass: bank secret, banknum: 100}',
        '"bankpass":"bank secret","banknum":"100"',
        '<input name="bankpass" type="password" value="bank secret">',
        '<input value="bank secret" name="bankpass" type="password">',
      ]) {
        final result = redactSensitive(sample);
        expect(result, contains('<redacted>'));
        expect(result, isNot(contains('bank secret')));
        expect(result, isNot(contains('bank%20secret')));
      }
    });
    test('http headers', () {
      expect(
        redactSensitive('Cookie: Ystv_2132_auth=abc123; Ystv_2132_saltkey=s4lt'),
        'Cookie: <redacted>',
      );
      expect(redactSensitive('set-cookie: Ystv_2132_sid=xyz; path=/'), 'set-cookie: <redacted>');
      expect(redactSensitive('Authorization: Bearer abc.def'), 'Authorization: <redacted>');
      expect(redactSensitive('headers: {cookie: a=b, accept: text/html}'), contains('accept: text/html'));
      expect(redactSensitive('headers: {cookie: a=b, accept: text/html}'), isNot(contains('a=b')));
    });

    test('discuz cookies printed as maps, urls or form bodies', () {
      expect(
        redactSensitive('{Ystv_2132_auth: 7f2a%7Cabc, Ystv_2132_saltkey: s4lt, Ystv_2132_lastvisit: 1}'),
        '{Ystv_2132_auth: <redacted>, Ystv_2132_saltkey: <redacted>, Ystv_2132_lastvisit: 1}',
      );
      expect(
        redactSensitive('member.php?mod=logging&action=logout&formhash=abcd1234&x=1'),
        'member.php?mod=logging&action=logout&formhash=<redacted>&x=1',
      );
      expect(
        redactSensitive('formhash=abcd1234&password=p%40ss&username=Alice&loginsubmit=true'),
        'formhash=<redacted>&password=<redacted>&username=Alice&loginsubmit=true',
      );
      // The cookie of the site in front of the forum, kept by the app outside of the forum's cookies.
      expect(redactSensitive('cf_clearance=aBc.1-2_3; path=/'), 'cf_clearance=<redacted>; path=/');
      expect(redactSensitive('{cf_clearance: aBc.1-2_3, tid: 1}'), '{cf_clearance: <redacted>, tid: 1}');
      expect(redactSensitive('"cf_clearance":"aBc.1-2_3"'), '"cf_clearance":<redacted>');
      expect(redactSensitive("'formhash': 'abcd1234'"), "'formhash': <redacted>");
      expect(redactSensitive('formHash: abcd1234, tid: 1'), 'formHash: <redacted>, tid: 1');
      expect(
        redactSensitive('<input type="hidden" name="formhash" value="abcd1234" />'),
        '<input type="hidden" name="formhash" value="<redacted>" />',
      );
    });

    test('private form contents', () {
      expect(
        redactSensitive('{message: hello there, subject: hi, formhash: abcd1234, tid: 5}'),
        '{message: <redacted>, subject: <redacted>, formhash: <redacted>, tid: 5}',
      );
      expect(
        redactSensitive('message=secret+text&pmsubmit=true&description=my+note'),
        'message=<redacted>&pmsubmit=true&description=<redacted>',
      );
      // The account a message goes to is left out too (test_244).
      expect(redactSensitive('"message":"private","touid":"1000"'), '"message":<redacted>,"touid":<redacted>');
      expect(redactSensitive('answer=42&questionid=3'), 'answer=<redacted>&questionid=<redacted>');
      // The mirror of an exchanged thread (the exchange plugin's form): its link and code open the paid content.
      expect(
        redactSensitive(
          'formhash=abcd1234&tid=5&hhmirror_submit=1&mirror_url=https%3A%2F%2Fexample.com%2Fs%2Fab&mirror_note=code+1234',
        ),
        'formhash=<redacted>&tid=5&hhmirror_submit=1&mirror_url=<redacted>&mirror_note=<redacted>',
      );
      expect(
        redactSensitive('{mirror_url: https://example.com/s/ab, mirror_note: code 1234, tid: 5}'),
        '{mirror_url: <redacted>, mirror_note: <redacted>, tid: 5}',
      );
      // The repair of a dead-link report (plugin 4.5.0) sends the corrected mirror as `url` and `note`: redacted on
      // a line of that form only, `url` elsewhere is a link the log keeps.
      expect(
        redactSensitive(
          'formhash=abcd1234&alertid=3&hhalert_repair=1&url=https%3A%2F%2Fexample.com%2Fs%2Fab&note=code+1234',
        ),
        'formhash=<redacted>&alertid=3&hhalert_repair=1&url=<redacted>&note=<redacted>',
      );
      expect(
        redactSensitive('{formhash: abcd, alertid: 3, hhalert_repair: 1, url: https://example.com/s/ab, note: code}'),
        '{formhash: <redacted>, alertid: 3, hhalert_repair: 1, url: <redacted>, note: <redacted>}',
      );
      expect(redactSensitive('GET /x?url=https%3A%2F%2Fexample.com'), 'GET /x?url=https%3A%2F%2Fexample.com');
      // The form of the forms plugin (formpost): every value of the form, its other fields and the tags.
      expect(
        redactSensitive(
          'fid=11&fp_tpl=1&fp%5Bintro%5D=%E4%BB%8B%E7%BB%8D&fp[link]=https://pan.example.com/s/1&fp[extras][0]=CUE'
          '&fp_src=mora%3A1%7C0&fp_meta=m1.abc&fpbt_book=Book&fp_price=5',
        ),
        'fid=11&fp_tpl=<redacted>&fp%5Bintro%5D=<redacted>&fp[link]=<redacted>&fp[extras][0]=<redacted>'
        '&fp_src=<redacted>&fp_meta=<redacted>&fpbt_book=<redacted>&fp_price=<redacted>',
      );
      expect(
        redactSensitive('{fp[intro]: [b]Intro[/b] text, fp[link]: https://x.example/s/1, fpbt_author: Who, fid: 11}'),
        '{fp[intro]: <redacted>, fp[link]: <redacted>, fpbt_author: <redacted>, fid: 11}',
      );
      expect(
        redactSensitive('{"fp[code]":"ab12","fp_meta":"m1.x","tid":0}'),
        '{"fp[code]":<redacted>,"fp_meta":<redacted>,"tid":0}',
      );
    });

    test('prose and harmless values are left alone', () {
      const prose = 'failed to build chat message: author not found';
      expect(redactSensitive(prose), prose);
      const url = 'https://www.tsdm39.com/forum.php?mod=viewthread&tid=1264928&page=2';
      expect(redactSensitive(url), url);
      const status = 'reply to thread stored: 1 posts, status code: 200, tid=1, pid=2';
      expect(redactSensitive(status), status);
      expect(redactSensitive(''), '');
      expect(containsSensitive('nothing here'), isFalse);
      expect(containsSensitive('formhash=abcd1234'), isTrue);
    });
  });

  group('RedactingTalker', () {
    late RedactingTalker talker;

    setUp(() => talker = RedactingTalker(settings: TalkerSettings(useConsoleLogs: false)));

    test('messages are redacted before they reach the history', () {
      talker
        ..debug('build cookie: {Ystv_2132_auth: abc123}')
        ..info('POST forum.php formhash=abcd1234 message=hello')
        ..error('Cookie: a=b', Exception('Cookie: c=d'))
        ..log('token=xyz', logLevel: LogLevel.warning);
      final texts = talker.history.map((e) => e.generateTextMessage()).join('\n');
      expect(texts, isNot(contains('abc123')));
      expect(texts, isNot(contains('abcd1234')));
      expect(texts, isNot(contains('hello')));
      expect(texts, isNot(contains('a=b')));
      expect(texts, isNot(contains('c=d')));
      expect(texts, isNot(contains('xyz')));
      expect(texts, contains('<redacted>'));
    });

    test('handled exceptions keep their type name, lose the secret', () {
      talker.handle(
        const FormatException('bad formhash=abcd1234'),
        StackTrace.current,
        'while posting message=zz9secret',
      );
      final data = talker.history.single;
      final text = data.generateTextMessage();
      expect(text, isNot(contains('abcd1234')));
      expect(text, isNot(contains('zz9secret')));
      expect(text, contains('FormatException'));
      expect(data.exception, isA<RedactedException>());

      talker.handle(const FormatException('nothing secret'));
      expect(talker.history.last.exception, isA<FormatException>(), reason: 'clean exceptions are passed through');
    });
  });
}
