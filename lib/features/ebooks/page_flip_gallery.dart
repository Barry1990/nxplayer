import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:photo_view/photo_view.dart'
    show PhotoViewGestureDetectorScope;

/// 横向图库容器：支持可选的“翻书页”3D 翻页效果。
///
/// 原理：PageView 滑动时会按索引依次绘制各页（索引大的在上层）。过渡期间，
/// 对处于上层的页面做反向位移抵消 PageView 自带的平移，使其固定在视口内，
/// 再叠加一层翻动页：折线从自由边扫向书脊，掀起的那部分纸页卷曲翻过去
/// （前半程看到正面，后半程看到纸背），下方逐新露出下一页；
/// 反向滑动时动画自然倒放。
///
/// [spineFlip] 为真时用于双页/跨页阅读：书脊位于画面中线，只翻起书脊一侧
/// 的半页，纸背用 [turningBackBuilder] 构建的下一页内容（另一侧半页保持
/// 平铺，直到被翻过来的纸背盖住），与真实书本翻跨页一致。
class PageFlipGallery extends StatelessWidget {
  const PageFlipGallery({
    super.key,
    required this.itemCount,
    required this.controller,
    required this.builder,
    required this.turningBuilder,
    this.turningBackBuilder,
    this.spineFlip = false,
    this.reverse = false,
    this.flipEnabled = true,
    this.onPageChanged,
    this.scrollPhysics,
  });

  final int itemCount;
  final PageController controller;

  /// 构建可交互的页面（支持缩放、点击等），翻页结束后展示。
  final Widget Function(BuildContext context, int index) builder;

  /// 构建翻动中的页面静态内容（不可交互，仅供翻页动画使用）。
  final Widget Function(BuildContext context, int index) turningBuilder;

  /// 构建翻页目标页的静态内容（宽为整屏），其中靠书脊的一半会作为
  /// 翻动纸页的背面显示；为空时背面显示空白纸面。
  final Widget Function(BuildContext context, int index)? turningBackBuilder;

  /// 双页/跨页模式：绕画面中线的书脊翻页，只翻起一侧半页
  final bool spineFlip;

  /// 日漫右起等反向翻页
  final bool reverse;

  /// 是否启用翻书页效果；关闭时退化为普通 PageView 滑动
  final bool flipEnabled;

  final ValueChanged<int>? onPageChanged;
  final ScrollPhysics? scrollPhysics;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return PhotoViewGestureDetectorScope(
          axis: Axis.horizontal,
          child: PageView.builder(
            controller: controller,
            reverse: reverse,
            itemCount: itemCount,
            onPageChanged: onPageChanged,
            physics: scrollPhysics,
            allowImplicitScrolling: true,
            itemBuilder: (context, index) {
              final page = builder(context, index);
              if (!flipEnabled) return page;
              return _FlipPageSlot(
                index: index,
                controller: controller,
                reverse: reverse,
                width: width,
                interactivePage: page,
                turningBuilder: turningBuilder,
                turningBackBuilder: turningBackBuilder,
                spineFlip: spineFlip,
              );
            },
          ),
        );
      },
    );
  }
}

class _FlipPageSlot extends StatelessWidget {
  const _FlipPageSlot({
    required this.index,
    required this.controller,
    required this.reverse,
    required this.width,
    required this.interactivePage,
    required this.turningBuilder,
    required this.turningBackBuilder,
    required this.spineFlip,
  });

  final int index;
  final PageController controller;
  final bool reverse;
  final double width;
  final Widget interactivePage;
  final Widget Function(BuildContext context, int index) turningBuilder;
  final Widget Function(BuildContext context, int index)? turningBackBuilder;
  final bool spineFlip;

