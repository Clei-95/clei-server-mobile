import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'core.dart';
import '../i18n.dart';

/// Um serviço web de um servidor (Portainer, Grafana, etc.).
class WebService {
  String name;
  String url; // ex.: https://meuservidor:9443
  bool insecure; // aceita certificado autoassinado
  String icon; // nome de ícone (ver serviceIcons em theme.dart)
  bool desktop; // abrir como site de desktop

  WebService({required this.name, required this.url, this.insecure = true, this.icon = 'web', this.desktop = false});

  Map<String, dynamic> toJson() =>
      {'name': name, 'url': url, 'insecure': insecure, 'icon': icon, 'desktop': desktop};
  factory WebService.fromJson(Map<String, dynamic> m) => WebService(
        name: m['name'] ?? '',
        url: m['url'] ?? '',
        insecure: m['insecure'] ?? true,
        icon: m['icon'] ?? 'web',
        desktop: m['desktop'] ?? false,
      );
}

/// Um servidor gerenciado pelo app (uma máquina da tailnet).
/// Túnel SSH salvo: porta do servidor acessível no celular em 127.0.0.1.
class TunnelConfig {
  String name;
  String remoteHost; // visto a partir do servidor (localhost = o próprio servidor)
  int remotePort;
  int localPort; // 0 = escolher uma livre
  bool web; // abrir no navegador do app
  TunnelConfig({required this.name, this.remoteHost = 'localhost', required this.remotePort, this.localPort = 0, this.web = true});

  String get key => '$remoteHost:$remotePort';
  Map<String, dynamic> toJson() =>
      {'name': name, 'remoteHost': remoteHost, 'remotePort': remotePort, 'localPort': localPort, 'web': web};
  factory TunnelConfig.fromJson(Map m) => TunnelConfig(
        name: m['name'] ?? '',
        remoteHost: m['remoteHost'] ?? 'localhost',
        remotePort: m['remotePort'] ?? 80,
        localPort: m['localPort'] ?? 0,
        web: m['web'] ?? true,
      );
}

class ServerConfig {
  final String id;
  String name; // nome exibido
  String host; // nome MagicDNS (ex.: meuservidor) ou IP 100.x
  int sshPort;
  String sshUser;
  String sshKey; // segredo: salvo à parte
  String sshPassword; // segredo: salvo à parte
  String hostFingerprint;
  List<WebService> services;
  String lastPath; // última pasta aberta no explorador
  bool useTmux; // terminal dentro do tmux: sessão sobrevive a quedas
  List<TunnelConfig> tunnels = [];
  // Alertas (ntfy no servidor + cron). Tópico vazio = desligado.
  String alertTopic = '';
  int alertPort = 8090;
  int alertDisk = 90; // % de uso
  int alertMem = 90;
  bool alertContainers = true;
  // Rede: 'tailnet' (pelo Tailscale), 'local' (só a rede de casa, [host] é o
  // endereço local) ou 'auto' (tenta [lanHost] na rede de casa e, se não achar,
  // usa [host] pela tailnet).
  String network = 'tailnet';
  String lanHost = '';

  /// Servidor de mentira do modo demonstração (ver demo.dart).
  static const demoHost = 'demo.clei';
  bool get isDemo => host == demoHost;

  /// Só em memória: no modo 'auto', se a última checagem achou o servidor na rede local.
  bool onLan = false;

  /// Endereço usado agora para conectar.
  String get activeHost => network == 'auto' && onLan && lanHost.isNotEmpty ? lanHost : host;

  /// Endereço que vai direto pela rede local (para o núcleo), ou vazio.
  String get localAddress => switch (network) {
        'local' => host,
        'auto' => lanHost,
        _ => '',
      };

  ServerConfig({
    String? id,
    required this.name,
    required this.host,
    this.sshPort = 22,
    this.sshUser = '',
    this.sshKey = '',
    this.sshPassword = '',
    this.hostFingerprint = '',
    this.lastPath = '',
    this.useTmux = true,
    List<WebService>? services,
  })  : id = id ?? _newId(),
        services = services ?? [];

