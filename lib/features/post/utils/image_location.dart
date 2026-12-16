import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// [jpeg] without the GPS data it carries: the file and whether a position was among what was taken out; null when it
/// carries none.
///
/// What is taken out:
/// * Every GPS directory of an Exif segment, looked for along the chain of directories from IFD0 and in the Exif and
///   Interop directories they point to: the entry pointing to it is removed from its directory, and its bytes and
///   those of its values are zeroed. The orientation and the rest of the Exif stay as they were.
/// * Every other APP1 segment (an XMP packet), Photoshop segment (APP13, which may hold a copy of the XMP) and comment
///   that names a GPS field, a latitude or a longitude: zeroed whole, its marker and length kept. The chunks of an
///   extended XMP are zeroed together: a name may be cut in two between them. Binary segments (the ICC profile, MPF,
///   Adobe) are never looked at, their bytes could match by chance.
///
/// Nothing moves: the file keeps its length, so what points into it (the thumbnail of the Exif, the images an MPF
/// segment points to) still finds its bytes, and the image data, from the first scan on, is not even read. The image
/// package's `injectJpgExif` is not used for this: it drops the segments between SOI and the Exif, and the Exif it
/// writes again has no thumbnail and a stale Interop pointer.
///
/// `hadPosition` is true only for a latitude or a longitude that is not zero (a camera without a fix writes a GPS
/// directory with a version, a time or zeros), or for an XMP packet or a comment naming a GPS latitude or longitude.
///
/// Throws [FormatException] when what a reader would find is not known: the segments before the image data run past
/// their end, a directory of an Exif segment reached from IFD0 runs past its segment (or there are more than 16), or
/// the result does not read back clean (a GPS directory sharing its bytes with another directory). Data after the
/// first scan (segments between later scans, the video of a motion photo, the images an MPF segment points to) is not
/// looked at.
({Uint8List bytes, bool hadPosition})? removeJpegLocation(Uint8List jpeg) {
  final found = _find(jpeg);
  if (found.isEmpty) {
    return null;
  }
  final out = Uint8List.fromList(jpeg);
  // The pointers first: the directories holding them are read whole before any GPS bytes are zeroed.
  for (final (tiff, at) in found.pointers) {
    _dropGpsPointers(tiff.over(out), at);
  }
  for (final (start, end) in found.zero) {
    out.fillRange(start, end, 0);
  }
  final again = _find(out);
  if (!again.isEmpty || !listEquals(again.orientations, found.orientations)) {
    throw const FormatException('JPEG: the GPS data could not be taken out alone');
  }
  return (bytes: out, hadPosition: found.hadPosition);
}

/// [jpeg] to decode the picture from when its metadata cannot be read safely ([removeJpegLocation] threw): each Exif
/// segment before the image data holds the orientation of its IFD0 alone then, so that a decoder still turns the
/// picture upright but reads nothing else of it (the image package follows a chain of directories that loops for ever,
/// and gives up on the whole image over a directory that runs past its segment). [jpeg] itself when its segments
/// cannot be read.
Uint8List jpegForDecoding(Uint8List jpeg) {
  final out = Uint8List.fromList(jpeg);
  try {
    for (final (marker, start, end) in _segments(out)) {
      if (marker != 0xE1 || !_isExif(out, start, end)) {
        continue;
      }
      final orientation = _orientationOf(out, start + 6, end);
      out.fillRange(start, end, 0);
      if (orientation != null && end - start >= 6 + 26) {
        // `Exif\0\0`, then a little-endian TIFF whose IFD0, at 8, holds one entry: the orientation, one SHORT. The
        // offset of the next directory stays 0.
        ByteData.sublistView(out, start, start + 6 + 26)
          ..setUint32(0, 0x45786966)
          ..setUint16(6, 0x4949)
          ..setUint16(8, 42, Endian.little)
          ..setUint32(10, 8, Endian.little)
          ..setUint16(14, 1, Endian.little)
          ..setUint16(16, _orientation, Endian.little)
          ..setUint16(18, 3, Endian.little)
          ..setUint32(20, 1, Endian.little)
          ..setUint16(24, orientation, Endian.little);
      }
    }
  } on FormatException {
    return jpeg;
  }
  return out;
}

/// The pixels the frame header of [jpeg] declares, its width times its height, read without decoding anything (the
/// image package makes room for all of them as soon as it reads that header); null when the segments before its image
/// data cannot be read or hold no frame header.
int? jpegPixels(Uint8List jpeg) {
  final size = jpegSize(jpeg);
  return size == null ? null : size.width * size.height;
}

