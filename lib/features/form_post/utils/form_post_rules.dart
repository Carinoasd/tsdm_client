/// The rules of the forms plugin the app applies before the forum does: which fields the conditions hide, the checks
/// of a field, the fields a form posts. Ported from the plugin's `formpost_core::cond()`, `validate_fields()` and
/// `clean_str()` (lib/core.php); the forum's preview has the last word.
library;

import 'package:tsdm_client/features/form_post/models/form_post.dart';

/// The characters PHP's `trim()` takes off: space, tab, line feed, carriage return, NUL and vertical tab. Not the
/// other white space Dart's [String.trim] takes (a full-width space, a no-break space), which the forum keeps.
const _phpTrimChars = ' \t\n\r\u0000\u000b';

/// [text] trimmed as PHP's `trim()` trims it.
String phpTrim(String text) {
  var start = 0;
  var end = text.length;
  while (start < end && _phpTrimChars.contains(text[start])) {
    start++;
  }
  while (end > start && _phpTrimChars.contains(text[end - 1])) {
    end--;
  }
  return text.substring(start, end);
}

final _controlRe = RegExp('[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]');

/// A value as the plugin cleans it before checking it (`clean_str`): line breaks as `\n`, control characters taken
/// out, one line unless [multiline], trimmed.
String formPostClean(String value, {required bool multiline}) {
  var s = value.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceAll(_controlRe, '');
  if (!multiline) {
    s = s.replaceAll('\n', ' ');
  }
  return phpTrim(s);
}

/// A value as a text (`value_str`): the choices of a list joined with `、` (empty ones left out), line breaks as `\n`.
String formPostValueStr(Object? value) {
  if (value is List) {
    return value.map((e) => '$e').where((e) => phpTrim(e).isNotEmpty).join('、');
  }
  if (value == null || value == false) {
    return '';
  }
  if (value == true) {
    return '1';
  }
  return '$value'.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
}

/// The white space of the plugin's patterns with the `u` flag (`\s` of PCRE2 with Unicode properties, as PHP sets
/// them): not U+FEFF, which `\s` of Dart takes; U+0085 and U+180E, which it does not.
const _phpSpace = r'[\t\n\v\f\r \u0085\u00a0\u1680\u180e\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]';

final _condKeyRe = RegExp('^(!?)$_phpSpace*([a-z_][a-z0-9_]*)\$', unicode: true);
final _condCmpRe = RegExp('^([a-z_][a-z0-9_]*)$_phpSpace*(!=|=)$_phpSpace*(.*)\$', unicode: true, dotAll: true);

/// Whether the condition [expr] holds for the values [vars] (`formpost_core::cond()`):
///
/// * `key`: the value is not empty; `!key`: it is;
/// * `key=value`, `key!=value`: the value is (not) the text, which may be quoted (`"…"`, `'…'`); for a list (a
///   checkbox) whether the choice is (not) among those checked;
/// * `_fid=1,2`: the forum is (not) one of these.
///
/// Anything else is false.
bool formPostCond(String expr, Map<String, Object?> vars) {
  final e = phpTrim(expr);
  final key = _condKeyRe.firstMatch(e);
  if (key != null) {
    final v = vars[key.group(2)!] ?? '';
    final empty = v is List ? formPostValueStr(v).isEmpty : phpTrim(formPostValueStr(v)).isEmpty;
    return key.group(1) == '!' ? empty : !empty;
  }
  final cmp = _condCmpRe.firstMatch(e);
  if (cmp == null) {
    return false;
  }
  var want = phpTrim(cmp.group(3)!);
  if (want.length >= 2 && (want[0] == '"' || want[0] == "'") && want[want.length - 1] == want[0]) {
    want = want.substring(1, want.length - 1);
  }
  final name = cmp.group(1)!;
  final v = vars[name] ?? '';
  final bool hit;
  if (name == '_fid') {
    hit = want.split(',').map(phpTrim).contains(phpTrim(formPostValueStr(v)));
  } else if (v is List) {
    hit = v.map((x) => '$x').contains(want);
  } else {
    hit = phpTrim(formPostValueStr(v)) == want;
  }
  return cmp.group(2) == '=' ? hit : !hit;
}

