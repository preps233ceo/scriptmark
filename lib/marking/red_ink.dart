import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models.dart';
import 'engine.dart';
import 'printed.dart';
import 'segmenter.dart';

/// Builds and draws a "hand-marked" copy of a script: red-ink ticks, crosses,
/// margin marks, short comments and a circled total, placed next to each
/// answer using where the text was found on the page.

const inkRed = Color(0xFFCC1A1A);
const studentInk = Color(0xFF1C3A8C);

enum MarkKind { full, partial, zero, unmarked }

class PageSpec {
  final double width, height;
  final String? imagePath; // null = generated answer sheet (typed scripts)
  const PageSpec(this.width, this.height, this.imagePath);
}

/// Everything red drawn for one question.
class QuestionInk {
  final String qid;
  final int page;
  final Offset tick; // centre of the tick / cross
  final Offset margin; // where the mark is written
  final Offset commentAt; // top-left of the comment
  final MarkKind kind;
  final String marginText;
  final String? comment;
  final List<Offset> pointTicks; // small ticks over keyword points found
  final double unit; // 1% of the page width
  final double commentSize;
  final int seed;
  final String aoText; // e.g. "K2 App2 An3 Ev1", written down the margin
  const QuestionInk({
    required this.qid,
    required this.page,
    required this.tick,
    required this.margin,
    required this.commentAt,
    required this.kind,
    required this.marginText,
    required this.comment,
    required this.pointTicks,
    required this.unit,
    required this.seed,
    this.commentSize = 0,
    this.aoText = '',
  });

  QuestionInk shifted(Offset d) => QuestionInk(
        qid: qid,
        page: page,
        tick: tick + d,
        margin: margin + d,
        commentAt: commentAt + d,
        kind: kind,
        marginText: marginText,
        comment: comment,
        pointTicks: pointTicks.map((p) => p + d).toList(),
        unit: unit,
        seed: seed,
        commentSize: commentSize,
        aoText: aoText,
      );

  /// Area the teacher can grab to move this question's marks.
  double get cs => commentSize > 0 ? commentSize : unit * 3.6;

  Rect get hitRect {
    var r = Rect.fromCenter(center: tick, width: unit * 9, height: unit * 9)
        .expandToInclude(Rect.fromCenter(center: margin, width: unit * 10, height: unit * 8));
    if (comment != null) {
      r = r.expandToInclude(Rect.fromLTWH(commentAt.dx, commentAt.dy, min(unit * 60, comment!.length * cs * 0.45 + unit * 2), cs * 1.4));
    }
    return r;
  }
}

class MarkedScript {
  final List<PageSpec> pages;
  final List<OcrLine> lines; // real OCR lines, or the generated sheet's lines
  final List<QuestionInk> marks;
  final String totalText;
  final String remark;
  final String aoSummary; // e.g. "K 21/24  App 15/16 ...", empty if not marked by AO
  final List<({String qid, AoHighlight h})> highlights;
  final List<({int page, Offset at, double unit})> seen; // ticks on run-on answer pages
  final String studentName;
  final String title;
  final bool synthetic;
  const MarkedScript({
    required this.pages,
    required this.lines,
    required this.marks,
    required this.totalText,
    required this.remark,
    this.aoSummary = '',
    this.highlights = const [],
    this.seen = const [],
    required this.studentName,
    required this.title,
    required this.synthetic,
  });
}

class RedInk {
  // ---------------- comments ----------------
  static String? autoComment(Question q, QuestionResult r) {
    final score = r.score;
    final hasMark = r.override != null || r.autoScore != null;
    if (!hasMark) return null;
    if (r.studentAnswer.trim().isEmpty && score <= 0) return 'No answer';
    if (score >= q.marks) {
      if (q.marks >= 3) return const ['Good', 'Well done', 'Excellent', 'Good work'][q.id.hashCode.abs() % 4];
      return null;
    }
    if (r.method == MarkMethod.claude && r.reason.isNotEmpty) return _shorten(r.reason);
    String first(String a) => a.split('|').first.trim();
    switch (q.type) {
      case QuestionType.mcq:
      case QuestionType.trueFalse:
        return 'Ans: ${first(q.answer)}';
      case QuestionType.exact:
        return 'Ans: ${first(q.answer)}';
      case QuestionType.numeric:
        return 'Ans = ${q.answer}';
      case QuestionType.keywords:
        final missing = q.keywords
            .where((k) => !MarkingEngine.keywordFound(q, k, r.studentAnswer))
            .map((k) => k.alternatives.first)
            .toList();
        if (missing.isEmpty) return null;
        return 'Missing: ${missing.take(2).join(', ')}${missing.length > 2 ? '…' : ''}';
      case QuestionType.manual:
        return score > 0 ? 'More detail needed' : 'See me';
    }
  }

