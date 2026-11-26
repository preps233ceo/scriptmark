import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../marking/red_ink.dart';
import '../models.dart';
import '../services/ocr.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// The script as the student gets it back: red-ink ticks, crosses, marks and
/// comments on their own pages. The teacher can move marks and edit comments.
class MarkedCopyScreen extends StatefulWidget {
  final String scriptId;
  const MarkedCopyScreen({super.key, required this.scriptId});
  @override
  State<MarkedCopyScreen> createState() => _MarkedCopyScreenState();
}

class _MarkedCopyScreenState extends State<MarkedCopyScreen> {
  bool _adjust = false;
  String? _selected;
  int _page = 0;
  bool _preparing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureLayout());
  }

  /// Scripts added before this feature have no text positions yet: read them once.
  Future<void> _ensureLayout() async {
    final store = context.read<AppStore>();
    final sc = store.scripts.where((s) => s.id == widget.scriptId).firstOrNull;
    if (sc == null || sc.pagePaths.isEmpty || sc.pageSizes.length == sc.pagePaths.length) return;
    setState(() => _preparing = true);
    try {
      final r = await OcrService.readPages(sc.pagePaths);
      sc.layout = r.lines;
      sc.pageSizes = r.sizes;
      await store.save();
    } catch (e) {
      if (mounted) toast(context, 'Could not locate answers on the pages: $e', error: true);
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final sc = store.scripts.where((s) => s.id == widget.scriptId).firstOrNull;
    if (sc == null) return const Scaffold(body: SizedBox());
    final scheme = store.scheme(sc.schemeId)!;
    final teacher = store.settings.teacherName;
    final m = RedInk.build(scheme, sc, teacher: teacher);

    return Scaffold(
      backgroundColor: const Color(0xFF2A2C38),
      appBar: AppBar(
        backgroundColor: const Color(0xFF2A2C38),
        foregroundColor: Colors.white,
        titleTextStyle: const TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white),
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(sc.studentName),
          Text(m.pages.length > 1 ? 'Marked copy · page ${_page + 1} of ${m.pages.length}' : 'Marked copy',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white70)),
        ]),
        actions: [
          IconButton(
            tooltip: 'Share as PDF',
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: _preparing
                ? null
                : () => runWithProgress(context, 'Preparing marked copy…', (_) => MarkedPdf.share(scheme, [sc], teacher: teacher)),
          ),
        ],
      ),
      body: _preparing
          ? const Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                CircularProgressIndicator(color: Colors.white),
                SizedBox(height: 16),
                Text('Finding the answers on each page…', style: TextStyle(color: Colors.white70)),
              ]),
            )
          : PageView.builder(
              physics: _adjust ? const NeverScrollableScrollPhysics() : null,
              onPageChanged: (i) => setState(() => _page = i),
              itemCount: m.pages.length,
              itemBuilder: (c, i) => _pageView(m, i, sc, scheme, teacher),
            ),
      bottomNavigationBar: SafeArea(
        child: Container(
          color: const Color(0xFF2A2C38),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(children: [
            Expanded(
              child: Text(
                _adjust ? 'Drag marks to move them. Tap one to edit its comment.' : 'Pinch to zoom. Turn on Adjust to move marks.',
                style: const TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 10),
            FilterChip(
              selected: _adjust,
              onSelected: (v) => setState(() {
                _adjust = v;
                _selected = null;
              }),
              avatar: Icon(Icons.open_with_rounded, size: 18, color: _adjust ? Colors.white : AppColors.indigo),
              label: const Text('Adjust'),
              selectedColor: AppColors.indigo,
              checkmarkColor: Colors.white,
              showCheckmark: false,
              labelStyle: TextStyle(color: _adjust ? Colors.white : null, fontWeight: FontWeight.w700),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _pageView(MarkedScript m, int i, StudentScript sc, Scheme scheme, String teacher) {
    final spec = m.pages[i];
    return LayoutBuilder(builder: (c, box) {
      final avail = Size(box.maxWidth - 24, box.maxHeight - 24);
      final s = (avail.width / spec.width).clamp(0.0, avail.height / spec.height);
      final w = spec.width * s, h = spec.height * s;
      final page = SizedBox(
        width: w,
        height: h,
        child: Stack(children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Colors.black38, blurRadius: 18, offset: Offset(0, 6))]),
              child: spec.imagePath != null && File(spec.imagePath!).existsSync()
                  ? Image.file(File(spec.imagePath!), fit: BoxFit.fill, cacheWidth: (w * MediaQuery.devicePixelRatioOf(c) * 1.6).round())
                  : null,
            ),
          ),
          Positioned.fill(child: CustomPaint(painter: RedInkLayer(m, i, teacher: teacher, selected: _adjust ? _selected : null))),
          if (_adjust)
            for (final q in m.marks.where((q) => q.page == i))
              Positioned(
                left: q.hitRect.left * s,
                top: q.hitRect.top * s,
                width: q.hitRect.width * s,
                height: q.hitRect.height * s,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _edit(sc, scheme, q.qid),
                  onPanStart: (_) => setState(() => _selected = q.qid),
                  onPanUpdate: (d) {
                    final r = sc.resultFor(q.qid);
                    setState(() {
                      r.annotDx += d.delta.dx / s / spec.width;
                      r.annotDy += d.delta.dy / s / spec.width;
                    });
                  },
                  onPanEnd: (_) => context.read<AppStore>().save(),
                ),
              ),
        ]),
      );
      return Center(
        child: InteractiveViewer(
          panEnabled: !_adjust,
          scaleEnabled: !_adjust,
          maxScale: 5,
          child: page,
        ),
      );
    });
  }

  Future<void> _edit(StudentScript sc, Scheme scheme, String qid) async {
    setState(() => _selected = qid);
    final q = scheme.questions.firstWhere((e) => e.id == qid);
    final r = sc.resultFor(qid);
    final ctl = TextEditingController(text: r.comment ?? RedInk.autoComment(q, r) ?? '');
    var hide = r.hideComment;
    final res = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(c).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Question ${q.number}  ·  ${fmtMark(r.score)}/${fmtMark(q.marks)}', style: Theme.of(c).textTheme.titleLarge),
            const SizedBox(height: 14),
            TextField(
              controller: ctl,
              autofocus: true,
              maxLength: 60,
              style: const TextStyle(fontFamily: 'Caveat', fontSize: 24, color: inkRed, fontWeight: FontWeight.w600),
              decoration: const InputDecoration(labelText: 'Red-ink comment'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: !hide,
              onChanged: (v) => set(() => hide = !v),
              title: const Text('Show comment'),
            ),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(c, 'reset'), child: const Text('Reset'))),
              const SizedBox(width: 10),
              Expanded(child: FilledButton(onPressed: () => Navigator.pop(c, 'save'), child: const Text('Done'))),
            ]),
          ]),
        ),
      ),
    );
    if (res == 'save') {
      final auto = RedInk.autoComment(q, r) ?? '';
      r.comment = ctl.text.trim() == auto ? null : ctl.text.trim();
      r.hideComment = hide;
    } else if (res == 'reset') {
      r.comment = null;
      r.hideComment = false;
      r.annotDx = 0;
      r.annotDy = 0;
    }
    if (!mounted) return;
    await context.read<AppStore>().save();
    setState(() {});
  }
}