  double _currentPage() {
    if (!controller.hasClients) return index.toDouble();
    return controller.page ?? index.toDouble();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      child: interactivePage,
      builder: (context, child) {
        final double delta = _currentPage() - index;
        // 只有 (-1, 0) 区间内的页面是上层翻动页；其余页面保持 PageView 原生位置。
        final bool flipping = index > 0 && delta < 0 && delta > -1;
        final double progress = flipping ? (1 + delta).clamp(0.0, 1.0) : 0.0;
        final double dx = flipping
            ? (reverse ? -delta : delta) * width
            : 0;
        return Transform.translate(
          offset: Offset(dx, 0),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Colors.black),
              child!,
              if (flipping && progress < 1)
                _buildTurningPage(context, progress)
              else
                const SizedBox.shrink(),
            ],
          ),
        );
      },
    );
  }

  /// 纸张背面底色（漫画页背面通常为空白纸面）
  static const Color _paperColor = Color(0xFFF2EFE7);

  /// 卷曲圆弧的初始半径（相对页宽）
  static const double _curlRadius = 0.2;

  /// 观察距离（相对页宽），用于把翻起的纸页投影出近大远小的透视
  static const double _viewDistance = 3.2;

  /// 纸页沿翻起方向切分的条数，越多曲面越平滑
  static const int _stripCount = 26;

  Widget _buildTurningPage(BuildContext context, double progress) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final double w = constraints.maxWidth;
        final double h = constraints.maxHeight;
        final double p = progress.clamp(0.0, 1.0);
        if (p <= 0 || p >= 1 || w <= 0 || h <= 0) {
          return const SizedBox.shrink();
        }
        final Widget content = turningBuilder(context, index - 1);
        final Widget? backContent =
            spineFlip ? turningBackBuilder?.call(context, index) : null;
        // 被翻动的纸页宽度：单页占满整屏；双页绕书脊翻页时只翻起半页
        final double leafW = spineFlip ? w / 2 : w;
        // 书脊在屏幕上的位置：单页在自由边的对侧边缘，双页在画面中线
        final double spineX = spineFlip ? w / 2 : (reverse ? w : 0);
        // 纸页从书脊伸出的方向：左起向右，右起向左
        final double sign = reverse ? -1 : 1;

        // 尚未掀起的部分继续平铺在书脊一侧（左起靠左、右起靠右）
        final double flatW = leafW * (1 - p);
        final double lifted = leafW - flatW;
        // 翻起的纸页整体弯曲：折线附近为圆弧，越过 90° 后看到纸背；
        // 弧半径随翻页收紧，翻完时收拢到书脊处自然消失
        final double theta = math.pi * math.pow(p, 0.8).toDouble();
        final double radiusFactor = 1 - math.pow(p, 6).toDouble();
        double radius = leafW * _curlRadius * radiusFactor;
        if (radius * theta > lifted) {
          radius = lifted / theta;
        }
        final double arcLen = radius * theta;
        // 透视投影：观察者位于页面正前方 viewDist 处，中心对齐画面中心
        final double viewDist = leafW * _viewDistance;
        final double cx = w / 2;
        final double cy = h / 2;
        final double lift = math.sin(theta);

        // 纸页中线上距书脊 a 处的空间位置（以书脊为原点，沿纸页伸出方向为 x，
        // 离书面高度为 z）
        _CurlPoint curve(double a) {
          if (radius <= 1e-6) {
            return _CurlPoint(
              flatW + a * math.cos(theta),
              a * math.sin(theta),
              theta,
            );
          }
          if (a <= arcLen) {
            final double phi = a / radius;
            return _CurlPoint(
              flatW + radius * math.sin(phi),
              radius * (1 - math.cos(phi)),
              phi,
            );
          }
          final double extra = a - arcLen;
          return _CurlPoint(
            flatW + radius * math.sin(theta) + extra * math.cos(theta),
            radius * (1 - math.cos(theta)) + extra * math.sin(theta),
            theta,
          );
        }

        final double stripLen = lifted / _stripCount;
        final List<_CurlPoint> points = [
          for (int i = 0; i <= _stripCount; i++) curve(i * stripLen),
        ];

        // 翻起的纸页在屏幕上的覆盖边界（左起为最右、右起为最左），
        // 边界之外就是已经露出的下一页
        double edge = spineX + sign * flatW;
        for (final pt in points) {
          final double flatX = spineX + sign * pt.x;
          final double xp =
              cx + (flatX - cx) / (1 - pt.z / viewDist);
          edge = reverse ? math.min(edge, xp) : math.max(edge, xp);
        }
        edge = reverse ? math.max(edge, 0) : math.min(edge, w);
        final double revealedW = reverse ? edge : w - edge;

        final List<Widget> layers = [];

        // 1. 翻起的纸页投影在下一页上的阴影
        final double shadowW = math.min(leafW * 0.16, revealedW);
        if (shadowW > 0.5 && lift > 0.01) {
          layers.add(
            Positioned(
              left: reverse ? edge - shadowW : edge,
              top: 0,
              width: shadowW,
              height: h,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: reverse
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    end: reverse
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    colors: [
                      Colors.black.withValues(alpha: 0.42 * lift),
                      const Color(0x00000000),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        // 2. 仍平铺的旧页；双页时包含书脊另一侧未翻动的那半页
        final double flatLeft = reverse ? spineX - flatW : 0;
        final double flatScreenW =
            reverse ? w - spineX + flatW : spineX + flatW;
        if (flatScreenW > 0.5) {
          layers.add(
            Positioned(
              left: flatLeft,
              top: 0,
              width: flatScreenW,
              height: h,
              child: _sliceRange(
                content,
                w,
                h,
                flatLeft,
                flatScreenW,
              ),
            ),
          );
          // 折线附近落在平铺页上的阴影
          final double creaseShadeW =
              math.min(flatScreenW, leafW * 0.12);
          if (creaseShadeW > 0.5 && lift > 0.01) {
            final double creaseX = spineX + sign * flatW;
            layers.add(
              Positioned(
                left: reverse ? creaseX : creaseX - creaseShadeW,
                top: 0,
                width: creaseShadeW,
                height: h,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: reverse
                          ? Alignment.centerLeft
                          : Alignment.centerRight,
                      end: reverse
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      colors: [
                        Colors.black.withValues(alpha: 0.24 * lift),
                        const Color(0x00000000),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }
        }

        // 3. 掀起并卷曲的纸页：分成多条，各自按曲线上的位置与朝向做透视投影；
        // 相邻条带略微重叠，避免抗锯齿留下继缝
        const double overlap = 1.2;
        for (int i = 0; i < _stripCount; i++) {
          final double a0 = i * stripLen;
          final double a1 = i == _stripCount - 1
              ? lifted
              : math.min(lifted, a0 + stripLen + overlap);
          final double stripW = a1 - a0;
          final _CurlPoint p0 = points[i];
          final _CurlPoint p1 = curve(a1);
          final double phi = curve((a0 + a1) / 2).phi;
          final bool isBack = phi > math.pi / 2;
          final double facing =
              (isBack ? -math.cos(phi) : math.cos(phi)).clamp(0.0, 1.0);
          // 越接近竖起越暗；纸背则沿曲面由暗渐亮并带一线高光
          final double backShade =
              0.45 * math.pow(1 - facing, 2).toDouble();
          final double shade = isBack ? backShade : (1 - facing) * 0.30;
          final double sheen = isBack
              ? 0.18 * math.pow(math.sin(facing * math.pi), 2).toDouble()
              : 0.0;
          // 纸面材料坐标（距书脊的距离）
          final double s0 = flatW + a0;
          final double s1 = flatW + a1;
          final Widget face;
          if (!isBack) {
            // 正面：旧页上距书脊 [s0, s1] 的那一段
            face = _sliceRange(
              content,
              w,
              h,
              reverse ? spineX - s1 : spineX + s0,
              stripW,
            );
          } else if (backContent != null) {
            // 背面：翻到另一侧后显示目标页靠书脊的那一半
            face = _sliceRange(
              backContent,
              w,
              h,
              reverse ? spineX + s0 : spineX - s1,
              stripW,
            );
          } else {
            face = const ColoredBox(color: _paperColor);
          }

          final double ox = reverse ? spineX - p1.x : spineX + p0.x;
          final double oz = reverse ? p1.z : p0.z;
          final double ux = (p1.x - p0.x) / stripW;
          final double uz =
              (reverse ? p0.z - p1.z : p1.z - p0.z) / stripW;

          final Matrix4 matrix = Matrix4.identity()
            ..setEntry(0, 2, -cx / viewDist)
            ..setEntry(1, 2, -cy / viewDist)
            ..setEntry(3, 2, -1 / viewDist);
          matrix.multiply(
            Matrix4.identity()
              ..setEntry(0, 0, ux)
              ..setEntry(2, 0, uz)
              ..setEntry(0, 3, ox)
              ..setEntry(2, 3, oz),
          );

          // 用颜色矩阵整体缩放亮度来表现明暗：纸页不透明（黑色留白也一并覆盖），
          // 且黑色区域不会透出叠色的条带痕迹
          final double brightness = (1 - shade) * (1 + sheen);
          final ColorFilter filter = ColorFilter.matrix(<double>[
            brightness, 0, 0, 0, 0,
            0, brightness, 0, 0, 0,
            0, 0, brightness, 0, 0,
            0, 0, 0, 1, 0,
          ]);

          layers.add(
            Positioned(
              left: 0,
              top: 0,
              width: stripW,
              height: h,
              child: Transform(
                transform: matrix,
                child: ColorFiltered(
                  colorFilter: filter,
                  child: ColoredBox(
                    color: Colors.black,
                    child: face,
                  ),
                ),
              ),
            ),
          );
        }

        return ClipRect(
          child: Stack(fit: StackFit.expand, children: layers),
        );
      },
    );
  }

  /// 从整页内容中裁出 [startX, startX + sliceW] 这一段
  Widget _sliceRange(
    Widget content,
    double totalW,
    double totalH,
    double startX,
    double sliceW,
  ) {
    return ClipRect(
      child: OverflowBox(
        alignment: Alignment.topLeft,
        minWidth: totalW,
        maxWidth: totalW,
        minHeight: totalH,
        maxHeight: totalH,
        child: Transform.translate(
          offset: Offset(-startX, 0),
          child: SizedBox(
            width: totalW,
            height: totalH,
            child: content,
          ),
        ),
      ),
    );
  }
}

class _CurlPoint {
  const _CurlPoint(this.x, this.z, this.phi);

  /// 沿书脊方向的位置（左起从左往右；右起时取镜像）
  final double x;

  /// 离书面的高度，正值朝读者方向
  final double z;

  /// 该处纸面的切向角（相对平铺状态）
  final double phi;
}
