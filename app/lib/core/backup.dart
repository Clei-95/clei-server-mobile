import 'dart:convert';
import 'dart:typed_data';

import 'alerts.dart';
import 'core.dart';
import 'service_icons.dart';
import 'settings.dart';

/// Conteúdo (já decifrado) de um backup das configurações.
///
/// O arquivo é cifrado pelo núcleo Go (core/backup.go) com a senha escolhida.
/// Ficam de fora: o login do Tailscale, o bloqueio por biometria e o cofre,
/// que são de cada aparelho, e o servidor da demonstração.
class Backup {
  final List<ServerConfig> servers;
  final Map<String, dynamic> prefs;
  final Map<String, Uint8List> icons; // 'file:...' -> imagem
  final String? activeId;
  final DateTime? created;
  final bool hasSecrets;
  Backup(this.servers, this.prefs, this.icons, this.activeId, this.created, this.hasSecrets);

  static Map<String, dynamic> build(AppSettings st, {required bool secrets, Map<String, Uint8List> icons = const {}}) => {
        'created': DateTime.now().toIso8601String(),
        'secrets': secrets,
        'activeId': st.activeId,
        'prefs': st.prefs(),
        'servers': [
          for (final s in st.servers)
            if (!s.isDemo)
              {
                ...s.toJson(),
                if (secrets) 'secret': {'key': s.sshKey, 'password': s.sshPassword},
              },
        ],
        'icons': {for (final e in icons.entries) e.key: base64.encode(e.value)},
      };

  factory Backup.parse(String json) {
    try {
      final m = jsonDecode(json) as Map<String, dynamic>;
      final servers = <ServerConfig>[];
      for (final e in m['servers'] as List) {
        final j = Map<String, dynamic>.from(e as Map);
        final sec = j['secret'] as Map?;
        servers.add(ServerConfig.fromJson(j)
          ..sshKey = sec?['key'] ?? ''
          ..sshPassword = sec?['password'] ?? '');
      }
      return Backup(
        servers,
        Map<String, dynamic>.from(m['prefs'] as Map),
        {for (final e in ((m['icons'] as Map?) ?? {}).entries) '${e.key}': base64.decode('${e.value}')},
        m['activeId'] as String?,
        DateTime.tryParse('${m['created']}'),
        m['secrets'] == true,
      );
    } catch (_) {
      throw const FormatException('BACKUP_INVALID');
    }
  }

  /// Lista final ao juntar: os do backup entram no lugar dos iguais (mesmo id,
  /// ou mesmo endereço e usuário); os outros continuam.
  /// Backup sem senhas não apaga as que já estão no aparelho.
  List<ServerConfig> merged(List<ServerConfig> current, {bool keepOthers = true}) {
    bool same(ServerConfig a, ServerConfig b) =>
        a.id == b.id || (a.host == b.host && a.sshPort == b.sshPort && a.sshUser == b.sshUser);
    final out = <ServerConfig>[];
    final used = <ServerConfig>{};
    for (final c in current) {
      final n = servers.where((s) => !used.contains(s) && same(s, c)).firstOrNull;
      if (n == null) {
        if (keepOthers) out.add(c);
        continue;
      }
      used.add(n);
      // Só reaproveita a senha se for a mesma máquina: um id igual com outro
      // endereço não pode receber a senha salva.
      if (!hasSecrets && n.host == c.host && n.sshUser == c.sshUser) {
        n
          ..sshKey = c.sshKey
          ..sshPassword = c.sshPassword;
      }
      out.add(n);
    }
    return [...out, ...servers.where((s) => !used.contains(s))];
  }

  /// Cifra as configurações atuais. Devolve o conteúdo do arquivo.
  static Future<Uint8List> export(String password, {required bool secrets}) async {
    final st = AppSettings.instance;
    final icons = <String, Uint8List>{};
    for (final s in st.servers.where((s) => !s.isDemo)) {
      for (final w in s.services.where((w) => w.icon.startsWith('file:'))) {
        final f = IconLibrary.instance.fileFor(w.icon);
        if (f != null && await f.exists()) icons[w.icon] = await f.readAsBytes();
      }
    }
    final plain = jsonEncode(build(st, secrets: secrets, icons: icons));
    return utf8.encode(await CleiCore.instance.backupEncrypt(plain, password));
  }

  static Future<Backup> open(Uint8List file, String password) async => Backup.parse(
      await CleiCore.instance.backupDecrypt(utf8.decode(file, allowMalformed: true), password));

  /// [replace]: fica só o que está no backup (servidores e preferências).
  /// Senão, junta os servidores e mantém as preferências deste aparelho.
  Future<void> apply({required bool replace}) async {
    final st = AppSettings.instance;
    for (final e in icons.entries) {
      await IconLibrary.instance.restoreCustom(e.key, e.value);
    }
    if (replace) st.applyPrefs(prefs);
    await st.replaceServers(merged(st.servers, keepOthers: !replace), active: replace ? activeId : null);
    await CleiCore.instance.setSecureScreen(st.blockScreenshots).catchError((_) {});
    ServerAlerts.sync().catchError((_) {});
    for (final s in servers) {
      for (final w in s.services.where((w) => w.icon.startsWith('app:'))) {
        IconLibrary.instance.ensure(w.icon.substring(4)); // baixa em segundo plano
      }
    }
  }
}
