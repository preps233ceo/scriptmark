import 'package:uuid/uuid.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();

/// How a question is marked by the rule engine.
enum QuestionType { mcq, trueFalse, exact, numeric, keywords, manual }

extension QuestionTypeX on QuestionType {
  String get label => switch (this) {
        QuestionType.mcq => 'Multiple choice',
        QuestionType.trueFalse => 'True / False',
        QuestionType.exact => 'Exact answer',
        QuestionType.numeric => 'Numeric',
        QuestionType.keywords => 'Keywords / points',
        QuestionType.manual => 'Manual (essay)',
      };

  String get short => switch (this) {
        QuestionType.mcq => 'MCQ',
        QuestionType.trueFalse => 'T/F',
        QuestionType.exact => 'Exact',
        QuestionType.numeric => 'Number',
        QuestionType.keywords => 'Keywords',
        QuestionType.manual => 'Manual',
      };
}

/// One marking point for keyword questions. [text] may hold alternatives
/// separated by `|`, e.g. "photosynthesis|photo-synthesis".
class KeywordPoint {
  String text;
  double marks;
  KeywordPoint({required this.text, this.marks = 1});

  List<String> get alternatives =>
      text.split('|').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  Map<String, dynamic> toJson() => {'text': text, 'marks': marks};
  factory KeywordPoint.fromJson(Map<String, dynamic> j) => KeywordPoint(
      text: j['text'] ?? '', marks: (j['marks'] ?? 1).toDouble());
}

class Question {
  String id;
  String number; // "1", "2a", ...
  QuestionType type;
  String prompt; // optional question text
  String answer; // MCQ letter(s), T/F, exact text (| alternatives), number
  double marks;
  double tolerance; // numeric tolerance
  bool tolerancePercent;
  List<KeywordPoint> keywords;
  bool fuzzy; // tolerate spelling / OCR slips
  String guidance; // free-text notes for the teacher / Claude
  /// Most marks available per assessment objective ("AO1".."AO4"); empty if
  /// the question is not split by AO.
  Map<String, double> ao;

  Question({
    String? id,
    required this.number,
    this.type = QuestionType.mcq,
    this.prompt = '',
    this.answer = '',
    this.marks = 1,
    this.tolerance = 0,
    this.tolerancePercent = false,
    List<KeywordPoint>? keywords,
    this.fuzzy = true,
    this.guidance = '',
    Map<String, double>? ao,
  })  : id = id ?? newId(),
        keywords = keywords ?? [],
        ao = ao ?? {};

  Map<String, dynamic> toJson() => {
        'id': id,
        'number': number,
        'type': type.name,
        'prompt': prompt,
        'answer': answer,
        'marks': marks,
        'tolerance': tolerance,
        'tolerancePercent': tolerancePercent,
        'keywords': keywords.map((e) => e.toJson()).toList(),
        'fuzzy': fuzzy,
        'guidance': guidance,
        if (ao.isNotEmpty) 'ao': ao,
      };

  factory Question.fromJson(Map<String, dynamic> j) => Question(
        id: j['id'],
        number: j['number'] ?? '',
        type: QuestionType.values.firstWhere((t) => t.name == j['type'],
            orElse: () => QuestionType.manual),
        prompt: j['prompt'] ?? '',
        answer: j['answer'] ?? '',
        marks: (j['marks'] ?? 1).toDouble(),
        tolerance: (j['tolerance'] ?? 0).toDouble(),
        tolerancePercent: j['tolerancePercent'] ?? false,
        keywords: ((j['keywords'] ?? []) as List)
            .map((e) => KeywordPoint.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        fuzzy: j['fuzzy'] ?? true,
        guidance: j['guidance'] ?? '',
        ao: _aoMap(j['ao']),
      );

  bool get hasAo => ao.values.any((v) => v > 0);

  Question copy() => Question.fromJson(toJson())..id = newId();

  /// Human readable summary of the expected answer.
  String get expectedSummary {
    switch (type) {
      case QuestionType.keywords:
        return keywords.map((k) => '${k.text} (${fmtMark(k.marks)})').join(', ');
      case QuestionType.numeric:
        final tol = tolerance == 0
            ? ''
            : ' ± ${fmtMark(tolerance)}${tolerancePercent ? '%' : ''}';
        return '$answer$tol';
      case QuestionType.manual:
        return guidance.isEmpty ? 'Marked by teacher' : guidance;
      default:
        return answer;
    }
  }
}

class Scheme {
  String id;
  String title;
  String subject;
  String className;
  DateTime createdAt;
  List<Question> questions;
  int colorIndex;

  Scheme({
    String? id,
    required this.title,
    this.subject = '',
    this.className = '',
    DateTime? createdAt,
    List<Question>? questions,
    this.colorIndex = 0,
  })  : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now(),
        questions = questions ?? [];

  double get totalMarks => questions.fold(0, (a, q) => a + q.marks);

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subject': subject,
        'className': className,
        'createdAt': createdAt.toIso8601String(),
        'questions': questions.map((e) => e.toJson()).toList(),
        'colorIndex': colorIndex,
      };

