import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../core/settings.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';
import 'files/fs.dart';
import 'system_services_screen.dart' show Sudo;
import '../i18n.dart';

class _Log {
  final DateTime time;
  final int priority;
  final String source, message, cursor;
  _Log(this.time, this.priority, this.source, this.message, this.cursor);

  static String _text(Object? v) {
    if (v is String) return v;
    if (v is List) {
      // Mensagem binária: journalctl manda como lista de bytes.
      return utf8.decode(v.whereType<num>().map((e) => e.toInt()).toList(), allowMalformed: true);
    }
    return v == null ? '' : '$v';
  }

  static _Log? parse(String line) {
    try {
      final m = jsonDecode(line) as Map;
      final us = int.tryParse('${m['__REALTIME_TIMESTAMP']}') ?? 0;
      final unit = _text(m['_SYSTEMD_UNIT']);
      final ident = _text(m['SYSLOG_IDENTIFIER']);
      final comm = _text(m['_COMM']);
      var src = ident.isNotEmpty ? ident : (comm.isNotEmpty ? comm : unit);
      if (_text(m['_TRANSPORT']) == 'kernel') src = 'kernel';
      return _Log(DateTime.fromMicrosecondsSinceEpoch(us), int.tryParse('${m['PRIORITY']}') ?? 6, src,
          _text(m['MESSAGE']), _text(m['__CURSOR']));
    } catch (_) {
      return null;
    }
  }
}

/// Logs do sistema (journalctl) com filtros, busca e "ao vivo".
class SystemLogsScreen extends StatefulWidget {
  final ServerConfig server;
  final String? unit; // abre já filtrado (ex.: vindo da tela de serviços)
  const SystemLogsScreen({super.key, required this.server, this.unit});
  @override
  State<SystemLogsScreen> createState() => _SystemLogsScreenState();
}

class _SystemLogsScreenState extends State<SystemLogsScreen> {
  static const _limit = 400;
  final _search = TextEditingController();
  List<_Log> _logs = [];
  List<String> _units = [];
  String? _error;
  bool _busy = false, _live = false, _sudo = false, _searching = false;
  Timer? _timer;

  // Filtros
  int _prio = 4; // 3 = erros, 4 = avisos, 7 = tudo
  String _since = '24h'; // 1h | 24h | boot | 7d
  late String? _unit = widget.unit; // null = todas; 'kernel' = só kernel

