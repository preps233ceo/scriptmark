import 'dart:io';
import 'dart:typed_data';

import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';

import '../models.dart';

/// On-device text recognition (Google ML Kit). Runs offline; this is
/// classic OCR, not generative AI.
class OcrService {
  static Future<String> readImage(String path) async {
    final rec = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final result = await rec.processImage(InputImage.fromFilePath(path));
      // Sort blocks top-to-bottom, then left-to-right, so answers keep order.
      final blocks = [...result.blocks];
      blocks.sort((a, b) {
        final dy = a.boundingBox.top - b.boundingBox.top;
        if (dy.abs() > 18) return dy.sign.toInt();
        return (a.boundingBox.left - b.boundingBox.left).sign.toInt();
      });
      return blocks.map((b) => b.lines.map((l) => l.text).join('\n')).join('\n');
    } finally {
      await rec.close();
    }
  }

  static Future<String> readPages(List<String> paths, {void Function(int done, int total)? onProgress}) async {
    final out = StringBuffer();
    for (var i = 0; i < paths.length; i++) {
      onProgress?.call(i, paths.length);
      out.writeln(await readImage(paths[i]));
    }
    onProgress?.call(paths.length, paths.length);
    return out.toString().trim();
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