  factory Scheme.fromJson(Map<String, dynamic> j) => Scheme(
        id: j['id'],
        title: j['title'] ?? 'Untitled',
        subject: j['subject'] ?? '',
        className: j['className'] ?? '',
        createdAt: DateTime.tryParse(j['createdAt'] ?? '') ?? DateTime.now(),
        questions: ((j['questions'] ?? []) as List)
            .map((e) => Question.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        colorIndex: j['colorIndex'] ?? 0,
      );
}

enum MarkMethod { rule, claude, teacher, none }

class QuestionResult {
  String questionId;
  String studentAnswer;
  double? autoScore; // from rule engine or Claude
  double? override; // teacher's mark
  String reason;
  MarkMethod method;
  double confidence; // 0..1 how sure the engine is
  String? comment; // teacher's own red-ink comment (null = automatic)
  bool hideComment;
  double annotDx; // teacher's nudge of the red-ink marks, as a fraction of page width
  double annotDy;
  /// Marks awarded per assessment objective; empty unless marked by AO.
  Map<String, double> ao;
  /// Phrases on the page underlined as earning an AO (K, App, An, Ev).
  List<AoHighlight> highlights;

  QuestionResult({
    required this.questionId,
    this.studentAnswer = '',
    this.autoScore,
    this.override,
    this.reason = '',
    this.method = MarkMethod.none,
    this.confidence = 1,
    this.comment,
    this.hideComment = false,
    this.annotDx = 0,
    this.annotDy = 0,
    Map<String, double>? ao,
    List<AoHighlight>? highlights,
  })  : ao = ao ?? {},
        highlights = highlights ?? [];

  /// Sets the mark for one AO; the question's mark becomes the AO total.
  void setAo(String key, double v) {
    ao[key] = v;
    override = ao.values.fold<double>(0, (a, b) => a + b);
    method = MarkMethod.teacher;
  }

  double get score => override ?? autoScore ?? 0;
  bool get needsReview =>
      override == null && (autoScore == null || confidence < 0.6);

  Map<String, dynamic> toJson() => {
        'questionId': questionId,
        'studentAnswer': studentAnswer,
        'autoScore': autoScore,
        'override': override,
        'reason': reason,
        'method': method.name,
        'confidence': confidence,
        'comment': comment,
        'hideComment': hideComment,
        'annotDx': annotDx,
        'annotDy': annotDy,
        if (ao.isNotEmpty) 'ao': ao,
        if (highlights.isNotEmpty) 'highlights': highlights.map((h) => h.toJson()).toList(),
      };

