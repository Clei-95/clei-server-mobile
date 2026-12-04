import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/core.dart';
import '../core/service_icons.dart';
import '../core/settings.dart';
import '../theme.dart';
import '../widgets/clei_header.dart';
import '../i18n.dart';

/// Escolhe o ícone de um serviço. Devolve o valor para [WebService.icon].
class IconPickerScreen extends StatefulWidget {
  final String current;
  final String name;
  final String url;
  final ServerConfig? server; // null = servidor ainda não salvo (sem "Do site")
  const IconPickerScreen({super.key, required this.current, required this.name, required this.url, this.server});

  @override
  State<IconPickerScreen> createState() => _IconPickerScreenState();
}

class _IconPickerScreenState extends State<IconPickerScreen> {
  final _lib = IconLibrary.instance;
  late final _query = TextEditingController();
  String? _error;
  bool _loadingIndex = false;
  String? _downloading;

  // Do site
  bool _siteBusy = false;
  Uint8List? _site;
  String? _siteError;

  @override
  void initState() {
    super.initState();
    _loadIndex();
  }

  Future<void> _loadIndex({bool refresh = false}) async {
    setState(() {
      _loadingIndex = true;
      _error = null;
    });
    try {
      await _lib.names(refresh: refresh);
      if (_query.text.isEmpty) {
        final port = Uri.tryParse(widget.url)?.hasPort == true ? Uri.parse(widget.url).port : null;
        _query.text = _lib.suggest(widget.name, port: port) ?? widget.name.trim().toLowerCase();
      }
    } catch (e) {
      _error = tr('Não foi possível baixar a lista de ícones ({0}).', [friendlyError(e)]);
    } finally {
      if (mounted) setState(() => _loadingIndex = false);
    }
  }

