import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:xterm/xterm.dart';
// ignore: implementation_imports
import 'package:xterm/src/ui/render.dart' show RenderTerminal;

import '../core/core.dart';
import '../core/settings.dart';
import '../core/terminal_sessions.dart';
import '../terminal_keys.dart';
import '../terminal_themes.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';
import 'files/explorer_screen.dart';
import 'web_screen.dart';
import '../i18n.dart';

/// Fontes do terminal (família registrada no pubspec, ou 'monospace' do Android).
const terminalFonts = <String, String>{
  'CascadiaMono': 'Cascadia Mono',
  'JetBrainsMono': 'JetBrains Mono',
  'FiraCode': 'Fira Code',
  'Hack': 'Hack',
  'monospace': 'Monoespaçada do sistema',
};

String currentTerminalFont() {
  final f = AppSettings.instance.terminalFont;
  return terminalFonts.containsKey(f) ? f : monoFont;
}

final _urlRe = RegExp(r'''https?://[^\s'"<>`]+''');

/// Terminal SSH com abas. As sessões continuam abertas ao sair da tela;
/// para encerrar, feche a aba.
class TerminalScreen extends StatefulWidget {
  final ServerConfig server;
  final TermSession? session; // abre nesta aba (ex.: terminal de um container)
  const TerminalScreen({super.key, required this.server, this.session});
  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends State<TerminalScreen> {
  final _mgr = TerminalSessions.instance;
  final _settings = AppSettings.instance;
  final _core = CleiCore.instance;
  TermSession? _current;
  final _scroll = ScrollController();
  StreamSubscription<String>? _volSub;
  final Map<TermSession, GlobalKey<TerminalViewState>> _viewKeys = {};

  // Teclado virtual: só abre pelo botão.
  bool _kbOn = false;
  double _lastInset = 0;

  // Pinça: prévia com escala; a fonte só muda ao soltar (evita redesenhar o servidor a cada passo).
  final Map<int, Offset> _pointers = {};
  double? _pinchDist;
  final _pinch = ValueNotifier<double>(1);
  bool _showSize = false;
  Timer? _sizeTimer;

  // Toque simples (para links).
  Offset? _downPos;
  DateTime? _downAt;
  bool _multi = false;

  // Busca no histórico
  bool _searching = false;
  final _query = TextEditingController();
  final List<(int, int)> _matches = []; // (linha, coluna)
  int _matchIdx = -1;
  final List<TerminalHighlight> _highlights = [];

  GlobalKey<TerminalViewState> _keyFor(TermSession s) => _viewKeys[s] ??= GlobalKey<TerminalViewState>();
  RenderTerminal? get _render {
    final s = _current;
    if (s == null) return null;
    try {
      return _viewKeys[s]?.currentState?.renderTerminal;
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _mgr.addListener(_changed);
    final existing = _mgr.forServer(widget.server);
    _current = widget.session ?? (existing.isNotEmpty ? existing.last : _mgr.open(widget.server));
    _volSub = _core.volumeKeys.listen(_onVolume);
    _core.setVolumeKeys(_volumeEnabled);
  }

  bool get _volumeEnabled => _settings.volumeUp != 'none' || _settings.volumeDown != 'none';

  @override
  void dispose() {
    _core.setVolumeKeys(false);
    _volSub?.cancel();
    _clearHighlights();
    _sizeTimer?.cancel();
    _scroll.dispose();
    _query.dispose();
    _pinch.dispose();
    _mgr.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final list = _mgr.forServer(widget.server);
    if (_current != null && !list.contains(_current)) {
      _current = list.isNotEmpty ? list.last : null;
    }
    _viewKeys.removeWhere((k, _) => !list.contains(k));
    setState(() {});
  }

  void _select(TermSession t) {
    _clearHighlights();
    _current?.controller.clearSelection();
    setState(() {
      _current = t;
      _matches.clear();
      _matchIdx = -1;
    });
    if (_kbOn) _afterFrame(() => _viewKeys[t]?.currentState?.requestKeyboard());
  }

  void _afterFrame(VoidCallback f) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) f();
      });

  void _closeTab(TermSession s) {
    _mgr.close(s);
    if (_mgr.forServer(widget.server).isEmpty && mounted) Navigator.pop(context);
  }

  // ---------------- teclado ----------------

  void _toggleKeyboard() {
    final s = _current;
    if (s == null) return;
    HapticFeedback.selectionClick();
    if (_kbOn) {
      _viewKeys[s]?.currentState?.closeKeyboard();
      setState(() => _kbOn = false);
    } else {
      setState(() => _kbOn = true);
      _afterFrame(() => _viewKeys[s]?.currentState?.requestKeyboard());
    }
  }

  void _pressKey(String id) {
    final s = _current;
    final k = termKeyById(id);
    if (s == null || k == null) return;
    if (id == 'ctrl') {
      _mgr.setModifier(s, ctrl: !s.ctrl);
    } else if (id == 'alt') {
      _mgr.setModifier(s, alt: !s.alt);
    } else {
      _mgr.sendText(s, k.seq);
    }
  }

  void _onVolume(String which) {
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final id = which == 'up' ? _settings.volumeUp : _settings.volumeDown;
    if (id == 'none') return;
    HapticFeedback.selectionClick();
    _pressKey(id);
  }

  // ---------------- área de transferência ----------------

  Future<void> _paste() async {
    final s = _current;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    s?.controller.clearSelection();
    if (s != null && data?.text != null && data!.text!.isNotEmpty) {
      _mgr.sendText(s, data.text!);
    }
  }

  void _copy() {
    final s = _current;
    final sel = s?.controller.selection;
    if (s == null || sel == null) {
      _snack(tr('Segure o dedo sobre o texto para selecionar.'));
      return;
    }
    Clipboard.setData(ClipboardData(text: s.terminal.buffer.getText(sel)));
    s.controller.clearSelection();
    _snack(tr('Copiado'));
  }

  void _selectAll() {
    final s = _current;
    if (s == null) return;
    final b = s.terminal.buffer;
    s.controller.setSelection(
      b.createAnchor(0, 0),
      b.createAnchor(s.terminal.viewWidth, b.height - 1),
      mode: SelectionMode.line,
    );
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  // ---------------- fonte / pinça ----------------

  void _flashSize() {
    _sizeTimer?.cancel();
    setState(() => _showSize = true);
    _sizeTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _showSize = false);
    });
  }

  double _dist() {
    final p = _pointers.values.toList();
    return (p[0] - p[1]).distance;
  }

  double get _pinchFont {
    final f = ((_settings.terminalFontSize * _pinch.value) * 2).round() / 2;
    return f.clamp(7.0, 28.0);
  }

  void _pointerDown(PointerDownEvent e) {
    _pointers[e.pointer] = e.position;
    if (_pointers.length == 1) {
      _downPos = e.position;
      _downAt = DateTime.now();
      _multi = false;
    } else {
      _multi = true;
    }
    if (_pointers.length == 2) _pinchDist = _dist();
  }

  void _pointerMove(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.position;
    if (_pointers.length != 2 || _pinchDist == null || _pinchDist! < 20) return;
    _pinch.value = (_dist() / _pinchDist!).clamp(7 / _settings.terminalFontSize, 28 / _settings.terminalFontSize);
  }

  void _pointerUp(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pinchDist != null && _pointers.length < 2) {
      _pinchDist = null;
      final f = _pinchFont;
      _pinch.value = 1;
      if (f != _settings.terminalFontSize) {
        setState(() => _settings.terminalFontSize = f);
        _settings.save();
      }
      _flashSize();
    }
    // Toque rápido sem arrastar: procura link no ponto tocado.
    if (e is PointerUpEvent && _pointers.isEmpty && !_multi && _downPos != null && _downAt != null) {
      final moved = (e.position - _downPos!).distance;
      final ms = DateTime.now().difference(_downAt!).inMilliseconds;
      if (moved < 12 && ms < 350) _tapAt(e.position);
    }
  }

  // ---------------- links ----------------

  void _tapAt(Offset global) {
    final s = _current;
    final r = _render;
    if (s == null || r == null || !r.attached) return;
    final cell = r.getCellOffset(r.globalToLocal(global));
    if (cell.y < 0 || cell.y >= s.terminal.buffer.height) return;
    final text = s.terminal.buffer.lines[cell.y].getText();
    for (final m in _urlRe.allMatches(text)) {
      if (cell.x >= m.start && cell.x <= m.end) {
        _openLink(m.group(0)!.replaceAll(RegExp(r'[.,;:)\]]+$'), ''));
        return;
      }
    }
  }

  Future<void> _openLink(String url) async {
    final u = Uri.tryParse(url);
    if (u == null) return;
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(url, style: TextStyle(fontFamily: monoFont, fontSize: 12, color: CleiColors.text)),
          ),
          ListTile(
            leading: const Icon(Icons.web_rounded),
            title: Text(tr('Abrir no app (pela tailnet)')),
            onTap: () => Navigator.pop(ctx, 'app'),
          ),
          ListTile(
            leading: const Icon(Icons.open_in_browser_rounded),
            title: Text(tr('Abrir no navegador')),
            onTap: () => Navigator.pop(ctx, 'browser'),
          ),
          ListTile(
            leading: const Icon(Icons.copy_rounded),
            title: Text(tr('Copiar link')),
            onTap: () => Navigator.pop(ctx, 'copy'),
          ),
        ]),
      ),
    );
    if (!mounted) return;
    switch (v) {
      case 'app':
        await _core.setVolumeKeys(false);
        if (!mounted) return;
        await Navigator.push(
            context,
            MaterialPageRoute(
                builder: (_) => WebScreen(service: WebService(name: u.host, url: url, insecure: true))));
        _core.setVolumeKeys(_volumeEnabled);
      case 'browser':
        launchUrl(u, mode: LaunchMode.externalApplication);
      case 'copy':
        Clipboard.setData(ClipboardData(text: url));
        _snack(tr('Link copiado'));
    }
  }

  // ---------------- busca no histórico ----------------

  void _clearHighlights() {
    for (final h in _highlights) {
      h.dispose();
    }
    _highlights.clear();
  }

  void _toggleSearch() => setState(() {
        _searching = !_searching;
        if (!_searching) {
          _clearHighlights();
          _matches.clear();
          _query.clear();
        }
      });

  Future<void> _runSearch() async {
    final s = _current;
    _clearHighlights();
    _matches.clear();
    _matchIdx = -1;
    final q = _query.text.toLowerCase();
    if (s == null || q.isEmpty) {
      setState(() {});
      return;
    }
    // Com tmux, o histórico fica no servidor: busca lá.
    if (s.usesTmux && s.terminal.isUsingAltBuffer) {
      try {
        final lines = await _mgr.tmuxHistory(s);
        if (!mounted) return;
        _showHistoryResults(lines.where((l) => l.toLowerCase().contains(q)).toList(), _query.text);
      } catch (e) {
        _snack(friendlyError(e));
      }
      return;
    }
    final buf = s.terminal.buffer;
    for (var y = 0; y < buf.height; y++) {
      final text = buf.lines[y].getText().toLowerCase();
      var i = text.indexOf(q);
      while (i >= 0) {
        _matches.add((y, i));
        if (_highlights.length < 400) {
          _highlights.add(s.controller.highlight(
            p1: buf.createAnchor(i, y),
            p2: buf.createAnchor(i + q.length, y),
            color: CleiColors.warn.withValues(alpha: 0.45),
          ));
        }
        i = text.indexOf(q, i + q.length);
      }
    }
    setState(() => _matchIdx = _matches.isEmpty ? -1 : _matches.length - 1);
    _jumpTo(_matchIdx);
  }

  void _showHistoryResults(List<String> lines, String q) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.6,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                lines.isEmpty ? tr('Nada encontrado para "{0}"', [q]) : tr('{0} linha(s) com "{1}" · toque para copiar', [lines.length, q]),
                style: TextStyle(color: CleiColors.muted, fontSize: 12),
              ),
            ),
            Expanded(
              child: ListView.builder(
                reverse: true, // as mais recentes embaixo, perto do dedo
                itemCount: lines.length,
                itemBuilder: (_, i) {
                  final l = lines[lines.length - 1 - i];
                  return ListTile(
                    dense: true,
                    title: Text(l.trimRight(),
                        style: TextStyle(fontFamily: monoFont, fontSize: 12, color: CleiColors.text)),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: l.trim()));
                      Navigator.pop(ctx);
                      _snack(tr('Linha copiada'));
                    },
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }

  void _step(int d) {
    if (_matches.isEmpty) return;
    setState(() => _matchIdx = (_matchIdx + d) % _matches.length);
    _jumpTo(_matchIdx);
  }

  void _jumpTo(int idx) {
    final r = _render;
    if (idx < 0 || r == null || !_scroll.hasClients) return;
    final (line, _) = _matches[idx];
    final pos = _scroll.position;
    final target = (line * r.lineHeight - pos.viewportDimension / 3).clamp(0.0, pos.maxScrollExtent);
    _scroll.animateTo(target, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  }

  // ---------------- folhas ----------------

  Future<void> _snippets() async {
    final s = _current;
    if (s == null) return;
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _SnippetsSheet(
        server: widget.server,
        onRun: (cmd, enter) async {
          Navigator.pop(ctx);
          final filled = await _fillVariables(cmd);
          if (filled != null) _mgr.sendText(s, enter ? '$filled\r' : filled);
        },
      ),
    );
  }

  /// Pergunta o valor de cada {variável} do snippet.
  Future<String?> _fillVariables(String cmd) async {
    final vars = Snippet(cmd).variables;
    if (vars.isEmpty) return cmd;
    final ctrls = {for (final v in vars) v: TextEditingController()};
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('Preencher')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(cmd, style: TextStyle(fontFamily: monoFont, fontSize: 12, color: CleiColors.muted)),
          const SizedBox(height: 10),
          for (final (i, v) in vars.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                controller: ctrls[v],
                autofocus: i == 0,
                decoration: InputDecoration(labelText: v),
                onSubmitted: i == vars.length - 1 ? (_) => Navigator.pop(context, true) : null,
              ),
            ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Executar'))),
        ],
      ),
    );
    if (ok != true) return null;
    var out = cmd;
    for (final v in vars) {
      out = out.replaceAll('{$v}', ctrls[v]!.text);
    }
    return out;
  }

  Future<void> _pickTheme() => showModalBottomSheet(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => _ThemeSheet(onChanged: () => setState(() {})),
      );

  Future<void> _pickFont() => showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, set) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final e in terminalFonts.entries)
                ListTile(
                  leading: Icon(
                    _settings.terminalFont == e.key ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    color: CleiColors.accent,
                  ),
                  title: Text(tr(e.value)),
                  subtitle: Text('ls -la │ ─┼─ ✓ { } 0O 1lI',
                      style: TextStyle(fontFamily: e.key, fontSize: 14, color: CleiColors.text)),
                  onTap: () {
                    set(() => _settings.terminalFont = e.key);
                    setState(() {});
                    _settings.save();
                  },
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Row(children: [
                  Text(tr('Tamanho')),
                  Expanded(
                    child: Slider(
                      min: 7,
                      max: 28,
                      divisions: 42,
                      value: _settings.terminalFontSize,
                      label: _settings.terminalFontSize.toStringAsFixed(1),
                      onChanged: (v) => set(() => _settings.terminalFontSize = v),
                      onChangeEnd: (_) {
                        setState(() {});
                        _settings.save();
                      },
                    ),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      );

  Future<void> _editKeys() async {
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _KeyBarEditor(),
    );
    _core.setVolumeKeys(_volumeEnabled);
    setState(() {});
  }

  Future<void> _openExplorerHere() async {
    final s = _current;
    if (s == null) return;
    final dir = await _mgr.currentDir(s);
    if (!mounted) return;
    if (dir == null) _snack(tr('Pasta atual só é conhecida com tmux; abrindo a última pasta.'));
    await _core.setVolumeKeys(false);
    if (!mounted) return;
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => ExplorerScreen(server: widget.server, initialPath: dir)));
    _core.setVolumeKeys(_volumeEnabled);
  }

  // ---------------- UI ----------------

  Widget _chip(String text, Color color, {bool spinner = true}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (spinner) ...[
            const SizedBox(
                width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
            const SizedBox(width: 8),
          ],
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 12)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    // Teclado fechado pelo sistema (botão voltar): acompanha o estado do botão.
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    if (_lastInset > 0 && inset == 0 && _kbOn) {
      _afterFrame(() => setState(() => _kbOn = false));
    }
    _lastInset = inset;

    final tabs = _mgr.forServer(widget.server);
    final s = _current;
    final theme = currentTerminalTheme();
    return Scaffold(
      backgroundColor: theme.background,
      appBar: CleiHeader(
        icon: Icons.terminal_rounded,
        title: widget.server.name,
        subtitle:
            '${widget.server.sshUser.isEmpty ? '' : '${widget.server.sshUser} · '}SSH${s?.usesTmux == true ? ' · tmux' : ''}',
        onClose: () => Navigator.pop(context),
        actions: [
          IconButton(
            icon: Icon(_searching ? Icons.search_off_rounded : Icons.search_rounded),
            tooltip: tr('Buscar no terminal'),
            onPressed: _toggleSearch,
          ),
          IconButton(icon: const Icon(Icons.bolt_rounded), tooltip: tr('Snippets'), onPressed: _snippets),
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'paste':
                  _paste();
                case 'all':
                  _selectAll();
                case 'theme':
                  _pickTheme();
                case 'font':
                  _pickFont();
                case 'keys':
                  _editKeys();
                case 'files':
                  _openExplorerHere();
                case 'reconnect':
                  if (s != null) _mgr.connect(s);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                  value: 'paste', child: ListTile(leading: Icon(Icons.content_paste_rounded), title: Text(tr('Colar')))),
              PopupMenuItem(
                  value: 'all', child: ListTile(leading: Icon(Icons.select_all_rounded), title: Text(tr('Selecionar tudo')))),
              PopupMenuItem(
                  value: 'files',
                  child: ListTile(leading: Icon(Icons.folder_open_rounded), title: Text(tr('Arquivos desta pasta')))),
              const PopupMenuDivider(),
              PopupMenuItem(
                  value: 'theme', child: ListTile(leading: Icon(Icons.palette_outlined), title: Text(tr('Tema')))),
              PopupMenuItem(
                  value: 'font',
                  child: ListTile(leading: Icon(Icons.font_download_outlined), title: Text(tr('Fonte e tamanho')))),
              PopupMenuItem(
                  value: 'keys',
                  child: ListTile(leading: Icon(Icons.keyboard_alt_outlined), title: Text(tr('Teclas e volume')))),
              if (s != null && s.closed && !s.connecting)
                PopupMenuItem(
                    value: 'reconnect', child: ListTile(leading: Icon(Icons.refresh_rounded), title: Text(tr('Reconectar')))),
            ],
          ),
        ],
        strip: _searching
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _query,
                      autofocus: true,
                      style: const TextStyle(fontSize: 14),
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: tr('Buscar no histórico'),
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                      onSubmitted: (_) => _runSearch(),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(_matches.isEmpty ? '' : '${_matchIdx + 1}/${_matches.length}',
                      style: TextStyle(fontSize: 12, color: CleiColors.muted)),
                  StripButton(Icons.keyboard_arrow_up_rounded, tooltip: tr('Anterior'), onPressed: () => _step(-1)),
                  StripButton(Icons.keyboard_arrow_down_rounded, tooltip: tr('Próximo'), onPressed: () => _step(1)),
                ]),
              )
            : _TabsBar(
                tabs: tabs,
                current: s,
                onSelect: _select,
                onClose: _closeTab,
                onNew: () => _select(_mgr.open(widget.server)),
              ),
      ),
      body: SafeArea(
        top: false,
        child: Column(children: [
          if (s?.error != null)
            MaterialBanner(
              backgroundColor: CleiColors.bad.withValues(alpha: 0.12),
              content: Text(s!.error!, style: TextStyle(color: CleiColors.text)),
              actions: [TextButton(onPressed: () => _mgr.connect(s), child: Text(tr('Tentar de novo')))],
            ),
          Expanded(
            child: s == null
                ? const SizedBox()
                : Stack(fit: StackFit.expand, children: [
                    Listener(
                      onPointerDown: _pointerDown,
                      onPointerMove: _pointerMove,
                      onPointerUp: _pointerUp,
                      onPointerCancel: _pointerUp,
                      child: ValueListenableBuilder<double>(
                        valueListenable: _pinch,
                        child: RepaintBoundary(
                          child: TerminalView(
                            s.terminal,
                            key: _keyFor(s),
                            controller: s.controller,
                            scrollController: _scroll,
                            autofocus: false,
                            hardwareKeyboardOnly: !_kbOn,
                            padding: const EdgeInsets.all(6),
                            textStyle:
                                TerminalStyle(fontSize: _settings.terminalFontSize, fontFamily: currentTerminalFont()),
                            theme: theme,
                            keyboardAppearance: currentTerminalIsDark() ? Brightness.dark : Brightness.light,
                          ),
                        ),
                        builder: (_, scale, child) => scale == 1
                            ? child!
                            : ClipRect(
                                child: Transform.scale(scale: scale, alignment: Alignment.topLeft, child: child),
                              ),
                      ),
                    ),
                    _SelectionLayer(
                      key: ObjectKey(s),
                      session: s,
                      viewKey: _keyFor(s),
                      scroll: _scroll,
                      onCopy: _copy,
                      onPaste: _paste,
                      onSelectAll: _selectAll,
                    ),
                    ValueListenableBuilder<double>(
                      valueListenable: _pinch,
                      builder: (context, scale, _) => scale != 1 || _showSize
                          ? Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Text(
                                  '${_pinchFont.toStringAsFixed(_pinchFont % 1 == 0 ? 0 : 1)} pt',
                                  style:
                                      const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    if (s.lost || s.connecting)
                      Positioned(
                        top: 8,
                        left: 0,
                        right: 0,
                        child: IgnorePointer(
                          child: Center(
                            child: _chip(s.lost ? tr('Reconectando…') : tr('Conectando…'),
                                s.lost ? CleiColors.warn : CleiColors.accent),
                          ),
                        ),
                      ),
                  ]),
          ),
          if (s != null)
            _KeyBar(
              keys: _settings.keyBar,
              ctrl: s.ctrl,
              alt: s.alt,
              keyboardOn: _kbOn,
              onKeyboard: _toggleKeyboard,
              onKey: _pressKey,
              onEdit: _editKeys,
            ),
        ]),
      ),
    );
  }
}

