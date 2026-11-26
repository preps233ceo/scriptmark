import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;

import '../store.dart';

class BackupInfo {
  final DateTime? modified;
  final int? size;
  BackupInfo(this.modified, this.size);
}

/// Backs up all schemes, scripts and page images as one zip in the app's
/// private Google Drive folder (appDataFolder). Only this app can see it.
class DriveBackup {
  static const _scopes = [drive.DriveApi.driveAppdataScope];
  static const _fileName = 'scriptmark_backup.zip';
  static bool _initialized = false;

  static Future<void> _init() async {
    if (_initialized) return;
    await GoogleSignIn.instance.initialize();
    _initialized = true;
  }

  static Future<drive.DriveApi> _api({bool interactive = true}) async {
    await _init();
    final client = GoogleSignIn.instance.authorizationClient;
    var authz = await client.authorizationForScopes(_scopes);
    if (authz == null && interactive) {
      authz = await client.authorizeScopes(_scopes);
    }
    if (authz == null) throw Exception('Not signed in to Google Drive');
    return drive.DriveApi(authz.authClient(scopes: _scopes));
  }

  static String explain(Object e) {
    final s = e.toString();
    if (e is GoogleSignInException) {
      if (e.code == GoogleSignInExceptionCode.canceled) return 'Google sign-in was cancelled.';
      return 'Google sign-in is not set up for this build yet (${e.code.name}). '
          'Register the app\'s package name and SHA-1 in Google Cloud and enable the Drive API. '
          'See Settings → Google Drive → Setup help.';
    }
    if (s.contains('ApiException: 10') || s.contains('DEVELOPER_ERROR')) {
      return 'Google rejected this app (developer error). The package name / SHA-1 OAuth client '
          'has not been registered in Google Cloud yet. See Setup help.';
    }
    if (s.contains('SocketException') || s.contains('Failed host lookup')) {
      return 'No internet connection.';
    }
    return s.replaceFirst('Exception: ', '');
  }

  static Future<drive.File?> _find(drive.DriveApi api) async {
    final list = await api.files.list(
      spaces: 'appDataFolder',
      q: "name = '$_fileName' and trashed = false",
      $fields: 'files(id,name,modifiedTime,size)',
      orderBy: 'modifiedTime desc',
    );
    return (list.files ?? []).firstOrNull;
  }

  static Future<BackupInfo?> latest() async {
    final api = await _api();
    final f = await _find(api);
    if (f == null) return null;
    return BackupInfo(f.modifiedTime, int.tryParse(f.size ?? ''));
  }

  static Future<DateTime> backup(AppStore store) async {
    final api = await _api();
    final archive = Archive();
    final data = utf8.encode(jsonEncode(store.exportJson()));
    archive.addFile(ArchiveFile('data.json', data.length, data));
    for (final s in store.scripts) {
      for (final p in s.pagePaths) {
        final f = File(p);
        if (await f.exists()) {
          final bytes = await f.readAsBytes();
          archive.addFile(ArchiveFile('pages/${p.split('/').last}', bytes.length, bytes));
        }
      }
    }
    final zip = Uint8List.fromList(ZipEncoder().encode(archive));
    final media = drive.Media(Stream.value(zip), zip.length, contentType: 'application/zip');
    final existing = await _find(api);
    if (existing?.id != null) {
      await api.files.update(drive.File()..name = _fileName, existing!.id!, uploadMedia: media);
    } else {
      await api.files.create(
        drive.File()
          ..name = _fileName
          ..parents = ['appDataFolder'],
        uploadMedia: media,
      );
    }
    final now = DateTime.now();
    store.settings.lastBackup = now;
    await store.save();
    return now;
  }

  /// Replaces local data with the Drive backup. Returns false if none exists.
  static Future<bool> restore(AppStore store) async {
    final api = await _api();
    final f = await _find(api);
    if (f?.id == null) return false;
    final media = await api.files.get(f!.id!, downloadOptions: drive.DownloadOptions.fullMedia) as drive.Media;
    final bytes = <int>[];
    await for (final chunk in media.stream) {
      bytes.addAll(chunk);
    }
    final archive = ZipDecoder().decodeBytes(bytes);
    Map<String, dynamic>? data;
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final content = file.readBytes();
      if (content == null) continue;
      if (file.name == 'data.json') {
        data = jsonDecode(utf8.decode(content));
      } else if (file.name.startsWith('pages/')) {
        final out = File('${store.pagesDir.path}/${file.name.split('/').last}');
        await out.writeAsBytes(content);
      }
    }
    if (data == null) throw Exception('The backup file is damaged.');
    store.importJson(data);
    await store.save();
    return true;
  }

  static Future<void> signOut() async {
    await _init();
    try {
      await GoogleSignIn.instance.disconnect();
    } catch (_) {
      await GoogleSignIn.instance.signOut();
    }
  }
}
