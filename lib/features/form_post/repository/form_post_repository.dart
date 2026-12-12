import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:fpdart/fpdart.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';

/// An answer of the forum to a request of the forms plugin: the HTTP status and the body as it came (a JSON object
/// dio decoded, or text). Null when no answer came (no network, a timeout).
typedef FormPostHttp = ({int status, Object? data});

/// What asking the forum for its form gave ([FormPostRepository.probe]).
sealed class FormPostProbe {
  const FormPostProbe();
}

/// The form of the forum.
final class FormPostAvailable extends FormPostProbe {
  /// Constructor.
  const FormPostAvailable(this.definition);

  /// The form.
  final FormPostDefinition definition;
}

/// The forum has no form for the app, and said so: no plugin, one before 2.9.0, the plugin switched off. The forum's
/// own editor is used.
final class FormPostAbsent extends FormPostProbe {
  /// Constructor.
  const FormPostAbsent();
}

/// The question was not answered this time: no network, a timeout, an error status, another page (a maintenance page,
/// a sign-in page of a Wi-Fi), an answer that cannot be read. The forum may well have a form: the forum's own editor
/// is used meanwhile, and the question may be asked again.
final class FormPostUnanswered extends FormPostProbe {
  /// Constructor.
  const FormPostUnanswered();
}

/// The plugin refused the question (`ok` 0): [code] `login` (the session ended), `perm` (the member may not post
/// here), `arg`, `rate`…; [message] its words.
final class FormPostRefused extends FormPostProbe {
  /// Constructor.
  const FormPostRefused(this.code, this.message);

  /// The plugin's code.
  final String code;

  /// What the plugin said.
  final String message;
}

/// A request of the forms plugin was refused or could not be read: [message] what the forum said, empty when it said
/// nothing (no answer, an answer that is no JSON).
final class FormPostRequestFailed implements Exception {
  /// Constructor.
  const FormPostRequestFailed(this.message, {this.code = ''});

  /// What the forum said, empty when nothing.
  final String message;

  /// The plugin's code (`rate`, `arg`…), [FormPostRepository.timedOutCode] when its answer did not come in time,
  /// empty when none.
  final String code;

  @override
  String toString() => 'FormPostRequestFailed($code)';
}

/// The forms plugin of the forum (`formpost`, plugin 2.9.0): the form of a forum (`formpost:app`, `op=form`), the
/// preview of a form (`formpost:preview`), the product reader (`formpost:fetch`) and the member's own templates of a
/// multi-line field (`op=tpl_list`, `tpl_save`, `tpl_delete`, `tpl_use`).
///
/// Bound to the account the editor opened for: an answer for another account is [IdentityChangedException]. The
/// form hash comes with the form ([probe]); a write the forum refused for a stale form hash (the forum's HTTP 503
/// page, or `code: stale`) was not carried out, so it is sent once more with the form hash asked again.
final class FormPostRepository {
  /// Transports are injected so the plugin is tested without a forum.
  FormPostRepository({
    required int? Function() currentUid,
    required Future<FormPostHttp?> Function(String url) get,
    required Future<FormPostHttp?> Function(String url, Map<String, String> body) post,
  }) : _currentUid = currentUid,
       _ownerUid = currentUid(),
       _get = get,
       _post = post;

  /// The requests of [client]: every status an answer (the plugin's 404 page tells the plugin is missing, the
  /// forum's 503 page a stale form hash), a write sent once and without the app API's write mode, which would change
  /// the forum's answer. A product read waits [fetchTimeout]; a write whose answer did not come in time throws
  /// [FormPostRequestFailed] with [timedOutCode].
  factory FormPostRepository.network(NetClientProvider client, {required int? Function() currentUid}) {
    FormPostHttp? answer(Either<AppException, Response<dynamic>> result) => switch (result) {
      Right(:final value) => (status: value.statusCode ?? 0, data: value.data),
      Left(value: HttpRequestFailedException(:final statusCode?)) => (status: statusCode, data: null),
      Left() => null,
    };
    final fetchUrl = endpointUrl('fetch');
    return FormPostRepository(
      currentUid: currentUid,
      get: (url) async => answer(await client.get(url, options: Options(validateStatus: (_) => true)).run()),
      post: (url, body) async {
        final result = await client
            .postForm(
              url,
              data: body,
              tsdmAppJson: false,
              singleAttempt: true,
              acceptStatus: _errorStatuses,
              receiveTimeout: url == fetchUrl ? fetchTimeout : null,
            )
            .run();
        if (result case Left(value: HttpHandshakeFailedException(timedOut: true))) {
          throw const FormPostRequestFailed('', code: timedOutCode);
        }
        return answer(result);
      },
    );
  }

