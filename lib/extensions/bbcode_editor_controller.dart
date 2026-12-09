import 'dart:convert';
import 'dart:math';

import 'package:dart_bbcode_parser/dart_bbcode_parser.dart';
import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/bbcode/spoiler_normalizer.dart';

/// What leaves the editor for the forum, a template or the clipboard.
extension BBCodeEditorControllerForum on BBCodeEditorController {
  /// [toBBCode] with the nesting around block markers repaired, see [normalizeBlockMarkerNesting].
  String toForumBBCode() => normalizeBlockMarkerNesting(toBBCode());

  /// Insert a mention of [username] at the cursor (replacing the selection) and put the cursor after it.
  ///
  /// The same `bbcodeUserMention` embed the toolbar `@` button inserts, written straight into the document like that
  /// button does: a username is not BBCode, so it never goes through the parser, which would drop a chip whose name
  /// has an unclosed `[` (`x[y`). At send time `toOfficialMentions` turns the chip into the official `@username `.
  void insertMention(String username) {
    final position = selection.baseOffset;
    final length = selection.extentOffset - position;
    final delta = Delta()
      ..insert({
        'bbcodeUserMention': jsonEncode({'username': username}),
      });
    replaceText(position, length, delta, null);
    moveCursorToPosition(position + 1);
  }

  /// Insert the forum emoji [code] (`{:12_865:}`) at the cursor (replacing the selection) and put the cursor after it.
  ///
  /// The `bbcodeEmoji` embed the toolbar's emoji button inserts, written straight into the document like
  /// [insertMention] does: the BBCode parser leaves an emoji code as text.
  void insertEmoji(String code) {
    final position = selection.baseOffset;
    final length = selection.extentOffset - position;
    final delta = Delta()
      ..insert({
        'bbcodeEmoji': jsonEncode({'code': code}),
      });
    replaceText(position, length, delta, null);
    moveCursorToPosition(position + 1);
  }

  /// Insert [text] as it is (no BBCode is read from it) at the cursor, replacing the selection, and put the cursor
  /// after it; at the end of the document when the editor has no cursor yet.
  void insertTextAtCursor(String text) {
    if (text.isEmpty) {
      return;
    }
    final end = document.length - 1;
    final selected = selection;
    final hasCursor = selected.baseOffset >= 0 && selected.extentOffset >= 0;
    final position = hasCursor ? min(min(selected.baseOffset, selected.extentOffset), end) : end;
    final length = hasCursor ? min(max(selected.baseOffset, selected.extentOffset), end) - position : 0;
    // The text goes in as a String (not a raw Delta) so the insert rules run: a phrase of several lines keeps the quote,
    // list or code block of the line it lands in, and a toggled inline style covers all of it. Like the package's own
    // plain text insert, a carriage return is dropped.
    final plain = text.replaceAll('\r', '');
    if (plain.isEmpty) {
      return;
    }
    // The package would retain the toggled inline style over the whole text and trips on a line break in it: take the
    // style out of the insert and put it on the inserted range afterwards.
    final toggled = toggledStyle.attributes.values.where((a) => a.isInline).toList();
    toggledStyle = toggledStyle.removeAll(toggled.toSet());
    replaceText(position, length, plain, null);
    for (final attribute in toggled) {
      formatText(position, plain.length, attribute);
    }
    moveCursorToPosition(position + plain.length);
  }

  /// Put a kept draft back: the editor's own document [delta] (Quill delta JSON) when it loads, which keeps what BBCode
  /// does not carry, else [body] parsed into rich text ([parse], the editor's BBCode parser setting) or as raw text;
  /// the cursor goes to the end.
  ///
  /// [body] has its block markers' nesting repaired first either way ([normalizeBlockMarkerNesting]), as any post loaded
  /// into the editor has: the parser drops a spoiler's head that a style wraps, and the post would be sent broken. A
  /// draft comes without that document when it was written in the form of the forms plugin, or typed as a reply in a
  /// notification.
  void loadDraft(String body, {required bool parse, String? delta}) {
    var loaded = false;
    if (delta != null) {
      try {
        final json = jsonDecode(delta);
        if (json is List) {
          setDocumentFromJson(json);
          loaded = true;
        }
      } on Object catch (e) {
        talker.warning('editor: the kept document does not load, the text is parsed again: $e');
      }
    }
    if (!loaded) {
      loadText(normalizeBlockMarkerNesting(body), parse: parse);
    }
    moveCursorToEnd();
  }

  /// Put the BBCode [text] into the editor: parsed into rich text when [parse] (the editor's BBCode parser setting),
  /// else as raw text.
  ///
  /// A text the parser reads into what the editor cannot write back goes in as raw text instead: an image left open
  /// after a block (`[free][img]`, `[spoiler=x][img]`) becomes an image without a link, which the editor's writer
  /// refuses (it throws), so the page could neither show it nor send it. The text is the member's own (the post being
  /// edited, a draft without the editor's document, a post carried from another editor, the values of a form): kept
  /// as it was written.
  void loadText(String text, {required bool parse}) {
    if (parse) {
      setDocumentFromDelta(parseBBCodeTextToDelta(text));
      try {
        toBBCode();
        return;
      } on Object catch (e) {
        talker.warning('editor: the parsed text cannot be written back, loaded as raw text: $e');
      }
    }
    setDocumentFromRawText(text);
  }
}