/// Alças de seleção (estilo Android) + barra Copiar / Colar / Tudo.
class _SelectionLayer extends StatefulWidget {
  final TermSession session;
  final GlobalKey<TerminalViewState> viewKey;
  final ScrollController scroll;
  final VoidCallback onCopy, onPaste, onSelectAll;
  const _SelectionLayer({
    super.key,
    required this.session,
    required this.viewKey,
    required this.scroll,
    required this.onCopy,
    required this.onPaste,
    required this.onSelectAll,
  });
  @override
  State<_SelectionLayer> createState() => _SelectionLayerState();
}

class _SelectionLayerState extends State<_SelectionLayer> {
  static const _h = 22.0; // tamanho da alça
  bool _had = false;
  bool _dragging = false;
  CellOffset? _fixed; // a outra ponta, enquanto arrasta uma alça

  TerminalController get _ctrl => widget.session.controller;
  Terminal get _term => widget.session.terminal;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_update);
    _term.addListener(_update);
    widget.scroll.addListener(_update);
  }

  @override
  void dispose() {
    _ctrl.removeListener(_update);
    _term.removeListener(_update);
    widget.scroll.removeListener(_update);
    super.dispose();
  }

  void _update() {
    final has = _ctrl.selection != null;
    if (has && !_had) HapticFeedback.selectionClick();
    if (has || _had) {
      _had = has;
      if (mounted) setState(() {});
    }
  }

  RenderTerminal? get _render {
    try {
      final r = widget.viewKey.currentState?.renderTerminal;
      return r != null && r.attached && r.hasSize ? r : null;
    } catch (_) {
      return null;
    }
  }

  /// Ponto (local desta camada) do canto inferior esquerdo da célula.
  Offset? _pos(RenderTerminal r, CellOffset c) {
    final me = context.findRenderObject() as RenderBox?;
    if (me == null || !me.hasSize) return null;
    final g = r.localToGlobal(r.getOffset(c) + Offset(0, r.lineHeight));
    return me.globalToLocal(g);
  }

  void _dragStart(bool start) {
    final sel = _ctrl.selection?.normalized;
    if (sel == null) return;
    _dragging = true;
    _fixed = start ? sel.end : sel.begin;
  }

  void _drag(DragUpdateDetails d, bool start) {
    final r = _render;
    final fixed = _fixed;
    if (r == null || fixed == null) return;
    final cw = r.cellSize.width;
    // O dedo fica embaixo da alça; mira na linha logo acima.
    final g = d.globalPosition - Offset(start ? -cw / 2 : cw / 2, _h + r.lineHeight / 2);
    final local = r.globalToLocal(g);
    // Rola quando a alça encosta em cima ou embaixo.
    if (widget.scroll.hasClients) {
      final p = widget.scroll.position;
      if (local.dy < 0) {
        widget.scroll.jumpTo(math.max(p.minScrollExtent, p.pixels - r.lineHeight));
      } else if (local.dy > r.size.height) {
        widget.scroll.jumpTo(math.min(p.maxScrollExtent, p.pixels + r.lineHeight));
      }
    }
    var c = r.getCellOffset(local);
    if (!start) c = CellOffset(math.min(c.x + 1, _term.viewWidth), c.y);
    final b = _term.buffer;
    _ctrl.setSelection(b.createAnchorFromOffset(fixed), b.createAnchorFromOffset(c), mode: SelectionMode.line);
  }

  void _dragEnd() {
    _dragging = false;
    _fixed = null;
    setState(() {});
  }

  Widget _handle(Offset p, bool start, Color color) => Positioned(
        left: p.dx - (start ? _h : 0) - 12,
        top: p.dy - 4,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => _dragStart(start),
          onPanUpdate: (d) => _drag(d, start),
          onPanEnd: (_) => _dragEnd(),
          onPanCancel: _dragEnd,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Container(
              width: _h,
              height: _h,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(start ? _h : 0),
                  topRight: Radius.circular(start ? 0 : _h),
                  bottomLeft: const Radius.circular(_h),
                  bottomRight: const Radius.circular(_h),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _btn(String label, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Text(label, style: TextStyle(color: CleiColors.text, fontWeight: FontWeight.w600, fontSize: 13)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final sel = _ctrl.selection?.normalized;
    final r = _render;
    if (sel == null || r == null) return const IgnorePointer(child: SizedBox.expand());
    final a = _pos(r, sel.begin);
    final b = _pos(r, sel.end);
    if (a == null || b == null) return const IgnorePointer(child: SizedBox.expand());
    final color = CleiColors.accent;
    return LayoutBuilder(builder: (context, box) {
      bool inside(Offset p) => p.dy > 0 && p.dy <= box.maxHeight + 1;
      // Barra acima do início; se não couber, abaixo do fim.
      final lineTop = a.dy - r.lineHeight;
      double barY = lineTop - 50;
      if (barY < 4) barY = math.min(b.dy + _h + 14, box.maxHeight - 48);
      final barX = (a.dx - 20).clamp(8.0, math.max(8.0, box.maxWidth - 250)).toDouble();
      return Stack(clipBehavior: Clip.none, children: [
        if (inside(a)) _handle(a, true, color),
        if (inside(b)) _handle(b, false, color),
        if (!_dragging)
          Positioned(
            left: barX,
            top: barY.clamp(4.0, math.max(4.0, box.maxHeight - 48)),
            child: Material(
              elevation: 6,
              color: CleiColors.surface,
              borderRadius: BorderRadius.circular(10),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                _btn(tr('Copiar'), widget.onCopy),
                _btn(tr('Colar'), widget.onPaste),
                _btn(tr('Tudo'), widget.onSelectAll),
              ]),
            ),
          ),
      ]);
    });
  }
}

