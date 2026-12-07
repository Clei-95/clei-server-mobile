import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../core/core.dart';
import '../core/service_icons.dart';
import '../core/settings.dart';
import '../core/web_downloads.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';
import '../widgets/task_banner.dart';
import 'files/tasks.dart';
import '../i18n.dart';

/// User-agent de Chrome desktop (Linux) para o modo "versão desktop".
const _desktopUA =
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36';

/// Força um viewport largo e reduz o zoom para caber na tela (como o
/// "site para computador" do Chrome).
const _desktopViewportJs = '''
(function(){
  var w = 1280;
  var m = document.querySelector('meta[name="viewport"]');
  if (!m) { m = document.createElement('meta'); m.name = 'viewport'; document.head.appendChild(m); }
  var s = Math.max(0.1, Math.min(1, window.screen.width / w));
  m.setAttribute('content', 'width=' + w + ', initial-scale=' + s + ', minimum-scale=0.1, maximum-scale=5, user-scalable=yes');
})();
''';

/// Abre um serviço web (Portainer, etc.) através do proxy local do núcleo.
class WebScreen extends StatefulWidget {
  final WebService service;
  final bool direct; // endereço local (ex.: túnel SSH): abre sem o proxy da tailnet
  const WebScreen({super.key, required this.service, this.direct = false});
  @override
  State<WebScreen> createState() => _WebScreenState();
}

class _WebScreenState extends State<WebScreen> {
  final _core = CleiCore.instance;
  WebViewController? _web;
  String? _proxyUrl;
  String? _error;
  int _progress = 0;
  bool _canGoBack = false;
  bool _canGoForward = false;
  late bool _desktop = widget.service.desktop;
  StreamSubscription<Map>? _events;
  final _downloads = <int, Future<void>>{}; // id da tarefa -> fim

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final url = widget.direct
          ? widget.service.url
          : await _core.startWebProxy(widget.service.url, insecure: widget.service.insecure);
      _proxyUrl = url;
      final c = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(CleiColors.bg)
        ..enableZoom(true);
      await c.setNavigationDelegate(NavigationDelegate(
          onProgress: (p) => setState(() => _progress = p),
          onPageFinished: (_) async {
            if (_desktop) await _web?.runJavaScript(_desktopViewportJs);
            await _updateNav();
          },
          onUrlChange: (_) => _updateNav(),
          onWebResourceError: (e) {
            if (e.isForMainFrame ?? false) setState(() => _error = e.description);
          },
        ));
      if (!mounted) return;
      await _enableFiles(c);
      if (!mounted) return;
      _web = c;
      await _applyMode();
      await c.loadRequest(Uri.parse(url));
      setState(() {});
    } catch (e) {
      setState(() => _error = friendlyError(e));
    }
  }

  /// Downloads e envio de arquivos. Vem depois do NavigationDelegate, que
  /// também registra um receptor de downloads (que só os ignora).
  Future<void> _enableFiles(WebViewController c) async {
    final p = c.platform;
    if (p is! AndroidWebViewController) return;
    final view = p.webViewIdentifier;
    _events = _core.events.listen((e) {
      if (e['type'] == 'webDownload' && e['view'] == view) _download(WebDownload(e));
    });
    await _core.webAttach(view);
    await p.setOnShowFileSelector((params) async {
      try {
        return await _core.webPickFiles(params.acceptTypes, multiple: params.mode == FileSelectorMode.openMultiple);
      } catch (e) {
        _snack(friendlyError(e));
        return const []; // sem resposta, a página não abriria mais o seletor
      }
    });
  }

  void _download(WebDownload d) {
    final end = Completer<void>();
    final t = FileTasks.instance.run(tr('Baixar {0}', [d.name]), {}, (t) async {
      try {
        final uri = await d.save(t.transferId);
        t.announced = mounted;
        _snack(tr('Salvo em Downloads/CleiServer/{0}', [d.name]),
            action: SnackBarAction(label: tr('Abrir'), onPressed: () => _core.openFile(uri, d.name)));
      } catch (e) {
        if (!t.cancelled) _snack(friendlyError(e));
        rethrow;
      } finally {
        end.complete();
      }
    });
    setState(() => _downloads[t.id] = end.future);
  }

  void _snack(String text, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), action: action));
  }

  Future<void> _updateNav() async {
    final back = await _web?.canGoBack() ?? false;
    final fwd = await _web?.canGoForward() ?? false;
    if (mounted) {
      setState(() {
        _canGoBack = back;
        _canGoForward = fwd;
      });
    }
  }

  String get _subtitle {
    final u = Uri.tryParse(widget.service.url);
    if (u == null) return widget.service.url;
    return u.hasPort ? '${u.host}:${u.port}' : u.host;
  }

  Future<void> _applyMode() async {
    final c = _web;
    if (c == null) return;
    await c.setUserAgent(_desktop ? _desktopUA : null);
    final p = c.platform;
    if (p is AndroidWebViewController) {
      await p.setUseWideViewPort(_desktop);
    }
  }

  Future<void> _toggleDesktop() async {
    setState(() => _desktop = !_desktop);
    widget.service.desktop = _desktop;
    AppSettings.instance.save();
    await _applyMode();
    await _web?.reload();
  }

  @override
  void dispose() {
    _events?.cancel();
    final url = _proxyUrl;
    if (url != null && !widget.direct) {
      // Downloads em andamento continuam com a página fechada e precisam do proxy.
      Future.wait(_downloads.values).whenComplete(() => _core.stopWebProxy(url));
    }
    super.dispose();
  }

  void _close() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // "Voltar" do sistema navega no histórico da página; o X fecha direto.
        if (_web != null && await _web!.canGoBack()) {
          _web!.goBack();
        } else if (mounted) {
          _close();
        }
      },
      child: Scaffold(
        appBar: CleiHeader(
          icon: serviceIcons[widget.service.icon] ?? Icons.public,
          iconWidget: IconLibrary.instance.fileFor(widget.service.icon) == null
              ? null
              : ServiceIcon(widget.service.icon, size: 30),
          title: widget.service.name,
          subtitle: _subtitle,
          onClose: _close,
          progress: _web != null && _progress < 100 ? _progress / 100 : null,
          strip: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            StripButton(Icons.arrow_back_rounded,
                tooltip: tr('Página anterior'), onPressed: _canGoBack ? () => _web?.goBack() : null),
            StripButton(Icons.arrow_forward_rounded,
                tooltip: tr('Próxima página'), onPressed: _canGoForward ? () => _web?.goForward() : null),
            StripButton(Icons.refresh_rounded, tooltip: tr('Recarregar'), onPressed: () => _web?.reload()),
            StripButton(Icons.desktop_windows_outlined,
                tooltip: tr('Versão desktop'), active: _desktop, onPressed: _toggleDesktop),
            StripButton(Icons.home_outlined,
                tooltip: tr('Página inicial'),
                onPressed: _proxyUrl == null ? null : () => _web?.loadRequest(Uri.parse(_proxyUrl!))),
          ]),
        ),
        body: _error != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(tr('Não foi possível abrir {0}:\n{1}', [widget.service.name, _error]),
                      textAlign: TextAlign.center, style: TextStyle(color: CleiColors.bad)),
                ),
              )
            : _web == null
                ? const Center(child: CircularProgressIndicator())
                : Column(children: [
                    Expanded(child: WebViewWidget(controller: _web!)),
                    TaskBanner(tasks: FileTasks.instance, where: (t) => _downloads.containsKey(t.id)),
                  ]),
      ),
    );
  }
}
