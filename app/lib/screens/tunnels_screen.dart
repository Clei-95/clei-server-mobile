import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../core/settings.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';
import 'files/fs.dart';
import 'web_screen.dart';
import '../i18n.dart';

/// Túneis abertos agora (continuam ligados ao sair da tela, até fechar o app).
class Tunnels extends ChangeNotifier {
  Tunnels._();
  static final instance = Tunnels._();
  final _core = CleiCore.instance;

  final Map<String, (int sftpId, int localPort)> _active = {};
  final Map<String, String> errors = {};
  final Set<String> starting = {};

  String _k(ServerConfig s, TunnelConfig t) => '${s.id}|${t.key}';
  int? portOf(ServerConfig s, TunnelConfig t) => _active[_k(s, t)]?.$2;
  bool isOn(ServerConfig s, TunnelConfig t) => _active.containsKey(_k(s, t));
  int get count => _active.length;

  Future<void> start(ServerConfig s, TunnelConfig t) async {
    final k = _k(s, t);
    if (_active.containsKey(k) || starting.contains(k)) return;
    starting.add(k);
    errors.remove(k);
    notifyListeners();
    int? id;
    try {
      // Conexão SSH própria do túnel (não cai junto com o explorador).
      final r = await _core.sftpOpen(s.sshTarget);
      id = r.id;
      await AppSettings.instance.trustFingerprint(s, r.fingerprint);
      try {
        await _core.forwardTest(id, t.remoteHost, t.remotePort);
      } catch (e) {
        throw tr('Nada respondendo em {0}:{1} no servidor', [t.remoteHost, t.remotePort]);
      }
      final port = await _core.forwardStart(id, t.remoteHost, t.remotePort, localPort: t.localPort);
      _active[k] = (id, port);
    } catch (e) {
      if (id != null) _core.sftpClose(id).catchError((_) {});
      errors[k] = e is String ? e : friendlyError(e);
    } finally {
      starting.remove(k);
      notifyListeners();
    }
  }

  Future<void> stop(ServerConfig s, TunnelConfig t) async {
    final a = _active.remove(_k(s, t));
    notifyListeners();
    if (a == null) return;
    await _core.forwardStop(a.$2).catchError((_) {});
    await _core.sftpClose(a.$1).catchError((_) {});
  }
}

class TunnelsScreen extends StatefulWidget {
  final ServerConfig server;
  const TunnelsScreen({super.key, required this.server});
  @override
  State<TunnelsScreen> createState() => _TunnelsScreenState();
}

class _TunnelsScreenState extends State<TunnelsScreen> {
  final _t = Tunnels.instance;
  final _settings = AppSettings.instance;
  List<(int, String, bool)>? _ports; // (porta, processo, só local)

  ServerConfig get _s => widget.server;

  @override
  void initState() {
    super.initState();
    _t.addListener(_changed);
    _scanPorts();
  }

