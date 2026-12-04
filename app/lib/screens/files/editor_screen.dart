import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/core.dart';
import '../../core/settings.dart';
import '../../theme.dart';
import '../../widgets/clei_header.dart';
import 'fs.dart';
import '../../i18n.dart';

/// Editor de texto simples que abre e salva direto no servidor (ou no celular).
class EditorScreen extends StatefulWidget {
  final Fs fs;
  final String path;
  const EditorScreen({super.key, required this.fs, required this.path});
  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  final _text = TextEditingController();
  final _undo = UndoHistoryController();
  final _focus = FocusNode();
  final _vScroll = ScrollController();
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _saved = '';
  double _fontSize = 13;
  bool _searching = false;
  final _query = TextEditingController();

  @override
  void initState() {
    super.initState();
    _fontSize = AppSettings.instance.terminalFontSize;
    _load();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    _undo.dispose();
    _focus.dispose();
    _vScroll.dispose();
    _query.dispose();
    super.dispose();
  }

  bool get _dirty => !_loading && _text.text != _saved;

  Future<void> _load() async {
    try {
      final bytes = await widget.fs.read(widget.path, max: 4 << 20);
      if (bytes.take(8000).contains(0)) throw Exception(tr('parece ser um arquivo binário'));
      final s = utf8.decode(bytes, allowMalformed: true);
      _saved = s;
      _text.text = s;
      _undo.value = UndoHistoryValue.empty;
    } catch (e) {
      _error = e is PlatformException ? friendlyError(e) : e.toString().replaceFirst('Exception: ', '');
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final data = _text.text;
      await widget.fs.write(widget.path, Uint8List.fromList(utf8.encode(data)));
      _saved = data;
      _snack(tr('Salvo'));
    } catch (e) {
      _snack(tr('Erro ao salvar: {0}', [friendlyError(e)]));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  void _insert(String s) {
    final v = _text.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    final t = v.text.replaceRange(sel.start, sel.end, s);
    _text.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: sel.start + s.length));
    _focus.requestFocus();
  }

