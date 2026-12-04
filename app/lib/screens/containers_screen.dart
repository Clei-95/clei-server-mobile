import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../core/service_icons.dart';
import '../core/docker.dart';
import '../core/settings.dart';
import '../core/terminal_sessions.dart';
import '../terminal_themes.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';
import 'files/fs.dart';
import 'terminal_screen.dart';
import '../i18n.dart';

Color stateColor(String state) => switch (state) {
      'running' => CleiColors.ok,
      'paused' || 'restarting' || 'created' => CleiColors.warn,
      _ => CleiColors.bad,
    };

String stateLabel(String state) => switch (state) {
      'running' => tr('rodando'),
      'paused' => tr('pausado'),
      'restarting' => tr('reiniciando'),
      'created' => tr('criado'),
      'exited' => tr('parado'),
      'dead' => tr('morto'),
      _ => state,
    };

String fmtCpu(double c) => '${c.toStringAsFixed(c < 10 ? 1 : 0).dec}%';

/// Abre um terminal dentro do container (docker exec) numa aba nova.
void openContainerShell(BuildContext context, ServerConfig server, String name) {
  final s = TerminalSessions.instance.open(server, initialCommand: containerShellCommand(name), label: '🐳 $name');
  Navigator.push(context, MaterialPageRoute(builder: (_) => TerminalScreen(server: server, session: s)));
}

/// Executa start/stop/restart/pause/unpause mostrando o resultado.
Future<bool> runContainerAction(BuildContext context, Docker docker, DockerContainer c, String action) async {
  if (action == 'stop' || action == 'restart') {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('${action == 'stop' ? 'Parar' : 'Reiniciar'} ${c.name}?'),
        content: Text(action == 'stop' ? tr('O serviço fica fora do ar até você iniciar de novo.') : tr('O serviço fica fora do ar por alguns segundos.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action == 'stop' ? tr('Parar') : tr('Reiniciar'))),
        ],
      ),
    );
    if (ok != true) return false;
  }
  final messenger = ScaffoldMessenger.of(context);
  final verb = {'start': tr('Iniciando'), 'stop': tr('Parando'), 'restart': tr('Reiniciando'), 'pause': tr('Pausando'), 'unpause': tr('Retomando')}[action];
  messenger.showSnackBar(SnackBar(content: Text('$verb ${c.name}…'), duration: const Duration(seconds: 20)));
  try {
    await docker.action(c.id, action);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('${c.name}: pronto')));
    return true;
  } catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('${c.name}: ${friendlyError(e)}')));
    return false;
  }
}

/// Lista de containers do servidor, agrupada por stack (compose).
class ContainersScreen extends StatefulWidget {
  final ServerConfig server;
  const ContainersScreen({super.key, required this.server});
  @override
  State<ContainersScreen> createState() => _ContainersScreenState();
}

class _ContainersScreenState extends State<ContainersScreen> {
  late final Docker _docker = Docker(widget.server);
  List<DockerContainer>? _list;
  Map<String, ContainerStats> _stats = {};
  String? _error;
  bool _loading = false;
  String _filter = 'all'; // all | running | stopped
  final _search = TextEditingController();
  bool _searching = false;
  Timer? _timer;
  bool _statsBusy = false;

  @override
  void initState() {
    super.initState();
    IconLibrary.instance.names().catchError((_) => <String>[]);
    _load();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (ModalRoute.of(context)?.isCurrent ?? false) _load(quiet: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) setState(() => _loading = true);
    try {
      final l = await _docker.list();
      if (!mounted) return;
      setState(() {
        _list = l;
        _error = null;
      });
      _loadStats(l);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    } finally {
      if (mounted && !quiet) setState(() => _loading = false);
    }
  }

  Future<void> _loadStats(List<DockerContainer> l) async {
    if (_statsBusy) return;
    _statsBusy = true;
    try {
      final s = await _docker.stats(l.where((c) => c.running).map((c) => c.id).toList());
      if (mounted) setState(() => _stats = s);
    } catch (_) {
    } finally {
      _statsBusy = false;
    }
  }

