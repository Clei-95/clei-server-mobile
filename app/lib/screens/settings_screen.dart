import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';

import '../core/core.dart';
import '../core/settings.dart';
import '../core/updates.dart';
import '../theme.dart';
import '../widgets/clei_logo.dart';
import '../widgets/update_banner.dart';
import '../version.dart';
import 'diagnostics_screen.dart';
import 'server_edit_screen.dart';
import '../i18n.dart';
import '../core/alerts.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final s = AppSettings.instance;
  late final _device = TextEditingController(text: s.deviceName);
  late final _control = TextEditingController(text: s.controlUrl);
  late final _updDir = TextEditingController(text: s.updateDir);
  bool _checking = false;
  late int _lock = s.lockAfterSeconds;
  late bool _biometric = s.biometricEnabled;

  @override
  void initState() {
    super.initState();
    s.addListener(_changed);
  }

  @override
  void dispose() {
    s.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _toggleBiometric(bool on) async {
    if (on) {
      // Confirma que a biometria funciona antes de ligar (evita ficar trancado fora).
      try {
        final auth = LocalAuthentication();
        if (!await auth.isDeviceSupported()) {
          _snack(tr('Configure digital, rosto ou PIN no aparelho primeiro.'));
          return;
        }
        final ok = await auth.authenticate(localizedReason: tr('Confirme para ativar o bloqueio'));
        if (!ok) return;
      } catch (e) {
        _snack(tr('Não foi possível usar a biometria: {0}', [e]));
        return;
      }
    }
    if (!on && s.vaultEnabled) await s.setVault(false); // o cofre depende do bloqueio
    setState(() => _biometric = on);
    s.biometricEnabled = on;
    await s.save();
  }

  /// Liga o cofre e já testa: cifra, autentica e decifra (evita ficar sem as senhas).
  Future<void> _toggleVault(bool on) async {
    final core = CleiCore.instance;
    try {
      if (!on) {
        await s.setVault(false);
        _snack(tr('Senhas guardadas sem exigir biometria.'));
        return;
      }
      await core.vaultCreate();
      final probe = await core.vaultEncrypt('ok');
      final ok = await LocalAuthentication().authenticate(localizedReason: tr('Confirme para proteger as senhas'));
      if (!ok) return;
      if (await core.vaultDecrypt(probe) != 'ok') throw StateError(tr('teste do cofre falhou'));
      await s.setVault(true);
      _snack(tr('Senhas e chaves agora só abrem com a biometria.'));
    } on VaultAuthRequired {
      _snack(tr('Use digital ou PIN: o rosto deste aparelho não libera o cofre do Android.'));
    } catch (e) {
      _snack(tr('Não foi possível ativar: {0}', [e]));
    } finally {
      if (mounted) setState(() {});
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _save() async {
    s
      ..deviceName = _device.text.trim().isEmpty ? 'clei-mobile' : _device.text.trim()
      ..controlUrl = _control.text.trim()
      ..updateDir = _updDir.text.trim().isEmpty ? 'clei-server-mobile' : _updDir.text.trim()
      ..lockAfterSeconds = _lock;
    await s.save();
    if (mounted) {
      _snack(tr('Salvo'));
      Navigator.pop(context);
    }
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('Sair da tailnet?')),
        content: Text(tr('Este aparelho será desconectado e o estado local apagado. Para voltar será preciso autorizar de novo.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancelar'))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Sair'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await CleiCore.instance.logout();
    } catch (_) {}
    await CleiCore.instance.start(hostname: s.deviceName, controlUrl: s.controlUrl);
    if (mounted) Navigator.pop(context);
  }

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
        child: Text(t.toUpperCase(),
            style: TextStyle(color: CleiColors.muted, fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w600)),
      );

  Future<void> _checkUpdate() async {
    s.updateDir = _updDir.text.trim().isEmpty ? 'clei-server-mobile' : _updDir.text.trim();
    setState(() => _checking = true);
    try {
      final r = await Updates.instance.check(force: true);
      if (!mounted) return;
      if (r == null) {
        _snack(tr('Você já está na versão mais recente ({0})', [appVersion]));
      } else {
        await showUpdateSheet(context, r);
      }
    } catch (_) {
      _snack(Updates.instance.error ?? tr('Não foi possível conferir'));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Widget _field(TextEditingController c, String label, {String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(controller: c, decoration: InputDecoration(labelText: label, hintText: hint)),
      );

  @override
  Widget build(BuildContext context) {
    final active = s.active;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Configurações')),
        actions: [TextButton(onPressed: _save, child: Text(tr('Salvar')))],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        _section(tr('Servidores')),
        if (s.servers.isEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(tr('Nenhum servidor ainda.'), style: TextStyle(color: CleiColors.muted)),
          ),
        for (final srv in s.servers)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(Icons.dns_rounded, color: srv.id == active?.id ? CleiColors.accent : CleiColors.muted),
              title: Text(srv.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                tr('{0}{1} · {2} serviço(s)', [srv.sshUser.isEmpty ? '' : '${srv.sshUser}@', srv.host, srv.services.length]),
                style: TextStyle(fontSize: 12, color: CleiColors.muted),
              ),
              trailing: srv.id == active?.id
                  ? Chip(label: Text(tr('ativo'), style: const TextStyle(fontSize: 11)), visualDensity: VisualDensity.compact)
                  : const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => ServerEditScreen(server: srv)),
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => addServerFlow(context),
            icon: const Icon(Icons.add),
            label: Text(tr('Adicionar servidor')),
          ),
        ),
        _section(tr('Aparência')),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'system', icon: Icon(Icons.brightness_auto_rounded), label: Text(tr('Sistema'))),
            ButtonSegment(value: 'light', icon: Icon(Icons.light_mode_rounded), label: Text(tr('Claro'))),
            ButtonSegment(value: 'dark', icon: Icon(Icons.dark_mode_rounded), label: Text(tr('Escuro'))),
          ],
          selected: {s.themeMode},
          onSelectionChanged: (v) async {
            s.themeMode = v.first;
            await s.save();
          },
        ),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'system', icon: const Icon(Icons.translate_rounded), label: Text(tr('Automático'))),
            for (final e in I18n.languages.entries) ButtonSegment(value: e.key, label: Text(e.value)),
          ],
          selected: {s.language},
          onSelectionChanged: (v) async {
            s.language = v.first;
            await s.save();
          },
        ),
        _section(tr('Segurança')),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Exigir biometria ao abrir')),
          subtitle: Text(tr('Digital, rosto ou PIN do aparelho'), style: TextStyle(fontSize: 12)),
          value: _biometric,
          onChanged: _toggleBiometric,
        ),
        if (_biometric)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Proteger senhas e chaves com a biometria')),
            subtitle: Text(
                tr('Ficam cifradas no cofre do Android e só abrem depois da digital/PIN. Se o bloqueio de tela do aparelho for removido, será preciso cadastrá-las de novo.'),
                style: TextStyle(fontSize: 12)),
            value: s.vaultEnabled,
            onChanged: _toggleVault,
          ),
        if (_biometric)
          DropdownButtonFormField<int>(
            initialValue: _lock,
            decoration: InputDecoration(labelText: tr('Bloquear após (em segundo plano)')),
            items: [
              DropdownMenuItem(value: 0, child: Text(tr('Imediatamente'))),
              DropdownMenuItem(value: 30, child: Text(tr('30 segundos'))),
              DropdownMenuItem(value: 120, child: Text(tr('2 minutos'))),
              DropdownMenuItem(value: 600, child: Text(tr('10 minutos'))),
            ],
            onChanged: (v) => setState(() => _lock = v ?? 30),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Bloquear capturas de tela')),
          subtitle: Text(tr('Impede prints e esconde o app em "recentes"'), style: TextStyle(fontSize: 12)),
          value: s.blockScreenshots,
          onChanged: (v) async {
            setState(() => s.blockScreenshots = v);
            await CleiCore.instance.setSecureScreen(v);
            await s.save();
          },
        ),
        _section(tr('Tailnet')),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Usar Tailscale')),
          subtitle: Text(s.useTailscale
              ? tr('Acessa os servidores de qualquer lugar pela tailnet')
              : tr('Desligado: o app só conecta pela rede local (Wi-Fi de casa)')),
          value: s.useTailscale,
          onChanged: (v) async {
            s.useTailscale = v;
            await s.save();
            ServerAlerts.sync().catchError((_) {});
            if (mounted) setState(() {});
          },
        ),
        if (s.useTailscale) ...[
          _field(_device, tr('Nome deste aparelho na tailnet')),
          _field(_control, tr('Servidor de controle (opcional)'), hint: tr('vazio = Tailscale; ou URL do Headscale')),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _logout,
            icon: Icon(Icons.logout_rounded, color: CleiColors.bad),
            label: Text(tr('Sair da tailnet'), style: TextStyle(color: CleiColors.bad)),
          ),
        ],
        _section(tr('Atualizações')),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.system_update_rounded),
          title: Text(tr('Versão instalada: {0}', [appVersion])),
          subtitle: Text(
              switch (s.updateSource) {
                'server' => tr('Busca versões novas no servidor, pela tailnet'),
                'both' => tr('Busca no GitHub e no servidor (usa a mais nova)'),
                _ => tr('Busca versões novas no GitHub'),
              },
              style: const TextStyle(fontSize: 12)),
          trailing: _checking
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : TextButton(onPressed: _checkUpdate, child: Text(tr('Procurar'))),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'github', label: Text('GitHub'), icon: Icon(Icons.public_rounded)),
              ButtonSegment(value: 'server', label: Text(tr('Servidor')), icon: Icon(Icons.dns_rounded)),
              ButtonSegment(value: 'both', label: Text(tr('Os dois'))),
            ],
            selected: {s.updateSource},
            onSelectionChanged: (v) => setState(() => s.updateSource = v.first),
          ),
        ),
        if (s.updateSource != 'github' && s.servers.length > 1)
          DropdownButtonFormField<String>(
            initialValue: Updates.instance.server?.id,
            decoration: InputDecoration(labelText: tr('Servidor com as atualizações')),
            items: [for (final x in s.servers) DropdownMenuItem(value: x.id, child: Text(x.name))],
            onChanged: (v) => setState(() => s.updateServerId = v ?? ''),
          ),
        const SizedBox(height: 10),
        if (s.updateSource != 'github')
          _field(_updDir, tr('Pasta no servidor'), hint: tr('relativa à pasta pessoal, ex.: clei-server-mobile')),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Procurar ao abrir o app')),
          subtitle: Text(tr('No máximo a cada 3 horas'), style: TextStyle(fontSize: 12)),
          value: s.updateCheck,
          onChanged: (v) => setState(() => s.updateCheck = v),
        ),
        _section(tr('Diagnóstico')),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.bug_report_rounded),
          title: Text(tr('Logs e crashes')),
          subtitle: Text(tr('Para investigar se o app fechar sozinho'), style: TextStyle(fontSize: 12)),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DiagnosticsScreen())),
        ),
        const SizedBox(height: 24),
        const Center(child: CleiLogo(size: 48)),
        const SizedBox(height: 8),
        Center(
          child: Text(tr('Clei Server v{0}', [appVersion]), style: TextStyle(color: CleiColors.muted, fontSize: 12)),
        ),
        const SizedBox(height: 40),
      ]),
    );
  }
}
