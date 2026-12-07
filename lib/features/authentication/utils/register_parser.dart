import 'package:fpdart/fpdart.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/authentication/repository/models/register_form.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:universal_html/html.dart' as uh;
import 'package:universal_html/parsing.dart';

/// Parsers of the forum's sign up page (`member.php?mod=<regname>`, template `member/register`) and of its answer.
///
/// The page is read as it is: the account fields carry random names the site set (`reginput`, printed as the `id`
/// with an empty `name` the page's script copies the id into), and the rest depends on the site's settings (invite
/// code, a message for the manual check, profile fields, the rules, a captcha, a question).
abstract final class RegisterParser {
  /// `updateseccode('<id>', '<template>', '<module>')`, printed where the captcha goes.
  static final _secCodeRe = RegExp(
    r"updateseccode\('(?<hash>\w+)'(?:\s*,\s*'(?:[^'\\]|\\.)*'\s*,\s*'(?<module>[\w:]+)')?",
  );

  /// `updatesecqaa('<id>', …)`, printed where the question goes.
  static final _secQaaRe = RegExp(r"updatesecqaa\('(?<hash>\w+)'");

  /// The answer of the forum to a form sent with `inajax=1`, whatever `handlekey` the form carries:
  ///
  /// * accepted: `succeedhandle_<key>('URL', 'MESSAGE', {'username':'NAME','usergroup':'GROUP','uid':'UID'})`
  /// * refused: `errorhandle_<key>('MESSAGE', {})`
  static final _succeedRe = RegExp(
    r"succeedhandle_\w*\('(?:[^'\\]|\\.)*',\s*'(?<message>(?:[^'\\]|\\.)*)',\s*(?<values>\{.*?\})\);",
    dotAll: true,
  );
  static final _errorRe = RegExp(r"errorhandle_\w*\('(?<message>(?:[^'\\]|\\.)*)'", dotAll: true);
  static final _valueRe = RegExp(r"'(?<key>\w+)':'(?<value>(?:[^'\\]|\\.)*)'");

  /// Parse the sign up page [html].
  ///
  /// Left when the page has no form: [RegisterUnavailableException] with the forum's message (sign up closed, an
  /// invite needed, this address not allowed) or [RegisterFormNotFoundException] when the page is something else.
  static Either<AppException, RegisterForm> parseForm(String html) {
    final document = parseHtmlDocument(html);
    final form = document.querySelector('form#registerform');
    if (form == null) {
      final message = _plain(
        document.querySelector('#messagetext p')?.innerHtml ?? document.querySelector('.alert_error p')?.innerHtml,
      );
      return left(message.isEmpty ? RegisterFormNotFoundException() : RegisterUnavailableException(message));
    }

    final hidden = <String, String>{};
    for (final input in form.querySelectorAll('input[type="hidden"]')) {
      final name = input.attributes['name'] ?? '';
      if (name.isNotEmpty) {
        hidden[name] = input.attributes['value'] ?? '';
      }
    }

    var unsupported = false;
    final fields = <RegisterField>[];
    for (final row in form.querySelectorAll('div.rfm')) {
      final head = row.querySelector('th');
      final required = head?.querySelector('.rq') != null;
      final label = _label(head);
      final hint = _plain(row.querySelector('.p_tip')?.innerHtml);
      final controls = row
          .querySelectorAll('input, select, textarea')
          .where((e) => (e.attributes['type'] ?? '').toLowerCase() != 'hidden')
          .toList();
      // A region picker loads its next level from the forum on every choice.
      final stepped = row.innerHtml?.contains('showdistrict(') ?? false;
      final radios = <String, List<uh.Element>>{};
      for (final control in controls) {
        final type = (control.attributes['type'] ?? '').toLowerCase();
        final name = _name(control);
        // The rules checkbox sits beside the submit button, read below.
        if (name == 'agreebbrule' || type == 'submit' || type == 'button') {
          continue;
        }
        final needed = required || control.attributes.containsKey('required');
        if (name.isEmpty || stepped || type == 'file' || type == 'checkbox') {
          unsupported = unsupported || needed;
          continue;
        }
        if (type == 'radio') {
          radios.putIfAbsent(name, () => []).add(control);
          continue;
        }
        final tag = control.tagName.toLowerCase();
        fields.add(
          RegisterField(
            name: name,
            label: label,
            kind: switch (tag) {
              'select' => RegisterFieldKind.select,
              'textarea' => RegisterFieldKind.textarea,
              // An input of any other type (email, tel, a date…) is typed as text.
              _ => type == 'password' ? RegisterFieldKind.password : RegisterFieldKind.text,
            },
            required: needed,
            hint: hint,
            value: switch (tag) {
              'select' =>
                control.querySelector('option[selected]')?.attributes['value'] ??
                    control.querySelector('option')?.attributes['value'] ??
                    '',
              'textarea' => control.text ?? '',
              _ => control.attributes['value'] ?? '',
            },
            maxLength: control.attributes['maxlength']?.parseToInt(),
            options: tag == 'select'
                ? [
                    for (final o in control.querySelectorAll('option'))
                      (value: o.attributes['value'] ?? (o.text ?? '').trim(), label: (o.text ?? '').trim()),
                  ]
                : const [],
          ),
        );
      }
      for (final MapEntry(key: name, value: group) in radios.entries) {
        fields.add(
          RegisterField(
            name: name,
            label: label,
            kind: RegisterFieldKind.select,
            required: required,
            hint: hint,
            value:
                group.where((e) => e.attributes.containsKey('checked')).firstOrNull?.attributes['value'] ??
                (required ? '' : group.first.attributes['value'] ?? ''),
            options: [
              for (final r in group) (value: r.attributes['value'] ?? '', label: _radioLabel(row, r)),
            ],
          ),
        );
      }
    }

    final secCode = _secCodeRe.firstMatch(html);
    final rules = form.querySelector('input#agreebbrule');
    return right(
      RegisterForm(
        action: form.attributes['action'] ?? 'member.php?mod=register',
        hidden: hidden,
        fields: fields,
        secCodeHash: secCode?.namedGroup('hash'),
        secCodeModule: secCode?.namedGroup('module') ?? 'member::register',
        secQaaHash: _secQaaRe.firstMatch(html)?.namedGroup('hash'),
        rulesValue: rules?.attributes['value'],
        rulesText: rules == null ? '' : _plain(document.querySelector('#layer_bbrule .c')?.innerHtml),
        unsupported: unsupported,
      ),
    );
  }