/// The size the frame header of [jpeg] declares, read as [jpegPixels] is; null as it is.
({int width, int height})? jpegSize(Uint8List jpeg) {
  try {
    for (final (marker, start, end) in _segments(jpeg)) {
      // SOF0 to SOF15 but DHT, JPG and DAC: the precision, then the height and the width.
      if (marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC) {
        return end - start < 5
            ? null
            : (width: jpeg[start + 3] << 8 | jpeg[start + 4], height: jpeg[start + 1] << 8 | jpeg[start + 2]);
      }
    }
  } on FormatException {
    return null;
  }
  return null;
}

const _exifPointer = 0x8769;
const _interopPointer = 0xA005;
const _gpsPointer = 0x8825;
const _orientation = 0x0112;

/// GPSLatitude, GPSLongitude, GPSDestLatitude, GPSDestLongitude.
const _positionTags = {0x0002, 0x0004, 0x0014, 0x0016};

/// The same fields as XMP names them, in lower case: `exif:GPSLatitude`, `drone-dji:GpsLatitude`...
const _positionNames = ['gpslatitude', 'gpslongitude', 'gpsdestlatitude', 'gpsdestlongitude'];

/// What begins each chunk of an extended XMP, in an APP1 segment of its own.
const _xmpExtension = 'http://ns.adobe.com/xmp/extension/\u0000';

/// Bytes of one value of each TIFF field type by its number (1 BYTE to 12 DOUBLE, 13 IFD); 0 for one not known.
const _typeSizes = [0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8, 4];

/// Directories read at most in one Exif segment: more is no photo, and a reader may read some not read here.
const _maxDirectories = 16;

/// What [_find] read in a JPEG: what to change to take its GPS data out.
final class _Found {
  /// Ranges of the file to zero, `(start, end)`: GPS directories and their values, segments naming a position.
  final zero = <(int, int)>[];

  /// The directories holding a GPS pointer: the TIFF they are in and their offset in it.
  final pointers = <(_Tiff, int)>[];

  /// The orientation in IFD0 of each Exif segment, in the order of the segments; null for one without.
  final orientations = <int?>[];

  /// Whether a position is among what [zero] covers.
  bool hadPosition = false;

  bool get isEmpty => zero.isEmpty && pointers.isEmpty;
}

/// The TIFF structure of an Exif segment: [length] bytes of [bytes] from [base], in the byte order of its header.
final class _Tiff {
  const _Tiff(this.bytes, this.base, this.length, {required this.little});

  /// The TIFF from [base] to [end] of [bytes]; null when it does not start with a TIFF header: no reader takes it.
  static _Tiff? at(Uint8List bytes, int base, int end) {
    if (end - base < 8) {
      return null;
    }
    final little = bytes[base] == 0x49 && bytes[base + 1] == 0x49;
    if (!little && !(bytes[base] == 0x4D && bytes[base + 1] == 0x4D)) {
      return null;
    }
    final tiff = _Tiff(bytes, base, end - base, little: little);
    return tiff.u16(2) == 42 ? tiff : null;
  }

  final Uint8List bytes;
  final int base;
  final int length;
  final bool little;

  /// The same TIFF in [other], a copy of [bytes].
  _Tiff over(Uint8List other) => _Tiff(other, base, length, little: little);

  int u16(int at) {
    _check(at, 2);
    final p = base + at;
    return little ? bytes[p] | bytes[p + 1] << 8 : bytes[p] << 8 | bytes[p + 1];
  }

  int u32(int at) {
    _check(at, 4);
    final p = base + at;
    return little
        ? bytes[p] | bytes[p + 1] << 8 | bytes[p + 2] << 16 | bytes[p + 3] << 24
        : bytes[p] << 24 | bytes[p + 1] << 16 | bytes[p + 2] << 8 | bytes[p + 3];
  }

  void setU16(int at, int value) {
    _check(at, 2);
    final p = base + at;
    bytes[p] = little ? value & 0xff : value >> 8 & 0xff;
    bytes[p + 1] = little ? value >> 8 & 0xff : value & 0xff;
  }

  void _check(int at, int size) {
    if (at < 0 || at + size > length) {
      throw const FormatException('Exif: a field past the end of its segment');
    }
  }

