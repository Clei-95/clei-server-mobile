import 'package:flutter/material.dart';

import '../core/core.dart';
import '../core/service_icons.dart';
import '../core/settings.dart';
import '../theme.dart';
import 'discover_services_screen.dart';
import 'icon_picker_screen.dart';
import 'lan_scan_screen.dart';
import '../core/alerts.dart';
import 'server_picker_screen.dart';
import '../i18n.dart';

/// Cria ou edita um servidor (SSH + serviços web).
class ServerEditScreen extends StatefulWidget {
  final ServerConfig? server; // null = novo
  final TailnetPeer? fromPeer; // pré-preenche a partir da tailnet
  final String? network; // modo inicial de um servidor novo ('local' = rede de casa)
  const ServerEditScreen({super.key, this.server, this.fromPeer, this.network});

  @override
  State<ServerEditScreen> createState() => _ServerEditScreenState();
}

class _ServerEditScreenState extends State<ServerEditScreen> {
  final settings = AppSettings.instance;
  late final bool _isNew = widget.server == null;
  late final ServerConfig s = widget.server ??
      ServerConfig(
        name: widget.fromPeer?.name ?? '',
        host: widget.fromPeer?.name ?? '',
        // Reaproveita o usuário do primeiro servidor como sugestão.
        sshUser: settings.servers.isNotEmpty ? settings.servers.first.sshUser : '',
      );

  late final _name = TextEditingController(text: s.name);
  late final _host = TextEditingController(text: s.host);
  late final _lan = TextEditingController(text: s.lanHost);
  late String _network = settings.useTailscale ? (_isNew ? (widget.network ?? 'tailnet') : s.network) : 'local';
  late final _port = TextEditingController(text: '${s.sshPort}');
  late final _user = TextEditingController(text: s.sshUser);
  late final _key = TextEditingController(text: s.sshKey);
  late final _pass = TextEditingController(text: s.sshPassword);
  late List<WebService> _services = s.services.map((w) => WebService.fromJson(w.toJson())).toList();
  late String _fingerprint = s.hostFingerprint;
  late bool _useTmux = s.useTmux;
  bool _installing = false;

  @override
  void initState() {
    super.initState();
    // Um servidor novo já vem com o Portainer sugerido (dá para remover).
    if (_isNew && _services.isEmpty && s.host.isNotEmpty) {
      _services = [WebService(name: 'Portainer', url: 'https://${s.host}:9443', icon: 'docker')];
    }
  }

  Future<void> _pickHost() async {
    final p = await Navigator.push<TailnetPeer>(
      context,
      MaterialPageRoute(builder: (_) => const ServerPickerScreen()),
    );
    if (p == null) return;
    setState(() {
      final oldHost = _host.text.trim();
      _host.text = p.name;
      if (_name.text.trim().isEmpty || _name.text.trim() == oldHost) _name.text = p.name;
      for (final w in _services) {
        if (oldHost.isNotEmpty) w.url = w.url.replaceFirst('://$oldHost', '://${p.name}');
      }
      _fingerprint = '';
    });
  }

  /// Procura a máquina na rede do Wi-Fi e preenche [c].
  Future<void> _scanLan(TextEditingController c) async {
    final h = await Navigator.push<LanHost>(
      context,
      MaterialPageRoute(builder: (_) => LanScanScreen(port: int.tryParse(_port.text.trim()) ?? 22)),
    );
    if (h == null || !mounted) return;
    setState(() {
      final old = c.text.trim();
      c.text = h.ip;
      if (_name.text.trim().isEmpty || _name.text.trim() == old) {
        _name.text = h.name.isEmpty ? h.ip : h.name.split('.').first;
      }
      if (identical(c, _host)) {
        for (final w in _services) {
          if (old.isNotEmpty) w.url = w.url.replaceFirst('://$old', '://${h.ip}');
        }
        _fingerprint = '';
      }
    });
  }

  /// Endereço da rede local que este formulário usa agora (para o núcleo rotear direto).
  String get _localAddr => switch (_network) {
        'local' => _host.text.trim(),
        'auto' => _lan.text.trim(),
        _ => '',
      };

  Future<void> _syncRoutes() => CleiCore.instance.setLocalHosts([
        for (final o in settings.servers)
          if (o.id != s.id) o.localAddress,
        _localAddr,
      ]);

