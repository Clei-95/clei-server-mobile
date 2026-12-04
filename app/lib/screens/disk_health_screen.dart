import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/core.dart';
import '../core/settings.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';
import 'files/fs.dart';
import 'system_services_screen.dart' show Sudo;
import '../i18n.dart';

/// Um disco lido pelo smartctl -j.
class _Disk {
  final String dev, model, serial, kind, mounts;
  final int capacity;
  final bool? passed;
  final int? temp, hours, cycles, realloc, pending, uncorrectable, crc, life, mediaErrors;
  final String? error;

  _Disk({
    required this.dev,
    this.model = '',
    this.serial = '',
    this.kind = '',
    this.mounts = '',
    this.capacity = 0,
    this.passed,
    this.temp,
    this.hours,
    this.cycles,
    this.realloc,
    this.pending,
    this.uncorrectable,
    this.crc,
    this.life,
    this.mediaErrors,
    this.error,
  });

  factory _Disk.parse(Map m, String dev, String mounts) {
    int? i(Object? v) => (v as num?)?.toInt();
    final attrs = <int, Map>{};
    for (final a in ((m['ata_smart_attributes'] as Map?)?['table'] as List?) ?? const []) {
      attrs[(a['id'] as num).toInt()] = a as Map;
    }
    int? raw(int id) => i((attrs[id]?['raw'] as Map?)?['value']);
    int? norm(int id) => i(attrs[id]?['value']);
    final nvme = m['nvme_smart_health_information_log'] as Map?;
    final rot = i(m['rotation_rate']);
    final isNvme = (m['device'] as Map?)?['type'] == 'nvme' || nvme != null;
    final kind = isNvme ? 'NVMe' : (rot == null ? '' : (rot == 0 ? 'SSD' : 'HD $rot rpm'));
    // Vida útil restante do SSD (atributos variam por fabricante).
    int? life;
    if (nvme != null) {
      final used = i(nvme['percentage_used']);
      if (used != null) life = (100 - used).clamp(0, 100);
    } else if (rot == 0) {
      life = norm(231) ?? norm(169) ?? norm(177) ?? norm(233) ?? norm(202);
      if (life != null && life > 100) life = null;
    }
    final msgs = (((m['smartctl'] as Map?)?['messages'] as List?) ?? const [])
        .where((x) => (x as Map)['severity'] == 'error')
        .map((x) => '${(x as Map)['string']}')
        .toList();
    return _Disk(
      dev: dev,
      mounts: mounts,
      model: '${m['model_name'] ?? m['model_family'] ?? ''}',
      serial: '${m['serial_number'] ?? ''}',
      kind: kind,
      capacity: i((m['user_capacity'] as Map?)?['bytes']) ?? i(m['nvme_total_capacity']) ?? 0,
      passed: (m['smart_status'] as Map?)?['passed'] as bool?,
      temp: i((m['temperature'] as Map?)?['current']),
      hours: i((m['power_on_time'] as Map?)?['hours']) ?? i(nvme?['power_on_hours']),
      cycles: i(m['power_cycle_count']) ?? i(nvme?['power_cycles']),
      realloc: raw(5),
      pending: raw(197),
      uncorrectable: raw(198),
      crc: raw(199),
      life: life,
      mediaErrors: i(nvme?['media_errors']),
      error: (m['smart_status'] == null && msgs.isNotEmpty) ? msgs.join('\n') : null,
    );
  }

  /// 0 = bom, 1 = atenção, 2 = falha, -1 = sem dados.
  int get level {
    if (passed == false) return 2;
    if (passed == null) return -1;
    if ((realloc ?? 0) > 0 || (pending ?? 0) > 0 || (uncorrectable ?? 0) > 0 || (mediaErrors ?? 0) > 0) return 1;
    if ((temp ?? 0) >= 55 || (life != null && life! <= 10)) return 1;
    return 0;
  }
}

/// Saúde dos discos (SMART) via smartctl.
class DiskHealthScreen extends StatefulWidget {
  final ServerConfig server;
  const DiskHealthScreen({super.key, required this.server});
  @override
  State<DiskHealthScreen> createState() => _DiskHealthScreenState();
}

