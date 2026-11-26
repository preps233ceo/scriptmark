// Renders marked copies to test/goldens/ for visual review.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scriptmark/marking/engine.dart';
import 'package:scriptmark/marking/red_ink.dart';
import 'package:scriptmark/marking/segmenter.dart';
import 'package:scriptmark/models.dart';

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    l.addFont(Future.value(ByteData.view(File('assets/fonts/$f').readAsBytesSync().buffer)));
  }
  await l.load();
}

Scheme _scheme() => Scheme(title: 'Integrated Science — End of Term', questions: [
      Question(number: '1', type: QuestionType.mcq, answer: 'B'),
      Question(number: '2', type: QuestionType.mcq, answer: 'D'),
      Question(number: '3', type: QuestionType.trueFalse, answer: 'False'),
      Question(number: '4', type: QuestionType.numeric, answer: '9.8', tolerance: 0.1, marks: 2),
      Question(number: '5', type: QuestionType.keywords, marks: 3, keywords: [
        KeywordPoint(text: 'chlorophyll'),
        KeywordPoint(text: 'sunlight|light energy'),
        KeywordPoint(text: 'carbon dioxide|co2'),
      ]),
      Question(number: '6', type: QuestionType.manual, marks: 4),
    ]);

Future<void> _save(ui.Image img, String name) async {
  final bytes = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  File('test/goldens/$name.png').writeAsBytesSync(bytes);
}

void main() {
  setUpAll(() async {
    await _font('Caveat', ['Caveat-SemiBold.ttf']);
    await _font('Kalam', ['Kalam-Regular.ttf']);
    await _font('PlusJakartaSans', ['PlusJakartaSans-SemiBold.ttf']);
  });

  test('auto comments', () {
    final q = Question(number: '2', type: QuestionType.mcq, answer: 'D');
    final r = QuestionResult(questionId: q.id, studentAnswer: 'A', autoScore: 0, method: MarkMethod.rule);
    expect(RedInk.autoComment(q, r), 'Ans: D');
    final k = _scheme().questions[4];
    final rk = QuestionResult(questionId: k.id, studentAnswer: 'light energy and chlorophyll', autoScore: 2, method: MarkMethod.rule);
    expect(RedInk.autoComment(k, rk), 'Missing: carbon dioxide');
  });

  testWidgets('scanned page', (t) async {
    await t.runAsync(() async {
      final s = _scheme();
      final lines = (jsonDecode(File('test/fixtures/page1.json').readAsStringSync()) as List)
          .map((e) => OcrLine.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final sc = StudentScript(schemeId: s.id, studentName: 'Kofi Boateng', pagePaths: ['test/fixtures/page1.jpg'],
          layout: lines, pageSizes: [[1240, 1754]], rawText: lines.map((l) => l.s).join('\n'));
      final split = Segmenter.split(sc.rawText, s);
      for (final q in s.questions) {
        sc.resultFor(q.id).studentAnswer = split[q.id] ?? '';
      }
      MarkingEngine.markScript(s, sc);
      sc.resultFor(s.questions[5].id).override = 3;
      final m = RedInk.build(s, sc, teacher: 'Mr. John Mensah');
      final codec = await ui.instantiateImageCodec(File('test/fixtures/page1.jpg').readAsBytesSync());
      final bg = (await codec.getNextFrame()).image;
      await _save(await RedInkPainter.renderPage(m, 0, background: bg, teacher: 'Mr. John Mensah'), 'red_ink_scanned');
    });
  });

  testWidgets('typed sheet', (t) async {
    await t.runAsync(() async {
      final s = _scheme();
      final sc = StudentScript(schemeId: s.id, studentName: 'Ama Mensah');
      final ans = ['B', 'C', 'F', '9.81', 'Plants trap sunlight with chlorophyll and take in CO2', 'Water evaporates, condenses into clouds, then falls as rain'];
      for (var i = 0; i < ans.length; i++) {
        sc.resultFor(s.questions[i].id).studentAnswer = ans[i];
      }
      MarkingEngine.markScript(s, sc);
      sc.resultFor(s.questions[5].id).override = 4;
      final m = RedInk.build(s, sc);
      await _save(await RedInkPainter.renderPage(m, 0, teacher: 'Mr. John'), 'red_ink_typed');
    });
  });
}

extension on OcrLine {
  String get s => text;
}
