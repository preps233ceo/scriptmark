import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';

/// Centers content and caps its width so tablets get a comfortable layout.
class MaxWidth extends StatelessWidget {
  final double width;
  final Widget child;
  const MaxWidth({super.key, this.width = 1100, required this.child});
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: child),
      );
}

bool isWide(BuildContext c) => MediaQuery.sizeOf(c).width >= 840;
double pagePad(BuildContext c) => MediaQuery.sizeOf(c).width >= 600 ? 28 : 16;

class GradientIcon extends StatelessWidget {
  final IconData icon;
  final Gradient gradient;
  final double size;
  const GradientIcon(this.icon, {super.key, required this.gradient, this.size = 48});
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(gradient: gradient, borderRadius: BorderRadius.circular(size * 0.32)),
        child: Icon(icon, color: Colors.white, size: size * 0.5),
      );
}

class StatPill extends StatelessWidget {
  final String label;
  final String value;
  final IconData? icon;
  final bool onDark;
  const StatPill({super.key, required this.label, required this.value, this.icon, this.onDark = false});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = onDark ? Colors.white : cs.onSurface;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: onDark ? Colors.white.withValues(alpha: 0.13) : cs.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: onDark ? Border.all(color: Colors.white.withValues(alpha: 0.16)) : null,
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[
          Icon(icon, size: 18, color: fg.withValues(alpha: 0.85)),
          const SizedBox(width: 10),
        ],
        Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(value, style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: 17)),
          Text(label, style: TextStyle(color: fg.withValues(alpha: 0.7), fontSize: 11.5, fontWeight: FontWeight.w600)),
        ]),
      ]),
    );
  }
}

class ScoreRing extends StatelessWidget {
  final double value; // 0..1
  final String label;
  final double size;
  final Color? color;
  const ScoreRing({super.key, required this.value, required this.label, this.size = 56, this.color});
  @override
  Widget build(BuildContext context) {
    final c = color ?? scoreColor(value);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(alignment: Alignment.center, children: [
        SizedBox.expand(
          child: CircularProgressIndicator(
            value: value.clamp(0, 1),
            strokeWidth: size * 0.1,
            strokeCap: StrokeCap.round,
            backgroundColor: c.withValues(alpha: 0.15),
            valueColor: AlwaysStoppedAnimation(c),
          ),
        ),
        Text(label, style: TextStyle(fontWeight: FontWeight.w800, fontSize: size * 0.24)),
      ]),
    );
  }
}

Color scoreColor(double v) {
  if (v >= 0.7) return AppColors.success;
  if (v >= 0.5) return AppColors.indigo;
  if (v >= 0.4) return AppColors.warning;
  return AppColors.danger;
}

class Tag extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  const Tag(this.text, {super.key, required this.color, this.icon});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 4)],
          Text(text, style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700)),
        ]),
      );
}

Tag methodTag(MarkMethod m, bool overridden) {
  if (overridden) return const Tag('Teacher', color: AppColors.violet, icon: Icons.edit_rounded);
  return switch (m) {
    MarkMethod.rule => const Tag('Rules', color: AppColors.indigo, icon: Icons.rule_rounded),
    MarkMethod.claude => const Tag('Claude', color: Color(0xFFD97757), icon: Icons.auto_awesome_rounded),
    MarkMethod.teacher => const Tag('Teacher', color: AppColors.violet, icon: Icons.edit_rounded),
    MarkMethod.none => const Tag('To mark', color: AppColors.warning, icon: Icons.hourglass_empty_rounded),
  };
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final Widget? action;
  const EmptyState({super.key, required this.icon, required this.title, required this.body, this.action});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            GradientIcon(icon, gradient: AppColors.hero, size: 76),
            const SizedBox(height: 20),
            Text(title, style: t.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(body,
                style: t.bodyMedium?.copyWith(color: t.bodyMedium?.color?.withValues(alpha: 0.7), height: 1.45),
                textAlign: TextAlign.center),
            if (action != null) ...[const SizedBox(height: 22), action!],
          ]),
        ),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionTitle(this.text, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 10),
        child: Row(children: [
          Expanded(child: Text(text, style: Theme.of(context).textTheme.titleMedium)),
          if (trailing != null) trailing!,
        ]),
      );
}

/// A big tappable option row used in pickers.
class OptionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Gradient gradient;
  final VoidCallback onTap;
  const OptionTile({super.key, required this.icon, required this.title, required this.subtitle, required this.gradient, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            GradientIcon(icon, gradient: gradient, size: 46),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: t.titleSmall),
                const SizedBox(height: 2),
                Text(subtitle, style: t.bodySmall?.copyWith(color: t.bodySmall?.color?.withValues(alpha: 0.7))),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded),
          ]),
        ),
      ),
    );
  }
}

Future<T> runWithProgress<T>(BuildContext context, String message, Future<T> Function(ValueNotifier<String> status) task) async {
  final status = ValueNotifier(message);
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: Dialog(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Row(children: [
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(width: 20),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: status,
                builder: (_, v, __) => Text(v, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
          ]),
        ),
      ),
    ),
  );
  try {
    return await task(status);
  } finally {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }
}

void toast(BuildContext context, String msg, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? AppColors.danger : null,
      duration: Duration(seconds: error ? 6 : 3),
    ));
}

Future<bool> confirm(BuildContext context, String title, String body, {String ok = 'Delete', bool danger = true}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: AppColors.danger, minimumSize: const Size(0, 42)) : FilledButton.styleFrom(minimumSize: const Size(0, 42)),
          onPressed: () => Navigator.pop(c, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return r ?? false;
}

Future<String?> promptText(BuildContext context, String title, {String initial = '', String hint = '', String ok = 'Save'}) {
  final ctl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctl,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(c, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 42)),
          onPressed: () => Navigator.pop(c, ctl.text.trim()),
          child: Text(ok),
        ),
      ],
    ),
  );
}
