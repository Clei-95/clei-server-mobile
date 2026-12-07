part of 'demo.dart';

// Dados do servidor de mentira: arquivos, containers, serviços, logs e discos.

class _Node {
  final String path;
  final bool dir;
  final int size;
  final DateTime time;
  final Uint8List? data;
  _Node(this.path, this.dir, this.size, this.time, [this.data]);

  String get mode => dir ? 'drwxr-xr-x' : (path.endsWith('.sh') ? '-rwxr-xr-x' : '-rw-r--r--');

  /// Conteúdo; arquivos grandes são só um aviso.
  Uint8List get bytes => data ?? utf8.encode('${tr('Arquivo de exemplo da demonstração.')}\n');

  Map<String, dynamic> toJson() => {
        'name': baseName(path),
        'path': path,
        'dir': dir,
        'size': size,
        'mode': mode,
        'modTime': time.millisecondsSinceEpoch ~/ 1000,
      };
}

typedef _Mnt = ({String dev, String path, int size, int used, int pct});

class _DemoFs {
  static const home = '/home/demo';
  static const _storage = '/mnt/storage'; // outro disco
  final _nodes = <String, _Node>{'/': _Node('/', true, 4096, DateTime.now())};

  _DemoFs() {
    final now = DateTime.now();
    var i = 0;
    void add(String path, {String? text, int size = 0}) {
      final t = now.subtract(Duration(hours: 5 + 31 * i++));
      _parents(path, t);
      final d = text == null ? null : utf8.encode(text);
      _nodes[path] = _Node(path, false, d?.length ?? size, t, d);
    }

    for (final d in ['/tmp', '/opt', '/root', '$_storage/Photos/2026']) {
      _parents('$d/x', now);
    }
    const mb = 1 << 20, gb = 1 << 30;
    add('$home/docker/jellyfin/compose.yaml', text: _compose('jellyfin', 'jellyfin/jellyfin:latest', 8096));
    add('$home/docker/home-assistant/compose.yaml',
        text: _compose('homeassistant', 'ghcr.io/home-assistant/home-assistant:stable', 8123));
    add('$home/docker/nextcloud/compose.yaml', text: _compose('nextcloud', 'nextcloud:latest', 8081));
    add('$home/scripts/backup.sh',
        text: '#!/bin/bash\nset -e\nrsync -a --delete ~/docker $_storage/Backups/\necho "ok \$(date)"\n');
    add('$home/notes.md', text: '# Homelab\n\n- [x] Jellyfin\n- [x] Home Assistant\n- [ ] Grafana\n');
    add('$home/.bashrc', text: "alias ll='ls -la'\nalias dps='docker ps'\n");
    add('/etc/hostname', text: 'demo\n');
    add('/etc/hosts', text: '127.0.0.1 localhost\n127.0.1.1 demo\n');
    add('/etc/os-release', text: 'PRETTY_NAME="Debian GNU/Linux 13 (trixie)"\nNAME="Debian GNU/Linux"\nID=debian\n');
    add('/var/log/syslog', text: '${_demoLog.reversed.map((l) => 'demo ${l.source}: ${l.text}').join('\n')}\n');
    add('/var/lib/docker/overlay2.img', size: 38 * gb);
    add('/var/lib/docker/volumes/nextcloud_data/data.db', size: 2900 * mb);
    add('/usr/lib/libdemo.so', size: 6300 * mb);
    // Filmes abertos da Blender Foundation (Creative Commons).
    add('$_storage/Movies/Big Buck Bunny (2008).mkv', size: 3400 * mb);
    add('$_storage/Movies/Sintel (2010).mkv', size: 5200 * mb);
    add('$_storage/Movies/Tears of Steel (2012).mkv', size: 6700 * mb);
    add('$_storage/Photos/2025/album.zip', size: 148 * gb);
    add('$_storage/Backups/docker-2026-11.tar.gz', size: 92 * gb);
    add('$_storage/Backups/laptop.img', size: 931 * gb);
  }

