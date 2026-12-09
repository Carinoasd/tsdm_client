/// The forms plugin (`formpost`) of the forum: some forums require a new thread to be written in a form, whose fields
/// the plugin turns into the title and the post on the server. Plugin 2.9.0 describes the forms to the app
/// (`plugin.php?id=formpost:app&op=form`); the preview (`formpost:preview`) and the product reader (`formpost:fetch`)
/// are the website's own endpoints. Everything here reads those answers leniently: a missing key has its default,
/// numbers and texts are both taken, an unknown field type is a text field.
library;

import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';

/// A text of an answer [value]: a string as it is, a number written out, anything else empty.
String formPostText(Object? value) => switch (value) {
  final String s => s,
  final int n => '$n',
  final double n => n.isFinite && n == n.truncateToDouble() ? '${n.toInt()}' : '$n',
  final bool b => b ? '1' : '',
  _ => '',
};

/// A number of an answer [value]: a number, or a text holding one; 0 otherwise, and for `NaN` or an infinity, which no
/// int holds (the plugin never answers one, its `json_encode` fails on it: only an answer changed on the way would).
int formPostInt(Object? value) {
  final n = switch (value) {
    final num n => n,
    final String s => num.tryParse(s.trim()),
    final bool b => b ? 1 : 0,
    _ => null,
  };
  return n != null && n.isFinite ? n.toInt() : 0;
}

/// A fraction of an answer [value] (the credit tax), 0 when there is none (or `NaN`, an infinity: see [formPostInt]).
double formPostDouble(Object? value) {
  final n = switch (value) {
    final num n => n.toDouble(),
    final String s => double.tryParse(s.trim()),
    _ => null,
  };
  return n != null && n.isFinite ? n : 0;
}

/// A flag of an answer [value]: a non-zero number, `true`, or a text holding a non-zero number.
bool formPostFlag(Object? value) => value == true || formPostInt(value) != 0;

/// A list of texts of an answer [value] (a checkbox default): every text or number in it, in order.
List<String> formPostTextList(Object? value) => value is List
    ? [
        for (final e in value)
          if (e is String || e is num) formPostText(e),
      ]
    : const [];

/// The type of a form field. The plugin's types the app does not know are drawn as [text].
enum FormPostFieldType {
  /// A heading between groups of fields, no value.
  heading,

  /// One line of text; with options, they are suggestions.
  text,

  /// Several lines of BBCode.
  textarea,

  /// One choice of a list.
  select,

  /// One choice of a few, shown at once.
  radio,

  /// Several choices.
  checkbox,

  /// A web address.
  url,

  /// A number.
  number
  ;

  /// The type named [name], [text] for an unknown one.
  static FormPostFieldType of(String name) => values.firstWhere((e) => e.name == name, orElse: () => text);
}

/// One choice of a field.
final class FormPostOption {
  /// Constructor.
  const FormPostOption({required this.value, required this.label, this.labelEn = ''});

  /// The choice of the answer [json], null without a value.
  static FormPostOption? fromJson(Object? json) {
    if (json is String || json is num) {
      final v = formPostText(json);
      return v.isEmpty ? null : FormPostOption(value: v, label: v);
    }
    final map = tsdmAppMap(json);
    final value = formPostText(map['value']);
    if (value.isEmpty) {
      return null;
    }
    final label = formPostText(map['label']);
    return FormPostOption(value: value, label: label.isEmpty ? value : label, labelEn: formPostText(map['label_en']));
  }

  /// What is posted when chosen.
  final String value;

  /// What is shown.
  final String label;

  /// What is shown in English, empty for [label].
  final String labelEn;

  /// The label to show, in English when [en] and there is one.
  String labelIn({required bool en}) => en && labelEn.isNotEmpty ? labelEn : label;
}

/// One field of a form template.
final class FormPostField {
  /// Constructor.
  const FormPostField({
    required this.key,
    required this.type,
    required this.label,
    this.required = false,
    this.placeholder = '',
    this.help = '',
    this.defaultText = '',
    this.defaultList = const [],
    this.options = const [],
    this.maxLength = 0,
    this.showif = '',
    this.half = false,
    this.fill = false,
    this.multi = 0,
    this.more = false,
    this.labelEn = '',
    this.helpEn = '',
    this.placeholderEn = '',
  });

