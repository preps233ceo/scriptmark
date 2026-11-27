import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../marking/engine.dart';
import '../marking/segmenter.dart';
import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/export_sheet.dart';
import 'marked_copy.dart';
import 'scheme_detail.dart';

class ScriptReviewScreen extends StatefulWidget {
  final String scriptId;
  final bool startTyping;
  const ScriptReviewScreen({super.key, required this.scriptId, this.startTyping = false});
  @override
  State<ScriptReviewScreen> createState() => _ScriptReviewScreenState();
}

class _ScriptReviewScreenState extends State<ScriptReviewScreen> {
  final Map<String, TextEditingController> _ctl = {};
  bool _onlyReview = false;

  TextEditingController _controller(QuestionResult r) =>
      _ctl.putIfAbsent(r.questionId, () => TextEditingController(text: r.studentAnswer));

  Future<void> _save() => context.read<AppStore>().save();

  void _remarkOne(Question q, StudentScript s) {
    final r = s.resultFor(q.id);
    final m = MarkingEngine.mark(q, r.studentAnswer);
    if (q.type != QuestionType.manual) {
      r.autoScore = m.score;
      r.method = MarkMethod.rule;
    }
    r.reason = m.reason;
    r.confidence = m.confidence;
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final script = store.scripts.where((s) => s.id == widget.scriptId).firstOrNull;
    if (script == null) return const Scaffold(body: SizedBox());
    final scheme = store.scheme(script.schemeId)!;
    final t = Theme.of(context).textTheme;
    final total = script.total(scheme);
    final tm = scheme.totalMarks == 0 ? 1.0 : scheme.totalMarks;
    final pad = pagePad(context);
    final wide = isWide(context) && script.pagePaths.isNotEmpty;
    final questions = scheme.questions.where((q) => !_onlyReview || script.resultFor(q.id).needsReview).toList();

    final summary = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            ScoreRing(value: total / tm, label: '${(total / tm * 100).round()}%', size: 64),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${fmtMark(total)} / ${fmtMark(scheme.totalMarks)}', style: t.headlineSmall),
                Text('Grade ${gradeFor(total / tm * 100)}  ·  ${script.reviewCount(scheme)} to check', style: t.bodySmall),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  for (final q in scheme.questions) {
                    _remarkOne(q, script);
                  }
                  await _save();
                  if (context.mounted) toast(context, 'Re-marked with the rules. Your overrides were kept.');
                },
                icon: const Icon(Icons.rule_rounded),
                label: const Text('Rules'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD97757)),
                onPressed: () async {
                  final ok = await markWithClaude(context, scheme, script);
                  if (ok) {
                    for (final q in scheme.questions) {
                      _ctl[q.id]?.text = script.resultFor(q.id).studentAnswer;
                    }
                    setState(() {});
                  }
                },
                icon: const Icon(Icons.auto_awesome_rounded),
                label: const Text('Claude'),
              ),
            ),
          ]),
          if (aoTotals(scheme, script).max.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final k in aoKeys)
                if (aoTotals(scheme, script).max.containsKey(k))
                  Tag('$k ${aoNames[k]} ${fmtMark(aoTotals(scheme, script).got[k] ?? 0)}/${fmtMark(aoTotals(scheme, script).max[k]!)}',
                      color: Theme.of(context).colorScheme.primary),
            ]),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFCC1A1A), side: const BorderSide(color: Color(0x55CC1A1A))),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MarkedCopyScreen(scriptId: script.id))),
            icon: const Icon(Icons.draw_rounded),
            label: const Text('View marked copy (red ink)'),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: _onlyReview,
            onChanged: (v) => setState(() => _onlyReview = v),
            title: const Text('Show only marks to check'),
          ),
        ]),
      ),
    );

    final list = [
      summary,
      const SizedBox(height: 14),
      if (!wide && script.pagePaths.isNotEmpty) ...[
        _PageStrip(paths: script.pagePaths),
        const SizedBox(height: 14),
      ],
      for (final q in questions) ...[
        _QuestionCard(
          key: ValueKey(q.id),
          question: q,
          result: script.resultFor(q.id),
          controller: _controller(script.resultFor(q.id)),
          accent: scheme.colorIndex,
          onAnswerChanged: (v) {
            script.resultFor(q.id).studentAnswer = v;
            _remarkOne(q, script);
            _save();
          },
          onOverride: (v) {
            final r = script.resultFor(q.id);
            r.override = v;
            if (v == null) {
              r.ao.clear();
            } else if (q.hasAo && (v == 0 || v == q.marks)) {
              for (final k in aoKeys) {
                if ((q.ao[k] ?? 0) > 0) r.ao[k] = v == 0 ? 0 : q.ao[k]!;
              }
            } else {
              r.ao.clear(); // a plain mark replaces the AO split
            }
            _save();
          },
          onAo: (k, v) {
            final r = script.resultFor(q.id);
            for (final key in aoKeys) {
              if ((q.ao[key] ?? 0) > 0) r.ao.putIfAbsent(key, () => 0);
            }
            r.setAo(k, v);
            _save();
          },
        ),
        const SizedBox(height: 10),
      ],
      if (questions.isEmpty)
        const Padding(padding: EdgeInsets.all(30), child: Center(child: Text('Nothing left to check.'))),
      const SizedBox(height: 10),
      if (script.rawText.isNotEmpty)
        Card(
          child: ExpansionTile(
            shape: const Border(),
            title: const Text('Text read from the script'),
            subtitle: const Text('Edit and re-split if answers landed in the wrong question'),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [_RawTextEditor(script: script, scheme: scheme, onApplied: () {
              for (final q in scheme.questions) {
                _ctl[q.id]?.text = script.resultFor(q.id).studentAnswer;
              }
              setState(() {});
            })],
          ),
        ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: () => _rename(script),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(script.studentName),
            Text(scheme.title, style: t.bodySmall),
          ]),
        ),
        actions: [
          IconButton(
            tooltip: 'Marked copy (red ink)',
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MarkedCopyScreen(scriptId: script.id))),
            icon: const Icon(Icons.draw_rounded, color: Color(0xFFCC1A1A)),
          ),
          IconButton(
            tooltip: 'Export script',
            onPressed: () => showExportSheet(context, scheme, [script], single: true),
            icon: const Icon(Icons.ios_share_rounded),
          ),
          IconButton(tooltip: 'Rename', onPressed: () => _rename(script), icon: const Icon(Icons.badge_rounded)),
          IconButton(
            tooltip: 'Delete script',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () async {
              if (await confirm(context, 'Delete this script?', '${script.studentName}\'s marks and pages will be removed.')) {
                await store.deleteScript(script);
                if (context.mounted) Navigator.pop(context);
              }
            },
          ),
        ],
      ),
      body: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 5, child: _PageViewer(paths: script.pagePaths)),
              Expanded(flex: 6, child: ListView(padding: EdgeInsets.fromLTRB(8, 8, pad, 40), children: list)),
            ])
          : MaxWidth(width: 800, child: ListView(padding: EdgeInsets.fromLTRB(pad, 8, pad, 40), children: list)),
    );
  }

  Future<void> _rename(StudentScript s) async {
    final name = await promptText(context, 'Student name', initial: s.studentName);
    if (name == null || name.isEmpty) return;
    s.studentName = name;
    await _save();
  }
}

