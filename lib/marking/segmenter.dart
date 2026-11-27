import '../models.dart';
import 'cambridge.dart';

/// Normalises a question label such as "Q1(a)", "1 a" or "1a." to "1a".
String normQ(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'^q(uestion)?\.?\s*'), '').replaceAll(RegExp(r'[^0-9a-z]'), '');

/// Splits the text of a student's script into answers per question number.
/// Only labels that exist in the scheme are used, so stray numbers in working
/// are not taken as new questions.
class Segmenter {
  static final marker = RegExp(
    r'(?:^|(?<=[\s;,]))(?<!\b(?:reason|way|factor|point|step|stage|page|appendix|fig|figure|table|paper|level|source|example|advantage|disadvantage|method|idea|benefit|change|option)[ \t]{0,3})(?:q(?:uestion)?\.?\s*)?(\d{1,3})[ \t]*(?:\(?([a-h])\)[ \t]*[.:\-]?|[.):\-](?![\d])(?:[ \t]*\(([a-h])\))?)|'
    r'(?:^|(?<=\n))\s*\(?([a-h]|i{1,3}|iv|v)\)\s*',
    caseSensitive: false,
    multiLine: true,
  );

  static Map<String, String> split(String text, Scheme scheme) {
    final found = labelHits(text, scheme);
    final out = <String, String>{};
    for (var i = 0; i < found.length; i++) {
      final f = found[i];
      final stop = i + 1 < found.length ? found[i + 1].start : text.length;
      out[f.qid] = text.substring(f.end, stop).trim();
    }
    return _fallback(out, text, scheme);
  }

  /// Positions in [text] where each scheme question's answer starts.
  static List<({int start, int end, String qid})> labelHits(String text, Scheme scheme) {
    final byLabel = <String, Question>{
      for (final q in scheme.questions) normQ(q.number): q,
    };
    final found = <({int start, int end, String qid})>[];
    String? currentMain;
    final used = <String>{};

    for (final m in marker.allMatches(text)) {
      String? label;
      if (m.group(1) != null) {
        final main = m.group(1)!;
        final sub = (m.group(2) ?? m.group(3))?.toLowerCase() ?? '';
        if (byLabel.containsKey('$main$sub')) {
          label = '$main$sub';
          currentMain = main;
        } else if (sub.isEmpty) {
          // e.g. "2." when the scheme has 2a, 2b: remember the main number.
          if (byLabel.keys.any((k) => k.startsWith(main) && k.length > main.length &&
              !RegExp(r'\d').hasMatch(k.substring(main.length)))) {
            currentMain = main;
            final firstSub = byLabel.keys.firstWhere((k) =>
                k.startsWith(main) && !RegExp(r'\d').hasMatch(k.substring(main.length)));
            // Text right after "2." with no "(a)" belongs to 2a until a sub-label shows.
            label = used.contains(firstSub) ? null : firstSub;
          }
        }
      } else if (m.group(4) != null && currentMain != null) {
        final cand = '$currentMain${m.group(4)!.toLowerCase()}';
        if (byLabel.containsKey(cand)) label = cand;
      }
      if (label == null || used.contains(label)) continue;
      used.add(label);
      found.add((start: m.start, end: m.end, qid: byLabel[label]!.id));
    }

    return found;
  }

  static Map<String, String> _fallback(Map<String, String> out, String text, Scheme scheme) {
    // Typed one-question-per-line sheets with no labels: fall back to order.
    if (out.isEmpty) {
      final lines = text.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      if (lines.length == scheme.questions.length) {
        for (var i = 0; i < lines.length; i++) {
          out[scheme.questions[i].id] = lines[i];
        }
      }
    }
    return out;
  }
}

/// Turns the text of a marking scheme (typed, pasted or read from a photo)
/// into questions the teacher can then check and adjust.
class SchemeParser {
  static final _line = RegExp(
      r'^\s*(?:q(?:uestion)?\.?\s*)?(\d{1,3}\s*(?:\(?[a-h]\)?)?)\s*[.):\-]\s*(.+)$',
      caseSensitive: false);
  static final _marksRe = RegExp(
      r'[\[(]\s*(\d+(?:\.\d+)?)\s*(?:m|mk|mks|mark|marks)?\s*[\])]\s*$|\s[-–]\s*(\d+(?:\.\d+)?)\s*(?:m|mks?|marks?)\s*$',
      caseSensitive: false);

