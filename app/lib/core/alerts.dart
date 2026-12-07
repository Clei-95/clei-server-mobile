import 'dart:convert';
import 'dart:math';

import '../screens/files/fs.dart';
import '../i18n.dart';
import 'core.dart';
import 'settings.dart';

/// Um alerta recebido do servidor.
class ServerAlert {
  final String id, title, message;
  final int priority;
  final DateTime time;
  ServerAlert(this.id, this.title, this.message, this.priority, this.time);
}

/// Alertas dos servidores: um ntfy (container) recebe as mensagens de um
/// script que o cron roda a cada 5 min; o app lê pela tailnet, inclusive em
/// segundo plano (AlertsWorker no Android).
class ServerAlerts {
  static const _image = 'binwiederhier/ntfy';
  static const _container = 'clei-ntfy';
  static const _dir = r'$HOME/.local/share/clei';

  static String url(ServerConfig s) => 'http://${s.host}:${s.alertPort}/${s.alertTopic}';

  /// Passa para o Android a lista de servidores com alertas (sem senhas).
  static Future<void> sync() async {
    final list = AppSettings.instance.servers.where((s) => s.alertTopic.isNotEmpty && !s.isDemo);
    final st = AppSettings.instance;
    await CleiCore.instance.alertsConfig(jsonEncode({
      'tailscale': st.useTailscale,
      'localHosts': [for (final s in st.servers) if (s.localAddress.isNotEmpty) s.localAddress],
      'servers': [
        for (final s in list) {'id': s.id, 'name': s.name, 'url': url(s), 'local': s.network == 'local'},
      ],
    }));
  }

  /// Instala (ou atualiza) o ntfy e o script de verificação no servidor.
  static Future<void> install(ServerConfig s) async {
    final fs = RemoteFs(s);
    if (s.alertTopic.isEmpty) {
      final r = Random.secure();
      s.alertTopic = 'clei-${List.generate(20, (_) => 'abcdefghijkmnpqrstuvwxyz23456789'[r.nextInt(32)]).join()}';
    }
    // 1) ntfy (só cria se não existir).
    await fs.exec('command -v docker >/dev/null || { echo "${tr('Docker não encontrado no servidor')}"; exit 1; }; '
        'docker inspect $_container >/dev/null 2>&1 || '
        'docker run -d --name $_container --restart unless-stopped -p ${s.alertPort}:80 '
        '-v clei-ntfy-cache:/var/cache/ntfy $_image serve --cache-file /var/cache/ntfy/cache.db '
        '--cache-duration 48h >/dev/null');
    // 2) Script + cron do usuário (sem sudo).
    final script = base64.encode(utf8.encode(_script(s)));
    await fs.exec('mkdir -p "$_dir" && echo $script | base64 -d > "$_dir/alerts.sh" && chmod 700 "$_dir/alerts.sh" && '
        '(crontab -l 2>/dev/null | grep -v "clei/alerts.sh"; '
        'echo "*/5 * * * * $_dir/alerts.sh >/dev/null 2>&1") | crontab -');
    await AppSettings.instance.save();
    await sync();
    // 3) Espera o ntfy subir e manda um teste.
    for (var i = 0; i < 10; i++) {
      try {
        await fs.exec('curl -sf -m 3 http://127.0.0.1:${s.alertPort}/v1/health >/dev/null');
        break;
      } catch (_) {
        await Future.delayed(const Duration(seconds: 2));
      }
    }
    await test(s);
  }

  static Future<void> test(ServerConfig s) => RemoteFs(s).exec('"$_dir/alerts.sh" test');

  /// Roda a verificação agora (em vez de esperar o cron).
  static Future<void> runNow(ServerConfig s) => RemoteFs(s).exec('"$_dir/alerts.sh"');

  static Future<void> uninstall(ServerConfig s) async {
    await RemoteFs(s).exec('docker rm -f $_container >/dev/null 2>&1; docker volume rm clei-ntfy-cache >/dev/null 2>&1; '
        '(crontab -l 2>/dev/null | grep -v "clei/alerts.sh") | crontab -; '
        'rm -f "$_dir/alerts.sh" "$_dir/alerts.state" "$_dir/alerts.running"; true');
    s.alertTopic = '';
    await AppSettings.instance.save();
    await sync();
  }

  /// Alertas das últimas 48 h (pela tailnet).
  static Future<List<ServerAlert>> recent(ServerConfig s) async {
    final body = await CleiCore.instance.httpGet('${url(s)}/json?poll=1&since=48h');
    final out = <ServerAlert>[];
    for (final l in const LineSplitter().convert(body)) {
      if (l.trim().isEmpty) continue;
      final m = jsonDecode(l) as Map;
      if (m['event'] != 'message') continue;
      out.add(ServerAlert('${m['id']}', '${m['title'] ?? ''}', '${m['message'] ?? ''}', (m['priority'] as num?)?.toInt() ?? 3,
          DateTime.fromMillisecondsSinceEpoch(((m['time'] as num?) ?? 0).toInt() * 1000)));
    }
    return out.reversed.toList();
  }

