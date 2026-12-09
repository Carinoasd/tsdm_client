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

    test('form values of several lines are redacted whole', () {
      // A form as a request dump prints it (`data=${options.data}`): the addresses of a field of the forms plugin
      // 2.9.5, one a line, and a description with a blank line; the value is taken up to the next key or the end of
      // the map, what follows the map stays.
      const dump =
          'request POST https://example.com/plugin.php?id=formpost:preview data={formhash: XXXXXXXX, fp_tpl: 2, '
          'fp[cover]: https://example.com/a.jpg\nhttps://example.com/b.jpg\nhttps://example.com/c.jpg, '
          'fp[intro]: Intro one\nIntro two\n\nIntro four, fp[link]: https://example.com/s/1, fid: 11}\nnext line: kept';
      final once = redactSensitive(dump);
      expect(
        once,
        'request POST https://example.com/plugin.php?id=formpost:preview data={formhash: <redacted>, '
        'fp_tpl: <redacted>, fp[cover]: <redacted>, fp[intro]: <redacted>, fp[link]: <redacted>, fid: 11}\n'
        'next line: kept',
      );
      expect(redactSensitive(once), once);
      expect(redactLogText(dump), once);
      // The last field of the map, two lines then the end of the map; Windows line breaks.
      expect(
        redactSensitive('data={fid: 11, fp[cover]: https://example.com/a.jpg\nhttps://example.com/b.jpg}\nnext: kept'),
        'data={fid: 11, fp[cover]: <redacted>}\nnext: kept',
      );
      expect(redactSensitive('{fp[intro]: one\r\ntwo\r\nthree, fid: 11}'), '{fp[intro]: <redacted>, fid: 11}');
      // A form body and JSON carry the line breaks encoded: one value already.
      expect(
        redactSensitive('fid=11&fp%5Bcover%5D=https%3A%2F%2Fexample.com%2Fa.jpg%0Ahttps%3A%2F%2Fexample.com%2Fb.jpg'),
        'fid=11&fp%5Bcover%5D=<redacted>',
      );
      expect(
        redactSensitive(r'{"fp[cover]":"https://example.com/a.jpg\nhttps://example.com/b.jpg","fid":11}'),
        '{"fp[cover]":<redacted>,"fid":11}',
      );
      // Outside a map (a key at the start of a line), the value is the rest of its line: the lines after it are not.
      expect(redactSensitive('fp_tpl: 2\nnext line: {kept}'), 'fp_tpl: <redacted>\nnext line: {kept}');
    });

    test('form values of several lines: each shape a printed map gives them', () {
      for (final (dump, redacted) in [
        // A line break first or last.
        ('{fp[intro]: \nIntro-1\nIntro-2, fid: 11}', '{fp[intro]: \n<redacted>, fid: 11}'),
        ('{fp[intro]: Intro-1\nIntro-2\n, fid: 11}', '{fp[intro]: <redacted>, fid: 11}'),
        // Braces the value closes itself (a smiley, last on its line), one it does not (the next key ends it).
        ('{fp[intro]: Intro-1{:10_123:}\nIntro-2}', '{fp[intro]: <redacted>}'),
        ('{fp[intro]: Intro-1\nIntro {2}\nIntro-3, fid: 11}', '{fp[intro]: <redacted>, fid: 11}'),
        ('{fp[intro]: Intro-1 :-{\nIntro-2, fid: 11}', '{fp[intro]: <redacted>, fid: 11}'),
        // A quoted word first is not the whole value; text like a field of a map in a line is part of it.
        ('{fp[intro]: "Intro-1" said\nIntro-2, fid: 11}', '{fp[intro]: <redacted>, fid: 11}'),
        ('{fp[intro]: Intro-1\n{fp[x]: Intro-2}\nIntro-3, fid: 11}', '{fp[intro]: <redacted>, fid: 11}'),
        // An object of JSON, a comma inside.
        ('{"fp_meta": {"a": "Meta-1", "b": "Meta-2"}, "fid": 11}', '{"fp_meta": <redacted>, "fid": 11}'),
        // What follows the map stays.
        (
          'failed POST https://example.com/plugin.php?id=formpost:preview data={fp[cover]: https://example.com/a.jpg\n'
              'https://example.com/b.jpg, fid: 11} status=500',
          'failed POST https://example.com/plugin.php?id=formpost:preview data={fp[cover]: <redacted>, fid: 11} '
              'status=500',
        ),
        // A map cut short: the rest of the entry.
        ('data={fp[cover]: https://example.com/a.jpg\nhttps://example.com/b.jpg', 'data={fp[cover]: <redacted>'),
        // The content of one of the member's templates (forms plugin), a key on the line after a name of two lines;
        // `name` and `url` of other requests stay.
        (
          'POST https://example.com/plugin.php?id=formpost:app&op=tpl_save\n'
              '{utid: 0, name: Mine, content: [b]Line-1[/b]\nLine-2\n\nLine-3, fkey: intro}',
          'POST https://example.com/plugin.php?id=formpost:app&op=tpl_save\n'
              '{utid: 0, name: <redacted>, content: <redacted>, fkey: intro}',
        ),
        (
          '{name: Alice, url: https://example.com/x}\n{utid: 0, name: Name-1\nName-2, content: Line-1\nLine-2, fkey: a}',
          '{name: Alice, url: https://example.com/x}\n{utid: 0, name: <redacted>, content: <redacted>, fkey: a}',
        ),
        // Lines starting with BBCode (a textarea's): a tag is no head of a log entry.
        (
          '{fp[intro]: Intro-1\n[b]Intro-2[/b]\n[img]https://example.com/x.jpg[/img], fid: 11}',
          '{fp[intro]: <redacted>, fid: 11}',
        ),
        // A quoted value of JSON holding what looks like a next key.
        ('{"fp[intro]":"Intro-1, said: Intro-2","fid":11}', '{"fp[intro]":<redacted>,"fid":11}'),
      ]) {
        expect(redactSensitive(dump), redacted, reason: dump);
        expect(redactSensitive(redacted), redacted, reason: dump);
      }
      // A log file: a map cut short ends before the next entry.
      expect(
        redactLogText(
          '[debug] | 12:00:00 000ms | data={fp[cover]: https://example.com/a.jpg\nhttps://example.com/b.jpg\n'
          '[info] | 12:00:01 000ms | next: {tid: 5}, kept',
        ),
        '[debug] | 12:00:00 000ms | data={fp[cover]: <redacted>\n[info] | 12:00:01 000ms | next: {tid: 5}, kept',
      );
    });

    test('a value of several lines whose first line is quoted: redacted whole in one pass', () {
      for (final (dump, redacted) in [
        ("data={fp[intro]: 'Line-1a'\nSecret-2b\nSecret-3c, fid: 11}", 'data={fp[intro]: <redacted>, fid: 11}'),
        ('data={fp[intro]: "Line-1a"\r\nSecret-2b, fid: 11}', 'data={fp[intro]: <redacted>, fid: 11}'),
        ("data={fp_src: 'S35'\rS36\rS37}", 'data={fp_src: <redacted>}'),
        (
          "POST /plugin.php?id=formpost:app&op=tpl_save data={utid: 0, content: 'Line-1a'\nSecret-2b, fkey: intro}",
          'POST /plugin.php?id=formpost:app&op=tpl_save data={utid: 0, content: <redacted>, fkey: intro}',
        ),
        // A next key's shape inside the quotes is the member's text.
        ("data={fp[intro]: 'Hello, said: Secret-2b'\nSecret-3c, fid: 11}", 'data={fp[intro]: <redacted>, fid: 11}'),
        ('data={fp[intro]: "Note, see: Secret-2b"\nSecret-3c, fid: 11}', 'data={fp[intro]: <redacted>, fid: 11}'),
        ("data={fp[intro]: 'Hello, said: Secret-2b'\nSecret-3c}", 'data={fp[intro]: <redacted>}'),
        ("data={fp[intro]: 'Hello; x= Secret-2b'\r\nSecret-3c, fid: 11}", 'data={fp[intro]: <redacted>, fid: 11}'),
        // A comma or semicolon after the quoted start, then more of the member's text.
        ('data={fp[intro]: "Hello", she said\nSecret-2b, fid: 11}', 'data={fp[intro]: <redacted>, fid: 11}'),
        ("data={fp[intro]: 'Hello'; Secret-2b\nSecret-3c, fid: 11}", 'data={fp[intro]: <redacted>, fid: 11}'),
        (
          "POST /plugin.php?id=formpost:app&op=tpl_save data={utid: 0, content: 'Line-1a', Secret-2b\nSecret-3c}",
          'POST /plugin.php?id=formpost:app&op=tpl_save data={utid: 0, content: <redacted>}',
        ),
        // Still a whole value: a quoted value alone, before the next key, the end of the map or of the text.
        ("data={fp[intro]: 'Hello, said: Intro-2', fid: 11}", 'data={fp[intro]: <redacted>, fid: 11}'),
        ("data={fp[intro]: 'Intro-1'}", 'data={fp[intro]: <redacted>}'),
        ('{"fp[intro]":"Intro-1, said: Intro-2","fid":11}', '{"fp[intro]":<redacted>,"fid":11}'),
      ]) {
        final once = redactSensitive(dump);
        expect(once, redacted, reason: dump);
        expect(redactSensitive(once), once, reason: dump);
      }
    });

    test('a smiley before a brace the value never closes, or in a map cut short: the text after it redacted too', () {
      for (final (dump, redacted) in [
        ('data={fp[intro]: Hi {:1_2:} and {Intro-2, fid: 11}', 'data={fp[intro]: <redacted>, fid: 11}'),
        (
          'data={fid: 11, fp[intro]: Intro-1 {:1_2:} Intro-2 {Intro-3\nIntro-4, fp[link]: https://example.com/s/1}',
          'data={fid: 11, fp[intro]: <redacted>, fp[link]: <redacted>',
        ),
        ('fp[intro]: Hi {:1_2:} and {Intro-2\nnext: kept', 'fp[intro]: <redacted>\nnext: kept'),
        (
          '[debug] | 12:00:00 000ms | data={fp[intro]: L1 {:10_123:} S2\nS3\n[info] | 12:00:01 000ms | next {tid: 5}',
          '[debug] | 12:00:00 000ms | data={fp[intro]: <redacted>\n[info] | 12:00:01 000ms | next {tid: 5}',
        ),
        ('data={fp[intro]: L1 {:10_123:} S2\nS3', 'data={fp[intro]: <redacted>'),
      ]) {
        final once = redactSensitive(dump);
        expect(once, redacted, reason: dump);
        expect(redactSensitive(once), once, reason: dump);
      }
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