  static String _shorten(String s) {
    var t = s.split(RegExp(r'(?<=[.!?;])\s')).first.trim();
    t = t.replaceAll(RegExp(r'^(The student|Student)\s+', caseSensitive: false), '');
    if (t.length <= 44) return t.replaceFirst(RegExp(r'\.$'), '');
    final cut = t.substring(0, 44);
    final sp = cut.lastIndexOf(' ');
    return '${cut.substring(0, sp > 20 ? sp : 44)}…';
  }

  static String remarkFor(double pct) {
    if (pct >= 80) return 'Excellent!';
    if (pct >= 65) return 'Good work';
    if (pct >= 50) return 'Fair. Keep it up';
    if (pct >= 35) return 'Work harder';
    return 'See me';
  }

  // ---------------- generated sheet for typed scripts ----------------
  static const sheetW = 1240.0, sheetH = 1754.0;
  static const _sheetTop = 300.0, _lineH = 74.0, _left = 170.0, _charsPerLine = 46;

  static List<OcrLine> sheetLines(Scheme s, StudentScript sc) {
    final out = <OcrLine>[];
    var page = 0;
    var y = _sheetTop;
    for (final q in s.questions) {
      final ans = sc.results[q.id]?.studentAnswer.trim() ?? '';
      final words = (ans.isEmpty ? '—' : ans).split(RegExp(r'\s+'));
      final rows = <String>[];
      var cur = '${q.number}.  ';
      for (final w in words) {
        if (cur.length + w.length > _charsPerLine && cur.trim().length > q.number.length + 1) {
          rows.add(cur.trimRight());
          cur = '     ';
        }
        cur += '$w ';
      }
      rows.add(cur.trimRight());
      if (y + (rows.length + 1) * _lineH > sheetH - 120) {
        page++;
        y = 140;
      }
      for (final row in rows) {
        final w = row.length * 19.0;
        out.add(OcrLine(page, row, _left, y - 46, _left + w, y + 8));
        y += _lineH;
      }
      y += _lineH;
    }
    return out;
  }

  // ---------------- layout ----------------
  /// Top-left of the free rectangle of [size] closest to [near], between
  /// [from] and [to] on the page, that touches no OCR line. Null if none.
  static Offset? _blankSpot(List<OcrLine> lines, Size size,
      {required double from, required double to, required double pw, required double u, required Offset near, bool tight = false}) {
    // OCR often misses some handwritten lines, so a gap only counts as blank
    // paper if it is clear by about a line height above and below.
    final hs = [for (final l in lines) l.h]..sort();
    final vpad = tight ? u * 0.6 : max(u * 0.8, hs.isEmpty ? 0.0 : hs[hs.length ~/ 2] * 1.6);
    final pad = u * 0.8;
    final boxes = [for (final l in lines) Rect.fromLTRB(l.l - pad, l.t - vpad, l.r + pad, l.b + vpad)];
    Offset? best;
    var bestD = double.infinity;
    for (var y = from; y + size.height <= to; y += u) {
      for (var x = pw * 0.88 - size.width; x >= u * 3; x -= u * 2) {
        final r = Rect.fromLTWH(x, y, size.width, size.height);
        if (boxes.any((b) => b.overlaps(r))) continue;
        final d = (Offset(r.right, r.center.dy) - near).distance;
        if (d < bestD) {
          bestD = d;
          best = Offset(x, y);
        }
      }
    }
    return best;
  }

  /// Finds [quote] in the OCR lines and returns an underline for it: the
  /// best-matching line, trimmed to the matched words.
  /// Lines flagged in [printed] (question text, instructions) are never used.
  static AoHighlight? locate(List<OcrLine> lines, String quote, String ao, {List<bool>? printed}) {
    final qw = MarkingEngine.normalize(quote).split(' ').where((w) => w.length > 1).toList();
    if (qw.isEmpty) return null;
    OcrLine? best;
    var bestScore = 0.0;
    var span = (0, 0);
    for (var li = 0; li < lines.length; li++) {
      if (printed != null && li < printed.length && printed[li]) continue;
      final l = lines[li];
      final lw = MarkingEngine.normalize(l.text).split(' ');
      var hits = 0, first = -1, last = -1;
      for (var i = 0; i < lw.length; i++) {
        if (qw.any((w) => MarkingEngine.similar(w, lw[i]) >= 0.75)) {
          hits++;
          if (first < 0) first = i;
          last = i;
        }
      }
      final score = hits / qw.length;
      if (score > bestScore) {
        bestScore = score;
        best = l;
        span = (first, last);
      }
    }
    if (best == null || bestScore < 0.5) return null;
    final words = MarkingEngine.normalize(best.text).split(' ');
    final chars = max(1, words.join(' ').length);
    final startC = words.take(span.$1).fold<int>(0, (a, w) => a + w.length + 1);
    final endC = words.take(span.$2 + 1).fold<int>(0, (a, w) => a + w.length + 1) - 1;
    final w = best.r - best.l;
    final x0 = best.l + w * startC / chars;
    return AoHighlight(ao, best.page, x0, best.t, best.l + w * endC / chars, best.baseAt(x0), best.a);
  }

