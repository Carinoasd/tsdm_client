part of 'exchange_message.dart';

// ---------------------------------------------------------------- tools (plugin 4.5.0)

const _exchangePage = 'home.php?mod=space&do=pm&filter=hhmsg';

/// The web page of the account's own mirrors: the fallback of [ExchangeMyMirrors].
String exchangeMyMirrorsWebUrl() => '$baseUrl/$_exchangePage&hhmine=1';

/// The web page of the rankings: the fallback of [ExchangeRanking].
String exchangeRankingWebUrl() => '$baseUrl/$_exchangePage&hhrank=1';

/// The web page of the dead-link reports the account received ([id] one of them, the list without).
String exchangeAlertsWebUrl([int? id]) =>
    '$baseUrl/$_exchangePage&hhalerts=1${id != null && id > 0 ? '&hhalert=$id' : ''}';

/// The web page of the moderators' management of the mirrors, tab [mode].
String exchangeStaffWebUrl([ExchangeStaffMode mode = ExchangeStaffMode.pending]) =>
    '$baseUrl/$_exchangePage&hhmanage=${mode.name}';

/// The web page of the history of the exchanged content of thread [tid] ([version] one of its versions).
String exchangeHistoryWebUrl(int tid, [int? version]) =>
    '$baseUrl/forum.php?mod=viewthread&tid=$tid&hhhistory=1${version != null && version > 0 ? '&hhversion=$version' : ''}';

/// The address of [url] when it opens as a link: an `http://` or `https://` address with a host.
bool _isWebLink(String url) {
  final uri = Uri.tryParse(url);
  return uri != null && {'http', 'https'}.contains(uri.scheme) && uri.host.isNotEmpty;
}

/// The counts of the mirrors of a thread or of an account, by where they stand (`approved`, `rejected`, `pending`).
@immutable
final class ExchangeMirrorTotals {
  /// Constructor.
  const ExchangeMirrorTotals({required this.approved, required this.rejected, required this.pending});

  /// The totals of [json], all 0 when it names none.
  factory ExchangeMirrorTotals.fromApi(Object? json) {
    final m = tsdmAppMap(json);
    return ExchangeMirrorTotals(
      approved: tsdmAppInt(m['approved']),
      rejected: tsdmAppInt(m['rejected']),
      pending: tsdmAppInt(m['pending']),
    );
  }

  /// Confirmed.
  final int approved;

  /// Cancelled (or revoked).
  final int rejected;

  /// Waiting.
  final int pending;

  @override
  bool operator ==(Object other) =>
      other is ExchangeMirrorTotals &&
      other.approved == approved &&
      other.rejected == rejected &&
      other.pending == pending;

  @override
  int get hashCode => Object.hash(approved, rejected, pending);
}

/// A mirror of a thread on its page (`exchange.mirrors.items`, plugin 4.5.0): a row of the web page's panel.
@immutable
final class ThreadExchangeMirrorItem {
  /// Constructor.
  const ThreadExchangeMirrorItem({
    required this.id,
    required this.provider,
    required this.status,
    required this.url,
    required this.note,
  });

  /// The row of [json], null when it names no mirror.
  static ThreadExchangeMirrorItem? fromApi(Map<String, dynamic> json) {
    final id = tsdmAppInt(json['id']);
    if (id <= 0) {
      return null;
    }
    return ThreadExchangeMirrorItem(
      id: id,
      provider: ExchangeSender.fromApi(json['buyer']),
      status: ExchangeMirrorStatus.of(json['status']),
      url: tsdmAppText(json['url']).trim(),
      note: tsdmAppText(json['note']).trim(),
    );
  }

  /// The mirror's id.
  final int id;

  /// Who submitted it.
  final ExchangeSender provider;

  /// Where it stands.
  final ExchangeMirrorStatus status;

  /// The download address.
  final String url;

  /// The extraction code or note, empty when none.
  final String note;

  @override
  bool operator ==(Object other) =>
      other is ThreadExchangeMirrorItem &&
      other.id == id &&
      other.provider == provider &&
      other.status == status &&
      other.url == url &&
      other.note == note;

  @override
  int get hashCode => Object.hash(id, provider, status, url, note);
}

/// The mirrors of a thread on its page (`exchange.mirrors`): the summary the web page's panel shows, and with plugin
/// 4.5.0 its rows and what the account may do with them.
@immutable
final class ThreadExchangeMirrors {
  /// Constructor.
  const ThreadExchangeMirrors({
    required this.totals,
    this.items = const [],
    this.more = false,
    this.author = false,
    this.manage = false,
  });

  /// The mirrors of [json], null when it is none (the account is neither the author nor a moderator of the forum).
  static ThreadExchangeMirrors? fromApi(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    return ThreadExchangeMirrors(
      totals: ExchangeMirrorTotals.fromApi(json),
      items: List.unmodifiable([for (final row in tsdmAppList(json['items'])) ?ThreadExchangeMirrorItem.fromApi(row)]),
      more: tsdmAppInt(json['more']) == 1,
      author: tsdmAppInt(json['author']) == 1,
      manage: tsdmAppInt(json['manage']) == 1,
    );
  }

