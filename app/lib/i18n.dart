import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart' show MethodChannel, rootBundle;

/// Tradução no estilo gettext: o texto em português fica no código e serve
/// de chave; os outros idiomas ficam em `assets/i18n/<código>.json`
/// ({"texto em português": "tradução"}). Texto sem tradução aparece em
/// português. Para um idioma novo: crie o JSON e adicione em [I18n.languages].
///
/// Variáveis: `tr('Você está na {0}', [versao])`.
String tr(String pt, [List<Object?> args = const []]) {
  var s = I18n._map[pt] ?? pt;
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', '${args[i]}');
  }
  return s;
}

class I18n {
  /// Idiomas com tradução (além do português, que é o texto do código).
  static const languages = {'pt': 'Português', 'en': 'English'};

  static Map<String, String> _map = const {};
  static String _lang = 'pt';

  /// Idioma em uso ('pt', 'en'...).
  static String get lang => _lang;

  /// Código para as APIs de data/número e para o Material.
  static String get localeTag => _lang == 'pt' ? 'pt_BR' : _lang;

  /// [choice]: 'system' segue o celular; qualquer outro idioma não suportado
  /// cai no inglês (o português só quando o sistema estiver em português).
  static Future<void> load(String choice) async {
    var l = choice;
    if (l == 'system' || !languages.containsKey(l)) {
      final sys = PlatformDispatcher.instance.locale.languageCode;
      l = languages.containsKey(sys) ? sys : 'en';
    }
    _lang = l;
    // O lado Android (notificações, alertas em segundo plano) usa o mesmo idioma.
    const MethodChannel('clei/window').invokeMethod('setLanguage', {'lang': l}).catchError((_) => null);
    if (l == 'pt') {
      _map = const {};
      return;
    }
    try {
      final raw = jsonDecode(await rootBundle.loadString('assets/i18n/$l.json')) as Map;
      _map = {for (final e in raw.entries) '${e.key}': '${e.value}'};
    } catch (_) {
      _map = const {};
    }
  }
}

/// Separador decimal do idioma: "1,5" em português, "1.5" em inglês.
extension DecimalSep on String {
  String get dec => I18n.lang == 'pt' ? replaceAll('.', ',') : this;
}

String fmtDecimal(num v, [int digits = 1]) => v.toStringAsFixed(digits).dec;