  /// Whether the directory at [at] lies whole in the segment: its count, its entries and the offset of the next one.
  bool holds(int at) => at >= 0 && at + 2 <= length && at + 2 + 12 * u16(at) + 4 <= length;
}

/// The segments of [b] before its image data (the first scan): their marker, and where their payload starts and ends.
///
/// Throws [FormatException] when [b] is no JPEG or they run past its end: what a reader takes from them is not known.
Iterable<(int, int, int)> _segments(Uint8List b) sync* {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) {
    throw const FormatException('not a JPEG');
  }
  var i = 2;
  while (true) {
    if (i >= b.length || b[i] != 0xFF) {
      throw const FormatException('JPEG: no marker where a segment begins');
    }
    // Any number of fill bytes before the marker.
    while (i < b.length && b[i] == 0xFF) {
      i++;
    }
    if (i >= b.length) {
      throw const FormatException('JPEG: no image data');
    }
    final marker = b[i++];
    // TEM and RSTn stand alone, without a length.
    if (marker == 0x01 || marker >= 0xD0 && marker <= 0xD7) {
      continue;
    }
    // The first scan: the image data begins, nothing from here on is metadata the segments above describe.
    if (marker == 0xDA) {
      return;
    }
    if (marker == 0x00 || marker == 0xD8 || marker == 0xD9) {
      throw const FormatException('JPEG: no image data');
    }
    if (i + 2 > b.length) {
      throw const FormatException('JPEG: a segment runs past the end');
    }
    final end = i + (b[i] << 8 | b[i + 1]);
    if (end < i + 2 || end > b.length) {
      throw const FormatException('JPEG: a segment runs past the end');
    }
    yield (marker, i + 2, end);
    i = end;
  }
}

_Found _find(Uint8List b) {
  final found = _Found();
  final extension = <(int, int)>[];
  var extensionNamesGps = false;
  for (final (marker, start, end) in _segments(b)) {
    if (marker == 0xE1 && _isExif(b, start, end)) {
      _findInExif(b, start + 6, end, found);
      continue;
    }
    if (marker != 0xE1 && marker != 0xED && marker != 0xFE) {
      continue;
    }
    final position = _positionNames.any((name) => _names(b, start, end, name));
    final gps = position || ['gps', 'latitude', 'longitude'].any((name) => _names(b, start, end, name));
    if (marker == 0xE1 && _startsWith(b, start, end, _xmpExtension)) {
      extension.add((start, end));
      extensionNamesGps |= gps;
    } else if (gps) {
      found.zero.add((start, end));
    }
    found.hadPosition |= position;
  }
  if (extensionNamesGps) {
    found.zero.addAll(extension);
  }
  return found;
}

/// Read the TIFF of an Exif segment from [base] to [end] of [b] into [found].
void _findInExif(Uint8List b, int base, int end, _Found found) {
  final tiff = _Tiff.at(b, base, end);
  if (tiff == null) {
    found.orientations.add(null);
    return;
  }
  final visited = <int>{};
  final gps = <int>{};
  void read(int at, {required bool chain}) {
    // Offset 0 is the TIFF header: a pointer there points nowhere (some writers write it for none). A directory
    // wholly past the segment is read by no one either.
    if (at == 0 || at + 2 > tiff.length || !visited.add(at)) {
      return;
    }
    if (visited.length > _maxDirectories || !tiff.holds(at)) {
      throw const FormatException('Exif: a directory runs past its segment, or too many directories');
    }
    final count = tiff.u16(at);
    final subs = <int>[];
    var pointsToGps = false;
    for (var k = 0; k < count; k++) {
      final entry = at + 2 + 12 * k;
      switch (tiff.u16(entry)) {
        case _gpsPointer:
          pointsToGps = true;
          gps.add(tiff.u32(entry + 8));
        case _exifPointer || _interopPointer:
          subs.add(tiff.u32(entry + 8));
      }
    }
    if (pointsToGps) {
      found.pointers.add((tiff, at));
    }
    for (final sub in subs) {
      read(sub, chain: false);
    }
    if (chain) {
      read(tiff.u32(at + 2 + 12 * count), chain: true);
    }
  }

  read(tiff.u32(4), chain: true);
  found.orientations.add(_orientationOf(b, base, end));
  for (final at in gps) {
    // A pointer to none, or nothing of it in the segment: nothing to read. Of a directory only partly in it, what is
    // in it is zeroed.
    if (at == 0 || at + 2 > tiff.length) {
      continue;
    }
    final count = tiff.u16(at);
    for (var k = 0; k < count; k++) {
      final entry = at + 2 + 12 * k;
      if (entry + 12 > tiff.length) {
        break;
      }
      final type = tiff.u16(entry + 2);
      // A value of a type not known is never read by anyone: only its four bytes in the entry are zeroed.
      final size = (type < _typeSizes.length ? _typeSizes[type] : 0) * tiff.u32(entry + 4);
      // Values of four bytes at most are in the entry itself.
      final value = size > 4 ? tiff.u32(entry + 8) : entry + 8;
      if (_positionTags.contains(tiff.u16(entry)) && value + size <= tiff.length && _nonZero(tiff, value, type, size)) {
        found.hadPosition = true;
      }
      if (size > 4 && value < tiff.length) {
        found.zero.add((base + value, base + math.min(value + size, tiff.length)));
      }
    }
    found.zero.add((base + at, base + math.min(at + 2 + 12 * count + 4, tiff.length)));
  }
}

