import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/core.dart';
import '../../core/settings.dart';
import '../../i18n.dart';

/// Raiz do armazenamento interno do celular.
const phoneRoot = '/storage/emulated/0';

String shQ(String s) => "'${s.replaceAll("'", "'\\''")}'"; // aspas para o shell

String joinPath(String dir, String name) => dir == '/' ? '/$name' : '$dir/$name';

String dirOf(String path) {
  final i = path.lastIndexOf('/');
  return i <= 0 ? '/' : path.substring(0, i);
}

String baseName(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? path : path.substring(i + 1);
}

/// Conexões SFTP compartilhadas (uma por servidor), reabertas se caírem.
class SftpPool {
  SftpPool._();
  static final instance = SftpPool._();
  final _core = CleiCore.instance;
  final Map<String, Future<int>> _ids = {};

  Future<int> _open(ServerConfig s) async {
    final r = await _core.sftpOpen(s.sshTarget);
    await AppSettings.instance.trustFingerprint(s, r.fingerprint);
    return r.id;
  }

  /// O acesso do servidor mudou: a próxima chamada abre uma conexão nova.
  void forget(ServerConfig s) {
    _ids.remove(s.id)?.then((id) => _core.sftpClose(id)).catchError((_) {});
  }

  static bool _isConnErr(Object e) {
    final m = e.toString().toLowerCase();
    return m.contains('sessão sftp não encontrada') ||
        m.contains('connection lost') ||
        m.contains('eof') ||
        m.contains('closed') ||
        m.contains('broken pipe') ||
        m.contains('reset by peer');
  }

  /// Roda [op] com a conexão do servidor; se ela caiu, reconecta e tenta de novo uma vez.
  Future<T> use<T>(ServerConfig s, Future<T> Function(int id) op) async {
    final f = _ids[s.id] ??= _open(s);
    int id;
    try {
      id = await f;
    } catch (e) {
      _ids.remove(s.id);
      rethrow;
    }
    try {
      return await op(id);
    } catch (e) {
      if (!_isConnErr(e)) rethrow;
      _ids.remove(s.id);
      _core.sftpClose(id).catchError((_) {});
      final nid = await (_ids[s.id] = _open(s));
      return op(nid);
    }
  }
}

/// Um sistema de arquivos navegável: o servidor (via SFTP) ou o celular.
abstract class Fs {
  String get key; // 'local' ou o id do servidor
  String get label;
  IconData get icon;
  bool get isLocal;
  Future<String> home();
  Future<List<RemoteFile>> list(String path);
  Future<void> mkdir(String path);
  Future<void> delete(RemoteFile f);
  Future<void> move(String from, String to);
  Future<void> copy(String from, String to); // dentro do mesmo Fs
  Future<Uint8List> read(String path, {int max = 12 << 20});
  Future<void> write(String path, Uint8List data);
  Future<List<int>> space(String path); // [livre, total]; vazio se não souber
  Future<RemoteFile?> stat(String path);

  static Fs? byKey(String key) {
    if (key == 'local') return LocalFs.instance;
    final s = AppSettings.instance.servers.where((x) => x.id == key);
    return s.isEmpty ? null : RemoteFs(s.first);
  }
}

class RemoteFs implements Fs {
  final ServerConfig server;
  RemoteFs(this.server);
  final _core = CleiCore.instance;
  final _pool = SftpPool.instance;

  @override
  String get key => server.id;
  @override
  String get label => server.name;
  @override
  IconData get icon => Icons.dns_rounded;
  @override
  bool get isLocal => false;

  Future<T> use<T>(Future<T> Function(int id) op) => _pool.use(server, op);

  Future<String> exec(String cmd) => use((id) => _core.sftpExec(id, cmd));

  @override
  Future<String> home() => use(_core.sftpHome);
  @override
  Future<List<RemoteFile>> list(String path) => use((id) => _core.sftpList(id, path));
  @override
  Future<void> mkdir(String path) => use((id) => _core.sftpMkdir(id, path));
  @override
  Future<void> delete(RemoteFile f) =>
      f.dir ? exec('rm -rf -- ${shQ(f.path)}') : use((id) => _core.sftpRemove(id, f.path));
  @override
  Future<void> move(String from, String to) => use((id) => _core.sftpMove(id, from, to));
  @override
  Future<void> copy(String from, String to) => exec('cp -a -- ${shQ(from)} ${shQ(to)}');
  @override
  Future<Uint8List> read(String path, {int max = 12 << 20}) => use((id) => _core.sftpReadFile(id, path, max: max));

