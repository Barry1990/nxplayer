import 'package:flutter/material.dart';

import 'glass_surface.dart';

/// 支持桌面端悬停显示左右翻页箭头的横向滚动容器
class HorizontalCarousel extends StatefulWidget {
  final double height;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double itemSpacing;
  final EdgeInsetsGeometry padding;
  final double scrollStep;

  const HorizontalCarousel({
    super.key,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    this.itemSpacing = 14,
    this.padding = const EdgeInsets.symmetric(horizontal: 20),
    this.scrollStep = 480,
  });

  @override
  State<HorizontalCarousel> createState() => _HorizontalCarouselState();
}

class _HorizontalCarouselState extends State<HorizontalCarousel> {
  final ScrollController _controller = ScrollController();
  bool _hovered = false;
  bool _canScrollLeft = false;
  bool _canScrollRight = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_updateArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateArrows());
  }

  @override
  void didUpdateWidget(covariant HorizontalCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateArrows());
  }

  void _updateArrows() {
    if (!mounted || !_controller.hasClients) return;
    final pos = _controller.position;
    final left = pos.pixels > 8;
    final right = pos.pixels < pos.maxScrollExtent - 8;
    if (left != _canScrollLeft || right != _canScrollRight) {
      setState(() {
        _canScrollLeft = left;
        _canScrollRight = right;
      });
    }
  }

  void _scrollBy(double delta) {
    if (!_controller.hasClients) return;
    final target = (_controller.offset + delta)
        .clamp(0.0, _controller.position.maxScrollExtent);
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 360),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        _updateArrows();
        setState(() => _hovered = true);
      },
      onExit: (_) => setState(() => _hovered = false),
      child: SizedBox(
        height: widget.height,
        child: Stack(
          children: [
            ListView.separated(
              controller: _controller,
              scrollDirection: Axis.horizontal,
              padding: widget.padding,
              itemCount: widget.itemCount,
              separatorBuilder: (_, _) => SizedBox(width: widget.itemSpacing),
              itemBuilder: widget.itemBuilder,
            ),
            if (_hovered && _canScrollLeft)
              Positioned(
                left: 10,
                top: 0,
                bottom: 40,
                child: Center(
                  child: GlassIconButton(
                    icon: Icons.chevron_left_rounded,
                    size: 40,
                    onPressed: () => _scrollBy(-widget.scrollStep),
                  ),
                ),
              ),
            if (_hovered && _canScrollRight)
              Positioned(
                right: 10,
                top: 0,
                bottom: 40,
                child: Center(
                  child: GlassIconButton(
                    icon: Icons.chevron_right_rounded,
                    size: 40,
                    onPressed: () => _scrollBy(widget.scrollStep),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