/// The value of [field] as the plugin reads it from [raw] (`validate_fields`): the cleaned, distinct, non-empty
/// choices of a checkbox; the cleaned text of any other field.
Object formPostCleanValue(FormPostField field, Object? raw) {
  if (field.isList) {
    final items = raw is List ? raw : (raw == null || raw == '' ? const <Object?>[] : [raw]);
    final out = <String>[];
    for (final x in items) {
      if (x is String || x is num) {
        final c = formPostClean('$x', multiline: false);
        if (c.isNotEmpty && !out.contains(c)) {
          out.add(c);
        }
      }
    }
    return out;
  }
  return formPostClean(raw is String || raw is num ? '$raw' : '', multiline: field.isMultiline);
}

/// The keys of the fields of [fields] the conditions hide for the [values] the member gave in forum [fid]
/// (`validate_fields`): computed again and again until nothing changes, a hidden field counting as empty for the
/// conditions of the others (one hidden hides those that depend on it). Headings are no values.
Set<String> formPostHidden(List<FormPostField> fields, Map<String, Object?> values, {required int fid}) {
  final inputs = [
    for (final f in fields)
      if (f.isInput) f,
  ];
  final clean = {for (final f in inputs) f.key: formPostCleanValue(f, values[f.key])};
  final visible = {for (final f in inputs) f.key: true};
  for (var round = 0; round <= inputs.length; round++) {
    final cur = <String, Object?>{'_fid': '$fid'};
    for (final f in inputs) {
      final v = clean[f.key]!;
      cur[f.key] = visible[f.key]! ? v : (v is List ? const <String>[] : '');
    }
    var changed = false;
    for (final f in inputs) {
      final vis = f.showif.isEmpty || formPostCond(f.showif, cur);
      if (vis != visible[f.key]) {
        visible[f.key] = vis;
        changed = true;
      }
    }
    if (!changed) {
      break;
    }
  }
  return {
    for (final MapEntry(:key, :value) in visible.entries)
      if (!value) key,
  };
}

/// What is wrong with a field before the form is sent.
enum FormPostIssueKind {
  /// A required field is empty.
  required,

  /// The value is none of the choices.
  choice,

  /// Not a web address (`http://` or `https://`).
  url,

  /// Not a number.
  number,

  /// Longer than the forum takes.
  tooLong,
}

/// A problem of a field found before the form is sent ([formPostIssues]).
final class FormPostIssue {
  /// Constructor.
  const FormPostIssue(this.key, this.kind, {this.max = 0, this.length = 0});

  /// The field.
  final String key;

  /// What is wrong.
  final FormPostIssueKind kind;

  /// The limit of [FormPostIssueKind.tooLong].
  final int max;

  /// The length of [FormPostIssueKind.tooLong].
  final int length;
}

// Without the `u` flag in the plugin: `\s` is ASCII white space alone.
final _urlRe = RegExp(r'''^https?://[^\t\n\v\f\r <>"']+$''', caseSensitive: false);
final _numberRe = RegExp(r'^-?\d+(\.\d+)?$');

/// The problems of the fields of [template] the conditions show ([hidden] left out) with [values], checked as the
/// plugin checks them (`validate_fields`) as far as the app knows: required fields, choices, web addresses, numbers,
/// lengths (in characters, as `mb_strlen`). Not the plugin's own rules (drives, the cover address, the title): the
/// preview tells those. In the order of the fields.
List<FormPostIssue> formPostIssues(FormPostTemplate template, Map<String, Object?> values, Set<String> hidden) {
  final issues = <FormPostIssue>[];
  for (final f in template.fields) {
    if (!f.isInput || hidden.contains(f.key)) {
      continue;
    }
    final v = formPostCleanValue(f, values[f.key]);
    final empty = v is List ? v.isEmpty : v == '';
    if (empty) {
      if (f.required) {
        issues.add(FormPostIssue(f.key, FormPostIssueKind.required));
      }
      continue;
    }
    final choices = f.options.map((o) => o.value).toSet();
    final kind = switch (f.type) {
      FormPostFieldType.select || FormPostFieldType.radio => choices.contains(v) ? null : FormPostIssueKind.choice,
      FormPostFieldType.checkbox => (v as List).every(choices.contains) ? null : FormPostIssueKind.choice,
      FormPostFieldType.url => _urlRe.hasMatch(v as String) ? null : FormPostIssueKind.url,
      FormPostFieldType.number => _numberRe.hasMatch(v as String) ? null : FormPostIssueKind.number,
      FormPostFieldType.heading || FormPostFieldType.text || FormPostFieldType.textarea => null,
    };
    if (kind != null) {
      issues.add(FormPostIssue(f.key, kind));
    }
    if (v is String && f.type != FormPostFieldType.number && f.maxLength > 0) {
      final length = v.runes.length;
      if (length > f.maxLength) {
        issues.add(FormPostIssue(f.key, FormPostIssueKind.tooLong, max: f.maxLength, length: length));
      }
    }
  }
  return issues;
}

