import 'package:flutter/material.dart';

import '../core/alerts.dart';
import '../core/core.dart';
import '../core/settings.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';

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
        title: const Text('Ativar alertas'),
        content: Text(
          'No servidor ${_s.name} o app vai:\n'
          '• criar o container "clei-ntfy" (porta ${_s.alertPort}), que guarda os avisos;\n'
          '• instalar um script em ~/.local/share/clei e agendar no cron do usuário a cada 5 min.\n\n'
          'O celular confere os avisos pela tailnet a cada ~15 min, mesmo com o app fechado. '
          'Nenhuma senha é usada em segundo plano.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Ativar')),
        ],
      ),
    );
    if (ok != true) return;
    await CleiCore.instance.requestNotifications().catchError((_) {});
    await _do(() => ServerAlerts.install(_s), 'Alertas ativados. Um aviso de teste foi enviado.');
  }

  Future<void> _disable() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Desativar alertas?'),
        content: const Text('Remove o container clei-ntfy, o script e a linha do cron no servidor.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Desativar')),
        ],
      ),
    );
    if (ok != true) return;
    await _do(() => ServerAlerts.uninstall(_s), 'Alertas desativados');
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
    if (d.inMinutes < 1) return 'agora';
    if (d.inHours < 1) return 'há ${d.inMinutes} min';
    if (d.inDays < 1) return 'há ${d.inHours} h';
    return 'há ${d.inDays} d';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.notifications_active_rounded,
        title: 'Alertas',
        subtitle: _s.name,
        onClose: () => Navigator.pop(context),
        progress: _busy ? 0 : null,
        actions: [
          if (_on) IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: 'Atualizar', onPressed: _loadRecent),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: SwitchListTile(
            title: const Text('Avisar no celular'),
            subtitle: Text(_on ? 'Ativo · confere a cada ~15 min' : 'Desligado',
                style: TextStyle(fontSize: 12, color: _on ? CleiColors.ok : CleiColors.muted)),
            value: _on,
            onChanged: _busy ? null : (v) => v ? _enable() : _disable(),
          ),
        ),
        const SizedBox(height: 16),
        Text('QUANDO AVISAR', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CleiColors.muted)),
        const SizedBox(height: 6),
        _slider('Disco acima de', _s.alertDisk, (v) => _s.alertDisk = v),
        _slider('RAM acima de', _s.alertMem, (v) => _s.alertMem = v),
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: const Text('Container parou ou reinicia em loop'),
          value: _s.alertContainers,
          onChanged: _busy ? null : (v) => setState(() => _s.alertContainers = v),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('Servidor sem resposta na tailnet também gera aviso (pelo próprio celular).',
              style: TextStyle(fontSize: 12, color: CleiColors.muted)),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.tonalIcon(
            onPressed: _busy
                ? null
                : () => _on
                    ? _do(() => ServerAlerts.install(_s), 'Limites salvos no servidor')
                    : _do(() => AppSettings.instance.save(), 'Salvo'),
            icon: const Icon(Icons.save_rounded),
            label: Text(_on ? 'Salvar no servidor' : 'Salvar'),
          ),
          if (_on)
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _do(() => ServerAlerts.test(_s), 'Teste enviado'),
              icon: const Icon(Icons.send_rounded),
              label: const Text('Enviar teste'),
            ),
          if (_on)
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _do(() => ServerAlerts.runNow(_s), 'Verificação feita'),
              icon: const Icon(Icons.fact_check_rounded),
              label: const Text('Verificar agora'),
            ),
        ]),
        if (_on) ...[
          const SizedBox(height: 24),
          Text('ÚLTIMAS 48 HORAS', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CleiColors.muted)),
          const SizedBox(height: 6),
          if (_recentError != null)
            Text(_recentError!, style: TextStyle(color: CleiColors.bad, fontSize: 12))
          else if (_recent == null)
            const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
          else if (_recent!.isEmpty)
            Text('Nenhum aviso', style: TextStyle(color: CleiColors.muted))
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
