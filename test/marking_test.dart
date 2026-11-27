import 'package:scriptmark/services/ocr.dart';
import 'package:scriptmark/marking/cambridge.dart';
import 'dart:io';
import 'dart:ui' show Rect;
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:scriptmark/marking/engine.dart';
import 'package:scriptmark/marking/printed.dart';
import 'package:scriptmark/marking/red_ink.dart';
import 'package:scriptmark/marking/segmenter.dart';
import 'package:scriptmark/models.dart';

void main() {
  group('rule engine', () {
    test('mcq', () {
      final q = Question(number: '1', type: QuestionType.mcq, answer: 'B', marks: 1);
      expect(MarkingEngine.mark(q, 'B').score, 1);
      expect(MarkingEngine.mark(q, '(b)').score, 1);
      expect(MarkingEngine.mark(q, 'Answer: B').score, 1);
      expect(MarkingEngine.mark(q, 'C').score, 0);
      expect(MarkingEngine.mark(q, 'A C').score, 0);
    });
    test('true false', () {
      final q = Question(number: '2', type: QuestionType.trueFalse, answer: 'False', marks: 1);
      expect(MarkingEngine.mark(q, 'F').score, 1);
      expect(MarkingEngine.mark(q, 'false').score, 1);
      expect(MarkingEngine.mark(q, 'Flase').score, 1);
      expect(MarkingEngine.mark(q, 'True').score, 0);
    });
    test('numeric with working and tolerance', () {
      final q = Question(number: '3', type: QuestionType.numeric, answer: '9.8', marks: 2, tolerance: 0.1);
      expect(MarkingEngine.mark(q, 'g = 9.81 m/s2').score, 2);
      expect(MarkingEngine.mark(q, 'F = ma = 2 x 4.9 = 9.8').score, 2);
      expect(MarkingEngine.mark(q, '10.5').score, 0);
      final p = Question(number: '4', type: QuestionType.numeric, answer: '1200', marks: 1, tolerance: 5, tolerancePercent: true);
      expect(MarkingEngine.mark(p, '1,230 J').score, 1);
    });
    test('exact with alternatives and fuzzy', () {
      final q = Question(number: '5', type: QuestionType.exact, answer: 'mitochondria|mitochondrion', marks: 1);
      expect(MarkingEngine.mark(q, 'Mitochondria').score, 1);
      expect(MarkingEngine.mark(q, 'mitochondrion.').score, 1);
      expect(MarkingEngine.mark(q, 'mitochondira').score, 1);
      expect(MarkingEngine.mark(q, 'nucleus').score, 0);
    });
    test('keywords', () {
      final q = Question(number: '6', type: QuestionType.keywords, marks: 3, keywords: [
        KeywordPoint(text: 'chlorophyll'),
        KeywordPoint(text: 'sunlight|light energy'),
        KeywordPoint(text: 'carbon dioxide|co2'),
      ]);
      expect(MarkingEngine.mark(q, 'Plants use light energy and chlorophyl to make food').score, 2);
      expect(MarkingEngine.mark(q, 'needs sunlight, CO2 and chlorophyll').score, 3);
      expect(MarkingEngine.mark(q, 'water').score, 0);
    });
  });

  group('segmenter', () {
    final scheme = Scheme(title: 't', questions: [
      Question(number: '1', answer: 'A'),
      Question(number: '2', answer: 'C'),
      Question(number: '3a', type: QuestionType.exact, answer: 'x'),
      Question(number: '3b', type: QuestionType.exact, answer: 'y'),
      Question(number: '4', type: QuestionType.numeric, answer: '3.5'),
    ]);
    test('splits numbered answers and sub-parts', () {
      const text = 'Name: Kofi\n1. A\n2) c\n3. (a) evaporation\n(b) condensation\n4. 7/2 = 3.5';
      final r = Segmenter.split(text, scheme);
      expect(r[scheme.questions[0].id], 'A');
      expect(r[scheme.questions[1].id], 'c');
      expect(r[scheme.questions[2].id], 'evaporation');
      expect(r[scheme.questions[3].id], 'condensation');
      expect(r[scheme.questions[4].id], '7/2 = 3.5');
    });
    test('printed exam labels without a dot: "1 (a)", "(b)"', () {
      final s = Scheme(title: 't', questions: [
        for (final n in ['1(a)', '1(b)', '2(a)', '2(b)']) Question(number: n, type: QuestionType.manual),
      ]);
      const text = 'Paper 2\n1 hour 30 minutes\n1 (a) Explain two reasons\nlack of capital\n'
          '(b) Explain why the factors matter\nexperience\n2 (a) Explain two reasons\nmeet needs\n(b) State the advantages\nquality';
      final r = Segmenter.split(text, s);
      expect(r[s.questions[0].id], 'Explain two reasons\nlack of capital');
      expect(r[s.questions[1].id], 'Explain why the factors matter\nexperience');
      expect(r[s.questions[2].id], 'Explain two reasons\nmeet needs');
      expect(r[s.questions[3].id], 'State the advantages\nquality');
    });
    test('inline MCQ row', () {
      final s = Scheme(title: 't', questions: [Question(number: '1'), Question(number: '2'), Question(number: '3')]);
      final r = Segmenter.split('1. B 2. D 3. A', s);
      expect(r[s.questions[1].id], 'D');
    });
  });

  group('scheme parser', () {
    test('parses mixed scheme text', () {
      final qs = SchemeParser.parse('1. B\n2. True\n3. 9.8 [2]\n4. chlorophyll; sunlight; carbon dioxide\n5. Accra');
      expect(qs.length, 5);
      expect(qs[0].type, QuestionType.mcq);
      expect(qs[1].type, QuestionType.trueFalse);
      expect(qs[2].type, QuestionType.numeric);
      expect(qs[2].marks, 2);
      expect(qs[3].type, QuestionType.keywords);
      expect(qs[3].keywords.length, 3);
      expect(qs[3].marks, 3);
      expect(qs[4].type, QuestionType.exact);
    });
    test('answer key row', () {
      final qs = SchemeParser.parse('1. A  2. C  3. D  4. B');
      expect(qs.map((q) => q.answer).join(), 'ACDB');
    });
  });

  test('assessment objective marks', () {
    final q = Question(number: '1(a)', type: QuestionType.manual, marks: 8, ao: {'AO1': 2, 'AO2': 2, 'AO3': 4});
    final s = Scheme(title: 'P2', questions: [q, Question(number: '2', marks: 1)]);
    final sc = StudentScript(schemeId: s.id, studentName: 'A');
    final r = sc.resultFor(q.id)
      ..setAo('AO1', 2)
      ..setAo('AO2', 1)
      ..setAo('AO3', 3);
    expect(r.score, 6);
    final t = aoTotals(s, sc);
    expect(t.max, {'AO1': 2.0, 'AO2': 2.0, 'AO3': 4.0});
    expect(t.got['AO3'], 3);
    final back = Question.fromJson(q.toJson());
    expect(back.ao['AO3'], 4);
    expect(QuestionResult.fromJson(r.toJson()).ao['AO2'], 1);
    expect(Question(number: '3').toJson().containsKey('ao'), isFalse);
  });

  test('locates a quoted phrase for an AO underline', () {
    const lines = [
      OcrLine(0, 'Reason 1: lack of capital', 0, 0, 250, 20),
      OcrLine(0, 'she has been a sole trader for 10 years', 0, 30, 390, 50),
    ];
    final h = RedInk.locate(lines, 'sole trader for 10 years', 'AO2')!;
    expect(h.t, 30);
    expect(h.l, greaterThan(100));
    expect(h.r, closeTo(390, 15));
    expect(RedInk.locate(lines, 'photosynthesis', 'AO1'), isNull);
  });

  group('cambridge scheme', () {
    test('reads a Paper 2 style table and skips the marking principles', () {
      const text = r'''Generic Marking Principles
1. Marks must be awarded in line with the specific content of the mark scheme.
2. Marks awarded are always whole marks.
 Question                     Answer                                   Marks
    1(a)       Explain two possible reasons why Bethany wants the business to     8
               remain small.
               Award 1 mark for each relevant reason (maximum of two reasons):
               •   to stay as her own boss
               •   lack of capital to expand
    1(b)       Explain why the following three factors are important to Bethany      12
                Level                            Description                             Marks
                  3     Sound application of knowledge and understanding of              9–12
 Question                     Answer                                   Marks
    1(b)       Relevant points might include:
               •   Knowledge of new technology
    2(a)       Identify four fixed costs a business might have.   4 | Only award the first four.
               Points might include:
               •   Rent/rates/storage costs
               •   Insurance
               •   Advertising
               •   Salaries
    2(b)       Calculate the working capital.
               Correct answer: $140 million [2]
               2
''';
      expect(CambridgeParser.looks(text), isTrue);
      final qs = SchemeParser.parse(text);
      expect(qs.map((q) => q.number), ['1(a)', '1(b)', '2(a)', '2(b)']);
      expect(qs.map((q) => q.marks), [8, 12, 4, 2]);
      expect(qs[0].prompt, 'Explain two possible reasons why Bethany wants the business to remain small.');
      expect(qs[1].type, QuestionType.manual);
      expect(qs[1].guidance, contains('Knowledge of new technology'));
      expect(qs[1].ao, {'AO1': 3.0, 'AO2': 2.0, 'AO3': 3.0, 'AO4': 4.0});
      expect(qs[2].type, QuestionType.keywords);
      expect(qs[2].keywords.first.text, 'rent|rates|storage costs');
      expect(qs[3].type, QuestionType.numeric);
      expect(qs[3].answer, '140');
      for (final q in qs) {
        expect(q.ao.values.fold<double>(0, (a, b) => a + b), q.marks);
      }
    });
    test('bundled schemes load and add up to 80', () {
      for (final f in ['assets/schemes/7115_11_june2024.json', 'assets/schemes/7115_02_specimen.json']) {
        final j = jsonDecode(File(f).readAsStringSync()) as Map<String, dynamic>;
        final s = Scheme.fromJson({...j, 'questions': j['questions']});
        expect(s.totalMarks, 80);
        expect(s.questions.every((q) => q.hasAo), isTrue);
      }
    });
    test('rebuilds table rows from OCR line boxes', () {
      const lines = [
        OcrLine(0, '1(a)', 10, 100, 40, 120),
        OcrLine(0, 'Explain two reasons', 80, 102, 300, 121),
        OcrLine(0, '8', 600, 99, 610, 119),
        OcrLine(0, 'Award 1 mark', 80, 140, 200, 160),
      ];
      expect(OcrService.rowsText(lines), '1(a)   Explain two reasons   8\nAward 1 mark');
    });
  });
  group('question paper scripts', () {
    // A Cambridge-style answer booklet: printed question, "Reason 1:" lines,
    // handwriting (taller boxes), and an answer that runs onto the next page.
    Scheme scheme() => Scheme(title: 'P2', questions: [
          Question(number: '1(a)', type: QuestionType.manual, marks: 8,
              prompt: 'Explain two possible reasons why Bethany wants the business to remain small.'),
          Question(number: '1(b)', type: QuestionType.manual, marks: 12,
              prompt: 'Explain why the following three factors are important to Bethany when choosing a business partner:',
              guidance: 'Explain why ... partner:\n• knowledge of new technology\n• experience in managing a health spa\n• capital to invest.\nLevel 3 ...'),
          Question(number: '2(a)', type: QuestionType.manual, marks: 8,
              prompt: 'Explain two reasons why it is important to Bethany to identify changes in customer preferences.'),
        ]);
    const lines = [
      OcrLine(0, 'Candidates answer on the Question Paper.', 40, 500, 500, 520),
      OcrLine(0, 'Write your Centre number, candidate number and name', 40, 560, 700, 580),
      OcrLine(0, 'The number of marks is given in brackets [ ] at the end of each question', 40, 600, 800, 620),
      OcrLine(1, '1 (a) Explain two possible reasons why Bethany wants the business to remain small.', 100, 100, 1100, 120),
      OcrLine(1, 'Reason 1:', 150, 170, 260, 190),
      OcrLine(1, 'Bethany is a sole trader', 300, 150, 900, 200),
      OcrLine(1, 'Explanation:', 150, 260, 300, 280),
      OcrLine(1, 'she does not have a partner to share profits', 320, 240, 1150, 290),
      OcrLine(1, 'Reason 2:', 150, 400, 260, 420),
      OcrLine(1, 'she is very busy', 300, 380, 800, 430),
      OcrLine(2, '(b) Explain why the following three factors are important to Bethany when choosing a business', 100, 100, 1150, 120),
      OcrLine(2, 'partner:', 120, 125, 200, 143),
      OcrLine(2, 'Knowledge of new technology:', 150, 300, 420, 320),
      OcrLine(2, 'customers want new technology in the spa', 440, 280, 1150, 330),
      OcrLine(3, 'capital means the partner can invest a lot of money', 150, 200, 1100, 250),
      OcrLine(3, 'Reason 4:', 150, 400, 260, 420),
      OcrLine(3, 'so the business runs smoother', 300, 380, 1000, 430),
      OcrLine(4, '2 (a) Explain two reasons why it is important to Bethany to identify changes in customer', 100, 100, 1150, 120),
      OcrLine(4, 'preferences.', 120, 125, 230, 143),
      OcrLine(4, 'Reason 1: to keep customers coming in', 150, 180, 1000, 230),
    ];

    test('"Reason 4:" is not question 4', () {
      final s = Scheme(title: 't', questions: [
        Question(number: '1', marks: 2),
        Question(number: '4', marks: 2),
      ]);
      final hits = Segmenter.labelHits('1. Reason 4: it is cheaper\nWay 2: faster\n4. answer', s);
      expect(hits.length, 2);
      expect(hits[1].start, greaterThan(30));
    });

    test('printed question text, instructions and answer labels are recognised', () {
      final p = PrintedText.flags(lines, scheme());
      String flagged(bool v) => [for (var i = 0; i < lines.length; i++) if (p[i] == v) lines[i].text].join(' | ');
      for (final t in ['Candidates', 'Write your', 'number of marks', '1 (a) Explain', 'Reason 1:', 'Explanation:', '(b) Explain', 'partner:', 'Knowledge of new technology:', 'preferences.']) {
        expect(flagged(true), contains(t));
      }
      for (final t in ['sole trader', 'share profits', 'very busy', 'customers want', 'capital means', 'keep customers']) {
        expect(flagged(false), contains(t));
      }
    });

    test('marks go on the student\'s answers, on every page, never on the print', () {
      final s = scheme();
      final sc = StudentScript(schemeId: s.id, studentName: 'J', pagePaths: ['0', '1', '2', '3', '4'],
          layout: lines, pageSizes: List.filled(5, [1240.0, 1754.0]), rawText: lines.map((l) => l.text).join('\n'));
      for (final q in s.questions) {
        sc.resultFor(q.id)
          ..override = 4
          ..comment = 'Good point';
      }
      // One underline on the printed question, one on handwriting.
      sc.resultFor(s.questions[0].id).highlights.addAll([
        AoHighlight('AO1', 1, 300, 100, 600, 120),
        AoHighlight('AO1', 1, 300, 150, 700, 200),
      ]);
      final m = RedInk.build(s, sc);
      final pagesOf = [for (final q in m.marks) q.page];
      expect(pagesOf, [1, 2, 4]); // nothing on the cover; 2(a) found on its own page
      expect(m.highlights.length, 1);
      expect(m.highlights.single.h.t, 150);
      // Page 3 (1(b) running on) is still marked.
      expect(m.seen.map((x) => x.page), [3]);
      final pf = PrintedText.flags(lines, s);
      for (final q in m.marks) {
        final c = Rect.fromLTWH(q.commentAt.dx, q.commentAt.dy, 200, q.unit * 4);
        for (var i = 0; i < lines.length; i++) {
          final l = lines[i];
          if (pf[i] && l.page == q.page) {
            expect(Rect.fromLTRB(l.l, l.t, l.r, l.b).overlaps(c), isFalse, reason: 'comment on printed "${l.text}"');
          }
        }
        expect(q.margin.dy, greaterThan(140)); // beside the answer, not the question
      }
    });
  });
}
