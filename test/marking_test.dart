import 'package:flutter_test/flutter_test.dart';
import 'package:scriptmark/marking/engine.dart';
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
}
