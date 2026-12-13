import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/material.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/platform.dart';

/// Where images to upload come from.
enum ImageUploadSource {
  /// Picked from the gallery or the files.
  gallery,

  /// A photo taken now (mobile).
  camera,

  /// The clipboard.
  clipboard,
}

/// The button of the post editor uploading images: a menu of where they come from ([ImageUploadSource]) and whether
/// they open the image editor first, as [editsByDefault] when the menu opens from a tap, always when it opens from a
/// long press. [onPicked] gets the choice.
///
/// From the keyboard: the button reached and activated, the menu opens with the focus on its first source; the arrow
/// keys go through it, Escape closes it with the focus back on the button.
///
/// With the on-screen keyboard up, the menu opens above it, the keyboard staying up.
class ImageUploadButton extends StatefulWidget {
  /// Constructor.
  const ImageUploadButton({required this.editsByDefault, required this.onPicked, this.enabled = true, super.key});

  /// Whether images open the editor before every upload (the setting).
  final bool editsByDefault;

  /// Called with the source picked and whether to edit first.
  final void Function(ImageUploadSource source, {required bool edit}) onPicked;

  /// Whether the button takes a tap or a long press: not while what the images would go into is being sent.
  final bool enabled;

  @override
  State<ImageUploadButton> createState() => _ImageUploadButtonState();
}

class _ImageUploadButtonState extends State<ImageUploadButton> {
  final _menu = MenuController();
  late bool _edit = widget.editsByDefault;

  final _button = FocusNode(debugLabel: 'ImageUploadButton');
  final _first = FocusNode(debugLabel: 'ImageUploadButton.first');

  void _open({required bool edit}) {
    // Activated from the keyboard, the button holds the focus, which a tap or a long press does not give it. The menu
    // takes none by itself: the focus goes to its first source once it is built. Not the menu's childFocusNode, which
    // takes the focus for the button at every opening, a tap too: the editor would lose it, and a phone its keyboard.
    final fromKeyboard = _button.hasPrimaryFocus;
    setState(() => _edit = edit);
    _menu.open();
    if (fromKeyboard) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _menu.isOpen) {
          _first.requestFocus();
        }
      });
    }
  }

  @override
  void dispose() {
    _button.dispose();
    _first.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.t.imageUpload;
    MenuItemButton item(ImageUploadSource source, IconData icon, String label) => MenuItemButton(
      focusNode: source == ImageUploadSource.gallery ? _first : null,
      leadingIcon: Icon(icon),
      onPressed: () => widget.onPicked(source, edit: _edit),
      child: Text(label),
    );
    // The menu's layout keeps it inside the overlay it opens in, which reaches under the on-screen keyboard: opened
    // from a button right above the keyboard, the menu would go under it. That layout avoids the display features of
    // the anchor's MediaQuery (it reads no padding): the keyboard is added as one, and the menu opens above the
    // button. The keyboard is read from the view, as a page making room for it takes its inset out of what its body
    // reads (the form post page); its bounds are in window coordinates, as a display feature's are (on a phone the
    // overlay of a page is the window). Read again as the menu opens: [_open] rebuilds.
    final view = View.of(context);
    final window = view.physicalSize / view.devicePixelRatio;
    final keyboard = view.viewInsets.bottom / view.devicePixelRatio;
    final keyboardUp = keyboard > 0 && keyboard < window.height;
    final media = MediaQuery.of(context);
    final menu = MenuAnchor(
      controller: _menu,
      // At most the room above the keyboard: a taller menu scrolls there.
      reservedPadding: EdgeInsets.fromLTRB(8, 8, 8, 8 + (keyboardUp ? keyboard : 0)),
      menuChildren: [
        item(ImageUploadSource.gallery, Icons.photo_library_outlined, tr.gallery),
        if (isMobile) item(ImageUploadSource.camera, Icons.photo_camera_outlined, tr.camera),
        item(ImageUploadSource.clipboard, Icons.content_paste_outlined, tr.clipboard),
        const Divider(height: 1),
        CheckboxMenuButton(
          value: _edit,
          closeOnActivate: false,
          onChanged: (v) => setState(() => _edit = v ?? false),
          child: Text(tr.editFirst),
        ),
      ],
      // The tooltip only on hover: a long press is the editor's. One node for a screen reader: the button named by
      // the tooltip, with its tap and its long press.
      builder: (context, controller, _) => MergeSemantics(
        child: Tooltip(
          message: tr.button,
          triggerMode: TooltipTriggerMode.manual,
          child: GestureDetector(
            onLongPress: widget.enabled ? () => _open(edit: true) : null,
            child: IconButton(
              focusNode: _button,
              icon: const Icon(Icons.add_photo_alternate_outlined),
              onPressed: widget.enabled
                  ? () => controller.isOpen ? controller.close() : _open(edit: widget.editsByDefault)
                  : null,
            ),
          ),
        ),
      ),
    );
    return MediaQuery(
      data: keyboardUp
          ? media.copyWith(
              displayFeatures: [
                ...media.displayFeatures,
                DisplayFeature(
                  bounds: Rect.fromLTWH(0, window.height - keyboard, window.width, keyboard),
                  type: DisplayFeatureType.unknown,
                  state: DisplayFeatureState.unknown,
                ),
              ],
            )
          : media,
      child: menu,
    );
  }
}
