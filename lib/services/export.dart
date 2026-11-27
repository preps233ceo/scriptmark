import 'dart:io';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../models.dart';
import 'ocr.dart';

class ExportService {
  static String _csvCell(String s) {
    if (s.contains(RegExp(r'[",\n]'))) return '"${s.replaceAll('"', '""')}"';
    return s;
  }

  static String buildCsv(Scheme scheme, List<StudentScript> scripts) {
    final b = StringBuffer();
    final aoMax = scripts.isEmpty ? <String, double>{} : aoTotals(scheme, scripts.first).max;
    final aoCols = [for (final k in aoKeys) if (aoMax.containsKey(k)) k];
    final header = [
      'Student',
      'Student ID',
      ...scheme.questions.map((q) => 'Q${q.number} (/${fmtMark(q.marks)})'),
      for (final k in aoCols) '$k ${aoNames[k]} (/${fmtMark(aoMax[k]!)})',
      'Total (/${fmtMark(scheme.totalMarks)})',
      'Percent',
      'Grade',
    ];
    b.writeln(header.map(_csvCell).join(','));
    for (final s in scripts) {
      final total = s.total(scheme);
      final pct = scheme.totalMarks == 0 ? 0.0 : total / scheme.totalMarks * 100;
      b.writeln([
        s.studentName,
        s.studentId,
        ...scheme.questions.map((q) => fmtMark(s.results[q.id]?.score ?? 0)),
        for (final k in aoCols) fmtMark(aoTotals(scheme, s).got[k] ?? 0),
        fmtMark(total),
        pct.toStringAsFixed(1),
        gradeFor(pct),
      ].map(_csvCell).join(','));
    }
    return b.toString();
  }

  static Future<void> shareCsv(Scheme scheme, List<StudentScript> scripts) async {
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/${scheme.fileStem}_results.csv');
    await f.writeAsString(buildCsv(scheme, scripts));
    await SharePlus.instance.share(ShareParams(
      files: [XFile(f.path, mimeType: 'text/csv')],
      subject: '${scheme.title} results',
    ));
  }

  static Future<pw.ThemeData> _theme() async {
    final reg = pw.Font.ttf(await rootBundle.load('assets/fonts/PlusJakartaSans-Regular.ttf'));
    final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/PlusJakartaSans-Bold.ttf'));
    return pw.ThemeData.withFont(base: reg, bold: bold);
  }

  static const _ink = PdfColor.fromInt(0xFF1B1F3B);
  static const _accent = PdfColor.fromInt(0xFF4F46E5);
  static const _soft = PdfColor.fromInt(0xFFEEF0FF);

