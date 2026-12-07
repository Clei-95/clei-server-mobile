import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:xterm/xterm.dart';

import '../screens/files/fs.dart';
import 'core.dart';
import 'settings.dart';

/// Uma sessão SSH com seu terminal. Continua viva quando a tela fecha.
class TermSession {
  final ServerConfig server;
  final int number; // 1, 2, 3... por servidor (para o título da aba)
  final terminal = Terminal(maxLines: 10000);
  final controller = TerminalController();
  int? id; // id da sessão no núcleo Go
  bool connecting = false;
  String? error;
  bool closed = false;

  /// Conexão caiu (não foi o usuário que saiu): reconecta sozinho.
  bool lost = false;
  int _attempt = 0;
  Timer? _retry;

  /// Ctrl "travado" pela barra de teclas (vale para a próxima tecla).
  bool ctrl = false;
  bool alt = false;

  /// Comando digitado assim que conectar (ex.: entrar num container) e rótulo da aba.
  final String? initialCommand;
  final String? label;
  bool _sentInitial = false;

  /// Nome da sessão tmux no servidor (vazio = sem tmux).
  final String tmuxName;

  late final ByteConversionSink _decoder =
      const Utf8Decoder(allowMalformed: true).startChunkedConversion(_TermSink(terminal));

  TermSession(this.server, this.number, {this.initialCommand, this.label, this.tmuxName = ''});

  String get title => label ?? (number == 1 ? server.name : '${server.name} ($number)');
  bool get usesTmux => tmuxName.isNotEmpty;
}

String _tmuxCommand(String name) {
  final n = shQ(name);
  // Sem o tmux instalado, cai num shell comum. O tmux fica com a tela inteira
  // (tela alternativa), sem barra de status e com mouse ligado: arrastar o
  // dedo rola o histórico do próprio tmux. Também remove o ajuste antigo
  // (smcup@) que a versão 0.01.11 deixava no servidor tmux.
  return 'if command -v tmux >/dev/null 2>&1; then '
      r"for i in $(tmux show -s terminal-overrides 2>/dev/null | grep 'smcup@:rmcup@' | "
      r"sed -n 's/^terminal-overrides\[\([0-9]*\)\].*/\1/p' | sort -rn); do "
      r'tmux set -su "terminal-overrides[$i]"; done; '
      'tmux has-session -t $n 2>/dev/null || tmux new-session -d -s $n; '
      'tmux set -t $n mouse on >/dev/null 2>&1; '
      'tmux set -t $n status off >/dev/null 2>&1; '
      'exec tmux attach-session -t $n; '
      r'else exec "${SHELL:-/bin/sh}" -l; fi';
}

/// Guarda as sessões abertas enquanto o app estiver rodando.
class TerminalSessions extends ChangeNotifier with WidgetsBindingObserver {
  TerminalSessions._() {
    CleiCore.instance.events.listen(_onEvent);
    WidgetsBinding.instance.addObserver(this);
  }
  static final instance = TerminalSessions._();

  final _core = CleiCore.instance;
  final List<TermSession> sessions = [];
  bool _askedNotif = false;

  List<TermSession> forServer(ServerConfig s) => sessions.where((x) => x.server.id == s.id).toList();

