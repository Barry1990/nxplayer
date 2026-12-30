import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../domain/models/media_item.dart';
import 'tv_focusable.dart';

class PosterCard extends StatefulWidget {
  final MediaItem item;
  final VoidCallback onTap;
  final double? width;

  const PosterCard({
    super.key,
    required this.item,
    required this.onTap,
    this.width,
  });

  @override
  State<PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<PosterCard> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final progress = item.progressFraction;
    final subtitle =
        item.episodeLabel ??
        (item.productionYear != null ? '${item.productionYear}' : null);
    final scale = _hovered ? 1.035 : (_pressed ? 0.965 : 1.0);

    return SizedBox(
      width: widget.width,
      child: Semantics(
        button: true,
        label: item.name,
        child: TvFocusable(
          onActivate: widget.onTap,
          builder: (context, focused) {
            final active = _hovered || focused;
            final effectiveScale = focused ? 1.06 : scale;
            return MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (_) => setState(() => _pressed = true),
                onTapUp: (_) => setState(() => _pressed = false),
                onTapCancel: () => setState(() => _pressed = false),
                onTap: () {
                  HapticFeedback.selectionClick();
                  widget.onTap();
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      child: AnimatedScale(
                        scale: effectiveScale,
                        duration: Duration(milliseconds: _pressed ? 90 : 220),
                        curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
                        child: AspectRatio(
                          aspectRatio: 2 / 3,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(13),
                              border: Border.all(
                                color: active
                                    ? AppTheme.primary
                                        .withValues(alpha: focused ? 0.98 : 0.85)
                                    : Colors.white.withValues(alpha: 0.08),
                                width: focused ? 2.2 : (active ? 1.4 : 0.8),
                              ),
                              boxShadow: [
                                if (focused)
                                  BoxShadow(
                                    color: AppTheme.primary
                                        .withValues(alpha: 0.34),
                                    blurRadius: 22,
                                    spreadRadius: 1,
                                  ),
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: active ? 0.58 : 0.32,
                                  ),
                                  blurRadius: active ? 18 : 10,
                                  offset: Offset(0, active ? 8 : 4),
                                ),
                              ],
                            ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _PosterImage(url: item.posterUrl),
                              // 底部渐隐，保证进度条与角标可读
                              const DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Color(0x14000000),
                                      Color(0x55000000),
                                    ],
                                    stops: [0.6, 0.85, 1.0],
                                  ),
                                ),
                              ),
                              // 桌面端悬停 / TV 聚焦播放蒙层
                              AnimatedOpacity(
                                opacity: active ? 1.0 : 0.0,
                                duration: const Duration(milliseconds: 180),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.transparent,
                                        Colors.black.withValues(alpha: 0.55),
                                      ],
                                    ),
                                  ),
                                  child: const Center(
                                    child: CircleAvatar(
                                      radius: 22,
                                      backgroundColor: Color(0xE6FF7A2F),
                                      child: Icon(
                                        Icons.play_arrow_rounded,
                                        color: Color(0xFF1A0900),
                                        size: 28,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (item.communityRating != null &&
                                  item.communityRating! > 0)
                                Positioned(
                                  top: 6,
                                  right: 6,
                                  child: _RatingChip(
                                    rating: item.communityRating!,
                                  ),
                                ),
                              if (item.played)
                                Positioned(
                                  top: 6,
                                  left: 6,
                                  child: Container(
                                    padding: const EdgeInsets.all(3.5),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(
                                        alpha: 0.62,
                                      ),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.check_rounded,
                                      size: 11,
                                      color: AppTheme.primary,
                                    ),
                                  ),
                                ),
                              if (progress > 0 && !item.played)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  child: Container(
                                    height: 3.5,
                                    color: Colors.white.withValues(alpha: 0.18),
                                    alignment: Alignment.centerLeft,
                                    child: FractionallySizedBox(
                                      widthFactor: progress.clamp(0.0, 1.0),
                                      child: const DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: AppTheme.brandGradient,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.1,
                    color: active ? Colors.white : AppTheme.textPrimary,
                  ),
                ),
                if (subtitle != null && subtitle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 1.5),
                    child: Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        height: 1.25,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _RatingChip extends StatelessWidget {
  final double rating;

  const _RatingChip({required this.rating});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.1),
          width: 0.5,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.star_rounded, size: 11, color: AppTheme.accentGold),
          const SizedBox(width: 1.5),
          Text(
            rating.toStringAsFixed(1),
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              height: 1.1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Infuse "Up Next" 风格宽屏续播卡片
class ResumeCard extends StatefulWidget {
  final MediaItem item;
  final VoidCallback onTap;
  final double width;

  const ResumeCard({
    super.key,
    required this.item,
    required this.onTap,
    this.width = 308,
  });

  @override
  State<ResumeCard> createState() => _ResumeCardState();
}

class _ResumeCardState extends State<ResumeCard> {
  bool _hovered = false;
  bool _pressed = false;

  String _remainingLabel(MediaItem item) {
    final total = item.duration;
    if (total == null || total <= Duration.zero) return '';
    final remain = total - item.playbackPosition;
    if (remain <= Duration.zero) return '';
    return '剩余 ${formatRuntimeMinutes(remain)}';
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final imageUrl = item.backdropUrl ?? item.posterUrl;
    final fallbackUrl =
        item.backdropUrl != null &&
            item.posterUrl != null &&
            item.backdropUrl != item.posterUrl
        ? item.posterUrl
        : null;
    final progress = item.progressFraction;
    final remainLabel = _remainingLabel(item);
    final scale = _hovered ? 1.025 : (_pressed ? 0.975 : 1.0);

    return SizedBox(
      width: widget.width,
      child: Semantics(
        button: true,
        label: item.displayTitle,
        child: TvFocusable(
          onActivate: widget.onTap,
          builder: (context, focused) {
            final active = _hovered || focused;
            final effectiveScale = focused ? 1.045 : scale;
            return MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() => _hovered = false),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (_) => setState(() => _pressed = true),
                onTapUp: (_) => setState(() => _pressed = false),
                onTapCancel: () => setState(() => _pressed = false),
                onTap: () {
                  HapticFeedback.selectionClick();
                  widget.onTap();
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      child: AnimatedScale(
                        scale: effectiveScale,
                        duration: Duration(milliseconds: _pressed ? 90 : 220),
                        curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
                        child: AspectRatio(
                          aspectRatio: 16 / 9,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: active
                                    ? AppTheme.primary
                                        .withValues(alpha: focused ? 0.98 : 0.85)
                                    : Colors.white.withValues(alpha: 0.08),
                                width: focused ? 2.2 : (active ? 1.4 : 0.8),
                              ),
                              boxShadow: [
                                if (focused)
                                  BoxShadow(
                                    color: AppTheme.primary
                                        .withValues(alpha: 0.34),
                                    blurRadius: 24,
                                    spreadRadius: 1,
                                  ),
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha: active ? 0.58 : 0.34,
                                  ),
                                  blurRadius: active ? 20 : 12,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(15),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _PosterImage(
                                url: imageUrl,
                                isBackdrop: true,
                                fallbackUrl: fallbackUrl,
                              ),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Colors.black.withValues(alpha: 0.78),
                                    ],
                                    stops: const [0.42, 1.0],
                                  ),
                                ),
                              ),
                              if (remainLabel.isNotEmpty)
                                Positioned(
                                  left: 11,
                                  bottom: 11,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(
                                        alpha: 0.5,
                                      ),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      remainLabel,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        height: 1.15,
                                      ),
                                    ),
                                  ),
                                ),
                              Positioned(
                                right: 10,
                                bottom: 9,
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: active
                                        ? AppTheme.primary
                                        : Colors.black.withValues(alpha: 0.55),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white.withValues(
                                        alpha: 0.32,
                                      ),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.play_arrow_rounded,
                                    color: active
                                        ? const Color(0xFF1A0900)
                                        : Colors.white,
                                    size: 21,
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  height: 4,
                                  color: Colors.white.withValues(alpha: 0.22),
                                  alignment: Alignment.centerLeft,
                                  child: FractionallySizedBox(
                                    widthFactor: progress.clamp(0.0, 1.0),
                                    child: const DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: AppTheme.brandGradient,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  item.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                    color: active ? Colors.white : AppTheme.textPrimary,
                  ),
                ),
                if (item.type == MediaType.episode)
                  Padding(
                    padding: const EdgeInsets.only(top: 1.5),
                    child: Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        height: 1.25,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PosterImage extends StatelessWidget {
  final String? url;
  final String? fallbackUrl;
  final bool isBackdrop;

  const _PosterImage({
    required this.url,
    this.fallbackUrl,
    this.isBackdrop = false,
  });

  @override
  Widget build(BuildContext context) {
    if (url == null || url!.isEmpty) {
      return DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF1A202E),
              Color(0xFF10131C),
            ],
          ),
        ),
        child: Center(
          child: Icon(
            isBackdrop ? Icons.movie_outlined : Icons.local_movies_outlined,
            color: AppTheme.textTertiary.withValues(alpha: 0.5),
            size: 26,
          ),
        ),
      );
    }

    return CachedNetworkImage(
      imageUrl: url!,
      fit: BoxFit.cover,
      memCacheWidth: isBackdrop ? 720 : 360,
      fadeInDuration: const Duration(milliseconds: 220),
      fadeOutDuration: const Duration(milliseconds: 120),
      placeholder: (context, _) => Container(color: AppTheme.surfaceHigh),
      errorWidget: (context, _, _) {
        final fallback = fallbackUrl;
        if (fallback != null && fallback.isNotEmpty && fallback != url) {
          return CachedNetworkImage(
            imageUrl: fallback,
            fit: BoxFit.cover,
            memCacheWidth: isBackdrop ? 720 : 360,
            fadeInDuration: const Duration(milliseconds: 200),
            placeholder: (context, _) => Container(color: AppTheme.surfaceHigh),
            errorWidget: (context, _, _) => Container(
              color: AppTheme.surfaceHigh,
              child: Icon(
                isBackdrop ? Icons.movie_outlined : Icons.image_outlined,
                color: AppTheme.textTertiary,
                size: 28,
              ),
            ),
          );
        }
        return Container(
          color: AppTheme.surfaceHigh,
          child: Icon(
            isBackdrop ? Icons.movie_outlined : Icons.image_outlined,
            color: AppTheme.textTertiary,
            size: 28,
          ),
        );
      },
    );
  }
}
