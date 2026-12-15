import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/utils/form_post_rules.dart';

/// What the member filled in the form of the forms plugin for a new thread ([FormPostDefinition]): the template, the
/// values of its fields, the price, the tags of the thread, what reading a product page gave; and whether the member
/// writes with the forum's editor instead ([bypass]).
///
/// Values are a [String] per field (a multi-address field: its addresses a line each, which its boxes show:
/// [lineControllers]), a `List<String>` for a checkbox. A field's text is in its [textController].
final class FormPostController extends ChangeNotifier {
  /// Constructor: the first template chosen; [en] when the app shows English (the template's English texts, and the
  /// forum answers in English).
  FormPostController(this.definition, {required this.fid, required bool en}) : _appEn = en {
    if (definition.templates.isNotEmpty) {
      _select(definition.templates.first);
    }
    final tag = definition.bookTag;
    if (tag != null) {
      bookTag1.text = tag.value1;
      bookTag2.text = tag.value2;
    }
    // An edit clears the error shown on what was edited.
    bookTag1.addListener(() => _edited(tag?.name1));
    bookTag2.addListener(() => _edited(tag?.name2));
    price.addListener(() => _edited('_price'));
  }

  /// [key] was edited: its error goes, the listeners are told.
  void _edited(String? key) {
    if (key != null) _errors.remove(key);
    notifyListeners();
  }

  /// The form.
  final FormPostDefinition definition;

  /// The forum.
  final int fid;

  final bool _appEn;

  FormPostTemplate? _template;

  /// The template chosen, null in a forum with the tags alone.
  FormPostTemplate? get template => _template;

  final _values = <String, Object>{};
  final _texts = <String, TextEditingController>{};
  final _lines = <String, List<TextEditingController>>{};
  final _retired = <TextEditingController>[];

  /// The keys of the widgets of the fields, to scroll to one with an error: a field key, `_price`, the names of the
  /// tags.
  final fieldKeys = <String, GlobalKey>{};

  /// The price ([FormPostPriceMode.member]).
  final price = TextEditingController();

  /// The tags of the thread ([FormPostDefinition.bookTag]).
  final bookTag1 = TextEditingController();

  /// See [bookTag1].
  final bookTag2 = TextEditingController();

  /// The errors to show, by field key (`_price` the price, a tag's name, empty for the form as a whole).
  Map<String, String> get errors => Map.unmodifiable(_errors);
  final _errors = <String, String>{};

  /// The signed product key and data the product reader gave (`fp_src`, `fp_meta`), empty for none.
  String srcToken = '';

  /// See [srcToken].
  String metaToken = '';

  /// The covers the product reader saved as the member's attachments.
  final coverAids = <int>{};

  bool _bypass = false;

  /// The member writes with the forum's editor instead of the form ([canBypass]).
  bool get bypass => _bypass;

  set bypass(bool value) {
    if (value == _bypass || (value && !canBypass)) {
      return;
    }
    _bypass = value;
    notifyListeners();
  }

  /// Whether the member may write with the forum's editor: the template allows it, the member moderates the forum, or
  /// the forum does not require the form.
  bool get canBypass => (_template?.allowEditor ?? false) || definition.modBypass || !definition.guard;

  /// Whether the form is written (a template and not [bypass]).
  bool get usesForm => _template != null && !_bypass;

  bool _fetching = false;

  /// Whether a product page is being read (`FormPostView`): its answer changes the form, so nothing is sent meanwhile
  /// (the thread would not be the one the preview showed) and no other template is chosen (the answer would be lost).
  bool get fetching => _fetching;

  set fetching(bool value) {
    if (value == _fetching || _disposed) {
      return;
    }
    _fetching = value;
    notifyListeners();
  }

  bool _disposed = false;

  /// What the form sends besides its post ([submitFields]): the forum makes the thread of these (its title, its post,
  /// its price), so a thread sent after its preview is the one previewed only while this stays the same.
  String get sending => jsonEncode(submitFields(message: ''));

  /// Whether the app shows English.
  bool get appEnglish => _appEn;

  /// Whether the template's English texts are shown and the forum is asked to answer in English.
  bool get en => _appEn && (_template?.en ?? false);

  /// Whether the member sets the price, and may (the group sells).
  bool get asksPrice => _template?.priceMode == FormPostPriceMode.member && definition.price.max > 0;

  /// The controller of the text of [field] (text, textarea, url, number): its value, the template's default in a new
  /// form, as the website fills its fields in (the forum takes what is sent, an empty field is no default to it).
  TextEditingController textController(FormPostField field) => _texts.putIfAbsent(field.key, () {
    final c = TextEditingController(text: formPostValueStr(valueOf(field)));
    c.addListener(() {
      // A controller of a template no longer chosen ([_select]) is still on screen until the next frame: its text is no
      // value of the form now.
      if (!identical(_texts[field.key], c)) return;
      // The caret moved alone (a tap into the field): the value as it was, the default of a field not written in.
      if (formPostValueStr(valueOf(field)) != c.text) {
        _values[field.key] = c.text;
        _edited(field.key);
      }
    });
    return c;
  });

  /// The value of [field].
  Object valueOf(FormPostField field) => _values[field.key] ?? field.initialValue();