  /// The line where each question's answer starts. Label hits come first;
  /// on a printed question paper, questions run in order, so a hit out of
  /// order (such as "Reason 4:" read as question 4) is dropped. A question
  /// whose label was not read is found by its printed wording, else placed
  /// on the next page that has writing but no question of its own.
  static Map<String, int> _anchors(Scheme s, List<OcrLine> lines, List<bool> printed, List<({String qid, int line})> hits) {
    final qs = s.questions;
    final at = List<int?>.filled(qs.length, null);
    final idx = {for (var i = 0; i < qs.length; i++) qs[i].id: i};
    for (final h in hits) {
      final k = idx[h.qid];
      if (k != null) at[k] = h.line;
    }
    if (printed.any((p) => p)) {
      var lastKept = -1;
      for (var k = 0; k < qs.length; k++) {
        if (at[k] == null) continue;
        if (at[k]! <= lastKept) {
          at[k] = null;
        } else {
          lastKept = at[k]!;
        }
      }
    }
    int lo(int k) {
      for (var j = k - 1; j >= 0; j--) {
        if (at[j] != null) return at[j]!;
      }
      return -1;
    }

    int hi(int k) {
      for (var j = k + 1; j < qs.length; j++) {
        if (at[j] != null) return at[j]!;
      }
      return lines.length;
    }

    // By the printed question wording.
    for (var k = 0; k < qs.length; k++) {
      if (at[k] != null) continue;
      var best = -1;
      var bestS = 0.6;
      for (var i = lo(k) + 1; i < hi(k); i++) {
        if (!printed[i]) continue;
        final m = PrintedText.promptMatch(lines[i], qs[k]);
        if (m > bestS) {
          bestS = m;
          best = i;
        }
      }
      if (best >= 0) at[k] = best;
    }

    // By position: each run of missing questions shares the gap between found ones.
    var k = 0;
    while (k < qs.length) {
      if (at[k] != null) {
        k++;
        continue;
      }
      var e = k;
      while (e + 1 < qs.length && at[e + 1] == null) {
        e++;
      }
      final a = lo(k), b = hi(e), need = e - k + 1;
      final busy = {for (final v in at) if (v != null) lines[v].page};
      final freePages = <int>[];
      for (var i = a + 1; i < b; i++) {
        final p = lines[i].page;
        if (!busy.contains(p) && !freePages.contains(p) && lines.any((l) => l.page == p) &&
            [for (var j = a + 1; j < b; j++) if (lines[j].page == p && !printed[j]) j].isNotEmpty) {
          freePages.add(p);
        }
      }
      for (var j = 0; j < need; j++) {
        if (freePages.length >= need) {
          at[k + j] = [for (var i = a + 1; i < b; i++) if (lines[i].page == freePages[j]) i].first;
        } else if (b - a > 1) {
          at[k + j] = a + 1 + ((b - a - 1) * j / need).floor();
        } else {
          at[k + j] = max(0, a);
        }
      }
      k = e + 1;
    }
    return {for (var i = 0; i < qs.length; i++) if (at[i] != null) qs[i].id: at[i]!};
  }

