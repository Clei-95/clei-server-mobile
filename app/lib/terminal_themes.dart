import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

import 'core/settings.dart';
import 'theme.dart';
import 'i18n.dart';

/// Um tema de cores para o terminal.
class TermThemeDef {
  final String id, name;
  final bool dark;
  final TerminalTheme theme;
  const TermThemeDef(this.id, this.name, this.dark, this.theme);
}

TerminalTheme _t(int bg, int fg, int cursor, List<int> c) => TerminalTheme(
      cursor: Color(0xFF000000 | cursor),
      selection: Color(0x55000000 | cursor),
      foreground: Color(0xFF000000 | fg),
      background: Color(0xFF000000 | bg),
      black: Color(0xFF000000 | c[0]),
      red: Color(0xFF000000 | c[1]),
      green: Color(0xFF000000 | c[2]),
      yellow: Color(0xFF000000 | c[3]),
      blue: Color(0xFF000000 | c[4]),
      magenta: Color(0xFF000000 | c[5]),
      cyan: Color(0xFF000000 | c[6]),
      white: Color(0xFF000000 | c[7]),
      brightBlack: Color(0xFF000000 | c[8]),
      brightRed: Color(0xFF000000 | c[9]),
      brightGreen: Color(0xFF000000 | c[10]),
      brightYellow: Color(0xFF000000 | c[11]),
      brightBlue: Color(0xFF000000 | c[12]),
      brightMagenta: Color(0xFF000000 | c[13]),
      brightCyan: Color(0xFF000000 | c[14]),
      brightWhite: Color(0xFF000000 | c[15]),
      searchHitBackground: const Color(0xFFFFDF5D),
      searchHitBackgroundCurrent: const Color(0xFFFF9632),
      searchHitForeground: const Color(0xFF000000),
    );

