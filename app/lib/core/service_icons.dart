import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../screens/files/fs.dart';
import '../theme.dart';
import 'settings.dart';
import '../i18n.dart';

/// Ícones de serviço.
///
/// O valor salvo em [WebService.icon] pode ser:
///  * `app:<nome>`  — ícone da biblioteca Dashboard Icons (baixado e guardado no app);
///  * `file:<arq>`  — imagem própria (favicon do site ou da galeria), guardada no app;
///  * um nome de [serviceIcons] (ícones simples, Material).
///
/// A biblioteca vem do jsDelivr (github homarr-labs/dashboard-icons). Só o
/// índice e os ícones escolhidos são baixados; depois tudo funciona offline.
class IconLibrary {
  IconLibrary._();
  static final instance = IconLibrary._();

  static const _cdn = 'https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons';
  static const _maxIndexAge = Duration(days: 7);

  Directory? _dir;
  List<String>? _names;
  Set<String>? _nameSet;
  Future<List<String>>? _loading;
  final _fetching = <String, Future<File?>>{};

  /// Muda sempre que um ícone novo fica disponível (para redesenhar listas).
  final changed = ValueNotifier<int>(0);

  Future<void> init() async {
    final base = await getApplicationSupportDirectory();
    _dir = Directory('${base.path}/icons');
    await Directory('${_dir!.path}/app').create(recursive: true);
    await Directory('${_dir!.path}/custom').create(recursive: true);
    // Índice em cache (se houver) já fica disponível para sugestões offline.
    final f = File('${_dir!.path}/index.json');
    if (await f.exists()) {
      try {
        _setNames((jsonDecode(await f.readAsString()) as List).cast<String>());
      } catch (_) {}
    }
  }

  bool get hasIndex => _names != null;

  void _setNames(List<String> n) {
    _names = n;
    _nameSet = n.toSet();
  }

  /// Arquivo local de um ícone `app:`/`file:` (pode não existir ainda).
  File? fileFor(String icon) {
    final d = _dir;
    if (d == null) return null;
    if (icon.startsWith('app:')) return File('${d.path}/app/${_safe(icon.substring(4))}.png');
    if (icon.startsWith('file:')) return File('${d.path}/custom/${_safe(icon.substring(5))}');
    return null;
  }

  static String _safe(String s) => s.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

  /// Lista de nomes da biblioteca (do cache; atualiza da internet se velho).
  Future<List<String>> names({bool refresh = false}) {
    if (_names != null && !refresh) {
      final f = File('${_dir!.path}/index.json');
      final old = !f.existsSync() || DateTime.now().difference(f.lastModifiedSync()) > _maxIndexAge;
      if (old) _loading ??= _fetchIndex().whenComplete(() => _loading = null).catchError((_) => _names!);
      return Future.value(_names);
    }
    return _loading ??= _fetchIndex().whenComplete(() => _loading = null);
  }

  Future<List<String>> _fetchIndex() async {
    final body = utf8.decode(await _get('$_cdn/tree.json'));
    final png = ((jsonDecode(body) as Map)['png'] as List).cast<String>();
    final n = [for (final p in png) if (p.endsWith('.png')) p.substring(0, p.length - 4)]..sort();
    _setNames(n);
    await File('${_dir!.path}/index.json').writeAsString(jsonEncode(n));
    changed.value++;
    return n;
  }

  /// Busca por nome; os que começam com o termo vêm primeiro.
  List<String> search(String q) {
    final all = _names ?? const [];
    final t = q.trim().toLowerCase().replaceAll(' ', '-');
    if (t.isEmpty) return all;
    final starts = <String>[], has = <String>[];
    for (final n in all) {
      if (n.startsWith(t)) {
        starts.add(n);
      } else if (n.contains(t) || n.replaceAll('-', '').contains(t.replaceAll('-', ''))) {
        has.add(n);
      }
    }
    starts.sort((a, b) => a.length.compareTo(b.length));
    return [...starts, ...has];
  }