  /// Set the value of [field] (a choice, the choices of a checkbox, a text; the addresses of a multi-address field a
  /// line each, at most as many as it has boxes, which then show them: [lineControllers]).
  void setValue(FormPostField field, Object value) {
    final Object v;
    if (field.isMulti) {
      final want = field.boxesOf(formPostValueStr(value));
      v = want.join('\n');
      // Taken out while they change: their listeners write nothing midway ([_lineController]).
      if (_lines.remove(field.key) case final boxes?) {
        if (_joined(boxes) != v) {
          // In place, box by box: a box the member is in stays the same box.
          for (final (i, text) in want.indexed) {
            if (i >= boxes.length) {
              boxes.add(_lineController(field, text));
            } else if (boxes[i].text.trim() != text) {
              boxes[i].text = text;
            }
          }
          for (var i = boxes.length - 1; i >= want.length; i--) {
            // An empty box the member added stays; the first box is emptied, never removed.
            if (boxes[i].text.trim().isEmpty) continue;
            if (i == 0) {
              boxes[i].clear();
            } else {
              // On screen until the next frame.
              _retired.add(boxes.removeAt(i));
            }
          }
        }
        _lines[field.key] = boxes;
      }
    } else {
      v = field.isList ? [if (value is List) ...value.map((e) => '$e')] : (value is String ? value : '$value');
    }
    _values[field.key] = v;
    if (!field.isList && field.type != FormPostFieldType.select && field.type != FormPostFieldType.radio) {
      final c = _texts[field.key];
      if (c != null && c.text != v) {
        c.text = v as String;
      }
    }
    _errors.remove(field.key);
    _openMoreWithValues();
    notifyListeners();
  }

  /// The boxes of the multi-address field [field] ([FormPostField.isMulti]), a controller each, as the website's (fp.js
  /// `multiControl`): made from its value the first time (its lines, one empty box for none), then kept while the
  /// member adds, fills and removes boxes, an empty one too; [setValue] writes a value given from elsewhere (a product
  /// read, a group moved up) into them box by box.
  List<TextEditingController> lineControllers(FormPostField field) => _lines.putIfAbsent(field.key, () {
    final boxes = field.boxesOf(formPostValueStr(valueOf(field)));
    return [
      for (final text in boxes.isEmpty ? const [''] : boxes) _lineController(field, text),
    ];
  });

  TextEditingController _lineController(FormPostField field, String text) {
    final c = TextEditingController(text: text);
    c.addListener(() {
      final lines = _lines[field.key];
      // A box removed, or one of a template no longer chosen, is on screen until the next frame; the boxes [setValue]
      // or [splitLine] change are out of [_lines] meanwhile.
      if (lines != null && lines.contains(c)) _writeLines(field, lines);
    });
    return c;
  }

  /// What the boxes [lines] hold as the website's hidden field holds it: trimmed, a line each, the empty ones left out.
  /// Split at line breaks too: a box holds those of a paste until [splitLine] gives the lines boxes of their own.
  static String _joined(List<TextEditingController> lines) =>
      FormPostField.linesOf(lines.map((c) => c.text).join('\n')).join('\n');

  /// Write what the boxes [lines] of [field] hold as its value when it differs from the value as the boxes show it
  /// ([FormPostField.boxesOf]: a draft's value stays as it was until a box changes), false when it does not: the caret
  /// moving, or an empty box added or removed, changes no value and leaves the error shown.
  bool _writeLines(FormPostField field, List<TextEditingController> lines) {
    final joined = _joined(lines);
    if (joined == field.boxesOf(formPostValueStr(valueOf(field))).join('\n')) return false;
    _values[field.key] = joined;
    _edited(field.key);
    return true;
  }

  /// Add an empty box to the multi-address field [field] (the website's add button) and return it; null when the
  /// field has its [FormPostField.multi] boxes already.
  TextEditingController? addLine(FormPostField field) {
    final lines = lineControllers(field);
    if (lines.length >= field.multi) return null;
    final c = _lineController(field, '');
    lines.add(c);
    notifyListeners();
    return c;
  }

  /// Remove box [index] of [field] (the website's remove button; the first box has none): the boxes after it move up.
  void removeLine(FormPostField field, int index) {
    final lines = lineControllers(field);
    if (index < 1 || index >= lines.length) return;
    // On screen until the next frame.
    _retired.add(lines.removeAt(index));
    if (!_writeLines(field, lines)) notifyListeners();
  }

  /// Give each line of the box [box] of [field] a box of its own (several addresses pasted at once): the first stays,
  /// the others go into new boxes after it while the field takes more; those left stay in the last one, a space
  /// between, where the check reports them (none dropped unseen). The last box written, null when [box] has no line
  /// break.
  TextEditingController? splitLine(FormPostField field, TextEditingController box) {
    final lines = _lines[field.key];
    if (lines == null || !lines.contains(box) || !(box.text.contains('\n') || box.text.contains('\r'))) return null;
    final parts = FormPostField.linesOf(box.text);
    final own = parts.take(1 + field.multi - lines.length).toList();
    if (parts.length > own.length) own[own.length - 1] = parts.skip(own.length - 1).join(' ');
    // Taken out while they change: their listeners write nothing midway ([_lineController]).
    _lines.remove(field.key);
    box.text = own.firstOrNull ?? '';
    var at = lines.indexOf(box);
    var last = box;
    for (final text in own.skip(1)) {
      last = _lineController(field, text);
      lines.insert(++at, last);
    }
    _lines[field.key] = lines;
    if (!_writeLines(field, lines)) notifyListeners();
    return last;
  }

  FormPostMoreGroups? _more;
  final _moreOpen = <int>{};

  /// The groups of fields of the template shown one by one ([formPostMoreGroups]), null for none.
  FormPostMoreGroups? get more => _more;

