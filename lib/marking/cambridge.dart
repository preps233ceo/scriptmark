import 'dart:math';

import '../models.dart';

/// Reads Cambridge-style mark schemes (O Level / IGCSE): a table of
/// "Question | Answer | Marks" rows with labels such as "1(a)", bullet
/// points, "Award 1 mark for…" rules and level-of-response tables.
///
/// The general marking principles at the front are skipped, a question that
/// runs onto the next page is joined up, and each question gets a suggested
/// split into assessment objectives (AO1 Knowledge, AO2 Application,
/// AO3 Analysis, AO4 Evaluation) for the teacher to check.
class CambridgeParser {
  static final _label = RegExp(r'^\s*(\d{1,2}|[AlIZS](?=\s*[\(\{\[]))\s*[\(\{\[]?\s*([a-h])\s*[\)\}\]]\s*(?:\(\s*(i{1,3}|iv|v)\s*\))?(.*)$');
  static final _skip = RegExp(
      r'^(cambridge\b.*|published|specimen.*|question\s+answer.*|question|answer|marks|notes|'
      r'.*page \d+ of \d+.*|©.*|.*\bucles\b.*|\d{4}/\d{2}\b.*|blank page|for examination.*|from \d{4})$',
      caseSensitive: false);
  static final _bullet = RegExp(r'^\s*(?:[•●▪◦\-–*«¢]|[eo]\s+(?=\S))\s*');

  /// True when [text] looks like a Cambridge mark scheme.
  static bool looks(String text) {
    var hits = 0;
    for (final l in text.split('\n')) {
      if (_label.hasMatch(l) && RegExp(r'^\s*\d{1,2}\s*[\(\{\[]?\s*[a-h]\s*[\)\}\]]').hasMatch(l)) hits++;
    }
    return hits >= 2 && RegExp(r'mark\s*scheme|award|marks', caseSensitive: false).hasMatch(text);
  }

  static List<Question> parse(String text) {
    final blocks = <String, List<String>>{};
    final order = <String>[];
    String? cur;
    for (final raw in text.split('\n')) {
      final line = raw.replaceAll('\t', ' ').trimRight();
      final t = line.trim();
      if (t.isEmpty || _skip.hasMatch(t)) continue;
      final m = _label.firstMatch(line);
      if (m != null) {
        // Scans misread digits in labels: "A(c)" is 4(c), "l(b)" is 1(b).
        final n = const {'A': '4', 'l': '1', 'I': '1', 'Z': '2', 'S': '5'}[m.group(1)] ?? m.group(1)!;
        final key = '$n(${m.group(2)!.toLowerCase()})${m.group(3) != null ? '(${m.group(3)})' : ''}';
        // Labels go up in order; a lower one is a stray number in the text.
        if (cur == null || key == cur || _after(key, cur) || !order.contains(key)) {
          cur = key;
          if (!blocks.containsKey(key)) {
            blocks[key] = [];
            order.add(key);
          }
          final rest = m.group(4)!.trim();
          if (rest.isNotEmpty) blocks[key]!.add(rest);
          continue;
        }
      }
      // A question whose label the scan missed: a new command line after the
      // previous question's marking rules starts the next part.
      if (cur != null &&
          RegExp(r'^(Define|Identify|Explain|Outline|Calculate|State|Do you think|Analyse|Discuss|Consider)\b').hasMatch(t) &&
          blocks[cur]!.any((l) => RegExp(r'^(award|points? might|relevant)', caseSensitive: false).hasMatch(l))) {
        final lm = RegExp(r'^(\d+)\(([a-h])\)$').firstMatch(cur);
        if (lm != null) {
          final next = '${lm.group(1)}(${String.fromCharCode(lm.group(2)!.codeUnitAt(0) + 1)})';
          if (!order.contains(next)) {
            cur = next;
            blocks[next] = [t];
            order.add(next);
            continue;
          }
        }
      }
      if (cur != null) blocks[cur]!.add(t);
    }
    return [for (final k in order) _question(k, blocks[k]!)];
  }

  static bool _after(String a, String b) {
    int n(String s) => int.parse(RegExp(r'^\d+').firstMatch(s)!.group(0)!);
    final na = n(a), nb = n(b);
    if (na != nb) return na > nb;
    return a.compareTo(b) > 0;
  }

