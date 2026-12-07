import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/core.dart';
import '../core/settings.dart';
import '../core/ssh_setup.dart';
import '../i18n.dart';
import '../theme.dart';
import '../widgets/clei_logo.dart';
import '../widgets/demo_banner.dart';
import 'alerts_screen.dart';
import 'backup_screen.dart';
import 'discover_services_screen.dart';
import 'files/fs.dart' show SftpPool;
import 'lan_scan_screen.dart';
import 'server_picker_screen.dart';

enum _Step { welcome, network, tailscale, machine, access, key, extras }

/// Assistente de primeiro uso: rede → máquina → acesso SSH → chave → extras.
/// O servidor é salvo assim que a conexão funciona; o resto é opcional.
class SetupScreen extends StatefulWidget {
  /// Chamado ao concluir, pular, importar um backup ou abrir a demonstração.
  final VoidCallback onDone;
  const SetupScreen({super.key, required this.onDone});
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _core = CleiCore.instance;
  final _settings = AppSettings.instance;
  final _trail = <_Step>[_Step.welcome]; // passos visitados (para o Voltar)
  _Step get _step => _trail.last;

  final _host = TextEditingController(), _port = TextEditingController(text: '22');
  final _user = TextEditingController(), _pass = TextEditingController(), _key = TextEditingController();
  final _authKey = TextEditingController();
  String _name = ''; // nome da máquina escolhida na lista
  bool _useKey = false, _keepPass = true, _busy = false;
  String? _error;
  ServerConfig? _server; // já testado e salvo