  static final Set<int> _errorStatuses = {for (var s = 400; s < 600; s++) s};

  /// How long a product read ([fetch]) is waited for. The plugin answers it only once it is done: its reads of the
  /// store's pages within 50 s, then the cover, all within the 90 s it gives itself; its own page waits 75 s. The
  /// Android client gives the same url this time on its own (`HttpClient.kt`).
  static const fetchTimeout = Duration(seconds: 95);

  /// The [FormPostRequestFailed.code] of a write whose answer did not come in time; a product read may still be going
  /// on at the forum, which keeps what it read (a read of the same page again is quick).
  static const timedOutCode = 'timeout';

  final int? Function() _currentUid;
  final int? _ownerUid;
  final Future<FormPostHttp?> Function(String url) _get;
  final Future<FormPostHttp?> Function(String url, Map<String, String> body) _post;

  /// The account for which the forum is taken to have no form ([probe]), and until when, in this run of the app.
  static ({int? uid, DateTime until})? _absent;

  /// The forums that refused a new thread of an account for lack of the form ([noteRequired]), in this run of the app:
  /// the account and the forum.
  static final _required = <(int?, String)>{};

  /// How long a forum without the form is not asked again.
  static const absentFor = Duration(hours: 1);

  /// The clock of [_absent].
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// Forget that the forum had no form: it refused a thread without the form (`isFormPostRequiredRefusal`), so the
  /// plugin is there.
  static void forgetAbsence() => _absent = null;

  /// See [forgetAbsence]; the forums that require the form ([noteRequired]) are forgotten too.
  @visibleForTesting
  static void resetAbsence() {
    forgetAbsence();
    _required.clear();
  }

  /// Forum [fid] refused a new thread of this account for lack of the form (`isFormPostRequiredRefusal`): the plugin
  /// is there ([forgetAbsence]), and the forum takes no ordinary thread without the form until the plugin says
  /// otherwise ([requiresForm]).
  void noteRequired(String fid) {
    forgetAbsence();
    _required.add((_ownerUid, fid));
  }

  /// Whether forum [fid] refused a new thread of this account for lack of the form ([noteRequired]) and the plugin has
  /// not said otherwise since: that it is not there ([FormPostAbsent]), or that the forum does not require its form
  /// (`guard` 0). No answer says nothing.
  bool requiresForm(String fid) => _required.contains((_ownerUid, fid));

  /// What the forum says when a plugin's page is not there (Simplified and Traditional Chinese, English): the plugin
  /// missing or off (`plugin_nonexistence`), or its file of the app's endpoint missing (`plugin_module_nonexistence`:
  /// a plugin before 2.9.0, whose files have no `app.inc.php`).
  static const pluginMissingTexts = [
    '插件不存在或已关闭',
    '插件不存在或已關閉',
    'Plugin does not exist or is disabled',
    '指定的插件模块文件',
    '指定的插件模塊文件',
    'The specified plugin module file',
  ];

  /// The form hash of the last form asked ([probe]).
  String _formHash = '';

  /// The forum the form was asked of.
  String _fid = '';

  /// The member's templates as last listed: the plugin limits how often the list is asked.
  List<FormPostUserTemplate>? _templates;

  /// The url of the plugin's endpoint [endpoint] (`app`, `preview`, `fetch`).
  static String endpointUrl(String endpoint) => '$baseUrl/plugin.php?id=formpost:$endpoint';

  bool get _isCurrent => _ownerUid != null && _ownerUid > 0 && _currentUid() == _ownerUid;

  /// The answer [data] as a JSON object, null when it is none.
  static Map<String, dynamic>? _json(Object? data) => tsdmAppAnswerJson(data);