class _QuestionCard extends StatelessWidget {
  final Question question;
  final QuestionResult result;
  final TextEditingController controller;
  final int accent;
  final ValueChanged<String> onAnswerChanged;
  final ValueChanged<double?> onOverride;
  final void Function(String ao, double v) onAo;
  const _QuestionCard({
    super.key,
    required this.question,
    required this.result,
    required this.controller,
    required this.accent,
    required this.onAnswerChanged,
    required this.onOverride,
    required this.onAo,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final q = question;
    final r = result;
    final score = r.score;
    final step = q.marks <= 2 ? 0.5 : 1.0;
    final frac = q.marks == 0 ? 0.0 : score / q.marks;
    final flagged = r.needsReview;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: flagged ? AppColors.warning.withValues(alpha: 0.6) : cs.outlineVariant, width: flagged ? 1.4 : 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(gradient: AppColors.gradient(accent), borderRadius: BorderRadius.circular(11)),
              child: Text(q.number, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
            ),
            const SizedBox(width: 10),
            Tag(q.type.short, color: cs.primary),
            const SizedBox(width: 6),
            methodTag(r.method, r.override != null),
            if (flagged) ...[const SizedBox(width: 6), const Tag('Check', color: AppColors.warning)],
            const Spacer(),
            Text('${fmtMark(score)}', style: t.titleLarge?.copyWith(color: scoreColor(frac))),
            Text(' / ${fmtMark(q.marks)}', style: t.bodyMedium),
          ]),
          const SizedBox(height: 10),
          Text('Expected', style: t.labelSmall?.copyWith(color: cs.onSurface.withValues(alpha: 0.55))),
          const SizedBox(height: 2),
          Text(q.expectedSummary.isEmpty ? '—' : q.expectedSummary, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          TextField(
            controller: controller,
            minLines: 1,
            maxLines: q.type == QuestionType.keywords || q.type == QuestionType.manual ? 6 : 2,
            decoration: const InputDecoration(labelText: 'Student\'s answer', isDense: true),
            onChanged: onAnswerChanged,
          ),
          if (r.reason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.info_outline_rounded, size: 16, color: cs.onSurface.withValues(alpha: 0.55)),
              const SizedBox(width: 6),
              Expanded(child: Text(r.reason, style: t.bodySmall)),
            ]),
          ],
          if (q.hasAo) ...[
            const SizedBox(height: 10),
            for (final k in aoKeys)
              if ((q.ao[k] ?? 0) > 0)
                Row(children: [
                  SizedBox(width: 44, child: Text(k, style: t.labelLarge)),
                  Expanded(child: Text(aoNames[k]!, style: t.bodySmall)),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: (r.ao[k] ?? 0) <= 0 ? null : () => onAo(k, (r.ao[k] ?? 0) - 1),
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                  ),
                  SizedBox(
                    width: 48,
                    child: Text('${fmtMark(r.ao[k] ?? 0)}/${fmtMark(q.ao[k]!)}', textAlign: TextAlign.center, style: t.titleSmall),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    onPressed: (r.ao[k] ?? 0) >= q.ao[k]! ? null : () => onAo(k, (r.ao[k] ?? 0) + 1),
                    icon: const Icon(Icons.add_circle_outline_rounded),
                  ),
                ]),
          ],
          const SizedBox(height: 10),
          Row(children: [
            Text('Mark', style: t.labelLarge),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              visualDensity: VisualDensity.compact,
              onPressed: score <= 0 ? null : () => onOverride((score - step).clamp(0, q.marks).toDouble()),
              icon: const Icon(Icons.remove_rounded),
            ),
            SizedBox(width: 44, child: Text(fmtMark(score), textAlign: TextAlign.center, style: t.titleMedium)),
            IconButton.filledTonal(
              visualDensity: VisualDensity.compact,
              onPressed: score >= q.marks ? null : () => onOverride((score + step).clamp(0, q.marks).toDouble()),
              icon: const Icon(Icons.add_rounded),
            ),
            const Spacer(),
            TextButton(onPressed: () => onOverride(0), child: const Text('0')),
            TextButton(onPressed: () => onOverride(q.marks), child: const Text('Full')),
            if (r.override != null)
              IconButton(tooltip: 'Use automatic mark', onPressed: () => onOverride(null), icon: const Icon(Icons.undo_rounded)),
          ]),
        ]),
      ),
    );
  }
}

