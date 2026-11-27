import 'dart:math';

import '../models.dart';

/// Result of marking one answer with the rule engine.
class RuleMark {
  final double score;
  final String reason;
  final double confidence;
  const RuleMark(this.score, this.reason, [this.confidence = 1]);
}

/// Rule-based marking. No AI: every decision is a deterministic comparison
/// between the student's answer and the marking scheme.
class MarkingEngine {
  static RuleMark mark(Question q, String rawAnswer) {
    final ans = rawAnswer.trim();
    if (q.type == QuestionType.manual) {
      return const RuleMark(0, 'Needs teacher marking', 0);
    }
    if (ans.isEmpty) return const RuleMark(0, 'No answer found', 0.7);
    switch (q.type) {
      case QuestionType.mcq:
        return _mcq(q, ans);
      case QuestionType.trueFalse:
        return _trueFalse(q, ans);
      case QuestionType.exact:
        return _exact(q, ans);
      case QuestionType.numeric:
        return _numeric(q, ans);
      case QuestionType.keywords:
        return _keywords(q, ans);
      case QuestionType.manual:
        return const RuleMark(0, 'Needs teacher marking', 0);
    }
  }

  // ---------- MCQ ----------
  static final _letterRe = RegExp(r'(?<![A-Za-z])([A-Ha-h])(?![A-Za-z])');

  static String? extractLetter(String ans) {
    var s = ans.trim();
    s = s.replaceFirst(RegExp(r'^(ans(wer)?|option)\s*[:\-=.]?\s*', caseSensitive: false), '');
    final m = _letterRe.firstMatch(s);
    return m?.group(1)?.toUpperCase();
  }

