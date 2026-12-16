import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:tsdm_client/features/post/utils/image_location.dart';
import 'package:tsdm_client/features/post/utils/pasted_image.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_limits.dart';

/// The longest side an image is scaled down to before it is uploaded, 0 for the size it has.
const uploadImageMaxSides = [1280, 1920, 0];

/// The JPEG quality an edited image is written with when nothing else is chosen.
const defaultUploadImageQuality = 90;

/// One stroke of the mosaic brush: the [points] it went through and its [radius], both in fractions of the image
/// as it is shown (turned by [ImageEdits.quarterTurns], not cropped): x of the width, y of the height, the radius of
/// the shorter side.
@immutable
final class MosaicStroke {
  /// Constructor.
  const MosaicStroke(this.points, this.radius);

  /// Where the brush went.
  final List<Offset> points;

  /// Half the width of the brush.
  final double radius;

  /// The stroke on the image turned once more clockwise.
  MosaicStroke turned() => MosaicStroke([for (final p in points) _turnPoint(p)], radius);

  @override
  bool operator ==(Object other) => other is MosaicStroke && other.radius == radius && listEquals(other.points, points);

  @override
  int get hashCode => Object.hash(radius, Object.hashAll(points));
}

Offset _turnPoint(Offset p) => Offset(1 - p.dy, p.dx);

/// The crop [rect] (fractions of the shown image) on the image turned once more clockwise.
Rect turnCropRect(Rect rect) => Rect.fromPoints(_turnPoint(rect.topLeft), _turnPoint(rect.bottomRight));

/// What is done to an image before it goes up: turned [quarterTurns] times clockwise, the [strokes] pixelated, cut to
/// [crop], scaled down to [maxSide] at most and written with JPEG [quality] (an image with transparency stays PNG).
@immutable
final class ImageEdits {
  /// Constructor.
  const ImageEdits({
    this.quarterTurns = 0,
    this.crop,
    this.strokes = const [],
    this.maxSide = 0,
    this.quality = defaultUploadImageQuality,
  });

  /// Clockwise quarter turns.
  final int quarterTurns;

  /// The part kept, in fractions of the turned image; null for all of it.
  final Rect? crop;

  /// The mosaic brush strokes, on the turned image.
  final List<MosaicStroke> strokes;

  /// The longest side at most, in pixels; 0 for any.
  final int maxSide;

  /// The JPEG quality, 1 to 100.
  final int quality;

  /// Whether the picture itself changes (turned, cut or pixelated), whatever its size.
  bool get changesPicture => quarterTurns % 4 != 0 || crop != null || strokes.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is ImageEdits &&
      other.quarterTurns == quarterTurns &&
      other.crop == crop &&
      listEquals(other.strokes, strokes) &&
      other.maxSide == maxSide &&
      other.quality == quality;

  @override
  int get hashCode => Object.hash(quarterTurns, crop, Object.hashAll(strokes), maxSide, quality);
}

/// An image written by [applyImageEdits].
@immutable
final class EditedImage {
  /// Constructor.
  const EditedImage(this.bytes, this.extension, {required this.width, required this.height});

  /// The file.
  final Uint8List bytes;

  /// `png` or `jpg`.
  final String extension;

  /// Size in pixels.
  final int width;

  /// Size in pixels.
  final int height;
}

/// The side of a mosaic cell on an image whose shorter side is [shorterSide] pixels: the same share of the picture
/// whatever its size, so the preview pixelates as the upload does.
int mosaicCellSize(int shorterSide) => math.max(4, (shorterSide / 40).round());

/// The image [source] with [edits] done, in the orientation its EXIF tells; null when nothing changes (no edit, not
/// larger than [ImageEdits.maxSide]: the file goes up as it is), [source] is no image or it is too large to decode
/// ([withinDecodeLimit]). With [always] it is written
/// even when nothing changes: from its pixels, without any of its metadata.
///
/// Synchronous and slow on a large photo: run it in another isolate.
EditedImage? applyImageEdits(Uint8List source, ImageEdits edits, {bool always = false}) {
  if (!always && !edits.changesPicture && edits.maxSide <= 0) return null;
  // Decoding makes room for every pixel at once, and each step copies them: a photo of 200 million pixels would take
  // the memory of the whole app down with it, which no caller could catch.
  if (!withinDecodeLimit(source)) return null;
  img.Image? decoded;
  try {
    decoded = img.decodeImage(source);
  } on Object {
    decoded = null;
  }
  if (decoded == null) return null;
  final longest = math.max(decoded.width, decoded.height);
  final scales = edits.maxSide > 0 && longest > edits.maxSide;
  if (!always && !edits.changesPicture && !scales) return null;
  var image = _edited(decoded, edits);
  if (edits.maxSide > 0) {
    image = _scaledDown(image, edits.maxSide);
  }
  // Written without the EXIF: the orientation is in the pixels now, and where the photo was taken stays home.
  image.exif = img.ExifData();
  if (_hasTransparency(image)) {
    return EditedImage(img.encodePng(image), 'png', width: image.width, height: image.height);
  }
  return EditedImage(
    img.encodeJpg(image, quality: edits.quality.clamp(1, 100)),
    'jpg',
    width: image.width,
    height: image.height,
  );
}

