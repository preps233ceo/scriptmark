import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:scriptmark/models.dart';
import 'package:flutter/material.dart';
import 'package:scriptmark/services/script_export.dart';
import 'package:scriptmark/widgets/export_sheet.dart';

void main() {
  setUpAll(() async {
    final l = FontLoader('Caveat')..addFont(Future.value(ByteData.view(File('assets/fonts/Caveat-SemiBold.ttf').readAsBytesSync().buffer)));
    await l.load();
  });

  testWidgets('exports scans and marked copies, one as a PDF or many as a ZIP', (t) async {
    await t.runAsync(() async {
      final tmp = Directory.systemTemp.createTempSync('sm_export');
      final page = File('${tmp.path}/page.jpg')
        ..writeAsBytesSync(img.encodeJpg(img.Image(width: 600, height: 800)..clear(img.ColorRgb8(250, 250, 245))));
      final s = Scheme(title: 'Paper 2', questions: [Question(number: '1', type: QuestionType.manual, marks: 4)]);
      StudentScript script(String name) {
        final sc = StudentScript(schemeId: s.id, studentName: name, pagePaths: [page.path],
            layout: const [OcrLine(0, '1. some answer here', 60, 100, 400, 140)], pageSizes: [[600, 800]], rawText: '1. some answer here');
        sc.resultFor(s.questions.first.id)
          ..override = 3
          ..method = MarkMethod.teacher;
        return sc;
      }

      final ama = script('Ama Mensah'), kofi = script('Kofi'), kofi2 = script('Kofi');

      final one = await ScriptExport.build(s, [ama], marked: false, original: true, tmpDir: tmp);
      expect(one.path, endsWith('Ama_Mensah_scan.pdf'));
      expect(String.fromCharCodes(one.readAsBytesSync().take(5)), '%PDF-');

      final zip = await ScriptExport.build(s, [ama, kofi, kofi2], marked: true, original: true, tmpDir: tmp);
      expect(zip.path, endsWith('.zip'));
      final names = ZipDecoder().decodeBytes(zip.readAsBytesSync()).files.map((f) => f.name).toList()..sort();
      expect(names, [
        'Marked/Ama_Mensah_marked.pdf',
        'Marked/Kofi_2_marked.pdf',
        'Marked/Kofi_marked.pdf',
        'Original scans/Ama_Mensah_scan.pdf',
        'Original scans/Kofi_2_scan.pdf',
        'Original scans/Kofi_scan.pdf',
        'results.csv',
      ]);
      tmp.deleteSync(recursive: true);
    });
  });

  testWidgets('export sheet picks students and what to include', (t) async {
    final s = Scheme(title: 'Paper 2', questions: [Question(number: '1', marks: 4)]);
    final scripts = [
      for (final n in ['Ama', 'Kofi', 'Esi']) StudentScript(schemeId: s.id, studentName: n, pagePaths: const ['a.jpg'], rawText: ''),
    ];
    await t.pumpWidget(MaterialApp(
      home: Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () => showExportSheet(c, s, scripts), child: const Text('go')))),
    ));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(find.text('Students (3 of 3)'), findsOneWidget);
    expect(find.text('Share ZIP (3 PDFs)'), findsOneWidget);
    await t.tap(find.text('Original scans'));
    await t.pumpAndSettle();
    expect(find.text('Share ZIP (6 PDFs)'), findsOneWidget);
    await t.tap(find.text('Select none'));
    await t.pumpAndSettle();
    await t.tap(find.text('Kofi'));
    await t.tap(find.text('Marked copy (red ink)'));
    await t.pumpAndSettle();
    expect(find.text('Share PDF'), findsOneWidget);
  });
}