  /// The field of the answer [json], null without a key.
  static FormPostField? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final key = formPostText(map['key']);
    if (key.isEmpty) {
      return null;
    }
    final type = FormPostFieldType.of(formPostText(map['type']));
    final rawDefault = map['default'];
    // The checkbox default: `default_list` (the current protocol), or `default` given as a list (the first answers of
    // 2.9.0); a text default of a checkbox is split as the website splits it.
    final list = map['default_list'] is List && (map['default_list'] as List).isNotEmpty
        ? formPostTextList(map['default_list'])
        : rawDefault is List
        ? formPostTextList(rawDefault)
        : type == FormPostFieldType.checkbox
        ? formPostText(
            rawDefault,
          ).split(RegExp('[\n,，、|]+')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    return FormPostField(
      key: key,
      type: type,
      label: formPostText(map['label']),
      required: formPostFlag(map['required']),
      placeholder: formPostText(map['placeholder']),
      help: formPostText(map['help']),
      defaultText: rawDefault is List ? '' : formPostText(rawDefault),
      defaultList: list,
      options: [
        for (final o in map['options'] is List ? map['options'] as List : const <Object?>[])
          ?FormPostOption.fromJson(o),
      ],
      maxLength: formPostInt(map['maxlength']),
      showif: formPostText(map['showif']),
      half: formPostText(map['width']) == 'half',
      fill: formPostFlag(map['fill']),
      // The answers of plugins before 2.9.5 have neither: a field of one box, shown with the others.
      multi: formPostInt(map['multi']),
      more: formPostFlag(map['more']),
      labelEn: formPostText(map['label_en']),
      helpEn: formPostText(map['help_en']),
      placeholderEn: formPostText(map['placeholder_en']),
    );
  }

  /// The name of the value: posted as `fp[key]`.
  final String key;

  /// The type.
  final FormPostFieldType type;

  /// The name shown.
  final String label;

  /// The field must be filled (while shown).
  final bool required;

  /// The hint in an empty field.
  final String placeholder;

  /// The help under the field.
  final String help;

  /// The default of a field with one value.
  final String defaultText;

  /// The default of a checkbox.
  final List<String> defaultList;

  /// The choices of a select, radio or checkbox field; the suggestions of a text field.
  final List<FormPostOption> options;

  /// The most characters the forum takes, 0 for no limit.
  final int maxLength;

  /// When the field is shown (the plugin's condition: `key`, `!key`, `key=value`, `key!=value`), empty for always.
  final String showif;

  /// The field takes half the width on wide windows.
  final bool half;

  /// Reading the product page fills the field.
  final bool fill;

  /// The most addresses a web address field takes, one per box, posted one per line (`multi`); 0 for one
  /// ([isMulti]).
  final int multi;

  /// The field is shown only once the member asks for its group or it holds a value (`more`): the fields whose keys
  /// end in the same digit 2 to 9 are a group (`formPostMoreGroups()`).
  final bool more;

  /// English texts, empty for the Chinese ones.
  final String labelEn;

  /// See [labelEn].
  final String helpEn;

  /// See [labelEn].
  final String placeholderEn;

  /// Whether the field holds a value (not a heading).
  bool get isInput => type != FormPostFieldType.heading;

  /// Whether the field holds a list of values.
  bool get isList => type == FormPostFieldType.checkbox;

  /// Whether the field holds several lines.
  bool get isMultiline => type == FormPostFieldType.textarea;

  /// Whether the field takes several web addresses, a box each ([multi]): the website's test (fp.js `+f.multi > 0`);
  /// the forum gives `multi` only to a web address field, 0 or 2 to 20.
  bool get isMulti => type == FormPostFieldType.url && multi > 0;

  /// The addresses of [value] as the website's boxes take them (fp.js `multiControl`, `fpSet`): a line each, trimmed,
  /// the empty ones left out. Trimmed as JavaScript trims (a full-width space too), unlike the forum (PHP's `trim()`):
  /// the website sends what its boxes hold trimmed so.
  static List<String> linesOf(String value) => [
    for (final line in value.split(lineBreaks))
      if (line.trim().isNotEmpty) line.trim(),
  ];