  /// Whether group [index] of [more] is shown: the member asked for it, or it held a value (a default, a draft, a
  /// product read, a group moved up) or an error. It stays shown once emptied, unlike the website's, which takes a
  /// field away from under the member's typing; until it is removed ([removeMoreGroup]) or another template chosen.
  bool moreShown(int index) => _moreOpen.contains(index);

  /// The fields of the groups not shown ([moreShown]): off the screen only, still posted (empty) and checked as the
  /// website's, unlike [hidden].
  Set<String> get moreHidden => {
    for (final (i, group) in (_more?.groups ?? const <List<String>>[]).indexed)
      if (!_moreOpen.contains(i)) ...group,
  };

  void _openMoreWithValues() {
    final t = _template;
    for (final (i, group) in (_more?.groups ?? const <List<String>>[]).indexed) {
      if (group.any((k) => formPostValueStr(_values[k] ?? t?.field(k)?.initialValue()).trim().isNotEmpty)) {
        _moreOpen.add(i);
      }
    }
  }

  void _openMoreWithErrors() {
    for (final (i, group) in (_more?.groups ?? const <List<String>>[]).indexed) {
      if (group.any(_errors.containsKey)) _moreOpen.add(i);
    }
  }

  /// Show the group holding the field [key] when it is not shown: a field listed with a problem ([problems]) is gone
  /// to, which may be before the check that shows the groups with a mark ([showIssues]). Nothing once disposed: the
  /// list may outlive the form (another account signed in meanwhile drops it).
  void showMoreOf(String key) {
    if (_disposed) return;
    final index = _more?.groups.indexWhere((group) => group.contains(key)) ?? -1;
    if (index >= 0 && _moreOpen.add(index)) notifyListeners();
  }

  /// Show the first group not shown (the website's add button under the groups); the key of its first field, to put
  /// the cursor in, null when every group is shown.
  String? openMoreGroup() {
    for (final (i, group) in (_more?.groups ?? const <List<String>>[]).indexed) {
      if (_moreOpen.add(i)) {
        notifyListeners();
        return group.first;
      }
    }
    return null;
  }

  /// Remove group [index] (the website's remove button beside its first field, fp.js `moreRemove`): each group after
  /// it takes the values of the next one, field by field in the order of the group, and is shown when that one was;
  /// the last one is emptied and hidden. The numbers of the links stay without a gap.
  void removeMoreGroup(int index) {
    final t = _template;
    final groups = _more?.groups;
    if (t == null || groups == null || index < 0 || index >= groups.length) return;
    final open = {
      for (final i in _moreOpen)
        if (i < index) i,
    };
    for (var j = index; j < groups.length; j++) {
      final next = j + 1 < groups.length ? groups[j + 1] : const <String>[];
      for (final (k, key) in groups[j].indexed) {
        final f = t.field(key);
        if (f == null) continue;
        final from = k < next.length ? t.field(next[k]) : null;
        // As the website reads a field (`readRaw`): the choices of a checkbox, any other value trimmed.
        final moved = from == null ? null : valueOf(from);
        setValue(f, f.isList ? (moved ?? const <String>[]) : formPostValueStr(moved).trim());
      }
      if (_moreOpen.contains(j + 1)) open.add(j);
    }
    _moreOpen
      ..clear()
      ..addAll(open);
    notifyListeners();
  }

  /// The values of every field of the template.
  Map<String, Object?> get values => {
    for (final f in _template?.fields ?? const <FormPostField>[])
      if (f.isInput) f.key: _values[f.key] ?? f.initialValue(),
  };

  /// The fields the form hides now, and does not send ([previewFields]): the conditions computed on the values as the
  /// forum rewrites them ([formPostNormalized]: a share text pasted into a link chooses that link's drive, the
  /// production notes give the author, a file format is written the plugin's way), but each link with its own first
  /// address alone. The forum gives the further ones to the links after it, which it reads empty (sent empty, or
  /// hidden here and not sent), and may then show fields hidden here: [issues] tells a problem of one as the form's.
  /// Left out here as the member's typing would undo it: a link shown empty because the forum would fill it would take
  /// no address once typed into, and go with the fields its drive showed.
  ///
  /// A field hidden is not sent, so the forum loses what its value gives the others: production notes hidden name no
  /// author, and a field shown only while the author is empty shows there. So the fields hidden with every value are
  /// computed again with the hidden ones left out, and those shown then are shown here too, again until none is. The
  /// set only shrinks, so this ends, and ends with no field hidden here that the conditions show for what is sent; a
  /// plain fixed point could go back and forth (notes shown only while the author is empty hide themselves by naming
  /// one, and show again once not sent). The price: a field may stay shown that the forum hides for what is sent (one
  /// shown only while the notes name the author); the forum drops its value, and [issues], which checks what the forum
  /// shows, never requires it. A form whose hidden fields give the others nothing takes one computation more.
  Set<String> get hidden {
    final t = _template;
    if (t == null) {
      return const {};
    }
    final all = values;
    Set<String> without(Set<String> left) => formPostHidden(
      t.fields,
      formPostNormalized(t, definition.drives, {
        for (final MapEntry(:key, :value) in all.entries)
          if (!left.contains(key)) key: value,
      }, later: false),
      fid: fid,
    );
    var out = without(const {});
    while (out.isNotEmpty) {
      final kept = out.intersection(without(out));
      if (kept.length == out.length) {
        break;
      }
      out = kept;
    }
    return out;
  }

