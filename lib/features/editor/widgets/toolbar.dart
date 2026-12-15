import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard;
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/extensions/date_time.dart';
import 'package:tsdm_client/features/custom_emoji/widgets/custom_emoji_grid.dart';
import 'package:tsdm_client/features/editor/utils/custom_image_input.dart';
import 'package:tsdm_client/features/editor/widgets/color_bottom_sheet.dart';
import 'package:tsdm_client/features/editor/widgets/emoji_bottom_sheet.dart';
import 'package:tsdm_client/features/editor/widgets/image_dialog.dart';
import 'package:tsdm_client/features/editor/widgets/quick_phrases_sheet.dart';
import 'package:tsdm_client/features/editor/widgets/url_dialog.dart';
import 'package:tsdm_client/features/editor/widgets/username_picker_dialog.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/utils/bbcode/spoiler_normalizer.dart';
import 'package:tsdm_client/utils/clipboard.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/platform.dart';
import 'package:tsdm_client/utils/show_bottom_sheet.dart';
import 'package:tsdm_client/utils/show_toast.dart';
import 'package:tsdm_client/widgets/app_surface.dart';

/// Representing all features types.
enum EditorFeatures {
  /// Bold in text style.
  bold,

  /// Italic in text style.
  italic,

  /// Underline in text style.
  underline,

  /// Strikethrough in text style.
  strikethrough,

  /// Font family in text style.
  fontFamily,

  /// Font size in text style.
  fontSize,

  /// Superscript in text style.
  superscript,

  /// Text color in text style.
  color,

  /// Background color in text style.
  backgroundColor,

  /// Clear text format button.
  clearFormat,

  /// Emoji.
  emoji,

  /// Url link.
  url,

  /// Url for online pictures.
  image,

  /// Mention user aka "@".
  userMention,

  /// Undo button.
  undo,

  /// Redo button.
  redo,

  /// Align left
  alignLeft,

  /// Align center
  alignCenter,

  /// Align right
  alignRight,

  /// ```console
  /// 1.
  /// 2.
  /// ```
  orderedList,

  /// ```console
  /// *.
  /// *.
  /// ```
  bulletList,

  /// Multiline code.
  codeBlock,

  /// Quote code.
  quoteBlock,

  /// Quick phrases picked from the user's own list.
  quickPhrases,

  /// Cut clipboard.
  cut,

  /// Copy clipboard.
  copy,

  /// Paste clipboard.
  paste,

  /// Free area.
  free,
}

/// Toolbar for the bbcode editor.
class EditorToolbar extends StatelessWidget with LoggerMixin {
  /// Constructor.
  const EditorToolbar({
    required this.bbcodeController,
    this.disabledFeatures = const {},
    this.afterButtonPressed,
    this.editorFocusNode,
    this.applyDocumentMetadata,
    this.collectDocumentMetadata,
    this.sendCustomEmoji,
    super.key,
  });

  /// Controller of the editor.
  final BBCodeEditorController bbcodeController;

  /// All editor features to disable.
  ///
  /// All [EditorFeatures] exist in this list will be disabled and the
  /// corresponding widget will NOT be invisible.
  final Set<EditorFeatures> disabledFeatures;

  /// Callback when button pressed.
  final VoidCallback? afterButtonPressed;

  /// The focus node shared with editor.
  ///
  /// Use This field to update editor focus state.
  final FocusNode? editorFocusNode;

  /// Optional callback function, collect document metadata info from UI.
  ///
  /// Use this function to send quill delta json document metadata from outside
  /// toolbar.
  final EditorDocumentMetadata Function()? collectDocumentMetadata;

  /// Optional callback function, apply document metadata on UI.
  ///
  /// Use this function to update UI with values in metadata.
  final void Function(EditorDocumentMetadata metadata)? applyDocumentMetadata;

  /// Sends a custom emoji as an attachment of the post, null where the editor cannot upload: the emoji picker offers
  /// the custom emoji packs only with it.
  final CustomEmojiSender? sendCustomEmoji;

  bool _hasFeature(EditorFeatures feature) => !disabledFeatures.contains(feature);