  void _findNext() {
    final q = _query.text;
    if (q.isEmpty) return;
    final text = _text.text.toLowerCase();
    final from = _text.selection.isValid ? _text.selection.end : 0;
    var i = text.indexOf(q.toLowerCase(), from);
    if (i < 0) i = text.indexOf(q.toLowerCase());
    if (i < 0) {
      _snack(tr('Não encontrado'));
      return;
    }
    _text.selection = TextSelection(baseOffset: i, extentOffset: i + q.length);
    final line = '\n'.allMatches(_text.text.substring(0, i)).length;
    final lineH = _fontSize * 1.45;
    _vScroll.animateTo(max(0, line * lineH - 120),
        duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    _focus.requestFocus();
  }

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final r = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(tr('Salvar alterações?')),
        content: Text(tr('"{0}" foi modificado.', [baseName(widget.path)])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, 'discard'), child: Text(tr('Descartar'))),
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: () => Navigator.pop(context, 'save'), child: Text(tr('Salvar'))),
        ],
      ),
    );
    if (r == 'save') {
      await _save();
      return !_dirty;
    }
    return r == 'discard';
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontFamily: monoFont, fontSize: _fontSize, height: 1.45, color: CleiColors.text);
    final lines = '\n'.allMatches(_text.text).length + 1;
    final longest = _text.text.split('\n').fold<int>(0, (m, l) => max(m, l.length));
    final charW = _fontSize * 0.6;
    final width = max(MediaQuery.of(context).size.width, longest * charW + 80);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        backgroundColor: CleiColors.surface,
        appBar: CleiHeader(
          icon: Icons.edit_note_rounded,
          title: '${_dirty ? '• ' : ''}${baseName(widget.path)}',
          subtitle: '${widget.fs.label} · ${dirOf(widget.path)}',
          progress: _saving ? 0 : null,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            color: CleiColors.text,
            onPressed: () async {
              if (await _confirmLeave() && context.mounted) Navigator.pop(context);
            },
          ),
          actions: [
            ValueListenableBuilder(
              valueListenable: _undo,
              builder: (_, v, _) => IconButton(
                icon: const Icon(Icons.undo_rounded),
                tooltip: tr('Desfazer'),
                onPressed: v.canUndo ? _undo.undo : null,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.search_rounded),
              tooltip: tr('Buscar'),
              onPressed: () => setState(() => _searching = !_searching),
            ),
            IconButton(
              icon: Icon(Icons.save_rounded, color: _dirty ? CleiColors.accent : null),
              tooltip: tr('Salvar'),
              onPressed: _dirty && !_saving ? _save : null,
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
                        decoration: InputDecoration(
                          hintText: tr('Buscar no arquivo'),
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        onSubmitted: (_) => _findNext(),
                      ),
                    ),
                    StripButton(Icons.arrow_downward_rounded, tooltip: tr('Próximo'), onPressed: _findNext),
                  ]),
                )
              : null,
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(tr('Não foi possível abrir como texto:\n{0}', [_error]),
                          textAlign: TextAlign.center, style: TextStyle(color: CleiColors.bad)),
                    ),
                  )
                : Column(children: [
                    Expanded(
                      child: SingleChildScrollView(
                        controller: _vScroll,
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Container(
                            color: CleiColors.bg,
                            padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
                            child: Text(
                              List.generate(lines, (i) => '${i + 1}').join('\n'),
                              textAlign: TextAlign.right,
                              style: style.copyWith(color: CleiColors.muted),
                            ),
                          ),
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: SizedBox(
                                width: width,
                                child: TextField(
                                  controller: _text,
                                  undoController: _undo,
                                  focusNode: _focus,
                                  maxLines: null,
                                  style: style,
                                  keyboardType: TextInputType.multiline,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  smartQuotesType: SmartQuotesType.disabled,
                                  smartDashesType: SmartDashesType.disabled,
                                  decoration: const InputDecoration(
                                    filled: false,
                                    border: InputBorder.none,
                                    isCollapsed: true,
                                    contentPadding: EdgeInsets.fromLTRB(8, 10, 24, 10),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ]),
                      ),
                    ),
                    _EditorKeys(
                      onKey: _insert,
                      onFont: (d) => setState(() => _fontSize = (_fontSize + d).clamp(9, 22)),
                    ),
                  ]),
      ),
    );
  }
}

class _EditorKeys extends StatelessWidget {
  final void Function(String) onKey;
  final void Function(double) onFont;
  const _EditorKeys({required this.onKey, required this.onFont});

  @override
  Widget build(BuildContext context) {
    Widget k(String label, [String? ins]) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 7),
          child: Material(
            color: CleiColors.surfaceHigh,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                HapticFeedback.selectionClick();
                onKey(ins ?? label);
              },
              child: Container(
                constraints: const BoxConstraints(minWidth: 40),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(label,
                    style: TextStyle(
                        fontFamily: monoFont, fontWeight: FontWeight.w600, fontSize: 13, color: CleiColors.text)),
              ),
            ),
          ),
        );
    return SafeArea(
      top: false,
      child: Container(
        height: 48,
        decoration: BoxDecoration(color: CleiColors.bg, border: Border(top: BorderSide(color: CleiColors.border))),
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 4), children: [
          k(tr('Tab'), '  '),
          for (final c in [':', '-', '"', "'", '#', '=', '/', '{', '}', '[', ']', '(', ')', '<', '>', '\$', '_', '|', '~'])
            k(c),
          IconButton(icon: const Icon(Icons.text_decrease_rounded, size: 20), onPressed: () => onFont(-1)),
          IconButton(icon: const Icon(Icons.text_increase_rounded, size: 20), onPressed: () => onFont(1)),
        ]),
      ),
    );
  }
}
