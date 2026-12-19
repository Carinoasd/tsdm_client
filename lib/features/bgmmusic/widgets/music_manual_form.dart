import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/themes/app_themes.dart';

/// How sending a hand-typed form ended, for [BgmMusicManualForm.onSave].
enum BgmMusicManualSent {
  /// Carried out: the form may be sent again (another change of the release).
  done,

  /// Refused, nothing changed: the form may be sent again.
  refused,

  /// No answer that tells: the release may exist now. The form is not sent again until the member says they checked.
  unknown,
}

/// The form of a release typed in by hand (`mod.js` `manualForm`): the twelve fields of `op=manual` in the web form's
/// order, the medium and the kind as lists ([BgmMusicManual.medias], [BgmMusicManual.kinds]), and the save button.
///
/// The widget sends nothing itself: its button hands the form as typed to [onSave] (all twelve keys, as the plugin
/// replaces the whole release with them) and stays off until the future ends. The name is required and checked here
/// (the plugin's `no_name`), so [onSave] never gets a form without one. An address the plugin would drop without a
/// word (not http(s)) is told under its field before anything is sent.
///
/// A new release is created again by every send, so after [BgmMusicManualSent.unknown] the button stays off and a
/// note asks to check first; the member turns it on again by saying they did.
///
/// [initial] is read once: give the widget another key to start from another form.
class BgmMusicManualForm extends StatefulWidget {
  /// Constructor.
  const BgmMusicManualForm({
    required this.initial,
    required this.saveLabel,
    required this.onSave,
    this.enabled = true,
    this.onChanged,
    super.key,
  });

  /// What the fields start with (`op=thread`'s or `op=subject`'s `manual`).
  final BgmMusicManual initial;

  /// The text of the button.
  final String saveLabel;

  /// Send the form; how it ended decides whether it may be sent again.
  final Future<BgmMusicManualSent> Function(BgmMusicManual form) onSave;

  /// False while the page has another write on its way: the button is off.
  final bool enabled;

  /// Told the form as it is after every change of a field or a list, so that a page can ask before what was typed
  /// is left unsaved; null when the page does not ask.
  final ValueChanged<BgmMusicManual>? onChanged;

  /// Whether the plugin keeps [text] as an address (`from_manual` of ext.php: trimmed, `^https?://\S+$`); an empty
  /// one is simply none.
  static bool keepsAddress(String text) {
    final url = text.trim();
    return url.isEmpty || _address.hasMatch(url);
  }

  static final _address = RegExp(r'^https?://\S+$', caseSensitive: false);

  @override
  State<BgmMusicManualForm> createState() => _BgmMusicManualFormState();
}

class _BgmMusicManualFormState extends State<BgmMusicManualForm> {
  late final _name = TextEditingController(text: widget.initial.name);
  late final _nameCn = TextEditingController(text: widget.initial.nameCn);
  late final _artists = TextEditingController(text: widget.initial.artists);
  late final _date = TextEditingController(text: widget.initial.date);
  late final _url = TextEditingController(text: widget.initial.url);
  late final _image = TextEditingController(text: widget.initial.image);
  late final _label = TextEditingController(text: widget.initial.label);
  late final _catno = TextEditingController(text: widget.initial.catno);
  late final _tracks = TextEditingController(text: widget.initial.tracks);
  late final _summary = TextEditingController(text: widget.initial.summary);

  // A value the lists do not have is taken as none, as the plugin does.
  late String _media = BgmMusicManual.medias.contains(widget.initial.media) ? widget.initial.media : '';
  late String _kind = BgmMusicManual.kinds.contains(widget.initial.kind) ? widget.initial.kind : '';

  final _nameFocus = FocusNode(debugLabel: 'bgmmusic manual name');

