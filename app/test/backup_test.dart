import 'dart:convert';
import 'dart:typed_data';

import 'package:clei_mobile/core/backup.dart';
import 'package:clei_mobile/core/demo.dart';
import 'package:clei_mobile/core/settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

ServerConfig server(String id, String host, {String pass = ''}) =>
    ServerConfig(id: id, name: id, host: host, sshUser: 'eu', sshPassword: pass);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final st = AppSettings.instance;
  final stored = <String, String>{}; // armazenamento seguro de mentira

  setUp(() {
    stored.clear();
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async {
      final a = c.arguments as Map;
      switch (c.method) {
        case 'write':
          stored['${a['key']}'] = '${a['value']}';
        case 'read':
          return stored['${a['key']}'];
        case 'delete':
          stored.remove('${a['key']}');
      }
      return null;
    });
    m.setMockMethodCallHandler(const MethodChannel('clei/core'), (c) async {
      return c.method == 'vaultEncrypt' ? 'cifrado:${(c.arguments as Map)['data']}' : null;
    });
    st
      ..servers = []
      ..activeId = null
      ..vaultEnabled = false;
  });

  test('cofre ligado: a senha cifrada continua guardada depois de salvar', () async {
    await st.addServer(server('a', 'h', pass: 'segredo'));
    expect(stored['secret_a'], contains('segredo'));
    await st.setVault(true);
    expect(stored['vault_a'], startsWith('cifrado:'));
    expect(stored.containsKey('secret_a'), isFalse);
    await st.save();
    expect(stored['vault_a'], startsWith('cifrado:'));
    await st.removeServer(st.servers.single);
    expect(stored.keys.where((k) => k.endsWith('_a')), isEmpty);
  });

  test('ida e volta: servidores, senhas, preferências e ícones; sem a demonstração', () {
    st
      ..servers = [server('a', 'h1', pass: 'segredo')..lanHost = '10.0.0.2', DemoServer.config()]
      ..activeId = 'a'
      ..themeMode = 'light'
      ..snippets = [Snippet('ls {pasta}', 'a')];
    final json = jsonEncode(Backup.build(st, secrets: true, icons: {'file:x.png': Uint8List.fromList([1, 2])}));
    final b = Backup.parse(json);
    expect(b.servers.single.sshPassword, 'segredo');
    expect(b.servers.single.lanHost, '10.0.0.2');
    expect(b.icons['file:x.png'], [1, 2]);
    expect(b.prefs['themeMode'], 'light');
    expect(b.prefs.containsKey('vaultEnabled') || b.prefs.containsKey('biometricEnabled'), isFalse);
    st
      ..themeMode = 'dark'
      ..snippets = [];
    st.applyPrefs(b.prefs);
    expect(st.themeMode, 'light');
    expect(st.snippets.single.serverId, 'a');

    expect(jsonEncode(Backup.build(st, secrets: false)), isNot(contains('segredo')));
  });

  test('conteúdo inválido', () {
    expect(() => Backup.parse('{}'), throwsFormatException);
    expect(() => Backup.parse('[]'), throwsFormatException);
  });

  group('juntar', () {
    Backup backup(List<ServerConfig> l, {bool secrets = true}) => Backup(l, {}, {}, null, null, secrets);

    test('troca o igual, mantém os outros e acrescenta os novos', () {
      final r = backup([server('b', 'h2', pass: 'nova'), server('c', 'h3'), server('z', 'h1')])
          .merged([server('a', 'h1'), server('b', 'h2', pass: 'velha'), server('d', 'h4')]);
      expect(r.map((s) => s.id), ['z', 'b', 'd', 'c']); // z = mesmo endereço e usuário de a
      expect(r[1].sshPassword, 'nova');
    });
    test('backup sem senhas não apaga as do aparelho', () {
      final r = backup([server('a', 'h1')], secrets: false).merged([server('a', 'h1', pass: 'minha')]);
      expect(r.single.sshPassword, 'minha');
    });
    test('senha salva não vai para outro endereço', () {
      final r = backup([server('a', 'outro')], secrets: false).merged([server('a', 'h1', pass: 'minha')]);
      expect(r.single.sshPassword, '');
    });
    test('substituir deixa só o que está no arquivo', () async {
      await st.addServer(server('velho', 'h9', pass: 'x'));
      await st.replaceServers(backup([server('a', 'h1', pass: 'y')]).merged(st.servers, keepOthers: false));
      expect(st.servers.map((s) => s.id), ['a']);
      expect(st.activeId, 'a');
      expect(stored.containsKey('secret_velho'), isFalse);
      expect(stored['secret_a'], contains('y'));
    });
  });
}