  Future<void> _save() async {
    final host = _host.text.trim();
    if (host.isEmpty) {
      _snack(tr('Informe o host'));
      return;
    }
    if (_network == 'auto' && _lan.text.trim().isEmpty) {
      _snack(tr('Informe o endereço na rede local'));
      return;
    }
    if (host != s.host) _fingerprint = '';
    s
      ..name = _name.text.trim().isEmpty ? host : _name.text.trim()
      ..host = host
      ..sshPort = int.tryParse(_port.text.trim()) ?? 22
      ..sshUser = _user.text.trim()
      ..sshKey = _key.text.trim()
      ..sshPassword = _pass.text
      ..hostFingerprint = _fingerprint
      ..useTmux = _useTmux
      ..network = _network
      ..lanHost = _network == 'auto' ? _lan.text.trim() : ''
      ..onLan = false
      ..services = _services;
    if (_isNew) {
      await settings.addServer(s);
    } else {
      await settings.save();
    }
    ServerAlerts.sync().catchError((_) {});
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('Remover {0}?', [s.name])),
        content: Text(tr('Remove o servidor do app (não mexe na máquina nem na tailnet).')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancelar'))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Remover'))),
        ],
      ),
    );
    if (ok != true) return;
    await settings.removeServer(s);
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _editService([WebService? svc]) async {
    final name = TextEditingController(text: svc?.name ?? '');
    final url = TextEditingController(text: svc?.url ?? 'https://${_host.text.trim()}:');
    var insecure = svc?.insecure ?? true;
    var icon = svc?.icon ?? 'web';
    var iconChosen = svc != null;
    IconLibrary.instance.names().catchError((_) => <String>[]);
    final action = await showDialog<String>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          title: Text(svc == null ? tr('Novo serviço') : tr('Editar serviço')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, decoration: InputDecoration(labelText: tr('Nome'))),
              const SizedBox(height: 10),
              TextField(controller: url, decoration: InputDecoration(labelText: tr('URL (na tailnet)'))),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Aceitar certificado autoassinado')),
                value: insecure,
                onChanged: (v) => set(() => insecure = v),
              ),
              const SizedBox(height: 4),
              Row(children: [
                Container(
                  width: 48,
                  height: 48,
                  padding: const EdgeInsets.all(8),
                  decoration:
                      BoxDecoration(color: CleiColors.surfaceHigh, borderRadius: BorderRadius.circular(12)),
                  child: Center(child: ServiceIcon(icon, size: 30)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final v = await Navigator.push<String>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => IconPickerScreen(
                            current: icon,
                            name: name.text.trim(),
                            url: url.text.trim(),
                            server: _isNew ? null : s,
                          ),
                        ),
                      );
                      if (v != null) {
                        iconChosen = true;
                        set(() => icon = v);
                      }
                    },
                    icon: const Icon(Icons.image_search_rounded),
                    label: Text(tr('Escolher ícone')),
                  ),
                ),
              ]),
            ]),
          ),
          actions: [
            if (svc != null)
              TextButton(
                onPressed: () => Navigator.pop(context, 'delete'),
                child: Text(tr('Remover'), style: TextStyle(color: CleiColors.bad)),
              ),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancelar'))),
            TextButton(onPressed: () => Navigator.pop(context, 'save'), child: const Text('OK')),
          ],
        ),
      ),
    );
    if (action == null) return;
    // Serviço novo sem ícone escolhido: tenta achar um pelo nome/porta.
    if (action == 'save' && !iconChosen && icon == 'web') {
      final port = Uri.tryParse(url.text.trim())?.hasPort == true ? Uri.parse(url.text.trim()).port : null;
      final n = IconLibrary.instance.suggest(name.text, port: port);
      if (n != null && await IconLibrary.instance.ensure(n) != null) icon = 'app:$n';
    }
    if (!mounted) return;
    setState(() {
      if (action == 'delete') {
        _services.remove(svc);
      } else if (svc != null) {
        svc
          ..name = name.text.trim()
          ..url = url.text.trim()
          ..insecure = insecure
          ..icon = icon;
      } else if (name.text.trim().isNotEmpty) {
        _services.add(WebService(name: name.text.trim(), url: url.text.trim(), insecure: insecure, icon: icon));
      }
    });
  }

  bool _suggesting = false;

  /// Troca os ícones simples pelos da biblioteca, quando o nome/porta bate.
  Future<void> _suggestAll() async {
    setState(() => _suggesting = true);
    var n = 0;
    try {
      final lib = IconLibrary.instance;
      await lib.names();
      for (final w in _services) {
        if (w.icon.startsWith('app:') || w.icon.startsWith('file:')) continue;
        final m = lib.suggestFor(w);
        if (m != null && await lib.ensure(m) != null) {
          w.icon = 'app:$m';
          n++;
        }
      }
      _snack(n == 0
          ? tr('Nenhum ícone novo encontrado. Toque num serviço para escolher.')
          : tr('{0} ícone(s) aplicado(s). Toque em Salvar para manter.', [n]));
    } catch (e) {
      _snack(tr('Não foi possível baixar os ícones: {0}', [friendlyError(e)]));
    } finally {
      if (mounted) setState(() => _suggesting = false);
    }
  }

  Future<void> _discover() async {
    final found = await Navigator.push<List<WebService>>(
      context,
      MaterialPageRoute(builder: (_) => DiscoverServicesScreen(server: s, existing: _services)),
    );
    if (found == null || found.isEmpty) return;
    setState(() => _services.addAll(found));
    _snack(tr('{0} serviço(s) adicionado(s). Toque em Salvar para manter.', [found.length]));
  }

  SshTarget _target({String? key, String? password}) => SshTarget(
        host: _host.text.trim(),
        port: int.tryParse(_port.text.trim()) ?? 22,
        user: _user.text.trim(),
        key: key ?? _key.text.trim(),
        password: password ?? _pass.text,
        fingerprint: _fingerprint,
      );

  /// Gera um par Ed25519 no celular, instala a chave pública no
  /// authorized_keys do servidor (usando o acesso atual) e testa o login só com ela.
  Future<void> _generateKey() async {
    if (_host.text.trim().isEmpty || _user.text.trim().isEmpty) {
      _snack(tr('Preencha host e usuário primeiro'));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('Gerar chave SSH')),
        content: Text(tr('Cria uma chave Ed25519 no celular e adiciona a parte pública em '
            '~/.ssh/authorized_keys do servidor, usando a senha ou chave atuais. '
            'Depois testa o login só com a chave nova.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Gerar e instalar'))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _installing = true);
    await _syncRoutes();
    final core = CleiCore.instance;
    try {
      final (priv, pub) = await core.generateSshKey('${settings.deviceName}@clei-server');
      final q = "'${pub.trim().replaceAll("'", "'\''")}'";
      final r = await core.sftpOpen(_target());
      if (_fingerprint.isEmpty) _fingerprint = r.fingerprint;
      try {
        await core.sftpExec(
            r.id,
            'umask 077; mkdir -p ~/.ssh && touch ~/.ssh/authorized_keys && chmod 700 ~/.ssh && '
            'chmod 600 ~/.ssh/authorized_keys && (grep -qxF $q ~/.ssh/authorized_keys || echo $q >> ~/.ssh/authorized_keys)');
      } finally {
        core.sftpClose(r.id).catchError((_) {});
      }
      // Testa só com a chave nova.
      final t = await core.sftpOpen(_target(key: priv, password: ''));
      core.sftpClose(t.id).catchError((_) {});
      setState(() => _key.text = priv);
      if (!mounted) return;
      final drop = _pass.text.isNotEmpty &&
          (await showDialog<bool>(
                context: context,
                builder: (_) => AlertDialog(
                  title: Text(tr('Chave instalada ✓')),
                  content: Text(tr('O login com a chave funcionou. Apagar a senha salva no app?')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Manter'))),
                    FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Apagar senha'))),
                  ],
                ),
              ) ??
              false);
      if (drop) setState(() => _pass.clear());
      _snack(tr('Chave instalada. Toque em Salvar para guardar.'));
    } catch (e) {
      _snack(tr('Falhou: {0}', [friendlyError(e)]));
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
        child: Text(t.toUpperCase(),
            style: TextStyle(color: CleiColors.muted, fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w600)),
      );

  Widget _field(TextEditingController c, String label,
          {bool obscure = false, int lines = 1, TextInputType? type, String? hint, Widget? suffix}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: c,
          obscureText: obscure,
          maxLines: obscure ? 1 : lines,
          keyboardType: type,
          decoration: InputDecoration(labelText: label, hintText: hint, suffixIcon: suffix),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? tr('Novo servidor') : s.name),
        actions: [TextButton(onPressed: _save, child: Text(tr('Salvar')))],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        _section(tr('Máquina')),
        if (settings.useTailscale) ...[
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'tailnet', label: Text(tr('Tailscale')), icon: const Icon(Icons.public_rounded)),
              ButtonSegment(value: 'local', label: Text(tr('Rede local')), icon: const Icon(Icons.wifi_rounded)),
              ButtonSegment(value: 'auto', label: Text(tr('Automático')), icon: const Icon(Icons.sync_alt_rounded)),
            ],
            selected: {_network},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _network = v.first),
          ),
          const SizedBox(height: 8),
          Text(
            switch (_network) {
              'local' => tr('Conecta direto pela rede de casa, sem Tailscale. Fora de casa o servidor não fica acessível.'),
              'auto' => tr('Em casa conecta direto pela rede local (mais rápido); fora de casa usa o Tailscale.'),
              _ => tr('Conecta pela tailnet, de qualquer lugar.'),
            },
            style: TextStyle(color: CleiColors.muted, fontSize: 12),
          ),
          const SizedBox(height: 14),
        ],
        if (_network == 'local')
          _field(_host, tr('Endereço na rede local'),
              hint: tr('ex.: 192.168.1.10'),
              suffix: IconButton(
                icon: const Icon(Icons.wifi_find_rounded),
                tooltip: tr('Procurar na rede'),
                onPressed: () => _scanLan(_host),
              ))
        else ...[
          _field(_host, tr('Host na tailnet'),
              hint: tr('nome MagicDNS ou 100.x.y.z'),
              suffix: IconButton(
                icon: const Icon(Icons.list_alt_rounded),
                tooltip: tr('Escolher da tailnet'),
                onPressed: _pickHost,
              )),
          if (_network == 'auto')
            _field(_lan, tr('Endereço na rede local'),
                hint: tr('ex.: 192.168.1.10'),
                suffix: IconButton(
                  icon: const Icon(Icons.wifi_find_rounded),
                  tooltip: tr('Procurar na rede'),
                  onPressed: () => _scanLan(_lan),
                )),
        ],
        _field(_name, tr('Nome exibido')),
        _section('SSH / SFTP'),
        Row(children: [
          Expanded(flex: 2, child: _field(_user, tr('Usuário'))),
          const SizedBox(width: 10),
          Expanded(child: _field(_port, tr('Porta'), type: TextInputType.number)),
        ]),
        _field(_pass, tr('Senha'), obscure: true),
        _field(_key, tr('Chave privada (PEM, opcional)'), lines: 4, hint: '-----BEGIN OPENSSH PRIVATE KEY-----'),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _installing ? null : _generateKey,
            icon: _installing
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.key_rounded),
            label: Text(tr('Gerar chave e instalar no servidor')),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Usar tmux no terminal')),
          subtitle: Text(tr('A sessão continua rodando no servidor se a conexão cair')),
          value: _useTmux,
          onChanged: (v) => setState(() => _useTmux = v),
        ),
        if (_network != 'local')
        Text(
          tr('Com Tailscale SSH ativo no servidor, deixe chave e senha vazias.'),
          style: TextStyle(color: CleiColors.muted, fontSize: 12),
        ),
        if (_fingerprint.isNotEmpty)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Chave do servidor confiada')),
            subtitle: Text(_fingerprint, style: const TextStyle(fontSize: 11)),
            trailing: TextButton(
              onPressed: () => setState(() => _fingerprint = ''),
              child: Text(tr('Esquecer')),
            ),
          ),
        _section(tr('Serviços web')),
        for (final svc in _services)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: SizedBox(width: 30, height: 30, child: Center(child: ServiceIcon(svc.icon, size: 28))),
            title: Text(svc.name),
            subtitle: Text(svc.url, style: const TextStyle(fontSize: 12)),
            trailing: const Icon(Icons.edit_rounded, size: 18),
            onTap: () => _editService(svc),
          ),
        Wrap(spacing: 4, children: [
          TextButton.icon(
            onPressed: () => _editService(),
            icon: const Icon(Icons.add),
            label: Text(tr('Adicionar serviço')),
          ),
          if (!_isNew)
            TextButton.icon(
              onPressed: _discover,
              icon: const Icon(Icons.travel_explore_rounded),
              label: Text(tr('Encontrar no servidor')),
            ),
          if (_services.isNotEmpty)
            TextButton.icon(
              onPressed: _suggesting ? null : _suggestAll,
              icon: _suggesting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.auto_awesome_rounded),
              label: Text(tr('Sugerir ícones')),
            ),
        ]),
        if (!_isNew) ...[
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: _delete,
            icon: Icon(Icons.delete_outline_rounded, color: CleiColors.bad),
            label: Text(tr('Remover servidor'), style: TextStyle(color: CleiColors.bad)),
          ),
        ],
        const SizedBox(height: 40),
      ]),
    );
  }
}

/// Fluxo "adicionar servidor": escolhe na tailnet e abre a edição.
Future<void> addServerFlow(BuildContext context) async {
  if (!AppSettings.instance.useTailscale) {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ServerEditScreen(network: 'local')));
    return;
  }
  final p = await Navigator.push<TailnetPeer>(
    context,
    MaterialPageRoute(builder: (_) => const ServerPickerScreen(offerLan: true)),
  );
  if (p == null || !context.mounted) return;
  await Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => ServerEditScreen(fromPeer: p)),
  );
}
