/// The location of a photo is taken out before it goes up as an attachment (setting `removeImageLocation`, on by
/// default).
///
/// A browser uploads the file as it is and the forum keeps its EXIF, so a photo straight from a camera tells everyone
/// where it was taken. The app takes the GPS out of a JPEG first: every GPS directory of its Exif (the entry pointing
/// to it removed, its bytes zeroed; the orientation and the rest of the Exif kept where they are) and every XMP packet
/// that names a GPS field, a latitude or a longitude. Nothing moves: the image data and the other segments stay byte
/// for byte. A JPEG whose metadata cannot be read safely is written again from its pixels instead, and one that
/// cannot be either is not uploaded at all. Other formats (PNG eXIf, HEIC) are not looked at.
///
/// The photos here are made in the test: a picture, an Exif with a fake position (and the parts a camera writes: a
/// thumbnail, an Interop directory inside the Exif directory), an XMP packet with the same position.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/diagnostics/diagnostics_bundle.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/post/models/models.dart';
import 'package:tsdm_client/features/post/utils/flood_control.dart';
import 'package:tsdm_client/features/post/utils/image_edits.dart';
import 'package:tsdm_client/features/post/utils/image_location.dart';
import 'package:tsdm_client/features/post/utils/pasted_image.dart';
import 'package:tsdm_client/features/post/view/post_edit_page.dart';
import 'package:tsdm_client/features/post/widgets/image_drop_area.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/settings/widgets/upload_image_settings.dart';
import 'package:tsdm_client/features/sync/models/sync_settings.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

/// One entry of a TIFF directory: its tag, TIFF type, count and value bytes (in the byte order of the file).
typedef _Entry = ({int tag, int type, int count, List<int> data});

/// A TIFF as [_Tiff.build] writes it: its bytes, and where each directory is (`ifd0`, `exif`, `interop`, `gps`,
/// `ifd1`).
typedef _Built = ({Uint8List bytes, Map<String, int> at});

/// Writes the TIFF structure of an Exif segment the way a camera does: IFD0 first, then the Exif directory (with the
/// Interop directory it points to), the GPS directory, IFD1 and its thumbnail.
final class _Tiff {
  const _Tiff({required this.little});

  final bool little;

  List<int> u16(int v) => little ? [v & 0xff, v >> 8 & 0xff] : [v >> 8 & 0xff, v & 0xff];

  List<int> u32(int v) => little
      ? [v & 0xff, v >> 8 & 0xff, v >> 16 & 0xff, v >> 24 & 0xff]
      : [v >> 24 & 0xff, v >> 16 & 0xff, v >> 8 & 0xff, v & 0xff];

  int read16(List<int> b, int at) => little ? b[at] | b[at + 1] << 8 : b[at] << 8 | b[at + 1];

  int read32(List<int> b, int at) => little
      ? b[at] | b[at + 1] << 8 | b[at + 2] << 16 | b[at + 3] << 24
      : b[at] << 24 | b[at + 1] << 16 | b[at + 2] << 8 | b[at + 3];

  void write32(List<int> b, int at, int v) => b.setRange(at, at + 4, u32(v));

  /// Where the entry of [tag] is in the directory at [dir] of [b].
  int entry(List<int> b, int dir, int tag) {
    for (var k = 0; k < read16(b, dir); k++) {
      if (read16(b, dir + 2 + 12 * k) == tag) return dir + 2 + 12 * k;
    }
    throw StateError('no entry $tag');
  }

  /// Where the offset of the directory after the one at [dir] of [b] is.
  int next(List<int> b, int dir) => dir + 2 + 12 * read16(b, dir);

  _Entry short(int tag, int v) => (tag: tag, type: 3, count: 1, data: u16(v));

  _Entry long(int tag, int v) => (tag: tag, type: 4, count: 1, data: u32(v));

  _Entry ascii(int tag, String s) => (tag: tag, type: 2, count: s.length + 1, data: [...s.codeUnits, 0]);

  _Entry bytes(int tag, List<int> d) => (tag: tag, type: 1, count: d.length, data: d);

  _Entry rationals(int tag, List<List<int>> values) =>
      (tag: tag, type: 5, count: values.length, data: _rationalBytes(values));

  List<int> _rationalBytes(List<List<int>> values) => [
    for (final v in values) ...[...u32(v[0]), ...u32(v[1])],
  ];

  static int _size(List<_Entry> entries) {
    var size = 2 + 12 * entries.length + 4;
    for (final e in entries) {
      if (e.data.length > 4) size += e.data.length + (e.data.length & 1);
    }
    return size;
  }

