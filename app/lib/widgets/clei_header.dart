import 'package:flutter/material.dart';

import '../theme.dart';
import '../i18n.dart';

/// Cabeçalho padrão das telas internas (opção "A"): ícone do serviço num
/// quadradinho colorido, nome + subtítulo, ações e o X para fechar.
/// [strip] é uma faixa opcional logo abaixo (navegação, abas...).
class CleiHeader extends StatelessWidget implements PreferredSizeWidget {
  final IconData icon;
  /// Substitui o ícone (ex.: imagem do serviço).
  final Widget? iconWidget;
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final VoidCallback? onClose;
  final VoidCallback? onTitleTap;
  final Widget? leading;
  final Widget? strip;
  final double stripHeight;
  final double? progress; // 0..1 mostra uma barrinha fina no rodapé
  final Color? background;

  const CleiHeader({
    super.key,
    required this.icon,
    this.iconWidget,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.onClose,
    this.onTitleTap,
    this.leading,
    this.strip,
    this.stripHeight = 42,
    this.progress,
    this.background,
  });

  static const _barHeight = 58.0;

  @override
  Size get preferredSize => Size.fromHeight(_barHeight + (strip != null ? stripHeight : 0) + 1);

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Material(
      color: background ?? CleiColors.surface,
      child: Padding(
        padding: EdgeInsets.only(top: top),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            height: _barHeight,
            child: Row(children: [
              const SizedBox(width: 6),
              if (leading != null) leading! else const SizedBox(width: 6),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: onTitleTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    child: Row(children: [
                      if (iconWidget != null)
                        SizedBox(width: 34, height: 34, child: Center(child: iconWidget))
                      else
                        HeaderIcon(icon),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: CleiColors.text),
                            ),
                            if (subtitle != null && subtitle!.isNotEmpty)
                              Text(
                                subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: CleiColors.muted),
                              ),
                          ],
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
              IconTheme(data: IconThemeData(color: CleiColors.muted), child: Row(children: actions)),
              if (onClose != null)
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  color: CleiColors.text,
                  tooltip: tr('Fechar'),
                  onPressed: onClose,
                ),
              const SizedBox(width: 4),
            ]),
          ),
          if (strip != null)
            Container(
              height: stripHeight,
              decoration: BoxDecoration(
                color: CleiColors.bg,
                border: Border(top: BorderSide(color: CleiColors.border)),
              ),
              child: strip,
            ),
          SizedBox(
            height: 1,
            child: progress != null && progress! < 1
                ? LinearProgressIndicator(value: progress == 0 ? null : progress, minHeight: 1)
                : ColoredBox(color: CleiColors.border),
          ),
        ]),
      ),
    );
  }
}

/// Quadradinho com o ícone, na cor de acento.
class HeaderIcon extends StatelessWidget {
  final IconData icon;
  final double size;
  const HeaderIcon(this.icon, {super.key, this.size = 34});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: CleiColors.accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(size * 0.3),
        ),
        child: Icon(icon, size: size * 0.58, color: CleiColors.accent),
      );
}

/// Botão de ícone compacto para as faixas (navegação web, etc.).
class StripButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool active;
  const StripButton(this.icon, {super.key, required this.tooltip, this.onPressed, this.active = false});

  @override
  Widget build(BuildContext context) => IconButton(
        icon: Icon(icon, size: 21),
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        color: active ? CleiColors.accent : CleiColors.text,
        disabledColor: CleiColors.muted.withValues(alpha: 0.4),
        style: active
            ? IconButton.styleFrom(backgroundColor: CleiColors.accent.withValues(alpha: 0.14))
            : null,
        onPressed: onPressed,
      );
}
