import 'dart:async';

import 'package:flutter/material.dart';

import '../core/core.dart';
import '../core/service_icons.dart';
import '../core/settings.dart';
import '../core/terminal_sessions.dart';
import '../theme.dart';
import '../widgets/clei_logo.dart';
import '../widgets/update_banner.dart';
import '../core/updates.dart';
import '../widgets/demo_banner.dart';
import '../widgets/hardware_card.dart';
import 'alerts_screen.dart';
import 'disk_health_screen.dart';
import 'disk_usage_screen.dart';
import 'system_logs_screen.dart';
import 'containers_screen.dart';
import 'system_services_screen.dart';
import 'tunnels_screen.dart';
import 'files/explorer_screen.dart';
import 'server_edit_screen.dart';
import 'terminal_screen.dart';
import 'web_screen.dart';
import '../i18n.dart';

class Dashboard extends StatefulWidget {
  final NetStatus status;
  const Dashboard({super.key, required this.status});
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  final _settings = AppSettings.instance;
  int? _sshPing;
  final Map<String, int> _svcPing = {};
  Timer? _timer;
  String? _pingedId;
  String _via = '';

  @override
  void initState() {
    super.initState();
    _settings.addListener(_onSettings);
    TerminalSessions.instance.addListener(_onSessions);
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _refresh());
    // Confere se há versão nova do app (no máximo a cada 3 h).
    Future.delayed(const Duration(seconds: 4), () => Updates.instance.check().catchError((_) => null));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _settings.removeListener(_onSettings);
    TerminalSessions.instance.removeListener(_onSessions);
    super.dispose();
  }

  // Adiado: a tela do terminal abre a sessão durante a própria montagem.
  void _onSessions() => scheduleMicrotask(() {
        if (mounted) setState(() {});
      });

  void _onSettings() {
    if (!mounted) return;
    setState(() {});
    if (_settings.active?.id != _pingedId) _refresh();
  }

  Future<void> _refresh() async {
    final srv = _settings.active;
    if (srv == null) return;
    if (srv.id != _pingedId) {
      setState(() {
        _pingedId = srv.id;
        _sshPing = null;
        _svcPing.clear();
      });
    }
    final core = CleiCore.instance;
    // Automático: em casa (servidor responde na rede local) conecta direto.
    var p = -1;
    if (srv.network == 'auto' && srv.lanHost.isNotEmpty) {
      p = await core.pingMs(srv.lanHost, srv.sshPort, 700);
      srv.onLan = p >= 0;
    }
    if (p < 0) p = await core.ping(srv.activeHost, srv.sshPort);
    final via = await core.via(srv.activeHost);
    if (!mounted || _settings.active?.id != srv.id) return;
    setState(() {
      _sshPing = p;
      _via = via;
    });
    for (final s in srv.services) {
      final u = Uri.tryParse(s.url);
      if (u == null || u.host.isEmpty) continue;
      final ms = await core.ping(u.host, u.hasPort ? u.port : (u.scheme == 'https' ? 443 : 80));
      if (mounted && _settings.active?.id == srv.id) setState(() => _svcPing[s.url] = ms);
    }
  }

  void _open(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page)).then((_) {
        if (mounted) setState(() {});
      });

  /// Folha para trocar o servidor ativo ou adicionar outro.
  Future<void> _switchServer() async {
    await showModalBottomSheet(
      context: context,
      backgroundColor: CleiColors.surface,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final srv in _settings.servers)
            ListTile(
              leading: Icon(Icons.dns_rounded,
                  color: srv.id == _settings.active?.id ? CleiColors.accent : CleiColors.muted),
              title: Text(srv.name),
              subtitle: Text(srv.host, style: TextStyle(fontSize: 12, color: CleiColors.muted)),
              trailing: srv.id == _settings.active?.id ? Icon(Icons.check_rounded, color: CleiColors.accent) : null,
              onTap: () {
                Navigator.pop(ctx);
                _settings.setActive(srv);
              },
            ),
          ListTile(
            leading: const Icon(Icons.add_rounded),
            title: Text(tr('Adicionar servidor')),
            onTap: () {
              Navigator.pop(ctx);
              addServerFlow(context);
            },
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final srv = _settings.active;
    if (srv == null) return _empty();
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          const UpdateBanner(),
          if (srv.isDemo) const DemoBanner(),
          _ServerCard(
            name: srv.name,
            host: srv.activeHost,
            via: _via,
            ping: _sshPing,
            ips: widget.status.ips,
            canSwitch: true,
            onTap: _switchServer,
            onEdit: srv.isDemo ? null : () => _open(ServerEditScreen(server: srv)),
          ),
          const SizedBox(height: 20),
          _SectionTitle(tr('Hardware')),
          const SizedBox(height: 10),
          HardwareCard(server: srv),
          const SizedBox(height: 24),
          _SectionTitle(tr('Ferramentas')),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: _Tile(
                icon: Icons.terminal_rounded,
                title: tr('Terminal'),
                subtitle: TerminalSessions.instance.forServer(srv).isEmpty
                    ? 'SSH'
                    : tr('SSH · {0} aberta(s)', [TerminalSessions.instance.forServer(srv).length]),
                color: CleiColors.accent,
                enabled: true, // sempre clicável: se falhar, mostra o erro
                onTap: () => _open(TerminalScreen(server: srv)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _Tile(
                icon: Icons.folder_rounded,
                title: tr('Arquivos'),
                subtitle: 'SFTP',
                color: CleiColors.accent2,
                enabled: true,
                onTap: () => _open(ExplorerScreen(server: srv)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _Tile(
                icon: Icons.view_in_ar_rounded,
                title: tr('Docker'),
                subtitle: tr('Containers'),
                color: CleiColors.warn,
                enabled: true,
                onTap: () => _open(ContainersScreen(server: srv)),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: _Tile(
                icon: Icons.settings_suggest_rounded,
                title: tr('Sistema'),
                subtitle: tr('Serviços'),
                color: CleiColors.accent2,
                enabled: true,
                onTap: () => _open(SystemServicesScreen(server: srv)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _Tile(
                icon: Icons.swap_horiz_rounded,
                title: tr('Túneis'),
                subtitle: Tunnels.instance.count == 0 ? tr('Portas') : tr('{0} ligado(s)', [Tunnels.instance.count]),
                color: CleiColors.accent,
                enabled: true,
                onTap: () => _open(TunnelsScreen(server: srv)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _Tile(
                icon: Icons.notifications_active_rounded,
                title: tr('Alertas'),
                subtitle: srv.alertTopic.isEmpty ? tr('Desligados') : tr('Ativos'),
                color: srv.alertTopic.isEmpty ? CleiColors.muted : CleiColors.ok,
                enabled: true,
                onTap: () => _open(AlertsScreen(server: srv)),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: _Tile(
                icon: Icons.pie_chart_rounded,
                title: tr('Discos'),
                subtitle: tr('Espaço'),
                color: CleiColors.warn,
                enabled: true,
                onTap: () => _open(DiskUsageScreen(server: srv)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _Tile(
                icon: Icons.monitor_heart_rounded,
                title: tr('Saúde'),
                subtitle: 'SMART',
                color: CleiColors.ok,
                enabled: true,
                onTap: () => _open(DiskHealthScreen(server: srv)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _Tile(
                icon: Icons.receipt_long_rounded,
                title: tr('Logs'),
                subtitle: tr('Sistema'),
                color: CleiColors.accent2,
                enabled: true,
                onTap: () => _open(SystemLogsScreen(server: srv)),
              ),
            ),
          ]),
          const SizedBox(height: 24),
          _SectionTitle(tr('Serviços')),
          const SizedBox(height: 10),
          if (srv.services.isEmpty)
            Padding(
              padding: EdgeInsets.all(12),
              child: Text(tr('Nenhum serviço neste servidor. Toque no lápis do servidor para adicionar.'),
                  style: TextStyle(color: CleiColors.muted)),
            ),
          for (final s in srv.services) ...[
            _ServiceRow(
              service: s,
              ping: _svcPing[s.url],
              onTap: () => _open(WebScreen(service: s)),
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }

  Widget _empty() => ListView(padding: const EdgeInsets.all(24), children: [
        const SizedBox(height: 40),
        const Center(child: CleiLogo(size: 72)),
        const SizedBox(height: 16),
        Text(_settings.useTailscale ? tr('Conectado à tailnet!') : tr('Modo rede local'),
            textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text(
            _settings.useTailscale
                ? tr('Escolha qual máquina você quer gerenciar.')
                : tr('Adicione o servidor da sua rede de casa. O celular precisa estar no mesmo Wi-Fi.'),
            textAlign: TextAlign.center, style: TextStyle(color: CleiColors.muted)),
        const SizedBox(height: 28),
        FilledButton.icon(
          onPressed: () => addServerFlow(context),
          icon: const Icon(Icons.add_rounded),
          label: Text(tr('Adicionar servidor')),
        ),
      ]);
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);
  @override
  Widget build(BuildContext context) => Text(text.toUpperCase(),
      style: TextStyle(color: CleiColors.muted, fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w600));
}

class _ServerCard extends StatelessWidget {
  final String name, host, via;
  final int? ping;
  final List<String> ips;
  final bool canSwitch;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  const _ServerCard({
    required this.name,
    required this.host,
    this.via = '',
    required this.ping,
    required this.ips,
    required this.canSwitch,
    required this.onTap,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final up = (ping ?? -1) >= 0;
    final checking = ping == null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Ink(
          padding: const EdgeInsets.fromLTRB(20, 20, 8, 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              colors: [
                CleiColors.accent.withValues(alpha: 0.18),
                CleiColors.accent2.withValues(alpha: 0.10),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(color: CleiColors.accent.withValues(alpha: 0.25)),
          ),
          child: Row(children: [
            Container(
              width: 56,
              height: 56,
              decoration:
                  BoxDecoration(color: CleiColors.bg.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(16)),
              child: const Center(child: CleiGlyph(size: 28)),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(
                    child: Text(name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                  ),
                  if (canSwitch) Icon(Icons.expand_more_rounded, color: CleiColors.muted),
                ]),
                const SizedBox(height: 4),
                Text(
                  checking ? tr('Verificando…') : (up ? tr('Online · {0}ms', [ping]) : tr('Sem resposta na porta SSH')),
                  style: TextStyle(color: checking ? CleiColors.muted : (up ? CleiColors.ok : CleiColors.bad)),
                ),
                Text(
                  [
                    if (name != host) host,
                    if (via == 'local') tr('via rede local') else if (via == 'tailnet') tr('via Tailscale'),
                  ].join(' · '),
                  style: TextStyle(color: CleiColors.muted, fontSize: 12),
                ),
              ]),
            ),
            if (onEdit != null)
              IconButton(
                icon: Icon(Icons.edit_rounded, size: 20, color: CleiColors.muted),
                tooltip: tr('Editar servidor'),
                onPressed: onEdit,
              ),
          ]),
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final String title, subtitle;
  final Color color;
  final bool enabled;
  final VoidCallback onTap;
  const _Tile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, color: color),
              ),
              const SizedBox(height: 14),
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: CleiColors.muted, fontSize: 12)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _ServiceRow extends StatelessWidget {
  final WebService service;
  final int? ping;
  final VoidCallback onTap;
  const _ServiceRow({required this.service, required this.ping, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final up = (ping ?? -1) >= 0;
    final color = ping == null ? CleiColors.muted : (up ? CleiColors.ok : CleiColors.bad);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        onTap: onTap,
        leading: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: CleiColors.surfaceHigh, borderRadius: BorderRadius.circular(12)),
          child: ServiceIcon(service.icon, size: 26),
        ),
        title: Text(service.name, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(service.url, style: TextStyle(color: CleiColors.muted, fontSize: 12)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Icon(Icons.chevron_right_rounded, color: CleiColors.muted),
        ]),
      ),
    );
  }
}