/// The picture of [source] turned, pixelated and cut as [edits] say, at its size; for the preview of the editor too.
img.Image _edited(img.Image source, ImageEdits edits) {
  // One frame (an animation is never edited), true colors, EXIF orientation applied.
  var image = img.Image.from(source, noAnimation: true);
  if (image.hasPalette) {
    image = image.convert(numChannels: image.numChannels);
  }
  image = img.bakeOrientation(image);
  final turns = edits.quarterTurns % 4;
  if (turns != 0) {
    image = img.copyRotate(image, angle: 90 * turns);
  }
  if (edits.strokes.isNotEmpty) {
    _pixelate(image, edits.strokes);
  }
  final crop = edits.crop;
  if (crop != null) {
    final left = (crop.left.clamp(0.0, 1.0) * image.width).round();
    final top = (crop.top.clamp(0.0, 1.0) * image.height).round();
    final right = (crop.right.clamp(0.0, 1.0) * image.width).round();
    final bottom = (crop.bottom.clamp(0.0, 1.0) * image.height).round();
    if (right - left >= 1 && bottom - top >= 1) {
      image = img.copyCrop(image, x: left, y: top, width: right - left, height: bottom - top);
    }
  }
  return image;
}

/// [source] turned and pixelated as [edits] say (not cut), scaled to [maxSide] at most, as PNG: what the editor shows.
/// Null when [source] is no image.
EditedImage? previewImageEdits(Uint8List source, ImageEdits edits, {required int maxSide}) {
  final base = previewBase(source, maxSide: maxSide);
  return base == null ? null : previewFromBase(base, edits);
}

/// The picture the editor previews on, decoded once: [source] in its EXIF orientation, scaled to [maxSide] at most.
/// Scaled before the strokes: the cells are a share of the picture, so they look the same as on the upload. Null when
/// [source] is no image or too large to decode ([withinDecodeLimit]).
img.Image? previewBase(Uint8List source, {required int maxSide}) {
  // As in [applyImageEdits]: the editor tells the member before it gets here ([withinDecodeLimit]).
  if (!withinDecodeLimit(source)) return null;
  img.Image? decoded;
  try {
    decoded = img.decodeImage(source);
  } on Object {
    decoded = null;
  }
  if (decoded == null) return null;
  final base = _scaledDown(img.bakeOrientation(img.Image.from(decoded, noAnimation: true)), maxSide);
  if (base.hasPalette) return base.convert(numChannels: base.numChannels);
  return base;
}

/// [base] ([previewBase]) turned and pixelated as [edits] say, not cut, as PNG.
EditedImage previewFromBase(img.Image base, ImageEdits edits) {
  final image = _edited(base, ImageEdits(quarterTurns: edits.quarterTurns, strokes: edits.strokes));
  return EditedImage(img.encodePng(image, level: 1), 'png', width: image.width, height: image.height);
}

/// [image] with its longest side [maxSide] at most.
img.Image _scaledDown(img.Image image, int maxSide) {
  if (math.max(image.width, image.height) <= maxSide) return image;
  return image.width >= image.height
      ? img.copyResize(image, width: maxSide, interpolation: img.Interpolation.average)
      : img.copyResize(image, height: maxSide, interpolation: img.Interpolation.average);
}

/// Whether the image [bytes] has a side longer than [maxSide], told by its header; true when the header does not tell.
bool _largerThan(Uint8List bytes, int maxSide) {
  final size = declaredImageSize(bytes);
  return size == null || math.max(size.width, size.height) > maxSide;
}

/// The size the header of the image [bytes] declares, read without decoding its pixels; null when it does not tell.
/// A JPEG is read by its segments ([jpegSize]): the image package's own reader of its header already makes room for
/// every block of the picture.
({int width, int height})? declaredImageSize(Uint8List bytes) {
  if (sniffImageExtension(bytes) == 'jpg') {
    // A frame header may declare a height of 0 (it comes later, in a DNL segment) and a corrupt file any 0: no size.
    final size = jpegSize(bytes);
    return size == null || size.width <= 0 || size.height <= 0 ? null : size;
  }
  try {
    final info = img.findDecoderForData(bytes)?.startDecode(bytes);
    if (info == null || info.width <= 0 || info.height <= 0) return null;
    return (width: info.width, height: info.height);
  } on Object {
    return null;
  }
}

