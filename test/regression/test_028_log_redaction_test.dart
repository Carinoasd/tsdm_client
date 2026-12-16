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
        redactSensitive('member.php?mod=logging&action=logout&formhash=YYYYYYYY&x=1'),
        'member.php?mod=logging&action=logout&formhash=<redacted>&x=1',
      );
      expect(
        redactSensitive('formhash=YYYYYYYY&password=p%40ss&username=Alice&loginsubmit=true'),
        'formhash=<redacted>&password=<redacted>&username=<redacted>&loginsubmit=true',
      );
      // The cookie of the site in front of the forum, kept by the app outside of the forum's cookies.
      expect(redactSensitive('cf_clearance=aBc.1-2_3; path=/'), 'cf_clearance=<redacted>; path=/');
      expect(redactSensitive('{cf_clearance: aBc.1-2_3, tid: 1}'), '{cf_clearance: <redacted>, tid: 1}');
      expect(redactSensitive('"cf_clearance":"aBc.1-2_3"'), '"cf_clearance":<redacted>');
      expect(redactSensitive("'formhash': 'YYYYYYYY'"), "'formhash': <redacted>");
      expect(redactSensitive('formHash: YYYYYYYY, tid: 1'), 'formHash: <redacted>, tid: 1');
      expect(
        redactSensitive('<input type="hidden" name="formhash" value="YYYYYYYY" />'),
        '<input type="hidden" name="formhash" value="<redacted>" />',
      );
    });

    test('private form contents', () {
      expect(
        redactSensitive('{message: hello there, subject: hi, formhash: YYYYYYYY, tid: 5}'),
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
          'formhash=YYYYYYYY&tid=5&hhmirror_submit=1&mirror_url=https%3A%2F%2Fexample.com%2Fs%2Fab&mirror_note=code+1234',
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
          'formhash=YYYYYYYY&alertid=3&hhalert_repair=1&url=https%3A%2F%2Fexample.com%2Fs%2Fab&note=code+1234',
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

    test('a closing brace inside a form value does not end it', () {
      for (final (dump, redacted) in [
        // An archive password holding a brace: before another field of the form, a harmless field, the end of the map.
        ('{fp[unzip]: Unzip-1a}Unzip-2b, fp[note]: Note-3c}', '{fp[unzip]: <redacted>, fp[note]: <redacted>}'),
        ('{fp[unzip]: Unzip-1a}Unzip-2b, fid: 11}', '{fp[unzip]: <redacted>, fid: 11}'),
        ('{fid: 11, fp[unzip]: Unzip-1a}Unzip-2b}', '{fid: 11, fp[unzip]: <redacted>}'),
        // Several braces; a space, a comma or other closing brackets after one; a brace first; one in every field.
        (
          '{fid: 11, fp[unzip]: Unzip-1a}Unzip-2b}Unzip-3c, fp_price: 5}',
          '{fid: 11, fp[unzip]: <redacted>, fp_price: <redacted>}',
        ),
        ('{fp[unzip]: Unzip-1a} Unzip-2b, fid: 11}', '{fp[unzip]: <redacted>, fid: 11}'),
        ('{fp[unzip]: Unzip-1a}, Unzip-2b, fid: 11}', '{fp[unzip]: <redacted>, fid: 11}'),
        ('{fp[unzip]: Unzip-1a}}Unzip-2b, fid: 11}', '{fp[unzip]: <redacted>, fid: 11}'),
        ('{fp[unzip]: Unzip-1a})]Unzip-2b, fid: 11}', '{fp[unzip]: <redacted>, fid: 11}'),
        ('{fp[unzip]: }Unzip-2b, fid: 11}', '{fp[unzip]: <redacted>, fid: 11}'),
        (
          '{fp[extras][0]: Extra-1}Extra-2, fp[extras][1]: Extra-3}Extra-4, fpbt_book: Book-5}Book-6}',
          '{fp[extras][0]: <redacted>, fp[extras][1]: <redacted>, fpbt_book: <redacted>}',
        ),
        // After the brace of a smiley, or of braces the value opened and closed itself.
        ('{fp[unzip]: Unzip-1a{:1_2:}}Unzip-2b, fid: 11}', '{fp[unzip]: <redacted>, fid: 11}'),
        ('{fp[unzip]: Unzip-1a{Unzip-2b}Unzip-3c}Unzip-4d, fid: 11}', '{fp[unzip]: <redacted>, fid: 11}'),
        // Quoted: inside the quotes (one value already), after them, in the text after a quoted start.
        ("{fp[unzip]: 'Unzip-1a}Unzip-2b', fid: 11}", '{fp[unzip]: <redacted>, fid: 11}'),
        ('{"fp[unzip]":"Unzip-1a}Unzip-2b","fid":11}', '{"fp[unzip]":<redacted>,"fid":11}'),
        ("{fp[unzip]: 'Unzip-1a'}Unzip-2b, fid: 11}", '{fp[unzip]: <redacted>, fid: 11}'),
        ('{fid: 11, fp[unzip]: "Unzip-1a"}Unzip-2b}', '{fid: 11, fp[unzip]: <redacted>}'),
        ("{fp[unzip]: 'Unzip-1a}Unzip-2b' Unzip-3c}Unzip-4d, fid: 11}", '{fp[unzip]: <redacted>, fid: 11}'),
        // A value of several lines; a key at the start of a line, whose value is the rest of its line.
        ('{fp[intro]: Intro-1}Intro-2\nIntro-3}Intro-4, fid: 11}', '{fp[intro]: <redacted>, fid: 11}'),
        ('fp[unzip]: Unzip-1a}Unzip-2b\nnext line: {kept}', 'fp[unzip]: <redacted>\nnext line: {kept}'),
        // In a nested map and in a list of maps: each map still closes.
        ('{form: {fid: 11, fp[unzip]: Unzip-1a}Unzip-2b}, tid: 5}', '{form: {fid: 11, fp[unzip]: <redacted>}, tid: 5}'),
        ('{form: {fp[unzip]: Unzip-1a}Unzip-2b, fid: 11}, tid: 5}', '{form: {fp[unzip]: <redacted>, fid: 11}, tid: 5}'),
        (
          '[{fid: 11, fp[unzip]: Unzip-1a}Unzip-2b}, {fid: 12, fp[unzip]: Unzip-3c}Unzip-4d}]',
          '[{fid: 11, fp[unzip]: <redacted>}, {fid: 12, fp[unzip]: <redacted>}]',
        ),
        (
          '[{fp[unzip]: Unzip-1a}Unzip-2b, fid: 11}, {fp[unzip]: Unzip-3c}Unzip-4d, fid: 12}]',
          '[{fp[unzip]: <redacted>, fid: 11}, {fp[unzip]: <redacted>, fid: 12}]',
        ),
        // What follows the map stays.
        (
          'failed POST https://example.com/plugin.php?id=formpost:preview data={fp[unzip]: Unzip-1a}Unzip-2b, fid: 11} '
              'status=500',
          'failed POST https://example.com/plugin.php?id=formpost:preview data={fp[unzip]: <redacted>, fid: 11} '
              'status=500',
        ),
        // The name and the content of one of the member's templates (forms plugin), the name of two lines too.
        (
          'POST https://example.com/plugin.php?id=formpost:app&op=tpl_save\n'
              '{utid: 0, name: Name-1}Name-2, content: [b]Line-1}Line-2[/b]\nLine-3, fkey: intro}',
          'POST https://example.com/plugin.php?id=formpost:app&op=tpl_save\n'
              '{utid: 0, name: <redacted>, content: <redacted>, fkey: intro}',
        ),
        (
          'POST https://example.com/plugin.php?id=formpost:app&op=tpl_save\n'
              '{utid: 0, name: Name-1}Name-2\nName-3, content: Line-1}Line-2, fkey: intro}',
          'POST https://example.com/plugin.php?id=formpost:app&op=tpl_save\n'
              '{utid: 0, name: <redacted>, content: <redacted>, fkey: intro}',
        ),
      ]) {
        final once = redactSensitive(dump);
        expect(once, redacted, reason: dump);
        expect(redactSensitive(once), once, reason: dump);
        expect(redactLogText(dump), once, reason: dump);
      }
      // A log written when the mask stopped at the brace: what it left is redacted now.
      expect(
        redactLogText('data={fp[unzip]: <redacted>}Unzip-2b, fid: 11}\nnext line: kept'),
        'data={fp[unzip]: <redacted>, fid: 11}\nnext line: kept',
      );
    });

    test('the brace closing a map still ends its last value', () {
      for (final (dump, redacted) in [
        // The end of the line or of the text after it, more closing brackets, the next key, the next map of a list.
        (
          'data={fid: 11, fp[link]: https://example.com/s/1}\nnext line: kept',
          'data={fid: 11, fp[link]: <redacted>}\nnext line: kept',
        ),
        (
          'Foo(data: {fid: 11, fp[link]: https://example.com/s/1})\nnext line: kept',
          'Foo(data: {fid: 11, fp[link]: <redacted>})\nnext line: kept',
        ),
        (
          'Foo(data: {fid: 11, fp[link]: https://example.com/s/1}), next: kept',
          'Foo(data: {fid: 11, fp[link]: <redacted>}), next: kept',
        ),
        ('{a: {fid: 11, fp[link]: https://example.com/s/1}, b: 2}', '{a: {fid: 11, fp[link]: <redacted>}, b: 2}'),
        ('{a: {fid: 11, fp[link]: https://example.com/s/1}; b=2}', '{a: {fid: 11, fp[link]: <redacted>}; b=2}'),
        (
          '[{fid: 11, fp[link]: https://example.com/s/1}, {fid: 12, fp[link]: https://example.com/s/2}]',
          '[{fid: 11, fp[link]: <redacted>}, {fid: 12, fp[link]: <redacted>}]',
        ),
        // A brace at the very end of a value reads as that brace: the value is redacted, the brace stays.
        ('{fp[unzip]: Unzip-1a}, fid: 11}', '{fp[unzip]: <redacted>}, fid: 11}'),
        ('{fid: 11, fp[unzip]: Unzip-1a}}', '{fid: 11, fp[unzip]: <redacted>}}'),
      ]) {
        final once = redactSensitive(dump);
        expect(once, redacted, reason: dump);
        expect(redactSensitive(once), once, reason: dump);
      }
      // Text after the brace on its line cannot be told from the rest of the value: redacted with it.
      expect(
        redactSensitive('data={fid: 11, fp[link]: https://example.com/s/1} status=500\nnext line: kept'),
        'data={fid: 11, fp[link]: <redacted>',
      );
    });

    test('content values of several lines are redacted whole', () {
      for (final (dump, redacted) in [
        // A post body of two and of three lines, a blank one among them; Windows line breaks.
        ('{message: Line-1\nLine-2, tid: 5}', '{message: <redacted>, tid: 5}'),
        (
          '{subject: Title-1, message: Line-1\nLine-2\n\nLine-4, tid: 5}',
          '{subject: <redacted>, message: <redacted>, tid: 5}',
        ),
        ('{message: Line-1\r\nLine-2\r\nLine-3, tid: 5}', '{message: <redacted>, tid: 5}'),
        // The last key of the map; another content key after it; every content name.
        ('{tid: 5, message: Line-1\nLine-2}\nnext line: kept', '{tid: 5, message: <redacted>}\nnext line: kept'),
        ('{tid: 5, message: Line-1\r\nLine-2}', '{tid: 5, message: <redacted>}'),
        ('{message: Line-1\nLine-2, note: Note-1\nNote-2}', '{message: <redacted>, note: <redacted>}'),
        (
          '{description: Line-1\nLine-2, comment: Line-3\nLine-4, signature: Line-5\nLine-6, sightml: Line-7\nLine-8}',
          '{description: <redacted>, comment: <redacted>, signature: <redacted>, sightml: <redacted>}',
        ),
        ('{pmmessage: Line-1\nLine-2, touid: 1001}', '{pmmessage: <redacted>, touid: <redacted>}'),
        (
          '{mirror_url: https://example.com/s/ab, mirror_note: Code-1\nCode-2, tid: 5}',
          '{mirror_url: <redacted>, mirror_note: <redacted>, tid: 5}',
        ),
        // BBCode, whose `]` ends nothing; a quoted first line.
        ('{message: [quote]Line-1[/quote]\n[b]Line-2[/b], tid: 5}', '{message: <redacted>, tid: 5}'),
        ('{message: "Line-1" said\nLine-2, tid: 5}', '{message: <redacted>, tid: 5}'),
        ("{message: 'Line-1'\nLine-2, tid: 5}", '{message: <redacted>, tid: 5}'),
        // Braces the value closes itself: a smiley last on its line, a brace closed on a later line. One it does not.
        ('{tid: 5, message: Line-1 {:1_2:}\nLine-2, fid: 2}', '{tid: 5, message: <redacted>, fid: 2}'),
        (
          '{tid: 5, message: Line-1{:10_123:}\nLine-2}\nnext line: kept',
          '{tid: 5, message: <redacted>}\nnext line: kept',
        ),
        ('{message: Line-1 {\nLine-2}\nLine-3, tid: 5}', '{message: <redacted>, tid: 5}'),
        ('{message: Line-1}Line-2\nLine-3, tid: 5}', '{message: <redacted>, tid: 5}'),
        ('{tid: 5, message: Line-1}Line-2}', '{tid: 5, message: <redacted>}'),
        // Text like a field of a map in a line of the value is part of it.
        ('{message: Line-1\n{note: Line-2}\nLine-3, tid: 5}', '{message: <redacted>, tid: 5}'),
        // A model as its `toString` prints it: a later field, the first one; an exception keeps its stack trace.
        (
          'ChatMessage(author: Alice, message: Line-1\nLine-2, dateTime: 2026-01-01)',
          'ChatMessage(author: Alice, message: <redacted>, dateTime: 2026-01-01)',
        ),
        (
          'BroadcastMessage(message: Line-1\nLine-2, messageTime: 2026-01-01)',
          'BroadcastMessage(message: <redacted>, messageTime: 2026-01-01)',
        ),
        (
          'HttpRequestFailedException(statusCode: 500, message: Line-1\nLine-2, '
              'stackTrace: #0      main (file:///x.dart:1:1)\n#1      run (file:///x.dart:2:2))',
          'HttpRequestFailedException(statusCode: 500, message: <redacted>, '
              'stackTrace: #0      main (file:///x.dart:1:1)\n#1      run (file:///x.dart:2:2))',
        ),
        // A request dump: what follows the map stays.
        (
          'request POST https://example.com/forum.php?mod=post&action=reply data={formhash: XXXXXXXX, '
              'subject: Title-1, message: Line-1\nLine-2\n\nLine-4, usesig: 1}\nnext line: kept',
          'request POST https://example.com/forum.php?mod=post&action=reply data={formhash: <redacted>, '
              'subject: <redacted>, message: <redacted>, usesig: 1}\nnext line: kept',
        ),
      ]) {
        final once = redactSensitive(dump);
        expect(once, redacted, reason: dump);
        expect(redactSensitive(once), once, reason: dump);
        expect(redactLogText(dump), once, reason: dump);
      }
      // JSON carries the line breaks encoded: one value already.
      expect(redactSensitive(r'{"message":"Line-1\nLine-2","tid":5}'), '{"message":<redacted>,"tid":5}');
      // Outside a map (a key at the start of a line), the value is the rest of its line: the lines after it are not.
      expect(redactSensitive('message: Line-1\nnext line: {kept}'), 'message: <redacted>\nnext line: {kept}');
      // A log file: a map cut short ends before the next entry; one written when only the first line was redacted.
      const next = '[info] | 12:00:01 000ms | next: {tid: 5}, kept';
      expect(
        redactLogText('[debug] | 12:00:00 000ms | data={tid: 5, message: Line-1\nLine-2\n$next'),
        '[debug] | 12:00:00 000ms | data={tid: 5, message: <redacted>\n$next',
      );
      expect(
        redactLogText('[debug] | 12:00:00 000ms | data={message: <redacted>\nLine-2\nLine-3, tid: 5}\n$next'),
        '[debug] | 12:00:00 000ms | data={message: <redacted>, tid: 5}\n$next',
      );
      // A printed model whose last field is the content: its `)` is not told from the text (a line ending with `:)`),
      // so the rest of the log entry is redacted with it, up to the next entry of a log file.
      expect(
        redactSensitive('Reply(tid: 5, message: Line-1\nLine-2)\nmore of the entry'),
        'Reply(tid: 5, message: <redacted>',
      );
      expect(
        redactLogText('[debug] | 12:00:00 000ms | Reply(tid: 5, message: Line-1\nLine-2)\nmore of the entry\n$next'),
        '[debug] | 12:00:00 000ms | Reply(tid: 5, message: <redacted>\n$next',
      );
    });

    test('maps, lists and printed models around a redacted value stay readable', () {
      for (final (line, redacted) in [
        (
          'answered {"status":0,"message":"Text-1"}\nDioException [bad response]: status code of 500',
          'answered {"status":0,"message":<redacted>}\nDioException [bad response]: status code of 500',
        ),
        (
          'reply failed: {tid: 5, message: Text-1}\nException: status code of 500\n#0      main (file:///x.dart:1:1)',
          'reply failed: {tid: 5, message: <redacted>}\nException: status code of 500\n#0      main (file:///x.dart:1:1)',
        ),
        (
          '[{"pid":1,"message":"Text-1"},{"pid":2,"message":"Text-2"}]',
          '[{"pid":1,"message":<redacted>},{"pid":2,"message":<redacted>}]',
        ),
        ('{"data":{"message":"Text-1"},"ok":1}', '{"data":{"message":<redacted>},"ok":1}'),
        ('{"data":[{"message":"Text-1"}],"ok":1}', '{"data":[{"message":<redacted>}],"ok":1}'),
        ('Foo(data: {tid: 5, message: Text-1}, page: 2)', 'Foo(data: {tid: 5, message: <redacted>}, page: 2)'),
        ('{tid: 5, message: Text-1 {:1_2:}, fid: 2}', '{tid: 5, message: <redacted>, fid: 2}'),
        (
          'HttpRequestFailedException(statusCode: 500, message: Text-1, '
              'stackTrace: #0      main (file:///x.dart:1:1)\n#1      run (file:///x.dart:2:2))',
          'HttpRequestFailedException(statusCode: 500, message: <redacted>, '
              'stackTrace: #0      main (file:///x.dart:1:1)\n#1      run (file:///x.dart:2:2))',
        ),
        (
          'LoadFailure(LoadFailureKind.server, status: 500, message: Text-1, details: null)',
          'LoadFailure(LoadFailureKind.server, status: 500, message: <redacted>, details: null)',
        ),
      ]) {
        final once = redactSensitive(line);
        expect(once, redacted, reason: line);
        expect(redactSensitive(once), once, reason: line);
      }
      // Nothing to redact: braces, colons and line breaks of ordinary lines.
      for (final line in [
        'posted {fid: 2, tid: 5}\nnext line: {kept}',
        'state {page: 2, loading: false} changed: {tid: 5} done',
        'request POST https://example.com/forum.php?mod=post data={tid: 5, fid: 2} status=200',
        '{"status":1,"message":"","tid":5}',
        'smiley {:1_2:} parsed}, next: {tid: 5}',
      ]) {
        expect(redactSensitive(line), line);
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
      expect(containsSensitive('formhash=YYYYYYYY'), isTrue);
    });

    test('the record of what a notification of the auto sync announces, in the text of a database error', () {
      // `recordLocalNoticePost`: the account it announces and when, refused by the database.
      const text =
          'SqliteException(1811): while executing statement, refused, constraint failed (code 1811)\n'
          '  Causing statement: INSERT INTO "settings" ("name", "string_value") VALUES (?, ?), '
          'parameters: localNoticePosted.0, {"uid":1000,"at":1797000000000}';
      final redacted = redactSensitive(text);
      expect(redacted, isNot(contains('1000')));
      // The parameters of a statement SQLite refused are redacted whole, the record with them: any value of the row
      // may be private.
      expect(redacted, endsWith('parameters: $redactionMask'));
      expect(containsSensitive(text), isTrue);
    });
  });

  group('secret values read whole', () {
    /// [text] redacted to [redacted], which a second redaction leaves as it is.
    void expectRedacted(String text, String redacted) {
      final once = redactSensitive(text);
      expect(once, redacted, reason: text);
      expect(redactSensitive(once), once, reason: 'again: $text');
    }

    test('a closing brace of its own does not end a secret value: the rest of it redacted, the map kept', () {
      expectRedacted('{password: Secret-5}More-1a2b, tid: 5}', '{password: $redactionMask, tid: 5}');
      expectRedacted('{cookie: a=b}More-3c4d, tid: 5}', '{cookie: $redactionMask, tid: 5}');
      // A header's value goes on over its cookies (`d=…`) to the next `key:`, as the header pattern reads it.
      expectRedacted('{cookie: a=b}c; d=Cookie-1a2b, tid: 5}', '{cookie: $redactionMask, tid: 5}');
      expectRedacted('{formhash: XXXXXXXX}More-5e6f, tid: 5}', '{formhash: $redactionMask, tid: 5}');
      expectRedacted(r'{"password": "a\"b"}More-7a8b, "tid": 5}', '{"password": $redactionMask, "tid": 5}');
      expectRedacted('{tid: 5, secanswer: Answer-1}More-9c0d b}', '{tid: 5, secanswer: $redactionMask}');
      // The brace closing the map: what follows it stays.
      expectRedacted('{password: abc}, next: {tid: 5}', '{password: $redactionMask}, next: {tid: 5}');
      expectRedacted(
        'login {username: Alice, password: abc}\nnext line',
        'login {username: $redactionMask, password: $redactionMask}\nnext line',
      );
    });

    test('a line break does not end a secret value of a printed map: every line redacted', () {
      expectRedacted('{password: Line-1a2b\nLine-3c4d, tid: 5}', '{password: $redactionMask, tid: 5}');
      expectRedacted('{cookie: a=b\nc=Line-5e6f, tid: 5}', '{cookie: $redactionMask, tid: 5}');
      expectRedacted('{tid: 5, token: Line-7a8b\nLine-9c0d}', '{tid: 5, token: $redactionMask}');
      // A key at the start of a line (indented JSON) takes its line only.
      expectRedacted(
        '{\n  "password": "abc",\n  "tid": 5\n}',
        '{\n  "password": $redactionMask,\n  "tid": 5\n}',
      );
    });

    test('a quoted start, empty or not, does not end a secret value: the rest of it redacted', () {
      expectRedacted("{password: ''Empty-1a2b, tid: 5}", '{password: $redactionMask, tid: 5}');
      expectRedacted("password=''Empty-3c4d&tid=5", 'password=$redactionMask&tid=5');
      expectRedacted("saved password: ''Empty-5e6f and more", 'saved password: $redactionMask and more');
      expectRedacted("password='ab'Quote-1a2b&tid=5", 'password=$redactionMask&tid=5');
      expectRedacted('saved token: "ab"Quote-3c4d and more', 'saved token: $redactionMask and more');
      // An empty start, a separator and a `}` of the value's own: redacted past that brace at once, as when redacted
      // again.
      expectRedacted('password: ""; } Brace-1a2b', 'password: $redactionMask');
      expectRedacted("[password: ''; } Brace-3c4d, tid: 5]", '[password: $redactionMask, tid: 5]');
      // An empty value stays as it is.
      for (final line in [
        "{password: '', tid: 5}",
        "password=''&tid=5",
        '{"password":"","tid":5}',
        'password=&tid=5',
      ]) {
        expectRedacted(line, line);
      }
      // The same in a text the user wrote.
      for (final (text, redacted) in [
        ("password=''Empty-7a8b&tid=5", 'password=$redactionMask&tid=5'),
        ("my password: ''Empty-9c0d then", 'my password: $redactionMask then'),
        ("{password: ''Empty-1e2f and more, tid: 5}", '{password: $redactionMask, tid: 5}'),
        ("{password: '', tid: 5}", "{password: '', tid: 5}"),
      ]) {
        final once = redactUserText(text);
        expect(once, redacted, reason: text);
        expect(redactUserText(once), once, reason: 'again: $text');
      }
    });

    test('the url of the repair form of a dead-link report: a brace, a line break or a quoted start do not end it', () {
      expectRedacted(
        'action=hhalert_repair {url: https://example.com/s/Leak-1a2b}Leak-3c4d, tid: 5}',
        'action=hhalert_repair {url: $redactionMask, tid: 5}',
      );
      expectRedacted(
        'action=hhalert_repair {url: https://example.com/s/Leak-5e6f\nLeak-7a8b, tid: 5}',
        'action=hhalert_repair {url: $redactionMask, tid: 5}',
      );
      expectRedacted(
        "action=hhalert_repair {url: ''https://example.com/s/Leak-9c0d, tid: 5}",
        'action=hhalert_repair {url: $redactionMask, tid: 5}',
      );
      // A url on a line that is not that form stays.
      expectRedacted('GET {url: https://example.com/page}x, tid: 5}', 'GET {url: https://example.com/page}x, tid: 5}');
      expectRedacted(
        'GET {url: https://example.com/a}b\nhhalert_repair=1&url=https://example.com/s/Fix-1',
        'GET {url: https://example.com/a}b\nhhalert_repair=1&url=$redactionMask',
      );
    });
  });

  group('who other members are', () {
    /// [text] redacted to [redacted], which a second redaction leaves as it is.
    void expectRedacted(String text, String redacted) {
      final once = redactSensitive(text);
      expect(once, redacted, reason: text);
      expect(redactSensitive(once), once, reason: 'again: $text');
    }

    test('names and uids in urls, printed models and JSON', () {
      expectRedacted(
        'dispatch url: https://www.example.com/home.php?mod=space&username=Alice',
        'dispatch url: https://www.example.com/home.php?mod=space&username=$redactionMask',
      );
      // A name in another script, url-encoded.
      expectRedacted(
        'dispatch url: https://www.example.com/home.php?mod=space&username=%E7%88%B1%E4%B8%BD%E4%B8%9D',
        'dispatch url: https://www.example.com/home.php?mod=space&username=$redactionMask',
      );
      expectRedacted(
        'GET https://www.example.com/forum.php?mod=viewthread&tid=5&authorid=1001&page=2 answered 503',
        'GET https://www.example.com/forum.php?mod=viewthread&tid=5&authorid=$redactionMask&page=2 answered 503',
      );
      // The value of a field runs to the end of its word, as a secret's does: the `)` closing the model goes with it.
      expectRedacted(
        'offline page kept: OfflineThreadKey(tid=5, page=2, ordertype=1, authorid=1001)',
        'offline page kept: OfflineThreadKey(tid=5, page=2, ordertype=1, authorid=$redactionMask',
      );
      expectRedacted('Filter(tid: 5, authorId: 1001, page: 2)', 'Filter(tid: 5, authorId: $redactionMask, page: 2)');
      expectRedacted(
        'mark notice: RecordMarkPersonalMessage(uid: 1000, peerUid: 1001, alreadyRead: false)',
        'mark notice: RecordMarkPersonalMessage(uid: $redactionMask, peerUid: $redactionMask, alreadyRead: false)',
      );
      expectRedacted('{peer_uid: 1001, peerUsername: Bob}', '{peer_uid: $redactionMask, peerUsername: $redactionMask}');
      expectRedacted(
        '{"touid":"1001","tousername":"Bob","username":"Alice","tid":5}',
        '{"touid":$redactionMask,"tousername":$redactionMask,"username":$redactionMask,"tid":5}',
      );
    });

    test('any name ending in uid or username, as a form field, a printed model and JSON', () {
      for (final name in [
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
        'UID',
      ]) {
        final value = name.toLowerCase().endsWith('username') ? 'Bob' : '1001';
        expectRedacted('$name=$value', '$name=$redactionMask');
        expectRedacted('$name: $value', '$name: $redactionMask');
        expectRedacted('"$name": "$value"', '"$name": $redactionMask');
        expectRedacted('Target(tid: 5, $name: $value, page: 2)', 'Target(tid: 5, $name: $redactionMask, page: 2)');
      }
    });

    test('the author of a search by name: srchuname in the url of a failed search', () {
      expectRedacted(
        'GET https://www.example.com/search.php?mod=forum&srchuname=Alice&page=2 answered 503',
        'GET https://www.example.com/search.php?mod=forum&srchuname=$redactionMask&page=2 answered 503',
      );
      // A name in another script, url-encoded.
      expectRedacted(
        'GET https://www.example.com/search.php?mod=forum&srchuname=%E7%88%B1%E4%B8%BD%E4%B8%9D&page=2 answered 503',
        'GET https://www.example.com/search.php?mod=forum&srchuname=$redactionMask&page=2 answered 503',
      );
    });

    test('the uids of several members in one value: a url, an encoded url, a form and a printed list', () {
      expectRedacted(
        'GET https://www.example.com/plugin.php?id=medal&uids=1000,1001&mids=3,4 answered 503',
        'GET https://www.example.com/plugin.php?id=medal&uids=$redactionMask&mids=3,4 answered 503',
      );
      expectRedacted(
        'url=https%3A%2F%2Fwww.example.com%2Fplugin.php%3Fid%3Dmedal%26uids%3D1000%2C1001%26mids%3D3',
        'url=https%3A%2F%2Fwww.example.com%2Fplugin.php%3Fid%3Dmedal%26uids%3D$redactionMask%26mids%3D3',
      );
      expectRedacted(
        'admin form: op=credit&uids=1000,1001,1002&amount=5',
        'admin form: op=credit&uids=$redactionMask&amount=5',
      );
      expectRedacted('grant lookup for uids: 1000, 1001', 'grant lookup for uids: $redactionMask');
      expectRedacted('{"uids": [1000, 1001], "mids": [3]}', '{"uids": $redactionMask, "mids": [3]}');
      expectRedacted('{uids: 1000,1001, mids: 3}', '{uids: $redactionMask, mids: 3}');
      // The lookup of the admin tools sends the names of the members with their uids.
      expectRedacted(
        'GET https://www.example.com/plugin.php?id=tsdmapp%3Aapi&action=admincredit&uids=1000%2C1001&usernames=Alice%0ABob',
        'GET https://www.example.com/plugin.php?id=tsdmapp%3Aapi&action=admincredit&uids=$redactionMask&usernames=$redactionMask',
      );
      expectRedacted(
        '{uids: [1000, 1001], usernames: [Alice, Bob]}',
        '{uids: $redactionMask, usernames: $redactionMask}',
      );
      // One uid, and a list named otherwise, as before.
      expectRedacted('touids=1001', 'touids=$redactionMask');
      for (final line in ['mids=3,4&tids=5,6', 'the uids are not known yet']) {
        expect(redactSensitive(line), line);
      }
    });

    test('the uid at the end of the handle of a chat window, the name of the window kept', () {
      expectRedacted(
        [
          'GET https://www.example.com/home.php?mod=spacecp',
          'ac=pm',
          'op=showmsg',
          'handlekey=showmsg_1001',
          'touid=1001',
          'pmid=0 answered 503',
        ].join('&'),
        [
          'GET https://www.example.com/home.php?mod=spacecp',
          'ac=pm',
          'op=showmsg',
          'handlekey=showmsg_$redactionMask',
          'touid=$redactionMask',
          'pmid=0 answered 503',
        ].join('&'),
      );
      expectRedacted(
        'url=https%3A%2F%2Fwww.example.com%2Fhome.php%3Fmod%3Dspacecp%26handlekey%3Dshowmsg_1001%26pmid%3D0',
        'url=https%3A%2F%2Fwww.example.com%2Fhome.php%3Fmod%3Dspacecp%26handlekey%3Dshowmsg_$redactionMask%26pmid%3D0',
      );
      // Printed with the model that keeps it, and as JSON.
      expectRedacted(
        'ChatInfo(handleKey: showmsg_1001, touid: 1001, pmid: 0)',
        'ChatInfo(handleKey: showmsg_$redactionMask, touid: $redactionMask, pmid: 0)',
      );
      expectRedacted('{"handlekey":"showmsg_1001","pmid":0}', '{"handlekey":"showmsg_$redactionMask","pmid":0}');
      // Handles of no member stay.
      for (final line in [
        'POST https://www.example.com/member.php?mod=logging&action=login&handlekey=login&inajax=1 answered 503',
        'handlekey=pokereply&inajax=1',
        'handlekey=showmsg_&inajax=1',
        'handlekey=reply_2b&inajax=1',
        'myhandlekey=showmsg_1001',
      ]) {
        expect(redactSensitive(line), line);
      }
    });

    test('the number of a window the forum numbers by a feed, comment, doing, blog, group or message is kept', () {
      // Their numbers are not uids: masking them only hid which window a log line was about.
      for (final line in [
        'GET https://www.example.com/home.php?mod=spacecp&ac=follow&op=relay&feedid=704&tid=5&handlekey=qrelay_704',
        'GET https://www.example.com/forum.php?mod=ajax&action=quickreply&tid=5&handlekey=qreply_704&feedid=704',
        '{"handlekey":"c_delete_709","values":{}}',
        'home.php?mod=spacecp&ac=comment&op=reply&cid=30&handlekey=replycommenthk_30',
        'home.php?mod=spacecp&ac=comment&op=edit&cid=61&handlekey=editcommenthk_61',
        'home.php?mod=spacecp&ac=comment&op=delete&cid=61&handlekey=delcommenthk_61',
        'home.php?mod=spacecp&ac=common&op=report&idtype=comment&id=61&handlekey=reportcommenthk_61',
        'home.php?mod=spacecp&ac=doing&op=delete&doid=3&handlekey=doinghk_3',
        '"handlekey": "doing_3"',
        '{"commentsubmit":"true","handlekey":"msg_1"}',
        'home.php?mod=spacecp&ac=doing&type=blog&id=15&handlekey=lsbloghk_15',
        'home.php?mod=spacecp&ac=blog&blogid=15&op=delete&handlekey=delbloghk_15',
        'home.php?mod=spacecp&ac=blog&blogid=15&op=stick&stickflag=1&handlekey=stickbloghk_15',
        'home.php?mod=spacecp&ac=friend&op=groupignore&group=0&handlekey=ignorehk_0',
        'home.php?mod=spacecp&ac=friend&op=groupname&group=1&handlekey=edithk_1',
        'home.php?mod=spacecp&ac=pm&op=pm_report&pmid=878&handlekey=pmreporthk_878',
        'home.php?mod=spacecp&ac=pm&op=pm_ignore&plid=172&handlekey=pmignorehk_172',
        // Encoded once and twice, printed, and in another case.
        'url=https%3A%2F%2Fwww.example.com%2Fhome.php%3Fmod%3Dspacecp%26handlekey%3Dqrelay_704%26feedid%3D704',
        'url%3Dhome.php%253Fmod%253Dspacecp%2526handlekey%253Dqrelay_704%2526feedid%253D704',
        '(handlekey: qrelay_704, url: home.php)',
        'handleKey=QRelay_704',
      ]) {
        expect(redactSensitive(line), line);
      }
      // The windows the forum numbers by a member, and any name not known, are still masked in every encoding.
      for (final name in [
        'showmsg',
        'addfriendhk',
        'adduserhk',
        'afr',
        'a_friend',
        'propokehk',
        'qcwall',
        'fbkname',
        'followbkame',
        'hotuserhk',
        'editgrouphk',
        'editnote',
        'delfriendhk',
        'reportbloghk',
        'pmdeletehk',
        // An attachment id, masked as a field of its own.
        'savephoto',
        'reply',
        'xqrelay',
        'qrelayx',
      ]) {
        expectRedacted('handlekey=${name}_1001&inajax=1', 'handlekey=${name}_$redactionMask&inajax=1');
        expectRedacted('%26handlekey%3D${name}_1001%26', '%26handlekey%3D${name}_$redactionMask%26');
        expectRedacted('%2526handlekey%253D${name}_1001%2526', '%2526handlekey%253D${name}_$redactionMask%2526');
        expectRedacted('(handleKey: ${name}_1001, url: )', '(handleKey: ${name}_$redactionMask, url: )');
        expectRedacted('{"handlekey":"${name}_1001"}', '{"handlekey":"${name}_$redactionMask"}');
      }
    });

    test('the fields of members in an url-encoded url, encoded once or twice', () {
      // A chat handed to the in-app browser: the uid of its handle is in its `touid` too.
      expectRedacted(
        'url=https%3A%2F%2Fwww.example.com%2Fhome.php%3Fmod%3Dspacecp%26ac%3Dpm%26op%3Dshowmsg'
            '%26handlekey%3Dshowmsg_1001%26touid%3D1001%26pmid%3D0',
        'url=https%3A%2F%2Fwww.example.com%2Fhome.php%3Fmod%3Dspacecp%26ac%3Dpm%26op%3Dshowmsg'
            '%26handlekey%3Dshowmsg_$redactionMask%26touid%3D$redactionMask%26pmid%3D0',
      );
      expectRedacted(
        'url%3Dhome.php%253Fmod%253Dspace%2526uid%253D1001%2526username%253DBob%2526do%253Dprofile',
        'url%3Dhome.php%253Fmod%253Dspace%2526uid%253D$redactionMask%2526username%253D$redactionMask%2526do%253Dprofile',
      );
      // The handle of a chat, and a thread read as one member's floors, in an url encoded twice.
      expectRedacted(
        'url%3Dhome.php%253Fmod%253Dspacecp%2526handlekey%253Dshowmsg_1001%2526pmid%253D0',
        'url%3Dhome.php%253Fmod%253Dspacecp%2526handlekey%253Dshowmsg_$redactionMask%2526pmid%253D0',
      );
      expectRedacted(
        'url%3Dforum.php%253Fmod%253Dviewthread%2526tid%253D5%2526authorid%253D1001',
        'url%3Dforum.php%253Fmod%253Dviewthread%2526tid%253D5%2526authorid%253D$redactionMask',
      );
      for (final (field, value) in [
        ('uid', '1001'),
        ('touid', '1001'),
        ('username', 'Bob'),
        ('username', '%E7%88%B1%E4%B8%BD%E4%B8%9D'),
        ('uids', '1001'),
        ('usernames', 'Alice%250ABob'),
        ('authorid', '1001'),
        ('noticeauthor', '1001'),
      ]) {
        expectRedacted('url=forum.php%3F$field%3D$value', 'url=forum.php%3F$field%3D$redactionMask');
        expectRedacted(
          'url=forum.php%3Fa%3D1%26$field%3D$value%26b%3D2',
          'url=forum.php%3Fa%3D1%26$field%3D$redactionMask%26b%3D2',
        );
      }
      // The other fields stay, and a name that only starts after an encoded `&` elsewhere in a word.
      for (final line in [
        'url=forum.php%3Fmod%3Dviewthread%26tid%3D5%26pid%3D6%26fid%3D2',
        'url=forum.php%3Fa%3D1%26hasUid%3Dtrue',
        // A field name only ends in `uid`: the name before the encoded `=` is not the field's.
        'notes%26myuidx%3D1001',
      ]) {
        expect(redactSensitive(line), line);
      }
    });

    test("the uid or name in the short address of a member's profile", () {
      expectRedacted(
        'GET https://www.example.com/space-uid-1001.html answered 503',
        'GET https://www.example.com/space-uid-$redactionMask.html answered 503',
      );
      expectRedacted(
        'open link: https://www.example.com/space-username-Bob.html?from=space',
        'open link: https://www.example.com/space-username-$redactionMask.html?from=space',
      );
      // A name in another script, url-encoded; a link inside an url-encoded url.
      expectRedacted(
        'https://www.example.com/space-username-%E7%88%B1%E4%B8%BD%E4%B8%9D.html',
        'https://www.example.com/space-username-$redactionMask.html',
      );
      expectRedacted(
        'url=https%3A%2F%2Fwww.example.com%2Fspace-uid-1001.html',
        'url=https%3A%2F%2Fwww.example.com%2Fspace-uid-$redactionMask.html',
      );
      expectRedacted(
        'url%3Dhttps%253A%252F%252Fwww.example.com%252Fspace-uid-1001.html',
        'url%3Dhttps%253A%252F%252Fwww.example.com%252Fspace-uid-$redactionMask.html',
      );
      for (final line in [
        'https://www.example.com/workspace-uid-1001.html',
        'https://www.example.com/space-uid-1001.htm',
        'https://www.example.com/thread-5-1-1.html',
      ]) {
        expect(redactSensitive(line), line);
      }
    });

    test('tid, pid, fid, the cookie prefix and prose about a uid as before', () {
      for (final line in [
        'tid=123&pid=123&fid=123',
        'Post(tid: 123, pid: 123, fid: 123)',
        '{"tid": 123, "pid": 123, "fid": 123}',
        'the uid of the account is not known yet, the guest page is shown',
      ]) {
        expect(redactSensitive(line), line);
      }
      expectRedacted('served to uid: 1000', 'served to uid: $redactionMask');
      expectRedacted(
        '{Ystv_2132_sid: S1d, Ystv_2132_uid: 1001, Ystv_2132_lastvisit: 1}',
        '{Ystv_2132_sid: $redactionMask, Ystv_2132_uid: $redactionMask, Ystv_2132_lastvisit: 1}',
      );
    });

    test('the encrypted author of the floor a reply quotes, and the quote', () {
      expectRedacted(
        [
          'reply form: formhash=XXXXXXXX',
          'noticeauthor=Code-9z8y',
          'noticetrimstr=%5Bquote%5DBob+said%5B%2Fquote%5D',
          'noticeauthormsg=Excerpt-1a2b',
          'reppid=7',
        ].join('&'),
        [
          'reply form: formhash=$redactionMask',
          'noticeauthor=$redactionMask',
          'noticetrimstr=$redactionMask',
          'noticeauthormsg=$redactionMask',
          'reppid=7',
        ].join('&'),
      );
      expectRedacted(
        '<input type="hidden" name="noticeauthor" value="Code-9z8y">',
        '<input type="hidden" name="noticeauthor" value="$redactionMask">',
      );
      expectRedacted(
        '{noticeAuthor: Code-9z8y, noticetrimstr: Bob said hello, noticeauthormsg: Excerpt-1a2b, reppid: 7}',
        '{noticeAuthor: $redactionMask, noticetrimstr: $redactionMask, noticeauthormsg: $redactionMask, reppid: 7}',
      );
      expectRedacted(
        '{"noticeauthor":"Code-9z8y","noticetrimstr":"[quote]Bob[/quote]","noticeauthormsg":"Excerpt-1a2b","reppid":7}',
        '{"noticeauthor":$redactionMask,"noticetrimstr":$redactionMask,"noticeauthormsg":$redactionMask,"reppid":7}',
      );
    });

    test('the flags and the prose about them stay', () {
      for (final line in [
        'failed to build personal message v2: hasPeerUid=true, hasPeerUsername=false, time=1',
        'warning when build UserBriefProfile: username or avatarUrl not found',
        'rate row skipped: hasUsername=true, hasUid=false',
        'failed to fetch reply to post parameters: handleKey=null, hasNoticeAuthor=true, error=null',
        'failed to fetch reply to post parameters: hasNoticeAuthorMsg=true, hasReplyUid=false, reppid=7, reppost=7',
        'search with args: keyword=x, hasAuthorUid=false, hasAuthorName=false, fid=2, filter=null, page=1',
        'failed to build chat state: hasTouid=false',
        'failed to build chat message: author not found',
        'GET https://www.example.com/uc_server/images/noavatar_middle.gif answered 404',
      ]) {
        expect(redactSensitive(line), line);
      }
    });

    test('the uid in the path of an avatar', () {
      expectRedacted(
        'https://www.example.com/data/avatar/000/00/10/01_avatar_middle.jpg image: status code: 404',
        'https://www.example.com/data/avatar/…_avatar_middle.jpg image: status code: 404',
      );
      expectRedacted(
        'src="./data/avatar/000/00/10/01_real_avatar_small.jpg"',
        'src="./data/avatar/…_real_avatar_small.jpg"',
      );
      expectRedacted(
        'url=https%3A%2F%2Fwww.example.com%2Fuc_server%2Fdata%2Favatar%2F000%2F00%2F10%2F01_avatar_big.jpg',
        'url=https%3A%2F%2Fwww.example.com%2Fuc_server%2Fdata%2Favatar%2F…_avatar_big.jpg',
      );
    });

    test('the parameters of a statement SQLite refused, over their lines; a stack trace or the next entry stays', () {
      const error =
          'SqliteException(1811): while executing statement, refused, constraint failed (code 1811)\n'
          '  Causing statement: INSERT INTO draft (uid, peer, text) VALUES (?, ?, ?), parameters: 1001, Bob, '
          'Draft-1a2b\nDraft-3c4d';
      const redacted =
          'SqliteException(1811): while executing statement, refused, constraint failed (code 1811)\n'
          '  Causing statement: INSERT INTO draft (uid, peer, text) VALUES (?, ?, ?), parameters: $redactionMask';
      expectRedacted(error, redacted);
      expectRedacted('$error\n', '$redacted\n');
      for (final after in [
        'StackTrace: #0      main (file:///draft_test.dart:1:1)',
        '#0      main (package:tsdm_client/main.dart:1:1)\n#1      run (dart:async/zone.dart:2:2)',
        '[debug] | 12:00:00 000ms | next entry',
      ]) {
        expectRedacted('$error\n$after', '$redacted\n$after');
        expectRedacted('$error\r\n$after', '$redacted\r\n$after');
      }
      // A line of the member's text that only begins like a frame does not end them.
      expectRedacted('$error\n#1 is mine\nDraft-5e6f', redacted);
      // Without parameters, or with none, nothing to redact.
      for (final line in [
        'SqliteException(1): while preparing statement, no such table: draft\n  Causing statement: SELECT * FROM draft',
        'SqliteException(19): constraint failed\n  Causing statement (at position 7): DELETE FROM draft, parameters: ',
      ]) {
        expectRedacted(line, line);
      }
      // A statement without parameters is not given those of a later entry.
      expectRedacted(
        '[error] | 1 | Causing statement: SELECT 1\n[error] | 2 | Causing statement: SELECT ?, parameters: Bob',
        '[error] | 1 | Causing statement: SELECT 1\n[error] | 2 | Causing statement: SELECT ?, parameters: $redactionMask',
      );
    });
  });

  group('a redaction that fails', () {
    setUp(() => addTearDown(() => redactionFaultForTest = null));

    test('withholds the whole text, its length said; never throws', () {
      // An overflow of the regexp engine's stack (what an AOT build throws on some long texts), other failures.
      for (final (name, throwIt) in <(String, void Function())>[
        ('stack overflow', () => throw const StackOverflowError()),
        ('range error', () => throw RangeError('index')),
        ('format exception', () => throw const FormatException('pattern')),
      ]) {
        redactionFaultForTest = (text) {
          if (text.contains('Fault-1a2b')) {
            throwIt();
          }
        };
        const text = 'sent password=Secret-1a2b Fault-1a2b';
        const withheld = '<withheld: ${text.length} characters, redaction failed>';
        expect(redactSensitive(text), withheld, reason: name);
        expect(redactLogText(text), withheld, reason: name);
        expect(redactLogText(text, maskEmail: false, ip: IpRedaction.keep), withheld, reason: name);
        expect(redactUserText(text), withheld, reason: name);
        expect(containsSensitive(text), isTrue, reason: name);
        // Other texts are redacted as before, the marker left as it is.
        expect(redactSensitive('sent password=Secret-3c4d'), 'sent password=$redactionMask');
        expect(redactSensitive(withheld), withheld);
      }
    });
  });

  group('RedactingTalker', () {
    late RedactingTalker talker;

    setUp(() => talker = RedactingTalker(settings: TalkerSettings(useConsoleLogs: false)));

    test('messages are redacted before they reach the history', () {
      talker
        ..debug('build cookie: {Ystv_2132_auth: abc123}')
        ..info('POST forum.php formhash=YYYYYYYY message=hello')
        ..error('Cookie: a=b', Exception('Cookie: c=d'))
        ..log('token=xyz', logLevel: LogLevel.warning);
      final texts = talker.history.map((e) => e.generateTextMessage()).join('\n');
      expect(texts, isNot(contains('abc123')));
      expect(texts, isNot(contains('YYYYYYYY')));
      expect(texts, isNot(contains('hello')));
      expect(texts, isNot(contains('a=b')));
      expect(texts, isNot(contains('c=d')));
      expect(texts, isNot(contains('xyz')));
      expect(texts, contains('<redacted>'));
    });

    test('handled exceptions keep their type name, lose the secret', () {
      talker.handle(
        const FormatException('bad formhash=YYYYYYYY'),
        StackTrace.current,
        'while posting message=zz9secret',
      );
      final data = talker.history.single;
      final text = data.generateTextMessage();
      expect(text, isNot(contains('YYYYYYYY')));
      expect(text, isNot(contains('zz9secret')));
      expect(text, contains('FormatException'));
      expect(data.exception, isA<RedactedException>());

      talker.handle(const FormatException('nothing secret'));
      expect(talker.history.last.exception, isA<FormatException>(), reason: 'clean exceptions are passed through');
    });
  });
}
