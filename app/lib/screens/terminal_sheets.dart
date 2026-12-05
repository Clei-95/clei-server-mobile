part of 'terminal_screen.dart';

// Folhas de snippets e de temas do terminal.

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