  /// Whether anything differs from a new form: a value other than the default, a price, tags, a product read.
  bool get hasContent {
    final t = _template;
    if (t != null) {
      for (final f in t.fields) {
        if (!f.isInput) continue;
        final v = _values[f.key];
        if (v != null && formPostValueStr(v) != formPostValueStr(f.initialValue())) {
          return true;
        }
      }
    }
    final tag = definition.bookTag;
    // The price as a new form of the template sets it ([_select]) is no content.
    return price.text.trim() != _initialPrice.trim() ||
        srcToken.isNotEmpty ||
        (tag != null && (bookTag1.text != tag.value1 || bookTag2.text != tag.value2));
  }

  void _select(FormPostTemplate template) {
    _template = template;
    _values.clear();
    // Still held by the fields on screen until the next frame: disposed with this controller.
    _retired
      ..addAll(_texts.values)
      ..addAll(_lines.values.expand((e) => e));
    _texts.clear();
    _lines.clear();
    _more = formPostMoreGroups(template);
    _moreOpen.clear();
    _openMoreWithValues();
    _errors.clear();
    _toldByForum = false;
    _lastFilled = null;
    srcToken = '';
    metaToken = '';
    coverAids.clear();
    lastTextArea = null;
    price.text = _initialPrice;
    if (_bypass && !canBypass) {
      _bypass = false;
    }
  }

  /// The price a new form of the template shows: its default where the member sets the price, else none.
  String get _initialPrice {
    final t = _template;
    return t != null && t.priceMode == FormPostPriceMode.member && definition.price.max > 0
        ? '${t.priceDefault.clamp(0, definition.price.max)}'
        : '';
  }

  /// Choose template [id]: the values are cleared.
  void selectTemplate(int id) {
    final t = definition.templates.where((e) => e.id == id).firstOrNull;
    if (t == null || t.id == _template?.id) {
      return;
    }
    _select(t);
    notifyListeners();
  }

  /// Show the forum's [errors] (`errors` of the preview) on their fields; one of a field the form does not show is the
  /// form's: of no field of the template, or of one hidden here ([hidden]: the forum may show a field the form hides,
  /// as when it gives a later link an address), which no widget would show. An error of a field of a group not shown
  /// ([moreHidden]) shows the group. [also]: the app's own, by key ([tagIssues]).
  void showErrors(List<FormPostError> errors, {Map<String, String> also = const {}}) {
    _toldByForum = true;
    _errors
      ..clear()
      ..addAll(also);
    final hiddenNow = hidden;
    final shown = {
      ...?_template?.fields.where((f) => f.isInput && !hiddenNow.contains(f.key)).map((f) => f.key),
      if (asksPrice) '_price',
    };
    for (final e in errors) {
      final key = shown.contains(e.key) ? e.key : '';
      _errors[key] = _errors.containsKey(key) ? '${_errors[key]}\n${e.message}' : e.message;
    }
    _openMoreWithErrors();
    notifyListeners();
  }

  /// Show the app's own [issues] ([formPostIssues], the price and the tags) on their fields, the groups of fields not
  /// shown that have one too ([moreShown]).
  void showIssues(Map<String, String> issues) {
    _toldByForum = false;
    _errors
      ..clear()
      ..addAll(issues);
    _openMoreWithErrors();
    notifyListeners();
  }

  /// Clear the errors shown.
  void clearErrors() {
    _toldByForum = false;
    if (_errors.isEmpty) return;
    _errors.clear();
    notifyListeners();
  }

  /// The keys an error is shown under, in the order of the form: the tags, the fields, the price, the form.
  List<String> get _errorOrder {
    final tag = definition.bookTag;
    return [
      if (tag != null) ...[tag.name1, tag.name2],
      ...?_template?.fields.map((f) => f.key),
      '_price',
      '',
    ];
  }

  /// The key of the first field with an error, in the order of the form ([_errorOrder]).
  String? get firstErrorKey => _errorOrder.where(_errors.containsKey).firstOrNull;

  /// Whether the errors shown are those of the forum's preview ([showErrors]), not the app's own ([showIssues]).
  bool _toldByForum = false;

  /// What is wrong with the form as it is now, in words by key, in the order of the form ([_errorOrder]): [found], what
  /// the app's own checks find now ([issues]), then what the forum's preview told last ([showErrors]) of what they
  /// find nothing wrong with.
  ///
  /// The app cannot check again what the forum told: it stays until its field is edited, as its mark does (that of the
  /// form as a whole until the next check), or until the form hides the field ([hidden]: not sent, nowhere to go to).
  /// A mark of the app's own check ([showIssues]) is no problem by itself: what it told may have been put right from
  /// another field (a link pasted chooses the drive marked as missing), and [found] has it for as long as it is true.
  Map<String, String> problems(Map<String, String> found) {
    final hiddenNow = _toldByForum ? hidden : const <String>{};
    final all = {
      if (_toldByForum)
        for (final MapEntry(:key, :value) in _errors.entries)
          if (!hiddenNow.contains(key)) key: value,
      ...found,
    };
    return {for (final key in _errorOrder) key: ?all[key]};
  }