  /// How many are confirmed, cancelled, waiting.
  final ExchangeMirrorTotals totals;

  /// The rows, the pending ones first (at most 50).
  final List<ThreadExchangeMirrorItem> items;

  /// There are more than [items].
  final bool more;

  /// The account is the thread's author: each row opens its review.
  final bool author;

  /// The account may manage the mirrors of the forum: the moderators' management opens.
  final bool manage;

  @override
  bool operator ==(Object other) =>
      other is ThreadExchangeMirrors &&
      other.totals == totals &&
      listEquals(other.items, items) &&
      other.more == more &&
      other.author == author &&
      other.manage == manage;

  @override
  int get hashCode => Object.hash(totals, Object.hashAll(items), more, author, manage);
}

/// What waits in each tab of the moderators' management of the mirrors (`staff` of the list, `tabs` of the page).
@immutable
final class ExchangeStaffTabs {
  /// Constructor.
  const ExchangeStaffTabs({required this.pending, required this.invalid});

  /// The tabs of [json], null when it is none.
  static ExchangeStaffTabs? fromApi(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    return ExchangeStaffTabs(pending: tsdmAppInt(json['pending']), invalid: tsdmAppInt(json['invalid']));
  }

  /// Mirrors waiting for a confirmation.
  final int pending;

  /// Confirmed mirrors reported dead and not repaired.
  final int invalid;

  /// Both.
  int get total => pending + invalid;

  @override
  bool operator ==(Object other) => other is ExchangeStaffTabs && other.pending == pending && other.invalid == invalid;

  @override
  int get hashCode => Object.hash(pending, invalid);
}

/// The header of an answer of the tools (`hhmsg_my_mirrors`, `hhmsg_ranking`…): the answer itself when it is page
/// [type] the plugin supports, null otherwise.
Map<String, dynamic>? _toolsAnswer(Map<String, dynamic>? json, String type) =>
    json == null || json['ok'] != 1 || json['type'] != type || json['supported'] != 1 ? null : json;

int _pageOf(Map<String, dynamic> json) {
  final page = tsdmAppInt(json['page']);
  return page > 0 ? page : 1;
}

/// A mirror the account submitted (`hhmsg_my_mirrors`).
@immutable
final class ExchangeMyMirror {
  /// Constructor.
  const ExchangeMyMirror({
    required this.id,
    required this.tid,
    required this.subject,
    required this.hhid,
    required this.url,
    required this.note,
    required this.linkable,
    required this.status,
    required this.created,
    required this.confirmed,
    required this.cancelReason,
    required this.cancelText,
  });

  /// The row of [json], null when it names no mirror.
  static ExchangeMyMirror? fromApi(Map<String, dynamic> json, {required num timeOffset}) {
    final id = tsdmAppInt(json['id']);
    if (id <= 0) {
      return null;
    }
    final url = tsdmAppText(json['url']).trim();
    final hhid = tsdmAppInt(json['hhid']);
    return ExchangeMyMirror(
      id: id,
      tid: tsdmAppInt(json['tid']),
      subject: tsdmAppText(json['subject']).trim(),
      hhid: hhid > 0 ? hhid : 0,
      url: url,
      note: tsdmAppText(json['note']).trim(),
      linkable: tsdmAppInt(json['linkable']) == 1 && _isWebLink(url),
      status: ExchangeMirrorStatus.of(json['status']),
      created: tsdmAppWallClockTime(json['created'], timeOffset),
      confirmed: tsdmAppWallClockTime(json['confirmed'], timeOffset),
      cancelReason: tsdmAppText(json['cancel_reason']),
      cancelText: tsdmAppText(json['cancel_text']).trim(),
    );
  }

  /// The mirror's id.
  final int id;

  /// The thread.
  final int tid;

  /// The thread's subject, empty when the thread is gone.
  final String subject;

  /// The account's exchange message of the thread, 0 when there is none: the row opens it, the thread otherwise.
  final int hhid;

  /// The download address.
  final String url;

  /// The extraction code or note, empty when none.
  final String note;

  /// [url] opens as a link (the web page's own check).
  final bool linkable;

  /// Where it stands.
  final ExchangeMirrorStatus status;

  /// When it was submitted, the forum's wall clock.
  final DateTime? created;

  /// When it was confirmed, the forum's wall clock; null unless confirmed.
  final DateTime? confirmed;

  /// Why it was cancelled (`earlier`, `invalid`, `expired`), empty otherwise.
  final String cancelReason;

  /// Why it was cancelled, as the forum words it; empty unless cancelled or revoked.
  final String cancelText;

  @override
  bool operator ==(Object other) =>
      other is ExchangeMyMirror &&
      other.id == id &&
      other.tid == tid &&
      other.subject == subject &&
      other.hhid == hhid &&
      other.url == url &&
      other.note == note &&
      other.linkable == linkable &&
      other.status == status &&
      other.created == created &&
      other.confirmed == confirmed &&
      other.cancelReason == cancelReason &&
      other.cancelText == cancelText;

