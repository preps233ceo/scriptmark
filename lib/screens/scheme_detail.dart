import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../marking/engine.dart';
import '../marking/segmenter.dart';
import '../models.dart';
import '../services/claude.dart';
import '../services/export.dart';
import '../services/ocr.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'marked_copy.dart';
import 'scheme_editor.dart';
import 'script_review.dart';

class SchemeDetailScreen extends StatefulWidget {
  final String schemeId;
  const SchemeDetailScreen({super.key, required this.schemeId});
  @override
  State<SchemeDetailScreen> createState() => _SchemeDetailScreenState();
}

class _SchemeDetailScreenState extends State<SchemeDetailScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final scheme = store.scheme(widget.schemeId);
    if (scheme == null) return const Scaffold(body: SizedBox());
    final scripts = store.scriptsFor(scheme.id);
    final pad = pagePad(context);
    final totals = scripts.map((s) => s.total(scheme)).toList();
    final avg = totals.isEmpty ? 0.0 : totals.reduce((a, b) => a + b) / totals.length;
    final tm = scheme.totalMarks == 0 ? 1.0 : scheme.totalMarks;

    return Scaffold(
      body: NestedScrollView(
        headerSliverBuilder: (c, _) => [
          SliverAppBar(
            pinned: true,
            expandedHeight: 250,
            foregroundColor: Colors.white,
            backgroundColor: AppColors.schemeGradients[scheme.colorIndex % AppColors.schemeGradients.length][0],
            actions: [
              IconButton(
                tooltip: 'Edit scheme',
                icon: const Icon(Icons.edit_rounded),
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SchemeEditorScreen(scheme: scheme))),
              ),
              PopupMenuButton<String>(
                onSelected: (v) async {
                  if (v == 'remark') await _remarkAll(scheme, scripts);
                  if (v == 'csv') await ExportService.shareCsv(scheme, scripts);
                  if (v == 'pdf') await _pdf(scheme, scripts);
                  if (v == 'marked' && context.mounted) {
                    await runWithProgress(context, 'Preparing marked scripts…', (st) => MarkedPdf.share(scheme, scripts,
                        teacher: store.settings.teacherName, onStatus: (m) => st.value = m));
                  }
                  if (v == 'delete' && context.mounted) {
                    if (await confirm(context, 'Delete "${scheme.title}"?', 'The scheme and its ${scripts.length} scripts will be removed from this phone.')) {
                      await store.deleteScheme(scheme.id);
                      if (context.mounted) Navigator.pop(context);
                    }
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'remark', child: Text('Re-mark all with rules')),
                  PopupMenuItem(value: 'csv', child: Text('Export CSV')),
                  PopupMenuItem(value: 'pdf', child: Text('Export PDF report')),
                  PopupMenuItem(value: 'marked', child: Text('Export marked scripts (red ink)')),
                  PopupMenuItem(value: 'delete', child: Text('Delete scheme')),
                ],
              ),
            ],
            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.pin,
              background: Container(
                decoration: BoxDecoration(gradient: AppColors.gradient(scheme.colorIndex)),
                child: SafeArea(
                  child: MaxWidth(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(pad, 56, pad, 60),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(scheme.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.6)),
                        const SizedBox(height: 4),
                        Text([scheme.subject, scheme.className].where((e) => e.isNotEmpty).join(' · '),
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontWeight: FontWeight.w600)),
                        const Spacer(),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(children: [
                            StatPill(label: 'Questions', value: '${scheme.questions.length}', onDark: true),
                            const SizedBox(width: 8),
                            StatPill(label: 'Total marks', value: fmtMark(scheme.totalMarks), onDark: true),
                            const SizedBox(width: 8),
                            StatPill(label: 'Scripts', value: '${scripts.length}', onDark: true),
                            const SizedBox(width: 8),
                            StatPill(label: 'Class average', value: scripts.isEmpty ? '–' : '${(avg / tm * 100).round()}%', onDark: true),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(52),
              child: Container(
                color: Theme.of(context).colorScheme.surface,
                child: MaxWidth(
                  child: TabBar(
                    controller: _tabs,
                    tabs: const [Tab(text: 'Scripts'), Tab(text: 'Results'), Tab(text: 'Scheme')],
                  ),
                ),
              ),
            ),
          ),
        ],
        body: TabBarView(controller: _tabs, children: [
          _scriptsTab(scheme, scripts, pad),
          _ResultsTab(scheme: scheme, scripts: scripts),
          _schemeTab(scheme, pad),
        ]),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: scheme.questions.isEmpty
            ? () => toast(context, 'Add questions to the scheme first', error: true)
            : () => _addScript(scheme),
        icon: const Icon(Icons.document_scanner_rounded),
        label: const Text('Add script'),
      ),
    );
  }

  Widget _scriptsTab(Scheme scheme, List<StudentScript> scripts, double pad) {
    if (scripts.isEmpty) {
      return EmptyState(
        icon: Icons.document_scanner_rounded,
        title: 'No scripts yet',
        body: 'Scan a student\'s answer sheet with the camera, pick photos or a PDF, or type the answers. '
            'Each one is marked against this scheme straight away.',
        action: FilledButton.icon(
          onPressed: scheme.questions.isEmpty ? null : () => _addScript(scheme),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Add first script'),
        ),
      );
    }
    final list = scripts.where((s) => _query.isEmpty || s.studentName.toLowerCase().contains(_query.toLowerCase())).toList();
    final w = MediaQuery.sizeOf(context).width;
    final cols = w >= 1100 ? 3 : (w >= 680 ? 2 : 1);
    return MaxWidth(
      child: ListView(
        padding: EdgeInsets.fromLTRB(pad, 14, pad, 110),
        children: [
          TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Search students'),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (c, box) {
            const gap = 12.0;
            final iw = (box.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(spacing: gap, runSpacing: gap, children: [
              for (final s in list) SizedBox(width: iw, child: _ScriptCard(scheme: scheme, script: s)),
            ]);
          }),
        ],
      ),
    );
  }

  Widget _schemeTab(Scheme scheme, double pad) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return MaxWidth(
      width: 900,
      child: ListView.separated(
        padding: EdgeInsets.fromLTRB(pad, 14, pad, 110),
        itemCount: scheme.questions.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (c, i) {
          final q = scheme.questions[i];
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: cs.primary.withValues(alpha: 0.12),
                  child: Text(q.number, style: TextStyle(color: cs.primary, fontWeight: FontWeight.w800, fontSize: 13)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Tag(q.type.label, color: cs.primary),
                      const Spacer(),
                      Text('${fmtMark(q.marks)} marks', style: t.labelLarge),
                    ]),
                    if (q.prompt.isNotEmpty) ...[const SizedBox(height: 6), Text(q.prompt, style: t.bodySmall)],
                    const SizedBox(height: 6),
                    Text(q.expectedSummary, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ]),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }

  Future<void> _pdf(Scheme scheme, List<StudentScript> scripts) async {
    final st = context.read<AppStore>().settings;
    await runWithProgress(context, 'Building PDF report…',
        (_) => ExportService.sharePdf(scheme, scripts, teacher: st.teacherName, school: st.schoolName));
  }

  Future<void> _remarkAll(Scheme scheme, List<StudentScript> scripts) async {
    for (final s in scripts) {
      // keep Claude marks for manual questions; re-run rules for the rest
      for (final q in scheme.questions) {
        if (q.type == QuestionType.manual) continue;
        final r = s.resultFor(q.id);
        final m = MarkingEngine.mark(q, r.studentAnswer);
        r.autoScore = m.score;
        r.reason = m.reason;
        r.confidence = m.confidence;
        r.method = MarkMethod.rule;
      }
    }
    await context.read<AppStore>().save();
    if (mounted) toast(context, 'Re-marked ${scripts.length} scripts. Your overrides were kept.');
  }

  Future<void> _addScript(Scheme scheme) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Add a student script', style: Theme.of(c).textTheme.titleLarge),
            const SizedBox(height: 14),
            OptionTile(
              icon: Icons.document_scanner_rounded,
              title: 'Scan with camera',
              subtitle: 'Auto edge detection and crop, several pages',
              gradient: AppColors.gradient(0),
              onTap: () => Navigator.pop(c, 'scan'),
            ),
            const SizedBox(height: 10),
            OptionTile(
              icon: Icons.photo_library_rounded,
              title: 'Photos from gallery',
              subtitle: 'Pick one or more page photos',
              gradient: AppColors.gradient(1),
              onTap: () => Navigator.pop(c, 'photo'),
            ),
            const SizedBox(height: 10),
            OptionTile(
              icon: Icons.picture_as_pdf_rounded,
              title: 'PDF file',
              subtitle: 'A scanned or typed script saved as PDF',
              gradient: AppColors.gradient(3),
              onTap: () => Navigator.pop(c, 'pdf'),
            ),
            const SizedBox(height: 10),
            OptionTile(
              icon: Icons.keyboard_rounded,
              title: 'Type the answers',
              subtitle: 'Enter answers yourself, e.g. for MCQ sheets',
              gradient: AppColors.gradient(2),
              onTap: () => Navigator.pop(c, 'typed'),
            ),
          ]),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final store = context.read<AppStore>();

    List<String> pages = [];
    try {
      if (choice == 'scan') {
        pages = await OcrService.scanDocument();
      } else if (choice == 'photo') {
        pages = (await ImagePicker().pickMultiImage(imageQuality: 92)).map((e) => e.path).toList();
      } else if (choice == 'pdf') {
        final f = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
        if (f.isEmpty) return;
        final bytes = await f.first.readAsBytes();
        if (!mounted) return;
        pages = await runWithProgress(context, 'Opening PDF…', (_) => OcrService.pdfToImages(bytes));
      }
    } catch (e) {
      if (mounted) {
        toast(context, choice == 'scan'
            ? 'The scanner could not start. It needs Google Play services on the phone. ($e)'
            : 'Could not open the file: $e', error: true);
      }
      return;
    }
    if (choice != 'typed' && pages.isEmpty) return;
    if (!mounted) return;

    final n = store.scriptsFor(scheme.id).length + 1;
    final script = StudentScript(schemeId: scheme.id, studentName: 'Student $n', source: choice);

    if (pages.isNotEmpty) {
      await runWithProgress(context, 'Reading ${pages.length} page${pages.length == 1 ? '' : 's'}…', (status) async {
        for (final p in pages) {
          script.pagePaths.add(await store.keepPage(p));
        }
        final ocr = await OcrService.readPages(script.pagePaths,
            onProgress: (d, t) => status.value = d < t ? 'Reading page ${d + 1} of $t…' : 'Marking…');
        script.rawText = ocr.text;
        script.layout = ocr.lines;
        script.pageSizes = ocr.sizes;
        final split = Segmenter.split(script.rawText, scheme);
        for (final q in scheme.questions) {
          script.resultFor(q.id).studentAnswer = split[q.id] ?? '';
        }
        MarkingEngine.markScript(scheme, script);
        // Clean up temp files from the picker/scanner.
        for (final p in pages) {
          if (p.contains('/cache/')) {
            try {
              await File(p).delete();
            } catch (_) {}
          }
        }
      });
    } else {
      for (final q in scheme.questions) {
        script.resultFor(q.id);
      }
      MarkingEngine.markScript(scheme, script);
    }
    if (!mounted) return;
    final name = await promptText(context, 'Student name', initial: '', hint: 'e.g. Ama Mensah', ok: 'Continue');
    if (name != null && name.isNotEmpty) script.studentName = name;
    await store.upsertScript(script);
    if (!mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => ScriptReviewScreen(scriptId: script.id, startTyping: choice == 'typed')));
  }
}

