import 'package:flutter/services.dart';
import 'dart:convert';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../marking/segmenter.dart';
import '../models.dart';
import '../services/ocr.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'question_editor.dart';

class SchemeEditorScreen extends StatefulWidget {
  final Scheme? scheme;
  const SchemeEditorScreen({super.key, this.scheme});
  @override
  State<SchemeEditorScreen> createState() => _SchemeEditorScreenState();
}

class _SchemeEditorScreenState extends State<SchemeEditorScreen> {
  late Scheme s;
  late final TextEditingController _title, _subject, _class;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    s = widget.scheme != null
        ? Scheme.fromJson(widget.scheme!.toJson())
        : Scheme(title: '', colorIndex: Random().nextInt(AppColors.schemeGradients.length));
    _title = TextEditingController(text: s.title);
    _subject = TextEditingController(text: s.subject);
    _class = TextEditingController(text: s.className);
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      toast(context, 'Give the scheme a title', error: true);
      return;
    }
    s.title = _title.text.trim();
    s.subject = _subject.text.trim();
    s.className = _class.text.trim();
    await context.read<AppStore>().upsertScheme(s);
    if (mounted) Navigator.pop(context, s);
  }

  Future<void> _editQuestion([Question? q]) async {
    final suggestion = _nextNumber();
    final r = await showQuestionEditor(context, q ?? Question(number: suggestion));
    if (r == null) return;
    setState(() {
      _dirty = true;
      final i = s.questions.indexWhere((e) => e.id == r.id);
      if (i >= 0) {
        s.questions[i] = r;
      } else {
        s.questions.add(r);
      }
    });
  }

  String _nextNumber() {
    if (s.questions.isEmpty) return '1';
    final last = s.questions.last.number;
    final n = int.tryParse(RegExp(r'\d+').firstMatch(last)?.group(0) ?? '');
    return n == null ? '' : '${n + 1}';
  }

  Future<void> _import() async {
    final res = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _ImportSchemeSheet(),
    );
    if (res == null || !mounted) return;
    List<Question> parsed;
    if (res is Map<String, dynamic>) {
      // A ready-made scheme bundled with the app.
      parsed = ((res['questions'] ?? []) as List).map((e) => Question.fromJson(Map<String, dynamic>.from(e))).toList();
      if (_title.text.trim().isEmpty) _title.text = res['title'] ?? '';
      if (_subject.text.trim().isEmpty) _subject.text = res['subject'] ?? '';
    } else {
      final text = res as String;
      if (text.trim().isEmpty) return;
      parsed = SchemeParser.parse(text);
    }
    if (parsed.isEmpty) {
      toast(context, 'No numbered questions found. Lines should look like "1. B", "2(a) … 4" or "2. photosynthesis; chlorophyll".',
          error: true);
      return;
    }
    setState(() {
      _dirty = true;
      final existing = s.questions.map((q) => normQ(q.number)).toSet();
      s.questions.addAll(parsed.where((q) => !existing.contains(normQ(q.number))));
    });
    final total = parsed.fold<double>(0, (a, q) => a + q.marks);
    final ao = parsed.any((q) => q.hasAo);
    toast(context, 'Added ${parsed.length} questions, ${fmtMark(total)} marks.${ao ? ' AO splits are suggested.' : ''} Check each one.');
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final pad = pagePad(context);
    final wide = isWide(context);

    final details = Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Details', style: t.titleMedium),
          const SizedBox(height: 14),
          TextField(
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Title', hintText: 'e.g. Biology mid-term, Paper 1'),
            onChanged: (_) => _dirty = true,
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _subject,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Subject'),
                onChanged: (_) => _dirty = true,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _class,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Class'),
                onChanged: (_) => _dirty = true,
              ),
            ),
          ]),
          const SizedBox(height: 18),
          Text('Colour', style: t.labelLarge),
          const SizedBox(height: 8),
          Wrap(spacing: 10, children: [
            for (var i = 0; i < AppColors.schemeGradients.length; i++)
              GestureDetector(
                onTap: () => setState(() => s.colorIndex = i),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    gradient: AppColors.gradient(i),
                    shape: BoxShape.circle,
                    border: Border.all(color: s.colorIndex == i ? cs.onSurface : Colors.transparent, width: 2.5),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${s.questions.length} questions', style: t.titleSmall),
                  Text('${fmtMark(s.totalMarks)} marks in total', style: t.bodySmall),
                ]),
              ),
              Icon(Icons.functions_rounded, color: cs.primary),
            ]),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _import,
            icon: const Icon(Icons.document_scanner_rounded),
            label: const Text('Import existing scheme'),
          ),
        ]),
      ),
    );

    final questions = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionTitle('Questions',
          trailing: TextButton.icon(onPressed: () => _editQuestion(), icon: const Icon(Icons.add_rounded), label: const Text('Add'))),
      if (s.questions.isEmpty)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              Icon(Icons.playlist_add_rounded, size: 40, color: cs.primary),
              const SizedBox(height: 10),
              Text('No questions yet', style: t.titleSmall),
              const SizedBox(height: 4),
              Text('Add them one by one, or import the scheme you already have.',
                  textAlign: TextAlign.center, style: t.bodySmall),
            ]),
          ),
        )
      else
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: s.questions.length,
          onReorder: (a, b) => setState(() {
            if (b > a) b--;
            s.questions.insert(b, s.questions.removeAt(a));
            _dirty = true;
          }),
          itemBuilder: (c, i) {
            final q = s.questions[i];
            return Padding(
              key: ValueKey(q.id),
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => _editQuestion(q),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                    child: Row(children: [
                      Container(
                        width: 42,
                        height: 42,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(gradient: AppColors.gradient(s.colorIndex), borderRadius: BorderRadius.circular(12)),
                        child: Text(q.number, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Tag(q.type.short, color: cs.primary),
                            const SizedBox(width: 6),
                            Tag('${fmtMark(q.marks)} mk', color: AppColors.violet),
                          ]),
                          const SizedBox(height: 6),
                          Text(q.expectedSummary.isEmpty ? '— no answer set —' : q.expectedSummary,
                              maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
                        ]),
                      ),
                      PopupMenuButton<String>(
                        onSelected: (v) => setState(() {
                          _dirty = true;
                          if (v == 'dup') s.questions.insert(i + 1, q.copy()..number = '${q.number}*');
                          if (v == 'del') s.questions.removeAt(i);
                        }),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'dup', child: Text('Duplicate')),
                          PopupMenuItem(value: 'del', child: Text('Delete')),
                        ],
                      ),
                      ReorderableDragStartListener(index: i, child: const Padding(
                        padding: EdgeInsets.all(8),
                        child: Icon(Icons.drag_indicator_rounded),
                      )),
                    ]),
                  ),
                ),
              ),
            );
          },
        ),
    ]);

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await confirm(context, 'Discard changes?', 'Your edits to this scheme will be lost.', ok: 'Discard');
        if (leave && context.mounted) {
          _dirty = false;
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.scheme == null ? 'New marking scheme' : 'Edit scheme'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                onPressed: _save,
                child: const Text('Save'),
              ),
            ),
          ],
        ),
        body: MaxWidth(
          child: ListView(
            padding: EdgeInsets.fromLTRB(pad, 8, pad, 120),
            children: [
              if (wide)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 360, child: details),
                  const SizedBox(width: 20),
                  Expanded(child: questions),
                ])
              else ...[
                details,
                const SizedBox(height: 16),
                questions,
              ],
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _editQuestion(),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Question'),
        ),
      ),
    );
  }
}

