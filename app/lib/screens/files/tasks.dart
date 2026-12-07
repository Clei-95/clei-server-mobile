import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/core.dart';
import 'fs.dart';
import '../../i18n.dart';

/// Uma operação demorada (copiar, mover, compactar...) rodando em segundo plano.
class FileTask {
  static int _seq = 0;
  final int id = ++_seq;
  final String title;
  String detail = '';
  double? progress; // 0..1; null = indeterminado
  bool done = false;
  String? error;
  final Set<String> touched; // chaves "fs|pasta" a atualizar no fim
  FileTask(this.title, this.touched);

  // Bytes do arquivo atual e velocidade (média suavizada, bytes/s).
  int doneBytes = 0, totalBytes = 0;
  double speed = 0;
  int _lastBytes = 0;
  DateTime _lastAt = DateTime.now();
  bool cancelled = false;
  bool announced = false; // a própria tarefa já avisou o fim (ex.: "Salvo em Downloads")
  DateTime _notifAt = DateTime(2000);

  String get transferId => 'task:$id';
  bool get canCancel => !done && !cancelled && (totalBytes > 0 || doneBytes > 0);

  void _bytes(int done, int total) {
    final now = DateTime.now();
    if (done < _lastBytes) _lastBytes = 0; // começou outro arquivo
    final dt = now.difference(_lastAt).inMilliseconds;
    if (dt >= 300) {
      final inst = (done - _lastBytes) * 1000 / dt;
      speed = speed == 0 ? inst : speed * 0.6 + inst * 0.4;
      _lastBytes = done;
      _lastAt = now;
    }
    doneBytes = done;
    totalBytes = total;
  }

  /// "12,3 MB de 40 MB · 2,1 MB/s"
  String get bytesText {
    if (totalBytes <= 0 && doneBytes <= 0) return '';
    // Páginas web nem sempre informam o tamanho total.
    final s = totalBytes <= 0 ? fmtSize(doneBytes) : tr('{0} de {1}', [fmtSize(doneBytes), fmtSize(totalBytes)]);
    return speed > 0 && !done ? '$s · ${fmtSize(speed.round())}/s' : s;
  }

  String get percentText => progress == null ? '' : '${(progress! * 100).round()}%';
}

/// Fila de tarefas visível no menu lateral do explorador.
class FileTasks extends ChangeNotifier {
  FileTasks._() {
    CleiCore.instance.events.listen((e) {
      if (e['type'] != 'progress') return;
      final tr = '${e['transfer']}';
      if (!tr.startsWith('task:')) return;
      final id = int.tryParse(tr.substring(5));
      final t = tasks.where((x) => x.id == id).firstOrNull;
      if (t == null) return;
      final total = (e['total'] as num).toInt();
      final done = (e['done'] as num).toInt();
      t._bytes(done, total);
      t.progress = total > 0 ? done / total : null;
      _throttledNotify();
    });
  }
  static final instance = FileTasks._();

  final List<FileTask> tasks = [];
  final _finished = StreamController<FileTask>.broadcast();
  Stream<FileTask> get finished => _finished.stream;
  Timer? _tick;

  int get running => tasks.where((t) => !t.done).length;

  void _throttledNotify() {
    _tick ??= Timer(const Duration(milliseconds: 150), () {
      _tick = null;
      notifyListeners();
      _notifyAndroid();
    });
  }

  bool _askedNotif = false;

  /// Notificação do Android com a barra de progresso (no máximo ~1 por segundo por tarefa).
  void _notifyAndroid({FileTask? only}) {
    final core = CleiCore.instance;
    for (final t in only != null ? [only] : tasks.where((t) => !t.done)) {
      final now = DateTime.now();
      if (!t.done && now.difference(t._notifAt).inMilliseconds < 900) continue;
      t._notifAt = now;
      final text = t.done
          ? (t.cancelled ? tr('Cancelado') : (t.error ?? tr('Concluído')))
          : [t.detail, t.bytesText].where((x) => x.isNotEmpty).join(' · ');
      core
          .taskNotify(t.id, t.title, text, t.progress == null ? -1 : (t.progress! * 100).round(),
              done: t.done, error: t.error != null && !t.cancelled)
          .catchError((_) {});
    }
  }