/// Abas das sessões do servidor + botão de nova sessão.
class _TabsBar extends StatelessWidget {
  final List<TermSession> tabs;
  final TermSession? current;
  final void Function(TermSession) onSelect, onClose;
  final VoidCallback onNew;
  const _TabsBar({
    required this.tabs,
    required this.current,
    required this.onSelect,
    required this.onClose,
    required this.onNew,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        children: [
          for (final t in tabs)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: InputChip(
                selected: identical(t, current),
                showCheckmark: false,
                selectedColor: CleiColors.accent.withValues(alpha: 0.18),
                avatar: Icon(
                  Icons.circle,
                  size: 10,
                  color: t.connecting || t.lost ? CleiColors.warn : (t.closed ? CleiColors.bad : CleiColors.ok),
                ),
                label: Text(t.title, style: const TextStyle(fontSize: 12)),
                onPressed: () => onSelect(t),
                onDeleted: () => onClose(t),
                deleteIcon: const Icon(Icons.close_rounded, size: 16),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ActionChip(
            avatar: const Icon(Icons.add_rounded, size: 18),
            label: Text(tr('Nova'), style: TextStyle(fontSize: 12)),
            onPressed: onNew,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

/// Barra de teclas (configurável; segure para editar).
class _KeyBar extends StatelessWidget {
  final List<String> keys;
  final bool ctrl, alt, keyboardOn;
  final void Function(String) onKey;
  final VoidCallback onEdit, onKeyboard;
  const _KeyBar({
    required this.keys,
    required this.ctrl,
    required this.alt,
    required this.keyboardOn,
    required this.onKeyboard,
    required this.onKey,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: CleiColors.surface,
        border: Border(top: BorderSide(color: CleiColors.border)),
      ),
      height: 48,
      child: Row(children: [
        // Botão fixo: abre/fecha o teclado.
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: _K(
            active: keyboardOn,
            onTap: onKeyboard,
            child: Icon(keyboardOn ? Icons.keyboard_hide_rounded : Icons.keyboard_rounded, size: 20),
          ),
        ),
        Container(width: 1, height: 26, color: CleiColors.border, margin: const EdgeInsets.symmetric(horizontal: 2)),
        Expanded(child: _keys()),
      ]),
    );
  }

  Widget _keys() {
    return ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 2), children: [
        for (final id in keys)
          if (termKeyById(id) case final k?)
            _K(
              active: (id == 'ctrl' && ctrl) || (id == 'alt' && alt),
              onTap: () => onKey(id),
              onLongPress: onEdit,
              child: k.icon != null ? Icon(k.icon, size: 20) : Text(k.label ?? id),
            ),
        IconButton(
          icon: Icon(Icons.tune_rounded, size: 20, color: CleiColors.muted),
          tooltip: tr('Personalizar teclas'),
          onPressed: onEdit,
        ),
      ]);
  }
}

class _K extends StatelessWidget {
  final Widget child;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  const _K({required this.child, required this.onTap, this.onLongPress, this.active = false});

  @override
  Widget build(BuildContext context) {
    final fg = active ? CleiColors.onAccent : CleiColors.text;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 7),
      child: Material(
        color: active ? CleiColors.accent : CleiColors.surfaceHigh,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          onLongPress: onLongPress,
          child: Container(
            constraints: const BoxConstraints(minWidth: 42),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: IconTheme(
              data: IconThemeData(color: fg),
              child: DefaultTextStyle(
                style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 13, fontFamily: monoFont),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Editor da barra de teclas + botões de volume + vibração.
class _KeyBarEditor extends StatefulWidget {
  const _KeyBarEditor();
  @override
  State<_KeyBarEditor> createState() => _KeyBarEditorState();
}

class _KeyBarEditorState extends State<_KeyBarEditor> {
  final _settings = AppSettings.instance;

  void _save() {
    setState(() {});
    _settings.save();
  }

  Widget _volume(String label, String value, void Function(String) set) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
        child: Row(children: [
          Expanded(child: Text(label, style: TextStyle(color: CleiColors.text))),
          DropdownButton<String>(
            value: value,
            underline: const SizedBox(),
            items: [
              DropdownMenuItem(value: 'none', child: Text(tr('Volume normal'))),
              for (final k in termKeys) DropdownMenuItem(value: k.id, child: Text(k.desc)),
            ],
            onChanged: (v) {
              set(v ?? 'none');
              _save();
            },
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final keys = _settings.keyBar;
    final available = termKeys.where((k) => !keys.contains(k.id)).toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
            child: Row(children: [
              Expanded(
                child: Text(tr('Teclas e volume'),
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: CleiColors.text)),
              ),
              TextButton(
                onPressed: () {
                  _settings.keyBar = List.of(defaultKeyBar);
                  _save();
                },
                child: Text(tr('Restaurar')),
              ),
            ]),
          ),
          Expanded(
            child: ListView(children: [
              _volume(tr('Botão volume −'), _settings.volumeDown, (v) => _settings.volumeDown = v),
              _volume(tr('Botão volume +'), _settings.volumeUp, (v) => _settings.volumeUp = v),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                title: Text(tr('Vibrar com o bipe do terminal')),
                value: _settings.bellVibrate,
                onChanged: (v) {
                  _settings.bellVibrate = v;
                  _save();
                },
              ),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                title: Text(tr('Reconectar sozinho quando a conexão cair')),
                value: _settings.autoReconnect,
                onChanged: (v) {
                  _settings.autoReconnect = v;
                  _save();
                },
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                child: Text(tr('NA BARRA (arraste para reordenar)'),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CleiColors.muted)),
              ),
              ReorderableListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorder: (a, b) {
                  if (b > a) b--;
                  final k = keys.removeAt(a);
                  keys.insert(b, k);
                  _save();
                },
                children: [
                  for (final (i, id) in keys.indexed)
                    ListTile(
                      key: ValueKey(id),
                      dense: true,
                      leading: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_indicator_rounded)),
                      title: Text(termKeyById(id)?.desc ?? id),
                      trailing: IconButton(
                        icon: Icon(Icons.remove_circle_outline_rounded, color: CleiColors.bad),
                        onPressed: () {
                          keys.remove(id);
                          _save();
                        },
                      ),
                    ),
                ],
              ),
              if (available.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                  child: Text(tr('ADICIONAR'),
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CleiColors.muted)),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final k in available)
                    ActionChip(
                      avatar: k.icon != null ? Icon(k.icon, size: 16) : null,
                      label: Text(k.label ?? k.desc, style: const TextStyle(fontSize: 12)),
                      tooltip: k.desc,
                      onPressed: () {
                        keys.add(k.id);
                        _save();
                      },
                    ),
                ]),
              ),
              const SizedBox(height: 24),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Snippets: comandos salvos (gerais ou só deste servidor), com {variáveis}.
class _SnippetsSheet extends StatefulWidget {
  final ServerConfig server;
  final void Function(String cmd, bool enter) onRun;
  const _SnippetsSheet({required this.server, required this.onRun});
  @override
  State<_SnippetsSheet> createState() => _SnippetsSheetState();
}

class _SnippetsSheetState extends State<_SnippetsSheet> {
  final _settings = AppSettings.instance;
  final _new = TextEditingController();
  bool _onlyHere = false;