  /// The TIFF. [gpsIn] names the directory the GPS pointer is put in (`ifd0`, `exif` or `ifd1`).
  _Built build({
    required List<_Entry> ifd0,
    List<_Entry>? exif,
    List<_Entry>? interop,
    List<_Entry>? gps,
    List<int>? thumbnail,
    String gpsIn = 'ifd0',
  }) {
    // Pointers are entries too: placeholders of the right count first, the offsets once the layout is known.
    final pointers = <String, List<_Entry>>{
      'ifd0': [?(exif == null ? null : long(0x8769, 0)), ?(gps != null && gpsIn == 'ifd0' ? long(0x8825, 0) : null)],
      'exif': [?(interop == null ? null : long(0xA005, 0)), ?(gps != null && gpsIn == 'exif' ? long(0x8825, 0) : null)],
      'ifd1': [
        if (thumbnail != null) ...[long(0x0201, 0), long(0x0202, thumbnail.length)],
        ?(gps != null && gpsIn == 'ifd1' ? long(0x8825, 0) : null),
      ],
    };
    final ifd1 = thumbnail == null ? null : [short(0x0103, 6)];
    final order = <(String, List<_Entry>)>[
      ('ifd0', [...ifd0, ...pointers['ifd0']!]),
      if (exif != null) ('exif', [...exif, ...pointers['exif']!]),
      if (interop != null) ('interop', interop),
      if (gps != null) ('gps', gps),
      if (ifd1 != null) ('ifd1', [...ifd1, ...pointers['ifd1']!]),
    ];
    final offsets = <String, int>{};
    var at = 8;
    for (final (name, entries) in order) {
      offsets[name] = at;
      at += _size(entries);
    }
    final thumbnailAt = at;
    List<_Entry> withOffsets(List<_Entry> entries) => [
      for (final e in entries)
        switch (e.tag) {
          0x8769 => long(0x8769, offsets['exif']!),
          0xA005 => long(0xA005, offsets['interop']!),
          0x8825 => long(0x8825, offsets['gps']!),
          0x0201 => long(0x0201, thumbnailAt),
          _ => e,
        },
    ];
    final out = <int>[
      ...(little ? [0x49, 0x49] : [0x4d, 0x4d]),
      ...u16(42),
      ...u32(8),
    ];
    for (final (name, entries) in order) {
      final next = name == 'ifd0' && ifd1 != null ? offsets['ifd1']! : 0;
      final sorted = withOffsets(entries)..sort((a, b) => a.tag.compareTo(b.tag));
      out.addAll(u16(sorted.length));
      var data = out.length + 12 * sorted.length + 4;
      final large = <int>[];
      for (final e in sorted) {
        out
          ..addAll(u16(e.tag))
          ..addAll(u16(e.type))
          ..addAll(u32(e.count));
        if (e.data.length <= 4) {
          out.addAll([...e.data, ...List.filled(4 - e.data.length, 0)]);
        } else {
          out.addAll(u32(data));
          large.addAll([...e.data, if (e.data.length.isOdd) 0]);
          data += e.data.length + (e.data.length & 1);
        }
      }
      out
        ..addAll(u32(next))
        ..addAll(large);
    }
    if (thumbnail != null) out.addAll(thumbnail);
    return (bytes: Uint8List.fromList(out), at: offsets);
  }
}

/// A segment: marker [marker] and its payload, the length before it.
List<int> _segment(int marker, List<int> payload) => [
  0xFF,
  marker,
  (payload.length + 2) >> 8,
  (payload.length + 2) & 0xff,
  ...payload,
];

List<int> _exifSegment(Uint8List tiff) => _segment(0xE1, [...'Exif'.codeUnits, 0, 0, ...tiff]);

List<int> _xmpSegment(String packet) =>
    _segment(0xE1, [...'http://ns.adobe.com/xap/1.0/'.codeUnits, 0, ...utf8.encode(packet)]);

List<int> _iccSegment() => _segment(0xE2, [...'ICC_PROFILE'.codeUnits, 0, 1, 1, ...List.generate(64, (i) => i)]);

/// A picture of 16 by 8 whose pixel (x, y) is (x * 10, y * 20, 100), as a JPEG of the encoder: SOI, APP0 (JFIF), the
/// tables, the scan.
Uint8List _picture() {
  final image = img.Image(width: 16, height: 8);
  for (final p in image) {
    p
      ..r = p.x * 10
      ..g = p.y * 20
      ..b = 100;
  }
  return img.encodeJpg(image);
}

/// [jpeg] with [segments] put right after its APP0.
Uint8List _withSegments(Uint8List jpeg, List<List<int>> segments) {
  final app0End = 4 + (jpeg[4] << 8 | jpeg[5]);
  return Uint8List.fromList([...jpeg.sublist(0, app0End), for (final s in segments) ...s, ...jpeg.sublist(app0End)]);
}

/// The fake position: 12° 34' 56.78" N, 98° 76' 54.32" E.
const _latitude = [
  [12, 1],
  [34, 1],
  [5678, 100],
];
const _longitude = [
  [98, 1],
  [76, 1],
  [5432, 100],
];

