part of 'demo.dart';

/// Shell de mentira: edita a linha, guarda o histórico e responde a alguns comandos.
class _DemoShell {
  final DemoServer server;
  final void Function(String) _out;
  final void Function() _onExit;
  _DemoShell(this.server, this._out, this._onExit);

  String _cwd = _DemoFs.home;
  String? _container; // dentro de um docker exec
  var _line = '';
  final _history = <String>[];
  int _hist = 0;

  _DemoFs get _fs => server._fs;

  String get _prompt {
    if (_container != null) return 'root@$_container:/# ';
    final p = _cwd == _DemoFs.home ? '~' : _cwd.replaceFirst('${_DemoFs.home}/', '~/');
    return '\x1b[1;32mdemo@demo\x1b[0m:\x1b[1;34m$p\x1b[0m\$ ';
  }

  void _ln(String t) {
    if (t.isNotEmpty) _out((t.endsWith('\n') ? t : '$t\n').replaceAll('\n', '\r\n'));
  }

  void start() {
    _ln('${tr('Terminal de mentira: nada roda de verdade.')}\n${tr('Digite help para ver os comandos.')}\n\n');
    _out(_prompt + _line);
  }

  void _setLine(String v) {
    _line = v;
    _out('\r\x1b[K$_prompt$v');
  }

  void input(String data) {
    final r = data.runes.toList();
    for (var i = 0; i < r.length; i++) {
      final c = r[i];
      if (c == 0x1b) {
        // Setas: ESC [ A ou ESC O A. As outras sequências são ignoradas.
        if (i + 1 >= r.length || (r[i + 1] != 0x5b && r[i + 1] != 0x4f)) continue;
        i += 2;
        while (i < r.length && r[i] < 0x40) {
          i++;
        }
        if (i >= r.length) return;
        if (r[i] == 0x41 && _hist > 0) _setLine(_history[--_hist]);
        if (r[i] == 0x42 && _hist < _history.length) {
          _hist++;
          _setLine(_hist == _history.length ? '' : _history[_hist]);
        }
      } else if (c == 0x0d || c == 0x0a) {
        _out('\r\n');
        final cmd = _line.trim();
        _line = '';
        if (cmd.isNotEmpty) _history.add(cmd);
        _hist = _history.length;
        if (!_run(cmd)) return;
        _out(_prompt);
      } else if (c == 0x7f || c == 0x08) {
        if (_line.isNotEmpty) _setLine(String.fromCharCodes(_line.runes.toList()..removeLast()));
      } else if (c == 0x03) {
        _line = '';
        _out('^C\r\n$_prompt');
      } else if (c == 0x04 && _line.isEmpty) {
        _out('exit\r\n');
        if (!_run('exit')) return;
        _out(_prompt);
      } else if (c == 0x0c) {
        _out('\x1b[2J\x1b[H$_prompt$_line');
      } else if (c >= 0x20) {
        _line += String.fromCharCode(c);
        _out(String.fromCharCode(c));
      }
    }
  }

  String _abs(String p) {
    if (p == '~' || p.startsWith('~/')) p = _DemoFs.home + p.substring(1);
    final out = <String>[];
    for (final s in (p.startsWith('/') ? p : '$_cwd/$p').split('/')) {
      if (s == '..') {
        if (out.isNotEmpty) out.removeLast();
      } else if (s.isNotEmpty && s != '.') {
        out.add(s);
      }
    }
    return '/${out.join('/')}';
  }

  static String _h(int b) {
    const u = ['B', 'K', 'M', 'G', 'T'];
    var v = b.toDouble(), i = 0;
    while (v >= 1024 && i < 4) {
      v /= 1024;
      i++;
    }
    return '${v >= 10 || i == 0 ? v.round() : v.toStringAsFixed(1)}${u[i]}';
  }

