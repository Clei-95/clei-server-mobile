import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import '../i18n.dart';
import 'demo.dart';

/// Traduz erros comuns do SSH/rede para mensagens claras.
String friendlyError(Object e) {
  final m = e is PlatformException ? (e.message ?? e.code) : e.toString();
  final l = m.toLowerCase();
  if (l.contains('host_key_mismatch')) {
    return tr('A chave do servidor mudou! Pode ser um ataque ou o servidor foi reinstalado. Se for esperado, toque em "Esquecer" na edição do servidor.');
  }
  if (l.contains('unable to authenticate') || l.contains('no supported methods remain')) {
    return tr('Falha de autenticação SSH. Confira usuário e senha/chave na edição do servidor (ou ative o Tailscale SSH no servidor).');
  }
  if (l.contains('no such host') || l.contains('unknown host') || l.contains('lookup')) {
    return tr('Máquina não encontrada na tailnet. Confira o host na edição do servidor.\n({0})', [m]);
  }
  if (l.contains('connection refused')) return tr('Conexão recusada: o serviço não está escutando nessa porta.\n({0})', [m]);
  if (l.contains('timeout') || l.contains('deadline')) return tr('Tempo esgotado: a máquina está offline?\n({0})', [m]);
  // Mensagens do núcleo Go (escritas em português).
  if (l.contains('sem permissão no docker')) return tr('Sem permissão no Docker: adicione o usuário ao grupo docker');
  if (l.contains('não foi possível acessar o docker')) return tr('Não foi possível acessar o Docker.\n({0})', [m]);
  if (l.contains('não conectado à tailnet')) return tr('Não conectado à tailnet');
  if (l.contains('chave privada inválida')) return tr('Chave privada inválida.\n({0})', [m]);
  if (l.contains('sessão encerrada')) return tr('Sessão encerrada');
  if (m.contains('BACKUP_PASSWORD')) return tr('Senha errada (ou o arquivo foi alterado).');
  if (m.contains('BACKUP_NEWER')) return tr('Este backup foi feito por uma versão mais nova do app. Atualize o app e tente de novo.');
  if (m.contains('BACKUP_INVALID')) return tr('Este arquivo não é um backup do Clei Server.');
  if (m.contains('WEB_HTML')) {
    return tr('O servidor respondeu com uma página em vez do arquivo. Entre de novo no serviço e tente outra vez.');
  }
  if (m.contains('WEB_GONE')) return tr('A página foi fechada antes de terminar o download.');
  if (m.contains('WEB_INCOMPLETE')) return tr('O download foi interrompido antes do fim.');
  if (m.contains('WEB_UNSUPPORTED')) return tr('Este tipo de download não é suportado.');
  final http = RegExp(r'WEB_HTTP (\d+)').firstMatch(m);
  if (http != null) return tr('O servidor recusou o download (erro {0}).', [http[1]]);
  return m;
}

/// Estado da conexão com a tailnet.
class NetStatus {
  final String state; // Running, NeedsLogin, Starting, Stopped, Error...
  final String? authUrl;
  final List<String> ips;
  final String? error;

  const NetStatus(this.state, {this.authUrl, this.ips = const [], this.error});

  bool get running => state == 'Running';

  factory NetStatus.fromJson(String s) {
    final m = jsonDecode(s) as Map<String, dynamic>;
    return NetStatus(
      m['state'] as String? ?? 'Stopped',
      authUrl: m['authUrl'] as String?,
      ips: (m['ips'] as List?)?.cast<String>() ?? const [],
      error: m['error'] as String?,
    );
  }
}

/// Uma máquina da tailnet.
class TailnetPeer {
  final String name, dnsName, hostName, os;
  final List<String> ips;
  final bool online;
  final DateTime? lastSeen;

