import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../models/tax_profile.dart';
import 'firestore_service.dart';

String? _footerCache;
bool _footerLoaded = false;

/// Call after owners change so the next quotation picks up the new PAN.
void clearPanFooterCache() => _footerLoaded = false;

/// Quotation footer line from the primary owner's PAN, or null if none is set.
Future<String?> currentPanFooter() async {
  if (_footerLoaded) return _footerCache;
  try {
    final owners = await FirestoreService().getDeclarantsOnce();
    final primary = owners.where(
      (d) => d.isPrimary && panPattern.hasMatch(d.pan),
    );
    _footerCache = primary.isEmpty
        ? null
        : 'PAN: ${primary.first.pan}  ·  Declaration u/s 393(4) of the Income-tax Act, 2025 '
              '(formerly 194C(6)) furnished';
    _footerLoaded = true;
  } catch (_) {
    // Offline or logged out: the quotation simply has no PAN line.
  }
  return _footerCache;
}

// ── Sensitive images: kept only in the app's private folder on this phone ──

Future<File> _file(String name) async {
  final dir = Directory(
    '${(await getApplicationDocumentsDirectory()).path}/tax_docs',
  );
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return File('${dir.path}/$name');
}

Future<Uint8List?> _read(String name) async {
  final f = await _file(name);
  return f.existsSync() ? f.readAsBytes() : null;
}

Future<Uint8List?> readPanPhoto(String declarantId) =>
    _read('pan_$declarantId.jpg');
Future<Uint8List?> readSignature(String declarantId) =>
    _read('sign_$declarantId.png');

Future<void> savePanPhoto(String declarantId, Uint8List bytes) async {
  final image = img.decodeImage(bytes);
  if (image == null) throw const FormatException('Not an image');
  final resized = image.width > 1600
      ? img.copyResize(image, width: 1600)
      : image;
  await (await _file(
    'pan_$declarantId.jpg',
  )).writeAsBytes(img.encodeJpg(resized, quality: 85));
}

/// [cleaned] must already be the output of [cleanSignature].
Future<void> saveSignature(String declarantId, Uint8List cleaned) async {
  await (await _file('sign_$declarantId.png')).writeAsBytes(cleaned);
}

/// Removes everything stored on the phone for an owner who is deleted.
Future<void> deleteOwnerFiles(String declarantId) async {
  final dir = (await _file('x')).parent;
  for (final f in dir.listSync().whereType<File>()) {
    final n = f.uri.pathSegments.last;
    if (n.contains('_${declarantId}_') ||
        n.startsWith('pan_$declarantId.') ||
        n.startsWith('sign_$declarantId.')) {
      f.deleteSync();
    }
  }
}

/// Notarised copy for one owner and financial year: a photo (.jpg) or a scanned PDF.
class AttestedCopy {
  final Uint8List bytes;
  final bool isPdf;
  final DateTime added;
  const AttestedCopy(this.bytes, this.isPdf, this.added);
}

String _attestedName(String declarantId, FinancialYear fy, String ext) =>
    'attested_${declarantId}_${fy.label}.$ext';

Future<AttestedCopy?> readAttested(String declarantId, FinancialYear fy) async {
  for (final ext in ['pdf', 'jpg']) {
    final f = await _file(_attestedName(declarantId, fy, ext));
    if (f.existsSync()) {
      return AttestedCopy(
        await f.readAsBytes(),
        ext == 'pdf',
        f.lastModifiedSync(),
      );
    }
  }
  return null;
}

Future<void> saveAttested(
  String declarantId,
  FinancialYear fy,
  Uint8List bytes, {
  required bool isPdf,
}) async {
  await removeAttested(declarantId, fy);
  if (isPdf) {
    await (await _file(
      _attestedName(declarantId, fy, 'pdf'),
    )).writeAsBytes(bytes);
    return;
  }
  final image = img.decodeImage(bytes);
  if (image == null) throw const FormatException('Not an image');
  final resized = image.width > 2000
      ? img.copyResize(image, width: 2000)
      : image;
  await (await _file(
    _attestedName(declarantId, fy, 'jpg'),
  )).writeAsBytes(img.encodeJpg(resized, quality: 85));
}

Future<void> removeAttested(String declarantId, FinancialYear fy) async {
  for (final ext in ['pdf', 'jpg']) {
    final f = await _file(_attestedName(declarantId, fy, ext));
    if (f.existsSync()) await f.delete();
  }
}

/// Turns a photo of a signature (on paper or a dark screen) into dark-blue
/// ink on a transparent background, cropped to the ink.
Uint8List cleanSignature(Uint8List bytes) {
  final src = img.decodeImage(bytes);
  if (src == null) throw const FormatException('Not an image');
  final s = src.width > 1200 ? img.copyResize(src, width: 1200) : src;

  // Transparent areas count as white paper, so cleaning twice is harmless.
  double lum(img.Pixel p) {
    final a = p.a / p.maxChannelValue;
    return (0.299 * p.r + 0.587 * p.g + 0.114 * p.b) * a + 255 * (1 - a);
  }

  // Background brightness from the four corners.
  final corners = [
    s.getPixel(0, 0),
    s.getPixel(s.width - 1, 0),
    s.getPixel(0, s.height - 1),
    s.getPixel(s.width - 1, s.height - 1),
  ];
  final bg = corners.map(lum).reduce((a, b) => a + b) / corners.length;

  // Contrast of each pixel against the background, scaled to the strongest
  // stroke so faint ink on a dark screen still prints solid.
  final diff = List.generate(
    s.height,
    (y) => List.generate(s.width, (x) => (lum(s.getPixel(x, y)) - bg).abs()),
  );
  final maxD = diff.expand((r) => r).fold<double>(0, math.max);
  final t = math.max(30.0, maxD * 0.3); // below this is paper texture / noise

  final out = img.Image(width: s.width, height: s.height, numChannels: 4);
  var minX = s.width, minY = s.height, maxX = -1, maxY = -1;
  for (var y = 0; y < s.height; y++) {
    for (var x = 0; x < s.width; x++) {
      final d = diff[y][x];
      final a = d < t || maxD <= t
          ? 0
          : math.min(255, ((d - t) / (maxD - t) * 255 * 1.5).round());
      out.setPixelRgba(x, y, 0x1A, 0x2A, 0x80, a);
      if (a > 0) {
        minX = math.min(minX, x);
        minY = math.min(minY, y);
        maxX = math.max(maxX, x);
        maxY = math.max(maxY, y);
      }
    }
  }
  if (maxX < 0) return Uint8List.fromList(img.encodePng(out));
  const pad = 8;
  final x0 = math.max(0, minX - pad), y0 = math.max(0, minY - pad);
  final cropped = img.copyCrop(
    out,
    x: x0,
    y: y0,
    width: math.min(s.width - x0, maxX - minX + 1 + 2 * pad),
    height: math.min(s.height - y0, maxY - minY + 1 + 2 * pad),
  );
  return Uint8List.fromList(img.encodePng(cropped));
}