  @override
  void initState() {
    super.initState();
    if (widget.unit != null) _prio = 7;
    _load();
    _loadUnits();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<String> _run(String cmd) {
    if (!_sudo) return RemoteFs(widget.server).exec(cmd);
    return Sudo.run(context, widget.server, cmd);
  }

  String _args({String? after}) {
    final a = <String>['--no-pager', '-o', 'json', '--output-fields=MESSAGE,PRIORITY,SYSLOG_IDENTIFIER,_SYSTEMD_UNIT,_COMM,_TRANSPORT'];
    if (_prio < 7) a.add('-p $_prio');
    if (after != null) {
      a.add('--after-cursor=${shQ(after)}');
    } else {
      a.add('-r -n $_limit');
      switch (_since) {
        case '1h':
          a.add('--since=-1h');
        case '24h':
          a.add('--since=-24h');
        case '7d':
          a.add('--since=-7d');
        default:
          a.add('-b');
      }
    }
    if (_unit == 'kernel') {
      a.add('-k');
    } else if (_unit != null) {
      a.add('-u ${shQ(_unit!)}');
    }
    final q = _search.text.trim();
    if (q.isNotEmpty) a.add('--grep=${shQ(q)} --case-sensitive=false');
    return a.join(' ');
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final out = await _run('journalctl ${_args()} 2>&1; true');
      final logs = <_Log>[];
      String? warn;
      for (final l in const LineSplitter().convert(out)) {
        if (l.startsWith('{')) {
          final e = _Log.parse(l);
          if (e != null) logs.add(e);
        } else if (l.trim().isNotEmpty && !l.startsWith('-- ')) {
          warn ??= l.trim();
        }
      }
      _logs = logs;
      if (logs.isEmpty && warn != null) _error = warn;
      if (warn != null && warn.contains('insufficient permissions') && !_sudo) {
        _error = tr('Seu usuário não pode ler todos os logs. Toque em "Usar sudo".');
      }
    } catch (e) {
      if ('$e'.contains('cancelado')) {
        _sudo = false;
      } else {
        _error = friendlyError(e);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadUnits() async {
    try {
      final out = await RemoteFs(widget.server)
          .exec("systemctl list-units --type=service --all --no-legend --plain 2>/dev/null | awk '{print \$1}'");
      final u = const LineSplitter().convert(out).where((x) => x.endsWith('.service')).toList()..sort();
      if (mounted) setState(() => _units = u);
    } catch (_) {}
  }

  Future<void> _poll() async {
    if (_busy || !mounted) return;
    final after = _logs.isEmpty ? null : _logs.first.cursor;
    if (after == null) return _load();
    try {
      final out = await _run('journalctl ${_args(after: after)} 2>/dev/null; true');
      final fresh = <_Log>[];
      for (final l in const LineSplitter().convert(out)) {
        final e = l.startsWith('{') ? _Log.parse(l) : null;
        if (e != null) fresh.add(e);
      }
      if (fresh.isNotEmpty && mounted) {
        setState(() {
          _logs = [...fresh.reversed, ..._logs];
          if (_logs.length > 1500) _logs = _logs.sublist(0, 1500);
        });
      }
    } catch (_) {}
  }

  void _toggleLive() {
    setState(() => _live = !_live);
    _timer?.cancel();
    if (_live) _timer = Timer.periodic(const Duration(seconds: 3), (_) => _poll());
  }

  void _set(VoidCallback f) {
    setState(f);
    _load();
  }

  Color _color(int p) => p <= 3 ? CleiColors.bad : (p == 4 ? CleiColors.warn : (p == 5 ? CleiColors.accent2 : CleiColors.text));

  String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';
  String _day(DateTime t) {
    final now = DateTime.now();
    final d = DateTime(t.year, t.month, t.day);
    final today = DateTime(now.year, now.month, now.day);
    if (d == today) return tr('Hoje');
    if (d == today.subtract(const Duration(days: 1))) return tr('Ontem');
    return '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')}';
  }

  void _details(_Log e) => showModalBottomSheet(
        context: context,
        backgroundColor: CleiColors.surface,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${e.source} · ${_day(e.time)} ${_hm(e.time)}',
                  style: TextStyle(fontWeight: FontWeight.w700, color: _color(e.priority))),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.5),
                child: SingleChildScrollView(
                  child: SelectableText(e.message,
                      style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: 12.5, color: CleiColors.text)),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, children: [
                OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: e.message));
                    Navigator.pop(ctx);
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: Text(tr('Copiar')),
                ),
                if (e.source.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _search.text = '';
                      final u = _units.firstWhere((x) => x == '${e.source}.service', orElse: () => '');
                      if (u.isNotEmpty) {
                        _set(() => _unit = u);
                      } else {
                        _set(() => _search.text = e.source);
                      }
                    },
                    icon: const Icon(Icons.filter_alt_rounded, size: 18),
                    label: Text(tr('Só {0}', [e.source])),
                  ),
              ]),
            ]),
          ),
        ),
      );

  Widget _chip(String label, bool sel, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ChoiceChip(label: Text(label), selected: sel, onSelected: (_) => onTap(), visualDensity: VisualDensity.compact),
      );

  Future<void> _pickUnit() async {
    final v = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: CleiColors.surface,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _UnitPicker(units: _units, current: _unit),
    );
    if (v != null) _set(() => _unit = v == '*' ? null : v);
  }

  @override
  Widget build(BuildContext context) {
    final logs = _logs;
    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.receipt_long_rounded,
        title: tr('Logs do sistema'),
        subtitle: _unit == null ? widget.server.name : (_unit == 'kernel' ? tr('Kernel') : _unit),
        onClose: () => Navigator.pop(context),
        progress: _busy ? 0 : null,
        actions: [
          IconButton(
            icon: Icon(_searching ? Icons.search_off_rounded : Icons.search_rounded),
            tooltip: tr('Buscar'),
            onPressed: () {
              setState(() => _searching = !_searching);
              if (!_searching && _search.text.isNotEmpty) _set(() => _search.clear());
            },
          ),
          IconButton(
            icon: Icon(_live ? Icons.pause_circle_rounded : Icons.play_circle_outline_rounded,
                color: _live ? CleiColors.ok : null),
            tooltip: _live ? tr('Pausar') : tr('Ao vivo'),
            onPressed: _toggleLive,
          ),
        ],
        strip: SizedBox(
          height: 42,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 10), children: [
            _chip(tr('Erros'), _prio == 3, () => _set(() => _prio = 3)),
            _chip(tr('Avisos'), _prio == 4, () => _set(() => _prio = 4)),
            _chip(tr('Tudo'), _prio == 7, () => _set(() => _prio = 7)),
            const SizedBox(width: 8),
            _chip('1 h', _since == '1h', () => _set(() => _since = '1h')),
            _chip('24 h', _since == '24h', () => _set(() => _since = '24h')),
            _chip(tr('7 dias'), _since == '7d', () => _set(() => _since = '7d')),
            _chip(tr('Desde o boot'), _since == 'boot', () => _set(() => _since = 'boot')),
          ]),
        ),
      ),
      body: Column(children: [
        if (_searching)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: TextField(
              controller: _search,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: tr('Texto ou expressão (ex.: error|fail)')),
              onSubmitted: (_) => _load(),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _pickUnit,
                icon: const Icon(Icons.filter_list_rounded, size: 18),
                label: Text(
                  _unit == null ? tr('Todos os serviços') : (_unit == 'kernel' ? tr('Kernel') : _unit!),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilterChip(
              label: const Text('sudo'),
              selected: _sudo,
              onSelected: (v) => _set(() => _sudo = v),
            ),
          ]),
        ),
        Expanded(
          child: _error != null && logs.isEmpty
              ? Center(
                  child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: CleiColors.muted))))
              : logs.isEmpty
                  ? Center(
                      child: _busy
                          ? const CircularProgressIndicator()
                          : Text(tr('Nada nesse período'), style: TextStyle(color: CleiColors.muted)))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        padding: const EdgeInsets.only(bottom: 24),
                        itemCount: logs.length,
                        itemBuilder: (_, i) {
                          final e = logs[i];
                          final header = i == 0 || _day(logs[i - 1].time) != _day(e.time);
                          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            if (header)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                                child: Text(_day(e.time).toUpperCase(),
                                    style: TextStyle(
                                        fontSize: 11.5, letterSpacing: 1.1, fontWeight: FontWeight.w700, color: CleiColors.muted)),
                              ),
                            InkWell(
                              onTap: () => _details(e),
                              child: Container(
                                decoration: BoxDecoration(
                                  border: Border(left: BorderSide(color: _color(e.priority).withValues(alpha: e.priority <= 4 ? 1 : 0), width: 3)),
                                ),
                                padding: const EdgeInsets.fromLTRB(11, 6, 12, 6),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Row(children: [
                                    Text(_hm(e.time), style: TextStyle(fontSize: 11.5, color: CleiColors.muted)),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(e.source,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: CleiColors.accent)),
                                    ),
                                  ]),
                                  const SizedBox(height: 2),
                                  Text(e.message,
                                      maxLines: 4,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          fontFamily: 'JetBrainsMono', fontSize: 12, height: 1.3, color: _color(e.priority))),
                                ]),
                              ),
                            ),
                          ]);
                        },
                      ),
                    ),
        ),
      ]),
    );
  }
}