  static String _newId() {
    final r = Random.secure();
    return List.generate(8, (_) => r.nextInt(16).toRadixString(16)).join();
  }

  SshTarget get sshTarget => SshTarget(
        host: activeHost,
        port: sshPort,
        user: sshUser,
        key: sshKey,
        password: sshPassword,
        fingerprint: hostFingerprint,
      );

  /// Sem segredos (esses vão em entradas separadas do armazenamento seguro).
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'host': host,
        'sshPort': sshPort,
        'sshUser': sshUser,
        'hostFingerprint': hostFingerprint,
        'lastPath': lastPath,
        'useTmux': useTmux,
        'network': network,
        'lanHost': lanHost,
        'services': services.map((s) => s.toJson()).toList(),
        'tunnels': tunnels.map((t) => t.toJson()).toList(),
        'alerts': {
          'topic': alertTopic,
          'port': alertPort,
          'disk': alertDisk,
          'mem': alertMem,
          'containers': alertContainers,
        },
      };

  factory ServerConfig.fromJson(Map<String, dynamic> m) => ServerConfig(
        id: m['id'],
        name: m['name'] ?? m['host'] ?? '',
        host: m['host'] ?? '',
        sshPort: m['sshPort'] ?? 22,
        sshUser: m['sshUser'] ?? '',
        hostFingerprint: m['hostFingerprint'] ?? '',
        lastPath: m['lastPath'] ?? '',
        useTmux: m['useTmux'] ?? true,
        services: ((m['services'] as List?) ?? [])
            .map((e) => WebService.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      )
        ..tunnels = ((m['tunnels'] as List?) ?? []).map((e) => TunnelConfig.fromJson(e as Map)).toList()
        ..alertTopic = (m['alerts'] as Map?)?['topic'] ?? ''
        ..alertPort = (m['alerts'] as Map?)?['port'] ?? 8090
        ..alertDisk = (m['alerts'] as Map?)?['disk'] ?? 90
        ..alertMem = (m['alerts'] as Map?)?['mem'] ?? 90
        ..alertContainers = (m['alerts'] as Map?)?['containers'] ?? true
        ..network = m['network'] ?? 'tailnet'
        ..lanHost = m['lanHost'] ?? '';
}

/// Comando salvo. [serverId] nulo = vale para todos os servidores.
/// Variáveis no formato {nome} são perguntadas antes de rodar.
class Snippet {
  String cmd;
  String? serverId;
  Snippet(this.cmd, [this.serverId]);
  Map<String, dynamic> toJson() => {'cmd': cmd, if (serverId != null) 'server': serverId};
  factory Snippet.fromJson(Map m) => Snippet(m['cmd'] ?? '', m['server']);
  List<String> get variables =>
      RegExp(r'\{([A-Za-z0-9_À-ú ]+)\}').allMatches(cmd).map((m) => m.group(1)!).toSet().toList();
}

/// Teclas disponíveis para a barra do terminal (id → rótulo).
const defaultKeyBar = [
  'esc', 'ctrl', 'alt', 'tab', 'up', 'down', 'left', 'right', '/', '-', '|', '~', '*', '\$', '&', '>', //
  'home', 'end', 'pgup', 'pgdn', '^c', '^d', '^z', '^l',
];

