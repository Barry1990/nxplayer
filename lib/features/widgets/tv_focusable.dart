import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 跨平台焦点交互包装器（同时兼容 Android TV D-Pad 遥控器与桌面键盘）。
///
/// 获焦时自动平滑滚动到可视区（[autoScroll]），并支持 Select / Enter / GameButtonA 触发确认。
class TvFocusable extends StatefulWidget {
  final Widget Function(BuildContext context, bool focused) builder;
  final VoidCallback? onActivate;
  final ValueChanged<bool>? onFocusChanged;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool autoScroll;
  final double scrollAlignment;
  final bool enabled;

  const TvFocusable({
    super.key,
    required this.builder,
    this.onActivate,
    this.onFocusChanged,
    this.focusNode,
    this.autofocus = false,
    this.autoScroll = true,
    this.scrollAlignment = 0.35,
    this.enabled = true,
  });

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _focused = false;

  static const _activateShortcuts = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
  };

  void _handleFocusChange(bool focused) {
    if (_focused == focused) return;
    setState(() => _focused = focused);
    widget.onFocusChanged?.call(focused);
    if (focused && widget.autoScroll && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_focused) return;
        final scrollable = Scrollable.maybeOf(context);
        if (scrollable != null) {
          Scrollable.ensureVisible(
            context,
            alignment: widget.scrollAlignment,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return widget.builder(context, false);
    }

    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onShowFocusHighlight: _handleFocusChange,
      shortcuts: _activateShortcuts,
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            if (widget.onActivate != null) {
              HapticFeedback.selectionClick();
              widget.onActivate!();
            }
            return null;
          },
        ),
      },
      child: widget.builder(context, _focused),
    );
  }
}
