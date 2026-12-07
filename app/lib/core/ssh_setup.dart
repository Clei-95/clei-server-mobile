import '../screens/files/fs.dart' show shQ;
import 'core.dart';
import 'settings.dart';

/// Gera um par Ed25519 no celular, instala a chave pública no authorized_keys
/// do servidor (entrando com [target]) e testa o login só com a chave nova.
/// Devolve a chave privada e o fingerprint do servidor.
Future<(String key, String fingerprint)> installSshKey(SshTarget target) async {
  final core = CleiCore.instance;
  final (priv, pub) = await core.generateSshKey('${AppSettings.instance.deviceName}@clei-server');
  final q = shQ(pub.trim());
  final r = await core.sftpOpen(target);
  final fp = target.fingerprint.isEmpty ? r.fingerprint : target.fingerprint;
  try {
    await core.sftpExec(
        r.id,
        'umask 077; mkdir -p ~/.ssh && touch ~/.ssh/authorized_keys && chmod 700 ~/.ssh && '
        'chmod 600 ~/.ssh/authorized_keys && (grep -qxF $q ~/.ssh/authorized_keys || echo $q >> ~/.ssh/authorized_keys)');
  } finally {
    core.sftpClose(r.id).catchError((_) {});
  }
  final t = await core.sftpOpen(
      SshTarget(host: target.host, port: target.port, user: target.user, key: priv, fingerprint: fp));
  core.sftpClose(t.id).catchError((_) {});
  return (priv, fp);
}