/// The fields of the values of [template] a form posts (`fp[key]`), the hidden ones ([hidden]) left out: each choice
/// of a checkbox by its index (`fp[key][0]`, `fp[key][1]`: the list PHP reads from `fp[key][]`, which a form posted as
/// a map cannot carry twice), any other field as typed.
List<(String, String)> formPostValueFields(FormPostTemplate template, Map<String, Object?> values, Set<String> hidden) {
  final out = <(String, String)>[];
  for (final f in template.fields) {
    if (!f.isInput || hidden.contains(f.key)) {
      continue;
    }
    final v = values[f.key];
    if (f.isList) {
      final list = v is List ? v.map((e) => '$e').toList() : const <String>[];
      for (final (i, x) in list.indexed) {
        out.add(('fp[${f.key}][$i]', x));
      }
    } else {
      out.add(('fp[${f.key}]', v is String ? v : (v == null ? '' : '$v')));
    }
  }
  return out;
}

final _attachRe = RegExp(r'\[attach(?:img)?\](\d+)\[/attach(?:img)?\]', caseSensitive: false);

/// The attachments of [aids] the post [message] shows (`[attachimg]aid[/attachimg]`, `[attach]aid[/attach]`), as the
/// website's form binds them (`attachnew[aid][description]`); in the order of [aids], each once.
List<int> formPostAttachmentsIn(String message, Iterable<int> aids) {
  final shown = {for (final m in _attachRe.allMatches(message)) int.parse(m.group(1)!)};
  final out = <int>[];
  for (final aid in aids) {
    if (shown.contains(aid) && !out.contains(aid)) {
      out.add(aid);
    }
  }
  return out;
}

/// The texts the forum refuses a new thread with when the forms plugin requires its form and the post came from the
/// forum's own editor (a plugin before 2.9.0, which the app cannot write in): Simplified, Traditional and English.
const formPostRequiredTexts = ['本版发帖请使用表单', '本版發帖請使用表單', 'Please use the form to post in this forum'];

/// Whether the forum's refusal [text] says the forum requires its form ([formPostRequiredTexts]).
bool isFormPostRequiredRefusal(String? text) =>
    text != null && formPostRequiredTexts.any((e) => text.toLowerCase().contains(e.toLowerCase()));

final _titleBookRe = RegExp('《$_phpSpace*([^《》]+?)$_phpSpace*》', unicode: true);
final _titleAuthorRe = RegExp('^$_phpSpace*[\\[【［]$_phpSpace*([^\\]】］\\[【［]+?)$_phpSpace*[\\]】］]', unicode: true);

/// The tags the forum takes from a title written `《book》[author]…` (`formpost_booktag::title_parse()`): the book and
/// its author, empty when the title has none. The plugin also leaves out a book starting with a word of a kind
/// (`小说`, `动画`…); that is not checked here, the forum's refusal tells it.
(String, String) formPostTitleTags(String subject) {
  final book = _titleBookRe.firstMatch(subject);
  if (book == null) {
    return ('', '');
  }
  final author = _titleAuthorRe.firstMatch(subject.substring(book.end));
  return (book.group(1)!, author?.group(1) ?? '');
}

/// The words of the forms plugin's note on a thread sent again within minutes (`dup_guard`, plugin 2.5.1; Simplified and
/// Traditional Chinese, English of `lang_en.php`): it was not posted again, the note goes to the thread posted before.
const formPostResentTexts = ['已经发表过相同的主题', '已經發表過相同的主題', 'You just posted the same thread'];

/// Whether the forum's note [text] is the forms plugin's on a thread sent again ([formPostResentTexts]); not its note on
/// the same thread still being posted (`相同的主题正在发表中`), which goes to the forum and is no thread.
bool isFormPostResentNote(String? text) =>
    text != null && formPostResentTexts.any((e) => text.toLowerCase().contains(e.toLowerCase()));