  @override
  int get hashCode =>
      Object.hash(id, tid, subject, hhid, url, note, linkable, status, created, confirmed, cancelReason, cancelText);
}

/// The mirrors the account submitted (`hhmsg_my_mirrors`, `schema` 85), the latest first.
@immutable
final class ExchangeMyMirrors {
  /// Constructor.
  const ExchangeMyMirrors({
    required this.page,
    required this.pages,
    required this.totals,
    required this.mirrors,
    required this.counts,
    required this.viewerUid,
  });

  /// The list of [json]; null when it is no usable list (another answer, `supported 0`).
  static ExchangeMyMirrors? fromApi(Map<String, dynamic>? json) {
    final j = _toolsAnswer(json, 'hhmsg_my_mirrors');
    if (j == null || j['mirrors'] is! List) {
      return null;
    }
    final timeOffset = tsdmAppTimeOffset(j);
    return ExchangeMyMirrors(
      page: _pageOf(j),
      pages: tsdmAppInt(j['pages']),
      totals: ExchangeMirrorTotals.fromApi(j['totals']),
      mirrors: [for (final row in tsdmAppList(j['mirrors'])) ?ExchangeMyMirror.fromApi(row, timeOffset: timeOffset)],
      counts: ExchangeCounts.fromApi(j['counts']),
      viewerUid: tsdmAppInt(j['uid']),
    );
  }

  /// This page.
  final int page;

  /// How many pages there are.
  final int pages;

  /// How many are confirmed, cancelled, waiting (all of the account's, not this page's).
  final ExchangeMirrorTotals totals;

  /// The rows of this page.
  final List<ExchangeMyMirror> mirrors;

  /// The unread counts, null when the answer has none.
  final ExchangeCounts? counts;

  /// The account the answer was served to.
  final int viewerUid;

  /// There is a page after this one.
  bool get hasMore => page < pages;
}

/// A row of a ranking: a member, its place and its number.
@immutable
final class ExchangeRankEntry {
  /// Constructor.
  const ExchangeRankEntry({required this.rank, required this.member, required this.count, this.pending = 0});

  /// The row of [json] whose number is [countKey], null when it names no member.
  static ExchangeRankEntry? fromApi(Map<String, dynamic> json, String countKey) {
    final member = ExchangeSender.fromApi(json);
    if (member.uid <= 0) {
      return null;
    }
    return ExchangeRankEntry(
      rank: tsdmAppInt(json['rank']),
      member: member,
      count: tsdmAppInt(json[countKey]),
      pending: tsdmAppInt(json['pending']),
    );
  }

  /// The place.
  final int rank;

  /// Who.
  final ExchangeSender member;

  /// The number ranked: mirrors confirmed, confirmations given, mirrors that went dead.
  final int count;

  /// Mirrors waiting (the providers' ranking only).
  final int pending;

  @override
  bool operator ==(Object other) =>
      other is ExchangeRankEntry &&
      other.rank == rank &&
      other.member == member &&
      other.count == count &&
      other.pending == pending;

  @override
  int get hashCode => Object.hash(rank, member, count, pending);
}

/// The rankings (`hhmsg_ranking`, `schema` 86): the providers of mirrors, the authors confirming them, the mirrors
/// that went dead.
@immutable
final class ExchangeRanking {
  /// Constructor.
  const ExchangeRanking({
    required this.providers,
    required this.authors,
    required this.invalid,
    required this.counts,
    required this.viewerUid,
  });

  /// The rankings of [json]; null when they are no usable answer (another answer, `supported 0`).
  static ExchangeRanking? fromApi(Map<String, dynamic>? json) {
    final j = _toolsAnswer(json, 'hhmsg_ranking');
    if (j == null) {
      return null;
    }
    List<ExchangeRankEntry> rows(String key, String countKey) => [
      for (final row in tsdmAppList(j[key])) ?ExchangeRankEntry.fromApi(row, countKey),
    ];
    return ExchangeRanking(
      providers: rows('providers', 'approved'),
      authors: rows('authors', 'confirmed'),
      invalid: rows('invalid', 'invalid'),
      counts: ExchangeCounts.fromApi(j['counts']),
      viewerUid: tsdmAppInt(j['uid']),
    );
  }

  /// The providers of mirrors, by the mirrors confirmed.
  final List<ExchangeRankEntry> providers;

  /// The authors, by the mirrors they confirmed.
  final List<ExchangeRankEntry> authors;

  /// The providers, by their mirrors that went dead.
  final List<ExchangeRankEntry> invalid;

  /// The unread counts, null when the answer has none.
  final ExchangeCounts? counts;

  /// The account the answer was served to.
  final int viewerUid;
}

/// What a dead-link report is about.
enum ExchangeAlertKind {
  /// A mirror the account provided.
  mirror,

  /// The content of the account's thread itself.
  original,

  /// A kind the app does not know: shown, never handled from the app.
  unknown,
}

