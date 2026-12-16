import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/post/models/post_form.dart';
import 'package:tsdm_client/features/post/repository/post_edit_repository.dart';
import 'package:tsdm_client/features/post/utils/attachment_upload.dart';
import 'package:tsdm_client/features/post/utils/image_edits.dart';
import 'package:tsdm_client/features/post/utils/pasted_image.dart';
import 'package:tsdm_client/features/post/view/image_upload_edit_page.dart';
import 'package:tsdm_client/features/post/widgets/image_upload_button.dart';
import 'package:tsdm_client/features/share_receive/models/shared_content.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/utils/show_toast.dart';

final class _ImageUpload with LoggerMixin {
  const _ImageUpload();
}

/// Log [e] of preparing a picture to go up: a [FileSystemException] without the paths it names (the user's own file,
/// its copy under the home directory of the user of the device), see [errorWithoutQuote]; any other in full.
void _failedToPrepare(Object e, StackTrace st) {
  if (e is FileSystemException) {
    const _ImageUpload().warning('failed to prepare a picture: ${errorWithoutQuote(e)}');
  } else {
    const _ImageUpload().handleRaw(e, st);
  }
}

/// The images of a batch to upload ([uploadImageBatch]): the files to send, and the names of those the forum takes in
/// no form (told as refused).
typedef UploadImageBatch = ({List<UploadImageFile> files, List<String> refused});

/// Writes the images of a batch for the image upload of the form (the copies the forum takes, [AttachmentUpload]).
typedef UploadImagePrepare = Future<UploadImageBatch> Function(AttachmentUpload upload);

/// Where the images written for an upload go until they went up.
Future<Directory> uploadImageTempDir() async =>
    Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}image_upload');

/// The image files at [paths] (dropped, copied in the file manager, picked) as they go up: each as it is when the forum
/// takes its type, else as a PNG copy ([prepareImageFile]). The member's files are never deleted, the copies are.
UploadImagePrepare uploadImagePaths(List<String> paths) => (upload) async {
  final dir = await uploadImageTempDir();
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final files = <UploadImageFile>[];
  final refused = <String>[];
  for (final (i, path) in paths.indexed) {
    UploadImageFile? file;
    try {
      file = await prepareImageFile(path, dir: dir, stem: 'image_${stamp}_$i', accepts: upload.acceptsImage);
    } on Object catch (e, st) {
      // A copy that could not be written: this one is refused, the copies written before still go up and away.
      _failedToPrepare(e, st);
    }
    if (file != null) {
      files.add(file);
    } else {
      refused.add(path.split(RegExp(r'[/\\]')).last);
    }
  }
  return (files: files, refused: refused);
};

/// What [images] took from the clipboard as it goes up: the copied files as [uploadImagePaths], a picture written to a
/// temporary file ([writeUploadImage]).
UploadImagePrepare uploadClipboardImages(ClipboardImages images) => switch (images) {
  ClipboardImagePaths(:final paths) => uploadImagePaths(paths),
  ClipboardImageBytes(:final bytes) => (upload) => _uploadImageBytes(bytes, upload),
};

Future<UploadImageBatch> _uploadImageBytes(Uint8List bytes, AttachmentUpload upload) async {
  final stem = 'paste_${DateTime.now().millisecondsSinceEpoch}';
  UploadImageFile? file;
  try {
    file = await writeUploadImage(bytes, dir: await uploadImageTempDir(), stem: stem, accepts: upload.acceptsImage);
  } on Object catch (e, st) {
    _failedToPrepare(e, st);
  }
  // Told as the file it would have been.
  return (files: [?file], refused: [if (file == null) '$stem.${sniffImageExtension(bytes) ?? 'bin'}']);
}

/// The images picked from [source] with the image button ([ImageUploadButton]): what writes them for the upload, and
/// the files to delete once they were tried (the photo the camera wrote for the app). Null when none was picked; the
/// clipboard without a picture ([clipboard]) is told so in a snack bar of [context].
///
/// Throws what the picker throws (a camera without permission): nothing picked.
Future<({UploadImagePrepare prepare, List<String> discard})?> pickUploadImages(
  BuildContext context,
  ImageUploadSource source,
  ClipboardImageReader clipboard,
) async {
  switch (source) {
    case ImageUploadSource.gallery:
      // A dialog holding the window on Windows (a sheet of it on macOS, a page of its own on a phone). Not on Linux:
      // the portal's chooser opens without a parent window, and the app can be used while it is open.
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: true,
        lockParentWindow: true,
      );
      final paths = picked?.files.map((e) => e.path).nonNulls.toList() ?? const <String>[];
      return paths.isEmpty ? null : (prepare: uploadImagePaths(paths), discard: const <String>[]);
    case ImageUploadSource.camera:
      final photo = await ImagePicker().pickImage(source: ImageSource.camera);
      // The photo is a copy the picker wrote for the app: gone once it went up.
      return photo == null ? null : (prepare: uploadImagePaths([photo.path]), discard: [photo.path]);
    case ImageUploadSource.clipboard:
      // Asked for: text beside the picture does not keep it.
      final images = await clipboard.read(textWins: false);
      if (images == null) {
        if (context.mounted) {
          showSnackBar(
            context: context,
            message: context.t.imageUpload.noClipboardImage,
            bottomInset: MediaQuery.viewInsetsOf(context).bottom,
          );
        }
        return null;
      }
      return (prepare: uploadClipboardImages(images), discard: const <String>[]);
  }
}