  TailnetPeer.fromJson(Map<String, dynamic> m)
      : name = m['name'] ?? '',
        dnsName = m['dnsName'] ?? '',
        hostName = m['hostName'] ?? '',
        os = m['os'] ?? '',
        ips = (m['ips'] as List?)?.cast<String>() ?? const [],
        online = m['online'] ?? false,
        lastSeen = m['lastSeen'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch((m['lastSeen'] as num).toInt() * 1000);
}

class SshResult {
  final int id;
  final String fingerprint;
  SshResult(this.id, this.fingerprint);
}

class RemoteFile {
  final String name, path, mode;
  final bool dir;
  final int size;
  final DateTime modTime;
  RemoteFile({
    required this.name,
    required this.path,
    required this.dir,
    this.size = 0,
    this.mode = '',
    required this.modTime,
  });
  RemoteFile.fromJson(Map<String, dynamic> m)
      : name = m['name'],
        path = m['path'],
        mode = m['mode'],
        dir = m['dir'],
        size = (m['size'] as num).toInt(),
        modTime = DateTime.fromMillisecondsSinceEpoch((m['modTime'] as num).toInt() * 1000);
}

/// Canal para o núcleo Go; as chamadas ao servidor da demonstração vão para o [DemoServer].
class _CoreChannel {
  static const _m = MethodChannel('clei/core');
  const _CoreChannel();

  Future<T?> invokeMethod<T>(String method, [Map<String, dynamic>? args]) async {
    if (!DemoServer.instance.handles(method, args)) return _m.invokeMethod<T>(method, args);
    return await DemoServer.instance.call(method, args!) as T?;
  }

  Future<Map<K, V>?> invokeMapMethod<K, V>(String method, [Map<String, dynamic>? args]) async =>
      (await invokeMethod<Map>(method, args))?.cast<K, V>();

  Future<List<T>?> invokeListMethod<T>(String method, [Map<String, dynamic>? args]) async =>
      (await invokeMethod<List>(method, args))?.cast<T>();
}

/// Acesso ao núcleo Go (tsnet + SSH + SFTP + proxy) via platform channels.
class CleiCore {
  CleiCore._();
  static final instance = CleiCore._();

  static const _m = _CoreChannel();
  static const _e = EventChannel('clei/events');

  late final Stream<Map> events = () {
    final c = StreamController<Map>.broadcast();
    _e.receiveBroadcastStream().listen((e) => c.add(Map<String, dynamic>.from(e as Map)), onError: c.addError);
    DemoServer.instance.events.listen(c.add);
    return c.stream;
  }();

  // ---- Tailnet ----
  Future<void> start({required String hostname, String authKey = '', String controlUrl = ''}) =>
      _m.invokeMethod('start', {'hostname': hostname, 'authKey': authKey, 'controlUrl': controlUrl});
  Future<void> stop() => _m.invokeMethod('stop');

  /// Máquinas da tailnet (online primeiro).
  Future<List<TailnetPeer>> peers() async {
    final s = await _m.invokeMethod<String>('peers');
    return (jsonDecode(s ?? '[]') as List).map((e) => TailnetPeer.fromJson(e)).toList();
  }
  Future<void> logout() => _m.invokeMethod('logout');
  static const _window = MethodChannel('clei/window');

  /// Bloqueia (ou libera) prints e a prévia na tela de apps recentes.
  Future<void> setSecureScreen(bool on) => _window.invokeMethod('setSecure', {'on': on});

  Future<String> diagnostics() async => await _m.invokeMethod<String>('diagnostics') ?? '';
  Future<void> clearDiagnostics() => _m.invokeMethod('clearDiagnostics');
  Future<bool> hadCrash() async => await _m.invokeMethod<bool>('hadCrash') ?? false;
  Future<NetStatus> status() async => NetStatus.fromJson(await _m.invokeMethod<String>('status') ?? '{}');

  // ---- Web / HTTP ----
  Future<String> startWebProxy(String target, {bool insecure = false}) async =>
      (await _m.invokeMethod<String>('startWebProxy', {'target': target, 'insecure': insecure}))!;
  Future<void> stopWebProxy(String url) => _m.invokeMethod('stopWebProxy', {'url': url});

  // ---- Arquivos nas páginas (WebView) ----
  /// Passa a avisar dos downloads da página com o evento `webDownload`.
  Future<void> webAttach(int view) => _window.invokeMethod('webAttach', {'view': view});

  /// Abre o seletor do Android. Devolve URIs content:// (vazio = desistiu).
  Future<List<String>> webPickFiles(List<String> accept, {bool multiple = false}) async =>
      await _window.invokeListMethod<String>('webPickFiles', {'accept': accept, 'multiple': multiple}) ?? const [];
  Future<void> webDownload(String url, String path, String transfer,
          {String userAgent = '', String referer = '', String mime = ''}) =>
      _m.invokeMethod('webDownload', {
        'url': url,
        'path': path,
        'transfer': transfer,
        'userAgent': userAgent,
        'referer': referer,
        'mime': mime,
      });
  Future<void> webDownloadBlob(int view, String url, String path, String transfer) =>
      _window.invokeMethod('webDownloadBlob', {'view': view, 'url': url, 'path': path, 'transfer': transfer});