/// The orientation in IFD0 of the TIFF from [base] to [end] of [b]; null when it has none or IFD0 cannot be read.
int? _orientationOf(Uint8List b, int base, int end) {
  final tiff = _Tiff.at(b, base, end);
  if (tiff == null) {
    return null;
  }
  final ifd0 = tiff.u32(4);
  if (ifd0 == 0 || !tiff.holds(ifd0)) {
    return null;
  }
  final count = tiff.u16(ifd0);
  for (var k = 0; k < count; k++) {
    final entry = ifd0 + 2 + 12 * k;
    if (tiff.u16(entry) == _orientation) {
      return tiff.u16(entry + 8);
    }
  }
  return null;
}

/// Whether the [size] bytes of values of [type] at [at] of [tiff] are not all zero; of rationals, their numerators
/// (`0/1` is zero).
bool _nonZero(_Tiff tiff, int at, int type, int size) {
  // RATIONAL and SRATIONAL: a numerator and a denominator, four bytes each.
  if (type == 5 || type == 10) {
    for (var i = at; i + 8 <= at + size; i += 8) {
      if (tiff.u32(i) != 0) {
        return true;
      }
    }
    return false;
  }
  return tiff.bytes.getRange(tiff.base + at, tiff.base + at + size).any((byte) => byte != 0);
}

/// Remove the GPS pointer entries of the directory at [at] of [tiff]: the entries after one and the offset of the next
/// directory move up, the bytes freed at the end are zeroed. Entries stay in the order of their tags.
void _dropGpsPointers(_Tiff tiff, int at) {
  final count = tiff.u16(at);
  final first = tiff.base + at + 2;
  final end = first + 12 * count + 4;
  final kept = <int>[];
  for (var k = 0; k < count; k++) {
    if (tiff.u16(at + 2 + 12 * k) != _gpsPointer) {
      kept.addAll(tiff.bytes.getRange(first + 12 * k, first + 12 * k + 12));
    }
  }
  kept.addAll(tiff.bytes.getRange(end - 4, end));
  tiff.bytes
    ..setRange(first, first + kept.length, kept)
    ..fillRange(first + kept.length, end, 0);
  tiff.setU16(at, (kept.length - 4) ~/ 12);
}

/// Whether the segment from [start] to [end] of [b] is an Exif one: `Exif\0` and a byte of padding (`\0`, or `\xff`
/// from some writers) before the TIFF header.
bool _isExif(Uint8List b, int start, int end) => end - start >= 6 && _startsWith(b, start, end, 'Exif\u0000');

/// Whether the segment from [start] to [end] of [b] begins with [prefix] (ASCII).
bool _startsWith(Uint8List b, int start, int end, String prefix) {
  if (end - start < prefix.length) {
    return false;
  }
  for (var j = 0; j < prefix.length; j++) {
    if (b[start + j] != prefix.codeUnitAt(j)) {
      return false;
    }
  }
  return true;
}

/// Whether [b] from [start] to [end] holds [word] (lower case ASCII letters) in any case.
bool _names(Uint8List b, int start, int end, String word) {
  final w = word.codeUnits;
  outer:
  for (var i = start; i + w.length <= end; i++) {
    for (var j = 0; j < w.length; j++) {
      if ((b[i + j] | 0x20) != w[j]) {
        continue outer;
      }
    }
    return true;
  }
  return false;
}