  /// Garante o ícone `app:<name>` no aparelho (baixa se preciso).
  Future<File?> ensure(String name) {
    final f = fileFor('app:$name');
    if (f == null) return Future.value(null);
    if (f.existsSync()) return Future.value(f);
    return _fetching[name] ??= () async {
      try {
        final bytes = await _get('$_cdn/png/${Uri.encodeComponent(name)}.png');
        await f.writeAsBytes(bytes, flush: true);
        changed.value++;
        return f;
      } catch (_) {
        return null;
      } finally {
        _fetching.remove(name);
      }
    }();
  }

  /// Guarda uma imagem própria e devolve o valor `file:...` para o serviço.
  Future<String> saveCustom(Uint8List bytes, {String ext = 'png'}) async {
    final r = Random.secure();
    final id = '${DateTime.now().millisecondsSinceEpoch}-${r.nextInt(1 << 30)}.$ext';
    await File('${_dir!.path}/custom/$id').writeAsBytes(bytes, flush: true);
    changed.value++;
    return 'file:$id';
  }

  /// Regrava uma imagem própria vinda de um backup, com o mesmo nome.
  Future<void> restoreCustom(String icon, Uint8List bytes) async {
    if (!icon.startsWith('file:')) return;
    await fileFor(icon)?.writeAsBytes(bytes, flush: true);
    changed.value++;
  }

