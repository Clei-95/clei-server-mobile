import 'package:flutter/material.dart';

import '../core/core.dart';
import '../core/settings.dart';
import '../theme.dart';
import '../i18n.dart';
import 'server_edit_screen.dart';

/// Lista as máquinas da tailnet para escolher um servidor.
/// Devolve o [TailnetPeer] escolhido (ou null).
class ServerPickerScreen extends StatefulWidget {
  /// Mostra a opção de adicionar um servidor da rede local (sem Tailscale).
  final bool offerLan;
  const ServerPickerScreen({super.key, this.offerLan = false});
  @override
  State<ServerPickerScreen> createState() => _ServerPickerScreenState();
}

class _ServerPickerScreenState extends State<ServerPickerScreen> {
  List<TailnetPeer>? _peers;
  String? _error;
  bool _showOffline = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final p = await CleiCore.instance.peers();
      setState(() => _peers = p);
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  IconData _osIcon(String os) => switch (os.toLowerCase()) {
        'linux' => Icons.dns_rounded,
        'windows' => Icons.desktop_windows_rounded,
        'macos' => Icons.laptop_mac_rounded,
        'android' => Icons.phone_android_rounded,
        'ios' => Icons.phone_iphone_rounded,
        _ => Icons.devices_other_rounded,
      };

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inDays > 0) return tr('há {0}d', [d.inDays]);
    if (d.inHours > 0) return tr('há {0}h', [d.inHours]);
    return tr('há {0}min', [d.inMinutes]);
  }

  @override
  Widget build(BuildContext context) {
    final known = AppSettings.instance.servers.map((s) => s.host.toLowerCase()).toSet();
    final peers = (_peers ?? []).where((p) => _showOffline || p.online).toList();
    final offlineCount = (_peers ?? []).where((p) => !p.online).length;

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Escolher máquina')),
        actions: [IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _load)],
      ),
      body: _error != null
          ? Center(child: Text(_error!, style: TextStyle(color: CleiColors.bad)))
          : _peers == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(4, 4, 4, 12),
                      child: Text(tr('Máquinas da sua tailnet. Escolha a que você quer gerenciar.'),
                          style: TextStyle(color: CleiColors.muted)),
                    ),
                    if (widget.offerLan)
                      Card(
                        clipBehavior: Clip.antiAlias,
                        margin: const EdgeInsets.only(bottom: 16),
                        child: ListTile(
                          leading: Icon(Icons.wifi_rounded, color: CleiColors.accent),
                          title: Text(tr('Servidor da rede local'), style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(tr('Uma máquina da sua casa, sem Tailscale'),
                              style: TextStyle(fontSize: 12, color: CleiColors.muted)),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => Navigator.pushReplacement(context,
                              MaterialPageRoute(builder: (_) => const ServerEditScreen(network: 'local'))),
                        ),
                      ),
                    for (final p in peers)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Card(
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            onTap: () => Navigator.pop(context, p),
                            leading: Icon(_osIcon(p.os), color: p.online ? CleiColors.accent : CleiColors.muted),
                            title: Row(children: [
                              Flexible(child: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600))),
                              if (known.contains(p.name.toLowerCase())) ...[
                                const SizedBox(width: 8),
                                Icon(Icons.check_circle_rounded, size: 16, color: CleiColors.ok),
                              ],
                            ]),
                            subtitle: Text(
                              '${p.os} · ${p.ips.isNotEmpty ? p.ips.first : ''}'
                              '${p.online ? '' : ' · offline ${p.lastSeen != null ? _ago(p.lastSeen!) : ''}'}',
                              style: TextStyle(fontSize: 12, color: CleiColors.muted),
                            ),
                            trailing: Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: p.online ? CleiColors.ok : CleiColors.muted,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (offlineCount > 0)
                      TextButton(
                        onPressed: () => setState(() => _showOffline = !_showOffline),
                        child: Text(_showOffline ? tr('Esconder offline') : tr('Mostrar {0} offline', [offlineCount])),
                      ),
                  ],
                ),
    );
  }
}