  factory QuestionResult.fromJson(Map<String, dynamic> j) => QuestionResult(
        questionId: j['questionId'],
        studentAnswer: j['studentAnswer'] ?? '',
        autoScore: (j['autoScore'] as num?)?.toDouble(),
        override: (j['override'] as num?)?.toDouble(),
        reason: j['reason'] ?? '',
        method: MarkMethod.values.firstWhere((m) => m.name == j['method'],
            orElse: () => MarkMethod.none),
        confidence: (j['confidence'] ?? 1).toDouble(),
        comment: j['comment'],
        hideComment: j['hideComment'] ?? false,
        annotDx: (j['annotDx'] ?? 0).toDouble(),
        annotDy: (j['annotDy'] ?? 0).toDouble(),
        ao: _aoMap(j['ao']),
        highlights: ((j['highlights'] ?? []) as List)
            .map((e) => AoHighlight.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

/// A phrase in the student's writing underlined in red and labelled with the
/// assessment objective it earned. Box in page pixels, like [OcrLine].
class AoHighlight {
  final String ao; // "AO1".."AO4"
  final int page;
  final double l, t, r, b; // b: the underline's height at its left end
  final double s; // slope of the writing (dy/dx), 0 when level
  const AoHighlight(this.ao, this.page, this.l, this.t, this.r, this.b, [this.s = 0]);
  double get bRight => b + s * (r - l);
  Map<String, dynamic> toJson() => {'ao': ao, 'p': page, 'l': l, 't': t, 'r': r, 'b': b, if (s != 0) 's': s};
  factory AoHighlight.fromJson(Map<String, dynamic> j) => AoHighlight(j['ao'] ?? 'AO1', j['p'] ?? 0,
      (j['l'] as num).toDouble(), (j['t'] as num).toDouble(), (j['r'] as num).toDouble(), (j['b'] as num).toDouble(),
      ((j['s'] ?? 0) as num).toDouble());
}

/// One line of text found on a scanned page, with its box in page pixels.
class OcrLine {
  final int page;
  final String text;
  final double l, t, r, b;
  final double a; // slope of the line of writing (dy/dx): photos and handwriting are rarely level
  const OcrLine(this.page, this.text, this.l, this.t, this.r, this.b, [this.a = 0]);
  double get h => b - t;
  double get cy => (t + b) / 2;
  /// Height of the line's foot at [x]: the box bottom is its lowest point.
  double baseAt(double x) => a < 0 ? b + a * (x - l) : b - a * (r - x);
  Map<String, dynamic> toJson() => {'p': page, 's': text, 'l': l, 't': t, 'r': r, 'b': b, if (a != 0) 'a': a};
  factory OcrLine.fromJson(Map<String, dynamic> j) => OcrLine(j['p'] ?? 0, j['s'] ?? '',
      (j['l'] as num).toDouble(), (j['t'] as num).toDouble(), (j['r'] as num).toDouble(), (j['b'] as num).toDouble(),
      ((j['a'] ?? 0) as num).toDouble());
}

class StudentScript {
  String id;
  String schemeId;
  String studentName;
  String studentId;
  DateTime createdAt;
  List<String> pagePaths; // stored images of the scanned script
  String rawText; // OCR or typed text
  Map<String, QuestionResult> results; // by question id
  String source; // scan, photo, pdf, typed
  List<OcrLine> layout; // where text sits on each page (for red-ink marking)
  List<List<double>> pageSizes; // [width, height] per page, in pixels

  StudentScript({
    String? id,
    required this.schemeId,
    required this.studentName,
    this.studentId = '',
    DateTime? createdAt,
    List<String>? pagePaths,
    this.rawText = '',
    Map<String, QuestionResult>? results,
    this.source = 'typed',
    List<OcrLine>? layout,
    List<List<double>>? pageSizes,
  })  : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now(),
        pagePaths = pagePaths ?? [],
        results = results ?? {},
        layout = layout ?? [],
        pageSizes = pageSizes ?? [];

  QuestionResult resultFor(String qid) =>
      results.putIfAbsent(qid, () => QuestionResult(questionId: qid));

  double total(Scheme s) =>
      s.questions.fold(0, (a, q) => a + (results[q.id]?.score ?? 0));

  int reviewCount(Scheme s) =>
      s.questions.where((q) => results[q.id]?.needsReview ?? true).length;

  Map<String, dynamic> toJson() => {
        'id': id,
        'schemeId': schemeId,
        'studentName': studentName,
        'studentId': studentId,
        'createdAt': createdAt.toIso8601String(),
        'pagePaths': pagePaths,
        'rawText': rawText,
        'results': results.map((k, v) => MapEntry(k, v.toJson())),
        'source': source,
        'layout': layout.map((e) => e.toJson()).toList(),
        'pageSizes': pageSizes,
      };

  factory StudentScript.fromJson(Map<String, dynamic> j) => StudentScript(
        id: j['id'],
        schemeId: j['schemeId'],
        studentName: j['studentName'] ?? 'Student',
        studentId: j['studentId'] ?? '',
        createdAt: DateTime.tryParse(j['createdAt'] ?? '') ?? DateTime.now(),
        pagePaths: List<String>.from(j['pagePaths'] ?? []),
        rawText: j['rawText'] ?? '',
        results: ((j['results'] ?? {}) as Map).map((k, v) => MapEntry(
            k as String,
            QuestionResult.fromJson(Map<String, dynamic>.from(v)))),
        source: j['source'] ?? 'typed',
        layout: ((j['layout'] ?? []) as List).map((e) => OcrLine.fromJson(Map<String, dynamic>.from(e))).toList(),
        pageSizes: ((j['pageSizes'] ?? []) as List)
            .map((e) => (e as List).map((v) => (v as num).toDouble()).toList())
            .toList(),
      );
}

String fmtMark(double v) {
  if (v == v.roundToDouble()) return v.toInt().toString();
  return v.toStringAsFixed(1);
}

String gradeFor(double pct) {
  if (pct >= 80) return 'A';
  if (pct >= 70) return 'B';
  if (pct >= 60) return 'C';
  if (pct >= 50) return 'D';
  if (pct >= 40) return 'E';
  return 'F';
}

/// Cambridge-style assessment objectives, with the short labels teachers
/// write in the margin.
const aoKeys = ['AO1', 'AO2', 'AO3', 'AO4'];
const aoShort = {'AO1': 'K', 'AO2': 'App', 'AO3': 'An', 'AO4': 'Ev'};
const aoNames = {'AO1': 'Knowledge', 'AO2': 'Application', 'AO3': 'Analysis', 'AO4': 'Evaluation'};

Map<String, double> _aoMap(dynamic j) => j is Map
    ? {for (final e in j.entries) e.key.toString(): (e.value as num).toDouble()}
    : <String, double>{};

/// Marks available and awarded per AO across a whole script.
({Map<String, double> max, Map<String, double> got}) aoTotals(Scheme scheme, StudentScript sc) {
  final mx = <String, double>{}, got = <String, double>{};
  for (final q in scheme.questions) {
    if (!q.hasAo) continue;
    final r = sc.resultFor(q.id);
    for (final k in aoKeys) {
      final m = q.ao[k] ?? 0;
      if (m <= 0) continue;
      mx[k] = (mx[k] ?? 0) + m;
      got[k] = (got[k] ?? 0) + (r.ao[k] ?? 0);
    }
  }
  return (max: mx, got: got);
}
