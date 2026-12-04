import 'package:flutter/material.dart';

import '../core/alerts.dart';
import '../core/core.dart';
import '../core/settings.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';
import '../i18n.dart';

/// Alertas do servidor: liga/desliga, limites e últimos avisos.
class AlertsScreen extends StatefulWidget {
  final ServerConfig server;
  const AlertsScreen({super.key, required this.server});
  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  bool _busy = false;
  List<ServerAlert>? _recent;
  String? _recentError;

  ServerConfig get _s => widget.server;
  bool get _on => _s.alertTopic.isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (_on) _loadRecent();
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _loadRecent() async {
    try {
      final r = await ServerAlerts.recent(_s);
      if (mounted) setState(() {
        _recent = r;
        _recentError = null;
      });
    } catch (e) {
      if (mounted) setState(() => _recentError = friendlyError(e));
    }
  }

  Future<void> _do(Future<void> Function() f, String ok) async {
    setState(() => _busy = true);
    try {
      await f();
      _snack(ok);
    } catch (e) {
      _snack(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (_on) _loadRecent();
  }

  Future<void> _enable() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('Ativar alertas')),
        content: Text(
          tr('No servidor {0} o app vai:\n'
              '• criar o container "clei-ntfy" (porta {1}), que guarda os avisos;\n'
              '• instalar um script em ~/.local/share/clei e agendar no cron do usuário a cada 5 min.\n\n'
              'O celular confere os avisos pela tailnet a cada ~15 min, mesmo com o app fechado. '
              'Nenhuma senha é usada em segundo plano.', [_s.name, _s.alertPort]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Ativar'))),
        ],
      ),
    );
    if (ok != true) return;
    await CleiCore.instance.requestNotifications().catchError((_) {});
    await _do(() => ServerAlerts.install(_s), tr('Alertas ativados. Um aviso de teste foi enviado.'));
  }

  Future<void> _disable() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('Desativar alertas?')),
        content: Text(tr('Remove o container clei-ntfy, o script e a linha do cron no servidor.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Desativar'))),
        ],
      ),
    );
    if (ok != true) return;
    await _do(() => ServerAlerts.uninstall(_s), tr('Alertas desativados'));
    setState(() => _recent = null);
  }

  Widget _slider(String label, int value, void Function(int) set) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(children: [
          SizedBox(width: 120, child: Text(label, style: TextStyle(color: CleiColors.text))),
          Expanded(
            child: Slider(
              min: 50,
              max: 99,
              divisions: 49,
              value: value.toDouble(),
              label: '$value%',
              onChanged: _busy ? null : (v) => setState(() => set(v.round())),
            ),
          ),
          SizedBox(width: 44, child: Text('$value%', textAlign: TextAlign.end)),
        ]),
      );

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return tr('agora');
    if (d.inHours < 1) return tr('há {0} min', [d.inMinutes]);
    if (d.inDays < 1) return tr('há {0} h', [d.inHours]);
    return tr('há {0} d', [d.inDays]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.notifications_active_rounded,
        title: tr('Alertas'),
        subtitle: _s.name,
        onClose: () => Navigator.pop(context),
        progress: _busy ? 0 : null,
        actions: [
          if (_on) IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: tr('Atualizar'), onPressed: _loadRecent),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: SwitchListTile(
            title: Text(tr('Avisar no celular')),
            subtitle: Text(_on ? tr('Ativo · confere a cada ~15 min') : tr('Desligado'),
                style: TextStyle(fontSize: 12, color: _on ? CleiColors.ok : CleiColors.muted)),
            value: _on,
            onChanged: _busy ? null : (v) => v ? _enable() : _disable(),
          ),
        ),
        const SizedBox(height: 16),
        Text(tr('QUANDO AVISAR'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CleiColors.muted)),
        const SizedBox(height: 6),
        _slider(tr('Disco acima de'), _s.alertDisk, (v) => _s.alertDisk = v),
        _slider(tr('RAM acima de'), _s.alertMem, (v) => _s.alertMem = v),
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text(tr('Container parou ou reinicia em loop')),
          value: _s.alertContainers,
          onChanged: _busy ? null : (v) => setState(() => _s.alertContainers = v),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(tr('Servidor sem resposta na tailnet também gera aviso (pelo próprio celular).'),
              style: TextStyle(fontSize: 12, color: CleiColors.muted)),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.tonalIcon(
            onPressed: _busy
                ? null
                : () => _on
                    ? _do(() => ServerAlerts.install(_s), tr('Limites salvos no servidor'))
                    : _do(() => AppSettings.instance.save(), tr('Salvo')),
            icon: const Icon(Icons.save_rounded),
            label: Text(_on ? tr('Salvar no servidor') : tr('Salvar')),
          ),
          if (_on)
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _do(() => ServerAlerts.test(_s), tr('Teste enviado')),
              icon: const Icon(Icons.send_rounded),
              label: Text(tr('Enviar teste')),
            ),
          if (_on)
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _do(() => ServerAlerts.runNow(_s), tr('Verificação feita')),
              icon: const Icon(Icons.fact_check_rounded),
              label: Text(tr('Verificar agora')),
            ),
        ]),
        if (_on) ...[
          const SizedBox(height: 24),
          Text(tr('ÚLTIMAS 48 HORAS'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CleiColors.muted)),
          const SizedBox(height: 6),
          if (_recentError != null)
            Text(_recentError!, style: TextStyle(color: CleiColors.bad, fontSize: 12))
          else if (_recent == null)
            const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
          else if (_recent!.isEmpty)
            Text(tr('Nenhum aviso'), style: TextStyle(color: CleiColors.muted))
          else
            for (final a in _recent!)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(
                  a.priority >= 4 ? Icons.warning_amber_rounded : Icons.check_circle_outline_rounded,
                  color: a.priority >= 4 ? CleiColors.warn : CleiColors.ok,
                ),
                title: Text(a.title, style: TextStyle(fontWeight: FontWeight.w600, color: CleiColors.text)),
                subtitle: Text('${a.message}\n${_ago(a.time)}', style: TextStyle(fontSize: 12, color: CleiColors.muted)),
                isThreeLine: true,
              ),
        ],
      ]),
    );
  }
}