  Future<Map<String, dynamic>> httpRequest(String method, String url,
      {Map<String, String>? headers, String body = '', bool insecure = false}) async {
    final r = await _m.invokeMethod<String>('httpRequest', {
      'method': method,
      'url': url,
      'headers': headers == null ? '' : jsonEncode(headers),
      'body': body,
      'insecure': insecure,
    });
    return jsonDecode(r!) as Map<String, dynamic>;
  }

  Future<int> ping(String host, int port) async =>
      (await _m.invokeMethod<num>('ping', {'host': host, 'port': port}))?.toInt() ?? -1;

  /// Ping com tempo limite curto (detectar se está na rede de casa).
  Future<int> pingMs(String host, int port, int timeoutMs) async =>
      (await _m.invokeMethod<num>('pingMs', {'host': host, 'port': port, 'timeout': timeoutMs}))?.toInt() ?? -1;

  /// Por onde uma conexão para [host] sai: 'local' ou 'tailnet'.
  Future<String> via(String host) async => await _m.invokeMethod<String>('via', {'host': host}) ?? 'local';

  /// Hosts que sempre vão direto pela rede local (sem a tailnet).
  Future<void> setLocalHosts(Iterable<String> hosts) =>
      _m.invokeMethod('setLocalHosts', {'hosts': hosts.where((h) => h.trim().isNotEmpty).join(',')});

  /// Procura máquinas com [port] aberta na rede do Wi-Fi. Erro 'NO_LAN' = sem rede local.
  Future<List<LanHost>> scanLan({int port = 22, int timeoutMs = 600}) async {
    final r = await _m.invokeMethod<String>('scanLan', {'port': port, 'timeout': timeoutMs});
    return [for (final e in jsonDecode(r ?? '[]') as List) LanHost.fromJson(e as Map)];
  }

  // ---- SSH ----
  Future<SshResult> sshOpen(SshTarget t, {required int cols, required int rows, String command = ''}) async {
    final r = await _m.invokeMapMethod<String, dynamic>(
        'sshOpen', {...t.toMap(), 'cols': cols, 'rows': rows, 'command': command});
    return SshResult((r!['id'] as num).toInt(), r['fingerprint'] as String? ?? '');
  }

  Future<void> sshWrite(int id, Uint8List data) => _m.invokeMethod('sshWrite', {'id': id, 'data': data});
  Future<void> sshResize(int id, int cols, int rows) =>
      _m.invokeMethod('sshResize', {'id': id, 'cols': cols, 'rows': rows});
  Future<void> sshClose(int id) => _m.invokeMethod('sshClose', {'id': id});

  // ---- SFTP ----
  Future<SshResult> sftpOpen(SshTarget t) async {
    final r = await _m.invokeMapMethod<String, dynamic>('sftpOpen', t.toMap());
    return SshResult((r!['id'] as num).toInt(), r['fingerprint'] as String? ?? '');
  }

  Future<String> sftpHome(int id) async => (await _m.invokeMethod<String>('sftpHome', {'id': id}))!;
  Future<List<RemoteFile>> sftpList(int id, String path) async {
    final s = await _m.invokeMethod<String>('sftpList', {'id': id, 'path': path});
    return (jsonDecode(s!) as List).map((e) => RemoteFile.fromJson(e)).toList();
  }

  Future<void> sftpDownload(int id, String remote, String local, String transfer) =>
      _m.invokeMethod('sftpDownload', {'id': id, 'remote': remote, 'local': local, 'transfer': transfer});
  Future<void> sftpUpload(int id, String local, String remote, String transfer) =>
      _m.invokeMethod('sftpUpload', {'id': id, 'local': local, 'remote': remote, 'transfer': transfer});
  /// Baixa para um temporário e move para Downloads/CleiServer (pasta pública).
  /// Devolve a URI do arquivo salvo.
  // ---- Alertas ----
  Future<String> httpGet(String url, {int timeout = 15}) async =>
      (await _m.invokeMethod<String>('httpGet', {'url': url, 'timeout': timeout})) ?? '';
  Future<void> alertsConfig(String json) => _m.invokeMethod('alertsConfig', {'json': json});