  /// Ask the forum for the form of a new thread in forum [fid]; [en] for the plugin's words (a refusal) in English. The
  /// form is the same either way: the plugin's English (`en_out`) is of its messages only.
  ///
  /// The plugin is taken to be missing ([FormPostAbsent]) when the forum says so (its "plugin not found" page,
  /// [pluginMissingTexts]; the 404 of the plugin's file), or the plugin says it is off (`code: off`); then it is not
  /// asked again for [absentFor] in this run, for this account. Anything else that is not the form (no answer, an
  /// error status, another page — a maintenance page, a sign-in page of a Wi-Fi —, a refusal without a code, an answer
  /// that cannot be read) is [FormPostUnanswered]: nothing is remembered, the next question is asked.
  ///
  /// Throws [IdentityChangedException] when the account changed meanwhile, or the form was served to another one.
  Future<FormPostProbe> probe(String fid, {bool en = false}) async {
    final absent = _absent;
    if (absent != null && absent.uid == _ownerUid && now().isBefore(absent.until)) {
      return const FormPostAbsent();
    }
    if (!_isCurrent) {
      throw IdentityChangedException();
    }
    final answer = await _get(
      '${endpointUrl('app')}&op=form&fid=${Uri.encodeQueryComponent(fid)}${en ? '&fp_lang=en' : ''}',
    );
    if (!_isCurrent) {
      throw IdentityChangedException();
    }
    if (answer == null) {
      return const FormPostUnanswered();
    }
    final json = answer.status == 200 ? _json(answer.data) : null;
    if (json == null) {
      // The plugin's file missing (404) or the forum's page telling the plugin is not there: no API. Another page or
      // failure (a 5xx of a moment, a maintenance page) is no answer this time only.
      final data = answer.data;
      if (answer.status == 404 || (data is String && pluginMissingTexts.any(data.contains))) {
        _markAbsent();
        return const FormPostAbsent();
      }
      return const FormPostUnanswered();
    }
    if (!formPostFlag(json['ok'])) {
      final code = formPostText(json['code']);
      if (code == 'off') {
        _markAbsent();
        return const FormPostAbsent();
      }
      return code.isEmpty ? const FormPostUnanswered() : FormPostRefused(code, formPostText(json['error']));
    }
    final definition = FormPostDefinition.fromJson(json);
    if (definition == null) {
      return const FormPostUnanswered();
    }
    if (definition.uid != _ownerUid) {
      throw IdentityChangedException();
    }
    if (!definition.guard) {
      // The forum takes a thread without the form now, whatever it refused before.
      _required.remove((_ownerUid, fid));
    }
    _formHash = definition.formHash;
    _fid = fid;
    return FormPostAvailable(definition);
  }

  void _markAbsent() {
    _absent = (uid: _ownerUid, until: now().add(absentFor));
    // No plugin, no form to require: a member the forum refused before is not kept from sending.
    _required.removeWhere((entry) => entry.$1 == _ownerUid);
  }

  /// Post [body] (the form hash added) to [url] once; a stale form hash (the HTTP 503 page of the forum's own check,
  /// `_xss_check`, which answers before the plugin; the plugin's `code: stale`) asks the form again for a new one and
  /// posts once more. Another page (a 200 that is no JSON: a sign-in page of a Wi-Fi, a maintenance page) is no
  /// answer of the plugin, and no stale form hash.
  ///
  /// Throws [FormPostRequestFailed] when no answer came or none could be read, or the form asked again was refused
  /// (the session ended: the plugin's words and code, `login`); [IdentityChangedException] when the account changed.
  Future<Map<String, dynamic>> _write(String url, Map<String, String> body) async {
    for (var attempt = 0; ; attempt++) {
      if (!_isCurrent) {
        throw IdentityChangedException();
      }
      final answer = await _post(url, {...body, 'formhash': _formHash});
      if (!_isCurrent) {
        throw IdentityChangedException();
      }
      if (answer == null) {
        throw const FormPostRequestFailed('');
      }
      final json = answer.status == 200 ? _json(answer.data) : null;
      final stale = json == null ? answer.status == 503 : json['code'] == 'stale';
      if (stale && attempt == 0 && _fid.isNotEmpty) {
        // Not carried out: the form hash is asked again, in the language of the write. Refused then, the form hash
        // went stale with the session (the account logged out or its session ended): the plugin's refusal told, not a
        // failure without words.
        final again = await probe(_fid, en: body['fp_lang'] == 'en');
        if (again is FormPostRefused) {
          throw FormPostRequestFailed(again.message, code: again.code);
        }
        if (again is! FormPostAvailable) {
          throw FormPostRequestFailed(json == null ? '' : formPostText(json['error']), code: 'stale');
        }
        continue;
      }
      if (json == null) {
        throw const FormPostRequestFailed('');
      }
      return json;
    }
  }

  static Map<String, String> _lang(bool en) => en ? const {'fp_lang': 'en'} : const {};

  /// The preview of the values [fields] (`fp[…]`, `fp_price`) of template [template] for a new thread in forum [fid];
  /// [en] for the forum's words in English.
  ///
  /// Throws [FormPostRequestFailed] for a refusal (the template no longer offered, no permission) with the forum's
  /// words.
  Future<FormPostPreview> preview({
    required String fid,
    required int template,
    required List<(String, String)> fields,
    bool en = false,
  }) async {
    final json = await _write(endpointUrl('preview'), {
      'fp_preview': '1',
      'fid': fid,
      'tid': '0',
      'fp_tpl': '$template',
      for (final (name, value) in fields) name: value,
      ..._lang(en),
    });
    final preview = FormPostPreview.fromJson(json);
    if (preview == null) {
      throw FormPostRequestFailed(formPostText(json['error']), code: formPostText(json['code']));
    }
    return preview;
  }