  static RuleMark _mcq(Question q, String ans) {
    final accepted = q.answer
        .toUpperCase()
        .split(RegExp(r'[|,/ ]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
    final letters = _letterRe
        .allMatches(ans.replaceFirst(
            RegExp(r'^(ans(wer)?|option)\s*[:\-=.]?\s*', caseSensitive: false),
            ''))
        .map((m) => m.group(1)!.toUpperCase())
        .toSet();
    if (letters.isEmpty) {
      return RuleMark(0, 'Could not read a letter in "$ans"', 0.3);
    }
    if (letters.length > 1) {
      // Several letters written: only accept if every one is correct and the
      // scheme expects several.
      if (accepted.length > 1 && letters.difference(accepted).isEmpty &&
          accepted.difference(letters).isEmpty) {
        return RuleMark(q.marks, 'All correct options chosen');
      }
      return RuleMark(0,
          'More than one option (${letters.join(", ")}); expected ${accepted.join(", ")}', 0.5);
    }
    final l = letters.first;
    if (accepted.contains(l)) return RuleMark(q.marks, 'Correct option $l');
    return RuleMark(0, 'Chose $l, expected ${accepted.join(" or ")}');
  }

  // ---------- True / False ----------
  static bool? _tf(String s) {
    final t = s.toLowerCase().replaceAll(RegExp(r'[^a-z]'), ' ').trim();
    if (t.isEmpty) return null;
    final first = t.split(RegExp(r'\s+')).first;
    const yes = {'t', 'true', 'yes', 'y', 'correct', 'right'};
    const no = {'f', 'false', 'no', 'n', 'incorrect', 'wrong'};
    if (yes.contains(first)) return true;
    if (no.contains(first)) return false;
    if (_similar(first, 'true') >= 0.75) return true;
    if (_similar(first, 'false') >= 0.75) return false;
    return null;
  }

  static RuleMark _trueFalse(Question q, String ans) {
    final expected = _tf(q.answer);
    final got = _tf(ans);
    if (expected == null) return const RuleMark(0, 'Scheme answer is not True/False', 0);
    if (got == null) return RuleMark(0, 'Could not read True/False in "$ans"', 0.3);
    return got == expected
        ? RuleMark(q.marks, 'Correct (${got ? "True" : "False"})')
        : RuleMark(0, 'Wrote ${got ? "True" : "False"}, expected ${expected ? "True" : "False"}');
  }

  // ---------- Exact ----------
  static RuleMark _exact(Question q, String ans) {
    final alts = q.answer
        .split('|')
        .map(normalize)
        .where((e) => e.isNotEmpty)
        .toList();
    final got = normalize(ans);
    if (alts.isEmpty) return const RuleMark(0, 'No answer in the scheme', 0);
    double best = 0;
    String bestAlt = alts.first;
    for (final a in alts) {
      if (got == a || (a.length > 3 && _containsPhrase(got, a, fuzzy: false))) {
        return RuleMark(q.marks, 'Matches "$a"');
      }
      final s = _similar(got, a);
      if (s > best) {
        best = s;
        bestAlt = a;
      }
    }
    if (q.fuzzy && best >= 0.85) {
      return RuleMark(q.marks, 'Close match to "$bestAlt" (${(best * 100).round()}%)', 0.75);
    }
    if (q.fuzzy && best >= 0.7) {
      return RuleMark(0, 'Near "$bestAlt" (${(best * 100).round()}%), please check', 0.4);
    }
    return RuleMark(0, 'Does not match "${alts.join('" or "')}"');
  }

  // ---------- Numeric ----------
  static final _numRe = RegExp(r'-?\d[\d,]*(?:\.\d+)?|-?\.\d+');

  static double? parseNumber(String s) {
    final cleaned = s.replaceAll(RegExp(r'(?<=\d)\s+(?=\d{3}\b)'), '');
    // simple fraction like 3/4
    final frac = RegExp(r'(-?\d+(?:\.\d+)?)\s*/\s*(\d+(?:\.\d+)?)').firstMatch(cleaned);
    if (frac != null) {
      final a = double.tryParse(frac.group(1)!);
      final b = double.tryParse(frac.group(2)!);
      if (a != null && b != null && b != 0) return a / b;
    }
    final m = _numRe.firstMatch(cleaned);
    if (m == null) return null;
    return double.tryParse(m.group(0)!.replaceAll(',', ''));
  }

  static double? _lastNumber(String s) {
    final all = _numRe.allMatches(s).toList();
    if (all.isEmpty) return null;
    return double.tryParse(all.last.group(0)!.replaceAll(',', ''));
  }

  static RuleMark _numeric(Question q, String ans) {
    final expected = parseNumber(q.answer);
    if (expected == null) return const RuleMark(0, 'Scheme answer is not a number', 0);
    // Students often show working; the final number usually comes last after "=".
    final afterEq = ans.contains('=') ? ans.substring(ans.lastIndexOf('=') + 1) : ans;
    final candidates = <double>{
      if (parseNumber(afterEq) != null) parseNumber(afterEq)!,
      if (_lastNumber(ans) != null) _lastNumber(ans)!,
      if (parseNumber(ans) != null) parseNumber(ans)!,
    };
    if (candidates.isEmpty) return RuleMark(0, 'No number found in "$ans"', 0.3);
    final tol = q.tolerancePercent ? (expected.abs() * q.tolerance / 100) : q.tolerance;
    final allowed = max(tol, 1e-9);
    for (final c in candidates) {
      if ((c - expected).abs() <= allowed) {
        return RuleMark(q.marks, 'Got ${_n(c)}, expected ${_n(expected)}');
      }
    }
    return RuleMark(0, 'Got ${_n(candidates.first)}, expected ${_n(expected)}'
        '${tol > 0 ? " ± ${_n(tol)}" : ""}');
  }

  static String _n(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsPrecision(6).replaceFirst(RegExp(r'0+$'), '');

  // ---------- Keywords ----------
  /// Whether a keyword point appears in [ans] (exactly, or nearly if fuzzy is on).
  static bool keywordFound(Question q, KeywordPoint k, String ans) {
    final text = normalize(ans);
    for (final alt in k.alternatives) {
      final a = normalize(alt);
      if (a.isEmpty) continue;
      if (_containsPhrase(text, a, fuzzy: false)) return true;
      if (q.fuzzy && _containsPhrase(text, a, fuzzy: true)) return true;
    }
    return false;
  }

  static RuleMark _keywords(Question q, String ans) {
    if (q.keywords.isEmpty) return const RuleMark(0, 'No keywords in the scheme', 0);
    final text = normalize(ans);
    double score = 0;
    final hit = <String>[];
    final miss = <String>[];
    bool fuzzyUsed = false;
    for (final k in q.keywords) {
      bool found = false;
      for (final alt in k.alternatives) {
        final a = normalize(alt);
        if (a.isEmpty) continue;
        if (_containsPhrase(text, a, fuzzy: false)) {
          found = true;
          break;
        }
        if (q.fuzzy && _containsPhrase(text, a, fuzzy: true)) {
          found = true;
          fuzzyUsed = true;
          break;
        }
      }
      if (found) {
        score += k.marks;
        hit.add(k.alternatives.first);
      } else {
        miss.add(k.alternatives.first);
      }
    }
    score = min(score, q.marks);
    final parts = <String>[];
    if (hit.isNotEmpty) parts.add('Found: ${hit.join(", ")}');
    if (miss.isNotEmpty) parts.add('Missing: ${miss.join(", ")}');
    return RuleMark(score, parts.join('. '), fuzzyUsed ? 0.7 : 0.85);
  }

  // ---------- helpers ----------
  static String normalize(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9.\-+ ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Whether [phrase] appears in [text] word-by-word. With [fuzzy], each word
  /// may differ slightly (spelling slips, OCR errors).
  static bool _containsPhrase(String text, String phrase, {required bool fuzzy}) {
    if (!fuzzy) {
      return (' $text ').contains(' $phrase ') ||
          (phrase.length > 4 && text.contains(phrase));
    }
    final tw = text.split(' ');
    final pw = phrase.split(' ');
    if (pw.isEmpty || tw.length < pw.length) return false;
    for (var i = 0; i + pw.length <= tw.length; i++) {
      var ok = true;
      for (var j = 0; j < pw.length; j++) {
        final a = tw[i + j], b = pw[j];
        final threshold = b.length <= 3 ? 1.0 : (b.length <= 6 ? 0.8 : 0.75);
        if (_similar(a, b) < threshold) {
          ok = false;
          break;
        }
      }
      if (ok) return true;
    }
    return false;
  }

  static double similar(String a, String b) => _similar(a, b);

  static double _similar(String a, String b) {
    if (a == b) return 1;
    if (a.isEmpty || b.isEmpty) return 0;
    final d = _levenshtein(a, b);
    return 1 - d / max(a.length, b.length);
  }

  /// Edit distance where swapping two neighbouring letters counts as one
  /// slip (optimal string alignment).
  static int _levenshtein(String a, String b) {
    final m = a.length, n = b.length;
    final d = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
    for (var i = 0; i <= m; i++) {
      d[i][0] = i;
    }
    for (var j = 0; j <= n; j++) {
      d[0][j] = j;
    }
    for (var i = 1; i <= m; i++) {
      for (var j = 1; j <= n; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var v = min(min(d[i - 1][j] + 1, d[i][j - 1] + 1), d[i - 1][j - 1] + cost);
        if (i > 1 && j > 1 && a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) && a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1)) {
          v = min(v, d[i - 2][j - 2] + 1);
        }
        d[i][j] = v;
      }
    }
    return d[m][n];
  }

  /// Marks every question of [script] that the teacher has not overridden.
  static void markScript(Scheme scheme, StudentScript script) {
    for (final q in scheme.questions) {
      final r = script.resultFor(q.id);
      final m = mark(q, r.studentAnswer);
      r.autoScore = q.type == QuestionType.manual ? null : m.score;
      r.reason = m.reason;
      r.confidence = m.confidence;
      r.method = q.type == QuestionType.manual ? MarkMethod.none : MarkMethod.rule;
    }
  }
}
