import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../services/claude.dart';
import '../services/drive_backup.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final AppStore store = context.read<AppStore>();
  late final _teacher = TextEditingController(text: store.settings.teacherName);
  late final _school = TextEditingController(text: store.settings.schoolName);
  final _key = TextEditingController();
  bool _showKey = false;
  bool _busy = false;

  Future<void> _drive(Future<void> Function() op) async {
    setState(() => _busy = true);
    try {
      await op();
    } catch (e) {
      if (mounted) toast(context, DriveBackup.explain(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppStore>();
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final pad = pagePad(context);
    final last = s.settings.lastBackup;

    Widget section(String title, IconData icon, Gradient g, List<Widget> children, {String? subtitle}) => Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  GradientIcon(icon, gradient: g, size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, style: t.titleMedium),
                      if (subtitle != null) Text(subtitle, style: t.bodySmall),
                    ]),
                  ),
                ]),
                const SizedBox(height: 16),
                ...children,
              ]),
            ),
          ),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: MaxWidth(
        width: 760,
        child: ListView(
          padding: EdgeInsets.fromLTRB(pad, 8, pad, 40),
          children: [
            section('Profile', Icons.person_rounded, AppColors.gradient(1), [
              TextField(
                controller: _teacher,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Your name'),
                onChanged: (v) {
                  s.settings.teacherName = v.trim();
                  s.save();
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _school,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'School (shown on PDF reports)'),
                onChanged: (v) {
                  s.settings.schoolName = v.trim();
                  s.save();
                },
              ),
              const SizedBox(height: 16),
              SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(value: ThemeMode.system, label: Text('Auto'), icon: Icon(Icons.brightness_auto_rounded)),
                  ButtonSegment(value: ThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode_rounded)),
                  ButtonSegment(value: ThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode_rounded)),
                ],
                selected: {s.settings.themeMode},
                onSelectionChanged: (v) {
                  s.settings.themeMode = v.first;
                  s.save();
                },
              ),
            ]),
            section(
              'Claude marking (optional)',
              Icons.auto_awesome_rounded,
              const LinearGradient(colors: [Color(0xFFD97757), Color(0xFFE9A36B)]),
              subtitle: 'Reads handwriting and marks open answers. Rule marking works without it.',
              [
                if (s.hasApiKey)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AppColors.success.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(14)),
                    child: Row(children: [
                      const Icon(Icons.lock_rounded, color: AppColors.success),
                      const SizedBox(width: 10),
                      Expanded(child: Text('API key saved securely on this phone (…${s.apiKey!.substring(s.apiKey!.length - 4)})')),
                      TextButton(
                        onPressed: () async {
                          await s.setApiKey(null);
                          if (context.mounted) toast(context, 'API key removed');
                        },
                        child: const Text('Remove'),
                      ),
                    ]),
                  )
                else ...[
                  TextField(
                    controller: _key,
                    obscureText: !_showKey,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: 'Claude API key',
                      hintText: 'sk-ant-…',
                      suffixIcon: IconButton(
                        onPressed: () => setState(() => _showKey = !_showKey),
                        icon: Icon(_showKey ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            final k = _key.text.trim();
                            if (k.isEmpty) return;
                            setState(() => _busy = true);
                            final err = await ClaudeService.testKey(k);
                            if (!context.mounted) return;
                            setState(() => _busy = false);
                            if (err != null) {
                              toast(context, err, error: true);
                              return;
                            }
                            await s.setApiKey(k);
                            _key.clear();
                            if (context.mounted) toast(context, 'Key checked and saved');
                          },
                    icon: const Icon(Icons.verified_rounded),
                    label: const Text('Check and save key'),
                  ),
                  const SizedBox(height: 6),
                  Text('Create a key at console.anthropic.com. It is stored in Android\'s encrypted keystore and only sent to Anthropic.',
                      style: t.bodySmall),
                ],
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  initialValue: claudeModels.any((m) => m.id == s.settings.claudeModel) ? s.settings.claudeModel : claudeModels.first.id,
                  decoration: const InputDecoration(labelText: 'Model'),
                  items: [
                    for (final m in claudeModels)
                      DropdownMenuItem(value: m.id, child: Text('${m.name}  ·  ${m.note}')),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    s.settings.claudeModel = v;
                    s.save();
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: s.settings.claudeIncludeImages,
                  onChanged: (v) {
                    s.settings.claudeIncludeImages = v;
                    s.save();
                  },
                  title: const Text('Send page images'),
                  subtitle: const Text('Best for handwriting. Off sends only the text read on the phone (cheaper).'),
                ),
              ],
            ),
            section('Google Drive backup', Icons.cloud_upload_rounded, AppColors.gradient(2),
                subtitle: 'Schemes, scripts and page images, saved to a private app folder in your Drive', [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(14)),
                child: Row(children: [
                  Icon(last == null ? Icons.cloud_off_rounded : Icons.cloud_done_rounded, color: last == null ? cs.onSurface : AppColors.success),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(last == null
                        ? 'Not backed up yet'
                        : 'Last backup ${DateFormat('d MMM yyyy, h:mm a').format(last)}'),
                  ),
                ]),
              ),
              const SizedBox(height: 12),
              if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator()),
              Row(children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _drive(() async {
                              await DriveBackup.backup(s);
                              if (context.mounted) toast(context, 'Backed up to Google Drive');
                            }),
                    icon: const Icon(Icons.backup_rounded),
                    label: const Text('Back up now'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            if (!await confirm(context, 'Restore from Drive?',
                                'This replaces the schemes and scripts on this phone with your last Drive backup.',
                                ok: 'Restore', danger: false)) {
                              return;
                            }
                            await _drive(() async {
                              final ok = await DriveBackup.restore(s);
                              if (context.mounted) toast(context, ok ? 'Restored from Google Drive' : 'No backup found in this Google account', error: !ok);
                            });
                          },
                    icon: const Icon(Icons.restore_rounded),
                    label: const Text('Restore'),
                  ),
                ),
              ]),
              const SizedBox(height: 4),
              Row(children: [
                TextButton.icon(onPressed: () => _setupHelp(context), icon: const Icon(Icons.help_outline_rounded), label: const Text('Setup help')),
                const Spacer(),
                TextButton(
                  onPressed: _busy ? null : () => _drive(() async {
                    await DriveBackup.signOut();
                    if (context.mounted) toast(context, 'Signed out of Google');
                  }),
                  child: const Text('Sign out'),
                ),
              ]),
            ]),
            section('How marking works', Icons.rule_rounded, AppColors.gradient(0), [
              Text(
                '• Rule marking (no AI, works offline): multiple choice letters, True/False, exact answers with accepted '
                'alternatives, numbers within a tolerance, and keyword points that each earn marks. Small spelling or scan '
                'slips can be forgiven.\n'
                '• Scanned pages are read on the phone by Google ML Kit text recognition. Printed and neat handwriting '
                'read well; messy handwriting may not, so every answer can be edited.\n'
                '• Essays and open answers are marked by you, or by Claude if you add a key.\n'
                '• Low-confidence marks are flagged "Check". You can override any mark.',
                style: t.bodyMedium?.copyWith(height: 1.5),
              ),
            ]),
            Center(child: Text('ScriptMark 1.0', style: t.bodySmall)),
          ],
        ),
      ),
    );
  }

  void _setupHelp(BuildContext context) {
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Google Drive setup'),
        content: const SingleChildScrollView(
          child: SelectableText(
            'Google only lets registered apps use Drive. One-time setup in Google Cloud Console:\n\n'
            '1. Create (or pick) a project and enable the "Google Drive API".\n'
            '2. Configure the OAuth consent screen (External, add yourself as a test user).\n'
            '3. Create an OAuth client ID of type Android:\n'
            '   Package name: com.preps233.scriptmark\n'
            '   SHA-1: 31:59:36:3C:6B:DE:74:89:A0:BE:7C:F5:0E:46:02:29:04:0C:94:25\n\n'
            'No app update is needed. After that, "Back up now" asks you to pick a Google account.',
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ),
    );
  }
}
