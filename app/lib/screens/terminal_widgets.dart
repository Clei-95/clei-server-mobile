part of 'terminal_screen.dart';

// Seleção de texto, abas e barra de teclas extras do terminal.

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
