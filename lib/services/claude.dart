import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import '../marking/printed.dart';
import '../marking/segmenter.dart';
import '../marking/red_ink.dart';
import '../models.dart';

class ClaudeModelOption {
  final String id;
  final String name;
  final String note;
  const ClaudeModelOption(this.id, this.name, this.note);
}

const claudeModels = [
  ClaudeModelOption('claude-opus-5-5', 'Claude Opus 5.5', 'Most careful marking'),
  ClaudeModelOption('claude-sonnet-5-5', 'Claude Sonnet 5.5', 'Fast, lower cost'),
  ClaudeModelOption('claude-haiku-5-5', 'Claude Haiku 5.5', 'Cheapest, quick checks'),
];

class ClaudeMark {
  final String number;
  final String studentAnswer;
  final double awarded;
  final String reason;
  final double confidence;
  final Map<String, double> ao; // marks per assessment objective
  final List<(String, String)> evidence; // (AO, words quoted from the answer)
  ClaudeMark(this.number, this.studentAnswer, this.awarded, this.reason, this.confidence,
      [this.ao = const {}, this.evidence = const []]);
}

class ClaudeResult {
  final String? studentName;
  final List<ClaudeMark> marks;
  final String model;
  ClaudeResult(this.studentName, this.marks, this.model);
}

class ClaudeException implements Exception {
  final String message;
  ClaudeException(this.message);
  @override
  String toString() => message;
}

/// Calls the Claude Messages API directly over HTTPS with the teacher's own
/// API key. The key never leaves the phone except in this request.
class ClaudeService {
  static const _endpoint = 'https://api.anthropic.com/v1/messages';

