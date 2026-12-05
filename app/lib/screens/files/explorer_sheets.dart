part of 'explorer_screen.dart';

// Menu lateral, faixa de tarefas, busca, propriedades e visualizador de imagens do explorador.

class _ExplorerDrawer extends StatelessWidget {
  final ExplorerTab current;
  final void Function(Fs, String) onGo, onNewTab;
  const _ExplorerDrawer({required this.current, required this.onGo, required this.onNewTab});

  Widget _section(String title, {Widget? trailing}) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 12, 4),
        child: Row(children: [
          Expanded(
            child: Text(title,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CleiColors.muted, letterSpacing: 0.3)),
          ),
          if (trailing != null) trailing,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings.instance;
    final tasks = FileTasks.instance;
    Widget tile(IconData icon, String title, String? sub, VoidCallback onTap,
            {VoidCallback? onLong, bool on = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: ListTile(
            dense: true,
            selected: on,
            selectedTileColor: CleiColors.accent.withValues(alpha: 0.12),
            selectedColor: CleiColors.accent,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            leading: Icon(icon, size: 22),
            iconColor: CleiColors.muted,
            title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
            subtitle: sub == null
                ? null
                : Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
            onTap: onTap,
            onLongPress: onLong,
          ),
        );
    return Drawer(
      backgroundColor: CleiColors.surface,
      child: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([settings, tasks]),
          builder: (context, _) => ListView(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: Row(children: [
                const HeaderIcon(Icons.folder_rounded),
                const SizedBox(width: 12),
                Text(tr('Arquivos'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: CleiColors.text)),
              ]),
            ),
            _section(tr('FAVORITOS')),
            if (settings.bookmarks.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 4),
                child: Text(tr('Use ⋮ › Favoritar esta pasta. Segure um favorito para remover.'),
                    style: TextStyle(fontSize: 12, color: CleiColors.muted)),
              ),
            for (final b in settings.bookmarks)
              if (Fs.byKey(b['fs'] ?? '') case final fs?)
                tile(Icons.star_rounded, b['name'] ?? '', '${fs.label} · ${b['path']}', () => onGo(fs, b['path']!),
                    onLong: () {
                  settings.bookmarks.remove(b);
                  settings.save();
                }),
            _section(tr('LOCAIS')),
            for (final s in settings.servers) ...[
              tile(Icons.dns_rounded, s.name, '${s.sshUser.isEmpty ? '' : '${s.sshUser}@'}${s.host}',
                  () => RemoteFs(s).home().then((h) => onGo(RemoteFs(s), h)).catchError((_) {}),
                  on: current.fs.key == s.id),
              if (current.fs.key == s.id)
                tile(Icons.account_tree_outlined, tr('Raiz ( / )'), null, () => onGo(RemoteFs(s), '/')),
            ],
            tile(Icons.smartphone_rounded, tr('Celular'), 'armazenamento interno', () => onGo(LocalFs.instance, phoneRoot),
                on: current.fs.isLocal),
            tile(Icons.download_rounded, tr('Downloads do celular'), null,
                () => onGo(LocalFs.instance, '$phoneRoot/Download')),
            _section(
              tr('TAREFAS'),
              trailing: tasks.tasks.any((t) => t.done)
                  ? TextButton(onPressed: tasks.clearFinished, child: Text(tr('Limpar')))
                  : null,
            ),
            if (tasks.tasks.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 4),
                child: Text(tr('Cópias, envios e compactações aparecem aqui e continuam mesmo fora desta tela.'),
                    style: TextStyle(fontSize: 12, color: CleiColors.muted)),
              ),
            for (final t in tasks.tasks)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 16, 6),
                child: Row(children: [
                  Icon(
                    !t.done ? Icons.sync_rounded : (t.error == null ? Icons.check_circle_rounded : Icons.error_rounded),
                    size: 20,
                    color: !t.done ? CleiColors.accent : (t.error == null ? CleiColors.ok : CleiColors.bad),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.title, style: TextStyle(fontSize: 13, color: CleiColors.text)),
                      Text(t.error ?? [t.detail, t.bytesText].where((x) => x.isNotEmpty).join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: t.error != null ? CleiColors.bad : CleiColors.muted)),
                      if (!t.done)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: LinearProgressIndicator(value: t.progress, minHeight: 3),
                        ),
                    ]),
                  ),
                ]),
              ),
            const SizedBox(height: 24),
          ]),
        ),
      ),
    );
  }
}

