import 'dart:convert';
import 'dart:math';

import 'package:dart_bbcode_parser/dart_bbcode_parser.dart';
import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/bbcode/spoiler_normalizer.dart';
import 'package:tsdm_client/utils/logger.dart';

/// The head of an image with a height only as the editor's writer puts it: the `=` is missing (`[img0,300]`, while an
/// image with a width has `[img=400,0]` or `[img=400,300]`).
final _heightOnlyImageHead = RegExp(r'\[img0,(\d+)\]');

/// What leaves the editor for the forum, a template or the clipboard.
extension BBCodeEditorControllerForum on BBCodeEditorController {
  /// [toBBCode] as the forum reads it: the nesting around block markers repaired, see [normalizeBlockMarkerNesting],
  /// and an image with a height only (its width left to the forum, "auto" in the image dialog) given the `=` the
  /// writer leaves out.
  ///
  /// `[img0,300]` is no tag of the forum, which shows the code as text while the editor shows the image;
  /// `[img=0,300]` is an image 300 high, a side of 0 being one the forum leaves out of the tag. The head is looked for
  /// in the whole text, so one typed by hand (no image for the forum either) gets its `=` too.
  String toForumBBCode() =>
      normalizeBlockMarkerNesting(toBBCode()).replaceAllMapped(_heightOnlyImageHead, (m) => '[img=0,${m[1]}]');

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

  /// Run [edit] with none of its changes of the document asking for the keyboard.
  ///
  /// On a phone with the keyboard down flutter_quill's editor asks for it at each change (its `requestKeyboard`), and
  /// that takes the focus back to the editor when it has not got it: from a page opened on top, where what is typed
  /// next would go into the editor under it. [skipRequestKeyboard] skips one such request, so it is armed again after
  /// each change: an edit makes several (the cursor moved, the text put in, a toggled style put on it, the cursor after
  /// it). Taken down at the end, not left for the next request (a tap on the editor): with the keyboard up none was
  /// made.
  void editWithoutKeyboard(void Function() edit) {
    void armAgain() => skipRequestKeyboard = true;
    skipRequestKeyboard = true;
    addListener(armAgain);
    try {
      edit();
    } finally {
      removeListener(armAgain);
      skipRequestKeyboard = false;
    }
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
        // Not the document a FormatException quotes: the text of the draft.
        talker.warning('editor: the kept document does not load, the text is parsed again: ${errorWithoutQuote(e)}');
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
  /// edited, a draft without the editor's document, a post carried from another editor, the values of a form, the
  /// reply typed in the collapsed reply bar, a signature, a reply template, BBCode pasted or imported with the
  /// toolbar): kept as it was written.
  void loadText(String text, {required bool parse}) {
    if (parse) {
      final parsed = parseBBCodeTextToDelta(text);
      if (_writesBack(parsed)) {
        setDocumentFromDelta(parsed);
        return;
      }
    }
    setDocumentFromRawText(text);
  }

  /// Insert the BBCode [bbcode] at the cursor, replacing the selection, as the package's [BBCodeExt.insertBBCode] does:
  /// read into rich text, a carriage return dropped, the cursor left in front of it.
  ///
  /// A text the parser reads into what the editor cannot write back (see [loadText]) goes in as the text it is: one
  /// image without a link in the document and the whole editor can neither be shown nor sent, with everything the
  /// member wrote in it. Such a text can come from a reply template, the quotes of floors, a reply the page was opened
  /// with, or the address of a saved image.
  void insertBBCodeAtCursor(String bbcode) {
    final code = bbcode.replaceAll('\r', '');
    if (_writesBack(parseBBCodeTextToDelta(code))) {
      insertBBCode(code);
      return;
    }
    // A style toggled for what is typed next stays off the text: the controller would put it on the first character
    // of a Delta, and `[b][[/b]free][img]` is no longer what was written. (Moving the cursor drops the toggle anyway.)
    toggledStyle = toggledStyle.removeAll(toggledStyle.attributes.values.toSet());
    // A Delta, not a String: no insert rule reads the text, it goes in letter for letter.
    final position = selection.baseOffset;
    replaceText(position, selection.extentOffset - position, Delta()..insert(code), null);
    moveCursorToPosition(position);
  }
}

/// Whether the editor writes [parsed] (what the BBCode parser read from a text) back as BBCode.
///
/// Asked of a controller of its own: the editor on screen never holds a document it cannot write, not even for the
/// time of the check. What listens to it may read its BBCode at every change (the signature editor counts the length)
/// and would fail on that document.
bool _writesBack(Delta parsed) {
  final aside = buildBBCodeEditorController()..setDocumentFromDelta(parsed);
  try {
    aside.toBBCode();
    return true;
  } on Object catch (e) {
    talker.warning('editor: the parsed text cannot be written back, kept as raw text: $e');
    return false;
  } finally {
    aside.dispose();
  }
}