  /// The texts the member must fix before anything is sent, by key: the required tags, the fields ([formPostIssues],
  /// [describe] turning each into words), the price out of range ([priceIssue]).
  ///
  /// The fields are checked as the forum checks what it is sent ([previewFields]: the values as typed, the [hidden]
  /// ones left out): filled in as it fills them ([formPostNormalized]), its conditions computed again on that. A field
  /// left out reads as empty there, so one the form hides may be one the forum shows (a link left out takes another's
  /// address, which shows a required field after it): its problem is the form's own (key empty), having no field shown.
  /// With an answer that does not say how the forum fills the links of drives (no `share` or no `drives`), or a store
  /// or a version that is none of the choices of its select (a draft kept before they changed, which the forum may map
  /// onto one), what the forum may fill or show by them is not checked ([formPostUndecided]): its preview tells.
  ///
  /// The tags are checked as the forum checks them before it takes the thread: not for a draft ([tags] false); where
  /// the forum fills an empty tag from the title ([FormPostBookTag.fromTitle]), only with the [subject] it will get
  /// (null when not known yet: the title of the form is made by the preview, [tagIssues] checks them then).
  Map<String, String> issues({
    required String Function(FormPostIssue issue, String label) describe,
    required String Function(String label) required,
    required String? Function(int? price) priceIssue,
    bool tags = true,
    String? subject,
  }) {
    final out = <String, String>{if (tags) ...tagIssues(required: required, subject: subject)};
    final t = _template;
    if (t != null && usesForm) {
      final hiddenNow = hidden;
      final sent = {
        for (final MapEntry(:key, :value) in values.entries)
          if (!hiddenNow.contains(key)) key: value,
      };
      final checked = formPostNormalized(t, definition.drives, sent);
      final undecided = formPostUndecided(t, definition.drives, sent);
      for (final issue in formPostIssues(t, checked, formPostHidden(t.fields, checked, fid: fid))) {
        if (undecided.contains(issue.key)) continue;
        out.putIfAbsent(
          hiddenNow.contains(issue.key) ? '' : issue.key,
          () => describe(issue, t.field(issue.key)?.nameIn(en: en) ?? issue.key),
        );
      }
      if (asksPrice) {
        final text = price.text.trim();
        if (priceIssue(text.isEmpty ? 0 : int.tryParse(text)) case final problem?) {
          out['_price'] = problem;
        }
      }
    }
    return out;
  }

  /// The required tags the forum would find empty ([issues], [formPostTagEmpty]: white space, punctuation and symbols
  /// alone are none): with [FormPostBookTag.fromTitle] a tag sent empty ([bookTagFields]) is what the title [subject]
  /// gives, and nothing is checked without the subject.
  Map<String, String> tagIssues({required String Function(String label) required, String? subject}) {
    final tag = definition.bookTag;
    if (tag == null || (tag.fromTitle && subject == null)) {
      return const {};
    }
    final (fromBook, fromAuthor) = tag.fromTitle ? formPostTitleTags(subject!) : ('', '');
    // The forum takes the tag from the title only when the one sent is empty as PHP trims it, then checks it.
    bool empty(TextEditingController c, String fromTitle) {
      final sent = c.text.trim();
      return formPostTagEmpty(tag.fromTitle && phpTrim(sent).isEmpty ? fromTitle : sent);
    }

    return {
      if (tag.required1 && empty(bookTag1, fromBook))
        tag.name1: required(_appEn && tag.label1En.isNotEmpty ? tag.label1En : tag.label1),
      if (tag.required2 && empty(bookTag2, fromAuthor))
        tag.name2: required(_appEn && tag.label2En.isNotEmpty ? tag.label2En : tag.label2),
    };
  }

  /// The price typed, null when not asked.
  String? get _priceField => asksPrice ? (price.text.trim().isEmpty ? '0' : price.text.trim()) : null;

  /// The fields the preview is asked with: the values (`fp[…]`, the hidden ones left out) and the price.
  List<(String, String)> previewFields() {
    final t = _template!;
    return [...formPostValueFields(t, values, hidden), if (_priceField case final p?) ('fp_price', p)];
  }

  /// The tags of the thread as the forum reads them (`fpbt_*`), empty when the forum asks for none.
  Map<String, String> bookTagFields() {
    final tag = definition.bookTag;
    return tag == null ? const {} : {tag.name1: bookTag1.text.trim(), tag.name2: bookTag2.text.trim()};
  }

  /// The fields of the thread written in the form, posted over the forum's form (`PostFormEdits.extra`): the form's
  /// mark (`fp_submit`), the template, the values, the price, what the product reader signed, the attachments the
  /// post [message] shows of [uploaded] and the covers read (`attachnew[aid][description]`), the tags, the language.
  ///
  /// With [bypass] instead: the choice of the forum's editor (`fp_bypass`, the template when it is what allows it),
  /// the tags.
  Map<String, String> submitFields({required String message, Iterable<int> uploaded = const []}) {
    final t = _template;
    if (t == null) {
      return bookTagFields();
    }
    if (_bypass) {
      return {'fp_bypass': '1', 'fp_tpl': '${t.id}', ...bookTagFields()};
    }
    return {
      'fp_submit': '1',
      'fp_tpl': '${t.id}',
      for (final (name, value) in previewFields()) name: value,
      if (srcToken.isNotEmpty) 'fp_src': srcToken,
      if (metaToken.isNotEmpty) 'fp_meta': metaToken,
      for (final aid in formPostAttachmentsIn(message, [...uploaded, ...coverAids])) 'attachnew[$aid][description]': '',
      ...bookTagFields(),
      if (en) 'fp_lang': 'en',
    };
  }

