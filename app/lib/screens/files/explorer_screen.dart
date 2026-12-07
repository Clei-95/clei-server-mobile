import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/core.dart';
import '../../core/settings.dart';
import '../../theme.dart';
import '../../widgets/clei_header.dart';
import '../../core/terminal_sessions.dart';
import '../terminal_screen.dart';
import 'editor_screen.dart';
import 'fs.dart';
import 'tab_model.dart';
import 'tasks.dart';
import '../../widgets/task_banner.dart';
import '../../i18n.dart';

part 'explorer_panes.dart';
part 'explorer_sheets.dart';

/// Itens copiados/recortados (valem entre aberturas da tela e entre abas).
class _Clip {
  static Fs? fs;
  static bool cut = false;
  static List<RemoteFile> items = [];
  static void clear() {
    fs = null;
    items = [];
  }
}

/// Explorador de arquivos com abas (servidores e celular), no estilo do
/// "Explorer" da Speed Software.
class ExplorerScreen extends StatefulWidget {
  final ServerConfig server;
  final String? initialPath; // abre direto nesta pasta (ex.: vindo do terminal)
  const ExplorerScreen({super.key, required this.server, this.initialPath});
  @override
  State<ExplorerScreen> createState() => _ExplorerScreenState();
}

class _ExplorerScreenState extends State<ExplorerScreen> with WidgetsBindingObserver {
  final _settings = AppSettings.instance;
  final _core = CleiCore.instance;
  final _tasks = FileTasks.instance;
  final List<ExplorerTab> _tabs = [];
  late PageController _pages;
  int _index = 0;
  StreamSubscription<FileTask>? _taskSub;
  final _scaffold = GlobalKey<ScaffoldState>();

