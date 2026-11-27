import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../services/script_export.dart';
import '../store.dart';
import 'common.dart';

/// Lets the teacher pick which scripts to export (one, several or all) and
/// whether to include the red-ink marked copies, the original scans or both,
/// then shares a PDF (one file) or a ZIP (several).
Future<void> showExportSheet(BuildContext context, Scheme scheme, List<StudentScript> scripts, {bool single = false}) async {
  if (scripts.isEmpty) {
    toast(context, 'No scripts to export yet', error: true);
    return;
  }
  final picked = <String>{for (final s in scripts) s.id};
  var marked = true, original = false;
  final go = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      final t = Theme.of(c).textTheme;
      final n = picked.length;
      final files = n * ((marked ? 1 : 0) + (original ? 1 : 0));
      final label = files == 0
          ? 'Choose what to export'
          : files == 1
              ? 'Share PDF'
              : 'Share ZIP ($files PDFs)';
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.85),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(single ? 'Export ${scripts.single.studentName}\'s script' : 'Export scripts', style: t.titleLarge),
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: marked,
                onChanged: (v) => set(() => marked = v ?? false),
                title: const Text('Marked copy (red ink)'),
                subtitle: const Text('Ticks, underlines, AO labels, comments and total'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: original,
                onChanged: (v) => set(() => original = v ?? false),
                title: const Text('Original scans'),
                subtitle: const Text('The pages as they were scanned, with no marking'),
              ),
              if (!single) ...[
                const Divider(),
                Row(children: [
                  Expanded(child: Text('Students ($n of ${scripts.length})', style: t.titleSmall)),
                  TextButton(
                    onPressed: () => set(() => n == scripts.length ? picked.clear() : picked.addAll(scripts.map((s) => s.id))),
                    child: Text(n == scripts.length ? 'Select none' : 'Select all'),
                  ),
                ]),
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final s in scripts)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: picked.contains(s.id),
                        onChanged: (v) => set(() => v == true ? picked.add(s.id) : picked.remove(s.id)),
                        title: Text(s.studentName.isEmpty ? 'Unnamed student' : s.studentName),
                        subtitle: Text('${s.pagePaths.isEmpty ? 'Typed' : '${s.pagePaths.length} page${s.pagePaths.length == 1 ? '' : 's'}'} · ${fmtMark(s.total(scheme))}/${fmtMark(scheme.totalMarks)}'),
                      ),
                  ]),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: files == 0 ? null : () => Navigator.pop(c, true),
                icon: Icon(files > 1 ? Icons.folder_zip_rounded : Icons.ios_share_rounded),
                label: Text(label),
              ),
            ]),
          ),
        ),
      );
    }),
  );
  if (go != true || !context.mounted) return;
  final chosen = scripts.where((s) => picked.contains(s.id)).toList();
  final teacher = context.read<AppStore>().settings.teacherName;
  try {
    await runWithProgress(context, 'Preparing…', (st) => ScriptExport.share(scheme, chosen,
        marked: marked, original: original, teacher: teacher, onStatus: (m) => st.value = m));
  } catch (e) {
    if (context.mounted) toast(context, 'Export failed: $e', error: true);
  }
}