  TermSession? _byId(int id) {
    for (final s in sessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Voltou para o app: reconecta na hora o que tiver caído.
    if (state == AppLifecycleState.resumed) {
      for (final s in sessions) {
        if (s.lost && !s.connecting) {
          s._retry?.cancel();
          s._attempt = 0;
          connect(s);
        }
      }
    }
  }

  void _syncService() {
    final real = sessions.where((s) => !s.server.isDemo).length; // a demonstração não precisa do serviço
    _core.terminalService(real).catchError((_) {});
    if (real > 0 && !_askedNotif) {
      _askedNotif = true;
      _core.requestNotifications().catchError((_) {});
    }
  }

  void _onEvent(Map e) {
    final id = e['id'];
    if (id is! int) return;
    final s = _byId(id);
    if (s == null) return;
    if (e['type'] == 'term') {
      s._decoder.add(e['data'] as Uint8List);
    } else if (e['type'] == 'termClosed') {
      final reason = '${e['reason']}';
      s.id = null;
      s.closed = true;
      final lost = reason.startsWith('lost:');
      if (lost && AppSettings.instance.autoReconnect) {
        s.lost = true;
        _scheduleRetry(s);
      } else {
        s.lost = false;
        final msg = reason.replaceFirst(RegExp(r'^(exit|lost): '), '');
        s.terminal.write('\r\n\x1b[33m[$msg]\x1b[0m\r\n');
      }
      notifyListeners();
    }
  }

  void _scheduleRetry(TermSession s) {
    s._retry?.cancel();
    final secs = [1, 2, 4, 8, 15, 30][s._attempt.clamp(0, 5)];
    s._attempt++;
    s._retry = Timer(Duration(seconds: secs), () {
      if (sessions.contains(s) && s.lost) connect(s);
    });
  }

  /// Cria uma sessão nova e conecta.
  TermSession open(ServerConfig server, {String? initialCommand, String? label}) {
    final used = forServer(server).map((s) => s.number).toSet();
    var n = 1;
    while (used.contains(n)) {
      n++;
    }
    final s = TermSession(server, n,
        initialCommand: initialCommand, label: label, tmuxName: server.useTmux ? 'clei-$n' : '');
    s.terminal.onOutput = (data) => _input(s, data);
    s.terminal.onResize = (w, h, pw, ph) {
      if (s.id != null) _core.sshResize(s.id!, w, h);
    };
    s.terminal.onBell = () {
      if (AppSettings.instance.bellVibrate) HapticFeedback.vibrate();
    };
    sessions.add(s);
    notifyListeners();
    _syncService();
    connect(s);
    return s;
  }

  Future<void> connect(TermSession s) async {
    if (s.connecting) return;
    s
      ..connecting = true
      ..error = null
      ..closed = false;
    notifyListeners();
    final again = s.lost;
    try {
      final cols = s.terminal.viewWidth > 0 ? s.terminal.viewWidth : 80;
      final rows = s.terminal.viewHeight > 0 ? s.terminal.viewHeight : 24;
      final r = await _core.sshOpen(s.server.sshTarget,
          cols: cols, rows: rows, command: s.usesTmux ? _tmuxCommand(s.tmuxName) : '');
      await AppSettings.instance.trustFingerprint(s.server, r.fingerprint);
      s.id = r.id;
      s.lost = false;
      s._attempt = 0;
      if (s.initialCommand != null && !s._sentInitial) {
        s._sentInitial = true;
        Future.delayed(const Duration(milliseconds: 600), () => sendText(s, '${s.initialCommand}\r'));
      }
    } catch (e) {
      s.closed = true;
      if (again && sessions.contains(s)) {
        // Continua tentando enquanto a aba existir.
        _scheduleRetry(s);
      } else {
        s.error = friendlyError(e);
      }
    } finally {
      s.connecting = false;
      notifyListeners();
    }
  }

  void _input(TermSession s, String data) {
    var bytes = utf8.encode(data);
    if ((s.ctrl || s.alt) && bytes.length == 1) {
      var c = bytes[0];
      if (s.ctrl) {
        if (c >= 0x61 && c <= 0x7a) c -= 0x60; // ctrl + a..z
        if (c >= 0x41 && c <= 0x5a) c -= 0x40; // ctrl + A..Z
        bytes = Uint8List.fromList([c]);
      }
      if (s.alt) bytes = Uint8List.fromList([0x1b, ...bytes]);
      s.ctrl = false;
      s.alt = false;
      notifyListeners();
    }
    send(s, bytes);
  }

  void send(TermSession s, List<int> bytes) {
    if (s.id != null) _core.sshWrite(s.id!, Uint8List.fromList(bytes));
  }

  void sendText(TermSession s, String text) => send(s, utf8.encode(text));

  /// Histórico do tmux (com tmux, o app só guarda a tela atual).
  Future<List<String>> tmuxHistory(TermSession s) async {
    final out = await RemoteFs(s.server).exec('tmux capture-pane -p -J -S -10000 -t ${shQ(s.tmuxName)}');
    return out.split('\n');
  }

  void setModifier(TermSession s, {bool? ctrl, bool? alt}) {
    if (ctrl != null) s.ctrl = ctrl;
    if (alt != null) s.alt = alt;
    notifyListeners();
  }

  /// Pasta atual do shell (só com tmux).
  Future<String?> currentDir(TermSession s) async {
    if (!s.usesTmux) return null;
    try {
      final out = await RemoteFs(s.server).exec("tmux display -p -t ${shQ(s.tmuxName)} '#{pane_current_path}'");
      final p = out.trim();
      return p.startsWith('/') ? p : null;
    } catch (_) {
      return null;
    }
  }

  /// Fecha a aba. Com tmux, também encerra a sessão no servidor.
  void close(TermSession s) {
    s._retry?.cancel();
    s.lost = false;
    if (s.id != null) _core.sshClose(s.id!);
    if (s.usesTmux) {
      RemoteFs(s.server).exec('tmux kill-session -t ${shQ(s.tmuxName)} 2>/dev/null; true').catchError((_) => '');
    }
    sessions.remove(s);
    notifyListeners();
    _syncService();
  }
}

class _TermSink implements Sink<String> {
  final Terminal t;
  _TermSink(this.t);
  @override
  void add(String data) => t.write(data);
  @override
  void close() {}
}