class _ScriptCard extends StatelessWidget {
  final Scheme scheme;
  final StudentScript script;
  const _ScriptCard({required this.scheme, required this.script});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final total = script.total(scheme);
    final pct = scheme.totalMarks == 0 ? 0.0 : total / scheme.totalMarks;
    final review = script.reviewCount(scheme);
    final claude = script.results.values.any((r) => r.method == MarkMethod.claude);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ScriptReviewScreen(scriptId: script.id))),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 48,
                height: 60,
                child: script.pagePaths.isNotEmpty && File(script.pagePaths.first).existsSync()
                    ? Image.file(File(script.pagePaths.first), fit: BoxFit.cover, cacheWidth: 120)
                    : Container(color: cs.surfaceContainer, child: Icon(Icons.keyboard_rounded, color: cs.primary)),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(script.studentName, style: t.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 3),
                Text('${fmtMark(total)} / ${fmtMark(scheme.totalMarks)}  ·  Grade ${gradeFor(pct * 100)}', style: t.bodySmall),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  if (review > 0)
                    Tag('$review to check', color: AppColors.warning, icon: Icons.visibility_rounded)
                  else
                    const Tag('Checked', color: AppColors.success, icon: Icons.check_rounded),
                  if (claude) const Tag('Claude', color: Color(0xFFD97757), icon: Icons.auto_awesome_rounded),
                ]),
              ]),
            ),
            ScoreRing(value: pct, label: '${(pct * 100).round()}', size: 50),
          ]),
        ),
      ),
    );
  }
}