// =================== tarefas em andamento ===================

/// Faixa com a tarefa em andamento: nome, %, tamanho, velocidade e cancelar.
class _TaskBanner extends StatelessWidget {
  final FileTasks tasks;
  final VoidCallback onOpen;
  const _TaskBanner({required this.tasks, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tasks,
      builder: (context, _) {
        final running = tasks.tasks.where((t) => !t.done).toList();
        return AnimatedSize(
          duration: const Duration(milliseconds: 200),
          child: running.isEmpty
              ? const SizedBox(width: double.infinity)
              : Material(
                  color: CleiColors.accent.withValues(alpha: 0.08),
                  child: InkWell(
                    onTap: onOpen,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
                      child: Row(children: [
                        Icon(Icons.downloading_rounded, color: CleiColors.accent, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(
                                child: Text(
                                  running.first.title + (running.length > 1 ? '  (+${running.length - 1})' : ''),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: CleiColors.text),
                                ),
                              ),
                              Text(running.first.percentText,
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CleiColors.accent)),
                            ]),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(value: running.first.progress, minHeight: 5),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              [running.first.detail, running.first.bytesText].where((x) => x.isNotEmpty).join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: CleiColors.muted),
                            ),
                          ]),
                        ),
                        if (running.first.canCancel)
                          IconButton(
                            icon: Icon(Icons.close_rounded, color: CleiColors.muted),
                            tooltip: tr('Cancelar'),
                            onPressed: () => tasks.cancel(running.first),
                          )
                        else
                          const SizedBox(width: 12),
                      ]),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

// =================== busca ===================

class _SearchSheet extends StatefulWidget {
  final Fs fs;
  final String root, query;
  final void Function(String path, bool dir) onPick;
  const _SearchSheet({required this.fs, required this.root, required this.query, required this.onPick});
  @override
  State<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<_SearchSheet> {
  static const _limit = 300;
  List<(String, bool)>? _results;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    try {
      final fs = widget.fs;
      final out = <(String, bool)>[];
      if (fs is RemoteFs) {
        final pat = '*${widget.query.replaceAll(RegExp(r'[\[\]*?]'), '')}*';
        final r = await fs.exec(
            "find ${shQ(widget.root)} -mindepth 1 -iname ${shQ(pat)} -printf '%y|%p\\n' 2>/dev/null | head -$_limit; true");
        for (final l in r.split('\n')) {
          final i = l.indexOf('|');
          if (i > 0) out.add((l.substring(i + 1), l.substring(0, i) == 'd'));
        }
      } else {
        final q = widget.query.toLowerCase();
        await for (final e in Directory(widget.root).list(recursive: true, followLinks: false).handleError((_) {})) {
          if (baseName(e.path).toLowerCase().contains(q)) {
            out.add((e.path, e is Directory));
            if (out.length >= _limit) break;
          }
        }
      }
      if (mounted) setState(() => _results = out);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _results;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(children: [
              Expanded(
                child: Text(tr('"{0}" em {1}', [widget.query, widget.root]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: CleiColors.text)),
              ),
              if (r != null) Text('${r.length}${r.length >= _limit ? '+' : ''}', style: TextStyle(color: CleiColors.muted)),
            ]),
          ),
          Expanded(
            child: _error != null
                ? Center(child: Text(_error!, style: TextStyle(color: CleiColors.bad)))
                : r == null
                    ? const Center(child: CircularProgressIndicator())
                    : r.isEmpty
                        ? Center(child: Text(tr('Nada encontrado'), style: TextStyle(color: CleiColors.muted)))
                        : ListView.builder(
                            itemCount: r.length,
                            itemBuilder: (_, i) {
                              final (p, dir) = r[i];
                              final f = RemoteFile(name: baseName(p), path: p, dir: dir, modTime: DateTime(0));
                              return ListTile(
                                dense: true,
                                leading: Icon(fileIcon(f), color: fileColor(f)),
                                title: Text(f.name, style: TextStyle(color: CleiColors.text)),
                                subtitle: Text(dirOf(p),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11, color: CleiColors.muted)),
                                onTap: () => widget.onPick(p, dir),
                              );
                            },
                          ),
          ),
        ]),
      ),
    );
  }
}