  /// The line breaks of a value, a run of them as one: `\n`, `\r\n` and a lone `\r` alike, as the forum reads them
  /// (`multi_lines()`).
  static final lineBreaks = RegExp('[\r\n]+');

  /// What the boxes of this field show of [value]: its lines ([linesOf]), at most [multi].
  List<String> boxesOf(String value) => linesOf(value).take(multi).toList();

  /// The value of a new form: the default, a select's or a radio's only when it is one of the choices.
  Object initialValue() => switch (type) {
    FormPostFieldType.checkbox => [
      for (final o in options)
        if (defaultList.contains(o.value)) o.value,
    ],
    FormPostFieldType.select ||
    FormPostFieldType.radio => options.any((o) => o.value == defaultText) ? defaultText : '',
    FormPostFieldType.heading => '',
    _ when isMulti => boxesOf(defaultText).join('\n'),
    _ => defaultText,
  };

  /// The texts to show, in English when [en] and the template has them.
  String labelIn({required bool en}) => en && labelEn.isNotEmpty ? labelEn : label;

  /// The name of the field in a message: its label ([labelIn]), its key without one, as the forum names it
  /// (`field_label()`) and the website (fp.js `fLabel`).
  String nameIn({required bool en}) => labelIn(en: en).isEmpty ? key : labelIn(en: en);

  /// See [labelIn].
  String helpIn({required bool en}) => en && helpEn.isNotEmpty ? helpEn : help;

  /// See [labelIn].
  String placeholderIn({required bool en}) => en && placeholderEn.isNotEmpty ? placeholderEn : placeholder;
}

/// A drive the forms plugin knows by the host of an address (`drives` of the form, the plugin's `DRIVES`): the drive
/// the forum takes a link pasted into a form for ([FormPostShareGroup.options]).
final class FormPostDrive {
  /// Constructor.
  const FormPostDrive({required this.id, this.hosts = const [], this.suffixes = const []});

  /// The drive of the answer [json], null without an id.
  static FormPostDrive? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final id = formPostText(map['id']);
    return id.isEmpty
        ? null
        : FormPostDrive(id: id, hosts: formPostTextList(map['hosts']), suffixes: formPostTextList(map['sfx']));
  }

  /// The plugin's name of the drive (`baidu`, `mega`…).
  final String id;

  /// The hosts of its addresses, in lower case.
  final List<String> hosts;

  /// The ends of the hosts of its addresses after a name of the member's own (`.sharepoint.com`).
  final List<String> suffixes;
}

/// A link of a drive in a template with the code and the drive that go with it (`share` of a template, the plugin's
/// `share_groups()`): what the forum fills in from a share text pasted into the link before it checks the form.
final class FormPostShareGroup {
  /// Constructor.
  const FormPostShareGroup({
    required this.n,
    required this.link,
    this.code = '',
    this.drive = '',
    this.options = const {},
  });

  /// The group of the answer [json], null without a link.
  static FormPostShareGroup? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final link = formPostText(map['link']);
    if (link.isEmpty) {
      return null;
    }
    return FormPostShareGroup(
      n: formPostInt(map['n']),
      link: link,
      code: formPostText(map['code']),
      drive: formPostText(map['drive']),
      // A group without a drive has `[]` here: the plugin's empty array.
      options: {
        for (final MapEntry(:key, :value) in tsdmAppMap(map['opts']).entries)
          if (value is String || value is num) key: formPostText(value),
      },
    );
  }

  /// The number of the link: 1 for `link`, 2 for `link2`…
  final int n;

  /// The key of the link (a web address).
  final String link;

  /// The key of its code (a text), empty for none.
  final String code;

  /// The key of its drive (a choice), empty for none.
  final String drive;

  /// The choices of its drive by the drive they name ([FormPostDrive.id]; `_other`: the choice for any other drive).
  final Map<String, String> options;
}

/// How the price of a thread written in a template is set.
enum FormPostPriceMode {
  /// No price.
  none,