/// A dead-link report the account received (`hhmsg_alerts`).
@immutable
final class ExchangeAlertSummary {
  /// Constructor.
  const ExchangeAlertSummary({
    required this.id,
    required this.tid,
    required this.subject,
    required this.kind,
    required this.mirrorId,
    required this.reporter,
    required this.created,
    required this.resolved,
  });

  /// The row of [json], null when it names no report.
  static ExchangeAlertSummary? fromApi(Map<String, dynamic> json, {required num timeOffset}) {
    final id = tsdmAppInt(json['id']);
    if (id <= 0) {
      return null;
    }
    final kind = switch (tsdmAppText(json['kind'])) {
      'mirror' => ExchangeAlertKind.mirror,
      'original' => ExchangeAlertKind.original,
      _ => ExchangeAlertKind.unknown,
    };
    return ExchangeAlertSummary(
      id: id,
      tid: tsdmAppInt(json['tid']),
      subject: tsdmAppText(json['subject']).trim(),
      kind: kind,
      mirrorId: kind == ExchangeAlertKind.mirror ? tsdmAppInt(json['mirror_id']) : 0,
      reporter: ExchangeSender.fromApi(json['reporter']),
      created: tsdmAppWallClockTime(json['created'], timeOffset),
      resolved: tsdmAppInt(json['resolved']) == 1,
    );
  }

  /// The report's id.
  final int id;

  /// The thread.
  final int tid;

  /// The thread's subject, empty when the thread is gone.
  final String subject;

  /// What it is about.
  final ExchangeAlertKind kind;

  /// The mirror reported ([ExchangeAlertKind.mirror]), 0 otherwise.
  final int mirrorId;

  /// Who reported it.
  final ExchangeSender reporter;

  /// When, the forum's wall clock.
  final DateTime? created;

  /// Handled already.
  final bool resolved;

  @override
  bool operator ==(Object other) =>
      other is ExchangeAlertSummary &&
      other.id == id &&
      other.tid == tid &&
      other.subject == subject &&
      other.kind == kind &&
      other.mirrorId == mirrorId &&
      other.reporter == reporter &&
      other.created == created &&
      other.resolved == resolved;

  @override
  int get hashCode => Object.hash(id, tid, subject, kind, mirrorId, reporter, created, resolved);
}

/// The dead-link reports the account received (`hhmsg_alerts`, `schema` 87): the pending ones first.
@immutable
final class ExchangeAlerts {
  /// Constructor.
  const ExchangeAlerts({
    required this.page,
    required this.pages,
    required this.pending,
    required this.alerts,
    required this.counts,
    required this.viewerUid,
  });

  /// The list of [json]; null when it is no usable list (another answer, `supported 0`).
  static ExchangeAlerts? fromApi(Map<String, dynamic>? json) {
    final j = _toolsAnswer(json, 'hhmsg_alerts');
    if (j == null || j['alerts'] is! List) {
      return null;
    }
    final timeOffset = tsdmAppTimeOffset(j);
    return ExchangeAlerts(
      page: _pageOf(j),
      pages: tsdmAppInt(j['pages']),
      pending: tsdmAppInt(j['pending']),
      alerts: [for (final row in tsdmAppList(j['alerts'])) ?ExchangeAlertSummary.fromApi(row, timeOffset: timeOffset)],
      counts: ExchangeCounts.fromApi(j['counts']),
      viewerUid: tsdmAppInt(j['uid']),
    );
  }

  /// This page.
  final int page;

  /// How many pages there are.
  final int pages;

  /// How many are not handled yet.
  final int pending;

  /// The rows of this page.
  final List<ExchangeAlertSummary> alerts;

  /// The unread counts, null when the answer has none.
  final ExchangeCounts? counts;

  /// The account the answer was served to.
  final int viewerUid;

  /// There is a page after this one.
  bool get hasMore => page < pages;
}

/// The form handling a dead-link report (`repair`): the mirror's address and note corrected, or (the content itself)
/// the report marked repaired with nothing to fill in.
@immutable
final class ExchangeAlertRepairForm {
  const ExchangeAlertRepairForm._({
    required this.form,
    required this.urlField,
    required this.noteField,
    required this.url,
    required this.note,
    required this.urlMaxLength,
    required this.noteMaxLength,
  });