/// Lets the teacher bring in an existing marking scheme and returns its text.
class _ImportSchemeSheet extends StatefulWidget {
  const _ImportSchemeSheet();
  @override
  State<_ImportSchemeSheet> createState() => _ImportSchemeSheetState();
}

class _ImportSchemeSheetState extends State<_ImportSchemeSheet> {
  final _text = TextEditingController();
  bool _busy = false;
  String _status = '';

  static const readyMade = [
    ('assets/schemes/7115_11_june2024.json', 'Business Studies 7115/11, Paper 1', 'June 2024 · 20 questions · 80 marks'),
    ('assets/schemes/7115_02_specimen.json', 'Business Studies 7115/02, Paper 2', 'Specimen · 8 questions · 80 marks'),
  ];

  Future<void> _ocr(Future<List<String>> Function() getPages) async {
    setState(() {
      _busy = true;
      _status = 'Opening…';
    });
    try {
      final pages = await getPages();
      if (pages.isEmpty) return;
      final lines = <OcrLine>[];
      for (var i = 0; i < pages.length; i++) {
        if (mounted) setState(() => _status = 'Reading page ${i + 1} of ${pages.length}…');
        final (p, _) = await OcrService.readUpright(pages[i], page: i);
        lines.addAll(p.lines);
      }
      final txt = OcrService.rowsText(lines);
      _text.text = [_text.text.trim(), txt].where((e) => e.isNotEmpty).join('\n');
      final n = SchemeParser.parse(_text.text).length;
      _status = n == 0 ? 'Read the pages, but found no numbered questions. Check the text below.' : 'Found $n questions. Check the text, then create them.';
    } catch (e) {
      _status = '';
      if (mounted) toast(context, 'Could not read the scheme: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _readyMade() async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Ready-made schemes', style: Theme.of(c).textTheme.titleLarge),
          ),
          for (final r in readyMade)
            ListTile(
              leading: const Icon(Icons.menu_book_rounded),
              title: Text(r.$2),
              subtitle: Text(r.$3),
              onTap: () => Navigator.pop(c, r.$1),
            ),
          const SizedBox(height: 12),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    final data = jsonDecode(await rootBundle.loadString(pick)) as Map<String, dynamic>;
    if (mounted) Navigator.pop(context, data);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Import marking scheme', style: t.titleLarge),
            const SizedBox(height: 4),
            Text('The app reads the text of your scheme and turns it into questions you can check. It works with '
                'Cambridge mark schemes (1(a), marks, bullet points, levels) and simple keys like "1. B", "2. True", '
                '"3. 9.8 [2]".',
                style: t.bodySmall),
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 8, children: [
              ActionChip(
                avatar: const Icon(Icons.menu_book_rounded, size: 18),
                label: const Text('Ready-made'),
                onPressed: _busy ? null : _readyMade,
              ),
              ActionChip(
                avatar: const Icon(Icons.document_scanner_rounded, size: 18),
                label: const Text('Scan'),
                onPressed: _busy ? null : () => _ocr(() => OcrService.scanDocument(pageLimit: 30)),
              ),
              ActionChip(
                avatar: const Icon(Icons.photo_library_rounded, size: 18),
                label: const Text('Photos'),
                onPressed: _busy
                    ? null
                    : () => _ocr(() async => (await ImagePicker().pickMultiImage()).map((e) => e.path).toList()),
              ),
              ActionChip(
                avatar: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                label: const Text('PDF'),
                onPressed: _busy
                    ? null
                    : () => _ocr(() async {
                          final f = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
                          if (f.isEmpty) return <String>[];
                          if (mounted) setState(() => _status = 'Opening the PDF…');
                          return OcrService.pdfToImages(await f.first.readAsBytes());
                        }),
              ),
            ]),
            const SizedBox(height: 14),
            if (_busy) const LinearProgressIndicator(),
            if (_status.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_status, style: t.bodySmall)),
            const SizedBox(height: 8),
            TextField(
              controller: _text,
              minLines: 8,
              maxLines: 16,
              decoration: const InputDecoration(hintText: '1. B\n2. True\n3. 9.8 [2]\n4. chlorophyll; sunlight; carbon dioxide'),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _busy ? null : () => Navigator.pop(context, _text.text),
              icon: const Icon(Icons.auto_fix_high_rounded),
              label: const Text('Create questions'),
            ),
          ]),
        ),
      ),
    );
  }
}
