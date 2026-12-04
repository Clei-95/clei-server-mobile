import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';

import '../core/core.dart';
import '../core/settings.dart';
import '../theme.dart';
import '../widgets/clei_logo.dart';

class LockScreen extends StatefulWidget {
  final VoidCallback onUnlocked;
  const LockScreen({super.key, required this.onUnlocked});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> with SingleTickerProviderStateMixin {
  final _auth = LocalAuthentication();
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(seconds: 2))..repeat(reverse: true);
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final supported = await _auth.isDeviceSupported();
      if (!supported) {
        setState(() => _error = 'Configure uma digital, rosto ou PIN no aparelho para usar o app.');
        return;
      }
      final ok = await _auth.authenticate(
        localizedReason: 'Desbloquear o Clei Server',
        // Permite PIN/padrão do aparelho como alternativa à biometria.
        biometricOnly: false,
      );
      if (ok) {
        if (await _openVault()) widget.onUnlocked();
      } else {
        setState(() => _error = 'Autenticação cancelada.');
      }
    } catch (e) {
      setState(() => _error = 'Falha na autenticação: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Libera as senhas guardadas no cofre (Keystore). Devolve false se não deu.
  Future<bool> _openVault() async {
    final s = AppSettings.instance;
    if (!s.secretsLocked) return true;
    try {
      await s.unlockSecrets();
      return true;
    } on VaultAuthRequired {
      setState(() => _error = 'As senhas só abrem com digital ou PIN '
          '(o reconhecimento de rosto deste aparelho não vale para o cofre). Tente de novo.');
      return false;
    } catch (e) {
      if (!mounted) return false;
      final reset = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          title: const Text('Não foi possível abrir o cofre'),
          content: Text('As senhas e chaves salvas não puderam ser lidas. Isso acontece quando o '
              'bloqueio de tela do aparelho é removido ou trocado.\n\n($e)\n\n'
              'Você pode continuar e cadastrar as senhas de novo em cada servidor.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Tentar de novo')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continuar sem senhas')),
          ],
        ),
      );
      if (reset == true) {
        await s.resetVault();
        return true;
      }
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: CleiColors.bg,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: _pulse,
                  builder: (_, child) => Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(29),
                      boxShadow: [
                        BoxShadow(
                          color: brandStart.withValues(alpha: 0.22 + 0.22 * _pulse.value),
                          blurRadius: 28 + 18 * _pulse.value,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: child,
                  ),
                  child: const CleiLogo(size: 120),
                ),
                const SizedBox(height: 32),
                Text.rich(
                  TextSpan(children: [
                    const TextSpan(text: 'Clei '),
                    TextSpan(text: 'Server', style: TextStyle(color: CleiColors.accent, fontWeight: FontWeight.w600)),
                  ]),
                  style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: CleiColors.text),
                ),
                const SizedBox(height: 8),
                Text('Seu home-lab, no bolso.', style: TextStyle(color: CleiColors.muted)),
                const SizedBox(height: 40),
                FilledButton.icon(
                  onPressed: _busy ? null : _unlock,
                  icon: const Icon(Icons.fingerprint),
                  label: const Text('Desbloquear'),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: CleiColors.bad)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
