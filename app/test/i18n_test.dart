import 'dart:convert';
import 'dart:io';

import 'package:clei_mobile/i18n.dart';
import 'package:clei_mobile/screens/files/fs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('en.json é um objeto de textos válido', () {
    final m = jsonDecode(File('assets/i18n/en.json').readAsStringSync()) as Map;
    expect(m, isNotEmpty);
    for (final e in m.entries) {
      expect(e.value, isA<String>(), reason: '${e.key}');
      // Placeholders {0}, {1}... precisam ser os mesmos na tradução.
      final ph = RegExp(r'\{\d\}');
      expect(ph.allMatches(e.value).map((x) => x[0]).toSet(), ph.allMatches(e.key).map((x) => x[0]).toSet(),
          reason: '${e.key}');
    }
  });

  test('português: texto do código, vírgula decimal', () async {
    await I18n.load('pt');
    expect(I18n.lang, 'pt');
    expect(I18n.localeTag, 'pt_BR');
    expect(tr('Procurar'), 'Procurar');
    expect(tr('Você está na {0}', ['0.02']), 'Você está na 0.02');
    expect(fmtDecimal(1.25, 1), '1,3');
    expect(fmtSize(512), '512 B');
    expect(fmtSize(1536), '1,5 KB');
    expect(fmtSize(3 << 30), '3,0 GB');
  });

  test('inglês: tradução do JSON, ponto decimal', () async {
    await I18n.load('en');
    expect(I18n.lang, 'en');
    expect(tr('Procurar'), 'Check');
    expect(tr('texto que não existe'), 'texto que não existe');
    expect(fmtDecimal(2.5), '2.5');
    expect(fmtSize(1536), '1.5 KB');
    await I18n.load('pt');
  });
}
