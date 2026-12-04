import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../core/settings.dart';
import '../terminal_themes.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';
import 'files/fs.dart';
import '../i18n.dart';

/// Um serviço do systemd.
class SysService {
  final String unit, description, load, active, sub;
  String enabled; // enabled | disabled | static | masked | ...
  SysService(this.unit, this.description, this.load, this.active, this.sub, this.enabled);

  String get name => unit.endsWith('.service') ? unit.substring(0, unit.length - 8) : unit;
  bool get running => active == 'active' && sub == 'running';
  bool get failed => active == 'failed';
  bool get isActive => active == 'active';
}

/// Roda comandos com sudo: tenta sem senha; se pedir, usa a senha guardada
/// na memória (ou a do SSH) e por fim pergunta.
class Sudo {
  static final Map<String, String> _pw = {}; // por servidor, só enquanto o app estiver aberto

  static Future<String> run(BuildContext context, ServerConfig server, String cmd) async {
    final fs = RemoteFs(server);
    try {
      return await fs.exec('sudo -n $cmd');
    } catch (e) {
      if (!'$e'.contains('password is required') && !'$e'.contains('a terminal is required')) rethrow;
    }
    final tried = <String>{};
    var pw = _pw[server.id] ?? (server.sshPassword.isNotEmpty ? server.sshPassword : null);
    for (var i = 0; i < 4; i++) {
      if (pw == null || tried.contains(pw)) {
        if (!context.mounted) throw StateError('cancelado');
        pw = await _ask(context, server, wrong: tried.isNotEmpty);
        if (pw == null) throw StateError('cancelado');
      }
      tried.add(pw);
      try {
        final out = await fs.exec("printf '%s\\n' ${shQ(pw)} | sudo -S -p '' $cmd");
        _pw[server.id] = pw;
        return out;
      } catch (e) {
        final m = '$e';
        if (!m.contains('incorrect password') && !m.contains('Sorry, try again') && !m.contains('no password was provided')) {
          rethrow;
        }
        _pw.remove(server.id);
        pw = null;
      }
    }
    throw StateError(tr('senha do sudo incorreta'));
  }

  static Future<String?> _ask(BuildContext context, ServerConfig server, {bool wrong = false}) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('Senha do sudo')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            wrong
                ? tr('Senha incorreta. Tente de novo.')
                : tr('Esta ação precisa de administrador em {0}. A senha fica só na memória até fechar o app.', [server.name]),
            style: TextStyle(fontSize: 13, color: wrong ? CleiColors.bad : CleiColors.muted),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: c,
            obscureText: true,
            autofocus: true,
            decoration: InputDecoration(labelText: tr('Senha de {0}', [server.sshUser])),
            onSubmitted: (v) => Navigator.pop(context, v),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(context, c.text), child: const Text('OK')),
        ],
      ),
    );
  }
}

/// Serviços do sistema (systemd): status, iniciar/parar/reiniciar, ativar no boot e logs.
class SystemServicesScreen extends StatefulWidget {
  final ServerConfig server;
  const SystemServicesScreen({super.key, required this.server});
  @override
  State<SystemServicesScreen> createState() => _SystemServicesScreenState();
}

