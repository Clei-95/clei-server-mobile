import 'dart:convert';

import '../screens/files/fs.dart';
import 'core.dart';
import 'settings.dart';
import '../i18n.dart';

class ContainerPort {
  final int? public;
  final int private;
  final String type;
  ContainerPort(this.public, this.private, this.type);
  @override
  String toString() => public == null ? '$private/$type' : '$public→$private/$type';
}

/// Um container da lista (GET /containers/json).
class DockerContainer {
  final String id, name, image, state, status;
  final String? stack, service;
  final DateTime created;
  final List<ContainerPort> ports;

  DockerContainer.fromJson(Map<String, dynamic> m)
      : id = m['Id'] ?? '',
        name = (((m['Names'] as List?) ?? ['/?']).first as String).replaceFirst('/', ''),
        image = m['Image'] ?? '',
        state = m['State'] ?? '',
        status = m['Status'] ?? '',
        stack = (m['Labels'] as Map?)?['com.docker.compose.project'],
        service = (m['Labels'] as Map?)?['com.docker.compose.service'],
        created = DateTime.fromMillisecondsSinceEpoch(((m['Created'] as num?) ?? 0).toInt() * 1000),
        ports = _ports(m['Ports']);

  static List<ContainerPort> _ports(Object? v) {
    final seen = <String>{};
    final out = <ContainerPort>[];
    for (final p in (v as List?) ?? []) {
      final cp = ContainerPort((p['PublicPort'] as num?)?.toInt(), (p['PrivatePort'] as num?)?.toInt() ?? 0,
          p['Type'] ?? 'tcp');
      if (seen.add(cp.toString())) out.add(cp);
    }
    out.sort((a, b) => (a.public ?? 99999).compareTo(b.public ?? 99999));
    return out;
  }

  bool get running => state == 'running';
  bool get paused => state == 'paused';
  String get shortId => id.length > 12 ? id.substring(0, 12) : id;
}

class ContainerStats {
  final double cpu; // % (100 = um núcleo)
  final int mem, memLimit, rx, tx;
  ContainerStats.fromJson(Map<String, dynamic> m)
      : cpu = (m['cpu'] as num?)?.toDouble() ?? 0,
        mem = (m['mem'] as num?)?.toInt() ?? 0,
        memLimit = (m['memLimit'] as num?)?.toInt() ?? 0,
        rx = (m['rx'] as num?)?.toInt() ?? 0,
        tx = (m['tx'] as num?)?.toInt() ?? 0;
}

class DockerError implements Exception {
  final String message;
  DockerError(this.message);
  @override
  String toString() => message;
}

/// Acesso ao Docker de um servidor, pela conexão SSH compartilhada.
class Docker {
  final ServerConfig server;
  Docker(this.server);
  final _core = CleiCore.instance;

  Future<T> _use<T>(Future<T> Function(int id) op) => SftpPool.instance.use(server, op);

  Future<dynamic> _json(String method, String path, {String body = ''}) async {
    final (st, b) = await _use((id) => _core.dockerRequest(id, method, path, body: body));
    if (st >= 300) {
      String msg = b;
      try {
        msg = (jsonDecode(b) as Map)['message'] ?? b;
      } catch (_) {}
      throw DockerError(msg.trim().isEmpty ? tr('Docker respondeu {0}', [st]) : msg.trim());
    }
    return b.isEmpty ? null : jsonDecode(b);
  }

  Future<List<DockerContainer>> list() async {
    final l = await _json('GET', '/containers/json?all=1') as List;
    return l.map((e) => DockerContainer.fromJson(Map<String, dynamic>.from(e))).toList();
  }

  Future<Map<String, dynamic>> inspect(String id) async =>
      Map<String, dynamic>.from(await _json('GET', '/containers/$id/json'));

  /// start | stop | restart | pause | unpause
  Future<void> action(String id, String action) => _json('POST', '/containers/$id/$action');