  Future<void> _add() async {
    final t = _new.text.trim();
    if (t.isEmpty) return;
    setState(() => _settings.snippets.add(Snippet(t, _onlyHere ? widget.server.id : null)));
    _new.clear();
    await _settings.save();
  }

  @override
  Widget build(BuildContext context) {
    final list = _settings.snippets.where((s) => s.serverId == null || s.serverId == widget.server.id).toList()
      ..sort((a, b) => (a.serverId == null ? 1 : 0).compareTo(b.serverId == null ? 1 : 0));
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(children: [
                Text(tr('Snippets'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: CleiColors.text)),
                const Spacer(),
                Text(tr('toque = executar · segurar = só colar'),
                    style: TextStyle(fontSize: 11, color: CleiColors.muted)),
              ]),
            ),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final sn in list)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      sn.serverId == null ? Icons.terminal_rounded : Icons.dns_rounded,
                      color: CleiColors.accent,
                      size: 20,
                    ),
                    title: Text(sn.cmd, style: TextStyle(fontFamily: monoFont, fontSize: 13, color: CleiColors.text)),
                    subtitle: sn.serverId != null || sn.variables.isNotEmpty
                        ? Text(
                            [
                              if (sn.serverId != null) tr('só {0}', [widget.server.name]),
                              if (sn.variables.isNotEmpty) 'pergunta: ${sn.variables.join(', ')}',
                            ].join(' · '),
                            style: TextStyle(fontSize: 11, color: CleiColors.muted))
                        : null,
                    onTap: () => widget.onRun(sn.cmd, true),
                    onLongPress: () => widget.onRun(sn.cmd, false),
                    trailing: IconButton(
                      icon: Icon(Icons.delete_outline_rounded, size: 20, color: CleiColors.muted),
                      onPressed: () async {
                        setState(() => _settings.snippets.remove(sn));
                        await _settings.save();
                      },
                    ),
                  ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _new,
                    style: const TextStyle(fontFamily: monoFont, fontSize: 13),
                    decoration: InputDecoration(hintText: tr('Novo comando (use {nome} para perguntar)'), isDense: true),
                    onSubmitted: (_) => _add(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(onPressed: _add, icon: const Icon(Icons.add_rounded)),
              ]),
            ),
            CheckboxListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              controlAffinity: ListTileControlAffinity.leading,
              value: _onlyHere,
              onChanged: (v) => setState(() => _onlyHere = v ?? false),
              title: Text(tr('Só neste servidor ({0})', [widget.server.name])),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Escolha do tema do terminal, com prévia de cada um.