  /// The template's price.
  fixed,

  /// The member's price.
  member,
}

/// One form template of a forum.
final class FormPostTemplate {
  /// Constructor.
  const FormPostTemplate({
    required this.id,
    required this.name,
    required this.fields,
    this.intro = '',
    this.nameEn = '',
    this.introEn = '',
    this.en = false,
    this.priceMode = FormPostPriceMode.none,
    this.priceDefault = 0,
    this.allowEditor = false,
    this.fetch = 0,
    this.titleKey = '',
    this.share,
  });

  /// The template of the answer [json], null without an id.
  static FormPostTemplate? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final id = formPostInt(map['id']);
    if (id <= 0) {
      return null;
    }
    final fields = <FormPostField>[];
    final keys = <String>{};
    for (final f in map['fields'] is List ? map['fields'] as List : const <Object?>[]) {
      final field = FormPostField.fromJson(f);
      // A key twice would post one value for both.
      if (field != null && keys.add(field.key)) {
        fields.add(field);
      }
    }
    return FormPostTemplate(
      id: id,
      name: formPostText(map['name']),
      intro: formPostText(map['intro']),
      nameEn: formPostText(map['name_en']),
      introEn: formPostText(map['intro_en']),
      en: formPostFlag(map['en']),
      priceMode: switch (formPostText(map['price_mode'])) {
        'fixed' => FormPostPriceMode.fixed,
        'member' => FormPostPriceMode.member,
        _ => FormPostPriceMode.none,
      },
      priceDefault: formPostInt(map['price_default']),
      allowEditor: formPostFlag(map['allow_editor']),
      fetch: formPostInt(map['fetch']),
      titleKey: formPostText(map['titleKey']),
      fields: fields,
      share: map['share'] is List
          ? [
              for (final g in map['share'] as List) ?FormPostShareGroup.fromJson(g),
            ]
          : null,
    );
  }

  /// The id, posted as `fp_tpl`.
  final int id;

  /// The name.
  final String name;

  /// What the template says above its fields.
  final String intro;

  /// English texts, empty for the Chinese ones.
  final String nameEn;

  /// See [nameEn].
  final String introEn;

  /// Whether the template has English texts.
  final bool en;

  /// How the price is set.
  final FormPostPriceMode priceMode;

  /// The template's price ([FormPostPriceMode.fixed]), or the price a member's starts at.
  final int priceDefault;

  /// The member may write the thread with the forum's editor instead.
  final bool allowEditor;

  /// What the template reads: 0 nothing, 1 a product page, 2 a Bangumi entry, 3 an EPUB file.
  final int fetch;

  /// The field holding the title (the product reader's signature is only taken when it fills that field), empty
  /// when the template names none.
  final String titleKey;

  /// The fields, in order.
  final List<FormPostField> fields;

  /// The links of drives with their codes and drives (`share`), in the order the forum fills them; empty for a
  /// template without any. Null when the answer has none, or not a list (`null`, a text…), which no answer of the
  /// plugin's API holds (a list is there since 2.9.0): the fields are then paired by their keys as the plugin pairs
  /// them, without the choices of their drives, and what the forum may fill from them is left to it
  /// (`formPostUndecided`).
  final List<FormPostShareGroup>? share;

  /// Whether the app offers to read a page for this template ([fetch] 1 or 2; an EPUB is not read by the app).
  bool get readsPage => fetch == 1 || fetch == 2;

  /// The field of [key], null when the template has none (or only a heading).
  FormPostField? field(String key) => fields.where((f) => f.key == key && f.isInput).firstOrNull;

  /// The texts to show, in English when [en] and the template has them.
  String nameIn({required bool en}) => en && this.en && nameEn.isNotEmpty ? nameEn : name;

  /// See [nameIn].
  String introIn({required bool en}) => en && this.en && introEn.isNotEmpty ? introEn : intro;
}

/// What the member may ask for a thread (`price`).
final class FormPostPrice {
  /// Constructor.
  const FormPostPrice({this.max = 0, this.unit = '', this.min = 0, this.tax = 0});