final terminalThemes = <TermThemeDef>[
  TermThemeDef('clei-light', tr('Clei claro'), false, lightPalette.terminal),
  TermThemeDef('clei-dark', tr('Clei escuro'), true, darkPalette.terminal),
  TermThemeDef('solarized-light', tr('Solarized claro'), false, _t(0xFDF6E3, 0x657B83, 0x586E75, [
    0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5, //
    0x586E75, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3,
  ])),
  TermThemeDef('catppuccin-latte', tr('Catppuccin Latte'), false, _t(0xEFF1F5, 0x4C4F69, 0xDC8A78, [
    0x5C5F77, 0xD20F39, 0x40A02B, 0xDF8E1D, 0x1E66F5, 0xEA76CB, 0x179299, 0xACB0BE, //
    0x6C6F85, 0xD20F39, 0x40A02B, 0xDF8E1D, 0x1E66F5, 0xEA76CB, 0x179299, 0xBCC0CC,
  ])),
  TermThemeDef('github-light', tr('GitHub claro'), false, _t(0xFFFFFF, 0x24292F, 0x0969DA, [
    0x24292F, 0xCF222E, 0x116329, 0x4D2D00, 0x0969DA, 0x8250DF, 0x1B7C83, 0x6E7781, //
    0x57606A, 0xA40E26, 0x1A7F37, 0x633C01, 0x218BFF, 0xA475F9, 0x3192AA, 0x8C959F,
  ])),
  TermThemeDef('paper', tr('Papel'), false, _t(0xF5F1E6, 0x3B3A36, 0xB5651D, [
    0x3B3A36, 0xB23A2E, 0x4E7A2A, 0x9A6B0F, 0x2F5D8A, 0x8A4F8F, 0x2F7D78, 0xD8D2C2, //
    0x6E6A5E, 0xC8473A, 0x5E8F34, 0xB07F17, 0x3B72A8, 0xA05FA6, 0x3A938D, 0xFFFFFF,
  ])),
  TermThemeDef('dracula', tr('Dracula'), true, _t(0x282A36, 0xF8F8F2, 0xF8F8F2, [
    0x21222C, 0xFF5555, 0x50FA7B, 0xF1FA8C, 0xBD93F9, 0xFF79C6, 0x8BE9FD, 0xF8F8F2, //
    0x6272A4, 0xFF6E6E, 0x69FF94, 0xFFFFA5, 0xD6ACFF, 0xFF92DF, 0xA4FFFF, 0xFFFFFF,
  ])),
  TermThemeDef('nord', tr('Nord'), true, _t(0x2E3440, 0xD8DEE9, 0x88C0D0, [
    0x3B4252, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x88C0D0, 0xE5E9F0, //
    0x4C566A, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x8FBCBB, 0xECEFF4,
  ])),
  TermThemeDef('solarized-dark', tr('Solarized escuro'), true, _t(0x002B36, 0x839496, 0x93A1A1, [
    0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5, //
    0x586E75, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3,
  ])),
  TermThemeDef('gruvbox', tr('Gruvbox'), true, _t(0x282828, 0xEBDBB2, 0xEBDBB2, [
    0x282828, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0xA89984, //
    0x928374, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xEBDBB2,
  ])),
  TermThemeDef('one-dark', tr('One Dark'), true, _t(0x282C34, 0xABB2BF, 0x528BFF, [
    0x282C34, 0xE06C75, 0x98C379, 0xE5C07B, 0x61AFEF, 0xC678DD, 0x56B6C2, 0xABB2BF, //
    0x5C6370, 0xE06C75, 0x98C379, 0xE5C07B, 0x61AFEF, 0xC678DD, 0x56B6C2, 0xFFFFFF,
  ])),
  TermThemeDef('monokai', tr('Monokai'), true, _t(0x272822, 0xF8F8F2, 0xF8F8F0, [
    0x272822, 0xF92672, 0xA6E22E, 0xF4BF75, 0x66D9EF, 0xAE81FF, 0xA1EFE4, 0xF8F8F2, //
    0x75715E, 0xF92672, 0xA6E22E, 0xF4BF75, 0x66D9EF, 0xAE81FF, 0xA1EFE4, 0xF9F8F5,
  ])),
  TermThemeDef('tokyo-night', tr('Tokyo Night'), true, _t(0x1A1B26, 0xC0CAF5, 0xC0CAF5, [
    0x15161E, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xA9B1D6, //
    0x414868, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xC0CAF5,
  ])),
  TermThemeDef('catppuccin-mocha', tr('Catppuccin Mocha'), true, _t(0x1E1E2E, 0xCDD6F4, 0xF5E0DC, [
    0x45475A, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xBAC2DE, //
    0x585B70, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xA6ADC8,
  ])),
  TermThemeDef('phosphor', tr('Fósforo verde'), true, _t(0x0A0F0A, 0x33FF66, 0x33FF66, [
    0x0A0F0A, 0x2FBF4F, 0x33FF66, 0x7DFF9A, 0x22B347, 0x4CFF7A, 0x66FF99, 0x99FFB3, //
    0x1E5E2E, 0x4CFF7A, 0x66FF99, 0xB3FFC6, 0x33DD66, 0x80FFA0, 0x99FFB8, 0xCCFFD9,
  ])),
  TermThemeDef('amber', tr('Âmbar retrô'), true, _t(0x120C02, 0xFFB000, 0xFFB000, [
    0x120C02, 0xCC7A00, 0xFFB000, 0xFFC94D, 0xB37700, 0xFFA31A, 0xFFCC66, 0xFFE0A3, //
    0x5C3D00, 0xFF9900, 0xFFC233, 0xFFD680, 0xE69A00, 0xFFB84D, 0xFFD98C, 0xFFF0CC,
  ])),
];

/// Tema escolhido; "auto" segue o tema do app (claro/escuro).
TermThemeDef? termThemeById(String id) => terminalThemes.where((t) => t.id == id).firstOrNull;

TerminalTheme currentTerminalTheme() =>
    termThemeById(AppSettings.instance.terminalTheme)?.theme ?? CleiColors.terminal;

/// A barra de teclas acompanha o tema escolhido (claro ou escuro).
bool currentTerminalIsDark() {
  final t = termThemeById(AppSettings.instance.terminalTheme);
  return t?.dark ?? CleiColors.current.brightness == Brightness.dark;
}
