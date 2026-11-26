import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'models.dart';

class AppSettings {
  String claudeModel;
  bool claudeIncludeImages;
  ThemeMode themeMode;
  DateTime? lastBackup;
  String? backupAccount;
  String teacherName;
  String schoolName;

  AppSettings({
    this.claudeModel = 'claude-opus-5-5',
    this.claudeIncludeImages = true,
    this.themeMode = ThemeMode.system,
    this.lastBackup,
    this.backupAccount,
    this.teacherName = '',
    this.schoolName = '',
  });

  Map<String, dynamic> toJson() => {
        'claudeModel': claudeModel,
        'claudeIncludeImages': claudeIncludeImages,
        'themeMode': themeMode.name,
        'lastBackup': lastBackup?.toIso8601String(),
        'backupAccount': backupAccount,
        'teacherName': teacherName,
        'schoolName': schoolName,
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) => AppSettings(
        claudeModel: j['claudeModel'] ?? 'claude-opus-5-5',
        claudeIncludeImages: j['claudeIncludeImages'] ?? true,
        themeMode: ThemeMode.values.firstWhere((m) => m.name == j['themeMode'],
            orElse: () => ThemeMode.system),
        lastBackup: DateTime.tryParse(j['lastBackup'] ?? ''),
        backupAccount: j['backupAccount'],
        teacherName: j['teacherName'] ?? '',
        schoolName: j['schoolName'] ?? '',
      );
}

/// Holds every scheme and script and saves them as one JSON file in the
/// app's private documents folder. Page images live in `pages/`.
class AppStore extends ChangeNotifier {
  static const _secure = FlutterSecureStorage();
  static const _keyName = 'claude_api_key';

  late Directory root;
  List<Scheme> schemes = [];
  List<StudentScript> scripts = [];
  AppSettings settings = AppSettings();
  bool loaded = false;
  String? _apiKey;

  File get _dataFile => File('${root.path}/scriptmark_data.json');
  Directory get pagesDir => Directory('${root.path}/pages');

  Future<void> load() async {
    final docs = await getApplicationDocumentsDirectory();
    root = Directory('${docs.path}/scriptmark');
    await pagesDir.create(recursive: true);
    if (await _dataFile.exists()) {
      try {
        importJson(jsonDecode(await _dataFile.readAsString()), notify: false);
      } catch (_) {}
    }
    try {
      _apiKey = await _secure.read(key: _keyName);
    } catch (_) {}
    loaded = true;
    notifyListeners();
  }

  Map<String, dynamic> exportJson() => {
        'version': 1,
        'schemes': schemes.map((e) => e.toJson()).toList(),
        'scripts': scripts.map((e) {
          final j = e.toJson();
          // store page paths relative so a restore on another phone works
          j['pagePaths'] = e.pagePaths.map((p) => p.split('/').last).toList();
          return j;
        }).toList(),
        'settings': settings.toJson(),
      };

  void importJson(Map<String, dynamic> j, {bool notify = true}) {
    schemes = ((j['schemes'] ?? []) as List)
        .map((e) => Scheme.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    scripts = ((j['scripts'] ?? []) as List)
        .map((e) => StudentScript.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    for (final s in scripts) {
      s.pagePaths = s.pagePaths.map((p) => '${pagesDir.path}/${p.split('/').last}').toList();
    }
    if (j['settings'] != null) {
      final keepBackup = settings;
      settings = AppSettings.fromJson(Map<String, dynamic>.from(j['settings']));
      settings.lastBackup ??= keepBackup.lastBackup;
    }
    if (notify) notifyListeners();
  }

  Future<void> save() async {
    final tmp = File('${_dataFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(exportJson()));
    await tmp.rename(_dataFile.path);
    notifyListeners();
  }

  // ---- API key (kept in Android Keystore-backed secure storage) ----
  String? get apiKey => _apiKey;
  bool get hasApiKey => (_apiKey ?? '').isNotEmpty;
  Future<void> setApiKey(String? key) async {
    _apiKey = (key ?? '').trim().isEmpty ? null : key!.trim();
    if (_apiKey == null) {
      await _secure.delete(key: _keyName);
    } else {
      await _secure.write(key: _keyName, value: _apiKey);
    }
    notifyListeners();
  }

  // ---- schemes ----
  Scheme? scheme(String id) => schemes.where((s) => s.id == id).firstOrNull;
  List<StudentScript> scriptsFor(String schemeId) =>
      scripts.where((s) => s.schemeId == schemeId).toList()
        ..sort((a, b) => a.studentName.toLowerCase().compareTo(b.studentName.toLowerCase()));

  Future<void> upsertScheme(Scheme s) async {
    final i = schemes.indexWhere((e) => e.id == s.id);
    if (i >= 0) {
      schemes[i] = s;
    } else {
      schemes.insert(0, s);
    }
    await save();
  }

  Future<void> deleteScheme(String id) async {
    for (final sc in scriptsFor(id)) {
      await _deletePages(sc);
    }
    scripts.removeWhere((s) => s.schemeId == id);
    schemes.removeWhere((s) => s.id == id);
    await save();
  }

  Future<void> upsertScript(StudentScript s) async {
    final i = scripts.indexWhere((e) => e.id == s.id);
    if (i >= 0) {
      scripts[i] = s;
    } else {
      scripts.add(s);
    }
    await save();
  }

  Future<void> deleteScript(StudentScript s) async {
    await _deletePages(s);
    scripts.removeWhere((e) => e.id == s.id);
    await save();
  }

  Future<void> _deletePages(StudentScript s) async {
    for (final p in s.pagePaths) {
      try {
        await File(p).delete();
      } catch (_) {}
    }
  }

  /// Copies a captured page into app storage and returns the new path.
  Future<String> keepPage(String sourcePath) async {
    final ext = sourcePath.contains('.') ? sourcePath.split('.').last : 'jpg';
    final dest = '${pagesDir.path}/${newId()}.$ext';
    await File(sourcePath).copy(dest);
    return dest;
  }
}
