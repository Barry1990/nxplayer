import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import 'tv_focusable.dart';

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
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              gradient: AppTheme.glassHighlightGradient,
              borderRadius: borderRadius,
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// 胶囊按钮：主操作使用暖橙渐变与柔光，次操作使用半透明毛玻璃
class GlassPillButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool highlight;
  final bool expand;

  const GlassPillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.highlight = false,
    this.expand = false,
  });

  @override
  State<GlassPillButton> createState() => _GlassPillButtonState();
}

class _GlassPillButtonState extends State<GlassPillButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final highlight = widget.highlight;
    final fgColor = highlight ? const Color(0xFF1C0C02) : Colors.white;
    final radius = BorderRadius.circular(999);

    final content = TvFocusable(
      onActivate: widget.onPressed,
      autoScroll: false,
      builder: (context, focused) {
        final effectiveScale = _pressed ? 0.945 : (focused ? 1.06 : 1.0);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) {
            HapticFeedback.selectionClick();
            setState(() => _pressed = true);
          },
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onPressed,
          child: AnimatedScale(
            scale: effectiveScale,
            duration: Duration(milliseconds: _pressed ? 90 : 220),
            curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
            child: Container(
              height: 46,
              padding: EdgeInsets.symmetric(horizontal: highlight ? 22 : 18),
              decoration: BoxDecoration(
                gradient: highlight ? AppTheme.brandGradient : null,
                color: highlight
                    ? null
                    : (focused
                        ? const Color(0xA6202636)
                        : const Color(0x66161A26)),
                borderRadius: radius,
                border: Border.all(
                  color: focused
                      ? (highlight ? Colors.white : AppTheme.primary)
                      : (highlight
                          ? Colors.white.withValues(alpha: 0.42)
                          : Colors.white.withValues(alpha: 0.2)),
                  width: focused ? 1.8 : 0.8,
                ),
                boxShadow: highlight || focused
                    ? [
                        BoxShadow(
                          color: (focused ? AppTheme.primary : AppTheme.primary)
                              .withValues(alpha: focused ? 0.48 : 0.36),
                          blurRadius: focused ? 24 : 18,
                          offset: const Offset(0, 6),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize:
                    widget.expand ? MainAxisSize.max : MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(widget.icon, size: 20, color: fgColor),
                  const SizedBox(width: 6),
                  Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fgColor,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.1,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (highlight) return content;

    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: content,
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
  final bool primary;

  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 40,
    this.iconColor = Colors.white,
    this.primary = false,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(999);
    final button = TvFocusable(
      onActivate: onPressed,
      autoScroll: false,
      builder: (context, focused) {
        return AnimatedScale(
          scale: focused ? 1.08 : 1.0,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          child: ClipRRect(
            borderRadius: radius,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Material(
                color: primary
                    ? AppTheme.primary.withValues(alpha: 0.92)
                    : (focused
                        ? const Color(0xB3202636)
                        : const Color(0x7310131C)),
                shape: RoundedRectangleBorder(
                  borderRadius: radius,
                  side: BorderSide(
                    color: focused
                        ? AppTheme.primary
                        : (primary
                            ? Colors.white.withValues(alpha: 0.35)
                            : Colors.white.withValues(alpha: 0.16)),
                    width: focused ? 1.8 : 0.8,
                  ),
                ),
                child: InkWell(
                  borderRadius: radius,
                  onTap: onPressed,
                  child: SizedBox(
                    width: size,
                    height: size,
                    child: Icon(
                      icon,
                      color: primary ? const Color(0xFF1C0C02) : iconColor,
                      size: size * 0.5,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: button);
    }
    return button;
  }
}