  static Question _question(String number, List<String> lines) {
    // Marks: a number standing alone at the end of the first lines ("… 8",
    // "… 4 | Only award…") or on a line of its own.
    double? marks;
    var marksLine = -1;
    for (var i = 0; i < min(lines.length, 8) && marks == null; i++) {
      final l = lines[i];
      final end = RegExp(r'(?:^|\s)(\d{1,2})\s*(?:\|.*)?$').firstMatch(l);
      if (end != null && !RegExp(r'(page|of|\$|%|=)\s*\d{1,2}\s*$', caseSensitive: false).hasMatch(l)) {
        final v = double.parse(end.group(1)!);
        if (v >= 1 && v <= 25) {
          marks = v;
          marksLine = i;
          lines[i] = l.substring(0, end.start).trim();
        }
      }
    }
    // Rebuilt table rows: "question text   6   notes" (columns 3+ spaces
    // apart), or the marks run straight into a note ("… 2023. 2 Award only …").
    for (var i = 0; i < min(lines.length, 4) && marks == null; i++) {
      final cols = lines[i].split(RegExp(r'\s{3,}'));
      for (var c = 1; c < cols.length; c++) {
        final v = int.tryParse(cols[c].trim());
        if (v != null && v >= 1 && v <= 25) {
          marks = v.toDouble();
          marksLine = i;
          lines[i] = [...cols.take(c), ...cols.skip(c + 1)].join('   ');
          break;
        }
      }
      if (marks != null) break;
      final run = RegExp(r'\s(\d{1,2})\s+(?=(award|only|do not|this is|to use|accept|allow|ignore)\b)', caseSensitive: false)
          .firstMatch(lines[i]);
      if (run != null) {
        marks = double.parse(run.group(1)!);
        marksLine = i;
        lines[i] = '${lines[i].substring(0, run.start)}   ${lines[i].substring(run.end)}';
      }
    }
    // Scans often put the Marks column on a line of its own further down.
    if (marks == null) {
      for (var i = 0; i < lines.length; i++) {
        final v = RegExp(r'^\s*(\d{1,2})\s*$').firstMatch(lines[i]);
        if (v != null && int.parse(v.group(1)!) >= 1 && int.parse(v.group(1)!) <= 25) {
          marks = double.parse(v.group(1)!);
          marksLine = i;
          lines[i] = '';
          break;
        }
      }
    }
    final body = [for (final l in lines) if (l.trim().isNotEmpty) l.trim()];

    // The question itself: lines up to the first marking instruction.
    final stop = RegExp(r'^(award|relevant|points? might|answers? might|indicative|level\b|for example|do not|accept|allow|'
        r'one mark|1 mark|max|note|knowledge|candidates)', caseSensitive: false);
    final prompt = <String>[];
    for (final row in body) {
      final l = row.split(RegExp(r'\s{3,}')).first.trim(); // answer column only
      if (l.isEmpty) continue;
      if (stop.hasMatch(l) || _bullet.hasMatch(l) || prompt.length >= 4) break;
      prompt.add(l);
      if (RegExp(r'[.?:]$').hasMatch(l) && !RegExp(r'answer\.$', caseSensitive: false).hasMatch(prompt.join(' ').replaceAll(RegExp(r'justify your answer\.$', caseSensitive: false), ''))) {
        // the question ends here, unless it goes on with "Justify your answer."
        final next = body.indexOf(row) + 1;
        if (next < body.length && RegExp(r'^(which|justify|do you|include|what)', caseSensitive: false).hasMatch(body[next])) continue;
        break;
      }
    }
    final promptText = prompt.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final guidance = body.join('\n');
    // Marks not readable: Cambridge's usual tariff for that kind of question.
    final words = {'one': 1, 'two': 2, 'three': 3, 'four': 4};
    final cmd0 = (prompt.isEmpty ? '' : prompt.first).toLowerCase();
    final count = words[RegExp(r'\b(one|two|three|four)\b').firstMatch(cmd0)?.group(1)] ?? 1;
    marks ??= cmd0.startsWith('define') || cmd0.startsWith('what is meant')
        ? 2
        : RegExp(r'^(identify|state|name|list|give)').hasMatch(cmd0)
            ? count.toDouble()
            : cmd0.startsWith('outline')
                ? (RegExp(r'advantage and one disadvantage|benefit and one').hasMatch(cmd0) ? 4 : count * 2.0)
                : null;
    final m = marks ?? 1;
    final levelled = RegExp(r'^\s*level\b|\blevel\s+[1-4]\b|^\s*[0-4]\s+(sound|limited|no creditable|detailed)',
            caseSensitive: false, multiLine: true)
        .hasMatch(guidance);
    final cmd = promptText.toLowerCase();

    final q = Question(
      number: number,
      type: QuestionType.manual,
      prompt: promptText,
      marks: m,
      guidance: guidance.length > 4000 ? '${guidance.substring(0, 4000)}…' : guidance,
    );

    if (!levelled && RegExp(r'^(calculate|what is the value|work out)').hasMatch(cmd)) {
      final ans = RegExp(r'correct answer\s*[:=]?\s*\$?\s*(-?[\d,]+(?:\.\d+)?)', caseSensitive: false).firstMatch(guidance) ??
          RegExp(r'=\s*\$?\s*(-?[\d,]+(?:\.\d+)?)\s*(million|m|bn|%)?', caseSensitive: false)
              .allMatches(guidance)
              .lastOrNull;
      if (ans != null) {
        q.type = QuestionType.numeric;
        q.answer = ans.group(1)!.replaceAll(',', '');
      }
    } else if (!levelled && m <= 4 && RegExp(r'^(identify|state|name|list|give)').hasMatch(cmd)) {
      final pts = _points(body);
      if (pts.length >= m) {
        q.type = QuestionType.keywords;
        q.keywords = pts;
      }
    }
    if (marksLine < 0 && marks == null) q.guidance = 'Marks not found in the scheme: please check.\n${q.guidance}';
    q.ao = suggestAo(cmd, guidance, m, levelled);
    return q;
  }

