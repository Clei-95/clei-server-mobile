import 'dart:async';

import 'package:flutter/material.dart';

import '../core/core.dart';
import '../core/server_stats.dart';
import '../core/settings.dart';
import '../screens/files/fs.dart';
import '../theme.dart';
import '../i18n.dart';

/// Cartão com CPU, memória, temperatura, discos, rede e Docker do servidor.
/// Atualiza a cada 5 s enquanto o painel está visível e o app em primeiro plano.
class HardwareCard extends StatefulWidget {
  final ServerConfig server;
  const HardwareCard({super.key, required this.server});
  @override
  State<HardwareCard> createState() => _HardwareCardState();
}

class _HardwareCardState extends State<HardwareCard> {
  static final Map<String, ServerStats> _last = {}; // mostra o último valor ao voltar
  ServerStats? _stats;
  String? _error;
  Timer? _timer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _stats = _last[widget.server.id];
    // Depois do primeiro quadro: _poll consulta a rota, que não existe no initState.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _poll();
    });
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _poll());
  }

  @override
  void didUpdateWidget(HardwareCard old) {
    super.didUpdateWidget(old);
    if (old.server.id != widget.server.id) {
      _stats = _last[widget.server.id];
      _error = null;
      _poll(force: true);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll({bool force = false}) async {
    if (_busy && !force) return;
    final visible = ModalRoute.of(context)?.isCurrent ?? true;
    final foreground = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (!force && (!visible || !foreground) && _stats != null) return;
    _busy = true;
    final id = widget.server.id;
    try {
      final s = await ServerStats.fetch(widget.server);
      _last[id] = s;
      if (mounted && widget.server.id == id) {
        setState(() {
          _stats = s;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && widget.server.id == id) setState(() => _error = friendlyError(e));
    } finally {
      _busy = false;
    }
  }

  Color _level(double r) => r >= 0.9 ? CleiColors.bad : (r >= 0.75 ? CleiColors.warn : CleiColors.accent);

  String _uptime(Duration d) {
    if (d.inDays > 0) return '${d.inDays}d ${d.inHours % 24}h';
    if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}min';
    return '${d.inMinutes}min';
  }

  String _rate(double b) => '${fmtSize(b.round())}/s';

  @override
  Widget build(BuildContext context) {
    final s = _stats;
    if (s == null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(children: [
            if (_error == null)
              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            else
              Icon(Icons.error_outline_rounded, color: CleiColors.bad),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                _error == null ? tr('Lendo o hardware do servidor…') : tr('Não foi possível ler o hardware:\n{0}', [_error]),
                style: TextStyle(color: _error == null ? CleiColors.muted : CleiColors.bad, fontSize: 13),
              ),
            ),
            if (_error != null) TextButton(onPressed: () => _poll(force: true), child: Text(tr('Tentar'))),
          ]),
        ),
      );
    }
    final temp = s.temp;
    final tempRatio = temp == null ? 0.0 : (temp / 100).clamp(0.0, 1.0);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.memory_rounded, size: 18, color: CleiColors.muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                tr('{0} · {1} núcleos', [s.model.isEmpty ? 'CPU' : s.model, s.cores]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: CleiColors.muted),
              ),
            ),
            if (_error != null) Icon(Icons.sync_problem_rounded, size: 16, color: CleiColors.warn),
          ]),
          const SizedBox(height: 14),
          Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
            _Gauge(
              value: s.cpu,
              color: _level(s.cpu),
              label: 'CPU',
              text: '${(s.cpu * 100).round()}%',
              sub: s.load.isEmpty ? null : tr('carga {0}', [fmtDecimal(s.load.first, 2)]),
            ),
            _Gauge(
              value: s.memRatio,
              color: _level(s.memRatio),
              label: tr('Memória'),
              text: '${(s.memRatio * 100).round()}%',
              sub: tr('{0} de {1}', [fmtSize(s.memUsed), fmtSize(s.memTotal)]),
            ),
            _Gauge(
              value: tempRatio,
              color: temp == null ? CleiColors.muted : (temp >= 85 ? CleiColors.bad : (temp >= 70 ? CleiColors.warn : CleiColors.ok)),
              label: tr('Temperatura'),
              text: temp == null ? '—' : '${temp.round()}°',
              sub: 'CPU',
            ),
          ]),
          const SizedBox(height: 16),
          for (final d in s.disks) ...[
            _DiskBar(disk: d, color: _level(d.ratio)),
            const SizedBox(height: 10),
          ],
          const SizedBox(height: 2),
          Wrap(spacing: 8, runSpacing: 8, children: [
            _Chip(Icons.schedule_rounded, tr('Ligado há {0}', [_uptime(s.uptime)])),
            _Chip(Icons.swap_vert_rounded, '↓ ${_rate(s.rxRate)}  ↑ ${_rate(s.txRate)}'),
            if (s.dockerRunning != null)
              _Chip(Icons.view_in_ar_rounded, '${s.dockerRunning}/${s.dockerTotal} containers'),
            if (s.swapTotal > 0) _Chip(Icons.sd_storage_outlined, tr('Swap {0}', [fmtSize(s.swapUsed)])),
          ]),
        ]),
      ),
    );
  }
}

class _Gauge extends StatelessWidget {
  final double value;
  final Color color;
  final String label, text;
  final String? sub;
  const _Gauge({required this.value, required this.color, required this.label, required this.text, this.sub});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 96,
      child: Column(children: [
        SizedBox(
          width: 72,
          height: 72,
          child: Stack(alignment: Alignment.center, children: [
            SizedBox.expand(
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: value),
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeOutCubic,
                builder: (_, v, _) => CircularProgressIndicator(
                  value: v,
                  strokeWidth: 7,
                  strokeCap: StrokeCap.round,
                  color: color,
                  backgroundColor: CleiColors.surfaceHigh,
                ),
              ),
            ),
            Text(text, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: CleiColors.text)),
          ]),
        ),
        const SizedBox(height: 6),
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: CleiColors.text)),
        if (sub != null)
          Text(sub!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: CleiColors.muted)),
      ]),
    );
  }
}

class _DiskBar extends StatelessWidget {
  final DiskUsage disk;
  final Color color;
  const _DiskBar({required this.disk, required this.color});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.storage_rounded, size: 15, color: CleiColors.muted),
        const SizedBox(width: 6),
        Expanded(
          child: Text(disk.mount,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: CleiColors.text)),
        ),
        Text(tr('{0} livres de {1}', [fmtSize(disk.total - disk.used), fmtSize(disk.total)]),
            style: TextStyle(fontSize: 11.5, color: CleiColors.muted)),
      ]),
      const SizedBox(height: 5),
      ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: LinearProgressIndicator(
          value: disk.ratio,
          minHeight: 7,
          color: color,
          backgroundColor: CleiColors.surfaceHigh,
        ),
      ),
    ]);
  }
}

class _Chip extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Chip(this.icon, this.text);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: CleiColors.surfaceHigh, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: CleiColors.muted),
          const SizedBox(width: 5),
          Text(text, style: TextStyle(fontSize: 11.5, color: CleiColors.text)),
        ]),
      );
}
