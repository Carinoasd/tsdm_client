import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:fpdart/fpdart.dart' as fp;
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/extensions/list.dart';
import 'package:tsdm_client/features/root/view/root_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_limits.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/models/models.dart';
import 'package:tsdm_client/utils/logger.dart';
import 'package:tsdm_client/widgets/app_surface.dart';
import 'package:tsdm_client/widgets/custom_alert_dialog.dart';
import 'package:tsdm_client/widgets/section_switch_list_tile.dart';
import 'package:tsdm_client/widgets/tips.dart';

/// The longest side a size read from an image is filled in with: the forum reads the size of an image (`[img=W,H]`)
/// with 1 to 4 digits a side, and shows the code of one with more as text.
const _maxImageSide = 9999;

/// What is wrong with the side [value] typed in the dialog, null when the forum takes it: a positive number, of at most
/// [_maxImageSide] (the forum shows the code of a larger side as text, not the image).
String? _sideError(TranslationsBbcodeEditorImageEn tr, String value) {
  final side = double.tryParse(value);
  if (side == null || side <= 0) {
    return tr.errorInvalidNumber;
  }
  if (side > _maxImageSide) {
    return tr.errorTooLarge(max: _maxImageSide);
  }
  return null;
}

/// Show a picture dialog to add picture into editor.
Future<BBCodeImageInfo?> showImagePicker(BuildContext context, {String? url, int? width, int? height}) async =>
    showDialog<BBCodeImageInfo>(
      context: context,
      builder: (context) => RootPage(DialogPaths.imagePicker, _ImageDialog(url: url, width: width, height: height)),
    );

/// Show a dialog to insert picture and description.
class _ImageDialog extends StatefulWidget {
  const _ImageDialog({required this.url, required this.width, required this.height});

  final String? url;
  final int? width;
  final int? height;

  @override
  State<_ImageDialog> createState() => _ImageDialogState();
}

class _ImageDialogState extends State<_ImageDialog> with LoggerMixin, SingleTickerProviderStateMixin {
  final urlForm = GlobalKey<FormState>();
  final urlFieldKey = GlobalKey<FormFieldState<String>>();
  final smmsFieldKey = GlobalKey<FormFieldState<String>>();

  late TextEditingController urlController;
  late TextEditingController widthController;
  late TextEditingController heightController;
  late TextEditingController pathController;

  late TabController tabController;
  late Uint8List imageData;

  /// Flag indicating automatically fill image size.
  ///
  /// This is achieved by downloading the image cache and calculate its size.
  /// Only fill the image size in bbcode (if size enabled):
  ///
  /// ```console
  /// [img=$WIDTH,$HEIGHT}$IMAGE_URL[/img]
  /// ```
  ///
  /// Usually this width/height equals to original image size, which means size
  /// overflow is not considered here, because the server only render images in
  /// acceptable width:
  ///
  /// Now the max image width is 550.
  ///
  /// * If image width is no larger than max image width, both original width
  ///   and height are used.
  /// * If image width is larger than the max image width, set rendered width to
  ///   max image width and adjust height to MAX_IMAGE_WIDTH / ORIGINAL_WIDTH *
  ///   ORIGINAL HEIGHT, this keeps the same image width/height ratio and limit
  ///   image width to max image width.
  ///
  /// So fill with original image size is fine.
  bool autoFillSize = true;

  /// Automatically determine the width.
  ///
  /// Fill a zero value in bbcode.
  ///
  /// This can not be true when [autoScaleHeight] is true.
  bool autoScaleWidth = false;

  /// Automatically determine the height.
  ///
  /// Fill a zero value in bbcode.
  ///
  /// This can not be true when [autoScaleWidth] is true.
  bool autoScaleHeight = false;

  /// The link whose image is being measured for the size fields (auto-fill-size in progress), null when none is.
  ///
  /// Only the answer for this link fills the fields: the member may change the link while its image is read, and a
  /// slow host answering after the next one would put the size of another image in them.
  String? fillingUrl;

  /// The size this dialog read and filled in (width, height, as they stand in the fields), null when it filled none
  /// or the link changed since.
  ///
  /// It is the size of the image it was read from. When the link changes while the fields still hold it they are
  /// emptied: the size of the next image comes when it is measured, and until then, or when it can not be measured,
  /// the image would go in with the size of the one before. An image opened without a size is measured from the
  /// cache before the member can type, so changing its link meets this. A size the member typed is never taken away.
  (String, String)? filledSize;