const _xmpWithPosition =
    '<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"> '
    '<rdf:Description rdf:about="" xmlns:exif="http://ns.adobe.com/exif/1.0/" xmlns:xmp="http://ns.adobe.com/xap/1.0/"'
    ' xmp:CreatorTool="Camera 1" exif:GPSLatitude="12,34.946N" exif:GPSLongitude="98,76.905E"/> '
    '</rdf:RDF></x:xmpmeta>';

const _xmpWithoutPosition =
    '<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"> '
    '<rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:CreatorTool="Camera 1" '
    'xmp:Rating="3"/> '
    '</rdf:RDF></x:xmpmeta>';

/// The thumbnail of 4 by 2 in IFD1 of a photo.
final Uint8List _thumbnail = img.encodeJpg(img.Image(width: 4, height: 2));

/// The GPS directory of a camera with a fix: the version, the position.
List<_Entry> _position(_Tiff t) => [
  t.bytes(0x0000, [2, 3, 0, 0]),
  t.ascii(0x0001, 'N'),
  t.rationals(0x0002, _latitude),
  t.ascii(0x0003, 'E'),
  t.rationals(0x0004, _longitude),
];

/// A photo as a camera writes it: APP0, the Exif (orientation 6, the make, the model, the Exif directory with its
/// Interop directory, a GPS directory with [gps] (the position by default) pointed to from [gpsIn] (none when null),
/// IFD1 with a thumbnail), the XMP packet [xmp], an ICC profile, then the picture. [patch] changes the TIFF before it
/// goes in: what no camera writes.
Uint8List _photo({
  bool little = true,
  String? xmp = _xmpWithPosition,
  String? gpsIn = 'ifd0',
  List<_Entry> Function(_Tiff t) gps = _position,
  void Function(_Tiff t, Uint8List tiff, Map<String, int> at)? patch,
}) {
  final t = _Tiff(little: little);
  final (:bytes, :at) = t.build(
    ifd0: [t.ascii(0x010F, 'ACME'), t.ascii(0x0110, 'Phone 1'), t.short(0x0112, 6)],
    exif: [t.ascii(0x9003, '2026:12:09 10:00:00'), (tag: 0x9000, type: 7, count: 4, data: '0232'.codeUnits)],
    interop: [t.ascii(0x0001, 'R98')],
    gps: gpsIn == null ? null : gps(t),
    thumbnail: _thumbnail,
    gpsIn: gpsIn ?? 'ifd0',
  );
  patch?.call(t, bytes, at);
  return _withSegments(_picture(), [_exifSegment(bytes), if (xmp != null) _xmpSegment(xmp), _iccSegment()]);
}

/// A photo no reader can read whole: the Interop directory points to the last two bytes of the Exif. With [loop], IFD1
/// points back to IFD0 too: the image package would read that chain for ever.
Uint8List _malformed({bool loop = false}) => _photo(
  patch: (t, tiff, at) {
    t.write32(tiff, t.entry(tiff, at['exif']!, 0xA005) + 8, tiff.length - 2);
    if (loop) t.write32(tiff, t.next(tiff, at['ifd1']!), 8);
  },
);

/// A TIFF of [n] empty directories, one after the other from IFD0.
Uint8List _chainOf(int n) {
  const t = _Tiff(little: true);
  return Uint8List.fromList([
    0x49,
    0x49,
    ...t.u16(42),
    ...t.u32(8),
    for (var k = 0; k < n; k++) ...[...t.u16(0), ...t.u32(k == n - 1 ? 0 : 8 + 6 * (k + 1))],
  ]);
}

/// The bytes of the fake position as a TIFF writes them.
List<List<int>> _positionBytes({bool little = true}) {
  final t = _Tiff(little: little);
  return [t._rationalBytes(_latitude), t._rationalBytes(_longitude)];
}

int _indexOf(List<int> haystack, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return i;
  }
  return -1;
}

bool _contains(List<int> haystack, List<int> needle) => _indexOf(haystack, needle) >= 0;

/// Whether [bytes] carry the fake position anywhere: as TIFF rationals or as XMP text.
bool _carriesPosition(List<int> bytes) =>
    _positionBytes().any((p) => _contains(bytes, p)) ||
    _positionBytes(little: false).any((p) => _contains(bytes, p)) ||
    _contains(bytes, utf8.encode('12,34.946N')) ||
    _contains(bytes, utf8.encode('GPSLatitude'));

/// Where the scan (SOS) of [jpeg] begins: everything from it on is the image data.
int _scanStart(List<int> jpeg) {
  var i = 2;
  while (jpeg[i + 1] != 0xDA) {
    i += 2 + (jpeg[i + 2] << 8 | jpeg[i + 3]);
  }
  return i;
}

/// The segments of [jpeg] before its scan: the marker and the whole segment.
List<(int, List<int>)> _segmentsOf(List<int> jpeg) => [
  for (var i = 2; jpeg[i + 1] != 0xDA; i += 2 + (jpeg[i + 2] << 8 | jpeg[i + 3]))
    (jpeg[i + 1], jpeg.sublist(i, i + 2 + (jpeg[i + 2] << 8 | jpeg[i + 3]))),
];

