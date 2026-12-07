import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';

import '../core/backup.dart';
import '../core/core.dart';
import '../core/settings.dart';
import '../i18n.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';
import 'files/fs.dart' show fmtDate;

/// Exporta as configurações num arquivo cifrado e importa de volta.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});
  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  final _pass = TextEditingController(), _again = TextEditingController();
  bool _secrets = true, _busy = false, _show = false;

  @override
  void dispose() {
    _pass.dispose();
    _again.dispose();
    super.dispose();
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _export() async {
    if (_pass.text.runes.length < 8) return _snack(tr('Use uma senha com pelo menos 8 caracteres.'));
    if (_pass.text != _again.text) return _snack(tr('As senhas não são iguais.'));
    setState(() => _busy = true);
    try {
      // Com o bloqueio ligado, confirma quem está tirando as senhas do app.
      if (AppSettings.instance.biometricEnabled &&
          !await LocalAuthentication().authenticate(localizedReason: tr('Confirme para exportar'))) {
        return;
      }
      final bytes = await Backup.export(_pass.text, secrets: _secrets);
      final d = DateTime.now();
      String p(int n) => n.toString().padLeft(2, '0');
      final uri = await FilePicker.saveFile(
          fileName: 'clei-server-${d.year}-${p(d.month)}-${p(d.day)}.cleibackup', bytes: bytes);
      if (uri == null || !mounted) return;
      _pass.clear();
      _again.clear();
      _snack(tr('Backup salvo. Guarde bem a senha: sem ela não dá para abrir o arquivo.'));
    } catch (e) {
      if (mounted) _snack(tr('Falhou: {0}', [friendlyError(e)]));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    setState(() => _busy = true);
    try {
      // Volta ao painel: a tela de Configurações ainda mostra os valores antigos.
      if (await importBackup(context) && mounted) Navigator.popUntil(context, (r) => r.isFirst);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget title(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
          child: Text(t.toUpperCase(),
              style: TextStyle(color: CleiColors.muted, fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w600)),
        );
    return Scaffold(
      appBar: CleiHeader(
        icon: Icons.save_rounded,
        title: tr('Backup das configurações'),
        onClose: () => Navigator.pop(context),
        progress: _busy ? 0 : null,
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        title(tr('Exportar')),
        Text(
          tr('Servidores, serviços, snippets, favoritos e preferências num arquivo cifrado com a sua senha. '
              'O login do Tailscale não vai junto: num celular novo é só entrar de novo.'),
          style: TextStyle(color: CleiColors.muted, fontSize: 13),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _pass,
          obscureText: !_show,
          decoration: InputDecoration(
            labelText: tr('Senha do backup'),
            suffixIcon: IconButton(
              icon: Icon(_show ? Icons.visibility_off_rounded : Icons.visibility_rounded),
              onPressed: () => setState(() => _show = !_show),
            ),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _again,
          obscureText: !_show,
          decoration: InputDecoration(labelText: tr('Repita a senha')),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Incluir senhas e chaves SSH')),
          subtitle: Text(tr('Desligado, será preciso digitá-las de novo depois de importar'),
              style: const TextStyle(fontSize: 12)),
          value: _secrets,
          onChanged: (v) => setState(() => _secrets = v),
        ),
        const SizedBox(height: 4),
        FilledButton.icon(
          onPressed: _busy ? null : _export,
          icon: const Icon(Icons.upload_file_rounded),
          label: Text(tr('Exportar')),
        ),
        const SizedBox(height: 28),
        title(tr('Importar')),
        Text(tr('Abre um arquivo exportado pelo app, deste ou de outro celular.'),
            style: TextStyle(color: CleiColors.muted, fontSize: 13)),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _busy ? null : _import,
          icon: const Icon(Icons.file_open_rounded),
          label: Text(tr('Escolher arquivo')),
        ),
      ]),
    );
  }
}

/// Escolhe o arquivo, pede a senha, mostra o que há nele e aplica.
/// Devolve true se as configurações foram importadas.
Future<bool> importBackup(BuildContext context) async {
  void snack(String m) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  try {
    final f = await FilePicker.pickFile();
    if (f == null || !context.mounted) return false;
    if ((await f.length() ?? 0) > 64 << 20) throw const FormatException('BACKUP_INVALID');
    final bytes = await f.readAsBytes();
    if (!context.mounted) return false;
    final b = await showDialog<Backup>(context: context, builder: (_) => _PasswordDialog(bytes));
    if (b == null || !context.mounted) return false;

    final current = AppSettings.instance.servers.where((s) => !s.isDemo).length;
    final names = b.servers.map((s) => '• ${s.name}').join('\n');
    final replace = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Importar configurações?')),
        content: SingleChildScrollView(
          child: Text([
            if (b.created != null) tr('Backup de {0}.', [fmtDate(b.created!)]),
            b.servers.isEmpty ? tr('Nenhum servidor no arquivo.') : names,
            if (!b.hasSecrets) tr('Este arquivo não tem as senhas e chaves.'),
            if (current > 0)
              tr('Juntar mantém os servidores e as preferências daqui. Substituir deixa só o que está no arquivo.'),
          ].join('\n\n')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancelar'))),
          if (current > 0) ...[
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Substituir'), style: TextStyle(color: CleiColors.bad)),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Juntar'))),
          ] else
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Importar'))),
        ],
      ),
    );
    if (replace == null) return false;
    await b.apply(replace: replace);
    snack(tr('Configurações importadas: {0} servidor(es).', [b.servers.length]));
    return true;
  } catch (e) {
    snack(friendlyError(e));
    return false;
  }
}

/// Pede a senha até abrir (ou a pessoa desistir).
class _PasswordDialog extends StatefulWidget {
  final Uint8List file;
  const _PasswordDialog(this.file);
  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _c = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final b = await Backup.open(widget.file, _c.text);
      if (mounted) Navigator.pop(context, b);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = friendlyError(e);
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(tr('Senha do backup')),
        content: TextField(
          controller: _c,
          obscureText: true,
          autofocus: true,
          enabled: !_busy,
          onSubmitted: (_) => _open(),
          decoration: InputDecoration(labelText: tr('Senha'), errorText: _error, errorMaxLines: 4),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancelar'))),
          FilledButton(onPressed: _busy ? null : _open, child: Text(tr('Abrir'))),
        ],
      );
}
