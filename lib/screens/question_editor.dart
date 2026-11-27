import 'package:flutter/material.dart';

import '../models.dart';
import '../widgets/common.dart';

Future<Question?> showQuestionEditor(BuildContext context, Question q) {
  final editor = _QuestionEditor(original: q);
  if (isWide(context)) {
    return showDialog<Question>(
      context: context,
      builder: (_) => Dialog(
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560, maxHeight: 760), child: editor),
      ),
    );
  }
  return showModalBottomSheet<Question>(context: context, isScrollControlled: true, useSafeArea: true, builder: (_) => editor);
}

class _QuestionEditor extends StatefulWidget {
  final Question original;
  const _QuestionEditor({required this.original});
  @override
  State<_QuestionEditor> createState() => _QuestionEditorState();
}

class _QuestionEditorState extends State<_QuestionEditor> {
  late Question q;
  late final TextEditingController _num, _answer, _marks, _tol, _prompt, _guide;
  final List<(TextEditingController, TextEditingController)> _kw = [];
  late final Map<String, TextEditingController> _ao;

  @override
  void initState() {
    super.initState();
    q = Question.fromJson(widget.original.toJson());
    _num = TextEditingController(text: q.number);
    _answer = TextEditingController(text: q.answer);
    _marks = TextEditingController(text: fmtMark(q.marks));
    _tol = TextEditingController(text: q.tolerance == 0 ? '' : fmtMark(q.tolerance));
    _prompt = TextEditingController(text: q.prompt);
    _guide = TextEditingController(text: q.guidance);
    for (final k in q.keywords) {
      _kw.add((TextEditingController(text: k.text), TextEditingController(text: fmtMark(k.marks))));
    }
    if (_kw.isEmpty) _addKw();
    _ao = {for (final k in aoKeys) k: TextEditingController(text: (q.ao[k] ?? 0) > 0 ? fmtMark(q.ao[k]!) : '')};
  }

  double get _aoSum => _ao.values.fold(0, (a, c) => a + (double.tryParse(c.text.trim()) ?? 0));

  void _addKw() => _kw.add((TextEditingController(), TextEditingController(text: '1')));

  double get _kwSum => _kw.fold(0, (a, k) => a + (double.tryParse(k.$2.text) ?? 0));