  static Future<File> buildPdf(Scheme scheme, List<StudentScript> scripts,
      {String teacher = '', String school = ''}) async {
    final doc = pw.Document(theme: await _theme());
    final date = DateFormat('d MMM yyyy').format(DateTime.now());
    final totals = scripts.map((s) => s.total(scheme)).toList();
    final aoMax = scripts.isEmpty ? <String, double>{} : aoTotals(scheme, scripts.first).max;
    final aoCols = [for (final k in aoKeys) if (aoMax.containsKey(k)) k];
    final avg = totals.isEmpty ? 0.0 : totals.reduce((a, b) => a + b) / totals.length;
    final tm = scheme.totalMarks == 0 ? 1.0 : scheme.totalMarks;

    pw.Widget header(String title) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(school.isEmpty ? 'ScriptMark' : school,
                style: const pw.TextStyle(color: _accent, fontSize: 10)),
            pw.SizedBox(height: 2),
            pw.Text(title, style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: _ink)),
            pw.Text(
                [scheme.subject, scheme.className, if (teacher.isNotEmpty) teacher, date]
                    .where((e) => e.isNotEmpty)
                    .join('  ·  '),
                style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
            pw.SizedBox(height: 12),
          ],
        );

    // Class summary
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      header: (_) => header('${scheme.title} — Results'),
      build: (_) => [
        pw.Row(children: [
          _stat('Scripts', '${scripts.length}'),
          _stat('Average', '${fmtMark(double.parse(avg.toStringAsFixed(1)))} / ${fmtMark(scheme.totalMarks)}'),
          _stat('Average %', '${(avg / tm * 100).toStringAsFixed(1)}%'),
          _stat('Highest', totals.isEmpty ? '-' : fmtMark(totals.reduce((a, b) => a > b ? a : b))),
        ]),
        pw.SizedBox(height: 16),
        pw.TableHelper.fromTextArray(
          headers: ['#', 'Student', for (final k in aoCols) aoShort[k]!, 'Total', '%', 'Grade'],
          data: [
            for (var i = 0; i < scripts.length; i++)
              [
                '${i + 1}',
                scripts[i].studentName,
                for (final k in aoCols) '${fmtMark(aoTotals(scheme, scripts[i]).got[k] ?? 0)}/${fmtMark(aoMax[k]!)}',
                '${fmtMark(totals[i])} / ${fmtMark(scheme.totalMarks)}',
                (totals[i] / tm * 100).toStringAsFixed(1),
                gradeFor(totals[i] / tm * 100),
              ]
          ],
          headerStyle: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold, fontSize: 10),
          headerDecoration: const pw.BoxDecoration(color: _accent),
          cellStyle: const pw.TextStyle(fontSize: 10),
          oddRowDecoration: const pw.BoxDecoration(color: _soft),
          cellAlignments: {0: pw.Alignment.center},
        ),
        pw.SizedBox(height: 20),
        pw.Text('Question analysis', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold, color: _ink)),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: ['Question', 'Type', 'Max', 'Average', 'Full marks'],
          data: [
            for (final q in scheme.questions)
              () {
                final scores = scripts.map((s) => s.results[q.id]?.score ?? 0).toList();
                final a = scores.isEmpty ? 0.0 : scores.reduce((x, y) => x + y) / scores.length;
                final full = scores.where((v) => v >= q.marks).length;
                return ['Q${q.number}', q.type.short, fmtMark(q.marks), a.toStringAsFixed(2), '$full / ${scores.length}'];
              }()
          ],
          headerStyle: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold, fontSize: 10),
          headerDecoration: const pw.BoxDecoration(color: _ink),
          cellStyle: const pw.TextStyle(fontSize: 10),
          oddRowDecoration: const pw.BoxDecoration(color: _soft),
        ),
      ],
    ));

    // One page per student
    for (final s in scripts) {
      final total = s.total(scheme);
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        header: (_) => header(s.studentName),
        build: (_) => [
          pw.Row(children: [
            _stat('Score', '${fmtMark(total)} / ${fmtMark(scheme.totalMarks)}'),
            _stat('Percent', '${(total / tm * 100).toStringAsFixed(1)}%'),
            _stat('Grade', gradeFor(total / tm * 100)),
          ]),
          pw.SizedBox(height: 14),
          pw.TableHelper.fromTextArray(
            headers: ['Q', 'Answer given', 'Mark', 'Comment'],
            columnWidths: {
              0: const pw.FixedColumnWidth(30),
              1: const pw.FlexColumnWidth(3),
              2: const pw.FixedColumnWidth(48),
              3: const pw.FlexColumnWidth(3),
            },
            data: [
              for (final q in scheme.questions)
                () {
                  final r = s.results[q.id];
                  return [
                    q.number,
                    (r?.studentAnswer ?? '').replaceAll('\n', ' '),
                    '${fmtMark(r?.score ?? 0)}/${fmtMark(q.marks)}',
                    r?.reason ?? '',
                  ];
                }()
            ],
            headerStyle: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold, fontSize: 9),
            headerDecoration: const pw.BoxDecoration(color: _accent),
            cellStyle: const pw.TextStyle(fontSize: 9),
            oddRowDecoration: const pw.BoxDecoration(color: _soft),
          ),
        ],
      ));
    }

    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/${scheme.fileStem}_results.pdf');
    await f.writeAsBytes(await doc.save());
    return f;
  }

  static pw.Widget _stat(String label, String value) => pw.Expanded(
        child: pw.Container(
          margin: const pw.EdgeInsets.only(right: 8),
          padding: const pw.EdgeInsets.all(10),
          decoration: pw.BoxDecoration(color: _soft, borderRadius: pw.BorderRadius.circular(8)),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(label, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
            pw.SizedBox(height: 2),
            pw.Text(value, style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold, color: _ink)),
          ]),
        ),
      );

  static Future<void> sharePdf(Scheme scheme, List<StudentScript> scripts,
      {String teacher = '', String school = ''}) async {
    final f = await buildPdf(scheme, scripts, teacher: teacher, school: school);
    await SharePlus.instance.share(ShareParams(
      files: [XFile(f.path, mimeType: 'application/pdf')],
      subject: '${scheme.title} results',
    ));
  }
}
