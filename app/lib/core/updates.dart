import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../screens/files/fs.dart';
import '../version.dart';
import 'core.dart';
import 'settings.dart';

/// Uma versão publicada (latest.json na pasta de atualizações do servidor).
class AppRelease {
  final String version, file, sha256;
  final List<String> notes;
  AppRelease(this.version, this.file, this.sha256, this.notes);

  factory AppRelease.fromJson(Map m) => AppRelease(
        '${m['version']}',
        '${m['file']}',
        '${m['sha256'] ?? ''}'.toLowerCase(),
        switch (m['notes']) {
          final List l => [for (final n in l) '$n'],
          final String t when t.isNotEmpty => [t],
          _ => const [],
        },
      );
}

/// Compara versões "0.01.17" (por partes numéricas).
int compareVersions(String a, String b) {
  List<int> p(String v) => v.split(RegExp(r'[^0-9]+')).where((x) => x.isNotEmpty).map(int.parse).toList();
  final x = p(a), y = p(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// Atualização do app pelo servidor (SFTP): confere, baixa, valida e instala.
class Updates extends ChangeNotifier {
  Updates._() {
    CleiCore.instance.events.listen((e) {
      if (e['type'] != 'progress' || e['transfer'] != _transfer) return;
      final total = (e['total'] as num).toInt();
      progress = total > 0 ? (e['done'] as num).toInt() / total : null;
      notifyListeners();
    });
  }
  static final instance = Updates._();
  static const _transfer = 'app-update';
  static const _interval = Duration(hours: 3);

  AppRelease? available;
  String? error;
  bool checking = false, downloading = false;
  double? progress;
  DateTime? _lastCheck;
  bool _dismissed = false; // aviso do painel fechado nesta sessão
  bool get dismissed => _dismissed;
  set dismissed(bool v) {
    _dismissed = v;
    notifyListeners();
  }

  final _s = AppSettings.instance;

  ServerConfig? get server {
    for (final s in _s.servers) {
      if (s.id == _s.updateServerId) return s;
    }
    return _s.servers.isEmpty ? null : _s.servers.first;
  }

  Future<String> _dir(RemoteFs fs) async {
    final d = _s.updateDir.trim().isEmpty ? 'clei-server-mobile' : _s.updateDir.trim();
    if (d.startsWith('/')) return d;
    return '${await fs.home()}/$d';
  }

  /// Confere o latest.json. Devolve a versão nova, ou null se já está atualizado.
  Future<AppRelease?> check({bool force = false}) async {
    if (!force) {
      if (!_s.updateCheck) return available;
      if (_lastCheck != null && DateTime.now().difference(_lastCheck!) < _interval) return available;
    }
    final srv = server;
    if (srv == null || checking) return available;
    checking = true;
    error = null;
    notifyListeners();
    try {
      final fs = RemoteFs(srv);
      final dir = await _dir(fs);
      final raw = await fs.exec('cat ${shQ('$dir/latest.json')}');
      final r = AppRelease.fromJson(jsonDecode(raw) as Map);
      _lastCheck = DateTime.now();
      available = compareVersions(r.version, appVersion) > 0 ? r : null;
      if (available != null && force) _dismissed = false;
    } catch (e) {
      final m = '$e';
      error = m.contains('No such file') ? 'Nenhuma versão publicada em ~/${_s.updateDir}' : friendlyError(e);
      if (force) rethrow;
    } finally {
      checking = false;
      notifyListeners();
    }
    return available;
  }

  String? _readyFile, _readyVersion; // APK já baixado e conferido

  /// Baixa, confere e instala [r]. Lança erro com mensagem amigável se algo não bater.
  /// Devolve false se foi preciso pedir a permissão de instalar (toque de novo depois).
  Future<bool> install(AppRelease r) async {
    final core = CleiCore.instance;
    if (_readyVersion != r.version || _readyFile == null || !File(_readyFile!).existsSync()) {
      _readyFile = null;
      _readyVersion = null;
      final srv = server!;
      downloading = true;
      progress = null;
      notifyListeners();
      final tmp = '${await core.tempPath()}.apk';
      try {
        final fs = RemoteFs(srv);
        final remote = '${await _dir(fs)}/${r.file}';
        await SftpPool.instance.use(srv, (id) => core.sftpDownload(id, remote, tmp, _transfer));
        if (r.sha256.isNotEmpty) {
          final h = await core.updateSha256(tmp);
          if (h != r.sha256) throw StateError('O arquivo baixado está diferente do publicado (sha256 não bate).');
        }
        final info = await core.updateInspect(tmp);
        if (info['sameSigner'] != true) {
          throw StateError('Este APK não foi assinado com a chave do Clei Server. Instalação recusada.');
        }
        if ((info['versionCode'] as num) <= (info['currentCode'] as num)) {
          throw StateError('O APK (${info['versionName']}) não é mais novo que o instalado.');
        }
        _readyFile = tmp;
        _readyVersion = r.version;
      } catch (_) {
        File(tmp).delete().catchError((_) => File(tmp));
        rethrow;
      } finally {
        downloading = false;
        progress = null;
        notifyListeners();
      }
    }
    if (!await core.updateCanInstall()) {
      await core.updateOpenSettings();
      return false;
    }
    await core.updateInstall(_readyFile!);
    return true;
  }
}