class MarkedPdf {
  static Future<File> build(Scheme scheme, List<StudentScript> scripts, {String teacher = '', void Function(String)? onStatus}) async {
    final doc = pw.Document();
    for (final sc in scripts) {
      onStatus?.call('Marking ${sc.studentName}…');
      if (sc.pagePaths.isNotEmpty && sc.pageSizes.length != sc.pagePaths.length) {
        final r = await OcrService.readPages(sc.pagePaths);
        sc.layout = r.lines;
        sc.pageSizes = r.sizes;
      }
      final m = RedInk.build(scheme, sc, teacher: teacher);
      for (var i = 0; i < m.pages.length; i++) {
        final spec = m.pages[i];
        ui.Image? bg;
        if (spec.imagePath != null && File(spec.imagePath!).existsSync()) {
          final bytes = await File(spec.imagePath!).readAsBytes();
          final target = spec.width > spec.height ? 2000 : (2000 * spec.width / spec.height).round();
          final codec = await ui.instantiateImageCodec(bytes, targetWidth: target.clamp(1, spec.width.round()));
          bg = (await codec.getNextFrame()).image;
        }
        final img = await RedInkPainter.renderPage(m, i, background: bg, teacher: teacher);
        final png = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
        img.dispose();
        bg?.dispose();
        final pageW = PdfPageFormat.a4.width;
        doc.addPage(pw.Page(
          pageFormat: PdfPageFormat(pageW, pageW * spec.height / spec.width),
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(pw.MemoryImage(png), fit: pw.BoxFit.fill),
        ));
      }
    }
    final dir = await getTemporaryDirectory();
    final name = scripts.length == 1
        ? '${scripts.first.studentName}_${scheme.title}_marked'
        : '${scheme.title}_marked_scripts';
    final f = File('${dir.path}/${name.replaceAll(RegExp(r'[^A-Za-z0-9_\- ]'), '').replaceAll(' ', '_')}.pdf');
    await f.writeAsBytes(await doc.save());
    return f;
  }

  static Future<void> share(Scheme scheme, List<StudentScript> scripts, {String teacher = '', void Function(String)? onStatus}) async {
    final f = await build(scheme, scripts, teacher: teacher, onStatus: onStatus);
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'application/pdf')], subject: '${scheme.title} marked scripts'));
  }
}
