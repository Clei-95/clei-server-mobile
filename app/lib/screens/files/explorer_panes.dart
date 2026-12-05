part of 'explorer_screen.dart';

// Abas, miniaturas, ícones e o painel de cada pasta do explorador.

class _TabStrip extends StatelessWidget {
  final List<ExplorerTab> tabs;
  final int index;
  final void Function(int) onSelect, onClose;
  final VoidCallback onNew;
  const _TabStrip({required this.tabs, required this.index, required this.onSelect, required this.onClose, required this.onNew});

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Expanded(
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(left: 4),
          itemCount: tabs.length,
          itemBuilder: (_, i) {
            final t = tabs[i];
            final on = i == index;
            final color = on ? CleiColors.accent : CleiColors.muted;
            return InkWell(
              onTap: () => onSelect(i),
              onLongPress: () => onClose(i),
              child: Container(
                padding: EdgeInsets.only(left: 10, right: on ? 2 : 10),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: on ? CleiColors.accent : Colors.transparent, width: 2.5)),
                ),
                child: Row(children: [
                  Icon(t.fs.isLocal ? Icons.smartphone_rounded : Icons.dns_outlined, size: 14, color: color),
                  const SizedBox(width: 5),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 140),
                    child: Text(
                      t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 13, color: on ? CleiColors.accent : CleiColors.text,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w500),
                    ),
                  ),
                  if (on)
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 15),
                      tooltip: tr('Fechar aba'),
                      color: CleiColors.muted,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => onClose(i),
                    ),
                ]),
              ),
            );
          },
        ),
      ),
      IconButton(
        icon: const Icon(Icons.add_rounded, size: 20),
        tooltip: tr('Nova aba'),
        color: CleiColors.text,
        onPressed: onNew,
      ),
    ]);
  }
}

// =================== painel de uma aba ===================

/// Miniaturas (cache por local+caminho+data) e fila de downloads limitada.
class _Thumbs {
  static final Map<String, Uint8List?> cache = {};
  static final Set<String> _loading = {};
  static final List<(Fs, RemoteFile, VoidCallback)> _queue = [];
  static int _active = 0;

  static String key(Fs fs, RemoteFile f) => '${fs.key}:${f.path}:${f.modTime.millisecondsSinceEpoch}';

  static void request(Fs fs, RemoteFile f, VoidCallback done) {
    final k = key(fs, f);
    if (cache.containsKey(k) || _loading.contains(k)) return;
    if (f.size > 12 << 20) {
      cache[k] = null;
      return;
    }
    _loading.add(k);
    _queue.add((fs, f, done));
    _pump();
  }

  static void _pump() {
    while (_active < 3 && _queue.isNotEmpty) {
      final (fs, f, done) = _queue.removeAt(0);
      final k = key(fs, f);
      _active++;
      fs.read(f.path).then<void>((b) => cache[k] = b).catchError((Object _) => cache[k] = null).whenComplete(() {
        _active--;
        _loading.remove(k);
        done();
        _pump();
      });
    }
  }
}

class _FileIcon extends StatefulWidget {
  final Fs fs;
  final RemoteFile file;
  final double size;
  final bool selected;
  const _FileIcon({required this.fs, required this.file, required this.size, this.selected = false});
  @override
  State<_FileIcon> createState() => _FileIconState();
}

class _FileIconState extends State<_FileIcon> {
  @override
  Widget build(BuildContext context) {
    final f = widget.file;
    final s = widget.size;
    Widget child;
    final k = _Thumbs.key(widget.fs, f);
    final bytes = isImage(f.name) && !f.dir ? _Thumbs.cache[k] : null;
    if (isImage(f.name) && !f.dir && !_Thumbs.cache.containsKey(k)) {
      _Thumbs.request(widget.fs, f, () {
        if (mounted) setState(() {});
      });
    }
    if (bytes != null) {
      child = ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.memory(bytes,
            width: s, height: s, fit: BoxFit.cover, cacheWidth: (s * 3).round(), gaplessPlayback: true,
            errorBuilder: (_, _, _) => Icon(fileIcon(f), size: s, color: fileColor(f))),
      );
    } else {
      child = SizedBox(width: s, height: s, child: Icon(fileIcon(f), size: s * 0.92, color: fileColor(f)));
    }
    if (!widget.selected) return child;
    return Stack(children: [
      child,
      Positioned(
        right: 0,
        bottom: 0,
        child: Container(
          decoration: BoxDecoration(color: CleiColors.surface, shape: BoxShape.circle),
          child: Icon(Icons.check_circle_rounded, size: s * 0.45, color: CleiColors.accent),
        ),
      ),
    ]);
  }
}

