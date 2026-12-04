import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/core.dart';
import '../core/docker.dart';
import '../core/settings.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';
import 'files/explorer_screen.dart';
import 'files/fs.dart';
import 'system_services_screen.dart' show Sudo;
import '../i18n.dart';

class _Mount {
  final String dev, path;
  final int size, used, avail;
  _Mount(this.dev, this.path, this.size, this.used, this.avail);
  double get pct => size == 0 ? 0 : used / size;
}

Color _barColor(double p) => p >= 0.9 ? CleiColors.bad : (p >= 0.8 ? CleiColors.warn : CleiColors.accent);

/// Espaço em disco: partições, limpeza do Docker e o que ocupa cada pasta.
class DiskUsageScreen extends StatefulWidget {
  final ServerConfig server;
  const DiskUsageScreen({super.key, required this.server});
  @override
  State<DiskUsageScreen> createState() => _DiskUsageScreenState();
}

class _DiskUsageScreenState extends State<DiskUsageScreen> {
  List<_Mount>? _mounts;
  DockerDiskUsage? _docker;
  String? _error, _dockerError;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final out = await RemoteFs(widget.server).exec(
          'df -B1 -P -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs -x fuse.snapfuse 2>/dev/null | tail -n +2');
      final seen = <String>{};
      final list = <_Mount>[];
      for (final l in const LineSplitter().convert(out)) {
        final f = l.trim().split(RegExp(r'\s+'));
        if (f.length < 6) continue;
        final path = f.sublist(5).join(' ');
        if (path.startsWith('/boot') || path.startsWith('/snap') || !seen.add(f[0])) continue;
        list.add(_Mount(f[0], path, int.tryParse(f[1]) ?? 0, int.tryParse(f[2]) ?? 0, int.tryParse(f[3]) ?? 0));
      }
      list.sort((a, b) => b.size.compareTo(a.size));
      _mounts = list;
    } catch (e) {
      _error = friendlyError(e);
    }
    if (mounted) setState(() {});
    try {
      _docker = await Docker(widget.server).diskUsage();
      _dockerError = null;
    } catch (e) {
      _dockerError = friendlyError(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _prune(String kind, String label, int bytes, {String? extra}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('Limpar {0}?', [label])),
        content: Text([
          tr('Libera cerca de {0}.', [fmtSize(bytes)]),
          ?extra,
        ].join('\n\n')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancelar'))),
          FilledButton(
            style: kind == 'volumes' ? FilledButton.styleFrom(backgroundColor: CleiColors.bad) : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Limpar')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final freed = await Docker(widget.server).prune(kind);
      _snack(tr('{0} liberados', [fmtSize(freed)]));
    } catch (e) {
      _snack(friendlyError(e));
    }
    await _load();
  }

  Widget _mountCard(_Mount m) => Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                  settings: const RouteSettings(name: _route),
                  builder: (_) => FolderUsageScreen(server: widget.server, path: m.path))),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
            child: Row(children: [
              Icon(Icons.storage_rounded, color: _barColor(m.pct)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Text(m.path,
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: CleiColors.text)),
                    ),
                    Text('${(m.pct * 100).round()}%',
                        style: TextStyle(fontWeight: FontWeight.w700, color: _barColor(m.pct))),
                  ]),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: m.pct,
                    minHeight: 7,
                    borderRadius: BorderRadius.circular(4),
                    color: _barColor(m.pct),
                    backgroundColor: CleiColors.surfaceHigh,
                  ),
                  const SizedBox(height: 6),
                  Text(tr('{0} livres de {1} · {2}', [fmtSize(m.avail), fmtSize(m.size), m.dev]),
                      style: TextStyle(fontSize: 12, color: CleiColors.muted)),
                ]),
              ),
              Icon(Icons.chevron_right_rounded, color: CleiColors.muted),
            ]),
          ),
        ),
      );

  Widget _dockerRow(String kind, String label, String detail, int used, int free, {String? extra}) => ListTile(
        contentPadding: const EdgeInsets.only(left: 16, right: 8),
        title: Text(label, style: TextStyle(fontWeight: FontWeight.w600, color: CleiColors.text)),
        subtitle: Text('${fmtSize(used)} · $detail', style: TextStyle(fontSize: 12, color: CleiColors.muted)),
        trailing: free <= 0
            ? Text(tr('nada a limpar'), style: TextStyle(fontSize: 12, color: CleiColors.muted))
            : FilledButton.tonal(
                onPressed: _busy ? null : () => _prune(kind, label.toLowerCase(), free, extra: extra),
                child: Text(tr('Limpar {0}', [fmtSize(free)])),
              ),
      );

  Widget _dockerCard() {
    final d = _docker;
    if (_dockerError != null) {
      return Card(
        child: ListTile(
          leading: Icon(Icons.view_in_ar_rounded, color: CleiColors.muted),
          title: Text(tr('Docker')),
          subtitle: Text(_dockerError!, style: TextStyle(fontSize: 12, color: CleiColors.muted)),
        ),
      );
    }
    if (d == null) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(children: [
          ListTile(
            leading: Icon(Icons.view_in_ar_rounded, color: CleiColors.warn),
            title: Text(tr('Docker usa {0}', [fmtSize(d.total)]),
                style: TextStyle(fontWeight: FontWeight.w700, color: CleiColors.text)),
            subtitle: Text(d.free > 0 ? tr('Dá para liberar até {0}', [fmtSize(d.free)]) : tr('Nada sobrando'),
                style: TextStyle(fontSize: 12, color: d.free > 0 ? CleiColors.ok : CleiColors.muted)),
          ),
          const Divider(height: 1),
          _dockerRow('images', tr('Imagens'), tr('{0} sem uso', [d.unusedImages]), d.images, d.imagesFree,
              extra: tr('Remove as imagens que nenhum container usa. Elas são baixadas de novo se precisar.')),
          _dockerRow('build', tr('Cache de build'), tr('reconstruído quando precisar'), d.build, d.buildFree),
          _dockerRow('containers', tr('Containers parados'), tr('{0} parado(s)', [d.stoppedContainers]), d.containers,
              d.containersFree,
              extra: tr('Remove os containers parados (não os que estão rodando).')),
          _dockerRow('volumes', tr('Volumes sem uso'), tr('{0} sem container', [d.unusedVolumes]), d.volumes, d.volumesFree,
              extra: tr('ATENÇÃO: apaga os DADOS destes volumes, sem volta:\n{0}{1}', [d.unusedVolumeNames.take(12).join('\n'), d.unusedVolumeNames.length > 12 ? '\n…' : ''])),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.pie_chart_rounded,
        title: tr('Espaço em disco'),
        subtitle: widget.server.name,
        onClose: () => Navigator.pop(context),
        progress: _busy ? 0 : null,
        actions: [IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: tr('Atualizar'), onPressed: _busy ? null : _load)],
      ),
      body: _error != null
          ? Center(child: Text(_error!, style: TextStyle(color: CleiColors.bad)))
          : _mounts == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
                    _title(tr('Partições')),
                    for (final m in _mounts!) _mountCard(m),
                    const SizedBox(height: 16),
                    _title(tr('Docker')),
                    _dockerCard(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
                      child: Text(tr('Toque numa partição para ver o que ocupa mais espaço, pasta por pasta.'),
                          style: TextStyle(fontSize: 12, color: CleiColors.muted)),
                    ),
                  ]),
                ),
    );
  }

  Widget _title(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Text(t.toUpperCase(),
            style: TextStyle(color: CleiColors.muted, fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w600)),
      );
}

