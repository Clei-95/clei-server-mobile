import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

/// Uma paleta completa (app + terminal) para claro ou escuro.
class Palette {
  final Brightness brightness;
  final Color bg, surface, surfaceHigh, border;
  final Color accent, accent2, onAccent;
  final Color ok, warn, bad;
  final Color text, muted;
  final TerminalTheme terminal;

  const Palette({
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.surfaceHigh,
    required this.border,
    required this.accent,
    required this.accent2,
    required this.onAccent,
    required this.ok,
    required this.warn,
    required this.bad,
    required this.text,
    required this.muted,
    required this.terminal,
  });
}

/// Escuro: grafite profundo com acento ciano.
const darkPalette = Palette(
  brightness: Brightness.dark,
  bg: Color(0xFF0E1116),
  surface: Color(0xFF161B22),
  surfaceHigh: Color(0xFF1F2630),
  border: Color(0x14FFFFFF),
  accent: Color(0xFF2DD4BF),
  accent2: Color(0xFF60A5FA),
  onAccent: Color(0xFF0E1116),
  ok: Color(0xFF34D399),
  warn: Color(0xFFFBBF24),
  bad: Color(0xFFF87171),
  text: Color(0xFFE6EDF3),
  muted: Color(0xFF8B949E),
  terminal: TerminalTheme(
    cursor: Color(0xFF2DD4BF),
    selection: Color(0x552DD4BF),
    foreground: Color(0xFFE6EDF3),
    background: Color(0xFF0E1116),
    black: Color(0xFF484F58),
    red: Color(0xFFFF7B72),
    green: Color(0xFF3FB950),
    yellow: Color(0xFFD29922),
    blue: Color(0xFF58A6FF),
    magenta: Color(0xFFBC8CFF),
    cyan: Color(0xFF39C5CF),
    white: Color(0xFFB1BAC4),
    brightBlack: Color(0xFF6E7681),
    brightRed: Color(0xFFFFA198),
    brightGreen: Color(0xFF56D364),
    brightYellow: Color(0xFFE3B341),
    brightBlue: Color(0xFF79C0FF),
    brightMagenta: Color(0xFFD2A8FF),
    brightCyan: Color(0xFF56D4DD),
    brightWhite: Color(0xFFFFFFFF),
    searchHitBackground: Color(0xFFFFDF5D),
    searchHitBackgroundCurrent: Color(0xFFFF9632),
    searchHitForeground: Color(0xFF000000),
  ),
);

/// Claro: branco/cinza suave com acento verde-azulado.
const lightPalette = Palette(
  brightness: Brightness.light,
  bg: Color(0xFFF4F6F8),
  surface: Color(0xFFFFFFFF),
  surfaceHigh: Color(0xFFEAEEF2),
  border: Color(0x1A1F2328),
  accent: Color(0xFF0D9488),
  accent2: Color(0xFF2563EB),
  onAccent: Color(0xFFFFFFFF),
  ok: Color(0xFF059669),
  warn: Color(0xFFD97706),
  bad: Color(0xFFDC2626),
  text: Color(0xFF1F2328),
  muted: Color(0xFF656D76),
  terminal: TerminalTheme(
    cursor: Color(0xFF0D9488),
    selection: Color(0x400D9488),
    foreground: Color(0xFF1F2328),
    background: Color(0xFFFFFFFF),
    black: Color(0xFF24292F),
    red: Color(0xFFCF222E),
    green: Color(0xFF116329),
    yellow: Color(0xFF9A6700),
    blue: Color(0xFF0550AE),
    magenta: Color(0xFF8250DF),
    cyan: Color(0xFF1B7C83),
    white: Color(0xFF6E7781),
    brightBlack: Color(0xFF57606A),
    brightRed: Color(0xFFA40E26),
    brightGreen: Color(0xFF1A7F37),
    brightYellow: Color(0xFF633C01),
    brightBlue: Color(0xFF218BFF),
    brightMagenta: Color(0xFFA475F9),
    brightCyan: Color(0xFF3192AA),
    brightWhite: Color(0xFF8C959F),
    searchHitBackground: Color(0xFFFFDF5D),
    searchHitBackgroundCurrent: Color(0xFFFF9632),
    searchHitForeground: Color(0xFF000000),
  ),
);

/// Cores atuais do app. O app troca [current] quando o tema muda
/// (ver main.dart) e reconstrói a árvore inteira.
class CleiColors {
  static Palette current = lightPalette;

  static Color get bg => current.bg;
  static Color get surface => current.surface;
  static Color get surfaceHigh => current.surfaceHigh;
  static Color get border => current.border;
  static Color get accent => current.accent;
  static Color get accent2 => current.accent2;
  static Color get onAccent => current.onAccent;
  static Color get ok => current.ok;
  static Color get warn => current.warn;
  static Color get bad => current.bad;
  static Color get text => current.text;
  static Color get muted => current.muted;
  static TerminalTheme get terminal => current.terminal;
}

/// Fonte monoespaçada embutida (Cascadia Mono PL, licença OFL).
const monoFont = 'CascadiaMono';

ThemeData buildTheme(Palette p) {
  final scheme = ColorScheme.fromSeed(seedColor: p.accent, brightness: p.brightness).copyWith(
    primary: p.accent,
    onPrimary: p.onAccent,
    secondary: p.accent2,
    surface: p.surface,
    onSurface: p.text,
    onSurfaceVariant: p.muted,
    error: p.bad,
    outlineVariant: p.border,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: p.brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.bg,
    dividerColor: p.border,
    appBarTheme: AppBarTheme(
      backgroundColor: p.bg,
      foregroundColor: p.text,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: p.text),
    ),
    cardTheme: CardThemeData(
      color: p.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: p.border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surfaceHigh,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        foregroundColor: p.onAccent,
        backgroundColor: p.accent,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: p.surface),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// Ícones disponíveis para serviços.
const serviceIcons = <String, IconData>{
  'web': Icons.public,
  'docker': Icons.view_in_ar_rounded,
  'chart': Icons.insights_rounded,
  'home': Icons.home_rounded,
  'media': Icons.play_circle_rounded,
  'download': Icons.cloud_download_rounded,
  'shield': Icons.shield_rounded,
  'db': Icons.storage_rounded,
};