  static const _schema = {
    'type': 'object',
    'properties': {
      'student_name': {'type': 'string'},
      'questions': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'number': {'type': 'string'},
            'student_answer': {'type': 'string'},
            'awarded': {'type': 'number'},
            'reason': {'type': 'string'},
            'confidence': {'type': 'number'},
            'ao_marks': {
              'type': 'object',
              'properties': {
                'AO1': {'type': 'number'},
                'AO2': {'type': 'number'},
                'AO3': {'type': 'number'},
                'AO4': {'type': 'number'},
              },
              'required': ['AO1', 'AO2', 'AO3', 'AO4'],
              'additionalProperties': false,
            },
            'ao_evidence': {
              'type': 'array',
              'items': {
                'type': 'object',
                'properties': {
                  'ao': {'type': 'string', 'enum': ['AO1', 'AO2', 'AO3', 'AO4']},
                  'quote': {'type': 'string'},
                },
                'required': ['ao', 'quote'],
                'additionalProperties': false,
              },
            },
          },
          'required': ['number', 'student_answer', 'awarded', 'reason', 'confidence', 'ao_marks', 'ao_evidence'],
          'additionalProperties': false,
        },
      },
    },
    'required': ['student_name', 'questions'],
    'additionalProperties': false,
  };

  static String _schemeText(Scheme s) {
    final b = StringBuffer();
    b.writeln('Marking scheme: ${s.title}${s.subject.isEmpty ? '' : ' (${s.subject})'}');
    b.writeln('Total marks: ${fmtMark(s.totalMarks)}');
    for (final q in s.questions) {
      b.writeln('');
      b.writeln('Question ${q.number} [${q.type.label}, max ${fmtMark(q.marks)} marks]');
      if (q.hasAo) {
        b.writeln('  Assessment objectives (max): ' +
            [for (final k in aoKeys) if ((q.ao[k] ?? 0) > 0) '$k ${aoNames[k]} ${fmtMark(q.ao[k]!)}'].join(', ') +
            '. Split "awarded" across these in ao_marks; the AO marks must add up to "awarded".');
      }
      if (q.prompt.isNotEmpty) b.writeln('  Question text: ${q.prompt}');
      switch (q.type) {
        case QuestionType.keywords:
          b.writeln('  Marking points:');
          for (final k in q.keywords) {
            b.writeln('   - ${k.alternatives.join(" OR ")} (${fmtMark(k.marks)} mark${k.marks == 1 ? '' : 's'})');
          }
        case QuestionType.numeric:
          b.writeln('  Correct value: ${q.answer}'
              '${q.tolerance > 0 ? ' (accept within ± ${fmtMark(q.tolerance)}${q.tolerancePercent ? '%' : ''})' : ''}');
        case QuestionType.manual:
          break;
        default:
          b.writeln('  Correct answer: ${q.answer.split('|').join(' OR ')}');
      }
      if (q.guidance.isNotEmpty) b.writeln('  Marker guidance: ${q.guidance}');
    }
    return b.toString();
  }

  static Future<Uint8List> _shrink(String path) async {
    final bytes = await File(path).readAsBytes();
    return compute(_resizeJpeg, bytes);
  }

  static Uint8List _resizeJpeg(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return bytes;
    final resized = decoded.width > 1568 || decoded.height > 1568
        ? img.copyResize(decoded,
            width: decoded.width >= decoded.height ? 1568 : null,
            height: decoded.height > decoded.width ? 1568 : null)
        : decoded;
    return Uint8List.fromList(img.encodeJpg(resized, quality: 82));
  }

  static Future<ClaudeResult> markScript({
    required String apiKey,
    required String model,
    required Scheme scheme,
    required StudentScript script,
    required bool includeImages,
  }) async {
    final content = <Map<String, dynamic>>[];
    if (includeImages) {
      for (final p in script.pagePaths.take(20)) {
        if (!await File(p).exists()) continue;
        final data = await _shrink(p);
        content.add({
          'type': 'image',
          'source': {'type': 'base64', 'media_type': 'image/jpeg', 'data': base64Encode(data)},
        });
      }
    }
    final answers = StringBuffer();
    for (final q in scheme.questions) {
      final a = script.results[q.id]?.studentAnswer ?? '';
      answers.writeln('Q${q.number}: ${a.isEmpty ? '(nothing extracted)' : a}');
    }
    content.add({
      'type': 'text',
      'text': '${_schemeText(scheme)}\n\n'
          '${content.isEmpty ? '' : 'The images above are the pages of the student\'s answer script, in order.\n'}'
          'Text extracted from the script by OCR (may contain recognition errors; '
          '${content.isEmpty ? 'it is all you have' : 'trust the images where they disagree'}):\n'
          '${answers.toString().trim()}\n\n'
          'Full OCR text:\n${script.rawText.isEmpty ? '(none)' : script.rawText}\n\n'
          'Mark every question in the scheme. Return one entry per scheme question, using the '
          'scheme\'s question numbers exactly. "awarded" must be between 0 and that question\'s max '
          'marks and may use half marks. "student_answer" is what the student wrote for it (transcribe '
          'handwriting faithfully; empty if blank). "reason" is one or two short sentences a teacher '
          'can check, naming which marking points were met or missed. "confidence" is 0 to 1 for how '
          'sure you are of the reading and the mark. "student_name" is the name written on the script, '
          'or an empty string.',
    });

    final body = <String, dynamic>{
      'model': model,
      'max_tokens': 16000,
      'system': 'You are an experienced, fair examiner. You mark student scripts strictly against the '
          'marking scheme you are given: award marks only for points the scheme credits, accept '
          'equivalent wording and correct spelling slips where the meaning is clear, and never invent '
          'marking points. When handwriting is unreadable, say so in the reason and use low confidence. '
          'In ao_marks, give 0 for every assessment objective the question does not list. In ao_evidence, '
          'for each AO mark given, quote the 2 to 8 words of the student\'s own writing (copied exactly as '
          'written, one line of writing) that earned it; leave it empty when the question has no AOs. '
          'Only ever quote or credit the student\'s handwriting: never the printed question, bullet lists, '
          'instructions or answer-line labels such as "Reason 1:" or "Explanation:". Answers can run '
          'over several pages; read every page.',
      'output_config': {
        'effort': 'medium',
        'format': {'type': 'json_schema', 'schema': _schema},
      },
      'messages': [
        {'role': 'user', 'content': content},
      ],
    };
    final useFallback = !model.contains('haiku');
    if (useFallback) body['fallbacks'] = 'default';

    var res = await _post(apiKey, body, beta: useFallback);
    if (res.statusCode == 400 && useFallback && res.body.contains('fallback')) {
      body.remove('fallbacks');
      res = await _post(apiKey, body, beta: false);
    }
    if (res.statusCode != 200) {
      String msg = 'Claude request failed (${res.statusCode})';
      try {
        final e = jsonDecode(res.body);
        msg = '$msg: ${e['error']?['message'] ?? res.body}';
      } catch (_) {}
      if (res.statusCode == 401) msg = 'Your Claude API key was rejected. Check it in Settings.';
      if (res.statusCode == 429) msg = 'Claude rate limit reached. Wait a minute and try again.';
      throw ClaudeException(msg);
    }
    final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    if (j['stop_reason'] == 'refusal') {
      throw ClaudeException('Claude declined to mark this script.');
    }
    if (j['stop_reason'] == 'max_tokens') {
      throw ClaudeException('Claude ran out of space before finishing. Try fewer pages.');
    }
    final text = ((j['content'] ?? []) as List)
        .where((c) => c['type'] == 'text')
        .map((c) => c['text'] as String)
        .join();
    Map<String, dynamic> parsed;
    try {
      final start = text.indexOf('{');
      final end = text.lastIndexOf('}');
      parsed = jsonDecode(text.substring(start, end + 1));
    } catch (_) {
      throw ClaudeException('Could not read Claude\'s answer. Please try again.');
    }
    final marks = ((parsed['questions'] ?? []) as List).map((q) {
      return ClaudeMark(
        (q['number'] ?? '').toString(),
        (q['student_answer'] ?? '').toString(),
        ((q['awarded'] ?? 0) as num).toDouble(),
        (q['reason'] ?? '').toString(),
        ((q['confidence'] ?? 0.7) as num).toDouble().clamp(0, 1).toDouble(),
        {
          for (final e in ((q['ao_marks'] ?? {}) as Map).entries)
            if (e.value is num) e.key.toString(): (e.value as num).toDouble(),
        },
        [
          for (final e in ((q['ao_evidence'] ?? []) as List))
            if (e is Map) ((e['ao'] ?? '').toString(), (e['quote'] ?? '').toString()),
        ],
      );
    }).toList();
    final name = (parsed['student_name'] ?? '').toString().trim();
    return ClaudeResult(name.isEmpty ? null : name, marks, (j['model'] ?? model).toString());
  }

  static Future<http.Response> _post(String key, Map<String, dynamic> body, {required bool beta}) {
    return http
        .post(Uri.parse(_endpoint),
            headers: {
              'content-type': 'application/json',
              'x-api-key': key,
              'anthropic-version': '2026-10-21',
              if (beta) 'anthropic-beta': 'server-side-fallback-2026-07-01',
            },
            body: jsonEncode(body))
        .timeout(const Duration(minutes: 6));
  }

  /// Applies Claude's marks to the script. Teacher overrides are kept.
  static void apply(ClaudeResult r, Scheme scheme, StudentScript script) {
    List<bool>? printed;
    for (final q in scheme.questions) {
      final m = r.marks.where((m) => normQ(m.number) == normQ(q.number)).firstOrNull;
      if (m == null) continue;
      final res = script.resultFor(q.id);
      res.autoScore = m.awarded.clamp(0, q.marks).toDouble();
      res.reason = m.reason;
      res.confidence = m.confidence;
      res.method = MarkMethod.claude;
      if (q.hasAo && res.override == null) {
        res.ao = {
          for (final k in aoKeys)
            if ((q.ao[k] ?? 0) > 0) k: (m.ao[k] ?? 0).clamp(0, q.ao[k]!).toDouble(),
        };
        // Underline the quoted words where they were found on the scan.
        if (script.layout.isNotEmpty) {
          printed ??= PrintedText.flags(script.layout, scheme);
          res.highlights = [
            for (final e in m.evidence)
              if ((q.ao[e.$1] ?? 0) > 0) ?RedInk.locate(script.layout, e.$2, e.$1, printed: printed),
          ];
        }
      }
      if (m.studentAnswer.isNotEmpty) res.studentAnswer = m.studentAnswer;
    }
    if (r.studentName != null && script.studentName.startsWith('Student ')) {
      script.studentName = r.studentName!;
    }
  }

  /// Cheap check that the key works.
  static Future<String?> testKey(String key) async {
    try {
      final res = await _post(key, {
        'model': 'claude-haiku-5-5',
        'max_tokens': 16,
        'messages': [
          {'role': 'user', 'content': 'Reply with OK.'}
        ],
      }, beta: false);
      if (res.statusCode == 200) return null;
      if (res.statusCode == 401) return 'The key was rejected.';
      try {
        return jsonDecode(res.body)['error']['message'];
      } catch (_) {
        return 'Request failed (${res.statusCode}).';
      }
    } catch (e) {
      return 'Could not reach Claude: $e';
    }
  }
}