  /// The form of [json] handling report [alertId] of [kind]; null unless it posts to the page of that very report
  /// (`hhalerts=1&hhalert=<alertId>`) with that report's id and the repair flag in its fields, and (a mirror) names the
  /// fields of the address and the note.
  static ExchangeAlertRepairForm? fromApi(Object? json, {required int alertId, required ExchangeAlertKind kind}) {
    final form = ExchangeForm.fromApi(json, tools: true);
    if (form == null || kind == ExchangeAlertKind.unknown) {
      return null;
    }
    final query = form.uri.queryParameters;
    if (query['hhalerts'] != '1' ||
        query['hhalert'] != '$alertId' ||
        const ['hhid', 'hhreviews', 'hhsubmission', 'hhmanage', 'hhsort'].any(query.containsKey) ||
        form.fields['alertid'] != '$alertId' ||
        form.fields['hhalert_repair'] != '1') {
      return null;
    }
    final m = tsdmAppMap(json);
    if (kind == ExchangeAlertKind.original) {
      // The content itself: the web page's "repaired, mark it handled", the fixed fields only.
      return ExchangeAlertRepairForm._(
        form: form,
        urlField: null,
        noteField: null,
        url: '',
        note: '',
        urlMaxLength: 0,
        noteMaxLength: 0,
      );
    }
    final urlField = tsdmAppText(m['url_field']);
    final noteField = tsdmAppText(m['note_field']);
    if (!_formFieldName.hasMatch(urlField) ||
        !_formFieldName.hasMatch(noteField) ||
        urlField == noteField ||
        form.fields.containsKey(urlField) ||
        form.fields.containsKey(noteField)) {
      return null;
    }
    final values = tsdmAppMap(m['values']);
    final urlMax = tsdmAppInt(m['url_maxlength']);
    final noteMax = tsdmAppInt(m['note_maxlength']);
    return ExchangeAlertRepairForm._(
      form: form,
      urlField: urlField,
      noteField: noteField,
      url: tsdmAppText(values[urlField]),
      note: tsdmAppText(values[noteField]),
      urlMaxLength: urlMax > 0 ? urlMax : 2048,
      noteMaxLength: noteMax > 0 ? noteMax : 1000,
    );
  }

  /// The form.
  final ExchangeForm form;

  /// The field of the mirror's address; null for the content itself.
  final String? urlField;

  /// The field of the mirror's note; null for the content itself.
  final String? noteField;

  /// The mirror's address now.
  final String url;

  /// Its note now.
  final String note;

  /// The web page's limit of the address.
  final int urlMaxLength;

  /// The web page's limit of the note.
  final int noteMaxLength;

  /// The form takes a corrected address and note (a mirror); the content itself is only marked repaired.
  bool get fillsMirror => urlField != null && noteField != null;

  /// The body: with [url] and [note] for a mirror ([fillsMirror]), the fixed fields for the content itself.
  Map<String, String> body({String url = '', String note = ''}) =>
      fillsMirror ? form.body({urlField!: url, noteField!: note}) : form.body();

  @override
  bool operator ==(Object other) =>
      other is ExchangeAlertRepairForm &&
      other.form == form &&
      other.urlField == urlField &&
      other.noteField == noteField &&
      other.url == url &&
      other.note == note &&
      other.urlMaxLength == urlMaxLength &&
      other.noteMaxLength == noteMaxLength;

  @override
  int get hashCode => Object.hash(form, urlField, noteField, url, note, urlMaxLength, noteMaxLength);
}

/// A dead-link report the account received, with the form handling it (`hhmsg_alert`, `schema` 88).
@immutable
final class ExchangeAlertDetail {
  /// Constructor.
  const ExchangeAlertDetail({
    required this.alert,
    required this.url,
    required this.note,
    required this.repair,
    required this.counts,
    required this.viewerUid,
  });

  /// The report of [json]; null when it is no usable answer (another answer, `supported 0`).
  static ExchangeAlertDetail? fromApi(Map<String, dynamic>? json) {
    final j = _toolsAnswer(json, 'hhmsg_alert');
    if (j == null) {
      return null;
    }
    final m = tsdmAppMap(j['alert']);
    final alert = ExchangeAlertSummary.fromApi(m, timeOffset: tsdmAppTimeOffset(j));
    if (alert == null) {
      return null;
    }
    return ExchangeAlertDetail(
      alert: alert,
      url: alert.kind == ExchangeAlertKind.mirror ? tsdmAppText(m['url']).trim() : '',
      note: alert.kind == ExchangeAlertKind.mirror ? tsdmAppText(m['note']).trim() : '',
      repair: ExchangeAlertRepairForm.fromApi(j['repair'], alertId: alert.id, kind: alert.kind),
      counts: ExchangeCounts.fromApi(j['counts']),
      viewerUid: tsdmAppInt(j['uid']),
    );
  }

  /// The report.
  final ExchangeAlertSummary alert;

  /// The mirror's address now ([ExchangeAlertKind.mirror]), empty otherwise.
  final String url;

  /// Its note now, empty otherwise.
  final String note;

  /// The form handling it; null when the answer has none the app can send.
  final ExchangeAlertRepairForm? repair;

  /// The unread counts, null when the answer has none.
  final ExchangeCounts? counts;

  /// The account the answer was served to.
  final int viewerUid;
}

/// Whether the repair of a report sent with [url] and [note] (a mirror; null for the content itself) is what [after]
/// (the report read again) shows: true when it is handled with those values, false when not, null when it could not
/// be read.
bool? exchangeAlertRepaired(ExchangeAlertDetail? after, {String? url, String? note}) {
  if (after == null) {
    return null;
  }
  if (!after.alert.resolved) {
    return false;
  }
  return url == null || (after.url == url.trim() && after.note == (note ?? '').trim());
}

