import 'package:clei_mobile/core/settings.dart';
import 'package:clei_mobile/screens/setup_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Assistente de primeiro uso, pela rede local, com o núcleo respondendo de mentira.
void main() {
  final st = AppSettings.instance;
  var password = 'certa';
  final opened = <Map>[];

  Future<void> start(WidgetTester t, VoidCallback onDone) async {
    final m = t.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async => null);
    m.setMockMethodCallHandler(const MethodChannel('clei/core'), (c) async {
      switch (c.method) {
        case 'sftpOpen':
          final a = c.arguments as Map;
          opened.add(a);
          if (a['key'] != 'PRIV' && a['password'] != password) {
            throw PlatformException(code: 'core', message: 'ssh: unable to authenticate');
          }
          return {'id': 1, 'fingerprint': 'SHA256:x'};
        case 'generateSshKey':
          return '{"private":"PRIV","public":"ssh-ed25519 AAAA eu"}';
        case 'sftpExec':
          return '';
      }
      return null;
    });
    st
      ..servers = []
      ..activeId = null
      ..setupDone = false
      ..useTailscale = true;
    opened.clear();
    await t.pumpWidget(MaterialApp(home: SetupScreen(onDone: onDone)));
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text));
    await t.pumpAndSettle();
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  testWidgets('rede local: senha errada, senha certa, chave e fim', (t) async {
    var done = false;
    await start(t, () => done = true);
    await tap(t, 'Conectar meu servidor');
    await tap(t, 'Só na rede de casa');
    expect(st.useTailscale, isFalse);
    await t.enterText(find.byType(TextField), '192.168.1.10');
    await tap(t, 'Continuar');

    await t.enterText(find.widgetWithText(TextField, 'Usuário'), 'eu');
    await t.enterText(find.widgetWithText(TextField, 'Senha'), 'errada');
    await tap(t, 'Testar e continuar');
    expect(find.textContaining('Falha de autenticação'), findsOneWidget);
    expect(st.servers, isEmpty);

    await t.enterText(find.widgetWithText(TextField, 'Senha'), 'certa');
    await tap(t, 'Testar e continuar');
    expect(find.text('Conexão funcionando!'), findsOneWidget);
    expect(st.servers.single.network, 'local');
    expect(st.servers.single.hostFingerprint, 'SHA256:x');

    await tap(t, 'Criar e instalar a chave');
    expect(st.servers.single.sshKey, 'PRIV');
    expect(st.servers.single.sshPassword, 'certa');
    expect(opened.last['password'], ''); // testou só com a chave

    await tap(t, 'Ir para o painel');
    expect(done, isTrue);
    expect(st.setupDone, isTrue);
  });

  testWidgets('voltar e testar de novo não duplica o servidor', (t) async {
    await start(t, () {});
    await tap(t, 'Conectar meu servidor');
    await tap(t, 'Só na rede de casa');
    await t.enterText(find.byType(TextField), '192.168.1.10');
    await tap(t, 'Continuar');
    await t.enterText(find.widgetWithText(TextField, 'Usuário'), 'eu');
    await t.enterText(find.widgetWithText(TextField, 'Senha'), 'certa');
    await tap(t, 'Testar e continuar');
    await t.tap(find.byIcon(Icons.arrow_back_rounded));
    await t.pumpAndSettle();
    await tap(t, 'Testar e continuar');
    expect(st.servers, hasLength(1));
    expect(opened.last['fingerprint'], 'SHA256:x');
  });

  testWidgets('demonstração e pular', (t) async {
    var done = 0;
    await start(t, () => done++);
    await tap(t, 'Ver demonstração');
    expect(st.active!.isDemo, isTrue);
    expect(st.setupDone, isFalse);
    expect(st.autoConnect, isFalse); // a demonstração não entra na tailnet
    await tap(t, 'Pular');
    expect(st.setupDone, isTrue);
    expect(done, 2);
  });
}