  List<DockerContainer> get _visible {
    final q = _search.text.trim().toLowerCase();
    return (_list ?? []).where((c) {
      if (_filter == 'running' && !c.running) return false;
      if (_filter == 'stopped' && c.running) return false;
      if (q.isNotEmpty && !c.name.toLowerCase().contains(q) && !c.image.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
  }

  Future<void> _action(DockerContainer c, String a) async {
    if (await runContainerAction(context, _docker, c, a)) _load(quiet: true);
  }

  Future<void> _stackAction(String stack, List<DockerContainer> items, String a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(a == 'start'
            ? tr('Iniciar a stack {0}?', [stack])
            : a == 'stop'
                ? tr('Parar a stack {0}?', [stack])
                : tr('Reiniciar a stack {0}?', [stack])),
        content: Text(tr('{0} container(s).', [items.length])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Confirmar'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text('$stack: aguarde…'), duration: const Duration(seconds: 60)));
    String? err;
    for (final c in items) {
      if (a == 'start' && c.running) continue;
      if (a == 'stop' && !c.running) continue;
      try {
        await _docker.action(c.id, a);
      } catch (e) {
        err = '${c.name}: ${friendlyError(e)}';
      }
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(err ?? '$stack: pronto')));
    _load(quiet: true);
  }

  @override
  Widget build(BuildContext context) {
    final all = _list ?? [];
    final running = all.where((c) => c.running).length;
    final visible = _visible;
    final groups = <String, List<DockerContainer>>{};
    for (final c in visible) {
      groups.putIfAbsent(c.stack ?? '', () => []).add(c);
    }
    final keys = groups.keys.toList()
      ..sort((a, b) => a.isEmpty ? 1 : (b.isEmpty ? -1 : a.compareTo(b)));
    for (final g in groups.values) {
      g.sort((a, b) => a.name.compareTo(b.name));
    }

    Widget chip(String v, String label) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ChoiceChip(
            label: Text(label, style: const TextStyle(fontSize: 12)),
            selected: _filter == v,
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            selectedColor: CleiColors.accent.withValues(alpha: 0.18),
            onSelected: (_) => setState(() => _filter = v),
          ),
        );

    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.view_in_ar_rounded,
        title: tr('Containers'),
        subtitle: _list == null ? widget.server.name : tr('{0} · {1} de {2} rodando', [widget.server.name, running, all.length]),
        progress: _loading ? 0 : null,
        onClose: () => Navigator.pop(context),
        actions: [
          IconButton(
            icon: Icon(_searching ? Icons.search_off_rounded : Icons.search_rounded),
            tooltip: tr('Buscar'),
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) _search.clear();
            }),
          ),
          IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: tr('Atualizar'), onPressed: _load),
        ],
        strip: _searching
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: TextField(
                  controller: _search,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                    hintText: tr('Nome ou imagem'),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                ),
              )
            : ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                children: [
                  chip('all', tr('Todos ({0})', [all.length])),
                  chip('running', tr('Rodando ({0})', [running])),
                  chip('stopped', tr('Parados ({0})', [all.length - running])),
                ],
              ),
      ),
      body: _list == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.error_outline_rounded, color: CleiColors.bad, size: 44),
                        const SizedBox(height: 10),
                        Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: CleiColors.bad)),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _load, child: Text(tr('Tentar de novo'))),
                      ]),
                    ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 32), children: [
                if (visible.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(40),
                    child: Center(child: Text(tr('Nenhum container'), style: TextStyle(color: CleiColors.muted))),
                  ),
                for (final k in keys) ...[
                  _StackHeader(
                    name: k.isEmpty ? tr('Sem stack') : k,
                    items: groups[k]!,
                    stats: _stats,
                    onAction: k.isEmpty ? null : (a) => _stackAction(k, groups[k]!, a),
                  ),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(children: [
                      for (final (i, c) in groups[k]!.indexed) ...[
                        if (i > 0) Divider(height: 1, indent: 52, color: CleiColors.border),
                        _ContainerRow(
                          c: c,
                          stats: _stats[c.id],
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => ContainerDetailScreen(server: widget.server, container: c)),
                          ).then((_) => _load(quiet: true)),
                          onAction: (a) => _action(c, a),
                          onShell: () => openContainerShell(context, widget.server, c.name),
                        ),
                      ],
                    ]),
                  ),
                  const SizedBox(height: 14),
                ],
              ]),
            ),
    );
  }
}

