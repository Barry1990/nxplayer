import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 全局动态氛围背景图 URL（由首页 Hero 轮播驱动）。
class AmbientBackdropNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void setUrl(String? url) {
    final normalized = (url != null && url.trim().isNotEmpty) ? url.trim() : null;
    if (state != normalized) {
      state = normalized;
    }
  }
}

final ambientBackdropUrlProvider =
    NotifierProvider<AmbientBackdropNotifier, String?>(
  AmbientBackdropNotifier.new,
);

/// 适度增强模糊海报色彩饱和度（+32%），避免叠加深色玻璃罩后发灰发脏。
const List<double> _tvVibrantMatrix = <double>[
  1.213, -0.184, -0.029, 0, 0,
  -0.067, 1.096, -0.029, 0, 0,
  -0.067, -0.184, 1.251, 0, 0,
  0, 0, 0, 1, 0,
];

/// Apple TV / Infuse 风格全屏动态氛围毛玻璃画布。
///
/// 关键约束：
/// - 模糊海报层始终通过 `StackFit.expand` + `SizedBox.expand` 铺满全屏，绝不出现居中 16:9 横带；
/// - 仅解码 `memCacheWidth: 200` 缩略图并做一次静态高斯模糊 + 轻微提饱和，通透不发灰且性能极轻。
class AmbientBackdrop extends StatelessWidget {
  final String? imageUrl;

  const AmbientBackdrop({super.key, this.imageUrl});

  @override
  Widget build(BuildContext context) {
    final url = imageUrl?.trim();

    return RepaintBoundary(
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. 干净均匀的午夜蓝灰底色（无海报时也通透优雅，不出现上下死黑断层）
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFF151E33),
                    Color(0xFF101727),
                    Color(0xFF0C1220),
                  ],
                  stops: [0.0, 0.52, 1.0],
                ),
              ),
            ),
            // 2. 右上角微弱冷暖环境光，保持纯色模式下的空间景深
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0.65, -0.65),
                  radius: 1.35,
                  colors: [
                    Color(0x243B82F6),
                    Color(0x10FF7A2F),
                    Colors.transparent,
                  ],
                  stops: [0.0, 0.55, 1.0],
                ),
              ),
            ),
            // 3. 全屏铺满的动态海报模糊层（严格 expand，交叉淡入）
            if (url != null && url.isNotEmpty)
              Positioned.fill(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 650),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  layoutBuilder: (currentChild, previousChildren) {
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        ...previousChildren,
                        ?currentChild,
                      ],
                    );
                  },
                  child: _BlurredPosterLayer(
                    key: ValueKey<String>(url),
                    url: url,
                  ),
                ),
              ),
            // 4. 均匀通透的深色磨砂玻璃罩：保证整屏亮度一致、文字对比度清晰
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x940D1322),
                    Color(0x9E0B101E),
                    Color(0xB00A0E1B),
                  ],
                  stops: [0.0, 0.5, 1.0],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BlurredPosterLayer extends StatelessWidget {
  final String url;

  const _BlurredPosterLayer({super.key, required this.url});

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      child: ColorFiltered(
        colorFilter: const ColorFilter.matrix(_tvVibrantMatrix),
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(
            sigmaX: 68,
            sigmaY: 68,
            tileMode: TileMode.mirror,
          ),
          child: Transform.scale(
            scale: 1.28,
            child: CachedNetworkImage(
              imageUrl: url,
              width: double.infinity,
              height: double.infinity,
              fit: BoxFit.cover,
              memCacheWidth: 200,
              fadeInDuration: const Duration(milliseconds: 280),
              errorWidget: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
  }
}
