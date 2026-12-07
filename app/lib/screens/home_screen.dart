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
import 'setup_screen.dart';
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
  late bool _useTs = _settings.useTailscale;

  /// Primeiro uso: mostra o assistente no lugar do painel.
  late bool _setup = _needsSetup;
  bool get _needsSetup => !_settings.setupDone && _settings.servers.isEmpty;
  bool get _demo => _settings.active?.isDemo ?? false;

  @override
  void initState() {
    super.initState();
    _settings.addListener(_onSettings);
    _boot();
    _timer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _poll());
  }

  @override
  void dispose() {
    _settings.removeListener(_onSettings);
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
    } else if (_settings.autoConnect) {
      _connect();
    }
  }

  /// Tailscale ligado/desligado nas Configurações.
  void _onSettings() {
    // Saiu da demonstração sem ter nenhum servidor: volta ao assistente.
    if (!_setup && _needsSetup) _setup = true;
    if (_settings.useTailscale == _useTs) {
      if (mounted) setState(() {});
      return;
    }
    _useTs = _settings.useTailscale;
    if (_useTs) {
      if (!_setup) _connect(); // no assistente, é ele quem conecta
    } else {
      _core.stop().then((_) => _poll());
    }
    if (mounted) setState(() {});
  }

  void _setupDone() {
    setState(() => _setup = false);
    if (_settings.autoConnect) _connect();
  }

  Future<void> _useLocalOnly() async {
    _settings.useTailscale = false;
    await _settings.save();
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
    if (_setup && !_crashed) return SetupScreen(onDone: _setupDone);
    return Scaffold(
      appBar: AppBar(
        title: const CleiWordmark(size: 30),
        actions: [
          if (!_demo) _StatusPill(_status, local: !_settings.useTailscale),
          IconButton(
            icon: const Icon(Icons.tune_rounded),
            tooltip: tr('Configurações'),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
        ],
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        child: _demo
            ? const Dashboard(key: ValueKey('dash-demo'), status: NetStatus('Demo'))
            : !_settings.useTailscale
            ? const Dashboard(key: ValueKey('dash-local'), status: NetStatus('Local'))
            : _status.running || (_hasLocalServers && !_needsLogin && !_crashed)
                ? Dashboard(key: const ValueKey('dash'), status: _status)
                : _connectView(),
      ),
    );
  }

  bool get _needsLogin => _status.state == 'NeedsLogin' || _status.authUrl != null;

  /// Servidores da rede de casa funcionam sem esperar a tailnet conectar.
  bool get _hasLocalServers => _settings.servers.any((s) => s.localAddress.isNotEmpty);

  Widget _connectView() {
    final needsLogin = _needsLogin;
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
            if (_settings.autoConnect) _connect();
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
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('Não usa Tailscale?'), style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(
                  tr('Use o app só na rede de casa: ele conecta direto no servidor pelo Wi-Fi. '
                      'Dá para ligar o Tailscale depois nas Configurações.'),
                  style: TextStyle(color: CleiColors.muted, fontSize: 13),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: const Icon(Icons.wifi_rounded),
                  onPressed: _useLocalOnly,
                  label: Text(tr('Usar só a rede local')),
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
  final bool local;
  const _StatusPill(this.s, {this.local = false});

  @override
  Widget build(BuildContext context) {
    final color = local || s.running
        ? CleiColors.ok
        : (s.state == 'NeedsLogin' ? CleiColors.warn : (s.state == 'Error' ? CleiColors.bad : CleiColors.muted));
    final label = local ? tr('Rede local') : (s.running ? tr('Online') : s.state);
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
