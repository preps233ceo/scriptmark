import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'scheme_detail.dart';
import 'scheme_editor.dart';
import 'settings.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final w = MediaQuery.sizeOf(context).width;
    final cols = w >= 1200 ? 3 : (w >= 700 ? 2 : 1);
    final pad = pagePad(context);
    final marked = store.scripts.length;
    final review = store.scripts.fold<int>(0, (a, s) {
      final sc = store.scheme(s.schemeId);
      return sc == null ? a : a + (s.reviewCount(sc) > 0 ? 1 : 0);
    });

    return Scaffold(
      body: CustomScrollView(slivers: [
        SliverToBoxAdapter(
          child: Container(
            decoration: const BoxDecoration(
              gradient: AppColors.hero,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(32)),
            ),
            child: SafeArea(
              bottom: false,
              child: MaxWidth(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(pad, 12, pad, 28),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(12)),
                        child: const Icon(Icons.fact_check_rounded, color: Colors.white, size: 22),
                      ),
                      const SizedBox(width: 10),
                      const Text('ScriptMark',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 19, letterSpacing: -0.3)),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Settings',
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
                        icon: const Icon(Icons.tune_rounded, color: Colors.white),
                      ),
                    ]),
                    const SizedBox(height: 22),
                    Text(
                      _greeting(store.settings.teacherName),
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    const Text('Mark scripts in minutes',
                        style: TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.8)),
                    const SizedBox(height: 20),
                    Wrap(spacing: 10, runSpacing: 10, children: [
                      StatPill(label: 'Schemes', value: '${store.schemes.length}', icon: Icons.menu_book_rounded, onDark: true),
                      StatPill(label: 'Marked', value: '$marked', icon: Icons.task_alt_rounded, onDark: true),
                      StatPill(label: 'To check', value: '$review', icon: Icons.visibility_rounded, onDark: true),
                    ]),
                  ]),
                ),
              ),
            ),
          ),
        ),
        if (store.schemes.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(
              icon: Icons.menu_book_rounded,
              title: 'Start with a marking scheme',
              body: 'Type it in, or scan / upload the scheme you already have. Then add student scripts and they are marked against it.',
              action: FilledButton.icon(
                onPressed: () => _newScheme(context),
                icon: const Icon(Icons.add_rounded),
                label: const Text('New marking scheme'),
              ),
            ),
          )
        else ...[
          SliverToBoxAdapter(
            child: MaxWidth(
              child: Padding(
                padding: EdgeInsets.fromLTRB(pad, 24, pad, 4),
                child: SectionTitle('Your marking schemes',
                    trailing: Text('${store.schemes.length}', style: Theme.of(context).textTheme.labelLarge)),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: MaxWidth(
              child: Padding(
                padding: EdgeInsets.fromLTRB(pad, 0, pad, 110),
                child: LayoutBuilder(builder: (c, box) {
                  const gap = 14.0;
                  final itemW = (box.maxWidth - gap * (cols - 1)) / cols;
                  return Wrap(spacing: gap, runSpacing: gap, children: [
                    for (final s in store.schemes)
                      SizedBox(width: itemW, child: _SchemeCard(scheme: s)),
                  ]);
                }),
              ),
            ),
          ),
        ],
      ]),
      floatingActionButton: store.schemes.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _newScheme(context),
              icon: const Icon(Icons.add_rounded),
              label: const Text('New scheme'),
            ),
    );
  }

  String _greeting(String name) {
    final h = DateTime.now().hour;
    final part = h < 12 ? 'Good morning' : (h < 17 ? 'Good afternoon' : 'Good evening');
    return name.isEmpty ? part : '$part, $name';
  }

  void _newScheme(BuildContext context) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const SchemeEditorScreen()));
  }
}

class _SchemeCard extends StatelessWidget {
  final Scheme scheme;
  const _SchemeCard({required this.scheme});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final scripts = store.scriptsFor(scheme.id);
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final avg = scripts.isEmpty || scheme.totalMarks == 0
        ? 0.0
        : scripts.map((s) => s.total(scheme)).reduce((a, b) => a + b) / scripts.length / scheme.totalMarks;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SchemeDetailScreen(schemeId: scheme.id))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            height: 6,
            decoration: BoxDecoration(gradient: AppColors.gradient(scheme.colorIndex)),
          ),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              GradientIcon(Icons.menu_book_rounded, gradient: AppColors.gradient(scheme.colorIndex), size: 48),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(scheme.title, style: t.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 3),
                  Text(
                    [scheme.subject, scheme.className, DateFormat('d MMM').format(scheme.createdAt)]
                        .where((e) => e.isNotEmpty)
                        .join(' · '),
                    style: t.bodySmall?.copyWith(color: cs.onSurface.withValues(alpha: 0.6)),
                  ),
                  const SizedBox(height: 12),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    Tag('${scheme.questions.length} question${scheme.questions.length == 1 ? '' : 's'}', color: cs.primary),
                    Tag('${fmtMark(scheme.totalMarks)} mark${scheme.totalMarks == 1 ? '' : 's'}', color: AppColors.violet),
                    Tag('${scripts.length} script${scripts.length == 1 ? '' : 's'}', color: AppColors.success),
                  ]),
                ]),
              ),
              if (scripts.isNotEmpty) ...[
                const SizedBox(width: 8),
                Column(children: [
                  ScoreRing(value: avg, label: '${(avg * 100).round()}%', size: 52),
                  const SizedBox(height: 4),
                  Text('avg', style: t.labelSmall),
                ]),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}