/// A tab of the moderators' management of the mirrors.
enum ExchangeStaffMode {
  /// Mirrors waiting for a confirmation.
  pending,

  /// Confirmed mirrors reported dead.
  invalid,
}

/// The order of the rows of the moderators' management.
enum ExchangeStaffSort {
  /// The longest waiting first.
  oldest,

  /// The latest first.
  newest,
}

/// A form of a row of the moderators' management (`forms.confirm`, `forms.revoke`): the row's id goes into
/// [mirrorField].
@immutable
final class ExchangeStaffRowForm {
  const ExchangeStaffRowForm._(this.form, this.mirrorField);

  /// The form of [json] for tab [mode] doing [operation]; null unless it posts to that tab's page
  /// (`hhmanage=<mode>`) with that operation in its fields and names the field of the row.
  static ExchangeStaffRowForm? fromApi(Object? json, {required ExchangeStaffMode mode, required String operation}) {
    final form = ExchangeForm.fromApi(json, tools: true);
    if (form == null) {
      return null;
    }
    final query = form.uri.queryParameters;
    final mirrorField = tsdmAppText(tsdmAppMap(json)['mirror_field']);
    if (query['hhmanage'] != mode.name ||
        const ['hhid', 'hhreviews', 'hhsubmission', 'hhalerts', 'hhalert'].any(query.containsKey) ||
        form.fields['operation'] != operation ||
        form.fields['hhmanage_submit'] != '1' ||
        !_formFieldName.hasMatch(mirrorField) ||
        form.fields.containsKey(mirrorField)) {
      return null;
    }
    return ExchangeStaffRowForm._(form, mirrorField);
  }

  /// The form.
  final ExchangeForm form;

  /// The field of the row's id.
  final String mirrorField;

  /// The body for row [id], with [filled].
  Map<String, String> body(int id, [Map<String, String> filled = const {}]) =>
      form.body({...filled, mirrorField: '$id'});

  @override
  bool operator ==(Object other) =>
      other is ExchangeStaffRowForm && other.form == form && other.mirrorField == mirrorField;

  @override
  int get hashCode => Object.hash(form, mirrorField);
}

/// The moderators' cancellation of a mirror waiting (`forms.cancel`): a row's id and a reason.
@immutable
final class ExchangeStaffCancelForm {
  const ExchangeStaffCancelForm._(this.row, this.reasons);

  /// The form of [json]; null unless it is the pending tab's cancellation ([ExchangeStaffRowForm.fromApi]) with
  /// reasons to choose from ([ExchangeCancelForm.fromApi]).
  static ExchangeStaffCancelForm? fromApi(Object? json) {
    final row = ExchangeStaffRowForm.fromApi(json, mode: ExchangeStaffMode.pending, operation: 'cancel');
    final reasons = ExchangeCancelForm.fromApi(json, tools: true);
    if (row == null || reasons == null || reasons.reasonField == row.mirrorField) {
      return null;
    }
    return ExchangeStaffCancelForm._(row, reasons);
  }

  /// The row's form.
  final ExchangeStaffRowForm row;

  /// The reasons and their field.
  final ExchangeCancelForm reasons;

  /// The body for row [id] cancelled for [reason].
  Map<String, String> body(int id, String reason) => row.body(id, {reasons.reasonField: reason});

  @override
  bool operator ==(Object other) => other is ExchangeStaffCancelForm && other.row == row && other.reasons == reasons;

  @override
  int get hashCode => Object.hash(row, reasons);
}

/// A row of the moderators' management of the mirrors.
@immutable
final class ExchangeStaffMirror {
  /// Constructor.
  const ExchangeStaffMirror({
    required this.id,
    required this.tid,
    required this.subject,
    required this.provider,
    required this.url,
    required this.note,
    required this.queued,
    required this.days,
    required this.overdue,
    required this.rewards,
    required this.rewardError,
    required this.priceBlocked,
    required this.canConfirm,
    required this.reports,
    required this.canRevoke,
  });

  /// The row of [json], null when it names no mirror.
  static ExchangeStaffMirror? fromApi(Map<String, dynamic> json, {required num timeOffset}) {
    final id = tsdmAppInt(json['id']);
    if (id <= 0) {
      return null;
    }
    return ExchangeStaffMirror(
      id: id,
      tid: tsdmAppInt(json['tid']),
      subject: tsdmAppText(json['subject']).trim(),
      provider: ExchangeSender.fromApi(json['buyer']),
      url: tsdmAppText(json['url']).trim(),
      note: tsdmAppText(json['note']).trim(),
      queued: tsdmAppWallClockTime(json['queued'], timeOffset),
      days: tsdmAppInt(json['days']),
      overdue: tsdmAppInt(json['overdue']) == 1,
      rewards: ExchangeReward.listOf(json['rewards']),
      rewardError: tsdmAppText(json['reward_error']).trim(),
      priceBlocked: tsdmAppInt(json['price_blocked']) == 1,
      canConfirm: tsdmAppInt(json['can_confirm']) == 1,
      reports: tsdmAppInt(json['reports']),
      canRevoke: tsdmAppInt(json['can_revoke']) == 1,
    );
  }

