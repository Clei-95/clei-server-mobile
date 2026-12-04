import 'package:flutter/material.dart';

import '../core/core.dart';
import '../core/docker.dart';
import '../core/service_icons.dart';
import '../core/settings.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';
import 'files/fs.dart';
import '../i18n.dart';

class _Found {
  final DockerContainer c;
  final int port;
  final bool https;
  final String? icon; // nome na biblioteca
  bool selected = true;
  _Found(this.c, this.port, this.https, this.icon);

  String get name {
    const generic = {'app', 'web', 'server', 'frontend', 'main', 'api', 'ui'};
    var raw = c.service ?? c.name;
    if (generic.contains(raw.toLowerCase())) {
      // Serviço do compose com nome genérico: o nome da imagem diz mais.
      final img = c.image.split('/').last.split(':').first;
      raw = generic.contains(img.toLowerCase()) ? (c.stack ?? c.name) : img;
    }
    final n = raw.replaceAll(RegExp(r'[-_]+'), ' ').trim();
    return n.isEmpty ? raw : n[0].toUpperCase() + n.substring(1);
  }
}

/// Lista os containers com interface web (pelas portas publicadas) para
/// adicionar como serviço com um toque.
class DiscoverServicesScreen extends StatefulWidget {
  final ServerConfig server;
  final List<WebService> existing;
  const DiscoverServicesScreen({super.key, required this.server, required this.existing});

  @override
  State<DiscoverServicesScreen> createState() => _DiscoverServicesScreenState();
}

class _DiscoverServicesScreenState extends State<DiscoverServicesScreen> {
  List<_Found>? _found;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Set<int> get _usedPorts => {
        for (final w in widget.existing)
          if (Uri.tryParse(w.url)?.hasPort == true) Uri.parse(w.url).port,
      };

  Future<void> _scan() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final lib = IconLibrary.instance;
      await lib.names().catchError((_) => <String>[]);
      final list = (await Docker(widget.server).list()).where((c) => c.running).toList();
      final used = _usedPorts;
      final byPort = <int, DockerContainer>{};
      for (final c in list) {
        for (final p in c.ports) {
          if (p.public != null && p.type == 'tcp' && !used.contains(p.public)) byPort.putIfAbsent(p.public!, () => c);
        }
      }
      final found = <_Found>[];
      if (byPort.isNotEmpty) {
        // Testa cada porta no próprio servidor: https primeiro, depois http.
        final ports = byPort.keys.join(' ');
        final out = await RemoteFs(widget.server).exec('for p in $ports; do ( '
            r'c=$(curl -sk -o /dev/null --connect-timeout 2 -m 4 -w "%{http_code}" https://127.0.0.1:$p/ 2>/dev/null); '
            r'if [ "$c" != 000 ] && [ -n "$c" ]; then echo "$p https $c"; else '
            r'c=$(curl -s -o /dev/null --connect-timeout 2 -m 4 -w "%{http_code}" http://127.0.0.1:$p/ 2>/dev/null); '
            r'[ "$c" != 000 ] && [ -n "$c" ] && echo "$p http $c"; fi ) & done; wait; true');
        for (final line in out.split('\n')) {
          final f = line.trim().split(' ');
          if (f.length < 3) continue;
          final port = int.tryParse(f[0]);
          final c = port == null ? null : byPort[port];
          if (c == null) continue;
          found.add(_Found(c, port!, f[1] == 'https', lib.suggest(c.image) ?? lib.suggest(c.name)));
        }
      }
      found.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      for (final f in found) {
        if (f.icon != null) lib.ensure(f.icon!);
      }
      setState(() => _found = found);
    } catch (e) {
      setState(() => _error = friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final sel = _found!.where((f) => f.selected).toList();
    setState(() => _busy = true);
    final out = <WebService>[];
    for (final f in sel) {
      var icon = 'web';
      if (f.icon != null && await IconLibrary.instance.ensure(f.icon!) != null) icon = 'app:${f.icon}';
      final multi = _found!.where((o) => o.c.id == f.c.id).length > 1;
      out.add(WebService(
        name: multi ? '${f.name} :${f.port}' : f.name,
        url: '${f.https ? 'https' : 'http'}://${widget.server.host}:${f.port}',
        insecure: f.https,
        icon: icon,
      ));
    }
    if (mounted) Navigator.pop(context, out);
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    final n = found?.where((f) => f.selected).length ?? 0;
    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.travel_explore_rounded,
        title: tr('Encontrar serviços'),
        subtitle: widget.server.name,
        onClose: () => Navigator.pop(context),
        progress: _busy ? 0 : null,
        actions: [
          IconButton(icon: const Icon(Icons.refresh_rounded), tooltip: tr('Procurar de novo'), onPressed: _busy ? null : _scan),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: CleiColors.bad)),
              ),
            )
          : found == null
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(tr('Testando as portas dos containers…'), style: TextStyle(color: CleiColors.muted)),
                  ]),
                )
              : found.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(tr('Nenhum container novo com interface web.\nOs que já estão na lista de serviços não aparecem aqui.'),
                            textAlign: TextAlign.center, style: TextStyle(color: CleiColors.muted)),
                      ),
                    )
                  : ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
                      for (final f in found)
                        Card(
                          child: CheckboxListTile(
                            value: f.selected,
                            onChanged: (v) => setState(() => f.selected = v ?? false),
                            secondary: Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                  color: CleiColors.surfaceHigh, borderRadius: BorderRadius.circular(12)),
                              child: Center(
                                child: f.icon == null
                                    ? Icon(Icons.public, color: CleiColors.text)
                                    : ServiceIcon('app:${f.icon}', size: 28),
                              ),
                            ),
                            title: Text(f.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text(
                              '${f.https ? 'https' : 'http'}://${widget.server.host}:${f.port}\n${f.c.image}',
                              style: TextStyle(fontSize: 12, color: CleiColors.muted),
                            ),
                            isThreeLine: true,
                          ),
                        ),
                    ]),
      floatingActionButton: found == null || found.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: _busy || n == 0 ? null : _add,
              icon: const Icon(Icons.add_rounded),
              label: Text(tr('Adicionar {0}', [n])),
            ),
    );
  }
}
