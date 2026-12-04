import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/alerts.dart';
import 'core/core.dart';
import 'core/service_icons.dart';
import 'core/settings.dart';
import 'i18n.dart';
import 'screens/home_screen.dart';
import 'screens/lock_screen.dart';
import 'theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppSettings.instance.load();
  await I18n.load(AppSettings.instance.language);
  await AppSettings.instance.syncLocalHosts();
  await IconLibrary.instance.init().catchError((_) {});
  await CleiCore.instance.setSecureScreen(AppSettings.instance.blockScreenshots);
  ServerAlerts.sync().catchError((_) {});
  runApp(const CleiApp());
}

class CleiApp extends StatefulWidget {
  const CleiApp({super.key});
  @override
  State<CleiApp> createState() => _CleiAppState();
}

/// Raiz do app: tema claro/escuro e bloqueio por biometria (opcional).
class _CleiAppState extends State<CleiApp> with WidgetsBindingObserver {
  final _settings = AppSettings.instance;
  bool _locked = AppSettings.instance.biometricEnabled;
  DateTime? _backgroundAt;
  String _lastTheme = AppSettings.instance.themeMode;
  String _lastLang = AppSettings.instance.language;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settings.addListener(_onSettings);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settings.removeListener(_onSettings);
    super.dispose();
  }

  void _onSettings() {
    if (_settings.language != _lastLang) {
      _lastLang = _settings.language;
      I18n.load(_lastLang).then((_) {
        if (!mounted) return;
        setState(() {});
        WidgetsBinding.instance.addPostFrameCallback((_) => _rebuildAll());
      });
    }
    if (_settings.themeMode != _lastTheme) {
      _lastTheme = _settings.themeMode;
      setState(() {});
    }
  }

  @override
  void didChangePlatformBrightness() => setState(() {});

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (_settings.language != 'system') return;
    I18n.load('system').then((_) {
      if (!mounted) return;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) => _rebuildAll());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      // O próprio diálogo de biometria pode pausar o app; não conta como saída.
      if (!_locked) _backgroundAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final since = _backgroundAt;
      _backgroundAt = null;
      if (since != null &&
          _settings.biometricEnabled &&
          DateTime.now().difference(since).inSeconds >= _settings.lockAfterSeconds) {
        setState(() => _locked = true);
      }
    }
  }

  Palette _palette() {
    final mode = _settings.themeMode;
    final sys = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final dark = mode == 'dark' || (mode == 'system' && sys == Brightness.dark);
    return dark ? darkPalette : lightPalette;
  }

  /// As telas leem as cores de [CleiColors]; ao trocar o tema, força todas a
  /// redesenhar (sem perder estado: sessões de terminal, pasta aberta etc.).
  void _rebuildAll() {
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    if (mounted) (context as Element).visitChildren(mark);
  }

  @override
  Widget build(BuildContext context) {
    final p = _palette();
    if (!identical(p, CleiColors.current)) {
      CleiColors.current = p;
      WidgetsBinding.instance.addPostFrameCallback((_) => _rebuildAll());
    }
    final dark = p.brightness == Brightness.dark;
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: p.bg,
      systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    ));
    return MaterialApp(
      title: 'Clei Server',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(p),
      locale: I18n.lang == 'pt' ? const Locale('pt', 'BR') : Locale(I18n.lang),
      supportedLocales: const [Locale('pt', 'BR'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const HomeScreen(),
      builder: (context, child) => Stack(children: [
        // A UI fica montada (sessões continuam) mas coberta pelo bloqueio.
        Offstage(offstage: _locked, child: child),
        if (_locked) LockScreen(onUnlocked: () => setState(() => _locked = false)),
      ]),
    );
  }
}