  Future<void> _pickApp(String n) async {
    setState(() => _downloading = n);
    final f = await _lib.ensure(n);
    if (!mounted) return;
    setState(() => _downloading = null);
    if (f == null) {
      _snack(tr('Não foi possível baixar o ícone "{0}".', [n]));
      return;
    }
    Navigator.pop(context, 'app:$n');
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _fetchSite() async {
    setState(() {
      _siteBusy = true;
      _siteError = null;
      _site = null;
    });
    try {
      final b = await _lib.favicon(widget.server!, widget.url);
      if (b == null) _siteError = tr('O site não oferece um ícone em PNG/ICO.');
      _site = b;
    } catch (e) {
      _siteError = friendlyError(e);
    } finally {
      if (mounted) setState(() => _siteBusy = false);
    }
  }

  Future<void> _useBytes(Uint8List b) async {
    final v = await _lib.saveCustom(b);
    if (mounted) Navigator.pop(context, v);
  }

  Future<void> _gallery() async {
    final r = await FilePicker.pickFiles(type: FileType.image);
    final path = r.isEmpty ? null : r.first.path;
    if (path == null) return;
    final b = await File(path).readAsBytes();
    if (b.length > 4 << 20) {
      _snack(tr('Imagem grande demais (máx. 4 MB).'));
      return;
    }
    try {
      (await ui.instantiateImageCodec(b)).dispose();
    } catch (_) {
      _snack(tr('Formato de imagem não suportado.'));
      return;
    }
    await _useBytes(b);
  }

  Widget _tile({required Widget child, required String label, required VoidCallback onTap, bool selected = false}) =>
      InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: selected ? CleiColors.accent.withValues(alpha: 0.14) : CleiColors.surfaceHigh,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? CleiColors.accent : Colors.transparent, width: 1.5),
          ),
          padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
          child: Column(children: [
            Expanded(child: Center(child: child)),
            const SizedBox(height: 4),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.5, color: CleiColors.muted)),
          ]),
        ),
      );

  Widget _apps() {
    if (_loadingIndex && !_lib.hasIndex) return const Center(child: CircularProgressIndicator());
    if (_error != null && !_lib.hasIndex) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: CleiColors.bad)),
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: _loadIndex, child: Text(tr('Tentar de novo'))),
          ]),
        ),
      );
    }
    final res = _lib.search(_query.text);
    final shown = res.take(150).toList();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: TextField(
          controller: _query,
          autofocus: false,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search_rounded),
            hintText: tr('Buscar (ex.: jellyfin, portainer)'),
            suffixIcon: _query.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() => _query.clear()),
                  ),
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
        child: Row(children: [
          Expanded(
            child: Text(
              res.isEmpty ? tr('Nada encontrado') : tr('{0} ícones · Dashboard Icons', [res.length]),
              style: TextStyle(fontSize: 12, color: CleiColors.muted),
            ),
          ),
          if (_loadingIndex) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
      ),
      Expanded(
        child: GridView.builder(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 92, mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 0.85),
          itemCount: shown.length,
          itemBuilder: (_, i) {
            final n = shown[i];
            final local = _lib.fileFor('app:$n')!;
            return _tile(
              label: n,
              selected: widget.current == 'app:$n',
              onTap: _downloading == null ? () => _pickApp(n) : () {},
              child: _downloading == n
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : local.existsSync()
                      ? Image.file(local, width: 40, height: 40)
                      : Image.network(
                          'https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/${Uri.encodeComponent(n)}.png',
                          width: 40,
                          height: 40,
                          cacheWidth: 120,
                          errorBuilder: (_, _, _) => Icon(Icons.broken_image_outlined, color: CleiColors.muted),
                        ),
            );
          },
        ),
      ),
    ]);
  }

  Widget _fromSite() {
    if (widget.server == null) {
      return _message(Icons.save_outlined, tr('Salve o servidor primeiro: o ícone do site é buscado através dele.'));
    }
    return ListView(padding: const EdgeInsets.all(24), children: [
      Text(tr('Busca o ícone que o próprio site usa (bom para apps seus, como clei-flow). A busca é feita pelo servidor, então nada sai da sua rede.'),
          style: TextStyle(color: CleiColors.muted)),
      const SizedBox(height: 8),
      Text(widget.url, style: TextStyle(fontSize: 12, color: CleiColors.text)),
      const SizedBox(height: 20),
      if (_site != null)
        Center(
          child: Container(
            width: 96,
            height: 96,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: CleiColors.surfaceHigh, borderRadius: BorderRadius.circular(20)),
            child: Image.memory(_site!, fit: BoxFit.contain),
          ),
        ),
      if (_siteError != null)
        Text(_siteError!, textAlign: TextAlign.center, style: TextStyle(color: CleiColors.bad)),
      const SizedBox(height: 20),
      Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [
        OutlinedButton.icon(
          onPressed: _siteBusy ? null : _fetchSite,
          icon: _siteBusy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.travel_explore_rounded),
          label: Text(_site == null ? tr('Buscar ícone do site') : tr('Buscar de novo')),
        ),
        if (_site != null)
          FilledButton.icon(
            onPressed: () => _useBytes(_site!),
            icon: const Icon(Icons.check_rounded),
            label: Text(tr('Usar este')),
          ),
      ]),
    ]);
  }

  Widget _message(IconData icon, String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 40, color: CleiColors.muted),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center, style: TextStyle(color: CleiColors.muted)),
          ]),
        ),
      );

  Widget _galleryTab() => _message(Icons.photo_library_outlined, tr('Use uma imagem do celular (PNG, JPG, WEBP).'));

  Widget _simple() => GridView.count(
        padding: const EdgeInsets.all(16),
        crossAxisCount: 4,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        children: [
          for (final e in serviceIcons.entries)
            _tile(
              label: e.key,
              selected: widget.current == e.key,
              onTap: () => Navigator.pop(context, e.key),
              child: Icon(e.value, size: 30, color: CleiColors.text),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 4,
      child: Builder(builder: (context) {
        return Scaffold(
          appBar: CleiHeader(
            icon: Icons.image_search_rounded,
            iconWidget: ServiceIcon(widget.current, size: 26),
            title: tr('Ícone'),
            subtitle: widget.name.isEmpty ? null : widget.name,
            onClose: () => Navigator.pop(context),
            actions: [
              IconButton(
                tooltip: tr('Atualizar lista'),
                icon: const Icon(Icons.refresh_rounded),
                onPressed: _loadingIndex ? null : () => _loadIndex(refresh: true),
              ),
            ],
            strip: TabBar(
              isScrollable: false,
              labelPadding: EdgeInsets.zero,
              tabs: [Tab(text: tr('Apps')), Tab(text: tr('Do site')), Tab(text: tr('Galeria')), Tab(text: tr('Simples'))],
            ),
            stripHeight: 46,
          ),
          body: TabBarView(children: [
            _apps(),
            _fromSite(),
            Stack(children: [
              _galleryTab(),
              Positioned(
                left: 0,
                right: 0,
                bottom: 40,
                child: Center(
                  child: FilledButton.icon(
                    onPressed: _gallery,
                    icon: const Icon(Icons.photo_library_rounded),
                    label: Text(tr('Escolher imagem')),
                  ),
                ),
              ),
            ]),
            _simple(),
          ]),
        );
      }),
    );
  }
}