  static MarkedScript build(Scheme scheme, StudentScript sc, {String teacher = ''}) {
    final synthetic = sc.pagePaths.isEmpty;
    final lines = synthetic ? sheetLines(scheme, sc) : [...sc.layout];
    final pages = <PageSpec>[];
    if (synthetic) {
      final n = lines.isEmpty ? 1 : lines.map((l) => l.page).reduce(max) + 1;
      for (var i = 0; i < n; i++) {
        pages.add(const PageSpec(sheetW, sheetH, null));
      }
    } else {
      for (var i = 0; i < sc.pagePaths.length; i++) {
        final sz = i < sc.pageSizes.length ? sc.pageSizes[i] : [sheetW, sheetH];
        pages.add(PageSpec(sz[0], sz[1], sc.pagePaths[i]));
      }
    }

    // Reading order and a joined text so the same label finder as marking is used.
    final order = List<int>.generate(lines.length, (i) => i)
      ..sort((a, b) {
        final la = lines[a], lb = lines[b];
        if (la.page != lb.page) return la.page.compareTo(lb.page);
        return la.t.compareTo(lb.t);
      });
    final sorted = order.map((i) => lines[i]).toList();
    final starts = <int>[];
    final buf = StringBuffer();
    for (final l in sorted) {
      starts.add(buf.length);
      buf.write(l.text);
      buf.write('\n');
    }
    final text = buf.toString();
    int lineAt(int offset) {
      var lo = 0, hi = starts.length - 1;
      while (lo < hi) {
        final mid = (lo + hi + 1) >> 1;
        if (starts[mid] <= offset) {
          lo = mid;
        } else {
          hi = mid - 1;
        }
      }
      return lo;
    }

    double xAt(int lineIdx, int offset) {
      final l = sorted[lineIdx];
      final len = max(1, l.text.length);
      return l.l + (l.r - l.l) * ((offset - starts[lineIdx]).clamp(0, len) / len);
    }

    final hits = sorted.isEmpty ? <({int start, int end, String qid})>[] : Segmenter.labelHits(text, scheme);
    final byQ = {for (final h in hits) h.qid: h};
    // Printed question text and instructions: never ticked, underlined or written on.
    final printed = synthetic ? List<bool>.filled(sorted.length, false) : PrintedText.flags(sorted, scheme);
    final anchors = sorted.isEmpty
        ? <String, int>{}
        : _anchors(scheme, sorted, printed, [for (final h in hits) (qid: h.qid, line: lineAt(h.start))]);
    final marks = <QuestionInk>[];
    final fallbackY = <int, double>{};

    for (final q in scheme.questions) {
      final r = sc.resultFor(q.id);
      final hasMark = r.override != null || r.autoScore != null;
      final score = r.score;
      final kind = !hasMark
          ? MarkKind.unmarked
          : score >= q.marks
              ? MarkKind.full
              : score <= 0
                  ? MarkKind.zero
                  : MarkKind.partial;
      final comment = r.hideComment ? null : (r.comment ?? autoComment(q, r));
      final seed = '${q.number}|${sc.studentName}'.hashCode;
      final h = byQ[q.id];
      final a = anchors[q.id];
      final marginText = hasMark ? fmtMark(score) : '';

      late int page;
      late Offset tick, margin, commentAt;
      late double u;
      double commentSize = 0;
      final points = <Offset>[];

      if (a != null) {
        // Where the next question starts: this answer ends before it.
        var nextA = sorted.length;
        for (final v in anchors.values) {
          if (v > a && v < nextA) nextA = v;
        }
        final idx = h == null ? -1 : hits.indexOf(h);
        final nextHit = idx >= 0 && idx + 1 < hits.length ? hits[idx + 1] : null;
        final inline = h != null && lineAt(h.start) == a && nextHit != null && lineAt(nextHit.start) == a;

        // The student's own lines for this answer (printed question text left out).
        final block = <int>[
          if (!printed[a]) a,
          for (var i = a + 1; i < nextA; i++)
            if (!printed[i]) i,
        ];
        final first = block.isEmpty || inline ? a : block.first;
        page = sorted[first].page;
        var last = first;
        for (final i in block) {
          if (i > last && sorted[i].page == page) last = i;
        }
        if (inline) last = a;
        final double endX = inline
            ? xAt(a, nextHit.start) - (sorted[a].r - sorted[a].l) / max(1, sorted[a].text.length)
            : sorted[last].r;
        final fl = sorted[first], ll = sorted[last];
        final pw = pages[page].width;
        u = pw / 100;
        final lh = max(ll.h, u * 2.2);
        tick = Offset(min(endX + u * 4.5, pw * 0.86), ll.cy - lh * 0.15);
        margin = Offset(pw * 0.93, fl.cy);
        // Beside the tick if it fits (writing smaller if needed), else under the answer.
        final avail = pw * 0.87 - (tick.dx + u * 4);
        final needed = (comment?.length ?? 0) * u * 3.6 * 0.42;
        if (needed <= avail) {
          commentAt = Offset(tick.dx + u * 4, tick.dy - u * 1.6);
        } else if (needed * 0.7 <= avail) {
          commentSize = u * 3.6 * avail / needed;
          commentAt = Offset(tick.dx + u * 4, tick.dy - u * 1.2);
        } else {
          // Under the answer, starting where its lines start, kept on the page.
          final ls = [for (final i in block) if (sorted[i].page == page) sorted[i].l]..sort();
          final left = ls.isEmpty ? fl.l : ls[ls.length ~/ 2];
          final w = min(needed, pw * 0.8);
          if (needed > w) commentSize = u * 3.6 * w / needed;
          commentAt = Offset(min(max(left, u * 4), pw * 0.94 - w), ll.b + lh * 0.1);
        }
        if (!synthetic && comment != null) {
          // On a real scan, keep the comment off the paper's text and the
          // student's writing: if the usual spot is written on, look for blank
          // paper near the answer.
          final pageLines = sorted.where((l) => l.page == page).toList();
          final w = commentSize > 0 ? needed * commentSize / (u * 3.6) : min(needed, pw * 0.6);
          final here = Rect.fromLTWH(commentAt.dx, commentAt.dy, w, u * 4.2);
          // Handwriting's tails hang below the read box, so give each line some room.
          if (pageLines.any((l) => Rect.fromLTRB(l.l, l.t, l.r, l.b + max(l.h * 0.35, u * 0.8)).overlaps(here))) {
            final stopY = nextA < sorted.length && sorted[nextA].page == page ? sorted[nextA].t : pages[page].height * 0.92;
            final size = Size(min(needed, pw * 0.6), u * 4.2);
            final spot = _blankSpot(pageLines, size, from: max(u * 2, fl.t - u * 8), to: stopY, pw: pw, u: u, near: tick) ??
                // A full page: settle for any clear gap on it, such as the top edge.
                _blankSpot(pageLines, size,
                    from: u * 1.5, to: pages[page].height * 0.92, pw: pw, u: u, near: tick, tight: true);
            if (spot != null) {
              commentAt = spot;
              commentSize = needed > pw * 0.6 ? u * 3.6 * pw * 0.6 / needed : 0;
            }
          }
        }
        if (inline) {
          // inline answers (e.g. "1. B  2. D"): comment above the answer instead
          commentAt = Offset(xAt(a, h.end), fl.t - lh * 1.35);
        }
        if (q.type == QuestionType.keywords) {
          final pageBlock = inline ? [a] : [for (final i in block) if (sorted[i].page == page) i];
          for (final k in q.keywords) {
            for (final li in pageBlock) {
              final norm = sorted[li].text.toLowerCase();
              final hit = k.alternatives.map((a) => norm.indexOf(a.toLowerCase())).firstWhere((i) => i >= 0, orElse: () => -1);
              if (hit >= 0) {
                final x = xAt(li, starts[li] + hit + min(3, k.alternatives.first.length ~/ 2));
                points.add(Offset(x, sorted[li].t - u * 0.6));
                break;
              }
            }
          }
        }
      } else {
        // Nothing was read from the pages: write the mark down the right margin.
        page = 0;
        final pw = pages[0].width, ph = pages[0].height;
        u = pw / 100;
        final y = fallbackY[page] ?? ph * 0.16;
        fallbackY[page] = y + u * 9;
        tick = Offset(pw * 0.82, y);
        margin = Offset(pw * 0.93, y);
        commentAt = Offset(pw * 0.50, y + u * 2.6);
      }
      var ink = QuestionInk(
        qid: q.id,
        page: page,
        tick: tick,
        margin: margin,
        commentAt: commentAt,
        kind: kind,
        marginText: marginText,
        comment: comment,
        pointTicks: points,
        unit: u,
        seed: seed,
        commentSize: commentSize,
        aoText: q.hasAo && r.ao.isNotEmpty
            ? [for (final k in aoKeys) if ((q.ao[k] ?? 0) > 0) '${aoShort[k]}${fmtMark(r.ao[k] ?? 0)}'].join(' ')
            : '',
      );
      if (r.annotDx != 0 || r.annotDy != 0) {
        final pw = pages[page].width;
        ink = ink.shifted(Offset(r.annotDx * pw, r.annotDy * pw));
      }
      marks.add(ink);
    }

    // Underlines only ever go under the student's writing.
    final printedBoxes = [
      for (var i = 0; i < sorted.length; i++)
        if (printed[i]) (page: sorted[i].page, r: Rect.fromLTRB(sorted[i].l, sorted[i].t, sorted[i].r, sorted[i].b)),
    ];
    bool onPrint(AoHighlight h) {
      final hr = Rect.fromLTRB(h.l, h.t, h.r, h.b);
      return printedBoxes.any((p) {
        if (p.page != h.page || !p.r.overlaps(hr)) return false;
        final o = p.r.intersect(hr);
        return o.height > hr.height * 0.5 && o.width > hr.width * 0.5;
      });
    }

    final highlights = [
      for (final q in scheme.questions)
        for (final h in sc.resultFor(q.id).highlights)
          if (!synthetic && h.page < pages.length && !onPrint(h)) (qid: q.id, h: h),
    ];

    // Every answer page shows it was read: a page of writing with no other
    // red ink (an answer running on from the page before) gets a tick.
    final seen = <({int page, Offset at, double unit})>[];
    if (!synthetic) {
      for (var p = 1; p < pages.length; p++) {
        if (marks.any((m) => m.page == p) || highlights.any((x) => x.h.page == p)) continue;
        final own = [for (var i = 0; i < sorted.length; i++) if (!printed[i] && sorted[i].page == p) sorted[i]];
        if (own.isEmpty) continue;
        final ll = own.last;
        final pu = pages[p].width / 100;
        seen.add((page: p, at: Offset(min(ll.r + pu * 4, pages[p].width * 0.86), ll.cy - pu * 0.6), unit: pu));
      }
    }

    final total = sc.total(scheme);
    final tm = scheme.totalMarks == 0 ? 1.0 : scheme.totalMarks;
    return MarkedScript(
      pages: pages,
      lines: lines,
      marks: marks,
      totalText: '${fmtMark(total)}/${fmtMark(scheme.totalMarks)}',
      remark: remarkFor(total / tm * 100),
      aoSummary: () {
        final t = aoTotals(scheme, sc);
        return [for (final k in aoKeys) if (t.max.containsKey(k)) '${aoShort[k]} ${fmtMark(t.got[k] ?? 0)}/${fmtMark(t.max[k]!)}']
            .join('   ');
      }(),
      highlights: highlights,
      seen: seen,
      studentName: sc.studentName,
      title: scheme.title,
      synthetic: synthetic,
    );
  }
}