  /// Cancela a transferência em andamento (o arquivo parcial é apagado).
  void cancel(FileTask t) {
    if (t.done) return;
    t.cancelled = true;
    CleiCore.instance.cancelTransfer(t.transferId).catchError((_) {});
    notifyListeners();
  }

  void update() => _throttledNotify();

  /// Roda [body] como tarefa. Erros ficam registrados na própria tarefa.
  FileTask run(String title, Set<String> touched, Future<void> Function(FileTask t) body) {
    final t = FileTask(title, touched);
    tasks.insert(0, t);
    notifyListeners();
    if (!_askedNotif) {
      _askedNotif = true;
      CleiCore.instance.requestNotifications().catchError((_) {});
    }
    () async {
      try {
        await body(t);
        if (t.cancelled) t.error = tr('Cancelado');
      } catch (e) {
        t.error = t.cancelled ? tr('Cancelado') : friendlyError(e);
      }
      t.done = true;
      t.progress = 1;
      notifyListeners();
      _notifyAndroid(only: t);
      _finished.add(t);
    }();
    return t;
  }

  void clearFinished() {
    tasks.removeWhere((t) => t.done);
    notifyListeners();
  }
}

/// Nome livre na pasta: "foto (cópia).jpg", "foto (cópia 2).jpg"...
String freeName(String name, Set<String> taken) {
  if (!taken.contains(name)) return name;
  final dot = name.lastIndexOf('.');
  final base = dot > 0 ? name.substring(0, dot) : name;
  final ext = dot > 0 ? name.substring(dot) : '';
  var n = 1;
  var c = tr('{0} (cópia){1}', [base, ext]);
  while (taken.contains(c)) {
    n++;
    c = tr('{0} (cópia {1}){2}', [base, n, ext]);
  }
  return c;
}

/// Copia ou move [items] de [src] para a pasta [dstDir] de [dst]
/// (mesmo servidor, celular ↔ servidor ou entre servidores).
Future<void> transferItems(FileTask t, Fs src, List<RemoteFile> items, Fs dst, String dstDir, {required bool move}) async {
  final core = CleiCore.instance;
  final same = src.key == dst.key;
  final taken = (await dst.list(dstDir)).map((f) => f.name).toSet();
  var i = 0;

  Future<void> crossFile(String from, String to) async {
    t.progress = 0;
    FileTasks.instance.update();
    if (src is RemoteFs && dst.isLocal) {
      await src.use((id) => core.sftpDownload(id, from, to, t.transferId));
    } else if (src.isLocal && dst is RemoteFs) {
      await dst.use((id) => core.sftpUpload(id, from, to, t.transferId));
    } else if (src is RemoteFs && dst is RemoteFs) {
      final tmp = await core.cacheFilePath(baseName(from));
      try {
        await src.use((id) => core.sftpDownload(id, from, tmp, t.transferId));
        await dst.use((id) => core.sftpUpload(id, tmp, to, t.transferId));
      } finally {
        File(tmp).delete().catchError((_) => File(tmp));
      }
    }
  }

  Future<void> crossCopy(RemoteFile f, String to) async {
    if (!f.dir) {
      t.detail = f.name;
      await crossFile(f.path, to);
      return;
    }
    try {
      await dst.mkdir(to);
    } catch (_) {} // já existe
    for (final c in await src.list(f.path)) {
      await crossCopy(c, joinPath(to, c.name));
    }
  }

  for (final f in items) {
    i++;
    t.detail = tr('{0} ({1} de {2})', [f.name, i, items.length]);
    FileTasks.instance.update();
    if (same && f.dir && (dstDir == f.path || dstDir.startsWith('${f.path}/'))) {
      throw Exception(tr('não dá para colocar uma pasta dentro dela mesma'));
    }
    var name = f.name;
    if (same && dirOf(f.path) == dstDir) {
      if (move) continue; // mover para a mesma pasta: nada a fazer
      name = freeName(name, taken);
    } else if (taken.contains(name) && !move) {
      name = freeName(name, taken);
    }
    taken.add(name);
    final to = joinPath(dstDir, name);
    if (same) {
      move ? await dst.move(f.path, to) : await dst.copy(f.path, to);
    } else {
      await crossCopy(f, to);
      if (move) await src.delete(f);
    }
  }
}