/// Whether the image [bytes] may be decoded whole: its header declares a size of at most [maxDecodedImagePixels], the
/// most a picture is ever decoded at in the app. False when the header does not tell: nothing says how much decoding
/// it would take. Such an image goes up as it is, unedited.
bool withinDecodeLimit(Uint8List bytes) {
  final size = declaredImageSize(bytes);
  // Compared without multiplying: two sizes read from a file can overflow their product.
  return size != null && size.width <= maxDecodedImagePixels ~/ size.height;
}

/// Whether any pixel of [image] is not fully opaque.
bool _hasTransparency(img.Image image) {
  if (!image.hasAlpha) return false;
  final max = image.maxChannelValue;
  for (final pixel in image) {
    if (pixel.a < max) return true;
  }
  return false;
}

/// Fill every mosaic cell of [image] a stroke touches with the cell's average color.
void _pixelate(img.Image image, List<MosaicStroke> strokes) {
  final w = image.width;
  final h = image.height;
  final shorter = math.min(w, h);
  final cell = mosaicCellSize(shorter);
  final cols = (w / cell).ceil();
  final rows = (h / cell).ceil();
  final marked = Uint8List(cols * rows);
  for (final stroke in strokes) {
    // Half the diagonal of a cell added: the cell under any point of the way is always taken.
    final r = stroke.radius * shorter + cell * math.sqrt1_2;
    final points = [for (final p in stroke.points) Offset(p.dx * w, p.dy * h)];
    if (points.isEmpty) continue;
    final segments = points.length == 1
        ? [(points.first, points.first)]
        : [
            for (var i = 1; i < points.length; i++) (points[i - 1], points[i]),
          ];
    for (final (a, b) in segments) {
      final c0 = (math.max(0, math.min(a.dx, b.dx) - r) / cell).floor();
      final c1 = (math.min(w - 1, math.max(a.dx, b.dx) + r) / cell).floor();
      final r0 = (math.max(0, math.min(a.dy, b.dy) - r) / cell).floor();
      final r1 = (math.min(h - 1, math.max(a.dy, b.dy) + r) / cell).floor();
      for (var row = r0; row <= r1; row++) {
        for (var col = c0; col <= c1; col++) {
          final center = Offset((col + 0.5) * cell, (row + 0.5) * cell);
          if (_distanceToSegment(center, a, b) <= r) marked[row * cols + col] = 1;
        }
      }
    }
  }
  for (var row = 0; row < rows; row++) {
    for (var col = 0; col < cols; col++) {
      if (marked[row * cols + col] == 0) continue;
      final x0 = col * cell;
      final y0 = row * cell;
      final x1 = math.min(w, x0 + cell);
      final y1 = math.min(h, y0 + cell);
      num rs = 0;
      num gs = 0;
      num bs = 0;
      num as = 0;
      final n = (x1 - x0) * (y1 - y0);
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          final p = image.getPixel(x, y);
          rs += p.r;
          gs += p.g;
          bs += p.b;
          as += p.a;
        }
      }
      final color = image.getColor(rs / n, gs / n, bs / n, as / n);
      img.fillRect(image, x1: x0, y1: y0, x2: x1 - 1, y2: y1 - 1, color: color, alphaBlend: false);
    }
  }
}

double _distanceToSegment(Offset p, Offset a, Offset b) {
  final ab = b - a;
  final length2 = ab.dx * ab.dx + ab.dy * ab.dy;
  if (length2 == 0) return (p - a).distance;
  final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / length2).clamp(0.0, 1.0);
  return (p - (a + ab * t)).distance;
}

/// Whether [bytes] are an image the editor takes: not a GIF (its animation would be lost) and not unknown.
bool isEditableImage(List<int> bytes) {
  final ext = sniffImageExtension(bytes);
  return ext != null && ext != 'gif';
}

