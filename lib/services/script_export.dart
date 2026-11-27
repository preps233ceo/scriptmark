import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../models.dart';
import '../screens/marked_copy.dart';
import 'export.dart';
import 'ocr.dart';

/// Exports students' scripts as PDFs: the original scans as they were
/// captured, the red-ink marked copies, or both. One PDF is shared as it
/// is; several are bundled into a ZIP (with the class results as a CSV).
class ScriptExport {
  /// The original pages, one image per PDF page, at the size they were scanned.
  static Future<File> originalPdf(Scheme scheme, StudentScript sc, String path) async {
    final doc = pw.Document(title: '${sc.studentName} – ${scheme.title}');
    final pageW = PdfPageFormat.a4.width;
    var added = 0;
    for (final p in sc.pagePaths) {
      final f = File(p);
      if (!f.existsSync()) continue;
      final img = pw.MemoryImage(await f.readAsBytes());
      final w = (img.width ?? 1).toDouble(), h = (img.height ?? 1).toDouble();
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat(pageW, pageW * h / w),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Image(img, fit: pw.BoxFit.fill),
      ));
      added++;
    }
    if (added == 0) {
      // Typed scripts have no scans: write the answers out instead.
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(40),
        build: (_) => [
          pw.Text(sc.studentName, style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
          pw.Text(scheme.title, style: const pw.TextStyle(fontSize: 12, color: PdfColors.grey700)),
          pw.SizedBox(height: 16),
          for (final q in scheme.questions) ...[
            pw.Text('${q.number}.', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            pw.Text((sc.results[q.id]?.studentAnswer ?? '').trim().isEmpty ? '(no answer)' : sc.results[q.id]!.studentAnswer.trim()),
            pw.SizedBox(height: 10),
          ],
        ],
      ));
    }
    final out = File(path);
    await out.writeAsBytes(await doc.save());
    return out;
  }

  /// Builds the files and opens the share sheet. Returns the shared file.
  static Future<File> share(
    Scheme scheme,
    List<StudentScript> scripts, {
    bool marked = true,
    bool original = false,
    String teacher = '',
    void Function(String)? onStatus,
  }) async {
    final out = await build(scheme, scripts, marked: marked, original: original, teacher: teacher, onStatus: onStatus);
    final zip = out.path.endsWith('.zip');
    await SharePlus.instance.share(ShareParams(
      files: [XFile(out.path, mimeType: zip ? 'application/zip' : 'application/pdf')],
      subject: zip ? '${scheme.title} – ${scripts.length} scripts' : '${scripts.first.studentName} – ${scheme.title}',
    ));
    return out;
  }

  /// One PDF when only one file is asked for, else a ZIP of PDFs plus results.csv.
  static Future<File> build(
    Scheme scheme,
    List<StudentScript> scripts, {
    bool marked = true,
    bool original = false,
    String teacher = '',
    void Function(String)? onStatus,
    Directory? tmpDir,
  }) async {
    assert(marked || original);
    final tmp = tmpDir ?? await getTemporaryDirectory();
    final dir = Directory('${tmp.path}/export_${DateTime.now().millisecondsSinceEpoch}')..createSync(recursive: true);
    final stem = scheme.fileStem;
    final files = <(File, String)>[]; // file, name inside the ZIP
    final used = <String>{};
    String nameFor(StudentScript sc) {
      final base = safeFileName(sc.studentName.isEmpty ? 'Student' : sc.studentName);
      var n = base.isEmpty ? 'Student' : base;
      for (var i = 2; used.contains(n); i++) {
        n = '${base}_$i';
      }
      used.add(n);
      return n;
    }

    for (var i = 0; i < scripts.length; i++) {
      final sc = scripts[i];
      final name = nameFor(sc);
      final progress = scripts.length > 1 ? ' (${i + 1} of ${scripts.length})' : '';
      if (marked) {
        onStatus?.call('Marking ${sc.studentName}$progress…');
        final f = await MarkedPdf.build(scheme, [sc], teacher: teacher, dir: dir);
        final dest = await f.rename('${dir.path}/${name}_marked.pdf');
        files.add((dest, original ? 'Marked/${name}_marked.pdf' : '${name}_marked.pdf'));
      }
      if (original) {
        onStatus?.call('Adding ${sc.studentName}\'s scans$progress…');
        final f = await originalPdf(scheme, sc, '${dir.path}/${name}_scan.pdf');
        files.add((f, marked ? 'Original scans/${name}_scan.pdf' : '${name}_scan.pdf'));
      }
    }

    if (files.length == 1) return files.single.$1;
    onStatus?.call('Making the ZIP…');
    final csv = File('${dir.path}/results.csv')..writeAsStringSync(ExportService.buildCsv(scheme, scripts));
    final what = marked && original ? 'scripts' : (marked ? 'marked_scripts' : 'scanned_scripts');
    final out = File('${tmp.path}/${stem}_$what.zip');
    if (out.existsSync()) out.deleteSync();
    final zip = ZipFileEncoder()..create(out.path);
    for (final f in files) {
      await zip.addFile(f.$1, f.$2);
    }
    await zip.addFile(csv, 'results.csv');
    await zip.close();
    return out;
  }
}
