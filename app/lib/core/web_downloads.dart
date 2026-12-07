import 'dart:convert';
import 'dart:io';

import 'core.dart';

/// Pedido de download vindo de uma página aberta no app.
class WebDownload {
  final String url, userAgent, disposition, mime, hint, referer, ext;
  final int view;
  WebDownload(Map e)
      : view = (e['view'] as num).toInt(),
        url = '${e['url']}',
        userAgent = '${e['userAgent'] ?? ''}',
        disposition = '${e['disposition'] ?? ''}',
        mime = '${e['mime'] ?? ''}',
        hint = '${e['hint'] ?? ''}',
        referer = '${e['referer'] ?? ''}',
        ext = '${e['ext'] ?? ''}';

  late final String name = downloadName(url, disposition: disposition, hint: hint, ext: ext);

  /// Baixa e guarda em Downloads/CleiServer. Devolve a URI do arquivo salvo.
  Future<String> save(String transfer) async {
    final core = CleiCore.instance;
    final tmp = await core.tempPath();
    if (url.startsWith('data:')) {
      await File(tmp).writeAsBytes(UriData.parse(url).contentAsBytes());
    } else if (url.startsWith('blob:')) {
      await core.webDownloadBlob(view, url, tmp, transfer);
    } else {
      await core.webDownload(url, tmp, transfer, userAgent: userAgent, referer: referer, mime: mime);
    }
    return core.saveToDownloads(tmp, name);
  }
}

/// Nome do arquivo, na mesma ordem dos navegadores: o que o servidor mandou
/// (Content-Disposition), o `download="nome"` do link e o fim do endereço.
String downloadName(String url, {String disposition = '', String hint = '', String ext = ''}) {
  var n = _fromDisposition(disposition);
  if (n.isEmpty) n = hint;
  if (n.isEmpty && url.startsWith('http')) {
    n = (Uri.tryParse(url)?.path ?? '').split('/').last;
    n = _percent(n) ?? n;
  }
  n = cleanFileName(n);
  if (n.isEmpty) n = 'download';
  if (!n.contains('.') && ext.isNotEmpty) n = '$n.$ext';
  return n;
}

/// O nome vem da página: fica só o nome (sem pastas) e sem caracteres
/// proibidos ou invisíveis (que serviriam para disfarçar a extensão).
String cleanFileName(String n) {
  n = n
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'[\x00-\x1f\x7f\u200e\u200f\u202a-\u202e\u2066-\u2069]'), '')
      .replaceAll(RegExp(r'[:*?"<>|]'), '_')
      .trim()
      .replaceFirst(RegExp(r'^\.+'), '');
  if (n.runes.length <= 120) return n;
  final dot = n.lastIndexOf('.');
  final ext = dot > 0 && n.length - dot <= 12 ? n.substring(dot) : '';
  return String.fromCharCodes(n.runes.take(120 - ext.length)) + ext;
}

String _fromDisposition(String d) {
  // filename*=UTF-8''relat%C3%B3rio.pdf tem preferência sobre filename="..."
  final star = RegExp(r"filename\*\s*=\s*([\w-]+)'[^']*'([^;\s]+)", caseSensitive: false).firstMatch(d);
  if (star != null) {
    final s = _percent(star[2]!, star[1]!.toLowerCase() == 'utf-8' ? utf8 : latin1);
    if (s != null && s.isNotEmpty) return s;
  }
  final m = RegExp(r'filename\s*=\s*(?:"((?:\\.|[^"\\])*)"|([^;]+))', caseSensitive: false).firstMatch(d);
  if (m == null) return '';
  var n = m[1]?.replaceAllMapped(RegExp(r'\\(.)'), (x) => x[1]!) ?? m[2]!.trim();
  // Alguns servidores mandam UTF-8 direto no cabeçalho, que chega lido como Latin-1.
  try {
    n = utf8.decode(latin1.encode(n));
  } catch (_) {}
  return _percent(n) ?? n;
}

String? _percent(String s, [Encoding enc = utf8]) {
  if (!RegExp(r'%[0-9a-fA-F]{2}').hasMatch(s)) return s;
  try {
    return Uri.decodeQueryComponent(s.replaceAll('+', '%2B'), encoding: enc);
  } catch (_) {
    return null;
  }
}
