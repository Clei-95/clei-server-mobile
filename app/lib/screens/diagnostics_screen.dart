import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/core.dart';
import '../theme.dart';
import '../version.dart';
import '../i18n.dart';

/// Mostra crashes (Go/Kotlin), o log da sessão anterior e o log atual.
class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key});
  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}

class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  String _text = tr('Carregando…');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final t = await CleiCore.instance.diagnostics();
      setState(() => _text = tr('Clei Server v{0}\n{1}', [appVersion, t]));
    } catch (e) {
      setState(() => _text = tr('Erro ao ler diagnóstico: {0}', [e]));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Diagnóstico')),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy_rounded),
            tooltip: tr('Copiar'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _text));
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Copiado'))));
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_sweep_rounded),
            tooltip: tr('Limpar'),
            onPressed: () async {
              await CleiCore.instance.clearDiagnostics();
              _load();
            },
          ),
          IconButton(icon: const Icon(Icons.refresh_rounded), onPressed: _load),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: SelectableText(
          _text,
          style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: CleiColors.text),
        ),
      ),
    );
  }
}
