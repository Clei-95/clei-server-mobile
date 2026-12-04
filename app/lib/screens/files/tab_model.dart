import 'package:flutter/foundation.dart';

import '../../core/core.dart';
import '../../core/settings.dart';
import 'fs.dart';

/// Estado de uma aba do explorador: um local (servidor ou celular) + pasta.
class ExplorerTab extends ChangeNotifier {
  final Fs fs;
  String path;
  List<RemoteFile> all = [];
  bool loading = false;
  Object? error;
  final Set<String> selected = {};
  List<int> space = const [];
  bool _started = false;

  ExplorerTab(this.fs, this.path);

  bool get selecting => selected.isNotEmpty;
  String get title => path == '/' ? '/' : baseName(path);
  bool get needsPermission => error is StoragePermissionError;

  Map<String, String> toJson() => {'fs': fs.key, 'path': path};

  /// Carrega na primeira vez que a aba aparece.
  void ensureStarted() {
    if (_started) return;
    _started = true;
    start();
  }

  Future<void> start() async {
    if (path.isEmpty) {
      try {
        path = await fs.home();
      } catch (e) {
        error = e;
        notifyListeners();
        return;
      }
    }
    final ok = await cd(path, quiet: true);
    if (!ok && !needsPermission) {
      try {
        await cd(await fs.home());
      } catch (_) {}
    }
  }

  /// Abre [p]. Devolve false se falhou (o erro fica em [error]).
  Future<bool> cd(String p, {bool quiet = false}) async {
    loading = true;
    notifyListeners();
    try {
      final list = await fs.list(p);
      final changed = p != path;
      path = p;
      all = list;
      error = null;
      selected.clear();
      if (changed || space.isEmpty) _loadSpace();
      _remember();
      return true;
    } catch (e) {
      if (!quiet || all.isEmpty) error = e;
      return false;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> refresh() => cd(path);

  Future<void> _loadSpace() async {
    space = await fs.space(path);
    notifyListeners();
  }

  void _remember() {
    final f = fs;
    if (f is RemoteFs && f.server.lastPath != path) {
      f.server.lastPath = path;
      AppSettings.instance.save();
    }
  }

  List<RemoteFile> visible(bool hidden, String sort) {
    final l = all.where((f) => hidden || !f.name.startsWith('.')).toList();
    int cmp(RemoteFile a, RemoteFile b) => switch (sort) {
          'date' => b.modTime.compareTo(a.modTime),
          'size' => b.size.compareTo(a.size),
          _ => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        };
    l.sort((a, b) => a.dir != b.dir ? (a.dir ? -1 : 1) : cmp(a, b));
    return l;
  }

  List<RemoteFile> get selectedFiles => all.where((f) => selected.contains(f.path)).toList();

  void toggle(RemoteFile f) {
    if (!selected.remove(f.path)) selected.add(f.path);
    notifyListeners();
  }

  void selectAll(Iterable<RemoteFile> files) {
    selected.addAll(files.map((f) => f.path));
    notifyListeners();
  }

  void clearSelection() {
    selected.clear();
    notifyListeners();
  }
}