  /// The block of the answer [json].
  factory FormPostPrice.fromJson(Object? json) {
    final map = tsdmAppMap(json);
    return FormPostPrice(
      max: formPostInt(map['max']),
      unit: formPostText(map['unit']),
      min: formPostInt(map['min']),
      tax: formPostDouble(map['tax']),
    );
  }

  /// The highest price of the member's group, 0 when the group may not sell.
  final int max;

  /// The credit.
  final String unit;

  /// The lowest price leaving something after the tax.
  final int min;

  /// The tax of a sale.
  final double tax;
}

/// The two tags of a thread a forum asks for (the plugin's `booktag`: a book and its author, an album and its artist),
/// posted as [name1] and [name2].
final class FormPostBookTag {
  /// Constructor.
  const FormPostBookTag({
    required this.label1,
    required this.label2,
    this.label1En = '',
    this.label2En = '',
    this.required1 = false,
    this.required2 = false,
    this.hint1 = '',
    this.hint2 = '',
    this.name1 = 'fpbt_book',
    this.name2 = 'fpbt_author',
    this.max1 = 0,
    this.max2 = 0,
    this.value1 = '',
    this.value2 = '',
    this.fromTitle = false,
  });

  /// The block of the answer [json], null when the forum asks for no tags.
  static FormPostBookTag? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    String name(String key, String fallback) {
      final v = formPostText(json[key]);
      // Only the plugin's own names: anything else would post a field the form does not have.
      return RegExp(r'^fpbt_[a-z0-9_]+$').hasMatch(v) ? v : fallback;
    }

    return FormPostBookTag(
      label1: formPostText(json['label1']),
      label2: formPostText(json['label2']),
      label1En: formPostText(json['label1_en']),
      label2En: formPostText(json['label2_en']),
      required1: formPostFlag(json['req1']),
      required2: formPostFlag(json['req2']),
      hint1: formPostText(json['hint1']),
      hint2: formPostText(json['hint2']),
      name1: name('name1', 'fpbt_book'),
      name2: name('name2', 'fpbt_author'),
      max1: formPostInt(json['max1']),
      max2: formPostInt(json['max2']),
      value1: formPostText(json['value1']),
      value2: formPostText(json['value2']),
      fromTitle: formPostFlag(json['fromtitle']),
    );
  }

  /// Whether the forum fills an empty tag from a title written `《book》[author]…` (`fromtitle`).
  final bool fromTitle;

  /// Names of the tags.
  final String label1;

  /// See [label1].
  final String label2;

  /// English names, empty for the Chinese ones.
  final String label1En;

  /// See [label1En].
  final String label2En;

  /// The first tag is required.
  final bool required1;

  /// The second tag is required.
  final bool required2;

  /// Help under the tags.
  final String hint1;

  /// See [hint1].
  final String hint2;

  /// The posted names.
  final String name1;

  /// See [name1].
  final String name2;

  /// The most characters of each, 0 for no limit.
  final int max1;

  /// See [max1].
  final int max2;

  /// The tags of the thread edited, empty for a new one.
  final String value1;

  /// See [value1].
  final String value2;

  /// The posted names.
  Set<String> get names => {name1, name2};
}

/// The form of a forum (`op=form` of plugin 2.9.0): its templates, what the member may ask for a thread, the tags.
final class FormPostDefinition {
  /// Constructor.
  const FormPostDefinition({
    required this.uid,
    required this.formHash,
    required this.fid,
    required this.templates,
    this.guard = false,
    this.modBypass = false,
    this.price = const FormPostPrice(),
    this.bookTag,
    this.userTemplateMax = 30,
    this.userTemplateMaxLength = 0,
    this.drives = const [],
  });