/// Draws one page's red ink (and the generated sheet, if any) in page pixels.
class RedInkPainter {
  static void paintPage(Canvas c, MarkedScript m, int page, {String teacher = ''}) {
    final spec = m.pages[page];
    final u = spec.width / 100;
    if (spec.imagePath == null) _paintSheet(c, m, page, spec);

    final pen = Paint()
      ..color = inkRed.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (final q in m.marks.where((q) => q.page == page)) {
      final rnd = Random(q.seed);
      final h = q.unit * 4.2;
      // Points already ticked along their underlines need no overall tick.
      final pointsTicked = q.kind != MarkKind.zero && m.highlights.any((x) => x.qid == q.qid);
      switch (pointsTicked ? MarkKind.unmarked : q.kind) {
        case MarkKind.full:
          _tick(c, q.tick, h, rnd, pen);
        case MarkKind.partial:
          _tick(c, q.tick, h, rnd, pen, half: true);
        case MarkKind.zero:
          _cross(c, q.tick, h * 0.85, rnd, pen);
        case MarkKind.unmarked:
          break;
      }
      for (final p in q.pointTicks) {
        _tick(c, p, q.unit * 2.2, rnd, pen);
      }
      if (q.marginText.isNotEmpty) {
        _write(c, q.marginText, q.margin, q.unit * 5.4, rnd, center: true);
      }
      if (q.comment != null && q.comment!.isNotEmpty) {
        _write(c, q.comment!, q.commentAt, q.cs, rnd);
      }
      if (q.aoText.isNotEmpty) {
        // One AO per line down the margin, under the mark, as examiners do.
        var y = q.margin.dy + q.unit * 4.6;
        for (final part in q.aoText.split(' ')) {
          _write(c, part, Offset(q.margin.dx, y), q.unit * 2.9, rnd, center: true);
          y += q.unit * 3.1;
        }
      }
    }

    for (final s in m.seen.where((s) => s.page == page)) {
      _tick(c, s.at, s.unit * 3.2, Random(s.at.dx.round() ^ s.at.dy.round()), pen);
    }

    for (final x in m.highlights.where((x) => x.h.page == page)) {
      paintHighlight(c, x.h, u, Random(x.h.l.round() ^ x.h.t.round()), pen);
    }

    if (page == 0) {
      final rnd = Random(m.studentName.hashCode);
      final centre = Offset(spec.width * 0.83, spec.height * 0.055 + u * 4);
      final tp = _text(m.totalText, u * 6.4);
      final rw = max(tp.width * 0.62 + u * 3.5, u * 9.5), rh = u * 6.3;
      _write(c, m.totalText, centre, u * 6.4, rnd, center: true, rotate: -0.06);
      _ring(c, centre, rw, rh, rnd, pen..strokeWidth = u * 0.42);
      var remark = m.remark;
      if (teacher.isNotEmpty) {
        final initials = teacher
            .replaceAll(RegExp(r'^(mr|mrs|ms|miss|dr|rev)\.?\s+', caseSensitive: false), '')
            .split(RegExp(r'\s+'))
            .where((e) => e.isNotEmpty)
            .map((e) => e[0].toUpperCase())
            .join('.');
        remark = '$remark  $initials.';
      }
      final rp = _text(remark, u * 4.2);
      _write(c, remark, Offset(centre.dx - rw - u * 2.5 - rp.width, centre.dy + rh * 0.35), u * 4.2, rnd, rotate: -0.05);
      if (m.aoSummary.isNotEmpty) {
        // AO totals listed under the ring, one per line.
        var y = centre.dy + rh * 0.62 + u * 3.2;
        for (final part in m.aoSummary.split('   ')) {
          _write(c, part, Offset(centre.dx, y), u * 3.4, rnd, center: true);
          y += u * 3.6;
        }
      }
    }
  }