  /// The mirror's id.
  final int id;

  /// The thread.
  final int tid;

  /// The thread's subject.
  final String subject;

  /// Who submitted it.
  final ExchangeSender provider;

  /// The download address.
  final String url;

  /// The extraction code or note, empty when none.
  final String note;

  /// Since when it waits: submitted (pending), first reported dead and not handled (invalid).
  final DateTime? queued;

  /// Whole days it waits.
  final int days;

  /// It waits for more than 7 days.
  final bool overdue;

  /// Its reward: given when confirmed (pending), the one given (invalid).
  final List<ExchangeReward> rewards;

  /// The forum's words when the reward recorded with it is broken, empty otherwise.
  final String rewardError;

  /// The thread's price is below the forum's minimum for the mirror reward (pending).
  final bool priceBlocked;

  /// The web page offers the confirmation (pending).
  final bool canConfirm;

  /// Dead-link reports not handled yet (invalid).
  final int reports;

  /// The web page offers the cancellation taking the reward back (invalid).
  final bool canRevoke;

  @override
  bool operator ==(Object other) =>
      other is ExchangeStaffMirror &&
      other.id == id &&
      other.tid == tid &&
      other.subject == subject &&
      other.provider == provider &&
      other.url == url &&
      other.note == note &&
      other.queued == queued &&
      other.days == days &&
      other.overdue == overdue &&
      listEquals(other.rewards, rewards) &&
      other.rewardError == rewardError &&
      other.priceBlocked == priceBlocked &&
      other.canConfirm == canConfirm &&
      other.reports == reports &&
      other.canRevoke == canRevoke;

  @override
  int get hashCode => Object.hash(
    id,
    tid,
    subject,
    provider,
    url,
    note,
    queued,
    days,
    overdue,
    Object.hashAll(rewards),
    rewardError,
    priceBlocked,
    canConfirm,
    reports,
    canRevoke,
  );
}

/// A page of the moderators' management of the mirrors (`hhmsg_staff`, `schema` 89).
@immutable
final class ExchangeStaffPage {
  /// Constructor.
  const ExchangeStaffPage({
    required this.mode,
    required this.sort,
    required this.page,
    required this.pages,
    required this.tabs,
    required this.mirrors,
    required this.counts,
    required this.viewerUid,
    this.confirm,
    this.cancel,
    this.revoke,
  });

  /// The page of [json] asked for tab [mode]; null when it is no usable answer (another answer, `supported 0`, another
  /// tab). Only the forms of [mode] are taken, whatever the answer carries: confirm and cancel on the pending tab,
  /// revoke on the invalid one.
  static ExchangeStaffPage? fromApi(Map<String, dynamic>? json, {required ExchangeStaffMode mode}) {
    final j = _toolsAnswer(json, 'hhmsg_staff');
    if (j == null || j['mirrors'] is! List || tsdmAppText(j['mode']) != mode.name) {
      return null;
    }
    final timeOffset = tsdmAppTimeOffset(j);
    final forms = tsdmAppMap(j['forms']);
    final pending = mode == ExchangeStaffMode.pending;
    return ExchangeStaffPage(
      mode: mode,
      sort: tsdmAppText(j['sort']) == 'newest' ? ExchangeStaffSort.newest : ExchangeStaffSort.oldest,
      page: _pageOf(j),
      pages: tsdmAppInt(j['pages']),
      tabs: ExchangeStaffTabs.fromApi(j['tabs']) ?? const ExchangeStaffTabs(pending: 0, invalid: 0),
      mirrors: [for (final row in tsdmAppList(j['mirrors'])) ?ExchangeStaffMirror.fromApi(row, timeOffset: timeOffset)],
      counts: ExchangeCounts.fromApi(j['counts']),
      viewerUid: tsdmAppInt(j['uid']),
      confirm: pending ? ExchangeStaffRowForm.fromApi(forms['confirm'], mode: mode, operation: 'confirm') : null,
      cancel: pending ? ExchangeStaffCancelForm.fromApi(forms['cancel']) : null,
      revoke: pending ? null : ExchangeStaffRowForm.fromApi(forms['revoke'], mode: mode, operation: 'revoke'),
    );
  }

  /// The tab.
  final ExchangeStaffMode mode;

  /// The order.
  final ExchangeStaffSort sort;

  /// This page.
  final int page;

  /// How many pages there are.
  final int pages;

  /// What waits in each tab.
  final ExchangeStaffTabs tabs;

  /// The rows of this page.
  final List<ExchangeStaffMirror> mirrors;

  /// The unread counts, null when the answer has none.
  final ExchangeCounts? counts;

  /// The account the answer was served to.
  final int viewerUid;

  /// The confirmation of a row (pending), null when there is none.
  final ExchangeStaffRowForm? confirm;

  /// The cancellation of a row (pending), null when there is none.
  final ExchangeStaffCancelForm? cancel;

  /// The cancellation taking the reward back (invalid), null when there is none.
  final ExchangeStaffRowForm? revoke;