  void _done() {
    if (_num.text.trim().isEmpty) {
      toast(context, 'Enter a question number', error: true);
      return;
    }
    q.number = _num.text.trim();
    q.answer = _answer.text.trim();
    q.prompt = _prompt.text.trim();
    q.guidance = _guide.text.trim();
    q.tolerance = double.tryParse(_tol.text.trim()) ?? 0;
    q.keywords = _kw
        .where((k) => k.$1.text.trim().isNotEmpty)
        .map((k) => KeywordPoint(text: k.$1.text.trim(), marks: double.tryParse(k.$2.text) ?? 1))
        .toList();
    q.marks = double.tryParse(_marks.text.trim()) ?? (q.type == QuestionType.keywords ? _kwSum : 1);
    if (q.type == QuestionType.mcq) q.answer = q.answer.toUpperCase();
    q.ao = {
      for (final e in _ao.entries)
        if ((double.tryParse(e.value.text.trim()) ?? 0) > 0) e.key: double.parse(e.value.text.trim()),
    };
    if (q.hasAo && _aoSum != q.marks) {
      toast(context, 'AO marks add up to ${fmtMark(_aoSum)}, but the question is worth ${fmtMark(q.marks)}', error: true);
      return;
    }
    Navigator.pop(context, q);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text('Question', style: t.titleLarge),
          const SizedBox(height: 14),
          Row(children: [
            SizedBox(
              width: 110,
              child: TextField(controller: _num, decoration: const InputDecoration(labelText: 'Number')),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _marks,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Marks'),
              ),
            ),
          ]),
          const SizedBox(height: 16),
          Text('How should it be marked?', style: t.labelLarge),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final ty in QuestionType.values)
              ChoiceChip(
                label: Text(ty.label),
                selected: q.type == ty,
                onSelected: (_) => setState(() => q.type = ty),
              ),
          ]),
          const SizedBox(height: 16),
          ..._typeFields(t, cs),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: q.fuzzy,
            onChanged: (v) => setState(() => q.fuzzy = v),
            title: const Text('Forgive small spelling / scan errors'),
            subtitle: const Text('Close matches still score; low-confidence ones are flagged for you'),
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Question text and notes (optional)'),
            children: [
              TextField(controller: _prompt, maxLines: 3, minLines: 1, decoration: const InputDecoration(labelText: 'Question text')),
              const SizedBox(height: 10),
              TextField(
                controller: _guide,
                maxLines: 4,
                minLines: 2,
                decoration: const InputDecoration(labelText: 'Marker guidance', hintText: 'Shown to you, and to Claude if used'),
              ),
              const SizedBox(height: 8),
            ],
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            initiallyExpanded: q.hasAo,
            title: const Text('Assessment objectives (optional)'),
            subtitle: Text(_aoSum > 0 ? 'AO marks: ${fmtMark(_aoSum)} of ${_marks.text}' : 'Split the marks into AO1 to AO4'),
            children: [
              Row(children: [
                for (final k in aoKeys) ...[
                  Expanded(
                    child: TextField(
                      controller: _ao[k],
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      textAlign: TextAlign.center,
                      decoration: InputDecoration(labelText: k, helperText: aoNames[k], isDense: true),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  if (k != aoKeys.last) const SizedBox(width: 8),
                ],
              ]),
              const SizedBox(height: 6),
              Text('With a split, you mark each AO on the review screen, and the red ink shows K, App, An and Ev in the margin.',
                  style: t.bodySmall),
              const SizedBox(height: 8),
            ],
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _done, child: const Text('Done')),
        ]),
      ),
    );
  }

  List<Widget> _typeFields(TextTheme t, ColorScheme cs) {
    switch (q.type) {
      case QuestionType.mcq:
        return [
          Text('Correct option', style: t.labelLarge),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final l in ['A', 'B', 'C', 'D', 'E'])
              ChoiceChip(
                label: Text(l),
                selected: _answer.text.toUpperCase().split(RegExp(r'[|, ]+')).contains(l),
                onSelected: (sel) => setState(() {
                  final set = _answer.text.toUpperCase().split(RegExp(r'[|, ]+')).where((e) => e.isNotEmpty).toSet();
                  sel ? set.add(l) : set.remove(l);
                  _answer.text = (set.toList()..sort()).join('|');
                }),
              ),
          ]),
          const SizedBox(height: 6),
          Text('Select more than one only if several options are all accepted.', style: t.bodySmall),
        ];
      case QuestionType.trueFalse:
        return [
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'True', label: Text('True')), ButtonSegment(value: 'False', label: Text('False'))],
            selected: {_answer.text.toLowerCase().startsWith('f') ? 'False' : 'True'},
            onSelectionChanged: (v) => setState(() => _answer.text = v.first),
          ),
        ];
      case QuestionType.exact:
        return [
          TextField(
            controller: _answer,
            decoration: const InputDecoration(labelText: 'Correct answer', helperText: 'Separate accepted alternatives with |  e.g.  Accra | Accra city'),
          ),
        ];
      case QuestionType.numeric:
        return [
          TextField(
            controller: _answer,
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            decoration: const InputDecoration(labelText: 'Correct value'),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _tol,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Tolerance (±)'),
              ),
            ),
            const SizedBox(width: 12),
            SegmentedButton<bool>(
              segments: const [ButtonSegment(value: false, label: Text('units')), ButtonSegment(value: true, label: Text('%'))],
              selected: {q.tolerancePercent},
              onSelectionChanged: (v) => setState(() => q.tolerancePercent = v.first),
            ),
          ]),
          const SizedBox(height: 6),
          Text('The final number in the answer (after the last "=") is compared.', style: t.bodySmall),
        ];
      case QuestionType.keywords:
        return [
          Row(children: [
            Expanded(child: Text('Marking points', style: t.labelLarge)),
            Text('sum ${fmtMark(_kwSum)}', style: t.labelMedium),
          ]),
          const SizedBox(height: 4),
          Text('Each point found in the answer earns its marks (capped at the question total). '
              'Use | for alternatives, e.g. "evaporation | evaporates".', style: t.bodySmall),
          const SizedBox(height: 10),
          for (var i = 0; i < _kw.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _kw[i].$1,
                    decoration: InputDecoration(hintText: 'Point ${i + 1}', isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 64,
                  child: TextField(
                    controller: _kw[i].$2,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    textAlign: TextAlign.center,
                    decoration: const InputDecoration(isDense: true, suffixText: 'm'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() => _kw.removeAt(i)),
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                ),
              ]),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(_addKw),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add point'),
            ),
          ),
        ];
      case QuestionType.manual:
        return [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(14)),
            child: const Text('Essays and open answers are not auto-marked by the rules. You give the mark on the '
                'review screen, or use Claude marking if you added an API key. Add guidance below to help.'),
          ),
        ];
    }
  }
}