class _SystemServicesScreenState extends State<SystemServicesScreen> {
  late final _fs = RemoteFs(widget.server);
  List<SysService>? _list;
  String? _error;
  String _filter = 'running'; // all | running | failed | stopped
  final _search = TextEditingController();
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final units = jsonDecode(
          await _fs.exec('systemctl list-units --type=service --all --no-pager -o json 2>/dev/null')) as List;
      final files = jsonDecode(
          await _fs.exec('systemctl list-unit-files --type=service --no-pager -o json 2>/dev/null')) as List;
      final state = {for (final f in files) '${f['unit_file']}': '${f['state']}'};
      final list = [
        for (final u in units)
          if (!'${u['unit']}'.contains('@') || '${u['active']}' != 'inactive')
            SysService('${u['unit']}', '${u['description']}', '${u['load']}', '${u['active']}', '${u['sub']}',
                state['${u['unit']}'] ?? ''),
      ];
      // Serviços instalados que nunca rodaram também aparecem (parados).
      final known = list.map((s) => s.unit).toSet();
      for (final e in state.entries) {
        if (!known.contains(e.key) && !e.key.contains('@')) {
          list.add(SysService(e.key, '', 'loaded', 'inactive', 'dead', e.value));
        }
      }
      int rank(SysService s) => s.failed ? 0 : (s.isActive ? 1 : 2);
      list.sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : a.name.compareTo(b.name));
      setState(() {
        _list = list;
        _error = null;
      });
    } catch (e) {
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<SysService> get _visible {
    final q = _search.text.trim().toLowerCase();
    return (_list ?? []).where((s) {
      final ok = switch (_filter) {
        'running' => s.isActive,
        'failed' => s.failed,
        'stopped' => !s.isActive && !s.failed,
        _ => true,
      };
      return ok && (q.isEmpty || s.unit.toLowerCase().contains(q) || s.description.toLowerCase().contains(q));
    }).toList();
  }

  Color _color(SysService s) =>
      s.failed ? CleiColors.bad : (s.running ? CleiColors.ok : (s.isActive ? CleiColors.accent : CleiColors.muted));

  @override
  Widget build(BuildContext context) {
    final list = _list ?? [];
    final failed = list.where((s) => s.failed).length;
    final chips = {
      'running': tr('Ativos ({0})', [list.where((s) => s.isActive).length]),
      'failed': tr('Com falha ({0})', [failed]),
      'stopped': tr('Parados'),
      'all': tr('Todos'),
    };
    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.settings_suggest_rounded,
        title: tr('Serviços do sistema'),
        subtitle: '${widget.server.name} · systemd',
        onClose: () => Navigator.pop(context),
        progress: _loading ? 0 : null,
        actions: [IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: tr('Atualizar'), onPressed: _load)],
        strip: SizedBox(
          height: 42,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            children: [
              for (final e in chips.entries)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(e.value, style: const TextStyle(fontSize: 12)),
                    selected: _filter == e.key,
                    selectedColor: (e.key == 'failed' && failed > 0 ? CleiColors.bad : CleiColors.accent)
                        .withValues(alpha: 0.18),
                    onSelected: (_) => setState(() => _filter = e.key),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
        ),
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: CleiColors.bad)),
              ),
            )
          : _list == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                      child: TextField(
                        controller: _search,
                        decoration: InputDecoration(
                          prefixIcon: Icon(Icons.search_rounded),
                          hintText: tr('Filtrar por nome'),
                          isDense: true,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    for (final s in _visible)
                      ListTile(
                        leading: Icon(Icons.circle, size: 12, color: _color(s)),
                        minLeadingWidth: 12,
                        title: Text(s.name, style: TextStyle(fontWeight: FontWeight.w600, color: CleiColors.text)),
                        subtitle: Text(
                          [s.description, '${s.active}/${s.sub}', if (s.enabled.isNotEmpty) s.enabled]
                              .where((x) => x.isNotEmpty)
                              .join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: CleiColors.muted),
                        ),
                        onTap: () async {
                          await Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => _ServiceDetailScreen(server: widget.server, service: s)));
                          _load();
                        },
                      ),
                    if (_visible.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(32),
                        child: Center(child: Text(tr('Nenhum serviço'), style: TextStyle(color: CleiColors.muted))),
                      ),
                  ]),
                ),
    );
  }
}

class _ServiceDetailScreen extends StatefulWidget {
  final ServerConfig server;
  final SysService service;
  const _ServiceDetailScreen({required this.server, required this.service});
  @override
  State<_ServiceDetailScreen> createState() => _ServiceDetailScreenState();
}

class _ServiceDetailScreenState extends State<_ServiceDetailScreen> {
  late final _fs = RemoteFs(widget.server);
  Map<String, String> _props = {};
  String _logs = '';
  bool _busy = false;
  final _logScroll = ScrollController();