  /// Red underline beneath a phrase, with its AO label (K, App, An, Ev) at the end.
  static void paintHighlight(Canvas c, AoHighlight h, double u, Random rnd, Paint pen) {
    // The underline follows the slope of the writing.
    final y = h.b + u * 0.25;
    final path = Path()..moveTo(h.l, y + _j(rnd, u * 0.2));
    final n = max(2, ((h.r - h.l) / (u * 6)).round());
    for (var i = 1; i <= n; i++) {
      final x = h.l + (h.r - h.l) * i / n;
      path.lineTo(x, y + h.s * (x - h.l) + _j(rnd, u * 0.25));
    }
    c.drawPath(path, pen..strokeWidth = u * 0.32);
    // A small tick for the point, then its AO label.
    final yr = h.bRight;
    final label = aoShort[h.ao] ?? h.ao;
    // u is 1% of the page width: if the writing runs to the edge, mark just under its end.
    final atEdge = h.r + u * (3.6 + label.length * 1.5) > u * 99.5;
    final x = atEdge ? u * (96.5 - label.length * 1.5) : h.r + u * 1.6;
    final ly = atEdge ? yr + u * 2.6 : yr;
    _tick(c, Offset(x, ly - u * 1.0), u * 2.4, rnd, pen);
    _write(c, label, Offset(x + u * 1.6, ly - u * 2.8), u * 3.0, rnd);
  }