  static String _compose(String name, String image, int port) => 'services:\n  $name:\n    image: $image\n'
      '    container_name: $name\n    restart: unless-stopped\n    ports:\n      - "$port:$port"\n    volumes:\n      - ./config:/config\n';

  void _parents(String path, DateTime t) {
    for (var d = dirOf(path); d != '/'; d = dirOf(d)) {
      _nodes.putIfAbsent(d, () => _Node(d, true, 4096, t));
    }
  }

  static String _clean(String p) => p.length > 1 && p.endsWith('/') ? p.substring(0, p.length - 1) : p;

  _Node? find(String path) => _nodes[_clean(path)];

  _Node file(String path) {
    final f = find(path);
    if (f == null) throw Exception('file does not exist');
    if (f.dir) throw Exception('is a directory');
    return f;
  }

  Iterable<_Node> under(String path) {
    final p = _clean(path) == '/' ? '/' : '${_clean(path)}/';
    return _nodes.values.where((n) => n.path != '/' && n.path.startsWith(p));
  }

  List<_Node> children(String path) => [for (final n in under(path)) if (dirOf(n.path) == _clean(path)) n];

  List<_Node> list(String path) {
    if (!(find(path)?.dir ?? false)) throw Exception('file does not exist');
    return children(path);
  }

  int sizeOf(String path) => (find(path)?.size ?? 0) + under(path).fold<int>(0, (t, n) => t + n.size);

  /// Como o du -x: sem contar o outro disco montado dentro da pasta.
  int usageOf(String path) =>
      sizeOf(path) - (path == '/' || path == '/mnt' ? sizeOf(_storage) : 0);

  void mkdir(String path) => _parents('${_clean(path)}/x', DateTime.now());

  void write(String path, Uint8List? data, {int? size}) {
    _parents(path, DateTime.now());
    _nodes[path] = _Node(path, false, size ?? data?.length ?? 0, DateTime.now(), data);
  }

  void remove(String path) {
    final p = _clean(path);
    if (p == '/') throw Exception('permission denied');
    _nodes.removeWhere((k, _) => k == p || k.startsWith('$p/'));
  }

  void copy(String from, String to) {
    final src = [?find(from), ...under(from)];
    if (src.isEmpty) throw Exception('file does not exist');
    for (final n in src) {
      final np = _clean(to) + n.path.substring(_clean(from).length);
      _nodes[np] = _Node(np, n.dir, n.size, n.time, n.data);
    }
  }

  void move(String from, String to) {
    if (_clean(from) == _clean(to)) return;
    copy(from, to);
    remove(from);
  }

  List<_Mnt> mounts() {
    _Mnt m(String dev, String path, int size) {
      final used = usageOf(path);
      return (dev: dev, path: path, size: size, used: used, pct: used * 100 ~/ size);
    }

    return [m('/dev/nvme0n1p2', '/', 234 << 30), m('/dev/sda1', _storage, 1832 << 30)];
  }

  _Mnt mountOf(String path) => mounts()[path.startsWith(_storage) ? 1 : 0];
}

class _Ct {
  final String name, image, stack;
  final int? port;
  final double cpu; // %
  final int mem; // MiB
  final List<String> log;
  String state = 'running';
  DateTime since = DateTime.now().subtract(const Duration(days: 6, hours: 3));
  _Ct(this.name, this.image, this.stack, this.port, this.cpu, this.mem, this.log);