/// [file] with [edits] done ([applyImageEdits], in another isolate), written into [dir] as `<stem>.<ext>`: a
/// temporary file, [file] is left as it is. [file] itself when nothing changes, when it is no image the editor takes
/// ([isEditableImage]: a GIF goes up as it is), when it is too large to decode ([withinDecodeLimit]: it goes up as it
/// is, not scaled down) or when the forum does not take what it became ([accepts]). [bytes]
/// are the file's when they were read already.
Future<UploadImageFile> writeEditedImage(
  UploadImageFile file,
  ImageEdits edits, {
  required Directory dir,
  required String stem,
  required bool Function(String filename) accepts,
  Uint8List? bytes,
}) async {
  // The size it has and nothing done: not even read.
  if (!edits.changesPicture && edits.maxSide <= 0) return file;
  final data = bytes ?? await File(file.path).readAsBytes();
  if (!isEditableImage(data)) return file;
  if (!edits.changesPicture && !_largerThan(data, edits.maxSide)) return file;
  if (!withinDecodeLimit(data)) return file;
  final edited = await Isolate.run(() => applyImageEdits(data, edits));
  if (edited == null) return file;
  final name = '$stem.${edited.extension}';
  if (!accepts(name)) return file;
  await dir.create(recursive: true);
  final out = File('${dir.path}${Platform.pathSeparator}$name');
  await out.writeAsBytes(edited.bytes, flush: true);
  return UploadImageFile(out.path, temporary: true);
}

/// An image as it goes up ([uploadWithoutLocation]): the `file`, and whether a position was taken out of it.
typedef PreparedUploadImage = ({UploadImageFile file, bool locationRemoved});

/// What goes up of [file] ([bytes] are its bytes) that must not go with where it was taken: [edited], what [file]
/// became with [edits] ([writeEditedImage]; [file] itself when nothing changed), never as a JPEG still carrying GPS
/// data. Null when that cannot be made sure of: it must not go up then.
///
/// [edited] when it is not [file]: the edits wrote it from its pixels, without any of its metadata. A JPEG [file] with
/// GPS data goes as a temporary copy without it ([removeJpegLocation]: the picture byte for byte as it was),
/// `<stem>.<its extension>` in [dir]. One whose metadata cannot be read safely is written again from its pixels
/// ([applyImageEdits] with `always`), never sent as it is; null when that fails too, when its segments cannot be read or
/// it declares more pixels than [maxDecodedImagePixels] ([jpegPixels]: not decoded then), or when the forum takes no
/// image written so ([accepts]). Other formats go as they are: the eXIf chunk of a PNG and the metadata of a HEIC are
/// not looked at.
///
/// `locationRemoved` tells that a position was found and is not in what goes up; nothing is told of a JPEG whose
/// metadata could not be read. Throws when the copy cannot be written.
Future<PreparedUploadImage?> uploadWithoutLocation(
  UploadImageFile file,
  UploadImageFile edited,
  ImageEdits edits, {
  required Uint8List bytes,
  required Directory dir,
  required String stem,
  required bool Function(String filename) accepts,
}) async {
  if (sniffImageExtension(bytes) != 'jpg') return (file: edited, locationRemoved: false);
  ({Uint8List bytes, bool hadPosition})? clean;
  var readable = true;
  try {
    clean = removeJpegLocation(bytes);
  } on FormatException {
    readable = false;
  }
  // Only that it happened goes into the log: nothing of the file, its name or where it was taken.
  final removed = clean?.hadPosition ?? false;
  if (edited != file || (readable && clean == null)) {
    if (removed) talker.info('image upload: location removed');
    return (file: edited, locationRemoved: removed);
  }
  final String name;
  final Uint8List out;
  if (clean != null) {
    final base = file.path.split(RegExp(r'[/\\]')).last;
    final dot = base.lastIndexOf('.');
    // Named as the forum took the file.
    name = '$stem.${dot > 0 ? base.substring(dot + 1).toLowerCase() : 'jpg'}';
    out = clean.bytes;
  } else {
    talker.warning('image upload: location removal failed, writing the image again');
    final source = jpegForDecoding(bytes);
    // Decoded whole: not one declaring more pixels than a picture is ever decoded at in the app.
    final pixels = jpegPixels(source);
    final encoded = pixels == null || pixels > maxDecodedImagePixels
        ? null
        : await Isolate.run(() => applyImageEdits(source, edits, always: true));
    if (encoded == null || !accepts('$stem.${encoded.extension}')) {
      talker.warning('image upload: location removal failed, not uploaded');
      return null;
    }
    name = '$stem.${encoded.extension}';
    out = encoded.bytes;
  }
  await dir.create(recursive: true);
  final copy = File('${dir.path}${Platform.pathSeparator}$name');
  try {
    await copy.writeAsBytes(out, flush: true);
  } on Object {
    // Nothing half written stays behind.
    try {
      if (copy.existsSync()) copy.deleteSync();
    } on Object {
      // Left to the temporary directory.
    }
    rethrow;
  }
  if (removed) talker.info('image upload: location removed');
  return (file: UploadImageFile(copy.path, temporary: true), locationRemoved: removed);
}