/// Tell the member in a snack bar of [context] that picking images failed with [error] ([pickUploadImages] threw):
/// without it the image button seems to do nothing. A camera the app may not use says so (the system settings give
/// the permission back); anything else (a file dialog that could not open) is told as a failure to open the picker.
void showPickUploadImagesFailed(BuildContext context, Object error) {
  final tr = context.t.imageUpload;
  // The code both image_picker_android and image_picker_ios answer a refused camera with.
  final cameraDenied = error is PlatformException && error.code == 'camera_access_denied';
  showSnackBar(
    context: context,
    message: cameraDenied ? tr.cameraDenied : tr.pickFailed,
    bottomInset: MediaQuery.viewInsetsOf(context).bottom,
  );
}

/// Upload the images [prepare] writes for [upload] (the image upload of the form) as attachments, one after the other,
/// through [repo]: the `aid` of each one that went up is given to [onUploaded], which shows it in the post
/// (`[attachimg]aid[/attachimg]`) and binds it to the post when it is sent ([PostFormEdits.attachNew]). The temporary
/// files ([discard], the copies [prepare] wrote, the edited copies) are deleted once tried.
///
/// With [edit] (null: as [settings] say, [SettingsMap.editImageBeforeUpload]) each image opens the image editor first
/// ([ImageUploadEditPage]); leaving it uploads nothing of that image. Otherwise an image larger than the size set
/// ([SettingsMap.uploadImageMaxSide]) is scaled down ([writeEditedImage]). With [SettingsMap.removeImageLocation] a
/// JPEG goes without its GPS position ([uploadWithoutLocation]), told once for the batch when one held a position; one
/// that cannot is not uploaded.
///
/// Stops once [stillHere] says the post is gone or the account changed ([PostEditRepository.isCurrent]): an image that
/// went up meanwhile is given to no one, the forum keeps it as an unused upload of the account. What went wrong is told
/// once at the end in a snack bar of [context]: one failure with its reason, several as their count.
Future<void> uploadImageBatch(
  BuildContext context, {
  required AttachmentUpload upload,
  required PostEditRepository repo,
  required SettingsMap settings,
  required UploadImagePrepare prepare,
  required bool? edit,
  required bool Function() stillHere,
  required void Function(int aid) onUploaded,
  List<String> discard = const [],
}) async {
  final tr = context.t.shareReceive;
  final (:files, :refused) = await prepare(upload);
  final failures = [for (final name in refused) tr.uploadRefusedType(name: name)];
  final edits = edit ?? settings.editImageBeforeUpload;
  // The edited copies, deleted with the other temporary files.
  final written = <String>[];
  // A position was taken out of an image that went up: told once at the end.
  var locationRemoved = false;
  try {
    for (final picked in files) {
      if (!stillHere() || !repo.isCurrent || !context.mounted) {
        break;
      }
      final prepared = await _imageForUpload(
        context,
        picked,
        upload,
        settings,
        edit: edits,
        failures: failures,
        tr: tr,
      );
      if (prepared == null) {
        continue;
      }
      final file = prepared.file;
      // Before anything else: a copy written for a post gone meanwhile is deleted too.
      if (file != picked) written.add(file.path);
      if (!stillHere() || !repo.isCurrent) {
        continue;
      }
      final result = await repo.uploadImage(upload, file.path).run();
      if (!stillHere()) {
        break;
      }
      result.match(
        (e) {
          const _ImageUpload().handle(e);
          // The name the member knows it by: a copy written for the upload has a name of the app's.
          final name = picked.path.split(RegExp(r'[/\\]')).last;
          failures.add(switch (e) {
            AttachmentUploadFailedException(reason: AttachmentUploadRefusal.type) => tr.uploadRefusedType(name: name),
            AttachmentUploadFailedException(reason: AttachmentUploadRefusal.size) => tr.uploadRefusedSize(
              name: name,
              limit: upload.maxKb ?? 0,
            ),
            AttachmentUploadFailedException(:final code?) => tr.uploadFailed(code: '$code'),
            _ => tr.uploadFailed(code: ''),
          });
        },
        (aid) {
          if (prepared.locationRemoved) locationRemoved = true;
          onUploaded(aid);
        },
      );
    }
  } finally {
    discardSharedFiles({
      ...discard,
      ...written,
      for (final file in files)
        if (file.temporary) file.path,
    });
    if (context.mounted) {
      // The editors' pages do not resize for the keyboard, which stays up: the bars go above it.
      final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
      if (failures.length == 1) {
        showSnackBar(context: context, message: failures.single, bottomInset: bottomInset);
      } else if (failures.length > 1) {
        showSnackBar(
          context: context,
          message: tr.uploadFailedCount(count: failures.length),
          bottomInset: bottomInset,
        );
      }
      if (locationRemoved) {
        showSnackBar(context: context, message: tr.uploadLocationRemoved, bottomInset: bottomInset);
      }
    }
  }
}