// =================== propriedades ===================

class _PropertiesSheet extends StatefulWidget {
  final Fs fs;
  final RemoteFile file;
  const _PropertiesSheet({required this.fs, required this.file});
  @override
  State<_PropertiesSheet> createState() => _PropertiesSheetState();
}

class _PropertiesSheetState extends State<_PropertiesSheet> {
  String? _size, _md5, _owner;
  bool _md5Loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final f = widget.file;
    final fs = widget.fs;
    try {
      if (fs is RemoteFs) {
        final o = await fs.exec("stat -c '%U:%G' -- ${shQ(f.path)}");
        _owner = o.trim();
        if (f.dir) {
          final r = await fs.exec("du -sb -- ${shQ(f.path)} 2>/dev/null | cut -f1; find ${shQ(f.path)} 2>/dev/null | wc -l");
          final l = r.trim().split('\n');
          _size = tr('{0} · {1} itens', [fmtSize(int.tryParse(l.first.trim()) ?? 0), (int.tryParse(l.last.trim()) ?? 1) - 1]);
        }
      } else if (f.dir) {
        var total = 0, count = 0;
        await for (final e in Directory(f.path).list(recursive: true, followLinks: false).handleError((_) {})) {
          count++;
          if (e is File) total += await e.length().catchError((_) => 0);
        }
        _size = tr('{0} · {1} itens', [fmtSize(total), count]);
      }
    } catch (_) {}
    if (!f.dir) _size = '${fmtSize(f.size)} (${f.size} bytes)';
    if (mounted) setState(() {});
  }

  Future<void> _calcMd5() async {
    setState(() => _md5Loading = true);
    final f = widget.file;
    final fs = widget.fs;
    try {
      _md5 = fs is RemoteFs
          ? (await fs.exec('md5sum -- ${shQ(f.path)}')).split(' ').first.trim()
          : await CleiCore.instance.md5(f.path);
    } catch (e) {
      _md5 = tr('erro: {0}', [friendlyError(e)]);
    }
    if (mounted) setState(() => _md5Loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.file;
    Widget row(String k, String? v, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 92, child: Text(k, style: TextStyle(color: CleiColors.muted, fontSize: 13))),
            Expanded(
              child: v == null
                  ? Align(alignment: Alignment.centerLeft, child: trailing ?? const Text('…'))
                  : SelectableText(v, style: TextStyle(color: CleiColors.text, fontSize: 13)),
            ),
          ]),
        );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            _FileIcon(fs: widget.fs, file: f, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Text(f.name, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: CleiColors.text)),
            ),
          ]),
          const SizedBox(height: 12),
          row(tr('Local'), '${widget.fs.label} · ${dirOf(f.path)}'),
          row(tr('Tamanho'), _size),
          row(tr('Modificado'), fmtDate(f.modTime)),
          row(tr('Permissões'), f.mode),
          if (widget.fs is RemoteFs) row(tr('Dono'), _owner),
          if (!f.dir)
            row('MD5', _md5,
                trailing: _md5Loading
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : TextButton(onPressed: _calcMd5, child: Text(tr('Calcular')))),
        ]),
      ),
    );
  }
}

// =================== imagens ===================

class _ImageViewer extends StatefulWidget {
  final List<RemoteFile> images;
  final int initial;
  final Future<Uint8List?> Function(RemoteFile) load;
  final void Function(RemoteFile) onShare;
  const _ImageViewer({required this.images, required this.initial, required this.load, required this.onShare});
  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> {
  late final _page = PageController(initialPage: widget.initial);
  late int _index = widget.initial;

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.images[_index];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(f.name, style: const TextStyle(fontSize: 15, color: Colors.white)),
        actions: [IconButton(icon: const Icon(Icons.share_rounded), onPressed: () => widget.onShare(f))],
      ),
      body: PageView.builder(
        controller: _page,
        itemCount: widget.images.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (_, i) => FutureBuilder<Uint8List?>(
          future: widget.load(widget.images[i]),
          builder: (_, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.data == null) {
              return Center(child: Text(tr('Não foi possível carregar'), style: TextStyle(color: Colors.white)));
            }
            return InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(snap.data!, fit: BoxFit.contain)));
          },
        ),
      ),
    );
  }
}
