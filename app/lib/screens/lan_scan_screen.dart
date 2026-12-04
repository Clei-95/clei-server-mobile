import 'package:flutter/material.dart';

import '../core/core.dart';
import '../i18n.dart';
import '../theme.dart';

/// Procura máquinas com SSH (ou outra porta) na rede do Wi-Fi.
/// Devolve o endereço escolhido (IP) e, se houver, o nome da máquina.
class LanScanScreen extends StatefulWidget {
  final int port;
  const LanScanScreen({super.key, this.port = 22});
  @override
  State<LanScanScreen> createState() => _LanScanScreenState();
}

class _LanScanScreenState extends State<LanScanScreen> {
  List<LanHost>? _hosts;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    setState(() {
      _hosts = null;
      _error = null;
    });
    try {
      final r = await CleiCore.instance.scanLan(port: widget.port);
      if (mounted) setState(() => _hosts = r);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e'.contains('NO_LAN')
          ? tr('O celular não está numa rede local. Conecte no Wi-Fi da sua casa e tente de novo.')
          : friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Procurar na rede')),
        actions: [IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: tr('Procurar de novo'), onPressed: _scan)],
      ),
      body: _error != null
          ? Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.wifi_off_rounded, size: 48, color: CleiColors.muted),
                const SizedBox(height: 12),
                Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: CleiColors.muted)),
                const SizedBox(height: 16),
                FilledButton.tonal(onPressed: _scan, child: Text(tr('Tentar de novo'))),
              ]),
            )
          : _hosts == null
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(tr('Procurando máquinas com SSH na rede do Wi-Fi…'), style: TextStyle(color: CleiColors.muted)),
                  ]),
                )
              : ListView(padding: const EdgeInsets.all(12), children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                    child: Text(
                      _hosts!.isEmpty
                          ? tr('Nenhuma máquina com a porta {0} aberta nesta rede.', [widget.port])
                          : tr('Máquinas com a porta {0} aberta nesta rede. Dica: deixe o IP do servidor fixo no roteador.',
                              [widget.port]),
                      style: TextStyle(color: CleiColors.muted),
                    ),
                  ),
                  for (final h in _hosts!)
                    Card(
                      clipBehavior: Clip.antiAlias,
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Icon(Icons.dns_rounded, color: CleiColors.accent),
                        title: Text(h.name.isEmpty ? h.ip : h.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(h.name.isEmpty ? '${h.ms} ms' : '${h.ip} · ${h.ms} ms',
                            style: TextStyle(fontSize: 12, color: CleiColors.muted)),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.pop(context, h),
                      ),
                    ),
                ]),
    );
  }
}
