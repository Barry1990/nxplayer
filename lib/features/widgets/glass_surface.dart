import 'dart:ui';

import 'package:flutter/material.dart';

/// 通用毛玻璃容器（始终用 ClipRRect 包裹 BackdropFilter，防止模糊溢出）
class GlassSurface extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final double blur;
  final Color color;
  final Color borderColor;
  final double borderWidth;
  final EdgeInsetsGeometry? padding;

  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.blur = 18,
    this.color = const Color(0x9912151E),
    this.borderColor = const Color(0x22FFFFFF),
    this.borderWidth = 0.8,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    Widget content = child;
    if (padding != null) {
      content = Padding(padding: padding!, child: content);
    }

    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            borderRadius: borderRadius,
            border: Border.all(color: borderColor, width: borderWidth),
          ),
          child: content,
        ),
      ),
    );
  }
}

class GlassPillButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool highlight;

  const GlassPillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    final bgColor = highlight
        ? const Color(0xFFFF7A2F).withValues(alpha: 0.92)
        : const Color(0x66161A26);
    final fgColor = highlight ? const Color(0xFF1A0900) : Colors.white;

    return GlassSurface(
      borderRadius: BorderRadius.circular(999),
      blur: highlight ? 8 : 16,
      color: bgColor,
      borderColor: highlight
          ? const Color(0x66FFFFFF)
          : const Color(0x2FFFFFFF),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: fgColor),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  color: fgColor,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class GlassIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onPressed;
  final String? tooltip;
  final double size;
  final Color iconColor;

  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 40,
    this.iconColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final button = GlassSurface(
      borderRadius: BorderRadius.circular(999),
      blur: 14,
      color: const Color(0x6612151E),
      borderColor: const Color(0x2AFFFFFF),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onPressed,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, color: iconColor, size: size * 0.52),
        ),
      ),
    );
    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: button);
    }
    return button;
  }
}