  /// Put what the product reader gave ([result]) into the form: every field it fills, or with [onlyEmpty] only the
  /// empty ones; the cover kept for the post; the signatures taken when the title is what was read (as the website
  /// does: the title field holds the value read, or the template has none and something was filled). Returns how many
  /// fields were filled.
  int applyFetch(FormPostFetchResult result, {required bool onlyEmpty}) {
    final t = _template;
    if (t == null) {
      return 0;
    }
    var filled = 0;
    for (final MapEntry(:key, :value) in result.fills.entries) {
      final f = t.field(key);
      if (f == null) continue;
      if (f.isMulti) {
        // As the website (fp.js `applyFills`): the address read takes the place of the first one, the others stay;
        // nothing read leaves the field as it is.
        final read = formPostValueStr(value).trim();
        final lines = f.boxesOf(formPostValueStr(valueOf(f)));
        if (read.isEmpty || (onlyEmpty && lines.isNotEmpty)) continue;
        setValue(f, [read, ...lines.skip(1)].join('\n'));
        filled++;
        continue;
      }
      if (onlyEmpty && formPostValueStr(valueOf(f)).trim().isNotEmpty) continue;
      setValue(f, f.isList ? (value is List ? value : [value]) : formPostValueStr(value));
      filled++;
    }
    keepCover(result);
    final titleKey = t.titleKey;
    final titleField = titleKey.isEmpty ? null : t.field(titleKey);
    final adopt = titleField != null && result.fills.containsKey(titleKey)
        ? formPostValueStr(valueOf(titleField)).trim() == formPostValueStr(result.fills[titleKey]).trim()
        : filled > 0;
    if (adopt) {
      srcToken = result.srcToken;
      metaToken = result.metaToken;
    }
    notifyListeners();
    return filled;
  }

  /// Keep the cover [result] saved as the member's attachment, whether its fields are taken or not: a read of the same
  /// page again takes it instead of saving another (`cover_aids`), and the thread posts it once a field holds it.
  void keepCover(FormPostFetchResult result) {
    if (result.coverAid case final aid?) {
      coverAids.add(aid);
    }
  }

  /// The names of the fields [result] would change ([FormPostField.nameIn]): filled now with something else.
  List<String> fetchConflicts(FormPostFetchResult result) {
    final t = _template;
    if (t == null) return const [];
    final out = <String>[];
    for (final MapEntry(:key, :value) in result.fills.entries) {
      final f = t.field(key);
      if (f == null) continue;
      final read = formPostValueStr(value).trim();
      // A multi-address field: its first address, which the one read replaces ([applyFetch]); nothing read replaces
      // nothing.
      final now = f.isMulti
          ? f.boxesOf(formPostValueStr(valueOf(f))).firstOrNull ?? ''
          : formPostValueStr(valueOf(f)).trim();
      if (now.isNotEmpty && now != read && !(f.isMulti && read.isEmpty)) out.add(f.nameIn(en: en));
    }
    return out;
  }

  Map<int, Map<String, Object>> _lastValues = const {};

  /// The values of the thread the member sent last in this forum with each template, by template id
  /// (`FormPostLastValuesStore`): what [fillLastValues] fills the empty fields with.
  Map<int, Map<String, Object>> get lastValues => _lastValues;

  set lastValues(Map<int, Map<String, Object>> values) {
    _lastValues = values;
    notifyListeners();
  }

  /// What [fillLastValues] filled, by key (the value before and the value put), and the groups of [more] the values
  /// showed; null when there is nothing to take out ([undoLastValues]).
  ({Map<String, (Object, Object)> values, Set<int> shown})? _lastFilled;

  /// How many fields [fillLastValues] filled that [undoLastValues] would take out, 0 for none.
  int get lastValuesFilled => _lastFilled?.values.length ?? 0;

  /// [value] as it may go into [field] now, null when it does not fit or is not to be kept: the choices of a checkbox
  /// it still offers (null for none), a choice of a select or a radio it still offers, a text of one line holding no
  /// address ([formPostHasLink]: a field may be given a link the template does not expect), trimmed.
  static Object? _keepable(FormPostField field, Object? value) {
    if (field.isList) {
      if (value is! List) return null;
      final choices = [
        for (final o in field.options)
          if (value.contains(o.value)) o.value,
      ];
      return choices.isEmpty ? null : choices;
    }
    if (value is! String) return null;
    final text = value.trim();
    if (text.isEmpty || text.contains(FormPostField.lineBreaks) || formPostHasLink(text)) return null;
    final choice = field.type == FormPostFieldType.select || field.type == FormPostFieldType.radio;
    return choice && !field.options.any((o) => o.value == text) ? null : text;
  }

  /// The values to keep for the next thread of this template in the forum ([lastValues]), by key: those of the fields
  /// [formPostRememberable] allows that the form shows and sends ([hidden]), as far as they are to be kept
  /// ([_keepable]). Nothing while the member writes with the forum's editor ([bypass]): the form is not what is sent.
  Map<String, Object> get valuesToRemember {
    final t = _template;
    if (t == null || _bypass) return const {};
    final hiddenNow = hidden;
    return {
      for (final f in t.fields)
        if (!hiddenNow.contains(f.key) && formPostRememberable(t, f)) f.key: ?_keepable(f, valueOf(f)),
    };
  }

  /// The values [fillLastValues] would put now, by field: into each field shown ([hidden] for [hiddenNow]) and empty
  /// that [formPostRememberable] allows, the value kept for it with the template chosen when it still fits
  /// ([_keepable]: a choice no longer offered, a value a file changed by hand to hold an address, are left out).
  Map<FormPostField, Object> _fillable(Set<String> hiddenNow) {
    final t = _template;
    final kept = t == null ? null : _lastValues[t.id];
    if (t == null || kept == null || kept.isEmpty) return const {};
    return {
      for (final f in t.fields)
        if (!hiddenNow.contains(f.key) && formPostRememberable(t, f) && formPostValueStr(valueOf(f)).trim().isEmpty)
          f: ?_keepable(f, kept[f.key]),
    };
  }