  ExplorerTab get _tab => _tabs[_index];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    for (final m in _settings.explorerTabs) {
      final fs = Fs.byKey(m['fs'] ?? '');
      // A demonstração não mistura as abas com as dos servidores de verdade.
      if (widget.server.isDemo && fs?.key != widget.server.id) continue;
      if (fs is RemoteFs && fs.server.isDemo && !widget.server.isDemo) continue;
      if (fs != null) _tabs.add(ExplorerTab(fs, m['path'] ?? ''));
    }
    final saved = _settings.explorerIndex;
    if (saved >= 0 && saved < _tabs.length && _tabs[saved].fs.key == widget.server.id) {
      _index = saved;
    } else {
      _index = _tabs.indexWhere((t) => t.fs.key == widget.server.id);
      if (_index < 0) {
        _tabs.add(ExplorerTab(RemoteFs(widget.server), widget.server.lastPath));
        _index = _tabs.length - 1;
      }
    }
    final ip = widget.initialPath;
    if (ip != null && ip.isNotEmpty) {
      if (_tabs[_index].path != ip) {
        _tabs.add(ExplorerTab(RemoteFs(widget.server), ip));
        _index = _tabs.length - 1;
      }
    }
    for (final t in _tabs) {
      t.addListener(_onTabChanged);
    }
    _pages = PageController(initialPage: _index);
    _taskSub = _tasks.finished.listen(_onTaskDone);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _taskSub?.cancel();
    for (final t in _tabs) {
      t.removeListener(_onTabChanged);
      t.dispose();
    }
    _pages.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Volta da tela de permissão do Android: tenta abrir de novo.
    if (state == AppLifecycleState.resumed) {
      for (final t in _tabs) {
        if (t.needsPermission) t.start();
      }
    }
  }

  String _lastSaved = '';
  void _onTabChanged() {
    if (!mounted) return;
    setState(() {});
    _persist();
  }

  void _persist() {
    final json = '${_tabs.map((t) => '${t.fs.key}|${t.path}').join(',')}#$_index';
    if (json == _lastSaved) return;
    _lastSaved = json;
    if (widget.server.isDemo) return;
    _settings.explorerTabs = _tabs.map((t) => t.toJson()).toList();
    _settings.explorerIndex = _index;
    _settings.save();
  }

  void _onTaskDone(FileTask t) {
    for (final tab in _tabs) {
      if (t.touched.contains('${tab.fs.key}|${tab.path}')) tab.refresh();
    }
    if (t.error == null && t.announced) return;
    _snack(t.error == null ? tr('{0}: concluído', [t.title]) : '${t.title}: ${t.error}');
  }

  void _snack(String m, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m), action: action));
  }

  String _key(Fs fs, String dir) => '${fs.key}|$dir';

  // ---------------- abas ----------------

  void _openTab(Fs fs, String path) {
    final t = ExplorerTab(fs, path)..addListener(_onTabChanged);
    setState(() {
      _tabs.add(t);
      _index = _tabs.length - 1;
    });
    _pages.jumpToPage(_index);
    _persist();
  }

  void _terminalHere(ExplorerTab t) {
    final fs = t.fs;
    if (fs is! RemoteFs) return;
    final s = TerminalSessions.instance.open(fs.server, initialCommand: 'cd ${shQ(t.path)}');
    Navigator.push(context, MaterialPageRoute(builder: (_) => TerminalScreen(server: fs.server, session: s)));
  }

  void _closeTab(int i) {
    if (_tabs.length == 1) {
      Navigator.pop(context);
      return;
    }
    final t = _tabs.removeAt(i);
    t.removeListener(_onTabChanged);
    t.dispose();
    setState(() => _index = _index.clamp(0, _tabs.length - 1));
    _pages.jumpToPage(_index);
    _persist();
  }

  /// Vai para [path] em [fs]: na aba atual se for o mesmo local, senão em aba nova.
  void _goto(Fs fs, String path) {
    if (_tab.fs.key == fs.key) {
      _tab.cd(path);
    } else {
      final i = _tabs.indexWhere((t) => t.fs.key == fs.key);
      if (i >= 0) {
        setState(() => _index = i);
        _pages.jumpToPage(i);
        _tabs[i].cd(path);
      } else {
        _openTab(fs, path);
      }
    }
  }

  String _rootOf(ExplorerTab t) => t.fs.isLocal ? phoneRoot : '/';

  void _up() {
    if (_tab.path != _rootOf(_tab) && _tab.path != '/') _tab.cd(dirOf(_tab.path));
  }

  // ---------------- ações ----------------

  Future<String?> _prompt(String title, String initial, {String? hint}) {
    final c = TextEditingController(text: initial);
    c.selection = TextSelection(baseOffset: 0, extentOffset: initial.lastIndexOf('.') > 0 ? initial.lastIndexOf('.') : initial.length);
    return showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: hint)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('OK')),
        ],
      ),
    );
  }

  Future<void> _guard(Future<void> Function() op) async {
    try {
      await op();
    } catch (e) {
      _snack(tr('Erro: {0}', [friendlyError(e)]));
    }
  }

  void _copyOrCut(List<RemoteFile> items, {required bool cut}) {
    _Clip.fs = _tab.fs;
    _Clip.cut = cut;
    _Clip.items = items;
    _tab.clearSelection();
    _snack(cut
        ? tr('{0} item(ns) recortado(s). Abra o destino (pode ser outra aba) e toque em "Colar aqui".', [items.length])
        : tr('{0} item(ns) copiado(s). Abra o destino (pode ser outra aba) e toque em "Colar aqui".', [items.length]));
  }

  void _paste() {
    final src = _Clip.fs;
    if (src == null || _Clip.items.isEmpty) return;
    final items = List.of(_Clip.items);
    final cut = _Clip.cut;
    final dst = _tab.fs;
    final dir = _tab.path;
    final touched = {_key(dst, dir), for (final f in items) _key(src, dirOf(f.path))};
    _tasks.run(
      cut ? tr('Mover {0} item(ns)', [items.length]) : tr('Copiar {0} item(ns)', [items.length]),
      touched,
      (t) => transferItems(t, src, items, dst, dir, move: cut),
    );
    if (cut) _Clip.clear();
    setState(() {});
  }

  Future<void> _delete(List<RemoteFile> items) async {
    final dirs = items.where((f) => f.dir).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(items.length == 1 ? tr('Apagar "{0}"?', [items.first.name]) : tr('Apagar {0} itens?', [items.length])),
        content: Text(tr('{0}Não dá para desfazer.', [dirs > 0 ? tr('Pastas são apagadas com todo o conteúdo. ') : ''])),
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
    if (ok != true) return;
    final fs = _tab.fs;
    _tab.clearSelection();
    _tasks.run(tr('Apagar {0} item(ns)', [items.length]), {_key(fs, _tab.path)}, (t) async {
      var i = 0;
      for (final f in items) {
        t.detail = f.name;
        t.progress = i++ / items.length;
        _tasks.update();
        await fs.delete(f);
      }
    });
  }

  Future<void> _rename(RemoteFile f) async {
    final n = await _prompt(tr('Renomear'), f.name);
    if (n == null || n.isEmpty || n == f.name) return;
    await _guard(() async {
      await _tab.fs.move(f.path, joinPath(dirOf(f.path), n));
      await _tab.refresh();
    });
  }

  Future<void> _mkdir() async {
    final n = await _prompt(tr('Nova pasta'), '', hint: tr('nome da pasta'));
    if (n == null || n.isEmpty) return;
    await _guard(() async {
      await _tab.fs.mkdir(joinPath(_tab.path, n));
      await _tab.refresh();
    });
  }

  Future<void> _newFile() async {
    final n = await _prompt(tr('Novo arquivo de texto'), '', hint: 'ex.: notas.txt');
    if (n == null || n.isEmpty) return;
    final fs = _tab.fs;
    final path = joinPath(_tab.path, n);
    await _guard(() async {
      if (await fs.stat(path) != null) throw Exception(tr('já existe um item com esse nome'));
      await fs.write(path, Uint8List(0));
      await _tab.refresh();
      if (mounted) _edit(fs, path);
    });
  }

  Future<void> _upload() async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty || picked.first.path == null) return;
    final f = picked.first;
    final fs = _tab.fs;
    final dir = _tab.path;
    if (fs is! RemoteFs) return;
    _tasks.run(tr('Enviar {0}', [f.name]), {_key(fs, dir)}, (t) async {
      t.detail = f.name;
      try {
        await fs.use((id) => _core.sftpUpload(id, f.path!, joinPath(dir, f.name), t.transferId));
      } finally {
        File(f.path!).delete().catchError((_) => File(f.path!)); // cópia temporária do seletor
      }
    });
  }

  void _download(List<RemoteFile> items) {
    final fs = _tab.fs;
    if (fs is! RemoteFs) return;
    final files = items.where((f) => !f.dir).toList();
    _tab.clearSelection();
    _tasks.run(tr('Baixar {0} arquivo(s) para Downloads', [files.length]), {}, (t) async {
      for (final f in files) {
        t.detail = f.name;
        final uri = await fs.use((id) => _core.sftpDownloadToDownloads(id, f.path, f.name, t.transferId));
        if (files.length == 1) {
          t.announced = true;
          _snack(tr('Salvo em Downloads/CleiServer/{0}', [f.name]),
              action: SnackBarAction(label: tr('Abrir'), onPressed: () => _core.openFile(uri, f.name)));
        }
      }
    });
  }

  /// Baixa (se for do servidor) para o cache e devolve os caminhos locais.
  Future<List<String>> _localCopies(Fs fs, List<RemoteFile> files, FileTask t) async {
    if (fs.isLocal) return files.map((f) => f.path).toList();
    final out = <String>[];
    for (final f in files) {
      t.detail = f.name;
      final tmp = await _core.cacheFilePath(f.name);
      await (fs as RemoteFs).use((id) => _core.sftpDownload(id, f.path, tmp, t.transferId));
      out.add(tmp);
    }
    return out;
  }

  void _openWith(RemoteFile f) {
    final fs = _tab.fs;
    if (fs.isLocal) {
      _guard(() => _core.openLocal(f.path));
      return;
    }
    _tasks.run(tr('Abrir {0}', [f.name]), {}, (t) async {
      final p = await _localCopies(fs, [f], t);
      await _core.openLocal(p.first);
    });
  }

  void _share(List<RemoteFile> items) {
    final files = items.where((f) => !f.dir).toList();
    if (files.isEmpty) {
      _snack(tr('Pastas não podem ser compartilhadas; compacte antes.'));
      return;
    }
    final fs = _tab.fs;
    _tab.clearSelection();
    if (fs.isLocal) {
      _guard(() => _core.shareFiles(files.map((f) => f.path).toList()));
      return;
    }
    _tasks.run(tr('Preparar {0} arquivo(s) para compartilhar', [files.length]), {}, (t) async {
      await _core.shareFiles(await _localCopies(fs, files, t));
    });
  }

  void _edit(Fs fs, String path) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => EditorScreen(fs: fs, path: path))).then((_) {
        for (final t in _tabs) {
          if (t.fs.key == fs.key && t.path == dirOf(path)) t.refresh();
        }
      });

  bool _needsServer() {
    if (_tab.fs is RemoteFs) return true;
    _snack(tr('Disponível nas abas do servidor (no celular, ainda não).'));
    return false;
  }

  Future<void> _compress(List<RemoteFile> items) async {
    if (!_needsServer()) return;
    final fs = _tab.fs as RemoteFs;
    final dir = _tab.path;
    var format = 'tar.gz';
    final base = items.length == 1 ? items.first.name : (dir == '/' ? tr('arquivos') : baseName(dir));
    final c = TextEditingController(text: base);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(tr('Compactar {0} item(ns)', [items.length])),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: c, autofocus: true, decoration: InputDecoration(suffixText: '.$format')),
            const SizedBox(height: 14),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'tar.gz', label: Text('tar.gz')),
                ButtonSegment(value: 'zip', label: Text('zip')),
              ],
              selected: {format},
              onSelectionChanged: (s) => set(() => format = s.first),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancelar'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Compactar'))),
          ],
        ),
      ),
    );
    if (ok != true || c.text.trim().isEmpty) return;
    final name = '${c.text.trim()}.$format';
    final names = items.map((f) => shQ(f.name)).join(' ');
    final cmd = format == 'zip'
        ? 'cd ${shQ(dir)} && command -v zip >/dev/null || { echo "${tr('zip não está instalado no servidor (use tar.gz)')}"; exit 1; }; zip -rq ${shQ(name)} -- $names'
        : 'cd ${shQ(dir)} && tar -czf ${shQ(name)} -- $names';
    _tab.clearSelection();
    _tasks.run(tr('Compactar {0}', [name]), {_key(fs, dir)}, (t) async {
      t.detail = name;
      await fs.exec(cmd);
    });
  }

  void _extract(RemoteFile f) {
    if (!_needsServer()) return;
    final fs = _tab.fs as RemoteFs;
    final dir = dirOf(f.path);
    final l = f.name.toLowerCase();
    final base = f.name.replaceFirst(RegExp(r'\.(tar\.gz|tar\.xz|tar\.bz2|tar\.zst|tgz|tar|zip|rar|7z)$', caseSensitive: false), '');
    final out = shQ(base);
    final file = shQ(f.name);
    final String cmd;
    if (l.endsWith('.zip')) {
      cmd = 'command -v unzip >/dev/null && unzip -oq $file -d $out || { command -v 7z >/dev/null && 7z x -y -o$out $file >/dev/null; } '
          '|| { echo "${tr('instale unzip no servidor')}"; exit 1; }';
    } else if (l.endsWith('.rar')) {
      cmd = 'mkdir -p $out && { command -v unrar >/dev/null && unrar x -o+ $file $out/ >/dev/null; } '
          '|| { command -v 7z >/dev/null && 7z x -y -o$out $file >/dev/null; } || { echo "${tr('instale unrar ou 7z no servidor')}"; exit 1; }';
    } else if (l.endsWith('.7z')) {
      cmd = 'command -v 7z >/dev/null || { echo "${tr('instale p7zip no servidor')}"; exit 1; }; 7z x -y -o$out $file >/dev/null';
    } else {
      cmd = 'mkdir -p $out && tar -xf $file -C $out';
    }
    _tasks.run(tr('Extrair {0}', [f.name]), {_key(fs, dir)}, (t) async {
      t.detail = '→ $base/';
      await fs.exec('cd ${shQ(dir)} && $cmd');
    });
  }

  void _bookmark() {
    final p = _tab.path;
    if (_settings.bookmarks.any((b) => b['fs'] == _tab.fs.key && b['path'] == p)) {
      _snack(tr('Já está nos favoritos'));
      return;
    }
    _settings.bookmarks.add({'fs': _tab.fs.key, 'path': p, 'name': p == '/' ? '/' : baseName(p)});
    _settings.save();
    _snack(tr('Adicionado aos favoritos (menu lateral)'));
  }

  Future<void> _search() async {
    final q = await _prompt(tr('Buscar em {0}', [_tab.title]), '', hint: tr('parte do nome'));
    if (q == null || q.isEmpty || !mounted) return;
    final fs = _tab.fs;
    final root = _tab.path;
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _SearchSheet(
        fs: fs,
        root: root,
        query: q,
        onPick: (path, dir) {
          Navigator.pop(ctx);
          _goto(fs, dir ? path : dirOf(path));
        },
      ),
    );
  }

  void _properties(RemoteFile f) => showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (_) => _PropertiesSheet(fs: _tab.fs, file: f),
      );

  void _openImage(RemoteFile f, List<RemoteFile> files) {
    final images = files.where((x) => !x.dir && isImage(x.name)).toList();
    final fs = _tab.fs;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _ImageViewer(
          images: images,
          initial: images.indexOf(f),
          load: (x) async => _Thumbs.cache[_Thumbs.key(fs, x)] ??= await fs.read(x.path, max: 64 << 20),
          onShare: (x) => _share([x]),
        ),
      ),
    );
  }

  void _tap(RemoteFile f, List<RemoteFile> files) {
    if (_tab.selecting) {
      _tab.toggle(f);
    } else if (f.dir) {
      _tab.cd(f.path);
    } else if (isImage(f.name)) {
      _openImage(f, files);
    } else if (isText(f.name) && f.size < 4 << 20) {
      _edit(_tab.fs, f.path);
    } else {
      _actions(f);
    }
  }

  Future<void> _actions(RemoteFile f) async {
    final remote = _tab.fs is RemoteFs;
    Widget item(BuildContext ctx, IconData icon, String label, String value, {Color? color}) => ListTile(
          dense: true,
          leading: Icon(icon, color: color ?? CleiColors.muted),
          title: Text(label, style: TextStyle(color: color ?? CleiColors.text, fontSize: 15)),
          onTap: () => Navigator.pop(ctx, value),
        );
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                leading: _FileIcon(fs: _tab.fs, file: f, size: 40),
                title: Text(f.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${f.dir ? 'Pasta' : fmtSize(f.size)} · ${f.mode} · ${fmtDate(f.modTime)}',
                    style: TextStyle(fontSize: 12, color: CleiColors.muted)),
              ),
              const Divider(height: 1),
              if (f.dir) item(ctx, Icons.tab_rounded, tr('Abrir em nova aba'), 'tab'),
              if (f.dir) item(ctx, Icons.star_outline_rounded, tr('Adicionar aos favoritos'), 'bookmark'),
              if (!f.dir) item(ctx, Icons.open_in_new_rounded, tr('Abrir com…'), 'open'),
              if (!f.dir) item(ctx, Icons.edit_note_rounded, tr('Editar como texto'), 'edit'),
              if (isArchive(f.name) && remote) item(ctx, Icons.unarchive_rounded, tr('Extrair aqui'), 'extract'),
              if (!f.dir && remote) item(ctx, Icons.download_rounded, tr('Baixar para Downloads'), 'download'),
              if (!f.dir) item(ctx, Icons.share_rounded, tr('Compartilhar'), 'share'),
              item(ctx, Icons.copy_rounded, tr('Copiar'), 'copy'),
              item(ctx, Icons.content_cut_rounded, tr('Recortar (mover)'), 'cut'),
              item(ctx, Icons.drive_file_rename_outline_rounded, tr('Renomear'), 'rename'),
              if (remote) item(ctx, Icons.folder_zip_outlined, tr('Compactar'), 'compress'),
              item(ctx, Icons.info_outline_rounded, tr('Propriedades'), 'props'),
              item(ctx, Icons.checklist_rounded, tr('Selecionar'), 'select'),
              item(ctx, Icons.delete_outline_rounded, tr('Apagar'), 'delete', color: CleiColors.bad),
            ]),
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'tab':
        _openTab(_tab.fs, f.path);
      case 'bookmark':
        _settings.bookmarks.add({'fs': _tab.fs.key, 'path': f.path, 'name': f.name});
        _settings.save();
        _snack(tr('Adicionado aos favoritos'));
      case 'open':
        _openWith(f);
      case 'edit':
        _edit(_tab.fs, f.path);
      case 'extract':
        _extract(f);
      case 'download':
        _download([f]);
      case 'share':
        _share([f]);
      case 'copy':
        _copyOrCut([f], cut: false);
      case 'cut':
        _copyOrCut([f], cut: true);
      case 'rename':
        _rename(f);
      case 'compress':
        _compress([f]);
      case 'props':
        _properties(f);
      case 'select':
        _tab.toggle(f);
      case 'delete':
        _delete([f]);
    }
  }

  void _newSheet() async {
    final remote = _tab.fs is RemoteFs;
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: Icon(Icons.create_new_folder_rounded, color: CleiColors.accent),
            title: Text(tr('Nova pasta')),
            onTap: () => Navigator.pop(ctx, 'mkdir'),
          ),
          ListTile(
            leading: Icon(Icons.note_add_rounded, color: CleiColors.accent),
            title: Text(tr('Novo arquivo de texto')),
            onTap: () => Navigator.pop(ctx, 'file'),
          ),
          if (remote)
            ListTile(
              leading: Icon(Icons.upload_rounded, color: CleiColors.accent),
              title: Text(tr('Enviar arquivo do celular')),
              subtitle: Text(tr('ou copie da aba Celular e cole aqui')),
              onTap: () => Navigator.pop(ctx, 'upload'),
            ),
        ]),
      ),
    );
    switch (v) {
      case 'mkdir':
        _mkdir();
      case 'file':
        _newFile();
      case 'upload':
        _upload();
    }
  }

  // ---------------- UI ----------------

  PreferredSizeWidget _header() {
    final t = _tab;
    if (t.selecting) {
      final sel = t.selectedFiles;
      final size = sel.where((f) => !f.dir).fold<int>(0, (s, f) => s + f.size);
      return CleiHeader(
        icon: Icons.checklist_rounded,
        title: '${sel.length} selecionado(s)',
        subtitle: sel.any((f) => f.dir) ? tr('{0} + pastas', [fmtSize(size)]) : fmtSize(size),
        background: CleiColors.accent.withValues(alpha: 0.08),
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          color: CleiColors.text,
          tooltip: tr('Cancelar seleção'),
          onPressed: t.clearSelection,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.select_all_rounded),
            tooltip: tr('Selecionar tudo'),
            onPressed: () => t.selectAll(t.visible(_settings.explorerHidden, _settings.explorerSort)),
          ),
        ],
        strip: _strip(),
        stripHeight: 40,
      );
    }
    return CleiHeader(
      icon: t.fs.isLocal ? Icons.smartphone_rounded : Icons.folder_rounded,
      title: t.fs.label,
      subtitle: t.path,
      onTitleTap: () async {
        final p = await _prompt(tr('Ir para pasta'), t.path);
        if (p != null && p.isNotEmpty) t.cd(p);
      },
      leading: IconButton(
        icon: const Icon(Icons.menu_rounded),
        color: CleiColors.text,
        tooltip: tr('Favoritos, locais e tarefas'),
        onPressed: () => _scaffold.currentState?.openDrawer(),
      ),
      progress: t.loading ? 0 : null,
      onClose: () => Navigator.pop(context),
      actions: [
        IconButton(icon: const Icon(Icons.search_rounded), tooltip: tr('Buscar'), onPressed: _search),
        PopupMenuButton<String>(
          onSelected: (v) {
            switch (v) {
              case 'mkdir':
                _mkdir();
              case 'file':
                _newFile();
              case 'home':
                t.fs.home().then(t.cd);
              case 'refresh':
                t.refresh();
              case 'bookmark':
                _bookmark();
              case 'newtab':
                _openTab(t.fs, t.path);
              case 'terminal':
                _terminalHere(t);
              case 'hidden':
                setState(() => _settings.explorerHidden = !_settings.explorerHidden);
                _settings.save();
              case 'grid':
                setState(() => _settings.explorerGrid = !_settings.explorerGrid);
                _settings.save();
              default:
                if (v.startsWith('sort:')) {
                  setState(() => _settings.explorerSort = v.substring(5));
                  _settings.save();
                }
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'mkdir', child: Text(tr('Nova pasta'))),
            PopupMenuItem(value: 'file', child: Text(tr('Novo arquivo'))),
            PopupMenuItem(value: 'newtab', child: Text(tr('Duplicar aba'))),
            if (t.fs is RemoteFs) PopupMenuItem(value: 'terminal', child: Text(tr('Abrir terminal aqui'))),
            PopupMenuItem(value: 'bookmark', child: Text(tr('Favoritar esta pasta'))),
            PopupMenuItem(value: 'home', child: Text(tr('Pasta pessoal'))),
            PopupMenuItem(value: 'refresh', child: Text(tr('Atualizar'))),
            const PopupMenuDivider(),
            CheckedPopupMenuItem(value: 'grid', checked: _settings.explorerGrid, child: Text(tr('Grade'))),
            CheckedPopupMenuItem(
                value: 'hidden', checked: _settings.explorerHidden, child: Text(tr('Mostrar ocultos'))),
            const PopupMenuDivider(),
            CheckedPopupMenuItem(
                value: 'sort:name', checked: _settings.explorerSort == 'name', child: Text(tr('Ordenar por nome'))),
            CheckedPopupMenuItem(
                value: 'sort:date', checked: _settings.explorerSort == 'date', child: Text(tr('Ordenar por data'))),
            CheckedPopupMenuItem(
                value: 'sort:size',
                checked: _settings.explorerSort == 'size',
                child: Text(tr('Ordenar por tamanho'))),
          ],
        ),
      ],
      strip: _strip(),
      stripHeight: 40,
    );
  }

  Widget _strip() => _TabStrip(
        tabs: _tabs,
        index: _index,
        onSelect: (i) {
          setState(() => _index = i);
          _pages.animateToPage(i, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
          _persist();
        },
        onClose: _closeTab,
        onNew: () => _openTab(_tab.fs, _tab.path),
      );

  Widget _infoBar() {
    final t = _tab;
    final files = t.visible(_settings.explorerHidden, _settings.explorerSort);
    final dirs = files.where((f) => f.dir).length;
    final parts = <String>[
      dirs == 1 ? tr('1 pasta') : tr('{0} pastas', [dirs]),
      files.length - dirs == 1 ? tr('1 arquivo') : tr('{0} arquivos', [files.length - dirs]),
      if (t.space.length == 2) tr('{0} livres', [fmtSize(t.space[0])]),
    ];
    final atRoot = t.path == _rootOf(t) || t.path == '/';
    return Container(
      height: 34,
      decoration: BoxDecoration(color: CleiColors.bg, border: Border(bottom: BorderSide(color: CleiColors.border))),
      child: Row(children: [
        IconButton(
          icon: const Icon(Icons.arrow_upward_rounded, size: 19),
          tooltip: tr('Pasta acima'),
          visualDensity: VisualDensity.compact,
          color: CleiColors.text,
          onPressed: atRoot ? null : _up,
        ),
        Expanded(
          child: Text(parts.join(' · '),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: CleiColors.muted)),
        ),
        IconButton(
          icon: Icon(_settings.explorerGrid ? Icons.view_list_rounded : Icons.grid_view_rounded, size: 19),
          tooltip: _settings.explorerGrid ? tr('Lista') : tr('Grade'),
          visualDensity: VisualDensity.compact,
          color: CleiColors.muted,
          onPressed: () {
            setState(() => _settings.explorerGrid = !_settings.explorerGrid);
            _settings.save();
          },
        ),
      ]),
    );
  }

  Widget? _bottomBar() {
    final t = _tab;
    if (t.selecting) {
      final sel = t.selectedFiles;
      final remote = t.fs is RemoteFs;
      Widget b(IconData i, String tip, VoidCallback? on, {Color? color}) => IconButton(
            icon: Icon(i, color: color),
            tooltip: tip,
            color: CleiColors.text,
            onPressed: on,
          );
      return Material(
        color: CleiColors.surface,
        child: SafeArea(
          child: Container(
            height: 56,
            decoration: BoxDecoration(border: Border(top: BorderSide(color: CleiColors.border))),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
              b(Icons.copy_rounded, tr('Copiar'), () => _copyOrCut(sel, cut: false)),
              b(Icons.content_cut_rounded, tr('Recortar'), () => _copyOrCut(sel, cut: true)),
              b(Icons.delete_outline_rounded, tr('Apagar'), () => _delete(sel), color: CleiColors.bad),
              if (remote) b(Icons.folder_zip_outlined, tr('Compactar'), () => _compress(sel)),
              b(Icons.share_rounded, tr('Compartilhar'), () => _share(sel)),
              PopupMenuButton<String>(
                icon: Icon(Icons.more_vert_rounded, color: CleiColors.text),
                onSelected: (v) {
                  switch (v) {
                    case 'rename':
                      _rename(sel.first);
                    case 'props':
                      _properties(sel.first);
                    case 'download':
                      _download(sel);
                    case 'tab':
                      t.clearSelection();
                      _openTab(t.fs, sel.first.path);
                  }
                },
                itemBuilder: (_) => [
                  if (sel.length == 1) PopupMenuItem(value: 'rename', child: Text(tr('Renomear'))),
                  if (sel.length == 1) PopupMenuItem(value: 'props', child: Text(tr('Propriedades'))),
                  if (sel.length == 1 && sel.first.dir)
                    PopupMenuItem(value: 'tab', child: Text(tr('Abrir em nova aba'))),
                  if (remote && sel.any((f) => !f.dir))
                    PopupMenuItem(value: 'download', child: Text(tr('Baixar para Downloads'))),
                ],
              ),
            ]),
          ),
        ),
      );
    }
    if (_Clip.items.isNotEmpty) {
      final from = _Clip.fs?.label ?? '';
      return Material(
        color: CleiColors.surface,
        child: SafeArea(
          child: Container(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: CleiColors.border))),
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(children: [
              Icon(_Clip.cut ? Icons.content_cut_rounded : Icons.copy_rounded, color: CleiColors.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _Clip.cut
                      ? tr('{0} item(ns) de {1} para mover', [_Clip.items.length, from])
                      : tr('{0} item(ns) de {1} para copiar', [_Clip.items.length, from]),
                  style: TextStyle(color: CleiColors.text, fontSize: 13),
                ),
              ),
              TextButton(onPressed: () => setState(_Clip.clear), child: Text(tr('Cancelar'))),
              FilledButton(onPressed: _paste, child: Text(tr('Colar aqui'))),
            ]),
          ),
        ),
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final t = _tab;
    final atRoot = t.path == _rootOf(t) || t.path == '/' || t.error != null;
    return PopScope(
      canPop: !t.selecting && atRoot,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (t.selecting) {
          t.clearSelection();
        } else {
          _up();
        }
      },
      child: Scaffold(
        key: _scaffold,
        appBar: _header(),
        drawer: _ExplorerDrawer(
          current: t,
          onGo: (fs, path) {
            Navigator.pop(context);
            _goto(fs, path);
          },
          onNewTab: (fs, path) {
            Navigator.pop(context);
            _openTab(fs, path);
          },
        ),
        floatingActionButton: t.selecting || t.error != null
            ? null
            : FloatingActionButton(
                onPressed: _newSheet,
                tooltip: tr('Novo'),
                child: const Icon(Icons.add_rounded),
              ),
        bottomNavigationBar: _bottomBar(),
        body: Column(children: [
          TaskBanner(tasks: _tasks, onOpen: () => _scaffold.currentState?.openDrawer()),
          _infoBar(),
          Expanded(
            child: PageView.builder(
              controller: _pages,
              itemCount: _tabs.length,
              onPageChanged: (i) {
                setState(() => _index = i);
                _persist();
              },
              itemBuilder: (_, i) => _Pane(
                key: ObjectKey(_tabs[i]),
                tab: _tabs[i],
                grid: _settings.explorerGrid,
                hidden: _settings.explorerHidden,
                sort: _settings.explorerSort,
                onTap: _tap,
                onMore: _actions,
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

// =================== abas ===================