  @override
  Future<void> write(String path, Uint8List data) async {
    final tmp = await _core.cacheFilePath(baseName(path));
    await File(tmp).writeAsBytes(data, flush: true);
    try {
      await use((id) => _core.sftpUpload(id, tmp, path, 'save:$path'));
    } finally {
      File(tmp).delete().catchError((_) => File(tmp));
    }
  }

  @override
  Future<List<int>> space(String path) async {
    try {
      final out = await exec('df -Pk -- ${shQ(path)} | tail -1');
      final cols = out.trim().split(RegExp(r'\s+'));
      if (cols.length < 4) return const [];
      return [int.parse(cols[3]) * 1024, int.parse(cols[1]) * 1024];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<RemoteFile?> stat(String path) async {
    try {
      final out = await exec("stat -L -c '%F|%s|%A|%Y' -- ${shQ(path)}");
      final p = out.trim().split('|');
      return RemoteFile(
        name: baseName(path),
        path: path,
        dir: p[0] == 'directory',
        size: int.parse(p[1]),
        mode: p[2],
        modTime: DateTime.fromMillisecondsSinceEpoch(int.parse(p[3]) * 1000),
      );
    } catch (_) {
      return null;
    }
  }
}

class LocalFs implements Fs {
  LocalFs._();
  static final instance = LocalFs._();
  final _core = CleiCore.instance;

  @override
  String get key => 'local';
  @override
  String get label => tr('Celular');
  @override
  IconData get icon => Icons.smartphone_rounded;
  @override
  bool get isLocal => true;

  @override
  Future<String> home() async => phoneRoot;

  static String _mode(FileStat st) {
    final m = st.modeString();
    return (st.type == FileSystemEntityType.directory ? 'd' : '-') + m;
  }

  static RemoteFile entry(String path, FileStat st) => RemoteFile(
        name: baseName(path),
        path: path,
        dir: st.type == FileSystemEntityType.directory,
        size: st.size,
        mode: _mode(st),
        modTime: st.modified,
      );

  @override
  Future<List<RemoteFile>> list(String path) async {
    if (!await _core.storageGranted()) throw const StoragePermissionError();
    final out = <RemoteFile>[];
    await for (final e in Directory(path).list(followLinks: false)) {
      try {
        final st = await FileStat.stat(e.path); // segue links
        out.add(entry(e.path, st));
      } catch (_) {}
    }
    return out;
  }

  @override
  Future<void> mkdir(String path) => Directory(path).create();

  @override
  Future<void> delete(RemoteFile f) async {
    if (f.dir) {
      await Directory(f.path).delete(recursive: true);
    } else {
      await File(f.path).delete();
    }
  }

  @override
  Future<void> move(String from, String to) async {
    final t = await FileSystemEntity.type(from);
    try {
      if (t == FileSystemEntityType.directory) {
        await Directory(from).rename(to);
      } else {
        await File(from).rename(to);
      }
    } on FileSystemException {
      await copy(from, to);
      await (t == FileSystemEntityType.directory ? Directory(from) : File(from) as FileSystemEntity)
          .delete(recursive: true);
    }
  }

  @override
  Future<void> copy(String from, String to) async {
    if (await FileSystemEntity.isDirectory(from)) {
      await Directory(to).create(recursive: true);
      await for (final e in Directory(from).list()) {
        await copy(e.path, joinPath(to, baseName(e.path)));
      }
    } else {
      await File(from).copy(to);
    }
  }

  @override
  Future<Uint8List> read(String path, {int max = 12 << 20}) async {
    final f = File(path);
    if (await f.length() > max) throw Exception(tr('arquivo grande demais'));
    return f.readAsBytes();
  }

  @override
  Future<void> write(String path, Uint8List data) => File(path).writeAsBytes(data, flush: true);

  @override
  Future<List<int>> space(String path) async {
    try {
      return await _core.freeSpace(path);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<RemoteFile?> stat(String path) async {
    final st = await FileStat.stat(path);
    if (st.type == FileSystemEntityType.notFound) return null;
    return entry(path, st);
  }
}

class StoragePermissionError implements Exception {
  const StoragePermissionError();
  @override
  String toString() => tr('Sem permissão para acessar os arquivos do celular.');
}

String fmtSize(int b) {
  if (b < 1024) return '$b B';
  if (b < 1 << 20) return '${(b / 1024).toStringAsFixed(1).dec} KB';
  if (b < 1 << 30) return '${(b / (1 << 20)).toStringAsFixed(1).dec} MB';
  if (b < 1 << 40) return '${(b / (1 << 30)).toStringAsFixed(1).dec} GB';
  return '${(b / (1 << 40)).toStringAsFixed(2).dec} TB';
}

String fmtDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} '
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String extOf(String name) => name.contains('.') ? name.split('.').last.toLowerCase() : '';

const imageExt = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'};
bool isImage(String name) => imageExt.contains(extOf(name));

const textExt = {
  'txt', 'md', 'log', 'csv', 'sh', 'bash', 'zsh', 'py', 'js', 'ts', 'go', 'dart', 'rs', 'c', 'h', 'cpp', 'java',
  'kt', 'yml', 'yaml', 'json', 'toml', 'ini', 'conf', 'cfg', 'env', 'xml', 'html', 'css', 'properties', 'service',
  'sql', 'lua', 'php', 'rb', 'gitignore', 'dockerignore', 'list',
};
const textNames = {'Dockerfile', 'Makefile', 'Caddyfile', '.env', '.bashrc', '.profile', '.zshrc', 'crontab', 'hosts'};
bool isText(String name) => textExt.contains(extOf(name)) || textNames.contains(name);

bool isArchive(String name) {
  final l = name.toLowerCase();
  return l.endsWith('.zip') ||
      l.endsWith('.tar') ||
      l.endsWith('.tar.gz') ||
      l.endsWith('.tgz') ||
      l.endsWith('.tar.xz') ||
      l.endsWith('.tar.bz2') ||
      l.endsWith('.tar.zst') ||
      l.endsWith('.rar') ||
      l.endsWith('.7z');
}

IconData fileIcon(RemoteFile f) {
  if (f.dir) return Icons.folder_rounded;
  return switch (extOf(f.name)) {
    'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'bmp' || 'svg' => Icons.image_rounded,
    'mp4' || 'mkv' || 'avi' || 'mov' || 'webm' => Icons.movie_rounded,
    'mp3' || 'flac' || 'wav' || 'ogg' || 'm4a' => Icons.music_note_rounded,
    'zip' || 'tar' || 'gz' || 'tgz' || 'xz' || 'bz2' || '7z' || 'rar' || 'zst' => Icons.folder_zip_rounded,
    'pdf' => Icons.picture_as_pdf_rounded,
    'sh' || 'py' || 'js' || 'ts' || 'go' || 'dart' || 'rs' || 'c' || 'cpp' || 'java' || 'kt' => Icons.code_rounded,
    'yml' || 'yaml' || 'json' || 'toml' || 'ini' || 'conf' || 'env' || 'xml' => Icons.settings_applications_rounded,
    'txt' || 'md' || 'log' || 'csv' => Icons.description_rounded,
    'apk' => Icons.android_rounded,
    _ => Icons.insert_drive_file_outlined,
  };
}

Color fileColor(RemoteFile f) {
  if (f.dir) return const Color(0xFF2B7DE9);
  return switch (fileIcon(f)) {
    Icons.image_rounded => const Color(0xFF2F9E44),
    Icons.movie_rounded => const Color(0xFFD9480F),
    Icons.music_note_rounded => const Color(0xFFAE3EC9),
    Icons.folder_zip_rounded => const Color(0xFFC2620A),
    Icons.picture_as_pdf_rounded => const Color(0xFFE03131),
    Icons.code_rounded => const Color(0xFF1C7ED6),
    Icons.settings_applications_rounded => const Color(0xFF7048E8),
    Icons.android_rounded => const Color(0xFF37B24D),
    _ => const Color(0xFF868E96),
  };
}