  /// The callback function when portation button is clicked.
  ///
  /// Show a bottom sheet provides (copy/paste + import/export) -> (bbcode/quill delta)
  ///
  /// To support versioned quill delta document files, provides optional parameters:
  ///
  /// * [collectMetadata] callback function that provides document metadata to
  ///   save in the quill delta document. Caller may use this parameter where
  ///   UI have document metadata.
  /// * [applyMetadata] callback function to apply document metadata on UI. Caller
  ///   may use this parameter where updating metadata in UI is needed.
  ///
  /// No matter [collectMetadata] and [applyMetadata] are provided or not, the exported
  /// quill delta document will always in the latest format, not orignial quill delta json.
  Future<void> _onPortationButtonClicked(
    BuildContext context,
    BBCodeEditorController controller, {
    EditorDocumentMetadata Function()? collectMetadata,
    void Function(EditorDocumentMetadata)? applyMetadata,
  }) async {
    final tr = context.t.postEditPage.portation;

    // The two warnings scroll with the actions (they used to sit in a fixed 110 px top bar that clipped them with a
    // large font), then the actions grouped by format: BBCode keeps the content only, Quill Delta the options too.
    await showCustomBottomSheet<void>(
      title: tr.title,
      context: context,
      childrenBuilder: (_) => [
        Padding(
          padding: edgeInsetsL12R12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppNoticeBanner(tone: AppNoticeTone.warning, icon: Icons.warning_outlined, message: tr.tip),
              sizedBoxW8H8,
              AppNoticeBanner(message: tr.typesTip),
              const AppSectionHeader('BBCode', icon: Icons.code_outlined, padding: EdgeInsets.only(top: 16, bottom: 4)),
            ],
          ),
        ),
        ListTile(
          leading: const Icon(Icons.copy_outlined),
          title: Text(tr.copyBBCode),
          onTap: () async {
            await setClipboardText(controller.toForumBBCode());
            if (!context.mounted) {
              return;
            }
            showSnackBar(context: context, message: context.t.general.copiedToClipboard);
            Navigator.of(context).pop();
          },
        ),
        ListTile(
          leading: const Icon(Icons.content_paste_outlined),
          title: Text(tr.pasteBBCode),
          onTap: () async {
            final bbcode = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
            if (bbcode == null) {
              return;
            }
            try {
              controller.loadText(bbcode.replaceAll('\r', ''), parse: true);
            } on Exception catch (e, st) {
              error('failed to paste bbcode: exception thrown');
              handleRaw(e, st);
              return;
            }

            if (!context.mounted) {
              return;
            }
            Navigator.of(context).pop();
          },
        ),
        ListTile(
          leading: const Icon(Icons.save_alt_outlined),
          title: Text(tr.exportBBCode),
          onTap: () async {
            await _exportFile(context, 'bbcode_', 'txt', controller.toForumBBCode());
            if (!context.mounted) {
              return;
            }
            Navigator.of(context).pop();
          },
        ),
        ListTile(
          leading: const Icon(Icons.file_open_outlined),
          title: Text(tr.importBBCode),
          onTap: () async {
            final data = await _importFile(context, ['txt']);
            if (data == null) {
              return;
            }
            if (!context.mounted) {
              return;
            }
            try {
              controller.loadText(normalizeBlockMarkerNesting(data.replaceAll('\r', '')), parse: true);
            } on Exception catch (e, st) {
              error('failed to import bbcode: exception thrown');
              handleRaw(e, st);
              return;
            }
            Navigator.of(context).pop();
          },
        ),
        const Padding(
          padding: edgeInsetsL12R12,
          child: AppSectionHeader(
            'Quill Delta',
            icon: Icons.data_object_outlined,
            padding: EdgeInsets.only(top: 16, bottom: 4),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.copy_outlined),
          title: Text(tr.copyQuilllDelta),
          onTap: () async {
            final data = EditorDocument.build(collectMetadata?.call(), controller.toQuillDeltaJson());
            await setClipboardText(data.toJson());
            if (!context.mounted) {
              return;
            }
            showSnackBar(context: context, message: context.t.general.copiedToClipboard);
            Navigator.of(context).pop();
          },
        ),
        ListTile(
          leading: const Icon(Icons.content_paste_outlined),
          title: Text(tr.pasteQuillDelta),
          onTap: () async {
            final data = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
            if (data == null) {
              return;
            }
            try {
              final d = jsonDecode(data.replaceAll('\r', ''));
              // What jsonDecode gives is never a List<Map<String, dynamic>>: its lists are List<dynamic>.
              if (d is List<dynamic>) {
                // Not versioned.
                final delta = Delta.fromJson(d);
                controller.setDocumentFromDelta(delta);
              } else if (d is Map<String, dynamic>) {
                // Versioned.
                final doc = EditorDocumentMapper.fromMap(d);
                applyMetadata?.call(doc.metadata);
                final delta = Delta.fromJson(doc.operations);
                controller.setDocumentFromDelta(delta);
              } else {
                throw FormatException('invalid quill delta document type ${d.runtimeType}');
              }
            } on FormatException catch (e) {
              // Not the text it quotes: what the clipboard held, anything the user copied.
              error('failed to paste quill delta: ${errorWithoutQuote(e)}');
              return;
            } on Object catch (e) {
              // A list or a map that is no document: what reads it throws (a TypeError, an ArgumentError, a
              // MapperException). Named by its type alone: a MapperException may quote a value it could not read.
              // Logged and the sheet left open, rather than left uncaught.
              error('failed to paste quill delta: ${errorWithoutQuote(e)}');
              return;
            }

            if (!context.mounted) {
              return;
            }
            Navigator.of(context).pop();
          },
        ),
        ListTile(
          leading: const Icon(Icons.save_alt_outlined),
          title: Text(tr.exportQuillDelta),
          onTap: () async {
            final data = EditorDocument.build(collectMetadata?.call(), controller.toQuillDeltaJson());
            await _exportFile(context, 'quilldata_', 'json', data.toJson());
            if (!context.mounted) {
              return;
            }
            Navigator.of(context).pop();
          },
        ),
        ListTile(
          leading: const Icon(Icons.file_open_outlined),
          title: Text(tr.importQuillDelta),
          onTap: () async {
            final data = await _importFile(context, ['json']);
            if (data == null) {
              return;
            }
            if (!context.mounted) {
              return;
            }

            try {
              final d = jsonDecode(data.replaceAll('\r', ''));
              if (d is List<dynamic>) {
                // Not versioned.
                final delta = Delta.fromJson(d);
                controller.setDocumentFromDelta(delta);
              } else if (d is Map<String, dynamic>) {
                // Versioned.
                final doc = EditorDocumentMapper.fromMap(d);
                applyMetadata?.call(doc.metadata);
                final delta = Delta.fromJson(doc.operations);
                controller.setDocumentFromDelta(delta);
              } else {
                throw FormatException('invalid quill delta document type ${d.runtimeType}');
              }
            } on FormatException catch (e) {
              // Not the text it quotes: the start of the file picked.
              error('failed to import quill delta: ${errorWithoutQuote(e)}');
              return;
            } on Object catch (e) {
              // A list or a map that is no document: what reads it throws (a TypeError, an ArgumentError, a
              // MapperException). Named by its type alone: a MapperException may quote a value it could not read.
              // Logged and the sheet left open, rather than left uncaught.
              error('failed to import quill delta: ${errorWithoutQuote(e)}');
              return;
            }
            Navigator.of(context).pop();
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final toolbar = BBCodeEditorToolbar(
      afterButtonPressed: afterButtonPressed,
      focusNode: editorFocusNode,
      controller: bbcodeController,
      emojiPicker: (context) async {
        final picked = await showEmojiPicker(context, sendCustomEmoji: sendCustomEmoji);
        // A saved image sticker (#5) is BBCode, not an emoji code: insert it here and give the package nothing.
        if (isCustomImageBBCode(picked)) {
          bbcodeController.insertBBCodeAtCursor(picked!);
          return null;
        }
        // A custom emoji is an attachment: its code goes in as text, as the uploads of the editor do.
        if (isCustomEmojiBBCode(picked)) {
          bbcodeController.insertTextAtCursor(picked!);
          return null;
        }
        return picked;
      },
      colorPicker: (context, initialColor) async => showColorPicker(context, initialColor, PickerType.foreground),
      urlPicker: (context, url, description) async => showUrlPicker(context, url: url, description: description),
      backgroundColorPicker: (context, initialColor) async =>
          showColorPicker(context, initialColor, PickerType.background),
      imagePicker: (context, url, width, height) => showImagePicker(context, url: url, width: width, height: height),
      usernamePicker: showUsernamePickerDialog,
      onPortationButtonClicked: (_, controller) async => _onPortationButtonClicked(
        context,
        controller,
        collectMetadata: collectDocumentMetadata,
        applyMetadata: applyDocumentMetadata,
      ),
      // Features.
      showUndo: _hasFeature(EditorFeatures.undo),
      showRedo: _hasFeature(EditorFeatures.redo),
      showFontFamily: _hasFeature(EditorFeatures.fontFamily),
      showFontSize: _hasFeature(EditorFeatures.fontSize),
      showBoldButton: _hasFeature(EditorFeatures.bold),
      showItalicButton: _hasFeature(EditorFeatures.italic),
      showUnderlineButton: _hasFeature(EditorFeatures.underline),
      showStrikethroughButton: _hasFeature(EditorFeatures.strikethrough),
      showSuperscriptButton: _hasFeature(EditorFeatures.superscript),
      showColorButton: _hasFeature(EditorFeatures.color),
      showBackgroundColorButton: _hasFeature(EditorFeatures.backgroundColor),
      showClearFormatButton: _hasFeature(EditorFeatures.clearFormat),
      showImageButton: _hasFeature(EditorFeatures.image),
      showEmojiButton: _hasFeature(EditorFeatures.emoji),
      showLeftAlignButton: _hasFeature(EditorFeatures.alignLeft),
      showCenterAlignButton: _hasFeature(EditorFeatures.alignCenter),
      showRightAlignButton: _hasFeature(EditorFeatures.alignRight),
      showOrderedListButton: _hasFeature(EditorFeatures.orderedList),
      showBulletListButton: _hasFeature(EditorFeatures.bulletList),
      showUrlButton: _hasFeature(EditorFeatures.url),
      showCodeBlockButton: _hasFeature(EditorFeatures.codeBlock),
      showQuoteBlockButton: _hasFeature(EditorFeatures.quoteBlock),
      showClipboardCutButton: _hasFeature(EditorFeatures.cut),
      showClipboardCopyButton: _hasFeature(EditorFeatures.copy),
      showClipboardPasteButton: _hasFeature(EditorFeatures.paste),
      showUserMentionButton: _hasFeature(EditorFeatures.userMention),
      showFree: _hasFeature(EditorFeatures.free),
    );

    // The package builds plain Material icon buttons (IconButton, IconButton.filled while a style is on): give them the
    // rounded shape of the app's inner blocks instead of circles, sizes and touch targets unchanged. Only the look
    // changes, every button keeps its action and feature switch.
    final themed = IconButtonTheme(
      data: IconButtonThemeData(
        style: IconButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(appInnerRadius)),
        ),
      ),
      child: toolbar,
    );

    // The quick phrases button sits at the end of the first row: the wrapped rows below keep starting at the left edge.
    final withPhrases = _hasFeature(EditorFeatures.quickPhrases)
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: themed),
              IconButton(
                key: const ValueKey('editor-quick-phrases'),
                icon: Icon(MdiIcons.textBoxMultipleOutline),
                tooltip: context.t.bbcodeEditor.quickPhrases.title,
                style: IconButton.styleFrom(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(appInnerRadius)),
                ),
                onPressed: () async {
                  await showQuickPhrases(context, bbcodeController, focusNode: editorFocusNode);
                  afterButtonPressed?.call();
                },
              ),
            ],
          )
        : themed;

    if (isMobile) {
      return Column(mainAxisSize: MainAxisSize.min, children: [withPhrases, sizedBoxW24H24]);
    }

    return withPhrases;
  }
}

Future<String?> _importFile(BuildContext context, List<String> exts) async {
  final result = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: exts);
  if (result == null) {
    return null;
  }
  try {
    return await File(result.files.single.path!).readAsString();
  } on FileSystemException catch (e) {
    // Not uncaught, whose log names the file picked: the user's own file name under their home directory.
    talker.warning('editor: the file picked can not be read: ${errorWithoutQuote(e)}');
    return null;
  }
}

Future<void> _exportFile(BuildContext context, String prefix, String ext, String data) async {
  try {
    // On a computer the picker writes the bytes itself, and its failure names the file chosen: caught here too.
    final result = await FilePicker.platform.saveFile(
      fileName: '$prefix${DateTime.now().yyyyMMDDHHMMSSPlain()}.$ext',
      bytes: Uint8List.fromList(utf8.encode(data)),
    );
    if (result == null) {
      return;
    }
    await File(result).writeAsString(data);
  } on Object catch (e) {
    // Not uncaught, whose log names the file chosen to save to.
    talker.warning('editor: the file chosen can not be written: ${errorWithoutQuote(e)}');
  }
}