  /// Read the product page [url] for template [template] in forum [fid]; [coverAids] the covers read before (the forum
  /// keeps them instead of saving the same again).
  ///
  /// Throws [FormPostRequestFailed] with the forum's words for a refusal (an address it does not read, too soon after
  /// the last, too many this hour).
  Future<FormPostFetchResult> fetch({
    required String fid,
    required int template,
    required String url,
    Iterable<int> coverAids = const [],
    bool en = false,
  }) async {
    final json = await _write(endpointUrl('fetch'), {
      'fid': fid,
      'tid': '0',
      'fp_tpl': '$template',
      'url': url,
      'cover_aids': coverAids.join(','),
      ..._lang(en),
    });
    final result = FormPostFetchResult.fromJson(json);
    if (result == null) {
      throw FormPostRequestFailed(formPostText(json['error']), code: formPostText(json['code']));
    }
    return result;
  }

  /// The member's own templates, newest used first; the list asked once and kept ([refresh] asks again, the list kept
  /// given when that fails).
  ///
  /// Throws [FormPostRequestFailed] when they could not be read.
  Future<List<FormPostUserTemplate>> userTemplates({bool refresh = false, bool en = false}) async {
    final kept = _templates;
    if (kept != null && !refresh) {
      return kept;
    }
    if (!_isCurrent) {
      throw IdentityChangedException();
    }
    final answer = await _get('${endpointUrl('app')}&op=tpl_list${en ? '&fp_lang=en' : ''}');
    if (!_isCurrent) {
      throw IdentityChangedException();
    }
    final json = answer != null && answer.status == 200 ? _json(answer.data) : null;
    if (json == null || !formPostFlag(json['ok'])) {
      if (kept != null) return kept;
      throw json == null
          ? const FormPostRequestFailed('')
          : FormPostRequestFailed(formPostText(json['error']), code: formPostText(json['code']));
    }
    return _templates = [
      for (final item in json['items'] is List ? json['items'] as List : const <Object?>[])
        ?FormPostUserTemplate.fromJson(item),
    ];
  }

  /// Save [content] as the member's template [name]: a new one ([id] 0), or over template [id] (renamed, or saved over
  /// the template of the same name the forum told, [FormPostTemplateNameTaken]); [fieldKey] the field it is from.
  Future<FormPostTemplateSaved> saveUserTemplate({
    required String name,
    required String content,
    int id = 0,
    String fieldKey = '',
    bool en = false,
  }) async {
    final json = await _write('${endpointUrl('app')}&op=tpl_save', {
      'utid': '$id',
      'name': name,
      'content': content,
      'fkey': fieldKey,
      ..._lang(en),
    });
    if (formPostFlag(json['ok'])) {
      final item = FormPostUserTemplate.fromJson(json['item']);
      if (item != null) {
        _keep(item);
        return FormPostTemplateStored(item);
      }
    }
    final message = formPostText(json['error']);
    final exists = formPostInt(json['exists']);
    if (exists > 0) {
      final known = _templates?.where((e) => e.id == exists).firstOrNull?.name;
      return FormPostTemplateNameTaken(exists, formPostText(json['exists_name']).ifEmpty(known ?? name), message);
    }
    return FormPostTemplateRefused(message, full: formPostFlag(json['full']));
  }

  void _keep(FormPostUserTemplate item) {
    final list = _templates;
    if (list != null) {
      _templates = [item, ...list.where((e) => e.id != item.id)];
    }
  }

  /// Delete the member's template [id].
  ///
  /// Throws [FormPostRequestFailed] with the forum's words when it was not deleted.
  Future<void> deleteUserTemplate(int id, {bool en = false}) async {
    final json = await _write('${endpointUrl('app')}&op=tpl_delete', {'utid': '$id', ..._lang(en)});
    if (!formPostFlag(json['ok'])) {
      throw FormPostRequestFailed(formPostText(json['error']), code: formPostText(json['code']));
    }
    _templates = _templates?.where((e) => e.id != id).toList();
  }

  /// Tell the forum template [id] was used (it lists the templates by their last use); a failure changes nothing.
  Future<void> noteUserTemplateUsed(int id) async {
    final list = _templates;
    final item = list?.where((e) => e.id == id).firstOrNull;
    if (list != null && item != null) {
      _templates = [item, ...list.where((e) => e.id != id)];
    }
    try {
      await _write('${endpointUrl('app')}&op=tpl_use', {'utid': '$id'});
    } on Object {
      // Only the order of the list.
    }
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