const _route = 'folder-usage';

class _Entry {
  final String name;
  final int size;
  final bool dir;
  _Entry(this.name, this.size, this.dir);
}

/// O que ocupa espaço dentro de uma pasta (du), do maior para o menor.
class FolderUsageScreen extends StatefulWidget {
  final ServerConfig server;
  final String path;
  final bool sudo;
  const FolderUsageScreen({super.key, required this.server, required this.path, this.sudo = false});
  @override
  State<FolderUsageScreen> createState() => _FolderUsageScreenState();
}

class _FolderUsageScreenState extends State<FolderUsageScreen> {
  List<_Entry>? _entries;
  int _total = 0, _denied = 0;
  String? _error;
  bool _busy = false;
  late bool _sudo = widget.sudo;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  String get _p => widget.path;
  String _child(String name) => _p == '/' ? '/$name' : '$_p/$name';

  Future<String> _run(String script) async {
    if (!_sudo) return RemoteFs(widget.server).exec(script);
    final b64 = base64.encode(utf8.encode(script));
    return Sudo.run(context, widget.server, 'sh -c "\$(echo $b64 | base64 -d)"');
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final q = shQ(_p);
    final script = 't=\$(mktemp); timeout 300 du -xa -d1 -B1 -- $q 2>"\$t" | sort -nr | head -400; '
        'echo "#denied \$(grep -c . "\$t")"; rm -f "\$t"; echo "#dirs"; '
        'find $q -mindepth 1 -maxdepth 1 -type d -printf "%f\\n" 2>/dev/null; true';
    try {
      final out = await _run(script);
      final lines = const LineSplitter().convert(out);
      final dirs = <String>{};
      final sizes = <(String, int)>[];
      var inDirs = false;
      for (final l in lines) {
        if (l == '#dirs') {
          inDirs = true;
          continue;
        }
        if (inDirs) {
          if (l.isNotEmpty) dirs.add(l);
          continue;
        }
        if (l.startsWith('#denied ')) {
          _denied = int.tryParse(l.substring(8).trim()) ?? 0;
          continue;
        }
        final tab = l.indexOf('\t');
        if (tab < 0) continue;
        final size = int.tryParse(l.substring(0, tab)) ?? 0;
        final path = l.substring(tab + 1);
        if (path == _p || path == '$_p/') {
          _total = size;
          continue;
        }
        sizes.add((path.substring(path.lastIndexOf('/') + 1), size));
      }
      _entries = [for (final (n, sz) in sizes) _Entry(n, sz, dirs.contains(n))];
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

  Future<void> _delete(_Entry e) async {
    final path = _child(e.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('Apagar {0}?', [e.dir ? tr('a pasta') : tr('o arquivo')])),
        content: Text(tr('{0}\n\n{1} serão liberados. Isso não tem volta.', [path, fmtSize(e.size)])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancelar'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: CleiColors.bad),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Apagar')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final cmd = 'rm -rf -- ${shQ(path)}';
      try {
        await _run(cmd);
      } catch (err) {
        if (_sudo || !'$err'.contains('Permission denied') || !mounted) rethrow;
        await Sudo.run(context, widget.server, cmd);
      }
      _snack(tr('Apagado: {0}', [e.name]));
    } catch (err) {
      _snack(friendlyError(err));
    }
    await _load();
  }

  void _menu(_Entry e) => showModalBottomSheet(
        context: context,
        backgroundColor: CleiColors.surface,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              title: Text(e.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(fmtSize(e.size)),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: Text(tr('Abrir no explorador')),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) =>
                            ExplorerScreen(server: widget.server, initialPath: e.dir ? _child(e.name) : _p)));
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline_rounded, color: CleiColors.bad),
              title: Text(tr('Apagar'), style: TextStyle(color: CleiColors.bad)),
              onTap: () {
                Navigator.pop(ctx);
                _delete(e);
              },
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final list = _entries;
    final max = (list == null || list.isEmpty) ? 1 : list.first.size.clamp(1, 1 << 62);
    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.folder_rounded,
        title: _p == '/' ? '/' : _p.substring(_p.lastIndexOf('/') + 1),
        subtitle: '$_p${_total > 0 ? ' · ${fmtSize(_total)}' : ''}',
        onClose: () => Navigator.popUntil(context, (r) => r.settings.name != _route),
        leading: IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: () => Navigator.pop(context)),
        progress: _busy ? 0 : null,
        actions: [IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: tr('Atualizar'), onPressed: _busy ? null : _load)],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: CleiColors.bad))))
          : list == null
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 14),
                    Text(tr('Calculando… pastas grandes podem levar um tempo'), style: TextStyle(color: CleiColors.muted)),
                  ]),
                )
              : ListView(padding: const EdgeInsets.fromLTRB(8, 8, 8, 32), children: [
                  if (_denied > 0 && !_sudo)
                    Card(
                      color: CleiColors.warn.withValues(alpha: 0.12),
                      child: ListTile(
                        leading: Icon(Icons.lock_outline_rounded, color: CleiColors.warn),
                        title: Text(tr('{0} item(ns) sem permissão de leitura', [_denied])),
                        subtitle: Text(tr('Os tamanhos podem estar menores do que o real'), style: TextStyle(fontSize: 12)),
                        trailing: TextButton(
                          onPressed: _busy
                              ? null
                              : () {
                                  setState(() => _sudo = true);
                                  _load();
                                },
                          child: Text(tr('Usar sudo')),
                        ),
                      ),
                    ),
                  if (list.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(tr('Pasta vazia'), textAlign: TextAlign.center, style: TextStyle(color: CleiColors.muted)),
                    ),
                  for (final e in list)
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: e.dir
                          ? () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  settings: const RouteSettings(name: _route),
                                  builder: (_) => FolderUsageScreen(server: widget.server, path: _child(e.name), sudo: _sudo)))
                          : () => _menu(e),
                      onLongPress: () => _menu(e),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        child: Row(children: [
                          Icon(e.dir ? Icons.folder_rounded : Icons.insert_drive_file_outlined,
                              color: e.dir ? CleiColors.accent2 : CleiColors.muted, size: 26),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Expanded(
                                  child: Text(e.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontWeight: FontWeight.w600, color: CleiColors.text)),
                                ),
                                const SizedBox(width: 8),
                                Text(fmtSize(e.size), style: TextStyle(fontSize: 13, color: CleiColors.text)),
                              ]),
                              const SizedBox(height: 5),
                              Row(children: [
                                Expanded(
                                  child: LinearProgressIndicator(
                                    value: e.size / max,
                                    minHeight: 5,
                                    borderRadius: BorderRadius.circular(3),
                                    color: e.dir ? CleiColors.accent2 : CleiColors.muted,
                                    backgroundColor: CleiColors.surfaceHigh,
                                  ),
                                ),
                                SizedBox(
                                  width: 44,
                                  child: Text(_total > 0 ? '${(e.size * 100 / _total).toStringAsFixed(e.size * 100 / _total < 10 ? 1 : 0)}%' : '',
                                      textAlign: TextAlign.end, style: TextStyle(fontSize: 11, color: CleiColors.muted)),
                                ),
                              ]),
                            ]),
                          ),
                          if (e.dir) Icon(Icons.chevron_right_rounded, color: CleiColors.muted),
                        ]),
                      ),
                    ),
                ]),
    );
  }
}