  /// Whether [fillLastValues] would fill a field now: not again before [undoLastValues], nor while the forum's editor
  /// is chosen or a product page is read (its answer fills the form).
  bool get canFillLastValues {
    final t = _template;
    // Nothing kept for the template: [hidden], which takes a while, is not computed.
    return t != null &&
        _lastFilled == null &&
        !_bypass &&
        !_fetching &&
        (_lastValues[t.id]?.isNotEmpty ?? false) &&
        _fillable(hidden).isNotEmpty;
  }

  /// Fill the empty fields with the values the member sent last in this forum with the template chosen ([lastValues]),
  /// as far as each still fits; never a field holding something, a blank one counting as empty. A field a value shows
  /// (a condition) is filled once shown; one the values filled hide in the end is put back as it was, not to come back
  /// with a value when it shows again. The count of fields filled, which [undoLastValues] takes out.
  int fillLastValues() {
    final t = _template;
    if (t == null || !canFillLastValues) return 0;
    final shownBefore = {..._moreOpen};
    final filled = <String, (Object, Object)>{};
    // Each round fills fields not filled before, or ends: this ends. Not one empty any more alone: a checkbox given
    // only a choice of blank value still reads as empty.
    while (true) {
      final next = [
        for (final MapEntry(key: f, :value) in _fillable(hidden).entries)
          if (!filled.containsKey(f.key)) (f, value),
      ];
      if (next.isEmpty) break;
      for (final (f, value) in next) {
        filled[f.key] = (valueOf(f), value);
        setValue(f, value);
      }
    }
    final hiddenNow = hidden;
    for (final key in filled.keys.where(hiddenNow.contains).toList()) {
      setValue(t.field(key)!, filled.remove(key)!.$1);
    }
    _hideEmptyGroups(_moreOpen.difference(shownBefore));
    _lastFilled = filled.isEmpty ? null : (values: filled, shown: _moreOpen.difference(shownBefore));
    notifyListeners();
    return filled.length;
  }

  /// Take out what [fillLastValues] filled: each field back as it was, unless the member changed it since. A group of
  /// [more] the values showed goes again when all its fields are empty after; one shown before the values stays, as
  /// a group the member empties does ([moreShown]).
  void undoLastValues() {
    final t = _template;
    final last = _lastFilled;
    if (t == null || last == null) return;
    _lastFilled = null;
    for (final MapEntry(:key, value: (before, after)) in last.values.entries) {
      final f = t.field(key);
      final now = f == null ? null : valueOf(f);
      final same = now is List && after is List ? listEquals(now, after) : now == after;
      if (f != null && same) setValue(f, before);
    }
    _hideEmptyGroups(last.shown);
    notifyListeners();
  }

  /// No longer show the groups [indices] of [more] the values of [fillLastValues] showed whose fields are all empty
  /// now: a field filled then put back (hidden in the end, or the undo).
  void _hideEmptyGroups(Set<int> indices) {
    final t = _template;
    final groups = _more?.groups ?? const <List<String>>[];
    for (final i in indices) {
      if (i < groups.length &&
          groups[i].every((k) => formPostValueStr(_values[k] ?? t?.field(k)?.initialValue()).trim().isEmpty)) {
        _moreOpen.remove(i);
      }
    }
  }

  /// The values as text, a line per field (`label：value`), for the list of local drafts and the forum's editor: as the
  /// app in its language writes them, or with [appEn] as the app in English (true) or in Chinese (false) does (a draft
  /// written on another device, or before the language was changed).
  String summary({bool? appEn}) {
    final t = _template;
    if (t == null) return '';
    final english = appEn ?? _appEn;
    final labelsEn = english && t.en;
    final hiddenNow = hidden;
    final sep = english ? ': ' : '：';
    return [
      for (final f in t.fields)
        if (f.isInput && !hiddenNow.contains(f.key) && formPostValueStr(valueOf(f)).trim().isNotEmpty)
          switch (formPostValueStr(valueOf(f))) {
            // A checkbox without a label (`has_sub`): its choice says it all, as the website shows no label for it.
            final v when f.isList && f.labelIn(en: labelsEn).isEmpty => v,
            // Several addresses: a line each under the name, as a textarea's lines.
            final v when f.isMultiline || (f.isMulti && v.contains('\n')) => '${f.nameIn(en: labelsEn)}$sep\n$v',
            final v => '${f.nameIn(en: labelsEn)}$sep$v',
          },
    ].join('\n');
  }

  /// The form as kept in a local draft (`LocalDraft.formPost`).
  Map<String, dynamic> toDraft() => {
    'tpl': _template?.id,
    // In the order of the template: the same values are the same draft.
    'values': {
      for (final f in _template?.fields ?? const <FormPostField>[]) f.key: ?_values[f.key],
    },
    if (asksPrice) 'price': price.text,
    if (definition.bookTag != null) 'tags': [bookTag1.text, bookTag2.text],
    if (srcToken.isNotEmpty) 'src': srcToken,
    if (metaToken.isNotEmpty) 'meta': metaToken,
    if (coverAids.isNotEmpty) 'covers': coverAids.toList(),
    if (_bypass) 'bypass': true,
  };