  /// Parse the answer [data] of a sign up sent with `inajax=1`.
  ///
  /// Left is [RegisterRejectedException] with the forum's message when it refused, or
  /// [RegisterMessageNotFoundException] when the answer is not one of the two shapes.
  static Either<AppException, RegisterResult> parseResult(String data) {
    final succeed = _succeedRe.firstMatch(data);
    if (succeed == null) {
      final message = _errorRe.firstMatch(data)?.namedGroup('message');
      if (message == null) {
        return left(RegisterMessageNotFoundException());
      }
      return left(RegisterRejectedException(_plain(_unescape(message))));
    }
    final values = <String, String>{
      for (final m in _valueRe.allMatches(succeed.namedGroup('values')!))
        m.namedGroup('key')!: _unescape(m.namedGroup('value')!),
    };
    final message = _plain(_unescape(succeed.namedGroup('message')!));
    final uid = values['uid']?.parseToInt();
    final username = values['username'];
    if (uid == null || uid <= 0 || username == null || username.isEmpty) {
      // Accepted, no account in the answer: the step that only sends the email with the sign up address.
      return right(RegisterPending(message));
    }
    return right(RegisterLoggedIn(UserLoginInfo(username: username, uid: uid), message));
  }

  /// The question of the form, from the answer [data] of `misc.php?mod=secqaa&action=update&inajax=1`; empty when
  /// there is none in it.
  static String parseQuestion(String data) {
    final start = data.indexOf('<![CDATA[');
    final end = data.lastIndexOf(']]>');
    return _plain(start >= 0 && end > start ? data.substring(start + 9, end) : data);
  }

  /// Name a control is posted with: its `name`, else its `id` (the page's script copies it into an empty name).
  static String _name(uh.Element control) {
    final name = control.attributes['name'] ?? '';
    return name.isNotEmpty ? name : control.attributes['id'] ?? '';
  }

  static String _label(uh.Element? head) {
    final text = _plain(head?.querySelector('label')?.innerHtml ?? head?.innerHtml);
    return text.replaceFirst(RegExp(r'^\*\s*'), '').replaceFirst(RegExp(r'\s*[:\uFF1A]\s*$'), '');
  }

  /// Text of the radio button [radio] in [row]: its `<label for>`, else the label wrapping it.
  static String _radioLabel(uh.Element row, uh.Element radio) {
    final id = radio.attributes['id'] ?? '';
    final byId = id.isEmpty ? null : row.querySelector('label[for="$id"]');
    final label = byId ?? (radio.parent?.tagName.toLowerCase() == 'label' ? radio.parent : null);
    final text = _plain(label?.innerHtml);
    return text.isEmpty ? radio.attributes['value'] ?? '' : text;
  }

  /// The JavaScript string [s] of the forum's answer (`\'`, `\"`, `\\`) as text.
  static String _unescape(String s) => s.replaceAllMapped(RegExp(r'\\(.)', dotAll: true), (m) => m.group(1)!);

  /// [html] as plain text: line breaks kept, tags and scripts dropped, entities decoded.
  static String _plain(String? html) {
    if (html == null || html.isEmpty) {
      return '';
    }
    final cut = html
        .replaceAll(RegExp(r'<(script|style)\b.*?</\1>', caseSensitive: false, dotAll: true), '')
        .replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</li>', caseSensitive: false), '\n');
    final text = parseHtmlDocument('<body>$cut</body>').body?.text ?? '';
    return text
        .split('\n')
        .map((l) => l.replaceAll(RegExp(r'[ \t ]+'), ' ').trim())
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }
}