class _Pane extends StatefulWidget {
  final ExplorerTab tab;
  final bool grid, hidden;
  final String sort;
  final void Function(RemoteFile, List<RemoteFile>) onTap;
  final void Function(RemoteFile) onMore;
  const _Pane({
    super.key,
    required this.tab,
    required this.grid,
    required this.hidden,
    required this.sort,
    required this.onTap,
    required this.onMore,
  });
  @override
  State<_Pane> createState() => _PaneState();
}

class _PaneState extends State<_Pane> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.tab.ensureStarted();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListenableBuilder(
      listenable: widget.tab,
      builder: (context, _) {
        final t = widget.tab;
        if (t.error != null && t.all.isEmpty) return _errorView(t);
        final files = t.visible(widget.hidden, widget.sort);
        return RefreshIndicator(
          onRefresh: t.refresh,
          child: files.isEmpty
              ? ListView(children: [
                  const SizedBox(height: 90),
                  Icon(Icons.folder_open_rounded, size: 56, color: CleiColors.muted.withValues(alpha: 0.4)),
                  const SizedBox(height: 8),
                  Center(
                    child: Text(t.loading ? tr('Carregando…') : tr('Pasta vazia'), style: TextStyle(color: CleiColors.muted)),
                  ),
                ])
              : widget.grid
                  ? _gridView(t, files)
                  : _listView(t, files),
        );
      },
    );
  }

  Widget _errorView(ExplorerTab t) {
    final perm = t.needsPermission;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(perm ? Icons.lock_open_rounded : Icons.error_outline_rounded,
              size: 48, color: perm ? CleiColors.accent : CleiColors.bad),
          const SizedBox(height: 12),
          Text(
            perm
                ? tr('Para ver os arquivos do celular, permita o acesso a todos os arquivos para o Clei Server.')
                : friendlyError(t.error!),
            textAlign: TextAlign.center,
            style: TextStyle(color: perm ? CleiColors.text : CleiColors.bad),
          ),
          const SizedBox(height: 16),
          if (perm)
            FilledButton.icon(
              onPressed: CleiCore.instance.requestStorage,
              icon: const Icon(Icons.settings_rounded),
              label: Text(tr('Permitir acesso')),
            ),
          TextButton(onPressed: t.start, child: Text(tr('Tentar de novo'))),
        ]),
      ),
    );
  }

  Widget _listView(ExplorerTab t, List<RemoteFile> files) => ListView.separated(
        padding: const EdgeInsets.only(bottom: 96),
        itemCount: files.length,
        separatorBuilder: (_, _) => Divider(height: 1, indent: 66, color: CleiColors.border),
        itemBuilder: (_, i) {
          final f = files[i];
          final sel = t.selected.contains(f.path);
          return Material(
            color: sel ? CleiColors.accent.withValues(alpha: 0.12) : Colors.transparent,
            child: InkWell(
              onTap: () => widget.onTap(f, files),
              onLongPress: () => t.toggle(f),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
                child: Row(children: [
                  _FileIcon(fs: t.fs, file: f, size: 40, selected: sel),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(f.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: CleiColors.text, fontSize: 15, fontWeight: FontWeight.w500)),
                      const SizedBox(height: 2),
                      Text(
                        f.dir ? '${fmtDate(f.modTime)} · ${f.mode}' : '${fmtDate(f.modTime)} · ${fmtSize(f.size)}',
                        style: TextStyle(fontSize: 12, color: CleiColors.muted),
                      ),
                    ]),
                  ),
                  if (!t.selecting)
                    IconButton(
                      icon: Icon(Icons.more_vert_rounded, color: CleiColors.muted, size: 20),
                      onPressed: () => widget.onMore(f),
                    ),
                ]),
              ),
            ),
          );
        },
      );

  Widget _gridView(ExplorerTab t, List<RemoteFile> files) => GridView.builder(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 96),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 118,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: 0.8,
        ),
        itemCount: files.length,
        itemBuilder: (_, i) {
          final f = files[i];
          final sel = t.selected.contains(f.path);
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => widget.onTap(f, files),
            onLongPress: () => t.toggle(f),
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: sel ? CleiColors.accent.withValues(alpha: 0.12) : CleiColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: sel ? CleiColors.accent : CleiColors.border),
              ),
              child: Column(children: [
                Expanded(
                  child: LayoutBuilder(
                      builder: (_, c) => _FileIcon(fs: t.fs, file: f, size: c.biggest.shortestSide, selected: sel)),
                ),
                const SizedBox(height: 4),
                Text(f.name,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: CleiColors.text)),
              ]),
            ),
          );
        },
      );
}

// =================== menu lateral ===================