  // ---- Túneis SSH ----
  Future<int> forwardStart(int id, String host, int port, {int localPort = 0}) async =>
      ((await _m.invokeMethod<num>('forwardStart', {'id': id, 'host': host, 'port': port, 'localPort': localPort}))!)
          .toInt();
  Future<void> forwardTest(int id, String host, int port) =>
      _m.invokeMethod('forwardTest', {'id': id, 'host': host, 'port': port});
  Future<void> forwardStop(int port) => _m.invokeMethod('forwardStop', {'port': port});

  // ---- Cofre (Keystore + biometria) ----
  Future<bool> vaultExists() async => (await _m.invokeMethod<bool>('vaultExists')) ?? false;
  Future<void> vaultCreate() => _m.invokeMethod('vaultCreate');
  Future<void> vaultDelete() => _m.invokeMethod('vaultDelete');
  Future<String> vaultEncrypt(String data) async => (await _m.invokeMethod<String>('vaultEncrypt', {'data': data}))!;

  /// Lança [VaultAuthRequired] se a pessoa não se autenticou no último minuto.
  Future<String> vaultDecrypt(String data) async {
    try {
      return (await _m.invokeMethod<String>('vaultDecrypt', {'data': data}))!;
    } on PlatformException catch (e) {
      if ('${e.message}'.contains('AUTH_REQUIRED')) throw VaultAuthRequired();
      rethrow;
    }
  }

  Future<void> cancelTransfer(String transfer) => _m.invokeMethod('cancelTransfer', {'transfer': transfer});
  Future<void> taskNotify(int id, String title, String text, int percent, {bool done = false, bool error = false}) =>
      _m.invokeMethod('taskNotify',
          {'id': id, 'title': title, 'text': text, 'percent': percent, 'done': done, 'error': error});

  Future<String> sftpDownloadToDownloads(int id, String remote, String name, String transfer) async {
    final tmp = (await _m.invokeMethod<String>('tempDownloadPath'))!;
    await sftpDownload(id, remote, tmp, transfer);
    return saveToDownloads(tmp, name);
  }

  /// Move um temporário para Downloads/CleiServer. Devolve a URI.
  Future<String> saveToDownloads(String path, String name) async =>
      (await _m.invokeMethod<String>('saveToDownloads', {'path': path, 'name': name}))!;

  // ---- Atualização do app ----
  Future<String> tempPath() async => (await _m.invokeMethod<String>('tempDownloadPath'))!;
  Future<Map<String, dynamic>> updateInspect(String path) async =>
      Map<String, dynamic>.from((await _m.invokeMethod<Map>('updateInspect', {'path': path}))!);
  Future<String> updateSha256(String path) async => (await _m.invokeMethod<String>('updateSha256', {'path': path}))!;
  Future<bool> updateCanInstall() async => await _m.invokeMethod<bool>('updateCanInstall') ?? false;
  Future<void> updateOpenSettings() => _m.invokeMethod('updateOpenSettings');
  Future<void> updateInstall(String path) => _m.invokeMethod('updateInstall', {'path': path});

  Future<void> openFile(String uri, String name) => _m.invokeMethod('openFile', {'uri': uri, 'name': name});

  Future<void> sftpMkdir(int id, String path) => _m.invokeMethod('sftpMkdir', {'id': id, 'path': path});
  Future<void> sftpRemove(int id, String path) => _m.invokeMethod('sftpRemove', {'id': id, 'path': path});
  Future<void> sftpRename(int id, String from, String to) =>
      _m.invokeMethod('sftpRename', {'id': id, 'from': from, 'to': to});
  Future<Uint8List> sftpReadFile(int id, String path, {int max = 12 << 20}) async =>
      (await _m.invokeMethod<Uint8List>('sftpReadFile', {'id': id, 'path': path, 'max': max}))!;
  Future<String> sftpExec(int id, String cmd) async =>
      await _m.invokeMethod<String>('sftpExec', {'id': id, 'cmd': cmd}) ?? '';
  Future<void> sftpMove(int id, String from, String to) =>
      _m.invokeMethod('sftpMove', {'id': id, 'from': from, 'to': to});

  Future<void> sftpClose(int id) => _m.invokeMethod('sftpClose', {'id': id});