class _ResultsTab extends StatelessWidget {
  final Scheme scheme;
  final List<StudentScript> scripts;
  const _ResultsTab({required this.scheme, required this.scripts});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final pad = pagePad(context);
    if (scripts.isEmpty) {
      return const EmptyState(icon: Icons.insights_rounded, title: 'No results yet', body: 'Results and question analysis appear once scripts are added.');
    }
    final tm = scheme.totalMarks == 0 ? 1.0 : scheme.totalMarks;
    final ranked = [...scripts]..sort((a, b) => b.total(scheme).compareTo(a.total(scheme)));
    final grades = <String, int>{};
    for (final s in scripts) {
      final g = gradeFor(s.total(scheme) / tm * 100);
      grades[g] = (grades[g] ?? 0) + 1;
    }
    final store = context.read<AppStore>();

    final exportRow = Row(children: [
      Expanded(
        child: OutlinedButton.icon(
          onPressed: () => ExportService.shareCsv(scheme, ranked),
          icon: const Icon(Icons.table_chart_rounded),
          label: const Text('CSV'),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: FilledButton.icon(
          onPressed: () => runWithProgress(context, 'Building PDF report…',
              (_) => ExportService.sharePdf(scheme, ranked, teacher: store.settings.teacherName, school: store.settings.schoolName)),
          icon: const Icon(Icons.picture_as_pdf_rounded),
          label: const Text('PDF report'),
        ),
      ),
    ]);

    final gradeCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Grade spread', style: t.titleSmall),
          const SizedBox(height: 14),
          SizedBox(
            height: 110,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (final g in ['A', 'B', 'C', 'D', 'E', 'F'])
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Text('${grades[g] ?? 0}', style: t.labelSmall),
                    const SizedBox(height: 4),
                    Container(
                      height: 70 * ((grades[g] ?? 0) / scripts.length) + 3,
                      margin: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(
                        gradient: AppColors.gradient(scheme.colorIndex),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(g, style: t.labelLarge),
                  ]),
                ),
            ]),
          ),
        ]),
      ),
    );

    final questionCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Question analysis', style: t.titleSmall),
          const SizedBox(height: 4),
          Text('Average mark per question. Low bars show topics to reteach.', style: t.bodySmall),
          const SizedBox(height: 12),
          for (final q in scheme.questions)
            () {
              final scores = scripts.map((s) => s.results[q.id]?.score ?? 0).toList();
              final a = scores.reduce((x, y) => x + y) / scores.length;
              final f = q.marks == 0 ? 0.0 : a / q.marks;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  SizedBox(width: 44, child: Text('Q${q.number}', style: t.labelLarge)),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: f.clamp(0, 1),
                        minHeight: 10,
                        backgroundColor: cs.surfaceContainer,
                        valueColor: AlwaysStoppedAnimation(scoreColor(f)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(width: 64, child: Text('${a.toStringAsFixed(1)}/${fmtMark(q.marks)}', textAlign: TextAlign.right, style: t.bodySmall)),
                ]),
              );
            }(),
        ]),
      ),
    );

    final table = Card(
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(children: [Text('Ranking', style: t.titleSmall), const Spacer(), Text('${scripts.length} students', style: t.bodySmall)]),
        ),
        for (var i = 0; i < ranked.length; i++)
          ListTile(
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ScriptReviewScreen(scriptId: ranked[i].id))),
            leading: CircleAvatar(
              radius: 16,
              backgroundColor: i < 3 ? AppColors.warning.withValues(alpha: 0.18) : cs.surfaceContainer,
              child: Text('${i + 1}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: i < 3 ? AppColors.warning : cs.onSurface)),
            ),
            title: Text(ranked[i].studentName, style: const TextStyle(fontWeight: FontWeight.w600)),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text('${fmtMark(ranked[i].total(scheme))}/${fmtMark(scheme.totalMarks)}', style: t.labelLarge),
              const SizedBox(width: 10),
              Tag(gradeFor(ranked[i].total(scheme) / tm * 100), color: scoreColor(ranked[i].total(scheme) / tm)),
            ]),
          ),
        const SizedBox(height: 8),
      ]),
    );

    final wide = isWide(context);
    return MaxWidth(
      child: ListView(
        padding: EdgeInsets.fromLTRB(pad, 14, pad, 110),
        children: wide
            ? [
                exportRow,
                const SizedBox(height: 14),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Column(children: [gradeCard, const SizedBox(height: 14), questionCard])),
                  const SizedBox(width: 14),
                  Expanded(child: table),
                ]),
              ]
            : [exportRow, const SizedBox(height: 14), gradeCard, const SizedBox(height: 14), questionCard, const SizedBox(height: 14), table],
      ),
    );
  }
}

// Used by the review screen and scheme detail for Claude runs.
Future<bool> markWithClaude(BuildContext context, Scheme scheme, StudentScript script) async {
  final store = context.read<AppStore>();
  if (!store.hasApiKey) {
    toast(context, 'Add your Claude API key in Settings to use Claude marking.', error: true);
    return false;
  }
  try {
    final r = await runWithProgress(context, 'Claude is marking ${script.studentName}…', (_) => ClaudeService.markScript(
          apiKey: store.apiKey!,
          model: store.settings.claudeModel,
          scheme: scheme,
          script: script,
          includeImages: store.settings.claudeIncludeImages,
        ));
    ClaudeService.apply(r, scheme, script);
    await store.upsertScript(script);
    if (context.mounted) toast(context, 'Marked by ${r.model}. Check and override any mark you disagree with.');
    return true;
  } catch (e) {
    if (context.mounted) toast(context, e.toString(), error: true);
    return false;
  }
}