/// Put the code of the picture [aid] that went up into [editor] on a line of its own, at the end of the selection: what
/// was selected while it went up stays, a line break goes before the code when the cursor is not at the start of a
/// line, one after it as the post editor puts it; the cursor after it. At the end of the document while the editor has
/// no cursor.
///
/// It goes in seconds after it was picked, without asking for the keyboard: on a phone with the keyboard down, each
/// change of the document would, taking the focus back to the editor, also from a page opened on top meanwhile, where
/// what is typed next would go into the reply ([BBCodeEditorControllerForum.editWithoutKeyboard]). The keyboard comes
/// when the editor is tapped.
void insertUploadedImage(BBCodeEditorController editor, int aid) {
  final end = editor.document.length - 1;
  final selection = editor.selection;
  final at = selection.isValid ? min(selection.end, end) : end;
  final lineStart = editor.document.queryChild(at).offset == 0;
  editor.editWithoutKeyboard(
    () => editor
      ..moveCursorToPosition(at)
      ..insertTextAtCursor('${lineStart ? '' : '\n'}${attachmentImageBBCode(aid)}\n'),
  );
}

/// [file] as it goes up: edited in the image editor when [edit] (null when the editor was left: not uploaded), else
/// scaled down to the size of [settings]; [file] itself when nothing changes or it can not be edited. With
/// [SettingsMap.removeImageLocation], never as a JPEG still carrying where it was taken ([uploadWithoutLocation]): null
/// when that cannot be made sure of, the reason added to [failures] in the words of [tr].
Future<PreparedUploadImage?> _imageForUpload(
  BuildContext context,
  UploadImageFile file,
  AttachmentUpload upload,
  SettingsMap settings, {
  required bool edit,
  required List<String> failures,
  required TranslationsShareReceiveEn tr,
}) async {
  var edits = ImageEdits(maxSide: settings.uploadImageMaxSide, quality: settings.uploadImageQuality);
  Uint8List? bytes;
  if (edit || settings.removeImageLocation) {
    try {
      bytes = await File(file.path).readAsBytes();
    } on Object {
      // Unreadable: it goes as it is where its location may go along (the upload tells what is wrong), else not at
      // all.
      bytes = null;
    }
  }
  if (edit && bytes != null && isEditableImage(bytes)) {
    if (!context.mounted) return null;
    final chosen = await ImageUploadEditPage.show(context, bytes, maxSide: edits.maxSide, quality: edits.quality);
    if (chosen == null) return null;
    edits = chosen;
  }
  final stem = 'edited_${DateTime.now().microsecondsSinceEpoch}';
  var edited = file;
  try {
    edited = await writeEditedImage(
      file,
      edits,
      dir: await uploadImageTempDir(),
      stem: stem,
      accepts: upload.acceptsImage,
      bytes: bytes,
    );
  } on Object catch (e, st) {
    _failedToPrepare(e, st);
  }
  if (!settings.removeImageLocation) return (file: edited, locationRemoved: false);
  try {
    final prepared = bytes == null
        ? null
        : await uploadWithoutLocation(
            file,
            edited,
            edits,
            bytes: bytes,
            dir: await uploadImageTempDir(),
            stem: stem,
            accepts: upload.acceptsImage,
          );
    if (prepared != null) return prepared;
  } on Object catch (e, st) {
    _failedToPrepare(e, st);
  }
  // Written from its pixels by the edits, a copy carries nothing of the metadata of the file.
  if (edited != file) return (file: edited, locationRemoved: false);
  failures.add(tr.uploadLocationNotRemoved(name: file.path.split(RegExp(r'[/\\]')).last));
  return null;
}