  /// Current tab index.
  int index = 0;

  /// Whether no size is given at all: both fields empty and neither side left to the forum.
  ///
  /// Such an image goes in without a size (`[img]url[/img]`) and the forum shows it as large as it is, so no number
  /// is asked for: the size can not always be read (a host that refuses the download) and the member would have to
  /// make one up. A size on one side still needs the other, or its "auto".
  bool get _noSize =>
      !autoScaleWidth &&
      !autoScaleHeight &&
      widthController.text.trim().isEmpty &&
      heightController.text.trim().isEmpty;

  /// Fill the size fields with the size of the image at [url], while [url] is the link being measured
  /// ([fillingUrl], set by the caller): an answer for a link that is no longer the one in the field is dropped.
  ///
  /// A size with a side over [_maxImageSide] (a long picture) is not filled in: written, it would turn the image into
  /// code the forum shows as text. The fields stay as they are; left empty, the image goes in without a size and the
  /// forum shows it as large as it is.
  ///
  /// The image is downloaded again when [force], else the cache answers when it has it.
  Future<void> _fillImageSize(String url, {bool force = true}) async {
    try {
      final imageData = (await getIt.get<ImageCacheProvider>().getOrMakeCache(
        ImageCacheGeneralRequest(url),
        force: force,
      )).getOrElse(() => Uint8List(0));
      if (imageData.isEmpty) {
        return;
      }
      // Read from its header, not decoded whole.
      final size = await encodedImageSize(imageData);
      if (size == null || !mounted || fillingUrl != url) {
        return;
      }
      if (size.width > _maxImageSide || size.height > _maxImageSide) {
        return;
      }
      setState(() {
        widthController.text = '${size.width}';
        heightController.text = '${size.height}';
        filledSize = (widthController.text, heightController.text);
      });
      // Intend to catch all exceptions only be aware of a manual required
      // state.
      // ignore: avoid_catches_without_on_clauses
    } catch (e, _) {
      // Directly cache Future.error.
      error('failed to fill image size: invalid image: $e');
      return;
    } finally {
      // Measured or not to be had: nothing is awaited for this link any more. What is read for another link goes on.
      if (mounted && fillingUrl == url) {
        setState(() {
          fillingUrl = null;
        });
      }
    }
  }

  Widget _buildUrlField(BuildContext context) {
    final tr = context.t.bbcodeEditor.image;
    return TextFormField(
      key: urlFieldKey,
      controller: urlController,
      autofocus: true,
      decoration: InputDecoration(prefixIcon: const Icon(Icons.image_outlined), labelText: tr.link),
      validator: (v) => v!.trim().isNotEmpty ? null : tr.errorEmpty,
      onChanged: (v) async {
        // What is still being read is for the link before this change: not awaited any more, and dropped when it comes.
        // The size read for that link goes with it as well, unless the member changed it ([filledSize]).
        final filled = filledSize;
        if (fillingUrl != null || filled != null) {
          setState(() {
            fillingUrl = null;
            filledSize = null;
            if (filled == (widthController.text, heightController.text)) {
              widthController.clear();
              heightController.clear();
            }
          });
        }
        // Try fill image size from image file.
        if (!autoFillSize) {
          return;
        }
        final cs = urlFieldKey.currentState;
        if (cs == null || !cs.validate()) {
          return;
        }
        // Try get image size when image url changes.
        setState(() {
          fillingUrl = v;
        });
        await _fillImageSize(v);
      },
    );
  }

  @override
  void initState() {
    super.initState();
    // What the image being edited has; nothing when the dialog is opened to insert one.
    final url = widget.url ?? '';
    final width = widget.width ?? 0;
    final height = widget.height ?? 0;
    urlController = TextEditingController(text: widget.url);
    // A side of 0 is one left to the forum, not a number: its "auto" is on and its field empty (OK refuses a `0` typed
    // there as an invalid number). A side missing beside a given one is written as 0, so it shows the same way.
    widthController = TextEditingController(text: width > 0 ? '$width' : '');
    heightController = TextEditingController(text: height > 0 ? '$height' : '');
    autoScaleWidth = width <= 0 && height > 0;
    autoScaleHeight = height <= 0 && width > 0;
    pathController = TextEditingController();
    tabController = TabController(vsync: this, length: 2);
    if (autoFillSize && url.trim().isNotEmpty && width <= 0 && height <= 0) {
      // An image without a size (`[img]url[/img]`) is measured here, once: the link field only measures when its
      // text changes. Not downloaded again when the cache has it, the editor has just shown this image.
      fillingUrl = url;
      unawaited(_fillImageSize(url, force: false));
    }
  }