  /// The form of the answer [json] (`ok` 1 with `api` and `templates`), null for anything else.
  static FormPostDefinition? fromJson(Map<String, dynamic> json) {
    // The plugin's own answer: `api` and the list of templates (the app API's post form has an `api` too).
    if (!formPostFlag(json['ok']) || formPostInt(json['api']) < 1 || json['templates'] is! List) {
      return null;
    }
    final templates = <FormPostTemplate>[];
    for (final t in json['templates'] is List ? json['templates'] as List : const <Object?>[]) {
      final template = FormPostTemplate.fromJson(t);
      if (template != null && template.fields.any((f) => f.isInput) && templates.every((e) => e.id != template.id)) {
        templates.add(template);
      }
    }
    final usertpl = tsdmAppMap(json['usertpl']);
    return FormPostDefinition(
      uid: formPostInt(json['uid']),
      formHash: formPostText(json['formhash']),
      fid: formPostInt(json['fid']),
      templates: templates,
      guard: formPostFlag(json['guard']),
      modBypass: formPostFlag(json['modbypass']),
      price: FormPostPrice.fromJson(json['price']),
      bookTag: FormPostBookTag.fromJson(json['booktag']),
      userTemplateMax: usertpl.containsKey('max') ? formPostInt(usertpl['max']) : 30,
      userTemplateMaxLength: formPostInt(usertpl['maxlen']),
      drives: [
        for (final d in json['drives'] is List ? json['drives'] as List : const <Object?>[]) ?FormPostDrive.fromJson(d),
      ],
    );
  }

  /// The account the form was served to.
  final int uid;

  /// The form hash of the session, posted with the preview, the reader and the member's templates.
  final String formHash;

  /// The forum.
  final int fid;

  /// The templates, in the forum's order; empty for a forum without a form.
  final List<FormPostTemplate> templates;

  /// A new thread without the form is refused.
  final bool guard;

  /// The member moderates the forum and may write without the form.
  final bool modBypass;

  /// The price.
  final FormPostPrice price;

  /// The tags the forum asks for, null for none.
  final FormPostBookTag? bookTag;

  /// The most templates of the member's own.
  final int userTemplateMax;

  /// The most characters of one of the member's own templates, 0 for no limit.
  final int userTemplateMaxLength;

  /// The drives the forum knows the addresses of (`drives`), in the order it looks for one; empty when the answer has
  /// none: no address is then a drive's.
  final List<FormPostDrive> drives;

  /// Whether there is anything for the app to draw.
  bool get isUsed => templates.isNotEmpty || bookTag != null;
}

/// An error the forum found in a form (`errors` of the preview): [key] the field, `_price` the price, empty for the
/// form as a whole.
final class FormPostError {
  /// Constructor.
  const FormPostError(this.key, this.message);

  /// The field.
  final String key;

  /// What the forum said.
  final String message;
}

/// The preview of a form (`formpost:preview`): the title and the post the forum would make of it.
final class FormPostPreview {
  /// Constructor.
  const FormPostPreview({
    required this.subject,
    required this.message,
    this.html = '',
    this.price = 0,
    this.errors = const [],
    this.hidden = const {},
  });

  /// The preview of the answer [json] (`ok` 1), null for anything else.
  static FormPostPreview? fromJson(Map<String, dynamic> json) {
    if (!formPostFlag(json['ok']) || json['subject'] == null && json['message'] == null) {
      return null;
    }
    return FormPostPreview(
      subject: formPostText(json['subject']),
      message: formPostText(json['message']),
      html: formPostText(json['html']),
      price: formPostInt(json['price']),
      errors: [
        for (final e in json['errors'] is List ? json['errors'] as List : const <Object?>[])
          if (e is Map && formPostText(e['msg']).isNotEmpty)
            FormPostError(formPostText(e['key']), formPostText(e['msg'])),
      ],
      hidden: formPostTextList(json['hidden']).toSet(),
    );
  }

  /// The title.
  final String subject;

  /// The post (BBCode).
  final String message;

  /// The post as the forum shows it.
  final String html;

  /// The price.
  final int price;

  /// What the forum refuses, the first field first; empty when the form may be posted.
  final List<FormPostError> errors;

  /// The fields the conditions hide.
  final Set<String> hidden;
}

/// What reading a product page (`formpost:fetch`) gave.
final class FormPostFetchResult {
  /// Constructor.
  const FormPostFetchResult({
    required this.fills,
    this.coverAid,
    this.srcToken = '',
    this.metaToken = '',
    this.warnings = const [],
    this.store = '',
    this.title = '',
    this.artist = '',
    this.coverNote = '',
    this.coverAttach = false,
  });