  /// Id fixo em hexadecimal, como os do Docker.
  late final String id = utf8.encode(name.padRight(32, name)).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

class _DemoDocker {
  final _cts = [
    _Ct('jellyfin', 'jellyfin/jellyfin:latest', 'media', 8096, 4.2, 612,
        ['[INF] Main: Jellyfin version: 10.11.4', '[INF] Startup complete 0:00:06.2', '[INF] Scan Media Library Completed']),
    _Ct('qbittorrent', 'lscr.io/linuxserver/qbittorrent:latest', 'media', 8080, 1.1, 188,
        ['[ls.io-init] done.', 'WebUI will be started shortly']),
    _Ct('homeassistant', 'ghcr.io/home-assistant/home-assistant:stable', 'home', 8123, 2.6, 486, [
      'INFO (MainThread) [homeassistant.core] Starting Home Assistant',
      'WARNING (MainThread) [homeassistant.components.sensor] Update took longer than 10 seconds',
    ]),
    _Ct('mosquitto', 'eclipse-mosquitto:2', 'home', 1883, 0.1, 9, ['mosquitto version 2.0.22 running']),
    _Ct('nextcloud', 'nextcloud:latest', 'nextcloud', 8081, 0.8, 274,
        ['AH00094: Command line: apache2 -D FOREGROUND', 'GET /status.php HTTP/1.1 200']),
    _Ct('nextcloud-db', 'mariadb:11', 'nextcloud', null, 0.5, 143, ['mariadbd: ready for connections.']),
    _Ct('portainer', 'portainer/portainer-ce:lts', 'portainer', 9443, 0.2, 48,
        ['starting Portainer', 'starting HTTPS server | bind_address=:9443']),
    _Ct('old-wiki', 'requarks/wiki:2', '', 3080, 0, 0, ['Error: connect ECONNREFUSED 127.0.0.1:5432'])
      ..state = 'exited'
      ..since = DateTime.now().subtract(const Duration(days: 41)),
  ];
  static const _image = 640 << 20, _rw = 12 << 20;
  var _images = 3, _volumes = 1, _build = 1840 << 20;

  (int, int) count() => (_cts.where((c) => c.state == 'running').length, _cts.length);
  Iterable<int> openPorts() => _cts.where((c) => c.state == 'running').map((c) => c.port).nonNulls;
  _Ct? find(String id) => _cts.where((c) => c.id == id || c.name == id).firstOrNull;

  (int, Object?) request(String method, String path) {
    final u = Uri.parse(path);
    final seg = u.pathSegments;
    if (u.path == '/containers/json') return (200, [for (final c in _cts) row(c)]);
    if (u.path == '/info') return (200, {'ServerVersion': '29.1.2', 'Containers': _cts.length, 'Images': 8 + _images});
    if (u.path == '/system/df') return (200, _df());
    if (method == 'POST' && seg.last == 'prune') return (200, {'SpaceReclaimed': _prune(seg.first)});
    if (seg.length == 3 && seg.first == 'containers') {
      final c = find(seg[1]);
      if (c == null) return (404, {'message': 'No such container: ${seg[1]}'});
      if (seg[2] == 'json') return (200, _inspect(c));
      c
        ..state = switch (seg[2]) { 'stop' || 'kill' => 'exited', 'pause' => 'paused', _ => 'running' }
        ..since = DateTime.now();
      return (204, null);
    }
    return (404, {'message': tr('Não disponível na demonstração')});
  }

  Map<String, dynamic> row(_Ct c) {
    final d = DateTime.now().difference(c.since);
    final ago = d.inDays > 0 ? '${d.inDays} days' : (d.inHours > 0 ? '${d.inHours} hours' : '${d.inMinutes} minutes');
    return {
      'Id': c.id,
      'Names': ['/${c.name}'],
      'Image': c.image,
      'State': c.state,
      'Status': switch (c.state) { 'running' => 'Up $ago', 'paused' => 'Up $ago (Paused)', _ => 'Exited (0) $ago ago' },
      'Created': c.since.millisecondsSinceEpoch ~/ 1000,
      'Labels': {
        if (c.stack.isNotEmpty) ...{'com.docker.compose.project': c.stack, 'com.docker.compose.service': c.name},
      },
      'Ports': [
        if (c.port != null && c.state != 'exited') {'PublicPort': c.port, 'PrivatePort': c.port, 'Type': 'tcp'},
      ],
    };
  }

