import 'package:flutter/material.dart';

import '../core/demo.dart';
import '../core/settings.dart';
import '../core/terminal_sessions.dart';
import '../i18n.dart';
import '../screens/tunnels_screen.dart';
import '../theme.dart';

String? _before; // servidor que estava ativo antes da demonstração

/// Coloca o servidor de mentira na lista e mostra o painel dele.
Future<void> startDemo() async {
  final st = AppSettings.instance;
  if (st.active?.isDemo ?? false) return;
  _before = st.activeId;
  final old = st.servers.where((s) => s.isDemo).firstOrNull;
  if (old == null) {
    DemoServer.instance.reset();
    final s = DemoServer.config();
    st.activeId = s.id;
    await st.addServer(s);
  } else {
    await st.setActive(old);
  }
}

/// Sai da demonstração e apaga tudo o que foi feito nela.
Future<void> exitDemo() async {
  final st = AppSettings.instance;
  for (final s in st.servers.where((s) => s.isDemo).toList()) {
    for (final t in TerminalSessions.instance.forServer(s)) {
      TerminalSessions.instance.close(t);
    }
    for (final t in s.tunnels) {
      await Tunnels.instance.stop(s, t);
    }
    await st.removeServer(s);
  }
  final prev = st.servers.where((s) => s.id == _before).firstOrNull;
  if (prev != null) await st.setActive(prev);
  DemoServer.instance.reset();
}

/// Aviso no painel enquanto a demonstração está aberta.
class DemoBanner extends StatelessWidget {
  const DemoBanner({super.key});

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 14),
        child: ListTile(
          contentPadding: const EdgeInsets.only(left: 16, right: 8),
          leading: Icon(Icons.science_rounded, color: CleiColors.warn),
          title: Text(tr('Demonstração'), style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(tr('Servidor de mentira: mexa à vontade.'),
              style: TextStyle(fontSize: 12, color: CleiColors.muted)),
          trailing: FilledButton.tonal(onPressed: exitDemo, child: Text(tr('Sair'))),
        ),
      );
}