  /// Devolve false se a sessão acabou.
  bool _run(String cmd) {
    final w = _words(cmd);
    if (w.isNotEmpty && w.first == 'sudo') w.removeAt(0);
    if (w.isEmpty) return true;
    final name = w.first;
    final args = w.skip(1).where((a) => !a.startsWith('-')).toList();
    final flags = w.skip(1).where((a) => a.startsWith('-')).join();

    switch (name) {
      case 'exit' || 'logout':
        if (_container == null) {
          _onExit();
          return false;
        }
        _container = null;
      case 'help':
        _ln('ls cd pwd cat mkdir touch rm echo clear whoami hostname uname date uptime\n'
            'df free htop history exit\n'
            'docker ps | logs | start | stop | restart | exec\nsystemctl status');
      case 'clear':
        _out('\x1b[2J\x1b[H');
      case 'pwd':
        _ln(_container == null ? _cwd : '/');
      case 'whoami':
        _ln(_container == null ? 'demo' : 'root');
      case 'hostname':
        _ln(_container ?? 'demo');
      case 'uname':
        _ln(flags.contains('a') ? 'Linux demo 6.12.57-amd64 #1 SMP Debian x86_64 GNU/Linux' : 'Linux');
      case 'date':
        _ln('${DateTime.now()}'.split('.').first);
      case 'uptime':
        final u = DemoServer._uptime;
        _ln(' up ${u.inDays} days, ${u.inHours % 24}:${'${u.inMinutes % 60}'.padLeft(2, '0')},  1 user,  load average: 0.91, 0.82, 0.64');
      case 'echo':
        _ln('${w.skip(1).join(' ')}\n');
      case 'history':
        _ln([for (final (i, h) in _history.indexed) '${'${i + 1}'.padLeft(4)}  $h'].join('\n'));
      case 'cd':
        final p = _abs(args.isEmpty ? '~' : args.first);
        if (_fs.find(p)?.dir ?? false) {
          _cwd = p;
        } else {
          _ln('bash: cd: ${args.first}: No such file or directory');
        }
      case 'ls' || 'll':
        _ls(args.isEmpty ? '.' : args.first,
            long: name == 'll' || flags.contains('l'), all: name == 'll' || flags.contains('a'), human: flags.contains('h'));
      case 'cat':
        for (final a in args) {
          final f = _fs.find(_abs(a));
          _ln(f == null
              ? 'cat: $a: No such file or directory'
              : (f.dir ? 'cat: $a: Is a directory' : utf8.decode(f.bytes, allowMalformed: true)));
        }
      case 'mkdir':
        args.map(_abs).forEach(_fs.mkdir);
      case 'touch':
        for (final p in args.map(_abs)) {
          if (_fs.find(p) == null) _fs.write(p, Uint8List(0));
        }
      case 'rm':
        for (final a in args) {
          final f = _fs.find(_abs(a));
          if (f == null) {
            _ln("rm: cannot remove '$a': No such file or directory");
          } else if (f.path == '/' || (f.dir && !flags.contains('r'))) {
            _ln("rm: cannot remove '$a': Is a directory");
          } else {
            _fs.remove(f.path);
            if (_fs.find(_cwd) == null) _cwd = '/';
          }
        }
      case 'df':
        _ln('Filesystem      Size  Used Avail Use% Mounted on');
        for (final m in _fs.mounts()) {
          _ln('${m.dev.padRight(15)} ${_h(m.size).padLeft(4)}  ${_h(m.used).padLeft(4)}  '
              '${_h(m.size - m.used).padLeft(4)}  ${m.pct}% ${m.path}');
        }
      case 'free':
        _ln('               total        used        free      shared  buff/cache   available\n'
            'Mem:            16Gi       6.6Gi       2.1Gi       214Mi       7.6Gi       9.3Gi\n'
            'Swap:          2.0Gi        64Mi       1.9Gi');
      case 'htop' || 'top':
        _ln('  PID USER      CPU%  MEM%  COMMAND\n'
            ' 1490 demo       4.2   3.7  jellyfin\n 1622 root       2.6   3.0  python3 -m homeassistant\n'
            ' 1711 demo       1.1   1.1  qbittorrent-nox\n  940 root       0.7   0.6  dockerd');
      case 'docker':
        _dockerCmd(w);
      case 'systemctl':
        final u = args.length < 2 ? null : server._unit(args[1]);
        _ln(u == null
            ? server._units.map((x) => '${x.name.padRight(28)} ${x.active.padRight(9)} ${x.description}').join('\n')
            : '● ${u.name} - ${u.description}\n     Active: ${u.active} (${u.sub})');
      default:
        _ln('bash: $name: command not found');
    }
    return true;
  }

  void _ls(String arg, {required bool long, required bool all, required bool human}) {
    final p = _abs(arg);
    final n = _fs.find(p);
    if (n == null) return _ln("ls: cannot access '$arg': No such file or directory");
    final list = (n.dir ? _fs.children(p) : [n]).where((f) => all || !baseName(f.path).startsWith('.')).toList()
      ..sort((a, b) => baseName(a.path).toLowerCase().compareTo(baseName(b.path).toLowerCase()));
    String label(_Node f) => f.dir ? '\x1b[1;34m${baseName(f.path)}\x1b[0m' : baseName(f.path);
    if (!long) return _ln(list.map(label).join('  '));
    for (final f in list) {
      final size = human ? _h(f.size).padLeft(5) : '${f.size}'.padLeft(12);
      _ln('${f.mode} demo demo $size ${'${f.time}'.substring(0, 16)} ${label(f)}');
    }
  }

  void _dockerCmd(List<String> w) {
    final d = server._docker;
    final sub = w.length > 1 ? w[1] : '';
    if (sub == 'ps') {
      _ln('${'NAMES'.padRight(16)}${'STATUS'.padRight(24)}PORTS');
      for (final c in d._cts.where((c) => w.contains('-a') || c.state != 'exited')) {
        _ln('${c.name.padRight(16)}${'${d.row(c)['Status']}'.padRight(24)}${c.port == null ? '' : '${c.port}->${c.port}/tcp'}');
      }
      return;
    }
    if (!const {'logs', 'start', 'stop', 'restart', 'exec'}.contains(sub)) {
      return _ln("docker: '$sub' is not available in the demo");
    }
    final c = w.skip(2).map(d.find).nonNulls.firstOrNull;
    if (c == null) return _ln('Error response from daemon: No such container');
    if (sub == 'logs') return _ln(c.log.join('\n'));
    if (sub == 'exec') {
      if (c.state != 'running') return _ln('Error response from daemon: container ${c.name} is not running');
      _container = c.name;
      return;
    }
    d.request('POST', '/containers/${c.id}/$sub');
    _ln(c.name);
  }
}