  // ---- Docker (API do Engine pelo túnel SSH da sessão SFTP) ----
  Future<(int, String)> dockerRequest(int id, String method, String path, {String body = ''}) async {
    final r = await _m.invokeMethod<String>('dockerRequest', {'id': id, 'method': method, 'path': path, 'body': body});
    final m = jsonDecode(r!) as Map<String, dynamic>;
    return ((m['status'] as num).toInt(), m['body'] as String? ?? '');
  }

  Future<String> dockerLogs(int id, String container, {int tail = 300, int since = 0}) async =>
      await _m.invokeMethod<String>('dockerLogs', {'id': id, 'container': container, 'tail': tail, 'since': since}) ??
      '';

  Future<Map<String, dynamic>> dockerStats(int id, List<String> ids) async =>
      jsonDecode(await _m.invokeMethod<String>('dockerStats', {'id': id, 'ids': ids.join(',')}) ?? '{}')
          as Map<String, dynamic>;

  /// Par de chaves Ed25519: (privada PEM, pública authorized_keys).
  Future<(String, String)> generateSshKey(String comment) async {
    final m = jsonDecode((await _m.invokeMethod<String>('generateSshKey', {'comment': comment}))!) as Map;
    return (m['private'] as String, m['public'] as String);
  }

  // ---- Backup das configurações ----
  Future<String> backupEncrypt(String data, String password) async =>
      (await _m.invokeMethod<String>('backupEncrypt', {'data': data, 'password': password}))!;
  Future<String> backupDecrypt(String file, String password) async =>
      (await _m.invokeMethod<String>('backupDecrypt', {'data': file, 'password': password}))!;

  // ---- Segundo plano / teclas de volume ----
  Future<void> terminalService(int count) => _window.invokeMethod('terminalService', {'count': count});
  Future<void> requestNotifications() => _window.invokeMethod('requestNotifications');
  Future<void> setVolumeKeys(bool on) => _window.invokeMethod('volumeKeys', {'on': on});

  final _volume = StreamController<String>.broadcast();
  /// "up" / "down" quando o terminal captura os botões de volume.
  Stream<String> get volumeKeys {
    _window.setMethodCallHandler((call) async {
      if (call.method == 'volumeKey') _volume.add('${call.arguments}');
    });
    return _volume.stream;
  }

  // ---- Arquivos do celular ----
  /// Acesso a todos os arquivos do armazenamento interno.
  Future<bool> storageGranted() async => await _window.invokeMethod<bool>('storageGranted') ?? false;
  Future<void> requestStorage() => _window.invokeMethod('requestStorage');

  /// Caminho temporário (cache) com o nome dado, para abrir/compartilhar.
  Future<String> cacheFilePath(String name) async =>
      (await _m.invokeMethod<String>('cacheFilePath', {'name': name}))!;
  Future<void> openLocal(String path) => _m.invokeMethod('openLocal', {'path': path});
  Future<void> shareFiles(List<String> paths) => _m.invokeMethod('shareFiles', {'paths': paths});
  Future<String> md5(String path) async => await _m.invokeMethod<String>('md5', {'path': path}) ?? '';

  /// [livre, total] em bytes do volume que contém [path].
  Future<List<int>> freeSpace(String path) async {
    final r = await _m.invokeListMethod<num>('freeSpace', {'path': path});
    return (r ?? const []).map((e) => e.toInt()).toList();
  }
}

/// Máquina encontrada na rede local.
class LanHost {
  final String ip, name;
  final int ms;
  LanHost(this.ip, this.name, this.ms);
  factory LanHost.fromJson(Map m) => LanHost('${m['ip']}', '${m['name'] ?? ''}', (m['ms'] as num?)?.toInt() ?? 0);
}

/// Dados de acesso SSH ao servidor.
class SshTarget {
  final String host, user, key, password, fingerprint;
  final int port;
  const SshTarget({
    required this.host,
    this.port = 22,
    required this.user,
    this.key = '',
    this.password = '',
    this.fingerprint = '',
  });

  Map<String, dynamic> toMap() => {
        'host': host,
        'port': port,
        'user': user,
        'key': key,
        'password': password,
        'fingerprint': fingerprint,
      };
}

class VaultAuthRequired implements Exception {
  @override
  String toString() => tr('Autentique-se para liberar as senhas.');
}