  static List<Question> parse(String text) {
    if (CambridgeParser.looks(text)) return CambridgeParser.parse(text);
    final qs = <Question>[];
    final inline = RegExp(r'(\d{1,3})\s*[.):\-]\s*([A-Ha-h])\b(?=\s+\d{1,3}\s*[.):\-]|\s*$)');
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      // Answer-key rows such as "1. A  2. C  3. B"
      final inl = inline.allMatches(line).toList();
      if (inl.length > 1) {
        for (final m in inl) {
          qs.add(Question(number: m.group(1)!, type: QuestionType.mcq, answer: m.group(2)!.toUpperCase()));
        }
        continue;
      }
      final m = _line.firstMatch(line);
      if (m == null) {
        // continuation of the previous answer
        if (qs.isNotEmpty) {
          final last = qs.last;
          if (last.type == QuestionType.keywords || last.type == QuestionType.exact) {
            _appendBody(last, line);
          }
        }
        continue;
      }
      final number = m.group(1)!.replaceAll(RegExp(r'[\s()]'), '');
      var body = m.group(2)!.trim();
      double? marks;
      final mm = _marksRe.firstMatch(body);
      if (mm != null) {
        marks = double.tryParse(mm.group(1) ?? mm.group(2) ?? '');
        body = body.substring(0, mm.start).trim();
      }
      qs.add(_classify(number, body, marks));
    }
    return qs;
  }

  static void _appendBody(Question q, String line) {
    final parts = _points(line);
    if (q.type == QuestionType.exact) {
      q.type = QuestionType.keywords;
      q.keywords = _points(q.answer);
      q.answer = '';
    }
    q.keywords.addAll(parts);
    q.marks = q.keywords.fold(0.0, (a, k) => a + k.marks);
  }

  static List<KeywordPoint> _points(String body) {
    return body
        .split(RegExp(r'[;,•\n]|\s-\s'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .map((e) {
      final pm = RegExp(r'[\[(]\s*(\d+(?:\.\d+)?)\s*(?:m|marks?)?\s*[\])]\s*$', caseSensitive: false).firstMatch(e);
      if (pm != null) {
        return KeywordPoint(text: e.substring(0, pm.start).trim(), marks: double.parse(pm.group(1)!));
      }
      return KeywordPoint(text: e, marks: 1);
    }).where((k) => k.text.isNotEmpty).toList();
  }

  static Question _classify(String number, String body, double? marks) {
    final b = body.replaceAll(RegExp(r'^(ans(wer)?\s*[:\-]?\s*)', caseSensitive: false), '').trim();
    final letter = RegExp(r'^\(?([A-Ha-h])\)?\.?$').firstMatch(b);
    if (letter != null) {
      return Question(number: number, type: QuestionType.mcq, answer: letter.group(1)!.toUpperCase(), marks: marks ?? 1);
    }
    if (RegExp(r'^(true|false|t|f)\.?$', caseSensitive: false).hasMatch(b)) {
      final t = b.toLowerCase().startsWith('t');
      return Question(number: number, type: QuestionType.trueFalse, answer: t ? 'True' : 'False', marks: marks ?? 1);
    }
    final num = RegExp(r'^[-+]?\d[\d,]*(\.\d+)?\s*([a-zA-Z%/²³°]{0,6})\.?$').firstMatch(b);
    if (num != null) {
      return Question(number: number, type: QuestionType.numeric,
          answer: b.replaceAll(RegExp(r'[^0-9.\-]'), ''), marks: marks ?? 1);
    }
    final pts = _points(b);
    if (pts.length > 1) {
      final sum = pts.fold(0.0, (a, k) => a + k.marks);
      return Question(number: number, type: QuestionType.keywords, keywords: pts, marks: marks ?? sum);
    }
    if (b.split(' ').length > 12) {
      return Question(number: number, type: QuestionType.manual, guidance: b, marks: marks ?? 1);
    }
    return Question(number: number, type: QuestionType.exact, answer: b, marks: marks ?? 1);
  }
}