class _ThemeSheet extends StatefulWidget {
  final VoidCallback onChanged;
  const _ThemeSheet({required this.onChanged});
  @override
  State<_ThemeSheet> createState() => _ThemeSheetState();
}

class _ThemeSheetState extends State<_ThemeSheet> {
  final _settings = AppSettings.instance;

  void _select(String id) {
    setState(() => _settings.terminalTheme = id);
    _settings.save();
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final light = terminalThemes.where((t) => !t.dark).toList();
    final dark = terminalThemes.where((t) => t.dark).toList();
    Widget grid(List<TermThemeDef> items) => GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.45,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          children: [
            for (final t in items)
              _ThemePreview(
                name: t.name,
                theme: t.theme,
                selected: _settings.terminalTheme == t.id,
                onTap: () => _select(t.id),
              ),
          ],
        );
    Widget title(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
          child: Text(t, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CleiColors.muted)),
        );
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(tr('Tema do terminal'),
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: CleiColors.text)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: RadioListTile<bool>(
              value: true,
              groupValue: _settings.terminalTheme == 'auto',
              onChanged: (_) => _select('auto'),
              title: Text(tr('Automático')),
              subtitle: Text(tr('Clei claro ou escuro, acompanhando o tema do app')),
            ),
          ),
          title('CLAROS'),
          grid(light),
          title('ESCUROS'),
          grid(dark),
          const SizedBox(height: 16),
        ]),
      ),
    );
  }
}