/// [jpeg] without its segments of [marker].
Uint8List _withoutSegment(Uint8List jpeg, int marker) => Uint8List.fromList([
  0xFF,
  0xD8,
  for (final (m, bytes) in _segmentsOf(jpeg))
    if (m != marker) ...bytes,
  ...jpeg.sublist(_scanStart(jpeg)),
]);

/// Where the TIFF of the Exif of [jpeg] begins.
int _tiffStart(List<int> jpeg) => _indexOf(jpeg, [...'Exif'.codeUnits, 0, 0]) + 6;

/// The forum of an edit of post 9700005: its form, and the uploads (`mod=swfupload`) as they were sent.
final class _Forum implements HttpClientAdapter {
  _Forum(this.form);

  final Map<String, dynamic> form;

  /// The request bodies of the uploads.
  final uploads = <Uint8List>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    final query = options.uri.queryParameters;
    if (options.method != 'GET' && query['mod'] == 'swfupload') {
      final body = BytesBuilder(copy: false);
      if (requestStream != null) {
        await requestStream.forEach(body.add);
      }
      uploads.add(body.takeBytes());
      // The forum's upload script answers the bare aid.
      return ResponseBody.fromString('2001', 200);
    }
    if (options.method == 'GET' && query['mod'] == 'post' && query['action'] == 'edit') {
      return ResponseBody.fromString(
        jsonEncode(form),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    }
    return ResponseBody.fromString('<html>not found</html>', 404);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  group('removeJpegLocation', () {
    for (final little in [true, false]) {
      test('a camera photo (${little ? 'II' : 'MM'}): its position goes, nothing else changes', () {
        final photo = _photo(little: little);
        expect(_carriesPosition(photo), isTrue);
        final (:bytes, :hadPosition) = removeJpegLocation(photo)!;
        expect(hadPosition, isTrue);
        expect(_carriesPosition(bytes), isFalse, reason: 'neither the Exif nor the XMP position is left');
        expect(bytes.length, photo.length);
        final scan = _scanStart(photo);
        expect(bytes.sublist(scan), photo.sublist(scan), reason: 'the image data as it was');

        // What changed: the table of IFD0 (its GPS pointer removed), the GPS directory with its values (written right
        // before IFD1), the XMP packet. Nothing of APP0, the ICC profile or the rest of the Exif.
        final t = _Tiff(little: little);
        final base = _tiffStart(photo);
        final tiff = photo.sublist(base);
        final gps = t.read32(tiff, t.entry(tiff, 8, 0x8825) + 8);
        final ifd1 = t.read32(tiff, t.next(tiff, 8));
        final xmp = _indexOf(photo, 'http://ns.adobe.com/xap/1.0/'.codeUnits);
        final xmpEnd = xmp - 2 + (photo[xmp - 2] << 8 | photo[xmp - 1]);
        bool allowed(int i) =>
            (i >= base + 8 && i < base + t.next(tiff, 8) + 4) ||
            (i >= base + gps && i < base + ifd1) ||
            (i >= xmp && i < xmpEnd);
        final changed = [
          for (var i = 0; i < photo.length; i++)
            if (bytes[i] != photo[i]) i,
        ];
        expect(changed.where((i) => !allowed(i)), isEmpty);
        expect(bytes.sublist(xmp, xmpEnd).every((b) => b == 0), isTrue, reason: 'the XMP packet zeroed whole');
        expect(
          [for (final (marker, segment) in _segmentsOf(bytes)) (marker, segment.length)],
          [for (final (marker, segment) in _segmentsOf(photo)) (marker, segment.length)],
        );

        // As a reader finds it: upright, the camera and the date there, no GPS; the thumbnail where IFD1 says.
        final exif = img.decodeJpgExif(bytes)!;
        expect(exif.imageIfd.orientation, 6);
        expect(exif.imageIfd.containsKey(0x010F), isTrue);
        expect(exif.imageIfd.containsKey(0x0110), isTrue);
        expect(exif.imageIfd.containsKey(0x8825), isFalse);
        expect(exif.imageIfd.sub.containsKey('gps'), isFalse);
        expect(exif.exifIfd.containsKey(0x9003), isTrue);
        final thumbnail = exif.thumbnailIfd[0x0201]!.toInt();
        expect(bytes.sublist(base + thumbnail, base + thumbnail + _thumbnail.length), _thumbnail);
        expect(img.decodeJpg(bytes)!.getBytes(), img.decodeJpg(photo)!.getBytes());
      });
    }

    test('nothing to take out: null', () {
      expect(removeJpegLocation(_picture()), isNull);
      expect(removeJpegLocation(_photo(gpsIn: null, xmp: _xmpWithoutPosition)), isNull);
      expect(removeJpegLocation(_withSegments(_picture(), [_exifSegment(_chainOf(16))])), isNull);
    });

    test('a GPS directory of a camera without a fix goes, no position is claimed', () {
      final photo = _photo(
        xmp: null,
        gps: (t) => [
          t.bytes(0x0000, [2, 3, 0, 0]),
          t.ascii(0x0001, 'N'),
          t.rationals(0x0002, const [
            [0, 1],
            [0, 1],
            [0, 1],
          ]),
          // GPSTimeStamp.
          t.rationals(0x0007, const [
            [10, 1],
            [0, 1],
            [0, 1],
          ]),
        ],
      );
      final out = removeJpegLocation(photo)!;
      expect(out.hadPosition, isFalse);
      final exif = img.decodeJpgExif(out.bytes)!;
      expect(exif.imageIfd.containsKey(0x8825), isFalse);
      expect(exif.imageIfd.orientation, 6);
    });

    test('a GPS pointer in the Exif directory or in IFD1 is found too', () {
      for (final gpsIn in ['exif', 'ifd1']) {
        final out = removeJpegLocation(_photo(gpsIn: gpsIn, xmp: null))!;
        expect(out.hadPosition, isTrue, reason: gpsIn);
        expect(_carriesPosition(out.bytes), isFalse, reason: gpsIn);
        expect(img.decodeJpgExif(out.bytes)!.imageIfd.orientation, 6, reason: gpsIn);
      }
    });

    test('an XMP packet with a position alone: zeroed whole, its segment kept', () {
      final photo = _withSegments(_picture(), [_xmpSegment(_xmpWithPosition)]);
      final out = removeJpegLocation(photo)!;
      expect(out.hadPosition, isTrue);
      expect(_carriesPosition(out.bytes), isFalse);
      expect(
        [for (final (marker, segment) in _segmentsOf(out.bytes)) (marker, segment.length)],
        [for (final (marker, segment) in _segmentsOf(photo)) (marker, segment.length)],
      );
    });

    test('an XMP packet without a position stays as it was', () {
      final out = removeJpegLocation(_photo(xmp: _xmpWithoutPosition))!;
      expect(_contains(out.bytes, utf8.encode(_xmpWithoutPosition)), isTrue);
    });

    test('a comment naming a latitude goes; no position is claimed for it', () {
      final photo = _withSegments(_picture(), [_segment(0xFE, utf8.encode('Latitude 12.3456'))]);
      final out = removeJpegLocation(photo)!;
      expect(out.hadPosition, isFalse);
      expect(_contains(out.bytes, utf8.encode('12.3456')), isFalse);
    });

    test('the chunks of an extended XMP go together: a value cut from its name goes too', () {
      List<int> chunk(String data, int offset) => _segment(0xE1, [
        ...'http://ns.adobe.com/xmp/extension/'.codeUnits,
        0,
        ...'0123456789ABCDEF0123456789ABCDEF'.codeUnits,
        ...[0, 0, 0, 48],
        ...[0, 0, 0, offset],
        ...utf8.encode(data),
      ]);
      final photo = _withSegments(_picture(), [
        chunk('<rdf:Description exif:GPSLatitude=', 0),
        chunk('"12,34.946N"/>', 34),
      ]);
      final out = removeJpegLocation(photo)!;
      expect(out.hadPosition, isTrue);
      expect(_contains(out.bytes, utf8.encode('12,34.946N')), isFalse);
    });

    test('a chain of directories that loops back is read once', () {
      final photo = _photo(patch: (t, tiff, at) => t.write32(tiff, t.next(tiff, at['ifd1']!), 8));
      final out = removeJpegLocation(photo)!;
      expect(out.hadPosition, isTrue);
      expect(_carriesPosition(out.bytes), isFalse);
    });

    test('what cannot be read safely throws a FormatException', () {
      final photo = _photo();
      final cases = <String, Uint8List>{
        'no JPEG': Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
        'cut in a segment': photo.sublist(0, 60),
        'cut before the scan': photo.sublist(0, _scanStart(photo)),
        'IFD0 past its segment': _photo(patch: (t, tiff, at) => tiff.setRange(8, 10, t.u16(0xFFF0))),
        'a directory past its segment': _malformed(),
        'the same, in a chain that loops': _malformed(loop: true),
        'a GPS directory sharing IFD0': _photo(
          patch: (t, tiff, at) => t.write32(tiff, t.entry(tiff, 8, 0x8825) + 8, 8),
        ),
        'more than 16 directories': _withSegments(_picture(), [_exifSegment(_chainOf(17))]),
      };
      for (final MapEntry(:key, :value) in cases.entries) {
        expect(() => removeJpegLocation(value), throwsFormatException, reason: key);
      }
    });

    test('whatever the bytes before the image data: a FormatException at worst, and what comes back reads clean', () {
      final photo = _photo();
      final scan = _scanStart(photo);
      var cleaned = 0;
      void check(Uint8List bytes, String what) {
        final ({Uint8List bytes, bool hadPosition})? out;
        try {
          out = removeJpegLocation(bytes);
        } on FormatException {
          return;
        }
        if (out == null) return;
        cleaned++;
        expect(out.bytes.length, bytes.length, reason: what);
        expect(removeJpegLocation(out.bytes), isNull, reason: what);
      }

      for (var cut = 0; cut <= scan + 4; cut++) {
        check(photo.sublist(0, cut), 'cut at $cut');
      }
      for (var i = 2; i < scan; i++) {
        for (final v in {0x00, 0xFF, photo[i] ^ 0x01, photo[i] ^ 0x80}) {
          check(Uint8List.fromList(photo)..[i] = v, 'byte $i set to $v');
        }
      }
      expect(cleaned, greaterThan(scan), reason: 'most changes still leave a photo to clean');
    });
  });

  group('jpegForDecoding', () {
    test('an Exif that cannot be read safely keeps its orientation alone: the picture decodes upright', () {
      final photo = _malformed();
      final source = jpegForDecoding(photo);
      expect(source.length, photo.length);
      expect(_positionBytes().any((p) => _contains(source, p)), isFalse);
      final exif = img.decodeJpgExif(source)!;
      expect(exif.imageIfd.keys, [0x0112]);
      expect(exif.imageIfd.orientation, 6);
      expect(exif.imageIfd.sub.directories, isEmpty);
      final decoded = img.decodeJpg(source)!;
      expect((decoded.width, decoded.height), (8, 16));
    });

    test('a chain that loops is not read: decoded at once', () {
      final decoded = img.decodeJpg(jpegForDecoding(_malformed(loop: true)))!;
      expect((decoded.width, decoded.height), (8, 16));
    });

    test('segments that cannot be read: the file as it is', () {
      final cut = _photo().sublist(0, 60);
      expect(jpegForDecoding(cut), cut);
    });

    test('jpegPixels reads the frame header alone', () {
      expect(jpegPixels(_photo()), 16 * 8);
      expect(jpegPixels(_photo().sublist(0, 60)), isNull);
      expect(jpegPixels(_withoutSegment(_photo(), 0xC0)), isNull);
    });
  });

  group('uploadWithoutLocation', () {
    late Directory tmp;
    late Directory out;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('tsdm_location_');
      out = Directory('${tmp.path}${Platform.pathSeparator}out');
    });

    tearDown(() => tmp.deleteSync(recursive: true));

    UploadImageFile own(String name, List<int> bytes) => UploadImageFile(
      (File('${tmp.path}${Platform.pathSeparator}$name')..writeAsBytesSync(bytes)).path,
      temporary: false,
    );

    Future<PreparedUploadImage?> prepare(
      UploadImageFile file, {
      UploadImageFile? edited,
      ImageEdits edits = const ImageEdits(),
      bool Function(String filename)? accepts,
    }) => uploadWithoutLocation(
      file,
      edited ?? file,
      edits,
      bytes: File(file.path).readAsBytesSync(),
      dir: out,
      stem: 'edited_1',
      accepts: accepts ?? (_) => true,
    );

    test('a photo with a position goes as a copy without it, named as the file was; the file left as it is', () async {
      final photo = _photo();
      final file = own('IMG_0001.JPEG', photo);
      final prepared = (await prepare(file))!;
      expect(prepared.locationRemoved, isTrue);
      expect(prepared.file.temporary, isTrue);
      expect(prepared.file.path, '${out.path}${Platform.pathSeparator}edited_1.jpeg');
      expect(File(prepared.file.path).readAsBytesSync(), removeJpegLocation(photo)!.bytes);
      expect(File(file.path).readAsBytesSync(), photo);
    });

    test('nothing to take out: the file itself, nothing written', () async {
      final file = own('photo.jpg', _photo(gpsIn: null, xmp: null));
      expect(await prepare(file), (file: file, locationRemoved: false));
      expect(out.existsSync(), isFalse);
    });

    test('scaled by the edits: that copy, a position it had told', () async {
      final file = own('photo.jpg', _photo());
      const edits = ImageEdits(maxSide: 8);
      final edited = await writeEditedImage(file, edits, dir: out, stem: 'scaled', accepts: (_) => true);
      expect(edited, isNot(file));
      expect(_carriesPosition(File(edited.path).readAsBytesSync()), isFalse);
      expect(await prepare(file, edited: edited, edits: edits), (file: edited, locationRemoved: true));
    });

    for (final loop in [false, true]) {
      test('metadata that cannot be read safely${loop ? ', in a chain that loops' : ''}: written again from its '
          'pixels, upright, without any metadata; not told', () async {
        final file = own('photo.jpg', _malformed(loop: loop));
        final prepared = (await prepare(file))!;
        expect(prepared.locationRemoved, isFalse, reason: 'nothing was read: nothing is claimed');
        expect(prepared.file.path, '${out.path}${Platform.pathSeparator}edited_1.jpg');
        final sent = File(prepared.file.path).readAsBytesSync();
        expect(_carriesPosition(sent), isFalse);
        expect(_contains(sent, 'Exif'.codeUnits), isFalse);
        expect(_contains(sent, 'http://ns.adobe.com/xap/1.0/'.codeUnits), isFalse);
        final decoded = img.decodeJpg(sent)!;
        expect((decoded.width, decoded.height), (8, 16));
      });
    }

    test('one that cannot be written again either, or that the forum takes no longer as a JPEG: null', () async {
      expect(await prepare(own('a.jpg', _withoutSegment(_malformed(), 0xC0))), isNull);
      expect(await prepare(own('b.jpg', _malformed()), accepts: (name) => !name.endsWith('.jpg')), isNull);
      // Declaring 60000 by 60000 pixels: not decoded at all.
      final huge = _malformed();
      final frame = _segmentsOf(huge).takeWhile((s) => s.$1 != 0xC0).fold(2, (at, s) => at + s.$2.length);
      // SOF0: its length, the precision, then the height and the width.
      huge.setRange(frame + 5, frame + 9, [0xEA, 0x60, 0xEA, 0x60]);
      expect(await prepare(own('c.jpg', huge)), isNull);
    });

    test('a PNG goes as it is, nothing told', () async {
      final file = own('picture.png', img.encodePng(img.Image(width: 4, height: 4)));
      expect(await prepare(file), (file: file, locationRemoved: false));
    });
  });

  group('the setting', () {
    late AppDatabase db;
    late StorageProvider storage;
    late SettingsRepository settings;
    // Made outside the test zone: what it writes runs on real time.
    late SettingsBloc bloc;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      await settings.init();
      bloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
    });

    tearDown(() async {
      await bloc.close();
      await settings.dispose();
      await db.close();
    });

    test('on by default, also where the settings were stored before it; kept across a restart', () async {
      expect(SettingsKeys.removeImageLocation.defaultValue, isTrue);
      // A new database holds none of the settings: what a version before it stored, or a backup of it, reads the same.
      expect(settings.currentSettings.removeImageLocation, isTrue);
      await settings.setValue(SettingsKeys.removeImageLocation, false);
      final restarted = SettingsRepository(storage);
      await restarted.init();
      expect(restarted.currentSettings.removeImageLocation, isFalse);
      await restarted.dispose();
      expect(settings.currentSettings.copyWithKey(SettingsKeys.removeImageLocation, true).removeImageLocation, isTrue);
    });

    test('synced as a setting added later; in the diagnostics', () {
      expect([for (final s in syncedSettings) s.key], contains(SettingsKeys.removeImageLocation));
      expect(syncedSettingsAddedLater, contains('removeImageLocation'));
      expect(diagnosticSettingNames, contains('removeImageLocation'));
    });

    testWidgets('the switch in the upload settings turns it off', (tester) async {
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: BlocProvider<SettingsBloc>.value(
              value: bloc,
              child: Scaffold(body: ListView(children: [UploadImageSettingsGroup(settings.currentSettings)])),
            ),
          ),
        ),
      );
      expect(find.text(tr.imageUpload.settings.removeLocation), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('settings-remove-image-location')));
      for (var i = 0; i < 20 && settings.currentSettings.removeImageLocation; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(settings.currentSettings.removeImageLocation, isFalse);
    });
  });

  group('the post editor', () {
    late AppDatabase db;
    late SettingsRepository settings;
    late SettingsBloc settingsBloc;
    late _Forum forum;
    late Directory tmp;

    setUp(() async {
      TsdmAppApi.reset();
      FloodControl.reset();
      FormPostRepository.resetAbsence();
      db = AppDatabase(NativeDatabase.memory());
      final storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      final json = jsonDecode(File('test/data/tsdmapp/post_v16_edit_attach.json').readAsStringSync());
      forum = _Forum({...json as Map<String, dynamic>, 'uid': 1001, 'formhash': 'XXXXXXXX'});
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerSingleton<LocalDraftStore>(LocalDraftStore.memory())
        ..registerSingleton<RecentEmojiStore>(RecentEmojiStore.memory())
        ..registerFactory<NetClientProvider>(
          () => NetClientProvider.buildNoCookie(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
        );
      await settings.init();
      settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
      tmp = Directory.systemTemp.createTempSync('tsdm_location_');
    });

    tearDown(() async {
      await settingsBloc.close();
      await getIt.reset();
      await settings.dispose();
      await db.close();
      tmp.deleteSync(recursive: true);
    });

    /// Open the edit of post 9700005 and drop [photos] (by file name) on the editor together; settled once they went
    /// up (or not).
    Future<void> drop(WidgetTester tester, Map<String, Uint8List> photos) async {
      tester.view
        ..physicalSize = const Size(1000, 2000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // The files written for the upload go to a directory of the test.
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(channel, (call) async => '${tmp.path}/tmp');
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final files = {
        for (final MapEntry(:key, :value) in photos.entries) File('${tmp.path}/$key')..writeAsBytesSync(value): value,
      };
      final auth = AuthenticationRepository(user: const UserLoginInfo(username: 'Bob', uid: 1001));
      addTearDown(auth.dispose);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(body: Text('the thread before')),
          ),
          GoRoute(
            path: ScreenPaths.editPost,
            name: ScreenPaths.editPost,
            builder: (_, _) =>
                const PostEditPage(editType: PostEditType.editPost, fid: '7', tid: '9600003', pid: '9700005'),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        TranslationProvider(
          child: RepositoryProvider<AuthenticationRepository>.value(
            value: auth,
            child: BlocProvider<SettingsBloc>.value(
              value: settingsBloc,
              child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
            ),
          ),
        ),
      );
      unawaited(
        router.pushNamed(
          ScreenPaths.editPost,
          pathParameters: {'editType': '${PostEditType.editPost.index}', 'fid': '7'},
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await settle();
      await tester.pumpAndSettle();
      tester.widget<ImageDropArea>(find.byType(ImageDropArea)).onImages!([for (final file in files.keys) file.path]);
      // Up once the progress bar is gone again.
      await settle();
      for (var i = 0; i < 50 && find.byType(LinearProgressIndicator).evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 100));
      for (final MapEntry(key: file, :value) in files.entries) {
        expect(file.readAsBytesSync(), value, reason: "the member's own file is never changed");
      }
      final written = Directory('${tmp.path}/tmp/image_upload');
      expect(written.existsSync() ? written.listSync() : const <FileSystemEntity>[], isEmpty, reason: 'copies deleted');
    }

    Future<void> closePage(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }

    testWidgets('a photo goes up without its position, the picture as it was; told once', (tester) async {
      final photo = _photo();
      await drop(tester, {'photo.jpg': photo});
      final sent = forum.uploads.single;
      expect(_carriesPosition(sent), isFalse, reason: 'neither the Exif nor the XMP position went up');
      expect(_contains(sent, removeJpegLocation(photo)!.bytes), isTrue, reason: 'the rest went up as it was');
      expect(find.text(tr.shareReceive.uploadLocationRemoved), findsOneWidget);
      await closePage(tester);
    });

    testWidgets('several photos with a position in one batch: told once', (tester) async {
      await drop(tester, {'a.jpg': _photo(), 'b.jpg': _photo(little: false, gpsIn: 'exif')});
      expect(forum.uploads, hasLength(2));
      expect(forum.uploads.where(_carriesPosition), isEmpty);
      expect(find.text(tr.shareReceive.uploadLocationRemoved), findsOneWidget);
      // No other bar of it once that one is gone.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(seconds: 3));
      }
      expect(find.text(tr.shareReceive.uploadLocationRemoved), findsNothing);
      await closePage(tester);
    });

    testWidgets('a photo without a position goes as it is, nothing told', (tester) async {
      final photo = _photo(gpsIn: null, xmp: _xmpWithoutPosition);
      await drop(tester, {'photo.jpg': photo});
      expect(_contains(forum.uploads.single, photo), isTrue);
      expect(find.text(tr.shareReceive.uploadLocationRemoved), findsNothing);
      await closePage(tester);
    });

    testWidgets('with the setting off a photo goes as it is, nothing told', (tester) async {
      await tester.runAsync(() => settings.setValue(SettingsKeys.removeImageLocation, false));
      for (var i = 0; i < 10 && settingsBloc.state.settingsMap.removeImageLocation; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      expect(settingsBloc.state.settingsMap.removeImageLocation, isFalse);
      final photo = _photo();
      await drop(tester, {'photo.jpg': photo});
      expect(_contains(forum.uploads.single, photo), isTrue);
      expect(find.text(tr.shareReceive.uploadLocationRemoved), findsNothing);
      await closePage(tester);
    });

    testWidgets('a photo the forum refuses is told by the name it was picked with, not that of its copy', (
      tester,
    ) async {
      // 1 KB at most: the copy without the position is refused for its size, as the photo would have been.
      ((forum.form['attach'] as Map<String, dynamic>)['upload'] as Map<String, dynamic>)['max_kb'] = 1;
      await drop(tester, {'IMG_0001.jpg': _photo()});
      expect(forum.uploads, isEmpty);
      expect(find.text(tr.shareReceive.uploadRefusedSize(name: 'IMG_0001.jpg', limit: 1)), findsOneWidget);
      expect(find.text(tr.shareReceive.uploadLocationRemoved), findsNothing, reason: 'nothing went up');
      await closePage(tester);
    });

    testWidgets('a photo whose position cannot be taken out is not uploaded, and told so', (tester) async {
      await drop(tester, {'photo.jpg': _withoutSegment(_malformed(), 0xC0)});
      expect(forum.uploads, isEmpty);
      expect(find.text(tr.shareReceive.uploadLocationNotRemoved(name: 'photo.jpg')), findsOneWidget);
      expect(find.text(tr.shareReceive.uploadLocationRemoved), findsNothing);
      await closePage(tester);
    });
  });
}