  /// The result of the answer [json] (`ok` 1), null for anything else.
  static FormPostFetchResult? fromJson(Map<String, dynamic> json) {
    if (!formPostFlag(json['ok'])) {
      return null;
    }
    final cover = tsdmAppMap(json['cover']);
    final aid = formPostInt(cover['aid']);
    final album = tsdmAppMap(json['album']);
    return FormPostFetchResult(
      fills: {
        for (final MapEntry(:key, :value) in tsdmAppMap(json['fills']).entries)
          if (value is List)
            key: formPostTextList(value)
          else if (value is String || value is num)
            key: formPostText(value),
      },
      // A cover the reader saved as the member's attachment, not bound to a post yet: posted with the thread.
      coverAid: formPostText(cover['mode']) == 'attach' && aid > 0 && !formPostFlag(cover['attached']) ? aid : null,
      srcToken: formPostText(tsdmAppMap(json['src'])['token']),
      metaToken: formPostText(tsdmAppMap(json['meta'])['token']),
      warnings: formPostTextList(json['warnings']).where((e) => e.trim().isNotEmpty).toList(),
      store: formPostText(album['store']),
      title: formPostText(album['title']),
      artist: formPostText(album['artist']),
      coverNote: formPostText(cover['note']).trim(),
      coverAttach: formPostText(cover['mode']) == 'attach',
    );
  }

  /// The values read, by field.
  final Map<String, Object> fills;

  /// The cover saved as an attachment, null for none.
  final int? coverAid;

  /// The signed product key, posted as `fp_src`.
  final String srcToken;

  /// The signed product data, posted as `fp_meta`.
  final String metaToken;

  /// What the reader warns of.
  final List<String> warnings;

  /// What was read: the store, the title, the artist.
  final String store;

  /// See [store].
  final String title;

  /// See [store].
  final String artist;

  /// What the reader says of the cover it chose, in the forum's words: a public cover of the same album used instead
  /// of the store's, or none found and the store's kept as an attachment or a link (plugin 1.6.2 for OTOTOY, 2.9.2 for
  /// every store). Empty when it says nothing: an older plugin, or the store's cover used as planned.
  final String coverNote;

  /// The cover was saved as an attachment (`mode` `attach`).
  final bool coverAttach;
}

/// One of the member's own templates of a multi-line field (`op=tpl_list`).
final class FormPostUserTemplate {
  /// Constructor.
  const FormPostUserTemplate({required this.id, required this.name, required this.content, this.fieldKey = ''});

  /// The template of the answer [json], null without an id.
  static FormPostUserTemplate? fromJson(Object? json) {
    final map = tsdmAppMap(json);
    final id = formPostInt(map['id']);
    if (id <= 0) {
      return null;
    }
    return FormPostUserTemplate(
      id: id,
      name: formPostText(map['name']),
      content: formPostText(map['content']),
      fieldKey: formPostText(map['fkey']),
    );
  }

  /// The id, posted as `utid`.
  final int id;

  /// The name.
  final String name;

  /// The text.
  final String content;

  /// The field it was saved from, empty when unknown.
  final String fieldKey;
}

/// What saving one of the member's templates gave (`op=tpl_save`).
sealed class FormPostTemplateSaved {
  const FormPostTemplateSaved();
}

/// Saved.
final class FormPostTemplateStored extends FormPostTemplateSaved {
  /// Constructor.
  const FormPostTemplateStored(this.item);

  /// The template as stored.
  final FormPostUserTemplate item;
}

/// Another template has the name: saved over it only with its [id].
final class FormPostTemplateNameTaken extends FormPostTemplateSaved {
  /// Constructor.
  const FormPostTemplateNameTaken(this.id, this.name, this.message);

  /// The template of that name.
  final int id;

  /// Its name as stored.
  final String name;

  /// What the forum said.
  final String message;
}

/// Refused: the member has as many templates as allowed ([full]), or anything else the forum said.
final class FormPostTemplateRefused extends FormPostTemplateSaved {
  /// Constructor.
  const FormPostTemplateRefused(this.message, {this.full = false});

  /// What the forum said.
  final String message;

  /// The member has as many templates as allowed.
  final bool full;
}