  bool _nameMissing = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    for (final c in _controllers) {
      c.addListener(_changed);
    }
  }

  void _changed() => widget.onChanged?.call(_form);

  /// The last send had no answer that tells: not sent again until the member says they checked.
  bool _mustCheck = false;

  List<TextEditingController> get _controllers => [
    _name,
    _nameCn,
    _artists,
    _date,
    _url,
    _image,
    _label,
    _catno,
    _tracks,
    _summary,
  ];

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    _nameFocus.dispose();
    super.dispose();
  }

  BgmMusicManual get _form => BgmMusicManual(
    name: _name.text,
    nameCn: _nameCn.text,
    artists: _artists.text,
    date: _date.text,
    media: _media,
    kind: _kind,
    url: _url.text,
    image: _image.text,
    label: _label.text,
    catno: _catno.text,
    tracks: _tracks.text,
    summary: _summary.text,
  );

  Future<void> _save() async {
    if (_sending || _mustCheck || !widget.enabled) return;
    final form = _form;
    if (!form.hasName) {
      setState(() => _nameMissing = true);
      _nameFocus.requestFocus();
      return;
    }
    setState(() => _sending = true);
    var sent = BgmMusicManualSent.refused;
    try {
      sent = await widget.onSave(form);
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
          _mustCheck = sent == BgmMusicManualSent.unknown;
        });
      }
    }
  }

  String _mediaLabel(Translations t, String value) => switch (value) {
    '' => '—',
    'Digital' => t.bgmMusic.manual.mediaDigital,
    'Vinyl' => t.bgmMusic.manual.mediaVinyl,
    'Cassette' => t.bgmMusic.manual.mediaCassette,
    _ => value,
  };

  String _kindLabel(Translations t, String value) => switch (value) {
    'single' => t.bgmMusic.manual.kindSingle,
    'album' => t.bgmMusic.manual.kindAlbum,
    _ => t.bgmMusic.manual.kindAuto,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final tr = t.bgmMusic.manual;
    final theme = Theme.of(context);
    const border = OutlineInputBorder();
    Widget field(
      String key,
      TextEditingController controller,
      String label, {
      String? hint,
      String? error,
      int lines = 1,
      FocusNode? focus,
      TextInputType? type,
      ValueChanged<String>? onChanged,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        key: ValueKey('bgmmusic-manual-$key'),
        controller: controller,
        focusNode: focus,
        minLines: lines,
        maxLines: lines == 1 ? 1 : lines + 6,
        keyboardType: lines == 1 ? type : TextInputType.multiline,
        textInputAction: lines == 1 ? TextInputAction.next : TextInputAction.newline,
        decoration: InputDecoration(
          labelText: label,
          helperText: hint,
          helperMaxLines: 3,
          errorText: error,
          errorMaxLines: 3,
          border: border,
          isDense: true,
          alignLabelWithHint: true,
        ),
        onChanged: onChanged,
      ),
    );
    // The note of an address shows as soon as it is typed: the plugin would drop it without a word.
    String? address(TextEditingController c) => BgmMusicManualForm.keepsAddress(c.text) ? null : tr.notHttp;
    Widget choice(
      String key,
      String label,
      String value,
      List<String> values,
      String Function(String) text,
      ValueChanged<String> onChanged,
    ) => DropdownButtonFormField<String>(
      style: AppTheme.dropdownStyle(context),
      key: ValueKey('bgmmusic-manual-$key'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label, border: border, isDense: true),
      items: [
        for (final v in values)
          DropdownMenuItem(
            value: v,
            child: Text(text(v), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (v) {
        if (v == null) return;
        setState(() => onChanged(v));
        _changed();
      },
    );
    final off = _sending || _mustCheck || !widget.enabled;
    return Column(
      key: const ValueKey('bgmmusic-manual-form'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field(
          'name',
          _name,
          tr.name,
          focus: _nameFocus,
          error: _nameMissing ? t.bgmMusic.errors.noName : null,
          onChanged: (text) {
            if (_nameMissing && text.trim().isNotEmpty) setState(() => _nameMissing = false);
          },
        ),
        field('name_cn', _nameCn, tr.nameCn),
        field('artists', _artists, tr.artists, hint: tr.artistsHint),
        field('date', _date, tr.date, hint: tr.dateHint),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: choice(
                  'media',
                  tr.media,
                  _media,
                  BgmMusicManual.medias,
                  (v) => _mediaLabel(t, v),
                  (v) => _media = v,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: choice(
                  'kind',
                  tr.kind,
                  _kind,
                  BgmMusicManual.kinds,
                  (v) => _kindLabel(t, v),
                  (v) => _kind = v,
                ),
              ),
            ],
          ),
        ),
        field(
          'url',
          _url,
          tr.url,
          type: TextInputType.url,
          error: address(_url),
          onChanged: (_) => setState(() {}),
        ),
        field(
          'image',
          _image,
          tr.image,
          type: TextInputType.url,
          error: address(_image),
          onChanged: (_) => setState(() {}),
        ),
        field('label', _label, tr.label),
        field('catno', _catno, tr.catno),
        field('tracks', _tracks, tr.tracks, hint: tr.tracksHint, lines: 4),
        field('summary', _summary, tr.summary, lines: 3),
        if (_mustCheck)
          Card(
            key: const ValueKey('bgmmusic-manual-unknown'),
            color: theme.colorScheme.errorContainer,
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr.unknown, style: TextStyle(color: theme.colorScheme.onErrorContainer)),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(
                      key: const ValueKey('bgmmusic-manual-unlock'),
                      onPressed: () => setState(() => _mustCheck = false),
                      child: Text(tr.unlock),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton.icon(
            key: const ValueKey('bgmmusic-manual-save'),
            onPressed: off ? null : () => unawaited(_save()),
            icon: _sending
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.save_outlined),
            label: Text(widget.saveLabel),
          ),
        ),
      ],
    );
  }
}
