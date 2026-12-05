import 'dart:convert';

import 'package:clei_mobile/core/docker.dart';
import 'package:clei_mobile/core/server_stats.dart';
import 'package:clei_mobile/core/settings.dart';
import 'package:clei_mobile/core/updates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('compareVersions', () {
    test('ordena pelo número, não pelo texto', () {
      expect(compareVersions('0.02.01', '0.02.00'), greaterThan(0));
      expect(compareVersions('0.01.19', '0.02.00'), lessThan(0));
      expect(compareVersions('0.01.10', '0.01.9'), greaterThan(0));
      expect(compareVersions('1.0.0', '0.99.99'), greaterThan(0));
    });
    test('zeros à esquerda e partes faltando contam como iguais', () {
      expect(compareVersions('0.02.00', '0.2.0'), 0);
      expect(compareVersions('1.0', '1.0.0'), 0);
      expect(compareVersions('v0.02.01', '0.02.01'), 0);
    });
  });

  group('AppRelease.fromJson', () {
    test('latest.json do release.ps1', () {
      final r = AppRelease.fromJson(jsonDecode('''
        {"version": "0.02.01", "file": "clei-server-0.02.01.apk", "sha256": "ABCDEF",
         "size": 12345, "notes": ["Um", "Dois"], "date": "2026-12-05T10:00:00"}'''));
      expect(r.version, '0.02.01');
      expect(r.sha256, 'abcdef');
      expect(r.size, 12345);
      expect(r.notes, ['Um', 'Dois']);
      expect(r.githubUrl,
          'https://github.com/Clei-95/clei-server-mobile/releases/download/v0.02.01/clei-server-0.02.01.apk');
    });
    test('notas como texto, vazias ou ausentes', () {
      expect(AppRelease.fromJson({'version': '1', 'file': 'a', 'notes': 'só uma'}).notes, ['só uma']);
      expect(AppRelease.fromJson({'version': '1', 'file': 'a', 'notes': ''}).notes, isEmpty);
      final r = AppRelease.fromJson({'version': '1', 'file': 'a'});
      expect(r.notes, isEmpty);
      expect(r.size, 0);
      expect(r.sha256, '');
    });
  });

  group('ServerStats.parse', () {
    const out = '''
cpu1=cpu  100 0 100 800 0 0 0 0 0 0
cpu2=cpu  150 0 150 900 0 0 0 0 0 0
net1=1000 2000
net2=3000 2500
iface=eth0
cores=4
model=Intel(R) Core(TM) i5-8500T CPU   @ 2.10GHz
MemTotal=8000000
MemAvailable=2000000
SwapTotal=1000
SwapFree=1000
load=0.50 0.40 0.30
uptime=3600.7
temp=45000
disk=/ 1000 4000
disk=/mnt/hd 3 4
docker=5 7
''';
    final s = ServerStats.parse(out);

    test('CPU pela diferença das duas leituras', () {
      // total +200, ocioso +100 -> 50%
      expect(s.cpu, closeTo(0.5, 1e-9));
    });
    test('rede em bytes/s (leituras a 0,5 s)', () {
      expect(s.rxRate, 4000);
      expect(s.txRate, 1000);
    });
    test('memória, swap, temperatura e uptime', () {
      expect(s.memTotal, 8000000 * 1024);
      expect(s.memUsed, 6000000 * 1024);
      expect(s.memRatio, closeTo(0.75, 1e-9));
      expect(s.swapUsed, 0);
      expect(s.temp, 45);
      expect(s.uptime, const Duration(seconds: 3601));
      expect(s.load, [0.5, 0.4, 0.3]);
    });
    test('modelo, discos e docker', () {
      expect(s.model, 'Intel Core i5-8500T @ 2.10GHz');
      expect(s.cores, 4);
      expect(s.disks.map((d) => d.mount), ['/', '/mnt/hd']);
      expect(s.disks.first.ratio, 0.25);
      expect(s.disks.first.total, 4000 * 1024);
      expect(s.dockerRunning, 5);
      expect(s.dockerTotal, 7);
    });
    test('saída vazia não quebra', () {
      final e = ServerStats.parse('');
      expect(e.cpu, 0);
      expect(e.temp, isNull);
      expect(e.disks, isEmpty);
      expect(e.dockerTotal, isNull);
      expect(e.rxRate, 0);
    });
  });

  group('DockerDiskUsage.fromJson', () {
    test('soma o que dá para liberar', () {
      final u = DockerDiskUsage.fromJson({
        'LayersSize': 1000,
        'Images': [
          {'Containers': 1, 'Size': 400, 'SharedSize': 0},
          {'Containers': 0, 'Size': 300, 'SharedSize': 100},
          {'Containers': 0, 'Size': 50, 'SharedSize': -1},
        ],
        'Containers': [
          {'State': 'running', 'SizeRw': 10},
          {'State': 'exited', 'SizeRw': 20},
        ],
        'Volumes': [
          {'Name': 'usado', 'UsageData': {'Size': 500, 'RefCount': 1}},
          {'Name': 'sobra', 'UsageData': {'Size': 70, 'RefCount': 0}},
          {'Name': 'desconhecido', 'UsageData': {'Size': -1, 'RefCount': 0}},
        ],
        'BuildCache': [
          {'Size': 30, 'InUse': false, 'Shared': false},
          {'Size': 40, 'InUse': true},
        ],
      });
      expect(u.images, 1000);
      expect(u.imagesFree, 250);
      expect(u.unusedImages, 2);
      expect(u.containers, 30);
      expect(u.containersFree, 20);
      expect(u.stoppedContainers, 1);
      expect(u.volumes, 570);
      expect(u.volumesFree, 70);
      expect(u.unusedVolumeNames, ['sobra', 'desconhecido']);
      expect(u.build, 70);
      expect(u.buildFree, 30);
      expect(u.total, 1000 + 30 + 570 + 70);
      expect(u.free, 250 + 20 + 70 + 30);
    });
    test('resposta vazia', () {
      final u = DockerDiskUsage.fromJson({});
      expect(u.total, 0);
      expect(u.free, 0);
    });
  });

  group('ServerConfig', () {
    test('JSON ida e volta (sem segredos)', () {
      final s = ServerConfig(name: 'Casa', host: 'cleiserver', sshPort: 2222, sshUser: 'eu', sshPassword: 'segredo')
        ..network = 'auto'
        ..lanHost = '192.168.1.10'
        ..alertTopic = 'abc'
        ..alertDisk = 80
        ..services.add(WebService(name: 'Portainer', url: 'https://cleiserver:9443'));
      final m = jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>;
      expect(jsonEncode(m), isNot(contains('segredo')));
      final b = ServerConfig.fromJson(m);
      expect(b.id, s.id);
      expect(b.name, 'Casa');
      expect(b.sshPort, 2222);
      expect(b.network, 'auto');
      expect(b.lanHost, '192.168.1.10');
      expect(b.alertTopic, 'abc');
      expect(b.alertDisk, 80);
      expect(b.services.single.url, 'https://cleiserver:9443');
      expect(b.onLan, isFalse);
    });
    test('config antiga sem rede vira tailnet', () {
      final b = ServerConfig.fromJson({'id': 'x', 'host': 'srv'});
      expect(b.name, 'srv');
      expect(b.network, 'tailnet');
      expect(b.localAddress, '');
      expect(b.activeHost, 'srv');
    });
    test('endereço ativo conforme o modo de rede', () {
      final s = ServerConfig(name: 'a', host: 'cleiserver')..lanHost = '192.168.1.10';
      expect(s.activeHost, 'cleiserver'); // tailnet
      s.network = 'auto';
      expect(s.activeHost, 'cleiserver'); // fora de casa
      expect(s.localAddress, '192.168.1.10');
      s.onLan = true;
      expect(s.activeHost, '192.168.1.10'); // em casa
      expect(s.sshTarget.host, '192.168.1.10');
      s.network = 'local';
      s.host = '192.168.1.20';
      expect(s.activeHost, '192.168.1.20');
      expect(s.localAddress, '192.168.1.20');
    });
  });

  test('Snippet.variables', () {
    expect(Snippet('docker logs -f {container} --tail {linhas} {container}').variables, ['container', 'linhas']);
    expect(Snippet('echo {nome do arquivo}').variables, ['nome do arquivo']);
    expect(Snippet('ls -la').variables, isEmpty);
  });
}
