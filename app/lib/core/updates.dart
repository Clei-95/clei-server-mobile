import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../screens/files/fs.dart';
import '../version.dart';
import 'core.dart';
import 'settings.dart';
import '../i18n.dart';

/// Repositório público com as releases do app.
const githubRepo = 'Clei-95/clei-server-mobile';

/// Uma versão publicada (latest.json no GitHub ou na pasta do servidor).
class AppRelease {
  final String version, file, sha256;
  final int size;
  final List<String> notes;
  final String source; // 'github' | 'server'
  AppRelease(this.version, this.file, this.sha256, this.size, this.notes, this.source);

  factory AppRelease.fromJson(Map m, String source) => AppRelease(
        '${m['version']}',
        '${m['file']}',
        '${m['sha256'] ?? ''}'.toLowerCase(),
        (m['size'] as num?)?.toInt() ?? 0,
        switch (m['notes']) {
          final List l => [for (final n in l) '$n'],
          final String t when t.isNotEmpty => [t],
          _ => const [],
        },
        source,
      );

  String get sourceLabel => source == 'github' ? 'GitHub' : tr('servidor');
  String get githubUrl => 'https://github.com/$githubRepo/releases/download/v$version/${Uri.encodeComponent(file)}';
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

/// Atualização do app: confere o GitHub e/ou o servidor, baixa, valida e instala.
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
  static const _latestUrl = 'https://github.com/$githubRepo/releases/latest/download/latest.json';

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

  bool get _useGithub => _s.updateSource != 'server';
  bool get _useServer => _s.updateSource != 'github';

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

  Future<AppRelease> _fromGithub() async {
    final body = utf8.decode(await _httpGet(_latestUrl, maxBytes: 1 << 20));
    return AppRelease.fromJson(jsonDecode(body) as Map, 'github');
  }

  Future<AppRelease> _fromServer() async {
    final srv = server;
    if (srv == null) throw StateError(tr('Nenhum servidor configurado'));
    final fs = RemoteFs(srv);
    final dir = await _dir(fs);
    try {
      return AppRelease.fromJson(jsonDecode(await fs.exec('cat ${shQ('$dir/latest.json')}')) as Map, 'server');
    } catch (e) {
      if ('$e'.contains('No such file')) throw StateError(tr('Nenhuma versão publicada em ~/{0}', [_s.updateDir]));
      rethrow;
    }
  }

  /// Confere as fontes escolhidas. Devolve a versão nova, ou null se já está atualizado.
  Future<AppRelease?> check({bool force = false}) async {
    if (!force) {
      if (!_s.updateCheck) return available;
      if (_lastCheck != null && DateTime.now().difference(_lastCheck!) < _interval) return available;
    }
    if (checking) return available;
    checking = true;
    error = null;
    notifyListeners();
    try {
      final found = <AppRelease>[];
      final errors = <String>[];
      Future<void> one(Future<AppRelease> Function() f, String label) async {
        try {
          found.add(await f());
        } catch (e) {
          errors.add('$label: ${e is StateError ? e.message : friendlyError(e)}');
        }
      }

      await Future.wait([
        if (_useGithub) one(_fromGithub, 'GitHub'),
        if (_useServer && server != null) one(_fromServer, tr('Servidor')),
      ]);
      if (found.isEmpty) throw StateError(errors.isEmpty ? tr('Nenhuma fonte configurada') : errors.join('\n'));
      // A mais nova; empate: prefere o servidor (pela tailnet, sem gastar internet).
      found.sort((a, b) {
        final c = compareVersions(b.version, a.version);
        return c != 0 ? c : (a.source == 'server' ? -1 : 1);
      });
      final best = found.first;
      _lastCheck = DateTime.now();
      available = compareVersions(best.version, appVersion) > 0 ? best : null;
      if (available != null && force) _dismissed = false;
    } catch (e) {
      error = e is StateError ? e.message : friendlyError(e);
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
      downloading = true;
      progress = null;
      notifyListeners();
      final tmp = '${await core.tempPath()}.apk';
      try {
        if (r.source == 'github') {
          await _download(r.githubUrl, tmp);
        } else {
          final srv = server!;
          final remote = '${await _dir(RemoteFs(srv))}/${r.file}';
          await SftpPool.instance.use(srv, (id) => core.sftpDownload(id, remote, tmp, _transfer));
        }
        if (r.sha256.isNotEmpty) {
          final h = await core.updateSha256(tmp);
          if (h != r.sha256) throw StateError(tr('O arquivo baixado está diferente do publicado (sha256 não bate).'));
        }
        final info = await core.updateInspect(tmp);
        if (info['sameSigner'] != true) {
          throw StateError(tr('Este APK não foi assinado com a chave do Clei Server. Instalação recusada.'));
        }
        if ((info['versionCode'] as num) <= (info['currentCode'] as num)) {
          throw StateError(tr('O APK ({0}) não é mais novo que o instalado.', [info['versionName']]));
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

  // ---------------- HTTP (internet) ----------------

  static Future<HttpClientResponse> _open(HttpClient c, String url) async {
    final req = await c.getUrl(Uri.parse(url));
    req.headers.set(HttpHeaders.userAgentHeader, 'clei-server-app/$appVersion');
    final res = await req.close().timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw HttpException(res.statusCode == 404 ? tr('nenhuma release publicada') : 'HTTP ${res.statusCode}');
    }
    return res;
  }

  static Future<Uint8List> _httpGet(String url, {required int maxBytes}) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final res = await _open(c, url);
      final b = BytesBuilder(copy: false);
      await for (final chunk in res) {
        b.add(chunk);
        if (b.length > maxBytes) throw HttpException(tr('resposta grande demais'));
      }
      return b.takeBytes();
    } finally {
      c.close();
    }
  }

  Future<void> _download(String url, String path) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    final out = File(path).openWrite();
    try {
      final res = await _open(c, url);
      final total = res.contentLength;
      var done = 0;
      var last = DateTime.now();
      await for (final chunk in res.timeout(const Duration(seconds: 60))) {
        out.add(chunk);
        done += chunk.length;
        if (DateTime.now().difference(last).inMilliseconds > 150) {
          last = DateTime.now();
          progress = total > 0 ? done / total : null;
          notifyListeners();
        }
      }
    } finally {
      await out.close();
      c.close();
    }
  }
}