class _DiskHealthScreenState extends State<DiskHealthScreen> {
  List<_Disk>? _disks;
  bool _missing = false, _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  static const _script = r'''
for d in $(smartctl --scan | awk '{print $1}'); do
  echo "#disk $d"
  echo "#mnt $(lsblk -nro MOUNTPOINT "$d" 2>/dev/null | grep -v '^$' | grep -v '^\[SWAP\]' | tr '\n' ' ')"
  smartctl -j -a "$d"
  echo
  echo "#end"
done
true
''';

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final has = await RemoteFs(widget.server).exec('command -v smartctl || test -x /usr/sbin/smartctl && echo /usr/sbin/smartctl; true');
      if (has.trim().isEmpty) {
        setState(() => _missing = true);
        return;
      }
      _missing = false;
      if (!mounted) return;
      final b64 = base64.encode(utf8.encode(_script));
      final out = await Sudo.run(context, widget.server, 'sh -c "\$(echo $b64 | base64 -d)"');
      final disks = <_Disk>[];
      String? dev, mnt;
      final buf = StringBuffer();
      for (final l in const LineSplitter().convert(out)) {
        if (l.startsWith('#disk ')) {
          dev = l.substring(6).trim();
          buf.clear();
        } else if (l.startsWith('#mnt ')) {
          mnt = l.substring(5).trim();
        } else if (l == '#end' && dev != null) {
          try {
            disks.add(_Disk.parse(jsonDecode(buf.toString()) as Map, dev, mnt ?? ''));
          } catch (e) {
            disks.add(_Disk(dev: dev, error: tr('Não foi possível ler: {0}', [e])));
          }
          dev = null;
        } else if (dev != null) {
          buf.writeln(l);
        }
      }
      _disks = disks;
    } catch (e) {
      if (!'$e'.contains('cancelado')) _error = friendlyError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('Instalar smartmontools?')),
        content: Text(tr('O app vai rodar "apt-get install smartmontools" no servidor (pede a senha do sudo). '
            'É a ferramenta padrão do Linux para ler a saúde dos discos.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Instalar'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await Sudo.run(context, widget.server,
          'env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends smartmontools');
      _snack(tr('smartmontools instalado'));
      await _load();
    } catch (e) {
      if (!'$e'.contains('cancelado')) _snack(friendlyError(e));
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _age(int h) {
    final d = h ~/ 24;
    if (d >= 365) return tr('{0} anos', [fmtDecimal(d / 365)]);
    if (d >= 1) return tr('{0} dias', [d]);
    return '$h h';
  }

  Widget _row(String label, String value, {String? hint, Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(color: CleiColors.text)),
              if (hint != null) Text(hint, style: TextStyle(fontSize: 11.5, color: CleiColors.muted)),
            ]),
          ),
          const SizedBox(width: 12),
          Text(value, style: TextStyle(fontWeight: FontWeight.w700, color: color ?? CleiColors.text)),
        ]),
      );

  Color _countColor(int? v) => v == null ? CleiColors.muted : (v > 0 ? CleiColors.warn : CleiColors.ok);

  Widget _card(_Disk d) {
    final (label, color, icon) = switch (d.level) {
      0 => (tr('Saudável'), CleiColors.ok, Icons.check_circle_rounded),
      1 => (tr('Atenção'), CleiColors.warn, Icons.warning_amber_rounded),
      2 => (tr('Falhando'), CleiColors.bad, Icons.error_rounded),
      _ => (tr('Sem dados'), CleiColors.muted, Icons.help_outline_rounded),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(d.kind.startsWith('HD') ? Icons.album_rounded : Icons.memory_rounded, color: CleiColors.accent2),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(d.model.isEmpty ? d.dev : d.model,
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: CleiColors.text)),
                Text(
                  [
                    d.dev,
                    if (d.capacity > 0) fmtSize(d.capacity),
                    if (d.kind.isNotEmpty) d.kind,
                  ].join(' · '),
                  style: TextStyle(fontSize: 12, color: CleiColors.muted),
                ),
                if (d.mounts.isNotEmpty)
                  Text(tr('Montado em {0}', [d.mounts]), style: TextStyle(fontSize: 12, color: CleiColors.muted)),
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 5),
                Text(label, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: color)),
              ]),
            ),
          ]),
          if (d.error != null) ...[
            const SizedBox(height: 10),
            Text(d.error!, style: TextStyle(fontSize: 12, color: CleiColors.bad)),
          ],
          const SizedBox(height: 8),
          const Divider(height: 1),
          const SizedBox(height: 6),
          if (d.passed != null)
            _row(tr('Autoteste do disco'), d.passed! ? tr('Passou') : tr('Falhou'), color: d.passed! ? CleiColors.ok : CleiColors.bad),
          if (d.temp != null)
            _row(tr('Temperatura'), '${d.temp}°C',
                hint: tr('Ideal abaixo de 45°C'),
                color: d.temp! >= 55 ? CleiColors.bad : (d.temp! >= 45 ? CleiColors.warn : CleiColors.ok)),
          if (d.life != null)
            _row(tr('Vida útil restante'), '${d.life}%',
                color: d.life! <= 10 ? CleiColors.bad : (d.life! <= 30 ? CleiColors.warn : CleiColors.ok)),
          if (d.hours != null)
            _row(tr('Tempo ligado'), _age(d.hours!), hint: tr('{0} horas', [d.hours]) + (d.cycles != null ? tr(' · ligado {0} vezes', [d.cycles]) : '')),
          if (d.realloc != null)
            _row(tr('Setores realocados'), '${d.realloc}',
                hint: tr('Partes do disco que falharam e foram trocadas pela reserva'), color: _countColor(d.realloc)),
          if (d.pending != null)
            _row(tr('Setores pendentes'), '${d.pending}', hint: tr('Partes instáveis esperando nova tentativa'), color: _countColor(d.pending)),
          if (d.uncorrectable != null)
            _row(tr('Erros incorrigíveis'), '${d.uncorrectable}', hint: tr('Dados que não puderam ser lidos'), color: _countColor(d.uncorrectable)),
          if (d.mediaErrors != null)
            _row(tr('Erros de mídia'), '${d.mediaErrors}', color: _countColor(d.mediaErrors)),
          if (d.crc != null)
            _row(tr('Erros de comunicação'), '${d.crc}',
                hint: tr('Geralmente cabo SATA ruim ou mal encaixado'), color: d.crc! > 0 ? CleiColors.warn : CleiColors.ok),
          if (d.level == 1 || d.level == 2)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                d.level == 2
                    ? tr('O próprio disco avisa que está falhando. Faça backup do que estiver nele o quanto antes.')
                    : tr('Vale ficar de olho: se os números crescerem, faça backup e planeje a troca.'),
                style: TextStyle(fontSize: 12.5, color: color),
              ),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.monitor_heart_rounded,
        title: tr('Saúde dos discos'),
        subtitle: widget.server.name,
        onClose: () => Navigator.pop(context),
        progress: _busy ? 0 : null,
        actions: [IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: tr('Atualizar'), onPressed: _busy ? null : _load)],
      ),
      body: _missing
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.monitor_heart_outlined, size: 48, color: CleiColors.muted),
                  const SizedBox(height: 14),
                  Text(tr('Para ler a saúde dos discos, o servidor precisa do smartmontools.'),
                      textAlign: TextAlign.center, style: TextStyle(color: CleiColors.text)),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: _busy ? null : _install,
                    icon: const Icon(Icons.download_rounded),
                    label: Text(tr('Instalar smartmontools')),
                  ),
                ]),
              ),
            )
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: CleiColors.bad)),
                      const SizedBox(height: 12),
                      FilledButton.tonal(onPressed: _load, child: Text(tr('Tentar de novo'))),
                    ]),
                  ),
                )
              : _disks == null
                  ? Center(
                      child: _busy
                          ? const CircularProgressIndicator()
                          : FilledButton.tonal(onPressed: _load, child: Text(tr('Ler os discos (sudo)'))),
                    )
                  : ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
                      for (final d in _disks!) _card(d),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
                        child: Text(tr('Dados do SMART, lidos com smartctl (precisa de sudo).'),
                            style: TextStyle(fontSize: 12, color: CleiColors.muted)),
                      ),
                    ]),
    );
  }
}