  static void _paintSheet(Canvas c, MarkedScript m, int page, PageSpec spec) {
    final w = spec.width, h = spec.height;
    c.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFFFFFEF7));
    final rule = Paint()
      ..color = const Color(0xFF9DB8E0).withValues(alpha: 0.55)
      ..strokeWidth = 2;
    for (var y = 240.0 + 8; y < h - 60; y += 74) {
      c.drawLine(Offset(0, y), Offset(w, y), rule);
    }
    c.drawLine(const Offset(130, 0), Offset(130, h), Paint()
      ..color = const Color(0xFFE88B8B).withValues(alpha: 0.6)
      ..strokeWidth = 2.5);
    if (page == 0) {
      final hp = _text('Name: ${m.studentName}', 46, font: 'Kalam', color: studentInk);
      hp.paint(c, const Offset(170, 70));
      final tp = TextPainter(
        text: TextSpan(text: m.title, style: const TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 30, color: Color(0xFF555A70), fontWeight: FontWeight.w600)),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: w * 0.32);
      tp.paint(c, const Offset(172, 150));
    }
    for (final l in m.lines.where((l) => l.page == page)) {
      final tp = _text(l.text, 42, font: 'Kalam', color: studentInk);
      tp.paint(c, Offset(l.l, l.b - tp.height + 6));
    }
  }

  static TextPainter _text(String s, double size, {String font = 'Caveat', Color color = inkRed}) => TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(fontFamily: font, fontSize: size, color: color.withValues(alpha: color == inkRed ? 0.92 : 0.95), fontWeight: font == 'Caveat' ? FontWeight.w600 : FontWeight.w400, height: 1.0),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  static void _write(Canvas c, String s, Offset at, double size, Random r, {bool center = false, double? rotate}) {
    final tp = _text(s, size * (0.95 + r.nextDouble() * 0.1));
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate(rotate ?? (r.nextDouble() - 0.5) * 0.09);
    tp.paint(c, center ? Offset(-tp.width / 2, -tp.height / 2) : Offset.zero);
    c.restore();
  }

  static double _j(Random r, double amt) => (r.nextDouble() - 0.5) * 2 * amt;

  static void _tick(Canvas c, Offset p, double h, Random r, Paint pen, {bool half = false}) {
    c.save();
    c.translate(p.dx, p.dy);
    c.rotate(_j(r, 0.16));
    final s = h * (0.92 + r.nextDouble() * 0.2);
    final path = Path()
      ..moveTo(-0.42 * s, -0.02 * s + _j(r, 0.04 * s))
      ..quadraticBezierTo(-0.30 * s, 0.12 * s, -0.14 * s + _j(r, 0.03 * s), 0.34 * s)
      ..quadraticBezierTo(0.10 * s, -0.12 * s, 0.62 * s + _j(r, 0.05 * s), -0.72 * s + _j(r, 0.05 * s));
    _ink(c, path, pen, s * 0.1);
    if (half) {
      final slash = Path()
        ..moveTo(0.12 * s, -0.42 * s)
        ..quadraticBezierTo(0.26 * s, -0.24 * s, 0.40 * s + _j(r, 0.03 * s), -0.04 * s);
      _ink(c, slash, pen, s * 0.085);
    }
    c.restore();
  }

  static void _cross(Canvas c, Offset p, double h, Random r, Paint pen) {
    c.save();
    c.translate(p.dx, p.dy);
    c.rotate(_j(r, 0.12));
    final s = h;
    final a = Path()
      ..moveTo(-0.38 * s, -0.40 * s)
      ..quadraticBezierTo(_j(r, 0.06 * s), _j(r, 0.06 * s), 0.40 * s + _j(r, 0.04 * s), 0.42 * s);
    final b = Path()
      ..moveTo(0.36 * s + _j(r, 0.04 * s), -0.42 * s)
      ..quadraticBezierTo(_j(r, 0.06 * s), _j(r, 0.05 * s), -0.40 * s, 0.38 * s + _j(r, 0.04 * s));
    _ink(c, a, pen, s * 0.1);
    _ink(c, b, pen, s * 0.1);
    c.restore();
  }

  static void _ring(Canvas c, Offset centre, double rx, double ry, Random r, Paint pen) {
    final path = Path();
    final start = -pi * 0.75 + _j(r, 0.5);
    const steps = 48;
    final sweep = 2 * pi + 0.22;
    for (var i = 0; i <= steps; i++) {
      final a = start + sweep * i / steps;
      final wob = 1 + 0.035 * sin(a * 3 + r.nextDouble()) + (i / steps) * 0.06;
      final pt = Offset(centre.dx + cos(a) * rx * wob, centre.dy + sin(a) * ry * wob);
      if (i == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    _ink(c, path, pen, pen.strokeWidth);
  }

  /// Pen stroke with a faint second pass, so lines look like ink not vectors.
  static void _ink(Canvas c, Path path, Paint pen, double width) {
    c.drawPath(path, pen..strokeWidth = width);
    c.drawPath(path.shift(Offset(width * 0.18, width * 0.12)), Paint()
      ..color = inkRed.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width * 0.6);
  }

  /// Renders a full page (photo + ink) to an image, for PDF export.
  static Future<ui.Image> renderPage(MarkedScript m, int page, {ui.Image? background, String teacher = '', double maxSide = 2000}) async {
    final spec = m.pages[page];
    final scale = min(1.0, maxSide / max(spec.width, spec.height));
    final w = (spec.width * scale).round(), h = (spec.height * scale).round();
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = Colors.white);
    c.scale(scale);
    if (background != null) {
      paintImage(canvas: c, rect: Rect.fromLTWH(0, 0, spec.width, spec.height), image: background, fit: BoxFit.fill, filterQuality: FilterQuality.medium);
    }
    paintPage(c, m, page, teacher: teacher);
    return rec.endRecording().toImage(w, h);
  }
}

class RedInkLayer extends CustomPainter {
  final MarkedScript m;
  final int page;
  final String teacher;
  final String? selected;
  RedInkLayer(this.m, this.page, {this.teacher = '', this.selected});
  @override
  void paint(Canvas canvas, Size size) {
    final spec = m.pages[page];
    canvas.scale(size.width / spec.width);
    RedInkPainter.paintPage(canvas, m, page, teacher: teacher);
    if (selected != null) {
      final q = m.marks.where((q) => q.qid == selected && q.page == page).firstOrNull;
      if (q != null) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(q.hitRect, Radius.circular(q.unit)),
          Paint()
            ..color = const Color(0xFF4F46E5)
            ..style = PaintingStyle.stroke
            ..strokeWidth = q.unit * 0.3,
        );
      }
    }
  }

  @override
  bool shouldRepaint(RedInkLayer old) => true;
}
