import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/core.dart';
import '../core/settings.dart';
import '../theme.dart';
import '../widgets/clei_logo.dart';
import 'dashboard.dart';
import 'diagnostics_screen.dart';
import 'settings_screen.dart';
import '../i18n.dart';

/// Conecta à tailnet e mostra o painel quando estiver conectado.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _core = CleiCore.instance;
  final _settings = AppSettings.instance;
  NetStatus _status = const NetStatus('Stopped');
  Timer? _timer;
  bool _starting = false;
  final _authKey = TextEditingController();

  bool _crashed = false;

  @override
  void initState() {
    super.initState();
    _boot();
    _timer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _authKey.dispose();
    super.dispose();
  }

  /// Se o app fechou sozinho na última vez, não reconecta automaticamente
  /// (evita ficar num loop de crash) e oferece o diagnóstico.
  Future<void> _boot() async {
    final crashed = await _core.hadCrash();
    if (crashed) {
      setState(() => _crashed = true);
    } else {
      _connect();
    }
  }

  Future<void> _poll() async {
    try {
      final s = await _core.status();
      if (mounted) setState(() => _status = s);
    } catch (_) {}
  }

  Future<void> _connect({String authKey = ''}) async {
    setState(() => _starting = true);
    try {
      await _core.start(
        hostname: _settings.deviceName,
        authKey: authKey,
        controlUrl: _settings.controlUrl,
      );
    } catch (e) {
      _snack(tr('Erro ao iniciar: {0}', [e]));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
    _poll();
  }

  Future<void> _reconnectWithKey() async {
    final key = _authKey.text.trim();
    if (key.isEmpty) return;
    await _core.stop();
    await _connect(authKey: key);
    _authKey.clear();
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const CleiWordmark(size: 30),
        actions: [
          _StatusPill(_status),
          IconButton(
            icon: const Icon(Icons.tune_rounded),
            tooltip: tr('Configurações'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
        ],
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        child: _status.running
            ? Dashboard(key: const ValueKey('dash'), status: _status)
            : _connectView(),
      ),
    );
  }

  Widget _connectView() {
    final needsLogin = _status.state == 'NeedsLogin' || _status.authUrl != null;
    if (_crashed) {
      return ListView(key: const ValueKey('crash'), padding: const EdgeInsets.all(20), children: [
        const SizedBox(height: 24),
        Icon(Icons.report_rounded, size: 56, color: CleiColors.warn),
        const SizedBox(height: 16),
        Text(tr('O app fechou sozinho na última vez'),
            textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text(tr('A conexão automática foi pausada. Veja o diagnóstico e me mande o texto.'),
            textAlign: TextAlign.center, style: TextStyle(color: CleiColors.muted)),
        const SizedBox(height: 24),
        FilledButton.icon(
          icon: const Icon(Icons.bug_report_rounded),
          label: Text(tr('Ver diagnóstico')),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DiagnosticsScreen())),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: () async {
            await _core.clearDiagnostics();
            setState(() => _crashed = false);
            _connect();
          },
          child: Text(tr('Limpar e conectar mesmo assim')),
        ),
      ]);
    }
    return ListView(
      key: const ValueKey('connect'),
      padding: const EdgeInsets.all(20),
      children: [
        const SizedBox(height: 24),
        Center(
          child: SizedBox(
            width: 64,
            height: 64,
            child: needsLogin
                ? Icon(Icons.vpn_key_rounded, size: 56, color: CleiColors.warn)
                : const CircularProgressIndicator(strokeWidth: 3),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          needsLogin ? tr('Autorize este aparelho na sua tailnet') : tr('Conectando à tailnet…'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          tr('Estado: {0}', [_status.state]),
          textAlign: TextAlign.center,
          style: TextStyle(color: CleiColors.muted),
        ),
        if (_status.error != null) ...[
          const SizedBox(height: 8),
          Text(_status.error!, textAlign: TextAlign.center, style: TextStyle(color: CleiColors.bad)),
        ],
        const SizedBox(height: 28),
        if (_status.authUrl != null) ...[
          FilledButton.icon(
            icon: const Icon(Icons.open_in_new_rounded),
            label: Text(tr('Fazer login no Tailscale')),
            onPressed: () => launchUrl(Uri.parse(_status.authUrl!), mode: LaunchMode.externalApplication),
          ),
          const SizedBox(height: 28),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Ou use uma auth key'), style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(
                  tr('Gere em Admin Console → Settings → Keys. Prefira uma key de uso único e com tag.'),
                  style: TextStyle(color: CleiColors.muted, fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _authKey,
                  obscureText: true,
                  decoration: const InputDecoration(hintText: 'tskey-auth-…'),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _starting ? null : _reconnectWithKey,
                  child: Text(tr('Conectar com a key')),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  final NetStatus s;
  const _StatusPill(this.s);

  @override
  Widget build(BuildContext context) {
    final color = s.running
        ? CleiColors.ok
        : (s.state == 'NeedsLogin' ? CleiColors.warn : (s.state == 'Error' ? CleiColors.bad : CleiColors.muted));
    final label = s.running ? tr('Online') : s.state;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}