  Map<String, dynamic> _inspect(_Ct c) => {
        'Id': c.id,
        'Name': '/${c.name}',
        'RestartCount': 0,
        'Config': {
          'Image': c.image,
          'Env': ['TZ=Etc/UTC', 'PUID=1000', 'PGID=1000'],
        },
        'State': {
          'Status': c.state,
          'Running': c.state == 'running',
          'ExitCode': 0,
          'StartedAt': c.since.toUtc().toIso8601String(),
        },
        'HostConfig': {
          'RestartPolicy': {'Name': 'unless-stopped'},
        },
        'NetworkSettings': {
          'Networks': {
            c.stack.isEmpty ? 'bridge' : '${c.stack}_default': {'IPAddress': '172.18.0.${2 + _cts.indexOf(c)}'},
          },
        },
        'Mounts': [
          {'Source': '${_DemoFs.home}/docker/${c.name}/config', 'Destination': '/config', 'RW': true},
        ],
      };

  Map<String, dynamic> _df() => {
        'LayersSize': (8 + _images) * _image,
        'Images': [
          for (var i = 0; i < 8 + _images; i++) {'Containers': i < 8 ? 1 : 0, 'Size': _image, 'SharedSize': 0},
        ],
        'Containers': [
          for (final c in _cts) {'State': c.state, 'SizeRw': _rw},
        ],
        'Volumes': [
          {
            'Name': 'nextcloud_data',
            'UsageData': {'Size': 2900 << 20, 'RefCount': 1},
          },
          if (_volumes > 0)
            {
              'Name': 'old-wiki_db',
              'UsageData': {'Size': 310 << 20, 'RefCount': 0},
            },
        ],
        'BuildCache': [
          if (_build > 0) {'Size': _build, 'InUse': false, 'Shared': false},
        ],
      };

  int _prune(String kind) {
    final int freed;
    switch (kind) {
      case 'containers':
        freed = _cts.where((c) => c.state == 'exited').length * _rw;
        _cts.removeWhere((c) => c.state == 'exited');
      case 'images':
        freed = _images * _image;
        _images = 0;
      case 'volumes':
        freed = _volumes * (310 << 20);
        _volumes = 0;
      default:
        freed = _build;
        _build = 0;
    }
    return freed;
  }

  String logs(String id, {int since = 0}) {
    final c = find(id);
    if (c == null || since > 0) return '';
    return [
      for (final (i, l) in c.log.indexed) '${c.since.add(Duration(seconds: i * 3)).toUtc().toIso8601String()} $l',
    ].join('\n');
  }