class _ThemePreview extends StatelessWidget {
  final String name;
  final TerminalTheme theme;
  final bool selected;
  final VoidCallback onTap;
  const _ThemePreview({required this.name, required this.theme, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    TextSpan sp(String t, Color c) => TextSpan(text: t, style: TextStyle(color: c));
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: theme.background,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: selected ? CleiColors.accent : CleiColors.border, width: selected ? 2.5 : 1),
        ),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Text.rich(
              TextSpan(style: TextStyle(fontFamily: monoFont, fontSize: 10.5, height: 1.4, color: theme.foreground), children: [
                sp('user@clei', theme.green),
                sp(':', theme.foreground),
                sp('~', theme.blue),
                sp('\$ ls\n', theme.foreground),
                sp('docker ', theme.blue),
                sp('run.sh ', theme.green),
                sp('log.gz\n', theme.red),
                sp('[warn] ', theme.yellow),
                sp('ok ', theme.cyan),
                sp('█', theme.cursor),
              ]),
              maxLines: 3,
              overflow: TextOverflow.clip,
            ),
          ),
          Row(children: [
            Expanded(
              child: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: theme.foreground)),
            ),
            if (selected) Icon(Icons.check_circle_rounded, size: 16, color: CleiColors.accent),
          ]),
        ]),
      ),
    );
  }
}
