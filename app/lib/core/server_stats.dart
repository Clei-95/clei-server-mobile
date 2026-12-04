import 'settings.dart';
import '../screens/files/fs.dart';

/// Script que roda no servidor (Linux) e imprime chave=valor.
/// Lê /proc/stat e a rede duas vezes (0,5 s) para calcular uso e velocidade.
const _script = r'''
LC_ALL=C
iface=$(ip route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
net() { [ -n "$iface" ] && echo "$(cat /sys/class/net/$iface/statistics/rx_bytes) $(cat /sys/class/net/$iface/statistics/tx_bytes)"; }
c1=$(head -1 /proc/stat); n1=$(net); sleep 0.5; c2=$(head -1 /proc/stat); n2=$(net)
echo "cpu1=$c1"; echo "cpu2=$c2"; echo "net1=$n1"; echo "net2=$n2"; echo "iface=$iface"
echo "cores=$(nproc 2>/dev/null || grep -c ^processor /proc/cpuinfo)"
echo "model=$(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2 | sed 's/^ *//')"
awk '/^(MemTotal|MemAvailable|SwapTotal|SwapFree):/{sub(":","",$1); print $1"="$2}' /proc/meminfo
echo "load=$(cut -d' ' -f1-3 /proc/loadavg)"
echo "uptime=$(cut -d' ' -f1 /proc/uptime)"
t=$(for z in /sys/class/thermal/thermal_zone*; do case "$(cat $z/type 2>/dev/null)" in x86_pkg_temp|cpu*|soc*|CPU*) cat $z/temp 2>/dev/null;; esac; done | sort -n | tail -1)
[ -z "$t" ] && t=$(for h in /sys/class/hwmon/hwmon*; do case "$(cat $h/name 2>/dev/null)" in coretemp|k10temp|zenpower|cpu_thermal) cat $h/temp1_input 2>/dev/null;; esac; done | sort -n | tail -1)
echo "temp=$t"
df -P -k -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs 2>/dev/null | awk 'NR>1 && $6 !~ /^\/(boot|snap)/ {print "disk="$6" "$3" "$2}'
if command -v docker >/dev/null 2>&1; then echo "docker=$(docker ps -q 2>/dev/null | wc -l) $(docker ps -aq 2>/dev/null | wc -l)"; fi
true
''';

class DiskUsage {
  final String mount;
  final int used, total; // bytes
  DiskUsage(this.mount, this.used, this.total);
  double get ratio => total == 0 ? 0 : used / total;
}

/// Uma leitura de hardware do servidor.
class ServerStats {
  final String model;
  final int cores;
  final double cpu; // 0..1
  final int memTotal, memUsed, swapTotal, swapUsed; // bytes
  final double? temp; // °C
  final List<double> load;
  final Duration uptime;
  final List<DiskUsage> disks;
  final double rxRate, txRate; // bytes/s
  final int? dockerRunning, dockerTotal;

  ServerStats({
    required this.model,
    required this.cores,
    required this.cpu,
    required this.memTotal,
    required this.memUsed,
    required this.swapTotal,
    required this.swapUsed,
    required this.temp,
    required this.load,
    required this.uptime,
    required this.disks,
    required this.rxRate,
    required this.txRate,
    required this.dockerRunning,
    required this.dockerTotal,
  });

  double get memRatio => memTotal == 0 ? 0 : memUsed / memTotal;

  static Future<ServerStats> fetch(ServerConfig s) async {
    final out = await RemoteFs(s).exec(_script);
    return parse(out);
  }

  static ServerStats parse(String out) {
    final kv = <String, String>{};
    final disks = <DiskUsage>[];
    for (final line in out.split('\n')) {
      final i = line.indexOf('=');
      if (i <= 0) continue;
      final k = line.substring(0, i).trim();
      final v = line.substring(i + 1).trim();
      if (k == 'disk') {
        final p = v.split(' ');
        if (p.length >= 3) {
          disks.add(DiskUsage(p[0], (int.tryParse(p[1]) ?? 0) * 1024, (int.tryParse(p[2]) ?? 0) * 1024));
        }
      } else {
        kv[k] = v;
      }
    }
    List<int> nums(String? s) =>
        (s ?? '').split(RegExp(r'\s+')).map(int.tryParse).whereType<int>().toList();

    // CPU: diferença entre as duas leituras de /proc/stat.
    var cpu = 0.0;
    final a = nums(kv['cpu1']?.replaceFirst('cpu', ''));
    final b = nums(kv['cpu2']?.replaceFirst('cpu', ''));
    if (a.length >= 4 && b.length == a.length) {
      int idle(List<int> x) => x[3] + (x.length > 4 ? x[4] : 0);
      final total = b.fold<int>(0, (s, v) => s + v) - a.fold<int>(0, (s, v) => s + v);
      final idleD = idle(b) - idle(a);
      if (total > 0) cpu = ((total - idleD) / total).clamp(0, 1);
    }

    final n1 = nums(kv['net1']), n2 = nums(kv['net2']);
    final rx = n1.length == 2 && n2.length == 2 ? (n2[0] - n1[0]) * 2.0 : 0.0;
    final tx = n1.length == 2 && n2.length == 2 ? (n2[1] - n1[1]) * 2.0 : 0.0;

    int kb(String k) => (int.tryParse(kv[k] ?? '') ?? 0) * 1024;
    final t = double.tryParse(kv['temp'] ?? '');
    final docker = nums(kv['docker']);

    return ServerStats(
      model: (kv['model'] ?? '').replaceAll(RegExp(r'\(R\)|\(TM\)|CPU '), '').replaceAll(RegExp(r'\s+'), ' ').trim(),
      cores: int.tryParse(kv['cores'] ?? '') ?? 0,
      cpu: cpu,
      memTotal: kb('MemTotal'),
      memUsed: kb('MemTotal') - kb('MemAvailable'),
      swapTotal: kb('SwapTotal'),
      swapUsed: kb('SwapTotal') - kb('SwapFree'),
      temp: t == null ? null : (t > 1000 ? t / 1000 : t),
      load: (kv['load'] ?? '').split(' ').map(double.tryParse).whereType<double>().toList(),
      uptime: Duration(seconds: (double.tryParse(kv['uptime'] ?? '') ?? 0).round()),
      disks: disks,
      rxRate: rx < 0 ? 0 : rx,
      txRate: tx < 0 ? 0 : tx,
      dockerRunning: docker.length == 2 ? docker[0] : null,
      dockerTotal: docker.length == 2 ? docker[1] : null,
    );
  }
}
