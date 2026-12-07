import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../i18n.dart';
import '../screens/files/fs.dart' show baseName, dirOf, joinPath;
import 'settings.dart';

part 'demo_data.dart';
part 'demo_shell.dart';

/// Modo demonstração: um servidor de mentira que responde no lugar do núcleo Go.
///
/// Todas as telas falam com o CleiCore; as chamadas para o endereço
/// [ServerConfig.demoHost] (ou para uma sessão aberta nele) são desviadas para
/// cá. Nada sai do celular, e o que for mudado vale só até sair da demonstração.
class DemoServer {
  DemoServer._();
  static final instance = DemoServer._();

  /// Sessões da demonstração começam aqui (as do núcleo Go contam a partir de 1).
  static const _firstId = 1 << 30;
  int _nextId = _firstId;

  final _events = StreamController<Map>.broadcast();
  Stream<Map> get events => _events.stream;

  var _fs = _DemoFs();
  var _docker = _DemoDocker();
  var _units = _demoUnits();
  final _shells = <int, _DemoShell>{};
  final _pages = <int, HttpServer>{}; // porta no celular -> página de exemplo
  final _rnd = Random();

  /// Volta tudo ao estado inicial.
  void reset() {
    _fs = _DemoFs();
    _docker = _DemoDocker();
    _units = _demoUnits();
    _shells.clear();
    for (final p in _pages.keys.toList()) {
      _closePage(p);
    }
  }

  static ServerConfig config() => ServerConfig(
        id: 'demo',
        name: tr('Servidor de demonstração'),
        host: ServerConfig.demoHost,
        sshUser: 'demo',
        services: [
          WebService(name: 'Jellyfin', url: 'http://${ServerConfig.demoHost}:8096', icon: 'app:jellyfin'),
          WebService(name: 'Home Assistant', url: 'http://${ServerConfig.demoHost}:8123', icon: 'app:home-assistant'),
          WebService(name: 'Portainer', url: 'https://${ServerConfig.demoHost}:9443', icon: 'app:portainer'),
        ],
      )..alertTopic = 'demo';

  /// A chamada é para o servidor da demonstração?
  bool handles(String method, Map? a) {
    if (a == null || method == 'taskNotify') return false;
    final id = a['id'];
    if (id is int && id >= _firstId) return true;
    if (a['host'] == ServerConfig.demoHost) return true;
    if (method == 'forwardStop') return _pages.containsKey(a['port']);
    final url = a['target'] ?? a['url'];
    if (url is! String) return false;
    if (method == 'stopWebProxy') return _pages.containsKey(Uri.tryParse(url)?.port);
    return Uri.tryParse(url)?.host == ServerConfig.demoHost;
  }

  Future<Object?> call(String method, Map a) async {
    // Um tiquinho de demora, como numa rede de verdade.
    if (method != 'sshWrite') await Future.delayed(Duration(milliseconds: 20 + _rnd.nextInt(60)));
    String s(String k) => '${a[k] ?? ''}';
    switch (method) {
      case 'ping' || 'pingMs':
        return 3 + _rnd.nextInt(6);
      case 'via':
        return 'demo';
      case 'sftpOpen':
        return {'id': _nextId++, 'fingerprint': 'SHA256:demo'};
      case 'sftpClose' || 'sshResize' || 'forwardTest':
        return null;

      // Terminal
      case 'sshOpen':
        final id = _nextId++;
        final sh = _DemoShell(this, (t) => _events.add({'type': 'term', 'id': id, 'data': utf8.encode(t)}), () {
          _shells.remove(id);
          _events.add({'type': 'termClosed', 'id': id, 'reason': 'exit: ${tr('Sessão encerrada')}'});
        });
        _shells[id] = sh;
        Timer(const Duration(milliseconds: 150), sh.start); // depois de a tela receber o id
        return {'id': id, 'fingerprint': 'SHA256:demo'};
      case 'sshWrite':
        _shells[a['id']]?.input(utf8.decode(a['data'] as Uint8List, allowMalformed: true));
        return null;
      case 'sshClose':
        _shells.remove(a['id']);
        return null;

      // Arquivos
      case 'sftpHome':
        return _DemoFs.home;
      case 'sftpList':
        return jsonEncode([for (final f in _fs.list(s('path'))) f.toJson()]);
      case 'sftpReadFile':
        final f = _fs.file(s('path'));
        if (f.size > (a['max'] as int)) throw Exception(tr('arquivo grande demais'));
        return f.bytes;
      case 'sftpMkdir':
        _fs.mkdir(s('path'));
        return null;
      case 'sftpRemove':
        _fs.remove(s('path'));
        return null;
      case 'sftpRename' || 'sftpMove':
        _fs.move(s('from'), s('to'));
        return null;
      case 'sftpDownload':
        final f = _fs.file(s('remote'));
        await _progress(s('transfer'), f.size);
        await File(s('local')).writeAsBytes(f.bytes, flush: true);
        return null;
      case 'sftpUpload':
        final src = File(s('local'));
        final size = await src.length();
        // Arquivo grande: guarda só o tamanho.
        final data = size <= 1 << 20 ? await src.readAsBytes() : null;
        await _progress(s('transfer'), size);
        _fs.write(s('remote'), data, size: size);
        return null;
      case 'sftpExec':
        return exec(s('cmd'));

      // Docker
      case 'dockerRequest':
        final (st, body) = _docker.request(s('method'), s('path'));
        return jsonEncode({'status': st, 'body': body == null ? '' : jsonEncode(body)});
      case 'dockerLogs':
        return _docker.logs(s('container'), since: a['since'] as int);
      case 'dockerStats':
        return jsonEncode(_docker.stats(s('ids').split(','), _rnd));

      // Páginas web, túneis e alertas
      case 'startWebProxy':
        return 'http://127.0.0.1:${await _openPage(Uri.parse(s('target')).port, 0)}/';
      case 'stopWebProxy':
        _closePage(Uri.parse(s('url')).port);
        return null;
      case 'forwardStart':
        return _openPage(a['port'] as int, a['localPort'] as int);
      case 'forwardStop':
        _closePage(a['port'] as int);
        return null;
      case 'httpGet':
        return _demoAlerts();
    }
    throw UnsupportedError(tr('Não disponível na demonstração'));
  }