  /// Put the form kept in a local draft ([toDraft]) back: its template when the forum still offers it (else the values
  /// of the fields the template chosen now has), its values, price, tags and product data.
  ///
  /// `sameTemplate` is false when the forum no longer offers the draft's template: its values went into the fields of
  /// the same keys in the template chosen now, without what the product reader signed and the covers it kept, which
  /// were read for the other one (as choosing another template drops them). `leftOut`: something written in the draft
  /// went nowhere, a value of a key the template put back lacks (another template's field, or one the forum removed or
  /// renamed since) or tags where the forum asks for none now; nothing here holds it, the caller keeps the draft as it
  /// was. In a form without any template (the tags alone) only the tags are put back, and `sameTemplate` is false for
  /// a draft of a template: none of its values went anywhere, the caller keeps them all (`leftOut` stays false).
  ({bool sameTemplate, bool leftOut}) restoreDraft(Map<String, dynamic> draft) {
    final id = draft['tpl'];
    final same = definition.templates.where((e) => e.id == id).firstOrNull;
    final t = same ?? _template;
    var leftOut = false;
    if (t != null) {
      _select(t);
      final values = draft['values'];
      if (values is Map) {
        for (final f in t.fields) {
          final v = values[f.key];
          if (!f.isInput || v == null) continue;
          _values[f.key] = f.isList ? [if (v is List) ...v.map((e) => '$e')] : '$v';
          if (f.isMulti) {
            // The value stays as written only while the forum keeps of it exactly what the boxes show; else it is
            // what they show, as the website's boxes send it. A no-break or full-width space around an address is
            // trimmed in a box but kept by the forum: sent, it would go into the `[img]`, or fail the check under a
            // box that looks right. More addresses than the field has boxes: the draft is kept aside whole by the
            // caller (`leftOut`), and the draft written next holds no address the form does not show.
            final shown = f.boxesOf('$v').join('\n');
            final over = FormPostField.linesOf('$v').length > f.multi;
            if (over) leftOut = true;
            if (over || formPostCleanValue(f, '$v') != shown) _values[f.key] = shown;
          } else if (!f.isList && !f.isMultiline && '$v'.contains(FormPostField.lineBreaks)) {
            // Lines in a field of one line (several addresses where the forum takes one now): a space between, as the
            // forum reads them; the field would drop the breaks at the first key and glue the addresses into one. Only
            // a value of more than one line holding text has something the field does not hold as written.
            _values[f.key] = '$v'.replaceAll(FormPostField.lineBreaks, ' ');
            if (FormPostField.linesOf('$v').length > 1) leftOut = true;
          }
          _texts[f.key]?.text = _values[f.key]! is String ? _values[f.key]! as String : '';
        }
        // A value left empty is nothing lost.
        leftOut =
            leftOut ||
            values.entries.any((e) => t.field('${e.key}') == null && formPostValueStr(e.value).trim().isNotEmpty);
        _openMoreWithValues();
      }
      if (draft['price'] case final String p when asksPrice) {
        price.text = p;
      }
      if (same != null) {
        if (draft['src'] case final String s) srcToken = s;
        if (draft['meta'] case final String m) metaToken = m;
        if (draft['covers'] case final List<dynamic> c) coverAids.addAll(c.whereType<int>());
      }
      _bypass = draft['bypass'] == true && canBypass;
    }
    if (draft['tags'] case [final String a, final String b]) {
      if (definition.bookTag != null) {
        bookTag1.text = a;
        bookTag2.text = b;
      } else if (a.trim().isNotEmpty || b.trim().isNotEmpty) {
        leftOut = true;
      }
    }
    notifyListeners();
    return (sameTemplate: id == null || same != null, leftOut: leftOut);
  }

  /// The textarea the member worked in last, null for none: where an uploaded image goes ([uploadTarget]).
  String? lastTextArea;

  /// The multi-line field an uploaded image goes into: the one worked in last while it is shown, else the first one
  /// shown; null when the form shows none.
  String? get uploadTarget {
    final t = _template;
    if (t == null) return null;
    final hiddenNow = {...hidden, ...moreHidden};
    bool shown(String? key) => key != null && !hiddenNow.contains(key) && (t.field(key)?.isMultiline ?? false);
    if (shown(lastTextArea)) return lastTextArea;
    return t.fields.where((f) => shown(f.key)).firstOrNull?.key;
  }

  /// Insert [text] at the cursor of the textarea [key] (at its end without a cursor). With [ownLine] it starts a line
  /// of its own: after a line break when the field holds text before the cursor that does not end with one (a title
  /// and a post put after the values, not stuck onto the last of them). A field of a group not shown has its group
  /// shown, as a value [setValue] writes.
  void insertInto(String key, String text, {bool ownLine = false}) {
    final t = _template;
    final f = t?.field(key);
    if (f == null) return;
    final c = textController(f);
    final sel = c.selection;
    final at = sel.isValid ? sel.start.clamp(0, c.text.length) : c.text.length;
    final end = sel.isValid ? sel.end.clamp(at, c.text.length) : at;
    final inserted = ownLine && at > 0 && c.text[at - 1] != '\n' ? '\n$text' : text;
    c.value = TextEditingValue(
      text: c.text.replaceRange(at, end, inserted),
      selection: TextSelection.collapsed(offset: at + inserted.length),
    );
    // An image asked for a field of a group the member removed while it went up: shown where it went, never posted
    // off the screen.
    if (moreHidden.contains(key)) {
      _openMoreWithValues();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final c in [..._texts.values, ..._lines.values.expand((e) => e), ..._retired]) {
      c.dispose();
    }
    price.dispose();
    bookTag1.dispose();
    bookTag2.dispose();
    super.dispose();
  }
}