  /// There is a page after this one.
  bool get hasMore => page < pages;
}

/// Whether a write of the moderators on row [id] is what [after] (the same tab read again) shows: true when the row
/// is no longer there, false when it is, null when it could not be read.
bool? exchangeStaffRowGone(ExchangeStaffPage? after, int id) {
  if (after == null) {
    return null;
  }
  return !after.mirrors.any((m) => m.id == id);
}

/// What a version of an exchanged content is.
enum ExchangeHistoryKind {
  /// A copy of an older exchange message, the time of its edit not known.
  legacy,

  /// The content as it was found.
  observed,

  /// The content before an edit.
  beforeEdit,

  /// The content of an edit.
  edit,

  /// Another kind: [ExchangeHistoryVersion.label] tells it.
  other,
}

/// A version of the exchanged content of a thread.
@immutable
final class ExchangeHistoryVersion {
  /// Constructor.
  const ExchangeHistoryVersion({
    required this.id,
    required this.subject,
    required this.kind,
    required this.label,
    required this.editor,
    required this.captured,
  });

  /// The version of [json], null when it names none.
  static ExchangeHistoryVersion? fromApi(Object? json, {required num timeOffset}) {
    final m = tsdmAppMap(json);
    final id = tsdmAppInt(m['id']);
    if (id <= 0) {
      return null;
    }
    final editor = tsdmAppMap(m['editor']);
    final uid = tsdmAppInt(editor['uid']);
    return ExchangeHistoryVersion(
      id: id,
      subject: tsdmAppText(m['subject']).trim(),
      kind: switch (tsdmAppText(m['kind'])) {
        'legacy' => ExchangeHistoryKind.legacy,
        'observed' => ExchangeHistoryKind.observed,
        'before_edit' => ExchangeHistoryKind.beforeEdit,
        'edit' => ExchangeHistoryKind.edit,
        _ => ExchangeHistoryKind.other,
      },
      label: tsdmAppText(m['label']).trim(),
      editor: ExchangeSender(uid: uid > 0 ? uid : 0, name: tsdmAppText(editor['name']).trim(), avatarUrl: null),
      captured: tsdmAppWallClockTime(m['captured'], timeOffset),
    );
  }

  /// The version's id.
  final int id;

  /// The thread's subject then.
  final String subject;

  /// What it is.
  final ExchangeHistoryKind kind;

  /// What it is, as the forum words it.
  final String label;

  /// Who edited it; no name when not known (collected by the forum).
  final ExchangeSender editor;

  /// When it was kept, the forum's wall clock.
  final DateTime? captured;

  @override
  bool operator ==(Object other) =>
      other is ExchangeHistoryVersion &&
      other.id == id &&
      other.subject == subject &&
      other.kind == kind &&
      other.label == label &&
      other.editor == editor &&
      other.captured == captured;

  @override
  int get hashCode => Object.hash(id, subject, kind, label, editor, captured);
}

/// The history of the exchanged content of a thread (`hhmsg_history`, `schema` 90): its versions, and the text of the
/// one chosen.
@immutable
final class ExchangeHistory {
  /// Constructor.
  const ExchangeHistory({
    required this.tid,
    required this.subject,
    required this.page,
    required this.pages,
    required this.current,
    required this.versions,
    required this.selected,
    required this.message,
    required this.viewerUid,
  });

  /// The history of [json], the answer of the thread page asked with `hhhistory=1`.
  factory ExchangeHistory.fromApi(Map<String, dynamic> json) {
    final timeOffset = tsdmAppTimeOffset(json);
    final selected = json['selected'] is Map<String, dynamic>
        ? ExchangeHistoryVersion.fromApi(json['selected'], timeOffset: timeOffset)
        : null;
    final current = tsdmAppInt(json['current']);
    return ExchangeHistory(
      tid: tsdmAppInt(json['tid']),
      subject: tsdmAppText(json['subject']).trim(),
      page: _pageOf(json),
      pages: tsdmAppInt(json['pages']),
      current: current > 0 ? current : 0,
      versions: [
        for (final row in tsdmAppList(json['versions'])) ?ExchangeHistoryVersion.fromApi(row, timeOffset: timeOffset),
      ],
      selected: selected,
      message: selected == null ? '' : tsdmAppText(tsdmAppMap(json['selected'])['message']),
      viewerUid: tsdmAppInt(json['uid']),
    );
  }

  /// The thread.
  final int tid;

  /// The thread's subject.
  final String subject;

  /// The page of [versions].
  final int page;

  /// How many pages of versions there are.
  final int pages;

  /// The current version, 0 when there is none.
  final int current;

  /// The versions of this page.
  final List<ExchangeHistoryVersion> versions;

  /// The version chosen ([current] unless another was asked for); null when there is none at all.
  final ExchangeHistoryVersion? selected;

  /// Its text, the forum's Discuz! code as it was kept; empty when there is none.
  final String message;

  /// The account the answer was served to.
  final int viewerUid;

  /// There is a page of versions after this one.
  bool get hasMore => page < pages;
}