  String get _unit => shQ(widget.service.unit);

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _logScroll.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final out = await _fs.exec('systemctl show $_unit --no-pager -p Description,ActiveState,SubState,'
          'UnitFileState,MainPID,MemoryCurrent,ActiveEnterTimestamp,FragmentPath,ExecMainStatus,NRestarts');
      final props = <String, String>{};
      for (final l in out.split('\n')) {
        final i = l.indexOf('=');
        if (i > 0) props[l.substring(0, i)] = l.substring(i + 1).trim();
      }
      final logs = await _fs.exec('journalctl -u $_unit -n 300 --no-pager -o short-iso 2>&1 || true');
      if (!mounted) return;
      setState(() {
        _props = props;
        _logs = logs;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_logScroll.hasClients) _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
      });
    } catch (e) {
      if (mounted) _snack(friendlyError(e));
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _action(String verb, String label) async {
    if (verb == 'stop' || verb == 'restart' || verb == 'disable') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('$label ${widget.service.name}?'),
          content: widget.service.name == 'ssh' || widget.service.name == 'tailscaled'
              ? Text(tr('Atenção: este serviço é o que mantém o app conectado ao servidor.'),
                  style: TextStyle(color: CleiColors.bad))
              : null,
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancelar'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(label)),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await Sudo.run(context, widget.server, 'systemctl $verb $_unit');
      _snack('$label: ok');
    } catch (e) {
      if ('$e' != 'Bad state: cancelado') _snack(tr('{0} falhou: {1}', [label, friendlyError(e)]));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await Future.delayed(const Duration(milliseconds: 600));
    _refresh();
  }

  String _mem(String v) {
    final n = int.tryParse(v);
    return n == null || n > (1 << 50) ? '—' : fmtSize(n);
  }

  @override
  Widget build(BuildContext context) {
    final p = _props;
    final active = p['ActiveState'] ?? widget.service.active;
    final enabled = p['UnitFileState'] ?? widget.service.enabled;
    final theme = currentTerminalTheme();
    final color = active == 'failed'
        ? CleiColors.bad
        : (active == 'active' ? CleiColors.ok : CleiColors.muted);
    Widget btn(IconData i, String verb, String label, {bool enabled = true}) => Padding(
          padding: const EdgeInsets.only(right: 8, bottom: 8),
          child: OutlinedButton.icon(
            onPressed: _busy || !enabled ? null : () => _action(verb, label),
            icon: Icon(i, size: 18),
            label: Text(label),
          ),
        );
    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.settings_suggest_rounded,
        title: widget.service.name,
        subtitle: p['Description'] ?? widget.service.description,
        onClose: () => Navigator.pop(context),
        progress: _busy ? 0 : null,
        actions: [IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: tr('Atualizar'), onPressed: _refresh)],
      ),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Wrap(spacing: 16, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.circle, size: 12, color: color),
              const SizedBox(width: 6),
              Text('$active / ${p['SubState'] ?? widget.service.sub}',
                  style: TextStyle(fontWeight: FontWeight.w700, color: color)),
            ]),
            if (enabled.isNotEmpty) Text('boot: $enabled', style: TextStyle(color: CleiColors.muted, fontSize: 12)),
            if ((p['MainPID'] ?? '0') != '0') Text('PID ${p['MainPID']}', style: TextStyle(color: CleiColors.muted, fontSize: 12)),
            if (p['MemoryCurrent'] != null)
              Text('RAM ${_mem(p['MemoryCurrent']!)}', style: TextStyle(color: CleiColors.muted, fontSize: 12)),
            if ((p['NRestarts'] ?? '0') != '0')
              Text(tr('{0} reinício(s)', [p['NRestarts']]), style: TextStyle(color: CleiColors.warn, fontSize: 12)),
            if ((p['ActiveEnterTimestamp'] ?? '').isNotEmpty)
              Text(tr('desde {0}', [p['ActiveEnterTimestamp']]), style: TextStyle(color: CleiColors.muted, fontSize: 12)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Wrap(children: [
            btn(Icons.play_arrow_rounded, 'start', tr('Iniciar'), enabled: active != 'active'),
            btn(Icons.stop_rounded, 'stop', tr('Parar'), enabled: active == 'active'),
            btn(Icons.restart_alt_rounded, 'restart', tr('Reiniciar')),
            if (enabled == 'enabled')
              btn(Icons.toggle_on_rounded, 'disable', tr('Tirar do boot'))
            else if (enabled == 'disabled')
              btn(Icons.toggle_off_rounded, 'enable', tr('Ligar no boot')),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(children: [
            Text(tr('LOGS (últimas 300 linhas)'),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CleiColors.muted)),
            const Spacer(),
            IconButton(
              icon: const Icon(Icons.copy_rounded, size: 18),
              tooltip: tr('Copiar logs'),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _logs));
                _snack(tr('Logs copiados'));
              },
            ),
          ]),
        ),
        Expanded(
          child: Container(
            color: theme.background,
            child: Scrollbar(
              controller: _logScroll,
              child: SingleChildScrollView(
                controller: _logScroll,
                padding: const EdgeInsets.all(10),
                child: SelectableText(
                  _logs.isEmpty ? tr('Carregando…') : _logs,
                  style: TextStyle(fontFamily: monoFont, fontSize: 11.5, color: theme.foreground, height: 1.3),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