class _StackHeader extends StatelessWidget {
  final String name;
  final List<DockerContainer> items;
  final Map<String, ContainerStats> stats;
  final void Function(String)? onAction;
  const _StackHeader({required this.name, required this.items, required this.stats, this.onAction});

  @override
  Widget build(BuildContext context) {
    final run = items.where((c) => c.running).length;
    final mem = items.fold<int>(0, (s, c) => s + (stats[c.id]?.mem ?? 0));
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 0, 6),
      child: Row(children: [
        Icon(Icons.layers_rounded, size: 17, color: CleiColors.accent),
        const SizedBox(width: 6),
        Expanded(
          child: Text.rich(TextSpan(children: [
            TextSpan(text: name, style: TextStyle(fontWeight: FontWeight.w700, color: CleiColors.text, fontSize: 14)),
            TextSpan(
                text: '  $run/${items.length}${mem > 0 ? ' · ${fmtSize(mem)}' : ''}',
                style: TextStyle(color: CleiColors.muted, fontSize: 12)),
          ])),
        ),
        if (onAction != null)
          PopupMenuButton<String>(
            icon: Icon(Icons.more_horiz_rounded, color: CleiColors.muted),
            tooltip: tr('Ações da stack'),
            onSelected: onAction,
            itemBuilder: (_) => [
              PopupMenuItem(value: 'start', child: Text(tr('Iniciar todos'))),
              PopupMenuItem(value: 'restart', child: Text(tr('Reiniciar todos'))),
              PopupMenuItem(value: 'stop', child: Text(tr('Parar todos'))),
            ],
          ),
      ]),
    );
  }
}

class _ContainerRow extends StatelessWidget {
  final DockerContainer c;
  final ContainerStats? stats;
  final VoidCallback onTap, onShell;
  final void Function(String) onAction;
  const _ContainerRow({required this.c, required this.stats, required this.onTap, required this.onAction, required this.onShell});

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final ports = c.ports.where((p) => p.public != null).map((p) => '${p.public}').toSet().join(', ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 2, 10),
        child: Row(children: [
          SizedBox(
            width: 38,
            height: 38,
            child: Stack(clipBehavior: Clip.none, children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: CleiColors.surfaceHigh, borderRadius: BorderRadius.circular(10)),
                child: Center(child: ContainerIcon(c.image, name: c.name, size: 24)),
              ),
              Positioned(
                right: -1,
                bottom: -1,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: stateColor(c.state),
                    shape: BoxShape.circle,
                    border: Border.all(color: CleiColors.surface, width: 2),
                  ),
                ),
              ),
            ]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: CleiColors.text)),
              const SizedBox(height: 1),
              Text(c.image,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: CleiColors.muted)),
              const SizedBox(height: 4),
              Wrap(spacing: 10, children: [
                Text(c.running ? c.status : stateLabel(c.state),
                    style: TextStyle(fontSize: 11.5, color: c.running ? CleiColors.muted : stateColor(c.state))),
                if (s != null) ...[
                  _Mini(Icons.speed_rounded, fmtCpu(s.cpu)),
                  _Mini(Icons.memory_rounded, fmtSize(s.mem)),
                ],
                if (ports.isNotEmpty) _Mini(Icons.lan_outlined, ports),
              ]),
            ]),
          ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert_rounded, color: CleiColors.muted),
            onSelected: (v) => v == 'shell' ? onShell() : onAction(v),
            itemBuilder: (_) => [
              if (!c.running && !c.paused) PopupMenuItem(value: 'start', child: Text(tr('Iniciar'))),
              if (c.running) PopupMenuItem(value: 'restart', child: Text(tr('Reiniciar'))),
              if (c.running) PopupMenuItem(value: 'stop', child: Text(tr('Parar'))),
              if (c.running) PopupMenuItem(value: 'pause', child: Text(tr('Pausar'))),
              if (c.paused) PopupMenuItem(value: 'unpause', child: Text(tr('Retomar'))),
              if (c.running) PopupMenuItem(value: 'shell', child: Text(tr('Abrir terminal'))),
            ],
          ),
        ]),
      ),
    );
  }
}

