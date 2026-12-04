import 'package:flutter/material.dart';

import 'i18n.dart';

/// Uma tecla da barra do terminal.
class TermKey {
  final String id;
  final String? label;
  final IconData? icon;
  final String seq; // vazio para modificadores (ctrl/alt)
  final String _desc;
  String get desc => tr(_desc);
  const TermKey(this.id, this._desc, {this.label, this.icon, this.seq = ''});
  bool get isModifier => id == 'ctrl' || id == 'alt';
}

const termKeys = <TermKey>[
  TermKey('esc', 'Esc', label: 'Esc', seq: '\x1b'),
  TermKey('ctrl', 'Ctrl (próxima tecla)', label: 'Ctrl'),
  TermKey('alt', 'Alt (próxima tecla)', label: 'Alt'),
  TermKey('tab', 'Tab', icon: Icons.keyboard_tab_rounded, seq: '\t'),
  TermKey('up', 'Seta para cima', icon: Icons.keyboard_arrow_up_rounded, seq: '\x1b[A'),
  TermKey('down', 'Seta para baixo', icon: Icons.keyboard_arrow_down_rounded, seq: '\x1b[B'),
  TermKey('left', 'Seta para a esquerda', icon: Icons.keyboard_arrow_left_rounded, seq: '\x1b[D'),
  TermKey('right', 'Seta para a direita', icon: Icons.keyboard_arrow_right_rounded, seq: '\x1b[C'),
  TermKey('/', 'Barra', label: '/', seq: '/'),
  TermKey('-', 'Hífen', label: '-', seq: '-'),
  TermKey('|', 'Pipe', label: '|', seq: '|'),
  TermKey('~', 'Til', label: '~', seq: '~'),
  TermKey('*', 'Asterisco', label: '*', seq: '*'),
  TermKey('\$', 'Cifrão', label: '\$', seq: '\$'),
  TermKey('&', 'E comercial', label: '&', seq: '&'),
  TermKey('>', 'Maior que', label: '>', seq: '>'),
  TermKey('<', 'Menor que', label: '<', seq: '<'),
  TermKey('_', 'Sublinhado', label: '_', seq: '_'),
  TermKey('=', 'Igual', label: '=', seq: '='),
  TermKey(':', 'Dois-pontos', label: ':', seq: ':'),
  TermKey(';', 'Ponto e vírgula', label: ';', seq: ';'),
  TermKey('"', 'Aspas', label: '"', seq: '"'),
  TermKey("'", 'Apóstrofo', label: "'", seq: "'"),
  TermKey('`', 'Crase', label: '`', seq: '`'),
  TermKey('\\', 'Barra invertida', label: '\\', seq: '\\'),
  TermKey('{', 'Chave {', label: '{', seq: '{'),
  TermKey('}', 'Chave }', label: '}', seq: '}'),
  TermKey('[', 'Colchete [', label: '[', seq: '['),
  TermKey(']', 'Colchete ]', label: ']', seq: ']'),
  TermKey('home', 'Home', label: 'Home', seq: '\x1b[H'),
  TermKey('end', 'End', label: 'End', seq: '\x1b[F'),
  TermKey('pgup', 'Page Up', label: 'PgUp', seq: '\x1b[5~'),
  TermKey('pgdn', 'Page Down', label: 'PgDn', seq: '\x1b[6~'),
  TermKey('del', 'Delete', label: 'Del', seq: '\x1b[3~'),
  TermKey('ins', 'Insert', label: 'Ins', seq: '\x1b[2~'),
  TermKey('^c', 'Ctrl+C (interromper)', label: '^C', seq: '\x03'),
  TermKey('^d', 'Ctrl+D (sair)', label: '^D', seq: '\x04'),
  TermKey('^z', 'Ctrl+Z (suspender)', label: '^Z', seq: '\x1a'),
  TermKey('^l', 'Ctrl+L (limpar)', label: '^L', seq: '\x0c'),
  TermKey('^r', 'Ctrl+R (buscar histórico)', label: '^R', seq: '\x12'),
  TermKey('^a', 'Ctrl+A (início da linha)', label: '^A', seq: '\x01'),
  TermKey('^e', 'Ctrl+E (fim da linha)', label: '^E', seq: '\x05'),
  TermKey('^b', 'Ctrl+B (prefixo do tmux)', label: '^B', seq: '\x02'),
  TermKey('f1', 'F1', label: 'F1', seq: '\x1bOP'),
  TermKey('f2', 'F2', label: 'F2', seq: '\x1bOQ'),
  TermKey('f3', 'F3', label: 'F3', seq: '\x1bOR'),
  TermKey('f4', 'F4', label: 'F4', seq: '\x1bOS'),
  TermKey('f5', 'F5', label: 'F5', seq: '\x1b[15~'),
  TermKey('f6', 'F6', label: 'F6', seq: '\x1b[17~'),
  TermKey('f7', 'F7', label: 'F7', seq: '\x1b[18~'),
  TermKey('f8', 'F8', label: 'F8', seq: '\x1b[19~'),
  TermKey('f9', 'F9', label: 'F9', seq: '\x1b[20~'),
  TermKey('f10', 'F10', label: 'F10', seq: '\x1b[21~'),
  TermKey('f11', 'F11', label: 'F11', seq: '\x1b[23~'),
  TermKey('f12', 'F12', label: 'F12', seq: '\x1b[24~'),
];

TermKey? termKeyById(String id) => termKeys.where((k) => k.id == id).firstOrNull;
