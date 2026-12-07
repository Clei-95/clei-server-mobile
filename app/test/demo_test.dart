import 'dart:convert';
import 'dart:io';

import 'package:clei_mobile/core/alerts.dart';
import 'package:clei_mobile/core/core.dart';
import 'package:clei_mobile/core/demo.dart';
import 'package:clei_mobile/core/docker.dart';
import 'package:clei_mobile/core/server_stats.dart';
import 'package:clei_mobile/screens/files/fs.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A demonstração responde aos mesmos comandos que as telas mandam ao servidor.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final core = CleiCore.instance;
  final s = DemoServer.config()..hostFingerprint = 'SHA256:demo';
  final fs = RemoteFs(s);
  final native = <String>[];

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('clei/core'), (c) async {
      native.add(c.method);
      return null;
    });
  });
  setUp(() {
    DemoServer.instance.reset();
    native.clear();
  });
  tearDown(() => expect(native, isEmpty, reason: 'nada da demonstração pode ir para o núcleo'));

  test('painel: ping e hardware', () async {
    expect(await core.ping(s.host, 22), greaterThan(0));
    expect(await core.via(s.host), 'demo');
    final h = await ServerStats.fetch(s);
    expect(h.cpu, inInclusiveRange(0.05, 0.6));
    expect(h.memRatio, inInclusiveRange(0.3, 0.5));
    expect(h.disks.map((d) => d.mount), ['/', '/mnt/storage']);
    expect(h.disks.every((d) => d.ratio > 0 && d.ratio < 1), isTrue);
    expect(h.dockerRunning, 7);
    expect(h.dockerTotal, 8);
  });

  test('Docker: lista, ações e limpeza', () async {
    final d = Docker(s);
    final l = await d.list();
    expect(l.map((c) => c.id).toSet().length, l.length);
    final j = l.firstWhere((c) => c.name == 'jellyfin');
    expect(j.stack, 'media');
    await d.action(j.id, 'stop');
    expect((await d.list()).firstWhere((c) => c.name == 'jellyfin').running, isFalse);
    expect((await d.stats([j.id])), isEmpty);
    expect(await d.logs(j.id), contains('Jellyfin'));
    final u = await d.diskUsage();
    expect(await d.prune('images'), u.imagesFree);
    expect((await d.diskUsage()).imagesFree, 0);
  });

  test('arquivos: criar, ler, copiar, mover e apagar', () async {
    final home = await fs.home();
    expect((await fs.list(home)).map((f) => f.name), contains('notes.md'));
    await fs.copy('$home/docker', "$home/cópia d'água");
    expect((await fs.list("$home/cópia d'água/jellyfin")).single.name, 'compose.yaml');
    await fs.move('$home/notes.md', '$home/n.md');
    expect(utf8.decode(await fs.read('$home/n.md')), startsWith('# Homelab'));
    expect(await fs.stat('$home/notes.md'), isNull);
    final dir = (await fs.list(home)).firstWhere((f) => f.name == "cópia d'água");
    await fs.delete(dir);
    expect(await fs.stat(dir.path), isNull);
    expect(await fs.stat('$home/docker'), isNotNull);
    final sp = await fs.space('/mnt/storage/Movies');
    expect(sp[0], lessThan(sp[1]));

    final tmp = File('${Directory.systemTemp.createTempSync('clei').path}/a.txt')..writeAsStringSync('olá');
    await fs.use((id) => core.sftpUpload(id, tmp.path, '$home/a.txt', 't'));
    expect(utf8.decode(await fs.read('$home/a.txt')), 'olá');
  });

  test('sudo, serviços e logs do sistema', () async {
    await fs.exec('sudo -n systemctl restart backup.service');
    final units = jsonDecode(await fs.exec('systemctl list-units --type=service --all --no-pager -o json 2>/dev/null')) as List;
    expect(units.firstWhere((u) => u['unit'] == 'backup.service')['active'], 'active');
    final logs = await fs.exec("journalctl --no-pager -o json -p 3 -r -n 400 --since=-24h 2>&1; true");
    final l = const LineSplitter().convert(logs).map(jsonDecode).toList();
    expect(l, isNotEmpty);
    expect(l.every((e) => int.parse('${(e as Map)['PRIORITY']}') <= 3), isTrue);
  });

  test('alertas', () async => expect(await ServerAlerts.recent(s), hasLength(3)));

  test('terminal: comandos, apagar letra, container e sair', () async {
    final out = StringBuffer();
    String? closed;
    final sub = DemoServer.instance.events.listen((e) {
      if (e['type'] == 'term') out.write(utf8.decode(e['data'] as Uint8List));
      if (e['type'] == 'termClosed') closed = '${e['reason']}';
    });
    final id = (await core.sshOpen(s.sshTarget, cols: 80, rows: 24)).id;
    await Future.delayed(const Duration(milliseconds: 250));
    Future<String> type(String t) async {
      out.clear();
      await core.sshWrite(id, utf8.encode(t));
      await Future.delayed(const Duration(milliseconds: 10));
      return '$out';
    }

    expect(await type('cd docker\rpwd\r'), contains('/home/demo/docker'));
    expect(await type('whoamix\x7f\r'), contains('demo\r\n'));
    expect(await type('naoexiste\r'), contains('command not found'));
    expect(await type("${containerShellCommand('jellyfin')}\rwhoami\r"), contains('root\r\n'));
    await type('exit\r');
    expect(closed, isNull);
    await type('exit\r');
    expect(closed, startsWith('exit:'));
    await sub.cancel();
  });
}