class _UnitPicker extends StatefulWidget {
  final List<String> units;
  final String? current;
  const _UnitPicker({required this.units, required this.current});
  @override
  State<_UnitPicker> createState() => _UnitPickerState();
}

class _UnitPickerState extends State<_UnitPicker> {
  final _q = TextEditingController();
  @override
  Widget build(BuildContext context) {
    final q = _q.text.toLowerCase();
    final list = widget.units.where((u) => u.toLowerCase().contains(q)).toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.75,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            controller: _q,
            decoration: InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: tr('Filtrar serviços')),
            onChanged: (_) => setState(() {}),
          ),
        ),
        Expanded(
          child: ListView(children: [
            if (q.isEmpty) ...[
              ListTile(
                leading: const Icon(Icons.all_inclusive_rounded),
                title: Text(tr('Todos os serviços')),
                selected: widget.current == null,
                onTap: () => Navigator.pop(context, '*'),
              ),
              ListTile(
                leading: const Icon(Icons.memory_rounded),
                title: Text(tr('Kernel')),
                selected: widget.current == 'kernel',
                onTap: () => Navigator.pop(context, 'kernel'),
              ),
              const Divider(height: 1),
            ],
            for (final u in list)
              ListTile(
                dense: true,
                title: Text(u),
                selected: widget.current == u,
                onTap: () => Navigator.pop(context, u),
              ),
          ]),
        ),
      ]),
    );
  }
}