  Map<String, dynamic> stats(List<String> ids, Random rnd) => {
        for (final id in ids)
          if (find(id) case final c? when c.state == 'running')
            id: {
              'cpu': c.cpu * (0.6 + rnd.nextDouble() * 0.8),
              'mem': c.mem << 20,
              'memLimit': 16 << 30,
              'rx': c.mem * 913000,
              'tx': c.mem * 402000,
            },
      };
}

class _Unit {
  final String name, description;
  String active, sub;
  bool enabled;
  _Unit(String n, this.description, {this.active = 'active', this.sub = 'running', this.enabled = true})
      : name = '$n.service';
}

List<_Unit> _demoUnits() => [
      _Unit('ssh', 'OpenBSD Secure Shell server'),
      _Unit('docker', 'Docker Application Container Engine'),
      _Unit('cron', 'Regular background program processing daemon'),
      _Unit('smbd', 'Samba SMB Daemon'),
      _Unit('smartmontools', 'Self Monitoring and Reporting Technology (SMART) Daemon'),
      _Unit('systemd-journald', 'Journal Service'),
      _Unit('systemd-timesyncd', 'Network Time Synchronization'),
      _Unit('tailscaled', 'Tailscale node agent'),
      _Unit('backup', 'Daily backup', active: 'failed', sub: 'failed'),
      _Unit('bluetooth', 'Bluetooth service', active: 'inactive', sub: 'dead', enabled: false),
      _Unit('cups', 'CUPS Scheduler', active: 'inactive', sub: 'dead', enabled: false),
    ];

/// [ago] em minutos, do mais novo para o mais velho.
typedef _LogLine = ({int ago, int priority, String source, String unit, String text});

const List<_LogLine> _demoLog = [
  (ago: 4, priority: 6, source: 'sshd', unit: 'ssh.service', text: 'Accepted publickey for demo from 192.168.1.23 port 51514'),
  (ago: 11, priority: 6, source: 'CRON', unit: 'cron.service', text: '(demo) CMD (~/.local/share/clei/alerts.sh)'),
  (ago: 38, priority: 4, source: 'dockerd', unit: 'docker.service', text: 'Health check for container homeassistant error: context deadline exceeded'),
  (ago: 52, priority: 4, source: 'kernel', unit: '', text: 'CPU2: Core temperature above threshold, cpu clock throttled'),
  (ago: 190, priority: 3, source: 'backup.sh', unit: 'backup.service', text: 'rsync: connection unexpectedly closed (0 bytes received so far)'),
  (ago: 191, priority: 3, source: 'systemd', unit: 'backup.service', text: 'backup.service: Main process exited, code=exited, status=12/n/a'),
  (ago: 420, priority: 4, source: 'smartd', unit: 'smartmontools.service', text: 'Device: /dev/sda, 8 Reallocated sectors'),
  (ago: 700, priority: 6, source: 'systemd', unit: 'docker.service', text: 'Started Docker Application Container Engine.'),
  (ago: 1300, priority: 4, source: 'sshd', unit: 'ssh.service', text: 'Failed password for invalid user admin from 192.168.1.77 port 40122'),
  (ago: 2900, priority: 3, source: 'kernel', unit: '', text: 'usb 2-1: device descriptor read/64, error -71'),
  (ago: 5200, priority: 5, source: 'kernel', unit: '', text: 'EXT4-fs (sda1): mounted filesystem with ordered data mode'),
];

String _demoSmart() {
  String disk(String dev, String mnt, Map m) => '#disk $dev\n#mnt $mnt\n${jsonEncode(m)}\n#end\n';
  return disk('/dev/nvme0n1', '/', {
        'device': {'type': 'nvme'},
        'model_name': 'Demo NVMe 250GB',
        'serial_number': 'DEMO0001',
        'user_capacity': {'bytes': 250059350016},
        'smart_status': {'passed': true},
        'temperature': {'current': 43},
        'power_on_time': {'hours': 11820},
        'power_cycle_count': 96,
        'nvme_smart_health_information_log': {'percentage_used': 7, 'media_errors': 0},
      }) +
      disk('/dev/sda', '/mnt/storage', {
        'device': {'type': 'sat'},
        'model_name': 'Demo HDD 2TB',
        'serial_number': 'DEMO0002',
        'rotation_rate': 5400,
        'user_capacity': {'bytes': 2000398934016},
        'smart_status': {'passed': true},
        'temperature': {'current': 41},
        'power_on_time': {'hours': 30412},
        'power_cycle_count': 211,
        'ata_smart_attributes': {
          'table': [
            for (final (id, raw) in [(5, 8), (197, 0), (198, 0), (199, 0)])
              {
                'id': id,
                'value': 100,
                'raw': {'value': raw},
              },
          ],
        },
      });
}

String _demoAlerts() {
  String a(int id, int hoursAgo, int prio, String title, String msg) => jsonEncode({
        'id': 'demo$id',
        'event': 'message',
        'time': DateTime.now().subtract(Duration(hours: hoursAgo)).millisecondsSinceEpoch ~/ 1000,
        'title': title,
        'message': msg,
        'priority': prio,
      });
  return [
    a(1, 30, 3, tr('Alertas ativos em demo'), tr('Você vai receber um aviso quando algo precisar de atenção.')),
    a(2, 9, 4, tr('Container nextcloud parou'), tr('Saiu com código 1 em demo')),
    a(3, 8, 2, tr('Container nextcloud voltou'), tr('Rodando de novo em demo')),
  ].join('\n');
}

String _demoPage(int port) => '''
<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<style>body{font-family:sans-serif;margin:0;min-height:100vh;display:grid;place-items:center;background:#f4f6f8;color:#1f2328}
main{max-width:22rem;padding:2rem;text-align:center}h1{font-size:1.4rem}p{color:#656d76;line-height:1.5}</style></head>
<body><main><h1>${tr('Página de demonstração')}</h1>
<p>${tr('Aqui abriria a interface web que está na porta {0} do seu servidor, dentro do próprio app.', [port])}</p></main></body></html>''';
