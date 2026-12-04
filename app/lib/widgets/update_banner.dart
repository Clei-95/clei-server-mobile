import 'package:flutter/material.dart';

import '../core/core.dart';
import '../core/updates.dart';
import '../theme.dart';
import '../version.dart';
import 'clei_logo.dart';
import '../i18n.dart';

/// Mostra "O que mudou" e instala a versão [r].
Future<void> showUpdateSheet(BuildContext context, AppRelease r) => showModalBottomSheet(
      context: context,
      backgroundColor: CleiColors.surface,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _UpdateSheet(r),
    );

class _UpdateSheet extends StatefulWidget {
  final AppRelease r;
  const _UpdateSheet(this.r);
  @override
  State<_UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<_UpdateSheet> {
  final _u = Updates.instance;
  String? _error;
  bool _askedPermission = false;

  @override
  void initState() {
    super.initState();
    _u.addListener(_changed);
  }

  @override
  void dispose() {
    _u.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  Future<void> _install() async {
    setState(() => _error = null);
    try {
      final ok = await _u.install(widget.r);
      if (!ok) setState(() => _askedPermission = true);
    } catch (e) {
      setState(() => _error = e is StateError ? e.message : friendlyError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.r;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const CleiLogo(size: 44),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('Clei Server {0}', [r.version]),
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: CleiColors.text)),
                Text(
                    tr('Você está na {0} · pelo {1}{2}', [appVersion, r.sourceLabel, r.size > 0 ? ' · ${(r.size / 1048576).toStringAsFixed(0)} MB' : '']),
                    style: TextStyle(fontSize: 12, color: CleiColors.muted)),
              ]),
            ),
          ]),
          const SizedBox(height: 18),
          if (r.notes.isNotEmpty) ...[
            Text(tr('O QUE MUDOU'),
                style: TextStyle(fontSize: 12, letterSpacing: 1.1, fontWeight: FontWeight.w700, color: CleiColors.muted)),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.4),
              child: SingleChildScrollView(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final n in r.notes)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 7, right: 10),
                          child: Container(
                              width: 6, height: 6, decoration: BoxDecoration(color: CleiColors.accent, shape: BoxShape.circle)),
                        ),
                        Expanded(child: Text(n, style: TextStyle(color: CleiColors.text, height: 1.35))),
                      ]),
                    ),
                ]),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_u.downloading) ...[
            LinearProgressIndicator(value: _u.progress, minHeight: 6, borderRadius: BorderRadius.circular(3)),
            const SizedBox(height: 6),
            Text(_u.progress == null ? tr('Baixando…') : tr('Baixando… {0}%', [(_u.progress! * 100).round()]),
                style: TextStyle(fontSize: 12, color: CleiColors.muted)),
            const SizedBox(height: 12),
          ],
          if (_askedPermission && _error == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(tr('Ative "Permitir desta fonte" para o Clei Server, volte aqui e toque em Atualizar de novo.'),
                  style: TextStyle(fontSize: 13, color: CleiColors.warn)),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_error!, style: TextStyle(fontSize: 13, color: CleiColors.bad)),
            ),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _u.downloading ? null : _install,
              icon: const Icon(Icons.system_update_rounded),
              label: Text(tr('Atualizar')),
            ),
          ),
          const SizedBox(height: 4),
          Text(
              r.source == 'github'
                  ? tr('Baixa do GitHub, confere o sha256 e a assinatura, e abre o instalador do Android.')
                  : tr('Baixa pela tailnet, confere o sha256 e a assinatura, e abre o instalador do Android.'),
              style: TextStyle(fontSize: 11.5, color: CleiColors.muted)),
        ]),
      ),
    );
  }
}

/// Faixa no topo do painel quando há versão nova.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final u = Updates.instance;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final r = u.available;
        if (r == null || u.dismissed) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Material(
            color: CleiColors.accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => showUpdateSheet(context, r),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
                child: Row(children: [
                  Icon(Icons.system_update_rounded, color: CleiColors.accent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr('Versão {0} disponível', [r.version]),
                          style: TextStyle(fontWeight: FontWeight.w700, color: CleiColors.text)),
                      Text(tr('Toque para ver o que mudou e atualizar'),
                          style: TextStyle(fontSize: 12, color: CleiColors.muted)),
                    ]),
                  ),
                  IconButton(
                    tooltip: tr('Agora não'),
                    icon: Icon(Icons.close_rounded, color: CleiColors.muted, size: 20),
                    onPressed: () => u.dismissed = true,
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}