  @override
  void dispose() {
    urlController.dispose();
    widthController.dispose();
    heightController.dispose();
    pathController.dispose();
    tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.bbcodeEditor.image;

    return CustomAlertDialog.sync(
      clipBehavior: Clip.hardEdge,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const AppIconTile(Icons.image_outlined, size: 36),
              sizedBoxW12H12,
              Expanded(child: Text(tr.title)),
            ],
          ),
          // TabBar(
          //   controller: tabController,
          //   tabs: [
          //     Tab(text: 'url'),
          //     Tab(text: 'smms'),
          //   ],
          //   onTap: (v) {
          //     if (v == index) {
          //       return;
          //     }
          //     setState(() {
          //       index = v;
          //     });
          //   },
          // ),
        ],
      ),
      content: Form(
        key: urlForm,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            IndexedStack(
              index: index,
              children: [
                _buildUrlField(context),
                // _buildSmmsField(context),
              ],
            ),
            // Size: each dimension can be left to the forum ("auto"), only one at a time; both left empty is an image
            // without a size.
            AppInsetBlock(
              padding: edgeInsetsL12T12R12B12,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: widthController,
                          enabled: !autoScaleWidth,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9]+'))],
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.horizontal_distribute_outlined),
                            labelText: tr.width,
                          ),
                          validator: (v) {
                            if (autoScaleWidth) {
                              return null;
                            }
                            if (v == null || v.trim().isEmpty) {
                              return _noSize ? null : tr.errorEmpty;
                            }
                            return _sideError(tr, v);
                          },
                        ),
                      ),
                      sizedBoxW8H8,
                      FilterChip(
                        label: Text(tr.auto),
                        selected: autoScaleWidth,
                        onSelected: (v) {
                          setState(() {
                            if (autoScaleHeight) {
                              autoScaleHeight = false;
                            }
                            autoScaleWidth = v;
                          });
                        },
                      ),
                    ],
                  ),
                  sizedBoxW12H12,
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: heightController,
                          enabled: !autoScaleHeight,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9]+'))],
                          decoration: InputDecoration(prefixIcon: const Icon(Icons.height), labelText: tr.height),
                          validator: (v) {
                            if (autoScaleHeight) {
                              return null;
                            }
                            if (v == null || v.trim().isEmpty) {
                              return _noSize ? null : tr.errorEmpty;
                            }
                            return _sideError(tr, v);
                          },
                        ),
                      ),
                      sizedBoxW8H8,
                      FilterChip(
                        label: Text(tr.auto),
                        selected: autoScaleHeight,
                        onSelected: (v) {
                          setState(() {
                            if (autoScaleWidth) {
                              autoScaleWidth = false;
                            }
                            autoScaleHeight = v;
                          });
                        },
                      ),
                    ],
                  ),
                  sizedBoxW8H8,
                  Tips(tr.autoSingleDirectionSize),
                ],
              ),
            ),
            SectionSwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr.autoFillSize),
              subtitle: Text(tr.autoFillSizeDetail),
              value: autoFillSize,
              onChanged: (v) {
                setState(() {
                  autoFillSize = v;
                });
              },
            ),
          ].insertBetween(sizedBoxW12H12),
        ),
      ),
      actions: [
        if (fillingUrl != null) sizedCircularProgressIndicator,
        TextButton(child: Text(context.t.general.cancel), onPressed: () => context.pop()),
        FilledButton(
          child: Text(context.t.general.ok),
          onPressed: () async {
            if (urlForm.currentState == null || !(urlForm.currentState!).validate()) {
              return;
            }

            final width = int.tryParse(widthController.text);
            final height = int.tryParse(heightController.text);

            context.pop(
              BBCodeImageInfo(
                urlController.text,
                width: autoScaleWidth ? 0 : width,
                height: autoScaleHeight ? 0 : height,
              ),
            );
          },
        ),
      ],
    );
  }
}