  static Future<Uint8List> _get(String url) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await c.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final b = BytesBuilder(copy: false);
      await for (final chunk in res) {
        b.add(chunk);
        if (b.length > 8 << 20) throw HttpException(tr('Arquivo grande demais'));
      }
      return b.takeBytes();
    } finally {
      c.close();
    }
  }

  // ---------------- Sugestões ----------------

  static const _ports = <int, String>{
    8096: 'jellyfin', 8920: 'jellyfin', 32400: 'plex', 9443: 'portainer',
    8123: 'home-assistant', 8989: 'sonarr', 7878: 'radarr', 9696: 'prowlarr', 8686: 'lidarr',
    6767: 'bazarr', 5055: 'jellyseerr', 8080: 'qbittorrent', 9091: 'transmission', 3001: 'uptime-kuma',
    19999: 'netdata', 9090: 'prometheus', 8384: 'syncthing', 2283: 'immich',
    8090: 'ntfy', 9925: 'mealie', 61208: 'glances', 8200: 'duplicati',
  };

  /// Sugestão por nome (ou imagem de container) e porta. Null se nada bate.
  String? suggest(String text, {int? port}) {
    final set = _nameSet;
    if (set == null) return null;
    for (final c in _candidates(text)) {
      if (set.contains(c)) return c;
    }
    final p = port == null ? null : _ports[port];
    if (p != null && set.contains(p)) return p;
    return null;
  }

  /// Sugestão a partir da URL e do nome de um serviço.
  String? suggestFor(WebService s) {
    int? port;
    try {
      final u = Uri.parse(s.url);
      port = u.hasPort ? u.port : null;
    } catch (_) {}
    return suggest(s.name, port: port);
  }

  static Iterable<String> _candidates(String raw) sync* {
    var t = raw.trim().toLowerCase();
    if (t.isEmpty) return;
    // Imagem de container: tira registro, tag e digest.
    t = t.split('@').first;
    final parts = t.split('/');
    var last = parts.last.split(':').first;
    final words = <String>[last];
    if (parts.length > 1) words.add(parts[parts.length - 2]);
    for (var w in words) {
      w = w.replaceAll(RegExp(r'[\s_.]+'), '-').replaceAll(RegExp(r'[^a-z0-9-]'), '');
      if (w.isEmpty) continue;
      yield w;
      yield w.replaceAll('-', '');
      var s = w;
      for (final suf in ['-ce', '-ee', '-be', '-server', '-web', '-app', '-docker', '-oss']) {
        if (s.endsWith(suf)) s = s.substring(0, s.length - suf.length);
      }
      if (s != w) yield s;
      final first = w.split('-').first;
      if (first.length >= 4 && first != w) yield first;
    }
  }

  // ---------------- Favicon pelo servidor ----------------

  /// Busca o ícone do próprio site (apple-touch-icon, <link rel=icon> ou
  /// /favicon.ico). A requisição sai do servidor via SSH, então só passa
  /// pela tailnet/rede local dele.
  Future<Uint8List?> favicon(ServerConfig server, String url) async {
    final fs = RemoteFs(server);
    var base = Uri.parse(url);
    // No próprio servidor o nome da tailnet pode não resolver: usa o loopback.
    if (base.host == server.host) base = base.replace(host: '127.0.0.1');
    String html = '';
    try {
      html = await fs.exec('curl -skL -m 8 --max-filesize 2000000 ${shQ(base.toString())} | head -c 300000');
    } catch (_) {}
    final cands = <Uri>[];
    final linkRe = RegExp(r'<link\b[^>]*>', caseSensitive: false);
    final relRe = RegExp(r'''rel\s*=\s*["']?([^"'>]+)''', caseSensitive: false);
    final hrefRe = RegExp(r'''href\s*=\s*["']?([^"'\s>]+)''', caseSensitive: false);
    final scored = <(int, String)>[];
    for (final m in linkRe.allMatches(html)) {
      final tag = m.group(0)!;
      final rel = relRe.firstMatch(tag)?.group(1)?.toLowerCase() ?? '';
      final href = hrefRe.firstMatch(tag)?.group(1);
      if (href == null || !rel.contains('icon')) continue;
      if (href.toLowerCase().endsWith('.svg') || href.startsWith('data:')) continue;
      final score = rel.contains('apple-touch') ? 3 : (tag.contains('192') || tag.contains('180') ? 2 : 1);
      scored.add((score, href));
    }
    scored.sort((a, b) => b.$1.compareTo(a.$1));
    for (final s in scored) {
      try {
        cands.add(base.resolve(s.$2.replaceAll('&amp;', '&')));
      } catch (_) {}
    }
    cands.add(base.resolve('/favicon.ico'));
    for (final u in cands.take(4)) {
      try {
        final b64 = await fs.exec('curl -skL -m 8 --max-filesize 2000000 -f ${shQ(u.toString())} | base64 -w0');
        final bytes = base64.decode(b64.trim());
        if (bytes.length < 64) continue;
        if (!await _decodes(bytes)) continue;
        return bytes;
      } catch (_) {}
    }
    return null;
  }

  static Future<bool> _decodes(Uint8List b) async {
    try {
      final codec = await ui.instantiateImageCodec(b);
      codec.dispose();
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Desenha o ícone de um serviço (imagem guardada ou ícone simples).
class ServiceIcon extends StatelessWidget {
  final String icon;
  final double size;
  final Color? color;
  const ServiceIcon(this.icon, {super.key, this.size = 24, this.color});

  @override
  Widget build(BuildContext context) {
    final f = IconLibrary.instance.fileFor(icon);
    final fallback = Icon(serviceIcons[icon] ?? Icons.public, size: size, color: color ?? CleiColors.text);
    if (f == null) return fallback;
    return ValueListenableBuilder<int>(
      valueListenable: IconLibrary.instance.changed,
      builder: (_, _, _) {
        if (!f.existsSync()) {
          // Ícone da biblioteca ainda não baixado (ex.: backup restaurado): baixa.
          if (icon.startsWith('app:')) IconLibrary.instance.ensure(icon.substring(4));
          return fallback;
        }
        return Image.file(f,
            width: size,
            height: size,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => fallback);
      },
    );
  }
}

/// Ícone de um container, reconhecido pela imagem (ex.: jellyfin/jellyfin).
class ContainerIcon extends StatelessWidget {
  final String image;
  final String name;
  final double size;
  const ContainerIcon(this.image, {super.key, this.name = '', this.size = 22});

  @override
  Widget build(BuildContext context) {
    final lib = IconLibrary.instance;
    return ValueListenableBuilder<int>(
      valueListenable: lib.changed,
      builder: (_, _, _) {
        final n = lib.suggest(image) ?? lib.suggest(name);
        if (n != null) {
          final f = lib.fileFor('app:$n')!;
          if (f.existsSync()) {
            return Image.file(f, width: size, height: size, fit: BoxFit.contain, filterQuality: FilterQuality.medium);
          }
          lib.ensure(n);
        }
        return Icon(Icons.view_in_ar_rounded, size: size, color: CleiColors.accent);
      },
    );
  }
}