class _PageStrip extends StatelessWidget {
  final List<String> paths;
  const _PageStrip({required this.paths});
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 120,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: paths.length,
          separatorBuilder: (_, __) => const SizedBox(width: 10),
          itemBuilder: (c, i) => GestureDetector(
            onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => Scaffold(
                  appBar: AppBar(title: Text('Page ${i + 1} of ${paths.length}')),
                  body: _PageViewer(paths: paths, initial: i),
                ))),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: AspectRatio(
                aspectRatio: 0.72,
                child: File(paths[i]).existsSync()
                    ? Image.file(File(paths[i]), fit: BoxFit.cover, cacheWidth: 240)
                    : Container(color: Theme.of(c).colorScheme.surfaceContainer, child: const Icon(Icons.broken_image_outlined)),
              ),
            ),
          ),
        ),
      );
}

class _PageViewer extends StatelessWidget {
  final List<String> paths;
  final int initial;
  const _PageViewer({required this.paths, this.initial = 0});
  @override
  Widget build(BuildContext context) => Container(
        color: Colors.black.withValues(alpha: 0.04),
        child: PageView.builder(
          controller: PageController(initialPage: initial),
          itemCount: paths.length,
          itemBuilder: (c, i) => InteractiveViewer(
            maxScale: 5,
            child: Center(
              child: File(paths[i]).existsSync() ? Image.file(File(paths[i])) : const Icon(Icons.broken_image_outlined, size: 48),
            ),
          ),
        ),
      );
}

class _RawTextEditor extends StatefulWidget {
  final StudentScript script;
  final Scheme scheme;
  final VoidCallback onApplied;
  const _RawTextEditor({required this.script, required this.scheme, required this.onApplied});
  @override
  State<_RawTextEditor> createState() => _RawTextEditorState();
}

class _RawTextEditorState extends State<_RawTextEditor> {
  late final TextEditingController _c = TextEditingController(text: widget.script.rawText);
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(controller: _c, minLines: 6, maxLines: 18, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () async {
            final s = widget.script;
            s.rawText = _c.text;
            final split = Segmenter.split(s.rawText, widget.scheme);
            for (final q in widget.scheme.questions) {
              s.resultFor(q.id).studentAnswer = split[q.id] ?? '';
            }
            MarkingEngine.markScript(widget.scheme, s);
            await context.read<AppStore>().save();
            widget.onApplied();
            if (context.mounted) toast(context, 'Answers re-split and re-marked.');
          },
          icon: const Icon(Icons.call_split_rounded),
          label: const Text('Re-split into answers and re-mark'),
        ),
      ]);
}