  Future<String> logs(String id, {int tail = 300, int since = 0}) =>
      _use((sid) => _core.dockerLogs(sid, id, tail: tail, since: since));

  Future<Map<String, ContainerStats>> stats(List<String> ids) async {
    if (ids.isEmpty) return {};
    final m = await _use((sid) => _core.dockerStats(sid, ids));
    return m.map((k, v) => MapEntry(k, ContainerStats.fromJson(Map<String, dynamic>.from(v))));
  }

  Future<Map<String, dynamic>> info() async => Map<String, dynamic>.from(await _json('GET', '/info'));

  /// Uso de disco do Docker (GET /system/df).
  Future<DockerDiskUsage> diskUsage() async =>
      DockerDiskUsage.fromJson(Map<String, dynamic>.from(await _json('GET', '/system/df')));

  /// Limpa: containers | images | build | volumes. Devolve os bytes liberados.
  Future<int> prune(String kind) async {
    final path = switch (kind) {
      'containers' => '/containers/prune',
      // Todas as imagens sem container (não só as "dangling").
      'images' => '/images/prune?filters=${Uri.encodeComponent('{"dangling":["false"]}')}',
      'build' => '/build/prune?all=true',
      // "all": também volumes com nome (API 1.42+).
      'volumes' => '/volumes/prune?filters=${Uri.encodeComponent('{"all":["true"]}')}',
      _ => throw ArgumentError(kind),
    };
    final r = await _json('POST', path);
    return ((r is Map ? r['SpaceReclaimed'] : null) as num?)?.toInt() ?? 0;
  }
}

String containerShellCommand(String name) =>
    "docker exec -it ${shQ(name)} sh -c 'command -v bash >/dev/null && exec bash || exec sh'";

/// Resumo do GET /system/df: total e quanto dá para liberar por tipo.
class DockerDiskUsage {
  final int images, imagesFree, containers, containersFree, volumes, volumesFree, build, buildFree;
  final int unusedImages, stoppedContainers, unusedVolumes;
  final List<String> unusedVolumeNames;
  DockerDiskUsage._(this.images, this.imagesFree, this.containers, this.containersFree, this.volumes, this.volumesFree,
      this.build, this.buildFree, this.unusedImages, this.stoppedContainers, this.unusedVolumes, this.unusedVolumeNames);

  int get total => images + containers + volumes + build;
  int get free => imagesFree + containersFree + volumesFree + buildFree;

  factory DockerDiskUsage.fromJson(Map<String, dynamic> m) {
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    var imgFree = 0, unusedImg = 0;
    for (final i in (m['Images'] as List?) ?? const []) {
      if (n(i['Containers']) == 0) {
        unusedImg++;
        final shared = n(i['SharedSize']);
        imgFree += (n(i['Size']) - (shared > 0 ? shared : 0)).clamp(0, 1 << 62);
      }
    }
    var ct = 0, ctFree = 0, stopped = 0;
    for (final c in (m['Containers'] as List?) ?? const []) {
      ct += n(c['SizeRw']);
      if (c['State'] != 'running') {
        stopped++;
        ctFree += n(c['SizeRw']);
      }
    }
    var vol = 0, volFree = 0;
    final unusedVol = <String>[];
    for (final v in (m['Volumes'] as List?) ?? const []) {
      final u = v['UsageData'] as Map?;
      final size = n(u?['Size']).clamp(0, 1 << 62);
      vol += size;
      if (n(u?['RefCount']) == 0) {
        volFree += size;
        unusedVol.add('${v['Name']}');
      }
    }
    var b = 0, bFree = 0;
    for (final c in (m['BuildCache'] as List?) ?? const []) {
      b += n(c['Size']);
      if (c['InUse'] != true && c['Shared'] != true) bFree += n(c['Size']);
    }
    return DockerDiskUsage._(n(m['LayersSize']), imgFree, ct, ctFree, vol, volFree, b, bFree, unusedImg, stopped,
        unusedVol.length, unusedVol);
  }
}
