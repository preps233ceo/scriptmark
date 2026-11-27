import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image/image.dart' as img;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';

import '../models.dart';

/// On-device text recognition (Google ML Kit). Runs offline; this is
/// classic OCR, not generative AI.
class OcrService {
  /// Reads one page: its text in reading order, every line's box, and the page size.
  static Future<OcrPage> readImage(String path, {int page = 0}) async {
    final rec = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final result = await rec.processImage(InputImage.fromFilePath(path));
      final blocks = [...result.blocks];
      blocks.sort((a, b) {
        final dy = a.boundingBox.top - b.boundingBox.top;
        if (dy.abs() > 18) return dy.sign.toInt();
        return (a.boundingBox.left - b.boundingBox.left).sign.toInt();
      });
      final lines = <OcrLine>[];
      for (final b in blocks) {
        for (final l in b.lines) {
          final r = l.boundingBox;
          // Slope of the writing from the line's bottom corners, so underlines can follow it.
          var slope = 0.0;
          final cp = l.cornerPoints;
          if (cp.length == 4 && (cp[2].x - cp[3].x).abs() > 20) {
            slope = ((cp[2].y - cp[3].y) / (cp[2].x - cp[3].x)).clamp(-0.3, 0.3).toDouble();
            if (slope.abs() < 0.008) slope = 0;
          }
          lines.add(OcrLine(page, l.text, r.left, r.top, r.right, r.bottom, slope));
        }
      }
      var (w, h) = await imageSize(path);
      // Photos with EXIF rotation report their stored size; ML Kit boxes are upright.
      final maxR = lines.fold<double>(0, (a, l) => l.r > a ? l.r : a);
      final maxB = lines.fold<double>(0, (a, l) => l.b > a ? l.b : a);
      if ((maxR > w * 1.02 || maxB > h * 1.02) && maxR <= h * 1.02 && maxB <= w * 1.02) {
        (w, h) = (h, w);
      }
      return OcrPage(lines.map((l) => l.text).join('\n'), lines, w, h);
    } finally {
      await rec.close();
    }
  }

  /// Real words read on a page: a quick measure of how well it was read.
  static int wordScore(String text) =>
      RegExp(r'[A-Za-z]{3,}').allMatches(text).where((m) => RegExp(r'[aeiouyAEIOUY]').hasMatch(m.group(0)!)).length;

  /// Like [readImage], but if the page reads badly it is also tried turned a
  /// quarter-turn each way (PDF pages printed sideways, photos taken rotated),
  /// and the best reading is kept. Returns the path actually read.
  static Future<(OcrPage, String)> readUpright(String path, {int page = 0}) async {
    final first = await readImage(path, page: page);
    if (wordScore(first.text) >= 25) return (first, path);
    var best = (first, path);
    for (final turn in [90, 270, 180]) {
      final out = '${path}_r$turn.jpg';
      final ok = await compute(_rotate, (path, out, turn));
      if (!ok) break;
      final p = await readImage(out, page: page);
      if (wordScore(p.text) > wordScore(best.$1.text) * 1.5 + 5) best = (p, out);
    }
    return best;
  }

  static bool _rotate((String, String, int) a) {
    final src = img.decodeImage(File(a.$1).readAsBytesSync());
    if (src == null) return false;
    File(a.$2).writeAsBytesSync(img.encodeJpg(img.copyRotate(src, angle: a.$3), quality: 90));
    return true;
  }

  /// Rebuilds table rows from line boxes: lines at the same height are joined
  /// left to right, so "1(a) | Explain … | 8" comes out as one line, the way
  /// mark-scheme tables are laid out.
  static String rowsText(List<OcrLine> lines) {
    final byPage = <int, List<OcrLine>>{};
    for (final l in lines) {
      byPage.putIfAbsent(l.page, () => []).add(l);
    }
    final out = StringBuffer();
    for (final page in (byPage.keys.toList()..sort())) {
      final ls = byPage[page]!..sort((a, b) => a.cy.compareTo(b.cy));
      final hs = ls.map((l) => l.h).toList()..sort();
      final tol = hs.isEmpty ? 10.0 : hs[hs.length ~/ 2] * 0.55;
      final rows = <List<OcrLine>>[];
      for (final l in ls) {
        if (rows.isNotEmpty && (l.cy - rows.last.first.cy).abs() <= tol) {
          rows.last.add(l);
        } else {
          rows.add([l]);
        }
      }
      for (final r in rows) {
        r.sort((a, b) => a.l.compareTo(b.l));
        out.writeln(r.map((l) => l.text).join('   '));
      }
    }
    return out.toString().trim();
  }

  static Future<(double, double)> imageSize(String path) async {
    final buf = await ui.ImmutableBuffer.fromFilePath(path);
    final desc = await ui.ImageDescriptor.encoded(buf);
    final size = (desc.width.toDouble(), desc.height.toDouble());
    desc.dispose();
    buf.dispose();
    return size;
  }

  static Future<OcrResult> readPages(List<String> paths, {void Function(int done, int total)? onProgress}) async {
    final text = StringBuffer();
    final lines = <OcrLine>[];
    final sizes = <List<double>>[];
    for (var i = 0; i < paths.length; i++) {
      onProgress?.call(i, paths.length);
      final p = await readImage(paths[i], page: i);
      text.writeln(p.text);
      lines.addAll(p.lines);
      sizes.add([p.width, p.height]);
    }
    onProgress?.call(paths.length, paths.length);
    return OcrResult(text.toString().trim(), lines, sizes);
  }

  /// Renders each page of a PDF to a PNG file so it can be read and shown.
  static Future<List<String>> pdfToImages(Uint8List pdf) async {
    final tmp = await getTemporaryDirectory();
    final out = <String>[];
    var i = 0;
    await for (final page in Printing.raster(pdf, dpi: 170)) {
      final png = await page.toPng();
      final f = File('${tmp.path}/pdfpage_${DateTime.now().microsecondsSinceEpoch}_${i++}.png');
      await f.writeAsBytes(png);
      out.add(f.path);
    }
    return out;
  }

  /// Opens Google's document scanner: live edge detection, auto-crop,
  /// perspective fix, clean-up filters and several pages per session.
  static Future<List<String>> scanDocument({int pageLimit = 20}) async {
    final scanner = DocumentScanner(
      options: DocumentScannerOptions(
        documentFormats: {DocumentFormat.jpeg},
        mode: ScannerMode.full,
        pageLimit: pageLimit,
        isGalleryImport: true,
      ),
    );
    try {
      final res = await scanner.scanDocument();
      return res.images ?? [];
    } finally {
      await scanner.close();
    }
  }
}

class OcrPage {
  final String text;
  final List<OcrLine> lines;
  final double width, height;
  OcrPage(this.text, this.lines, this.width, this.height);
}

class OcrResult {
  final String text;
  final List<OcrLine> lines;
  final List<List<double>> sizes;
  OcrResult(this.text, this.lines, this.sizes);
}

String describeSource(String s) => switch (s) {
      'scan' => 'Scanned',
      'photo' => 'Photos',
      'pdf' => 'PDF',
      _ => 'Typed',
    };

String safeFileName(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9_\- ]'), '').trim().replaceAll(' ', '_');

extension SchemeName on Scheme {
  String get fileStem => safeFileName(title.isEmpty ? 'results' : title);
}