  Future<void> _progress(String transfer, int total) async {
    const steps = 12;
    for (var i = 1; i <= steps; i++) {
      await Future.delayed(const Duration(milliseconds: 60));
      _events.add({'type': 'progress', 'transfer': transfer, 'done': total * i ~/ steps, 'total': total});
    }
  }

  /// Página de exemplo, servida só para o próprio celular.
  Future<int> _openPage(int remotePort, int localPort) async {
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, localPort);
    _pages[srv.port] = srv;
    srv.listen((r) {
      r.response
        ..headers.contentType = ContentType.html
        ..write(_demoPage(remotePort));
      r.response.close();
    });
    return srv.port;
  }

  void _closePage(int port) => _pages.remove(port)?.close(force: true);

  static Never _fail(String msg, [int code = 1]) => throw Exception('Process exited with status $code: $msg');

  /// Comandos que o app roda por trás das telas.
  String exec(String cmd) {
    cmd = cmd.trim();
    if (cmd.startsWith('sudo -n ')) return exec(cmd.substring(8));
    final b64 = RegExp(r'^sh -c "\$\(echo (\S+) \| base64 -d\)"').firstMatch(cmd);
    if (b64 != null) return exec(utf8.decode(base64.decode(b64[1]!)));
    final w = _words(cmd);

    if (cmd.contains('echo "cpu1=')) return _hardware();
    if (cmd.startsWith('df -B1 ')) {
      return [for (final m in _fs.mounts()) '${m.dev} ${m.size} ${m.used} ${m.size - m.used} ${m.pct}% ${m.path}'].join('\n');
    }
    if (cmd.startsWith('df -Pk ')) {
      final m = _fs.mountOf(w[3]);
      return '${m.dev} ${m.size >> 10} ${m.used >> 10} ${(m.size - m.used) >> 10} ${m.pct}% ${m.path}';
    }
    final du = RegExp(r'du -xa -d1 -B1 -- (.+?) 2>').firstMatch(cmd);
    if (du != null) return _diskUsage(_words(du[1]!).first);

    if (cmd.startsWith('systemctl')) return _systemctl(cmd, w);
    if (cmd.startsWith('journalctl')) return _journal(cmd, w);
    if (cmd.contains('smartctl --scan')) return _demoSmart();
    if (cmd.startsWith('command -v smartctl')) return '/usr/sbin/smartctl\n';
    if (cmd.startsWith('ss -tln')) {
      return [
        'LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=812,fd=3))',
        'LISTEN 0 4096 127.0.0.1:3000 0.0.0.0:* users:(("grafana",pid=1490,fd=9))',
        for (final p in _docker.openPorts()) 'LISTEN 0 4096 0.0.0.0:$p 0.0.0.0:* users:(("docker-proxy",pid=${2000 + p % 900},fd=4))',
      ].join('\n');
    }
    if (cmd.startsWith('for p in ')) {
      final ports = cmd.substring(9, cmd.indexOf(';')).split(' ');
      return [for (final p in ports) '$p ${p == '9443' ? 'https' : 'http'} 200'].join('\n');
    }

    // Arquivos
    if (cmd.startsWith('rm -rf -- ')) {
      _fs.remove(w[3]);
      return '';
    }
    if (cmd.startsWith('cp -a -- ')) {
      _fs.copy(w[3], w[4]);
      return '';
    }
    if (cmd.startsWith("stat -c '%U:%G'")) return 'demo:demo\n';
    if (cmd.startsWith('stat -L -c')) {
      final f = _fs.find(w.last);
      if (f == null) _fail('stat: cannot statx: No such file or directory');
      return '${f.dir ? 'directory' : 'regular file'}|${f.size}|${f.mode}|${f.time.millisecondsSinceEpoch ~/ 1000}\n';
    }
    if (cmd.startsWith('du -sb -- ')) return '${_fs.sizeOf(w[3])}\n${_fs.under(w[3]).length + 1}\n';
    if (cmd.startsWith('md5sum ')) return '9e107d9d372bb6826bd81d3542a419d6  ${w.last}\n';
    if (cmd.startsWith('find ')) {
      final pat = w[w.indexOf('-iname') + 1].replaceAll('*', '').toLowerCase();
      return [
        for (final f in _fs.under(w[1]))
          if (baseName(f.path).toLowerCase().contains(pat)) '${f.dir ? 'd' : 'f'}|${f.path}',
      ].join('\n');
    }
    if (cmd.startsWith('cd ') && (cmd.contains('tar -czf') || cmd.contains('zip -rq'))) {
      final i = w.lastIndexWhere((x) => x == '-czf' || x == '-rq');
      final names = w.sublist(w.lastIndexOf('--') + 1);
      final size = names.fold<int>(0, (t, n) => t + _fs.sizeOf(joinPath(w[1], n)));
      _fs.write(joinPath(w[1], w[i + 1]), null, size: size ~/ 2 + 120);
      return '';
    }
    if (cmd.startsWith('cd ') && RegExp(r'unzip|tar -xf|7z x|unrar').hasMatch(cmd)) {
      final mk = w.indexOf('mkdir'), d = w.indexOf('-d');
      final o = w.where((x) => x.startsWith('-o') && x.length > 3).firstOrNull; // 7z x -oPASTA
      final name = mk >= 0 ? w[mk + 2] : (d >= 0 ? w[d + 1] : (o?.substring(2) ?? 'demo'));
      _fs.write(joinPath(joinPath(w[1], name), 'demo.txt'), utf8.encode('${tr('Arquivo extraído na demonstração.')}\n'));
      return '';
    }
    if (cmd.startsWith('tmux display')) return '${_DemoFs.home}\n';
    if (cmd.startsWith('curl -skL')) _fail('curl: (22)', 22);
    return ''; // tmux, alertas, cron...
  }

  String _hardware() {
    final t = DateTime.now().millisecondsSinceEpoch / 1000;
    final cpu = (18 + 10 * sin(t / 17) + _rnd.nextInt(9)).round();
    final rx = 120000 + _rnd.nextInt(900000), tx = 40000 + _rnd.nextInt(300000);
    const total = 16 << 20; // KiB
    final avail = (total * (0.58 + 0.03 * sin(t / 40))).round();
    final (run, all) = _docker.count();
    return [
      'cpu1=cpu 0 0 0 0',
      'cpu2=cpu $cpu 0 0 ${100 - cpu}',
      'net1=0 0',
      'net2=$rx $tx',
      'iface=eth0',
      'cores=8',
      'model=Intel(R) Core(TM) i5-10210U CPU @ 1.60GHz',
      'MemTotal=$total',
      'MemAvailable=$avail',
      'SwapTotal=2097152',
      'SwapFree=2031616',
      'load=${(cpu / 20).toStringAsFixed(2)} 0.82 0.64',
      'uptime=${_uptime.inSeconds}',
      'temp=${46000 + cpu * 200}',
      for (final m in _fs.mounts()) 'disk=${m.path} ${m.used >> 10} ${m.size >> 10}',
      'docker=$run $all',
    ].join('\n');
  }

  static final _boot = DateTime.now().subtract(const Duration(days: 23, hours: 7, minutes: 12));
  static Duration get _uptime => DateTime.now().difference(_boot);

  String _diskUsage(String path) {
    final rows = [
      for (final f in _fs.children(path))
        // du -x: não entra em outro disco.
        if (path != '/mnt' || f.path != '/mnt/storage') (_fs.usageOf(f.path), f),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    return [
      '${_fs.usageOf(path)}\t$path',
      for (final (size, f) in rows) '$size\t${f.path}',
      '#denied 0',
      '#dirs',
      for (final (_, f) in rows)
        if (f.dir) baseName(f.path),
    ].join('\n');
  }

  _Unit? _unit(String name) => _units.where((x) => x.name == name || x.name == '$name.service').firstOrNull;

  String _systemctl(String cmd, List<String> w) {
    if (cmd.contains('list-units') && cmd.contains('--plain')) return _units.map((u) => u.name).join('\n');
    if (cmd.contains('list-units')) {
      return jsonEncode([
        for (final u in _units)
          {'unit': u.name, 'load': 'loaded', 'active': u.active, 'sub': u.sub, 'description': u.description},
      ]);
    }
    if (cmd.contains('list-unit-files')) {
      return jsonEncode([for (final u in _units) {'unit_file': u.name, 'state': u.enabled ? 'enabled' : 'disabled'}]);
    }
    final name = w.length > 2 ? w[2] : '';
    final u = _unit(name);
    if (u == null) _fail('Unit $name could not be found.', 5);
    switch (w[1]) {
      case 'start' || 'restart':
        u
          ..active = 'active'
          ..sub = 'running';
      case 'stop':
        u
          ..active = 'inactive'
          ..sub = 'dead';
      case 'enable':
        u.enabled = true;
      case 'disable':
        u.enabled = false;
      case 'show':
        final run = u.active == 'active';
        return 'Description=${u.description}\nActiveState=${u.active}\nSubState=${u.sub}\n'
            'UnitFileState=${u.enabled ? 'enabled' : 'disabled'}\nMainPID=${run ? 800 + u.name.length * 37 : 0}\n'
            'MemoryCurrent=${run ? (u.name.length * 3) << 20 : '[not set]'}\n'
            'ActiveEnterTimestamp=${'$_boot'.split('.').first}\n'
            'FragmentPath=/usr/lib/systemd/system/${u.name}\nExecMainStatus=${u.active == 'failed' ? 1 : 0}\nNRestarts=0\n';
    }
    return '';
  }

  String _journal(String cmd, List<String> w) {
    String? opt(String k) {
      final i = w.indexOf(k);
      return i < 0 || i + 1 >= w.length ? null : w[i + 1];
    }

    final unit = opt('-u') == null ? null : _unit(opt('-u')!)?.name ?? '?';
    final now = DateTime.now();
    DateTime at(_LogLine l) => now.subtract(Duration(minutes: l.ago));
    if (cmd.contains('short-iso')) {
      return [
        for (final l in _demoLog.reversed)
          if (l.unit == unit) '${at(l).toIso8601String().substring(0, 19)} demo ${l.source}[812]: ${l.text}',
      ].join('\n');
    }
    if (cmd.contains('--after-cursor')) return ''; // ao vivo: nada de novo
    final prio = int.tryParse(opt('-p') ?? '') ?? 7;
    final grep = w.where((x) => x.startsWith('--grep=')).firstOrNull?.substring(7).toLowerCase();
    final maxAgo = cmd.contains('--since=-1h') ? 60 : (cmd.contains('--since=-24h') ? 1440 : 1 << 30);
    return [
      for (final l in _demoLog)
        if (l.priority <= prio &&
            l.ago <= maxAgo &&
            (unit == null || l.unit == unit) &&
            (!w.contains('-k') || l.source == 'kernel') &&
            (grep == null || l.text.toLowerCase().contains(grep)))
          jsonEncode({
            '__REALTIME_TIMESTAMP': '${at(l).microsecondsSinceEpoch}',
            '__CURSOR': 'demo-${l.ago}',
            'PRIORITY': '${l.priority}',
            'SYSLOG_IDENTIFIER': l.source,
            '_SYSTEMD_UNIT': l.unit,
            '_TRANSPORT': l.source == 'kernel' ? 'kernel' : 'journal',
            'MESSAGE': l.text,
          }),
    ].join('\n');
  }
}

/// Separa um comando em palavras, entendendo as aspas do shell.
List<String> _words(String s) {
  final out = <String>[];
  final b = StringBuffer();
  var open = false, quote = '';
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (quote.isNotEmpty) {
      if (c == quote) {
        quote = '';
      } else {
        b.write(c);
      }
    } else if (c == "'" || c == '"') {
      quote = c;
      open = true;
    } else if (c == r'\' && i + 1 < s.length) {
      b.write(s[++i]);
      open = true;
    } else if (c == ' ' || c == '\n' || c == '\t') {
      if (open) out.add(b.toString());
      b.clear();
      open = false;
    } else {
      b.write(c);
      open = true;
    }
  }
  if (open) out.add(b.toString());
  return out;
}