/// Configurações do app, guardadas no armazenamento seguro (Keystore).
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final instance = AppSettings._();

  static const _storage = FlutterSecureStorage(aOptions: AndroidOptions());

  String deviceName = 'clei-mobile';
  String controlUrl = ''; // vazio = Tailscale oficial; ou URL do Headscale
  /// false = modo só rede local: o app não entra na tailnet.
  bool useTailscale = true;
  bool biometricEnabled = false; // opt-in nas Configurações
  bool vaultEnabled = false; // senhas/chaves cifradas no Keystore, liberadas pela biometria

  /// Cofre ainda fechado: as senhas não foram carregadas (falta autenticar).
  bool secretsLocked = false;
  final Map<String, String> _vaultBlobs = {}; // id do servidor -> segredo cifrado
  final Map<String, String> _savedSecrets = {}; // último segredo gravado (evita recifrar à toa)
  bool blockScreenshots = false; // liberado durante o desenvolvimento
  /// Procurar versão nova do app (no GitHub) ao abrir.
  bool updateCheck = true;

  /// Assistente de primeiro uso concluído (ou pulado).
  bool setupDone = false;
  int lockAfterSeconds = 30;
  String themeMode = 'system'; // system | light | dark
  String language = 'system'; // system | pt | en
  double terminalFontSize = 13;
  String terminalTheme = 'auto'; // 'auto' segue o tema do app; senão id em terminal_themes.dart
  List<Snippet> snippets = [
    Snippet('htop'),
    Snippet('docker ps'),
    Snippet('df -h'),
    Snippet('free -h'),
    Snippet('docker logs -f --tail 100 {container}'),
    Snippet('sudo apt update && sudo apt upgrade'),
  ];
  List<String> keyBar = List.of(defaultKeyBar);
  String volumeUp = 'esc'; // ação do volume +: none | id de tecla da barra
  String volumeDown = 'ctrl';
  String terminalFont = 'CascadiaMono';
  bool bellVibrate = true;
  bool autoReconnect = true;

  List<ServerConfig> servers = [];
  String? activeId;

  // Explorador: abas abertas ({fs: 'local' | id do servidor, path}),
  // favoritos ({fs, path, name}) e preferências de visualização.
  List<Map<String, String>> explorerTabs = [];
  int explorerIndex = 0;
  List<Map<String, String>> bookmarks = [];
  bool explorerGrid = false;
  bool explorerHidden = false;
  String explorerSort = 'name';

  ServerConfig? get active {
    if (servers.isEmpty) return null;
    return servers.firstWhere((s) => s.id == activeId, orElse: () => servers.first);
  }

  Future<void> setActive(ServerConfig s) async {
    activeId = s.id;
    await save();
  }

  static List<Map<String, String>> _maps(Object? v) => ((v as List?) ?? [])
      .map((e) => Map<String, String>.from((e as Map).map((k, v) => MapEntry('$k', '$v'))))
      .toList();

  /// Preferências que valem em qualquer aparelho (também vão no backup).
  Map<String, dynamic> prefs() => {
        'controlUrl': controlUrl,
        'useTailscale': useTailscale,
        'lockAfterSeconds': lockAfterSeconds,
        'blockScreenshots': blockScreenshots,
        'updateCheck': updateCheck,
        'themeMode': themeMode,
        'language': language,
        'terminalFontSize': terminalFontSize,
        'terminalTheme': terminalTheme,
        'snippets2': snippets.map((e) => e.toJson()).toList(),
        'keyBar': keyBar,
        'volumeUp': volumeUp,
        'volumeDown': volumeDown,
        'terminalFont': terminalFont,
        'bellVibrate': bellVibrate,
        'autoReconnect': autoReconnect,
        'bookmarks': bookmarks,
        'explorerGrid': explorerGrid,
        'explorerHidden': explorerHidden,
        'explorerSort': explorerSort,
      };

  /// Aplica as preferências de [prefs]; o que faltar volta ao padrão.
  void applyPrefs(Map m) {
    controlUrl = m['controlUrl'] ?? '';
    useTailscale = m['useTailscale'] ?? true;
    lockAfterSeconds = m['lockAfterSeconds'] ?? 30;
    blockScreenshots = m['blockScreenshots'] ?? false;
    updateCheck = m['updateCheck'] ?? true;
    themeMode = m['themeMode'] ?? 'system';
    language = m['language'] ?? 'system';
    terminalFontSize = (m['terminalFontSize'] as num?)?.toDouble() ?? 13;
    terminalTheme = m['terminalTheme'] ?? 'auto';
    if (m['snippets2'] is List) {
      snippets = (m['snippets2'] as List).map((e) => Snippet.fromJson(e as Map)).toList();
    } else if (m['snippets'] is List) {
      snippets = (m['snippets'] as List).cast<String>().map(Snippet.new).toList();
    }
    if (m['keyBar'] is List) keyBar = List<String>.from(m['keyBar'] as List);
    volumeUp = m['volumeUp'] ?? 'esc';
    volumeDown = m['volumeDown'] ?? 'ctrl';
    terminalFont = m['terminalFont'] ?? 'CascadiaMono';
    bellVibrate = m['bellVibrate'] ?? true;
    autoReconnect = m['autoReconnect'] ?? true;
    bookmarks = _maps(m['bookmarks']);
    explorerGrid = m['explorerGrid'] ?? false;
    explorerHidden = m['explorerHidden'] ?? false;
    explorerSort = m['explorerSort'] ?? 'name';
  }

  Future<void> load() async {
    final raw = await _storage.read(key: 'settings');
    if (raw != null) {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      deviceName = m['deviceName'] ?? deviceName;
      applyPrefs(m);
      biometricEnabled = m['biometricEnabled'] ?? false;
      vaultEnabled = m['vaultEnabled'] ?? false;
      setupDone = m['setupDone'] ?? false;
      activeId = m['activeId'];
      explorerTabs = _maps(m['explorerTabs']);
      explorerIndex = m['explorerIndex'] ?? 0;
      servers = ((m['servers'] as List?) ?? [])
          .map((e) => ServerConfig.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      if (m.containsKey('serverHost') && servers.isEmpty) {
        await _migrateSingleServer(m);
      }
      // Quem já usava o app antes do assistente não passa por ele.
      if (hasRealServers) setupDone = true;
    }
    for (final s in servers) {
      if (vaultEnabled) {
        final blob = await _storage.read(key: 'vault_${s.id}');
        if (blob != null) {
          _vaultBlobs[s.id] = blob;
          secretsLocked = true;
        }
        continue;
      }
      final sec = await _storage.read(key: 'secret_${s.id}');
      if (sec != null) _applySecret(s, sec);
    }
    notifyListeners();
  }

  void _applySecret(ServerConfig s, String json) {
    final j = jsonDecode(json) as Map<String, dynamic>;
    s.sshKey = j['key'] ?? '';
    s.sshPassword = j['password'] ?? '';
    _savedSecrets[s.id] = json;
  }

  String _secretJson(ServerConfig s) => jsonEncode({'key': s.sshKey, 'password': s.sshPassword});

  /// Abre o cofre (logo depois da biometria). Lança [VaultAuthRequired] se a
  /// autenticação não valeu para o Keystore (ex.: rosto "fraco").
  Future<void> unlockSecrets() async {
    if (!secretsLocked) return;
    for (final s in servers) {
      final blob = _vaultBlobs[s.id];
      if (blob != null) _applySecret(s, await CleiCore.instance.vaultDecrypt(blob));
    }
    secretsLocked = false;
    notifyListeners();
  }

  /// O cofre ficou inutilizável (ex.: bloqueio de tela removido): segue sem as senhas.
  Future<void> resetVault() async {
    for (final s in servers) {
      await _storage.delete(key: 'vault_${s.id}');
    }
    _vaultBlobs.clear();
    _savedSecrets.clear();
    secretsLocked = false;
    vaultEnabled = false;
    await CleiCore.instance.vaultDelete().catchError((_) {});
    await save();
  }

  /// Liga/desliga a proteção das senhas pela biometria (com o cofre aberto).
  Future<void> setVault(bool on) async {
    if (secretsLocked) throw StateError(tr('cofre fechado'));
    if (on) await CleiCore.instance.vaultCreate();
    vaultEnabled = on;
    _savedSecrets.clear();
    await save();
    if (!on) {
      for (final s in servers) {
        await _storage.delete(key: 'vault_${s.id}');
      }
      _vaultBlobs.clear();
      await CleiCore.instance.vaultDelete().catchError((_) {});
    }
  }

  /// Migra o formato antigo (um servidor só, até 0.01.03).
  Future<void> _migrateSingleServer(Map<String, dynamic> m) async {
    final host = m['serverHost'] as String? ?? '';
    final user = m['sshUser'] as String? ?? '';
    final services =
        ((m['services'] as List?) ?? []).map((e) => WebService.fromJson(Map<String, dynamic>.from(e))).toList();
    final s = ServerConfig(
      name: host,
      host: host,
      sshPort: m['sshPort'] ?? 22,
      sshUser: user,
      sshKey: await _storage.read(key: 'sshKey') ?? '',
      sshPassword: await _storage.read(key: 'sshPassword') ?? '',
      hostFingerprint: host == m['serverHost'] ? (m['hostFingerprint'] ?? '') : '',
      services: services,
    );
    servers = [s];
    activeId = s.id;
    await save();
    await _storage.delete(key: 'sshKey');
    await _storage.delete(key: 'sshPassword');
  }

  /// Informa ao núcleo quais endereços vão direto pela rede local.
  Future<void> syncLocalHosts() =>
      CleiCore.instance.setLocalHosts(servers.map((s) => s.localAddress)).catchError((_) {});

  Future<void> save() async {
    syncLocalHosts();
    await _storage.write(
      key: 'settings',
      value: jsonEncode({
        'deviceName': deviceName,
        ...prefs(),
        'biometricEnabled': biometricEnabled,
        'vaultEnabled': vaultEnabled,
        'setupDone': setupDone,
        'activeId': activeId,
        'explorerTabs': explorerTabs,
        'explorerIndex': explorerIndex,
        'servers': servers.map((s) => s.toJson()).toList(),
      }),
    );
    // Com o cofre fechado as senhas não estão na memória: não sobrescreve nada.
    if (!secretsLocked) {
      for (final s in servers) {
        final json = _secretJson(s);
        if (_savedSecrets[s.id] == json) continue;
        if (vaultEnabled) {
          final blob = await CleiCore.instance.vaultEncrypt(json);
          await _storage.write(key: 'vault_${s.id}', value: blob);
          _vaultBlobs[s.id] = blob;
          await _storage.delete(key: 'secret_${s.id}');
        } else {
          await _storage.write(key: 'secret_${s.id}', value: json);
        }
        _savedSecrets[s.id] = json;
      }
    }
    notifyListeners();
  }

  Future<void> addServer(ServerConfig s) async {
    servers.add(s);
    activeId ??= s.id;
    if (servers.length == 1) activeId = s.id;
    await save();
  }

  Future<void> _forget(ServerConfig s) async {
    await _storage.delete(key: 'secret_${s.id}');
    await _storage.delete(key: 'vault_${s.id}');
    _vaultBlobs.remove(s.id);
    _savedSecrets.remove(s.id);
  }

  /// Troca a lista de servidores (importação), esquecendo as senhas dos que saíram.
  Future<void> replaceServers(List<ServerConfig> list, {String? active}) async {
    final keep = {for (final s in list) s.id};
    final gone = servers.where((s) => !keep.contains(s.id)).toList();
    servers = list;
    if (active != null && keep.contains(active)) activeId = active;
    if (!keep.contains(activeId)) activeId = list.isEmpty ? null : list.first.id;
    await save();
    for (final s in gone) {
      await _forget(s);
    }
  }

  Future<void> removeServer(ServerConfig s) async {
    servers.removeWhere((x) => x.id == s.id);
    await _forget(s);
    if (activeId == s.id) activeId = servers.isEmpty ? null : servers.first.id;
    await save();
  }

  bool get hasRealServers => servers.any((s) => !s.isDemo);

  /// Só entra na tailnet sozinho depois que a pessoa passou pelo primeiro uso.
  bool get autoConnect => useTailscale && (setupDone || hasRealServers);

  /// Salva o fingerprint do servidor no primeiro acesso (TOFU).
  Future<void> trustFingerprint(ServerConfig s, String fp) async {
    if (s.hostFingerprint.isEmpty && fp.isNotEmpty) {
      s.hostFingerprint = fp;
      await save();
    }
  }
}
