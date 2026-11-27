import 'dart:math';

import '../models.dart';

/// Tells the printed parts of a question paper (question text, bullet lists,
/// instructions, "Reason 1:" answer-line labels, page footers) apart from
/// what the student wrote, so red ink only ever lands on the student's work.
class PrintedText {
  static final _boiler = RegExp(
    r'candidate|centre\s*number|instructions|write your|answer all|number of marks|total number|'
    r'do not use|dark blue|black pen|hb pencil|fictitious|fasten all|question paper|additional materials|'
    r'turn over|blank page|for examiner|permission to reproduce|©|ucles|cambridge|this document|'
    r'justify your answer|include calculation|do you think|you may use|rough working|correction fluid|'
    r'^\s*\[\s*\d{1,2}\s*\]\s*$|^\s*\d{4}\s*/\s*\d{1,2}\s*$|\bminutes\b|^\s*paper\s*\d\s*$',
    caseSensitive: false,
  );

  /// Answer-line labels printed on the paper, on a line of their own.
  static final _field = RegExp(
    r'^\s*(?:reason|way|explanation|conclusion|recommendation|advantage|disadvantage|factor|point|'
    r'example|method|benefit|drawback|evaluation|justification|working|answer)\s*\d{0,2}\s*[:.;]?\s*$',
    caseSensitive: false,
  );

  static final _command = RegExp(
    r'^\s*(?:(?:q(?:uestion)?\.?\s*)?\d{1,2}\s*)?(?:[\(\{\[]?[a-h][\)\}\]]\s*)?(?:\(?(?:i{1,3}|iv|v|vi)\)\s*)?'
    r'(Explain|State|Consider|Identify|Define|Outline|Calculate|Analyse|Analyze|Discuss|Describe|Evaluate|'
    r'Justify|Recommend|Assess|Compare|Distinguish|Suggest)\b',
  );

  static final _labelStart = RegExp(r'^\s*(?:(?:q(?:uestion)?\.?\s*)?\d{1,2}\s*[\(\{\[]?[a-h]?[\)\}\]]?|[\(\{\[][a-h][\)\}\]])\s');

  static List<String> _words(String s) =>
      RegExp(r'[a-z]{3,}').allMatches(s.toLowerCase()).map((m) => m.group(0)!).toList();

  /// The printed question text for [q]: its prompt, plus, for schemes copied
  /// from a mark scheme, the guidance up to where the marking notes begin
  /// (which holds the bullet lists printed under the question).
  static String questionText(Question q) {
    var g = q.guidance;
    final stop = RegExp(r'\n\s*(?:Award|Level\b|Relevant|Marks?\b|Indicative|Answers? (?:may|might|could)|Accept|Correct answer)',
            caseSensitive: false)
        .firstMatch(g);
    if (stop != null) g = g.substring(0, stop.start);
    return '${q.prompt}\n${g.length > 600 ? g.substring(0, 600) : g}';
  }

  /// One flag per line in [lines]: true when the line is printed paper text.
  static List<bool> flags(List<OcrLine> lines, Scheme scheme) {
    final out = List<bool>.filled(lines.length, false);
    if (lines.isEmpty) return out;
    final texts = [for (final q in scheme.questions) _words(questionText(q))];
    final vocab = [for (final t in texts) t.toSet()];

    // 1. Lines that can only be printed: instructions, footers, answer-line labels, question starts.
    for (var i = 0; i < lines.length; i++) {
      final s = lines[i].text.trim();
      if (s.isEmpty) continue;
      if (_field.hasMatch(s) || _command.hasMatch(s) || (_boiler.hasMatch(s) && s.length < 140)) out[i] = true;
    }
    // Running headers and footers: the same words on three or more pages.
    final pagesOf = <String, Set<int>>{};
    for (final l in lines) {
      final k = l.text.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
      if (k.length >= 6) pagesOf.putIfAbsent(k, () => {}).add(l.page);
    }
    for (var i = 0; i < lines.length; i++) {
      final k = lines[i].text.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
      if ((pagesOf[k]?.length ?? 0) >= 3) out[i] = true;
    }
    final strongH = [for (var i = 0; i < lines.length; i++) if (out[i] && lines[i].text.length > 8) lines[i].h]..sort();
    final refH = strongH.length >= 3 ? strongH[strongH.length ~/ 2] : null;

    // 2. Lines that copy a question's printed wording (prompt, bullets, wrapped tails).
    for (var i = 0; i < lines.length; i++) {
      if (out[i]) continue;
      final l = lines[i];
      // Handwriting is written bigger than the printed font.
      if (refH != null && l.h > refH * 1.45) continue;
      final w = _words(l.text.replaceFirst(_labelStart, ' '));
      if (w.isEmpty) continue;
      for (var k = 0; k < texts.length; k++) {
        if (texts[k].isEmpty) continue;
        final inV = w.where(vocab[k].contains).length;
        if (inV / w.length < 0.85) continue;
        if (w.length >= 2 && _run(w, texts[k]) >= min(4, w.length)) {
          out[i] = true;
          break;
        }
        // A short wrapped tail ("her business.") straight under a printed line.
        if (w.length <= 3 && i > 0 && out[i - 1] && lines[i - 1].page == l.page && l.t - lines[i - 1].b < max(l.h, lines[i - 1].h) * 0.9) {
          out[i] = true;
          break;
        }
      }
    }
    return out;
  }

  /// Longest run of consecutive words of [w] that also appear consecutively in [t].
  static int _run(List<String> w, List<String> t) {
    var best = 0;
    for (var i = 0; i < w.length; i++) {
      for (var j = 0; j < t.length; j++) {
        var n = 0;
        while (i + n < w.length && j + n < t.length && w[i + n] == t[j + n]) {
          n++;
        }
        if (n > best) best = n;
      }
    }
    return best;
  }

  /// How closely [line] reads like the start of [q]'s printed question (0 to 1).
  static double promptMatch(OcrLine line, Question q) {
    final w = _words(line.text.replaceFirst(_labelStart, ' '));
    final t = _words(q.prompt.isNotEmpty ? q.prompt : questionText(q));
    if (w.length < 3 || t.isEmpty) return 0;
    return _run(w, t) / min(w.length, t.length);
  }
}