class _Mini extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Mini(this.icon, this.text);
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 12, color: CleiColors.muted),
        const SizedBox(width: 3),
        Text(text, style: TextStyle(fontSize: 11.5, color: CleiColors.muted)),
      ]);
}

// =================== detalhes ===================

class ContainerDetailScreen extends StatefulWidget {
  final ServerConfig server;
  final DockerContainer container;
  const ContainerDetailScreen({super.key, required this.server, required this.container});
  @override
  State<ContainerDetailScreen> createState() => _ContainerDetailScreenState();
}

class _ContainerDetailScreenState extends State<ContainerDetailScreen> with SingleTickerProviderStateMixin {
  late final Docker _docker = Docker(widget.server);
  late final _tabs = TabController(length: 2, vsync: this);
  late DockerContainer _c = widget.container;
  Map<String, dynamic>? _inspect;
  ContainerStats? _stats;
  Timer? _timer;

  // Logs
  final List<String> _lines = [];
  int _since = 0;
  bool _follow = true;
  bool _showTime = false;
  bool _logBusy = false;
  String? _logError;
  final _logScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _refresh();
    _loadLogs(initial: true);
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
      if (_follow) _loadLogs();
      _loadStats();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _tabs.dispose();
    _logScroll.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final i = await _docker.inspect(_c.id);
      final l = await _docker.list();
      if (!mounted) return;
      setState(() {
        _inspect = i;
        _c = l.firstWhere((x) => x.id == _c.id, orElse: () => _c);
      });
      _loadStats();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  Future<void> _loadStats() async {
    if (!_c.running) {
      if (_stats != null) setState(() => _stats = null);
      return;
    }
    try {
      final s = await _docker.stats([_c.id]);
      if (mounted) setState(() => _stats = s[_c.id]);
    } catch (_) {}
  }