  @override
  void dispose() {
    _t.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Portas TCP escutando no servidor (para sugerir túneis).
  Future<void> _scanPorts() async {
    try {
      final out = await RemoteFs(_s).exec('ss -tlnpH 2>/dev/null || ss -tln');
      final seen = <int, (int, String, bool)>{};
      for (final l in out.split('\n')) {
        final cols = l.trim().split(RegExp(r'\s+'));
        if (cols.length < 4) continue;
        final addr = cols.firstWhere((c) => RegExp(r':\d+$').hasMatch(c), orElse: () => '');
        if (addr.isEmpty) continue;
        final port = int.tryParse(addr.substring(addr.lastIndexOf(':') + 1));
        if (port == null) continue;
        final local = addr.startsWith('127.') || addr.startsWith('[::1]');
        final proc = RegExp(r'users:\(\("([^"]+)"').firstMatch(l)?.group(1) ?? '';
        final prev = seen[port];
        seen[port] = (port, proc.isNotEmpty ? proc : (prev?.$2 ?? ''), local && (prev?.$3 ?? true));
      }
      final list = seen.values.toList()..sort((a, b) => a.$1.compareTo(b.$1));
      if (mounted) setState(() => _ports = list);
    } catch (_) {
      if (mounted) setState(() => _ports = []);
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _edit({TunnelConfig? t, int? port, String? suggestion}) async {
    final name = TextEditingController(text: t?.name ?? suggestion ?? (port != null ? tr('Porta {0}', [port]) : ''));
    final host = TextEditingController(text: t?.remoteHost ?? 'localhost');
    final rport = TextEditingController(text: '${t?.remotePort ?? port ?? ''}');
    final lport = TextEditingController(text: t == null || t.localPort == 0 ? '' : '${t.localPort}');
    var web = t?.web ?? true;
    final action = await showDialog<String>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          title: Text(t == null ? tr('Novo túnel') : tr('Editar túnel')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, decoration: InputDecoration(labelText: tr('Nome'))),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                      controller: host,
                      decoration: InputDecoration(labelText: tr('Host (visto do servidor)'))),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: rport,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: tr('Porta')),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              TextField(
                controller: lport,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: tr('Porta no celular (vazio = automática)')),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('É uma página web')),
                subtitle: Text(tr('Mostra o botão para abrir no app'), style: TextStyle(fontSize: 12)),
                value: web,
                onChanged: (v) => set(() => web = v),
              ),
            ]),
          ),
          actions: [
            if (t != null)
              TextButton(
                onPressed: () => Navigator.pop(context, 'delete'),
                child: Text(tr('Remover'), style: TextStyle(color: CleiColors.bad)),
              ),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancelar'))),
            FilledButton(onPressed: () => Navigator.pop(context, 'save'), child: Text(tr('Salvar'))),
          ],
        ),
      ),
    );
    if (action == null) return;
    if (t != null) await _t.stop(_s, t);
    if (action == 'delete') {
      _s.tunnels.remove(t);
    } else {
      final p = int.tryParse(rport.text.trim());
      if (p == null || p <= 0 || p > 65535) {
        _snack(tr('Porta inválida'));
        return;
      }
      final nt = TunnelConfig(
        name: name.text.trim().isEmpty ? tr('Porta {0}', [p]) : name.text.trim(),
        remoteHost: host.text.trim().isEmpty ? 'localhost' : host.text.trim(),
        remotePort: p,
        localPort: int.tryParse(lport.text.trim()) ?? 0,
        web: web,
      );
      if (t != null) {
        _s.tunnels[_s.tunnels.indexOf(t)] = nt;
      } else {
        _s.tunnels.add(nt);
        _t.start(_s, nt);
      }
    }
    await _settings.save();
    setState(() {});
  }

  void _open(TunnelConfig t) {
    final port = _t.portOf(_s, t);
    if (port == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WebScreen(
          service: WebService(name: t.name, url: 'http://127.0.0.1:$port', insecure: true),
          direct: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final used = _s.tunnels.map((t) => t.remotePort).toSet();
    final suggestions = (_ports ?? []).where((p) => !used.contains(p.$1) && p.$1 != _s.sshPort).toList();
    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.swap_horiz_rounded,
        title: tr('Túneis SSH'),
        subtitle: tr('{0} → este celular', [_s.name]),
        onClose: () => Navigator.pop(context),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(),
        tooltip: tr('Novo túnel'),
        child: const Icon(Icons.add_rounded),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), children: [
        Text(
          tr('Leva uma porta do servidor (mesmo as que só escutam em localhost) para 127.0.0.1 neste celular, pelo SSH. Os túneis ficam ligados até você desligar ou fechar o app.'),
          style: TextStyle(fontSize: 12, color: CleiColors.muted),
        ),
        const SizedBox(height: 12),
        if (_s.tunnels.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(child: Text(tr('Nenhum túnel ainda'), style: TextStyle(color: CleiColors.muted))),
          ),
        for (final t in _s.tunnels) _tile(t),
        if (suggestions.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text(tr('PORTAS ABERTAS NO SERVIDOR'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CleiColors.muted)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final p in suggestions)
              ActionChip(
                avatar: Icon(p.$3 ? Icons.lock_outline_rounded : Icons.public_rounded, size: 16),
                label: Text(p.$2.isEmpty ? '${p.$1}' : '${p.$1} · ${p.$2}', style: const TextStyle(fontSize: 12)),
                tooltip: p.$3 ? tr('Só no servidor (localhost)') : tr('Aberta na rede'),
                onPressed: () => _edit(port: p.$1, suggestion: p.$2.isEmpty ? null : p.$2),
              ),
          ]),
          const SizedBox(height: 6),
          Text(tr('🔒 = só escuta no próprio servidor: precisa de túnel para abrir no celular.'),
              style: TextStyle(fontSize: 11, color: CleiColors.muted)),
        ],
      ]),
    );
  }

  Widget _tile(TunnelConfig t) {
    final on = _t.isOn(_s, t);
    final key = '${_s.id}|${t.key}';
    final busy = _t.starting.contains(key);
    final err = _t.errors[key];
    final port = _t.portOf(_s, t);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.circle, size: 10, color: on ? CleiColors.ok : (err != null ? CleiColors.bad : CleiColors.muted)),
            const SizedBox(width: 10),
            Expanded(
              child: InkWell(
                onTap: () => _edit(t: t),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t.name, style: TextStyle(fontWeight: FontWeight.w700, color: CleiColors.text)),
                  Text(
                    '${t.remoteHost}:${t.remotePort}  →  ${on ? '127.0.0.1:$port' : tr('celular')}',
                    style: TextStyle(fontFamily: monoFont, fontSize: 12, color: CleiColors.muted),
                  ),
                ]),
              ),
            ),
            if (busy)
              const Padding(
                padding: EdgeInsets.all(12),
                child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else
              Switch(value: on, onChanged: (v) => v ? _t.start(_s, t) : _t.stop(_s, t)),
          ]),
          if (err != null)
            Padding(
              padding: const EdgeInsets.only(left: 20, top: 4),
              child: Text(err, style: TextStyle(fontSize: 12, color: CleiColors.bad)),
            ),
          if (on)
            Padding(
              padding: const EdgeInsets.only(left: 12, top: 4),
              child: Row(children: [
                if (t.web)
                  TextButton.icon(
                    onPressed: () => _open(t),
                    icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                    label: Text(tr('Abrir')),
                  ),
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: '127.0.0.1:$port'));
                    _snack(tr('Endereço copiado'));
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: Text(tr('Copiar endereço')),
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}