  /// Bullet points as keyword marking points ("Rent/rates" → "rent|rates").
  static List<KeywordPoint> _points(List<String> body) {
    final out = <KeywordPoint>[];
    var inList = false;
    for (final l in body) {
      if (RegExp(r'^(points?|answers?|relevant \w+) might include', caseSensitive: false).hasMatch(l)) {
        inList = true;
        continue;
      }
      final isBullet = _bullet.hasMatch(l);
      if (!isBullet && !inList) continue;
      if (RegExp(r'^(award|do not|other appropriate|allow|accept|only award)', caseSensitive: false).hasMatch(l)) continue;
      var s = l.replaceFirst(_bullet, '');
      s = s.replaceAll(RegExp(r'\[[a-z]+\]|\([^)]*\)', caseSensitive: false), ' ');
      final alts = s
          .split(RegExp(r'/|\bor\b|,'))
          .map((a) => a.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 \-]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim())
          .where((a) => a.isNotEmpty && a.split(' ').length <= 4 && RegExp(r'[aeiouy]').hasMatch(a) && !RegExp(r'\d').hasMatch(a))
          .toList();
      if (RegExp(r'may|june|november|march|cambridge|page', caseSensitive: false).hasMatch(s)) continue;
      if (alts.isEmpty || l.split(' ').length > 14) continue;
      out.add(KeywordPoint(text: alts.join('|'), marks: 1));
    }
    return out;
  }

  static final _words = {'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6};

  /// Suggested AO split. Uses the scheme's own "Award … (max n)" rules when
  /// they account for every mark, otherwise the usual Cambridge pattern for
  /// that kind of question.
  static Map<String, double> suggestAo(String cmd, String guidance, double marks, bool levelled) {
    if (levelled && marks >= 9) return {'AO1': 3, 'AO2': 2, 'AO3': 3, 'AO4': marks - 8};
    final fromRules = <String, double>{};
    // One "Award …" rule per sentence, even when it wraps onto the next line.
    final flat = guidance.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    for (final m in RegExp(r'\baward\b[^.]*').allMatches(flat)) {
      final l = m.group(0)!;
      double? n;
      final mx = RegExp(r'max(?:imum)?(?: of)?\s*(\d+|one|two|three|four|five|six)').firstMatch(l);
      final up = RegExp(r'up to (\d+) marks?').firstMatch(l);
      final fixed = RegExp(r'^award (\d+) marks? for a full').firstMatch(l);
      if (mx != null) n = double.tryParse(mx.group(1)!) ?? _words[mx.group(1)!]?.toDouble();
      n ??= up != null ? double.parse(up.group(1)!) : null;
      n ??= fixed != null ? double.parse(fixed.group(1)!) : null;
      if (n == null) continue;
      final ao = l.contains('reference to') || l.contains('context') || l.contains('applied') || l.contains('application')
          ? 'AO2'
          : l.contains('justif') || l.contains('evaluat') || l.contains('decision') || l.contains('conclusion')
              ? 'AO4'
              : l.contains('explanation') || l.contains('development') || l.contains('analys')
                  ? 'AO3'
                  : 'AO1';
      fromRules[ao] = (fromRules[ao] ?? 0) + n;
    }
    final sum = fromRules.values.fold<double>(0, (a, b) => a + b);
    if (sum == marks) return fromRules;
    if (RegExp(r'^(define|what is meant|identify|state|name|list|give)').hasMatch(cmd) && marks <= 4) {
      return {'AO1': marks};
    }
    if (cmd.startsWith('calculate')) return marks <= 1 ? {'AO2': marks} : {'AO1': 1, 'AO2': marks - 1};
    if (marks == 4) return {'AO1': 2, 'AO2': 2};
    if (marks == 6) {
      return RegExp(r'do you think|justify|recommend|which|should|best|most').hasMatch(cmd)
          ? {'AO1': 2, 'AO3': 2, 'AO4': 2}
          : {'AO1': 2, 'AO2': 2, 'AO3': 2};
    }
    if (marks == 8) {
      final four = RegExp(r'\bfour\b').hasMatch(cmd);
      if (four) {
        return RegExp(r'appli|context', caseSensitive: false).hasMatch(guidance) &&
                RegExp(r'must be applied').hasMatch(guidance.toLowerCase())
            ? {'AO1': 4, 'AO2': 4}
            : {'AO1': 4, 'AO3': 4};
      }
      return {'AO1': 2, 'AO2': 2, 'AO3': 4};
    }
    return {};
  }
}