  Future<void> _loadLogs({bool initial = false}) async {
    if (_logBusy) return;
    _logBusy = true;
    try {
      final text = await _docker.logs(_c.id, tail: initial ? 500 : 0, since: initial ? 0 : _since);
      var newLines = text.split('\n').where((l) => l.isNotEmpty).toList();
      if (!initial) {
        // "since" tem resolução de segundos: descarta o que já mostramos.
        final last = _lines.isEmpty ? '' : _lines.last;
        final idx = newLines.lastIndexOf(last);
        if (idx >= 0) newLines = newLines.sublist(idx + 1);
      }
      if (newLines.isNotEmpty) {
        final ts = DateTime.tryParse(newLines.last.split(' ').first);
        if (ts != null) _since = ts.millisecondsSinceEpoch ~/ 1000;
      } else if (initial) {
        _since = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      }
      if (!mounted) return;
      final atBottom = !_logScroll.hasClients || _logScroll.position.pixels >= _logScroll.position.maxScrollExtent - 40;
      setState(() {
        _lines.addAll(newLines);
        if (_lines.length > 3000) _lines.removeRange(0, _lines.length - 3000);
        _logError = null;
      });
      if (atBottom && newLines.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_logScroll.hasClients) _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
        });
      }
    } catch (e) {
      if (mounted) setState(() => _logError = friendlyError(e));
    } finally {
      _logBusy = false;
    }
  }

  String _display(String line) {
    final sp = line.indexOf(' ');
    if (sp < 0) return line;
    final ts = DateTime.tryParse(line.substring(0, sp));
    if (ts == null) return line;
    final rest = line.substring(sp + 1);
    if (!_showTime) return rest;
    final l = ts.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(l.hour)}:${two(l.minute)}:${two(l.second)}  $rest';
  }

  Future<void> _act(String a) async {
    if (await runContainerAction(context, _docker, _c, a)) {
      await _refresh();
      _loadLogs();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.view_in_ar_rounded,
        title: c.name,
        subtitle: '${stateLabel(c.state)} · ${c.image}',
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          color: CleiColors.text,
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          if (c.running)
            IconButton(
              icon: const Icon(Icons.terminal_rounded),
              tooltip: tr('Abrir terminal no container'),
              onPressed: () => openContainerShell(context, widget.server, c.name),
            ),
        ],
        strip: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          StripButton(Icons.play_arrow_rounded,
              tooltip: tr('Iniciar'), onPressed: !c.running && !c.paused ? () => _act('start') : null),
          StripButton(Icons.restart_alt_rounded, tooltip: tr('Reiniciar'), onPressed: c.running ? () => _act('restart') : null),
          StripButton(Icons.stop_rounded, tooltip: tr('Parar'), onPressed: c.running ? () => _act('stop') : null),
          StripButton(c.paused ? Icons.play_circle_outline_rounded : Icons.pause_rounded,
              tooltip: c.paused ? tr('Retomar') : tr('Pausar'),
              onPressed: c.running ? () => _act('pause') : (c.paused ? () => _act('unpause') : null)),
          StripButton(Icons.refresh_rounded, tooltip: tr('Atualizar'), onPressed: _refresh),
        ]),
      ),
      body: Column(children: [
        Material(
          color: CleiColors.surface,
          child: TabBar(
            controller: _tabs,
            labelColor: CleiColors.accent,
            unselectedLabelColor: CleiColors.muted,
            indicatorColor: CleiColors.accent,
            tabs: [Tab(text: tr('Logs')), Tab(text: tr('Detalhes'))],
          ),
        ),
        Expanded(
          child: TabBarView(controller: _tabs, children: [_logsView(), _infoView()]),
        ),
      ]),
    );
  }

  Widget _logsView() {
    return Column(children: [
      Container(
        color: CleiColors.bg,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          FilterChip(
            label: Text(tr('Ao vivo'), style: TextStyle(fontSize: 12)),
            selected: _follow,
            visualDensity: VisualDensity.compact,
            onSelected: (v) => setState(() => _follow = v),
          ),
          const SizedBox(width: 6),
          FilterChip(
            label: Text(tr('Hora'), style: TextStyle(fontSize: 12)),
            selected: _showTime,
            visualDensity: VisualDensity.compact,
            onSelected: (v) => setState(() => _showTime = v),
          ),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.copy_all_rounded, size: 20),
            tooltip: tr('Copiar logs'),
            color: CleiColors.muted,
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _lines.map(_display).join('\n')));
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Logs copiados'))));
            },
          ),
          IconButton(
            icon: const Icon(Icons.vertical_align_bottom_rounded, size: 20),
            tooltip: tr('Ir para o fim'),
            color: CleiColors.muted,
            onPressed: () {
              if (_logScroll.hasClients) _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
            },
          ),
        ]),
      ),
      if (_logError != null)
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(_logError!, style: TextStyle(color: CleiColors.bad, fontSize: 12)),
        ),
      Expanded(
        child: Container(
          color: currentTerminalTheme().background,
          child: _lines.isEmpty
              ? Center(child: Text(tr('Sem logs'), style: TextStyle(color: CleiColors.muted)))
              : SelectionArea(
                  child: ListView.builder(
                    controller: _logScroll,
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 24),
                    itemCount: _lines.length,
                    itemBuilder: (_, i) {
                      final t = _display(_lines[i]);
                      final l = t.toLowerCase();
                      final color = l.contains('error') || l.contains('fatal') || l.contains('panic')
                          ? CleiColors.bad
                          : (l.contains('warn') ? CleiColors.warn : currentTerminalTheme().foreground);
                      return Text(t, style: TextStyle(fontFamily: monoFont, fontSize: 11.5, height: 1.35, color: color));
                    },
                  ),
                ),
        ),
      ),
    ]);
  }

  Widget _infoView() {
    final i = _inspect;
    if (i == null) return const Center(child: CircularProgressIndicator());
    final cfg = Map<String, dynamic>.from(i['Config'] ?? {});
    final st = Map<String, dynamic>.from(i['State'] ?? {});
    final host = Map<String, dynamic>.from(i['HostConfig'] ?? {});
    final nets = Map<String, dynamic>.from((i['NetworkSettings'] ?? {})['Networks'] ?? {});
    final mounts = List<Map>.from(i['Mounts'] ?? []);
    final env = List<String>.from(cfg['Env'] ?? []);
    final started = DateTime.tryParse(st['StartedAt'] ?? '');
    final s = _stats;

    Widget section(String title, List<Widget> children) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(fontWeight: FontWeight.w700, color: CleiColors.text)),
                const SizedBox(height: 6),
                ...children,
              ]),
            ),
          ),
        );
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 100, child: Text(k, style: TextStyle(fontSize: 13, color: CleiColors.muted))),
            Expanded(child: SelectableText(v, style: TextStyle(fontSize: 13, color: CleiColors.text))),
          ]),
        );

    return ListView(padding: const EdgeInsets.all(12), children: [
      if (s != null)
        section(tr('Uso agora'), [
          row('CPU', fmtCpu(s.cpu)),
          row(tr('Memória'), '${fmtSize(s.mem)}${s.memLimit > 0 ? ' de ${fmtSize(s.memLimit)}' : ''}'),
          row(tr('Rede'), '↓ ${fmtSize(s.rx)}  ↑ ${fmtSize(s.tx)} (total)'),
        ]),
      section(tr('Geral'), [
        row(tr('Estado'), '${stateLabel(st['Status'] ?? _c.state)}${st['ExitCode'] != null && st['Running'] != true ? ' (código ${st['ExitCode']})' : ''}'),
        if (started != null && st['Running'] == true) row(tr('Iniciado'), fmtDate(started.toLocal())),
        row(tr('Imagem'), cfg['Image'] ?? _c.image),
        row('ID', _c.shortId),
        row(tr('Reinício'), '${host['RestartPolicy']?['Name'] ?? '-'}'),
        if (_c.stack != null) row(tr('Stack'), '${_c.stack} / ${_c.service ?? ''}'),
        if ((i['RestartCount'] ?? 0) > 0) row(tr('Reinícios'), '${i['RestartCount']}'),
      ]),
      if (_c.ports.isNotEmpty) section(tr('Portas'), [for (final p in _c.ports) row(p.public == null ? 'interna' : tr('pública'), '$p')]),
      if (nets.isNotEmpty)
        section(tr('Redes'), [for (final e in nets.entries) row(e.key, '${(e.value as Map)['IPAddress'] ?? ''}'.isEmpty ? '-' : '${(e.value as Map)['IPAddress']}')]),
      if (mounts.isNotEmpty)
        section(tr('Volumes'), [
          for (final m in mounts) row('${m['Destination']}', '${m['Source'] ?? m['Name'] ?? ''}${m['RW'] == false ? ' (somente leitura)' : ''}')
        ]),
      if (env.isNotEmpty)
        section(tr('Variáveis ({0})', [env.length]), [
          for (final e in env)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: SelectableText(_maskEnv(e), style: TextStyle(fontFamily: monoFont, fontSize: 11.5, color: CleiColors.text)),
            ),
        ]),
    ]);
  }

  /// Esconde valores que parecem segredos.
  String _maskEnv(String e) {
    final i = e.indexOf('=');
    if (i < 0) return e;
    final k = e.substring(0, i);
    if (RegExp(r'PASS|SECRET|TOKEN|KEY|PRIVATE|CREDENTIAL', caseSensitive: false).hasMatch(k)) return '$k=••••••';
    return e;
  }
}