  NetStatus _status = const NetStatus('Stopped');
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    for (final c in [_host, _port, _user, _pass, _key, _authKey]) {
      c.dispose();
    }
    super.dispose();
  }

  void _go(_Step s) => setState(() {
        _error = null;
        _trail.add(s);
      });

  void _back() {
    if (_trail.length == 1 || _busy) return;
    _timer?.cancel();
    setState(() {
      _error = null;
      _trail.removeLast();
    });
  }

  Future<void> _finish() async {
    _settings.setupDone = true;
    await _settings.save();
    widget.onDone();
  }

  /// Roda [f] mostrando o progresso; o erro aparece na própria tela.
  Future<void> _do(Future<void> Function() f) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _demo() async {
    await startDemo();
    widget.onDone();
  }

  Future<void> _import() async {
    if (await importBackup(context)) await _finish();
  }

  // ---------------- Rede ----------------

  Future<void> _chooseNetwork(bool tailscale) async {
    if (_settings.useTailscale != tailscale) {
      _settings.useTailscale = tailscale;
      await _settings.save();
    }
    if (!mounted) return;
    if (!tailscale) return _go(_Step.machine);
    _go(_Step.tailscale);
    _do(_startTailnet);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 1200), (_) => _poll());
  }

  Future<void> _startTailnet([String authKey = '']) =>
      _core.start(hostname: _settings.deviceName, authKey: authKey, controlUrl: _settings.controlUrl);

  Future<void> _poll() async {
    try {
      final s = await _core.status();
      if (!mounted || _step != _Step.tailscale) return;
      setState(() => _status = s);
      if (s.running) {
        _timer?.cancel();
        // Troca este passo pelo próximo: voltar daqui vai para a escolha da rede.
        setState(() {
          _error = null;
          _trail
            ..removeLast()
            ..add(_Step.machine);
        });
      }
    } catch (_) {}
  }

  Future<void> _useAuthKey() async {
    final k = _authKey.text.trim();
    if (k.isEmpty) return;
    await _do(() async {
      await _core.stop();
      await _startTailnet(k);
    });
    _authKey.clear();
  }

  // ---------------- Máquina ----------------

  Future<void> _search() async {
    if (_settings.useTailscale) {
      final p = await Navigator.push<TailnetPeer>(
          context, MaterialPageRoute(builder: (_) => const ServerPickerScreen()));
      if (p == null || !mounted) return;
      _host.text = _name = p.name;
    } else {
      final h = await Navigator.push<LanHost>(context, MaterialPageRoute(builder: (_) => const LanScanScreen()));
      if (h == null || !mounted) return;
      _host.text = h.ip;
      _name = h.name.isEmpty ? h.ip : h.name.split('.').first;
    }
    _go(_Step.access);
  }

  void _typedHost() {
    if (_host.text.trim().isEmpty) {
      setState(() => _error = tr('Informe o host'));
      return;
    }
    _go(_Step.access);
  }

  // ---------------- Acesso SSH ----------------

  Future<void> _test() async {
    final host = _host.text.trim(), user = _user.text.trim();
    final port = int.tryParse(_port.text.trim()) ?? 22;
    if (user.isEmpty) {
      setState(() => _error = tr('Informe o usuário'));
      return;
    }
    await _do(() async {
      final local = !_settings.useTailscale;
      await _core.setLocalHosts([for (final s in _settings.servers) s.localAddress, if (local) host]);
      final old = _server;
      final key = _useKey ? _key.text.trim() : '';
      // Mesma máquina testada de novo: continua conferindo a chave dela.
      final known = old != null && old.host == host && old.sshPort == port ? old.hostFingerprint : '';
      final r = await _core.sftpOpen(
          SshTarget(host: host, port: port, user: user, key: key, password: _pass.text, fingerprint: known));
      _core.sftpClose(r.id).catchError((_) {});
      final s = old ?? ServerConfig(name: '', host: host);
      s
        ..name = _name.isEmpty ? host : _name
        ..host = host
        ..sshPort = port
        ..sshUser = user
        ..sshKey = key
        ..sshPassword = _pass.text
        ..hostFingerprint = known.isEmpty ? r.fingerprint : known
        ..network = local ? 'local' : 'tailnet';
      if (old == null) {
        await _settings.addServer(s);
      } else {
        SftpPool.instance.forget(s);
        await _settings.save();
      }
      _server = s;
      if (!mounted) return;
      // Quem já usa chave (ou o SSH do Tailscale, sem senha) pula esse passo.
      _go(key.isEmpty && _pass.text.isNotEmpty ? _Step.key : _Step.extras);
    });
  }

  Future<void> _createKey() => _do(() async {
        final s = _server!;
        final (priv, fp) = await installSshKey(s.sshTarget);
        s
          ..sshKey = priv
          ..hostFingerprint = fp;
        if (!_keepPass) s.sshPassword = '';
        await _settings.save();
        if (!mounted) return;
        // Se voltar ao passo do acesso, ele já mostra a chave nova.
        _useKey = true;
        _key.text = priv;
        _pass.text = s.sshPassword;
        setState(() => _trail.removeLast());
        _go(_Step.extras);
      });

  // ---------------- Extras ----------------

  Future<void> _services() async {
    final s = _server!;
    final found = await Navigator.push<List<WebService>>(
        context, MaterialPageRoute(builder: (_) => DiscoverServicesScreen(server: s, existing: s.services)));
    if (found == null || found.isEmpty) return;
    s.services.addAll(found);
    await _settings.save();
    if (mounted) setState(() {});
  }

  Future<void> _alerts() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => AlertsScreen(server: _server!)));
    if (mounted) setState(() {});
  }

  // ---------------- Telas ----------------

  Widget _title(String t, String sub) => Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(sub, style: TextStyle(color: CleiColors.muted, height: 1.4)),
        ]),
      );

  Widget _option(IconData icon, String title, String sub, VoidCallback? onTap, {bool done = false}) => Card(
        clipBehavior: Clip.antiAlias,
        margin: const EdgeInsets.only(bottom: 12),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          leading: Icon(icon, color: CleiColors.accent, size: 28),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(sub, style: TextStyle(fontSize: 13, color: CleiColors.muted)),
          trailing: Icon(done ? Icons.check_circle_rounded : Icons.chevron_right_rounded,
              color: done ? CleiColors.ok : CleiColors.muted),
          onTap: onTap,
        ),
      );

  Widget _field(TextEditingController c, String label,
          {bool obscure = false, int lines = 1, TextInputType? type, String? hint}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: c,
          obscureText: obscure,
          maxLines: lines,
          keyboardType: type,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(labelText: label, hintText: hint),
        ),
      );

  Widget _primary(String label, VoidCallback? onTap) => FilledButton(
        onPressed: _busy ? null : onTap,
        child: _busy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : Text(label),
      );

  List<Widget> _body() {
    switch (_step) {
      case _Step.welcome:
        return [
          const SizedBox(height: 32),
          const Center(child: CleiLogo(size: 88)),
          const SizedBox(height: 24),
          Text(tr('Seu home-lab no bolso'),
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(tr('Terminal, arquivos, Docker, discos e alertas do seu servidor Linux, num app só.'),
              textAlign: TextAlign.center, style: TextStyle(color: CleiColors.muted, height: 1.4)),
          const SizedBox(height: 36),
          _primary(tr('Conectar meu servidor'), () => _go(_Step.network)),
          const SizedBox(height: 12),
          OutlinedButton.icon(
              onPressed: _demo, icon: const Icon(Icons.science_rounded), label: Text(tr('Ver demonstração'))),
          const SizedBox(height: 4),
          TextButton.icon(
              onPressed: _import, icon: const Icon(Icons.file_open_rounded), label: Text(tr('Restaurar um backup'))),
        ];
      case _Step.network:
        return [
          _title(tr('Como chegar ao servidor?'), tr('Dá para mudar depois, e cada servidor pode usar um jeito.')),
          _option(Icons.public_rounded, tr('Pelo Tailscale'),
              tr('De qualquer lugar, sem abrir portas. O servidor precisa estar na sua tailnet.'), () => _chooseNetwork(true)),
          _option(Icons.wifi_rounded, tr('Só na rede de casa'),
              tr('Direto pelo Wi-Fi, sem conta nenhuma. Fora de casa não conecta.'), () => _chooseNetwork(false)),
        ];
      case _Step.tailscale:
        final url = _status.authUrl;
        return [
          _title(
              tr('Entrar no Tailscale'),
              url == null
                  ? tr('Preparando a conexão…')
                  : tr('Faça login no navegador e autorize este aparelho. Depois volte aqui: o app continua sozinho.')),
          if (url == null)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
          else
            FilledButton.icon(
              icon: const Icon(Icons.open_in_new_rounded),
              label: Text(tr('Fazer login no Tailscale')),
              onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
            ),
          if (_status.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_status.error!, style: TextStyle(color: CleiColors.bad)),
            ),
          const SizedBox(height: 20),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            title: Text(tr('Ou use uma auth key')),
            children: [
              _field(_authKey, 'Auth key', obscure: true, hint: 'tskey-auth-…'),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonal(onPressed: _busy ? null : _useAuthKey, child: Text(tr('Conectar com a key'))),
              ),
            ],
          ),
        ];
      case _Step.machine:
        final ts = _settings.useTailscale;
        return [
          _title(
              tr('Qual é o servidor?'),
              ts
                  ? tr('Escolha uma máquina da sua tailnet.')
                  : tr('O celular precisa estar no mesmo Wi-Fi do servidor.')),
          FilledButton.icon(
            onPressed: _search,
            icon: Icon(ts ? Icons.list_alt_rounded : Icons.wifi_find_rounded),
            label: Text(ts ? tr('Escolher da tailnet') : tr('Procurar na rede')),
          ),
          const SizedBox(height: 28),
          Text(tr('Ou digite o endereço'), style: TextStyle(color: CleiColors.muted)),
          const SizedBox(height: 10),
          _field(_host, ts ? tr('Host na tailnet') : tr('Endereço na rede local'),
              hint: ts ? tr('nome MagicDNS ou 100.x.y.z') : tr('ex.: 192.168.1.10'), type: TextInputType.url),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonal(
              onPressed: () {
                _name = '';
                _typedHost();
              },
              child: Text(tr('Continuar')),
            ),
          ),
        ];
      case _Step.access:
        return [
          _title(tr('Acesso por SSH'),
              tr('O mesmo usuário e senha que você usa para entrar em {0}. Ficam guardados só neste celular.',
                  [_name.isEmpty ? _host.text.trim() : _name])),
          Row(children: [
            Expanded(flex: 2, child: _field(_user, tr('Usuário'))),
            const SizedBox(width: 10),
            Expanded(child: _field(_port, tr('Porta'), type: TextInputType.number)),
          ]),
          _field(_pass, tr('Senha'), obscure: true),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Já tenho uma chave SSH')),
            value: _useKey,
            onChanged: (v) => setState(() => _useKey = v),
          ),
          if (_useKey)
            _field(_key, tr('Chave privada (PEM)'), lines: 4, hint: '-----BEGIN OPENSSH PRIVATE KEY-----'),
          if (_settings.useTailscale)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(tr('Com Tailscale SSH ativo no servidor, deixe chave e senha vazias.'),
                  style: TextStyle(color: CleiColors.muted, fontSize: 12)),
            ),
          const SizedBox(height: 8),
          _primary(tr('Testar e continuar'), _test),
        ];
      case _Step.key:
        return [
          _title(
              tr('Conexão funcionando!'),
              tr('Quer entrar com uma chave em vez da senha? É mais seguro: o app cria a chave no celular e '
                  'instala a parte pública no servidor (~/.ssh/authorized_keys).')),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Manter a senha no app')),
            subtitle: Text(tr('Serve para as ações que pedem sudo'), style: const TextStyle(fontSize: 12)),
            value: _keepPass,
            onChanged: _busy ? null : (v) => setState(() => _keepPass = v),
          ),
          const SizedBox(height: 8),
          _primary(tr('Criar e instalar a chave'), _createKey),
          const SizedBox(height: 8),
          TextButton(
              onPressed: _busy ? null : () => _go(_Step.extras), child: Text(tr('Continuar só com a senha'))),
        ];
      case _Step.extras:
        final s = _server!;
        return [
          _title(tr('{0} está pronto', [s.name]), tr('Estes dois são opcionais e usam o Docker do servidor.')),
          _option(
              Icons.travel_explore_rounded,
              tr('Serviços web'),
              s.services.isEmpty
                  ? tr('Encontrar as páginas dos seus containers (Jellyfin, Portainer…)')
                  : tr('{0} serviço(s) adicionado(s)', [s.services.length]),
              _services,
              done: s.services.isNotEmpty),
          _option(
              Icons.notifications_active_rounded,
              tr('Alertas'),
              s.alertTopic.isEmpty ? tr('Avisos de disco cheio, memória e container parado') : tr('Ativos'),
              _alerts,
              done: s.alertTopic.isNotEmpty),
          const SizedBox(height: 12),
          _primary(tr('Ir para o painel'), _finish),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _trail.length == 1,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: _trail.length == 1
              ? null
              : IconButton(
                  icon: const Icon(Icons.arrow_back_rounded), tooltip: tr('Voltar'), onPressed: _busy ? null : _back),
          actions: [
            if (_step != _Step.extras) TextButton(onPressed: _busy ? null : _finish, child: Text(tr('Pular'))),
          ],
          bottom: _step == _Step.welcome
              ? null
              : PreferredSize(
                  preferredSize: const Size.fromHeight(4),
                  child: LinearProgressIndicator(
                      value: _step.index / _Step.extras.index, minHeight: 4, backgroundColor: CleiColors.surfaceHigh),
                ),
        ),
        body: SafeArea(
          child: ListView(
            key: ValueKey(_step),
            padding: const EdgeInsets.all(24),
            children: [
              ..._body(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(_error!, style: TextStyle(color: CleiColors.bad)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