  /// Textos do script no idioma do app (o script é gerado em português).
  static const _scriptEn = {
    'Alertas ativos em \$HOST': 'Alerts active on \$HOST',
    'Você vai receber um aviso quando algo precisar de atenção.': "You'll get a notification when something needs attention.",
    'print \$1" de "\$2': 'print \$1" of "\$2',
    'Disco \$mnt em \$pct%': 'Disk \$mnt at \$pct%',
    '\$info usados em \$HOST': '\$info used on \$HOST',
    'Memória em \$memp%': 'Memory at \$memp%',
    'Pouca RAM livre em \$HOST': 'Low free RAM on \$HOST',
    'Container \$name reiniciando': 'Container \$name restarting',
    'Está em loop de reinício em \$HOST': 'Stuck in a restart loop on \$HOST',
    'Container \$name parou': 'Container \$name stopped',
    'Saiu com código \$code em \$HOST': 'Exited with code \$code on \$HOST',
    'Disco \${key#disk:} normalizado': 'Disk \${key#disk:} back to normal',
    'Uso abaixo de \$DISK% em \$HOST': 'Usage below \$DISK% on \$HOST',
    'Memória normalizada': 'Memory back to normal',
    'RAM abaixo de \$MEM% em \$HOST': 'RAM below \$MEM% on \$HOST',
    'Container \${n%:restarting} estável': 'Container \${n%:restarting} stable',
    'Parou de reiniciar em \$HOST': 'Stopped restarting on \$HOST',
    'Container \$n voltou': 'Container \$n is back',
    'Rodando de novo em \$HOST': 'Running again on \$HOST',
  };

  static String _script(ServerConfig s) {
    var t = _scriptPt(s);
    if (I18n.lang != 'pt') {
      for (final e in _scriptEn.entries) {
        t = t.replaceAll(e.key, e.value);
      }
    }
    return t;
  }

  static String _scriptPt(ServerConfig s) => r'''#!/bin/bash
# Alertas do Clei Server (gerado pelo app; o cron roda a cada 5 min).
URL="http://127.0.0.1:__PORT__/__TOPIC__"
DISK=__DISK__
MEM=__MEM__
CONT=__CONT__
DIR="$HOME/.local/share/clei"
STATE="$DIR/alerts.state"
NEW="$STATE.new"
RUN="$DIR/alerts.running"
HOST="$(hostname)"

send() { # titulo mensagem prioridade tags
  curl -s -m 10 -H "Title: $1" -H "Priority: $3" -H "Tags: $4" --data-binary "$2" "$URL" >/dev/null
}

if [ "$1" = "test" ]; then
  send "Alertas ativos em $HOST" "Você vai receber um aviso quando algo precisar de atenção." default white_check_mark
  exit 0
fi

touch "$STATE" "$RUN"
: > "$NEW"

alert() { # chave titulo mensagem
  echo "$1" >> "$NEW"
  grep -qxF "$1" "$STATE" || send "$2" "$3" high warning
}

# Discos
while read -r pct mnt; do
  [ -z "$pct" ] && continue
  if [ "$pct" -ge "$DISK" ]; then
    info=$(df -h --output=used,size "$mnt" | tail -1 | awk '{print $1" de "$2}')
    alert "disk:$mnt" "Disco $mnt em $pct%" "$info usados em $HOST"
  fi
done < <(df -P -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs 2>/dev/null | awk 'NR>1 {gsub("%","",$5); print $5, $6}')

# Memória
memp=$(awk '/MemTotal/{t=$2} /MemAvailable/{a=$2} END{print int((t-a)*100/t)}' /proc/meminfo)
if [ "$memp" -ge "$MEM" ]; then
  alert "mem" "Memória em $memp%" "Pouca RAM livre em $HOST"
fi

# Containers
if [ "$CONT" = 1 ] && command -v docker >/dev/null 2>&1; then
  running_now=""
  while read -r name state; do
    [ -z "$name" ] && continue
    case "$state" in
      running) running_now="$running_now$name"$'\n' ;;
      restarting) alert "ct:$name:restarting" "Container $name reiniciando" "Está em loop de reinício em $HOST" ;;
      exited|dead)
        if grep -qxF "$name" "$RUN" || grep -qxF "ct:$name:exited" "$STATE"; then
          code=$(docker inspect -f '{{.State.ExitCode}}' "$name" 2>/dev/null)
          # 0 e 143 = parada normal (docker stop): não é problema.
          if [ "$code" != 0 ] && [ "$code" != 143 ]; then
            alert "ct:$name:exited" "Container $name parou" "Saiu com código $code em $HOST"
          fi
        fi ;;
    esac
  done < <(docker ps -a --format '{{.Names}} {{.State}}' 2>/dev/null)
  printf '%s' "$running_now" > "$RUN"
fi

# O que estava em alerta e normalizou
while read -r key; do
  [ -z "$key" ] && continue
  grep -qxF "$key" "$NEW" && continue
  case "$key" in
    disk:*) send "Disco ${key#disk:} normalizado" "Uso abaixo de $DISK% em $HOST" low white_check_mark ;;
    mem) send "Memória normalizada" "RAM abaixo de $MEM% em $HOST" low white_check_mark ;;
    ct:*:restarting) n=${key#ct:}; send "Container ${n%:restarting} estável" "Parou de reiniciar em $HOST" low white_check_mark ;;
    ct:*:exited) n=${key#ct:}; n=${n%:exited}
      if docker inspect -f '{{.State.Running}}' "$n" 2>/dev/null | grep -q true; then
        send "Container $n voltou" "Rodando de novo em $HOST" low white_check_mark
      fi ;;
  esac
done < "$STATE"
mv "$NEW" "$STATE"
'''
      .replaceAll('__PORT__', '${s.alertPort}')
      .replaceAll('__TOPIC__', s.alertTopic)
      .replaceAll('__DISK__', '${s.alertDisk}')
      .replaceAll('__MEM__', '${s.alertMem}')
      .replaceAll('__CONT__', s.alertContainers ? '1' : '0');
}
