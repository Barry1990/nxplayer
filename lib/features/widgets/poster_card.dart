import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../domain/models/media_item.dart';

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

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final progress = item.progressFraction;

    return SizedBox(
      width: widget.width,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                child: AnimatedScale(
                  scale: _hovered ? 1.035 : 1.0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: AspectRatio(
                    aspectRatio: 2 / 3,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _hovered
                              ? AppTheme.primary.withValues(alpha: 0.85)
                              : AppTheme.border,
                          width: _hovered ? 1.5 : 0.8,
                        ),
                        boxShadow: _hovered
                            ? [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  blurRadius: 18,
                                  offset: const Offset(0, 8),
                                ),
                              ]
                            : const [],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(11),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            _PosterImage(url: item.posterUrl),
                            AnimatedOpacity(
                              opacity: _hovered ? 1.0 : 0.0,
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
                                    backgroundColor: Color(0xCCFF7A2F),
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
                                top: 7,
                                right: 7,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(7),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.star_rounded,
                                        size: 12,
                                        color: AppTheme.accentGold,
                                      ),
                                      const SizedBox(width: 2),
                                      Text(
                                        item.communityRating!.toStringAsFixed(1),
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            if (item.played)
                              Positioned(
                                top: 7,
                                left: 7,
                                child: Container(
                                  padding: const EdgeInsets.all(3.5),
                                  decoration: const BoxDecoration(
                                    color: AppTheme.primary,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.check_rounded,
                                    size: 12,
                                    color: Color(0xFF1A0900),
                                  ),
                                ),
                              ),
                            if (progress > 0 && !item.played)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: LinearProgressIndicator(
                                  value: progress,
                                  minHeight: 3.5,
                                  backgroundColor: Colors.black54,
                                  valueColor:
                                      const AlwaysStoppedAnimation<Color>(
                                    AppTheme.primary,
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
              const SizedBox(height: 8),
              Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _hovered ? Colors.white : AppTheme.textPrimary,
                ),
              ),
              if (item.productionYear != null || item.episodeLabel != null)
                Text(
                  item.episodeLabel ?? '${item.productionYear}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Infuse "Up Next" 风格宽屏续播卡片
class ResumeCard extends StatefulWidget {
  final MediaItem item;
  final VoidCallback onTap;

  const ResumeCard({
    super.key,
    required this.item,
    required this.onTap,
  });

  @override
  State<ResumeCard> createState() => _ResumeCardState();
}

class _ResumeCardState extends State<ResumeCard> {
  bool _hovered = false;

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
    final progress = item.progressFraction;
    final remainLabel = _remainingLabel(item);

    return SizedBox(
      width: 288,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                child: AnimatedScale(
                  scale: _hovered ? 1.025 : 1.0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: _hovered
                              ? AppTheme.primary.withValues(alpha: 0.85)
                              : AppTheme.border,
                          width: _hovered ? 1.5 : 0.8,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(13),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            _PosterImage(url: imageUrl, isBackdrop: true),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Colors.black.withValues(alpha: 0.72),
                                  ],
                                  stops: const [0.42, 1.0],
                                ),
                              ),
                            ),
                            if (remainLabel.isNotEmpty)
                              Positioned(
                                left: 12,
                                bottom: 12,
                                child: Text(
                                  remainLabel,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            Positioned(
                              right: 10,
                              bottom: 9,
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: _hovered
                                      ? AppTheme.primary
                                      : Colors.black.withValues(alpha: 0.58),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.35),
                                    width: 0.8,
                                  ),
                                ),
                                child: Icon(
                                  Icons.play_arrow_rounded,
                                  color: _hovered
                                      ? const Color(0xFF1A0900)
                                      : Colors.white,
                                  size: 20,
                                ),
                              ),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 4,
                                backgroundColor: Colors.white24,
                                valueColor: const AlwaysStoppedAnimation<Color>(
                                  AppTheme.primary,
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
              const SizedBox(height: 8),
              Text(
                item.displayTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                ),
              ),
              if (item.type == MediaType.episode)
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PosterImage extends StatelessWidget {
  final String? url;
  final bool isBackdrop;

  const _PosterImage({required this.url, this.isBackdrop = false});

  @override
  Widget build(BuildContext context) {
    if (url == null || url!.isEmpty) {
      return Container(
        color: AppTheme.surfaceHigh,
        child: Icon(
          isBackdrop ? Icons.movie_outlined : Icons.image_outlined,
          color: AppTheme.textSecondary,
          size: 32,
        ),
      );
    }

    return CachedNetworkImage(
      imageUrl: url!,
      fit: BoxFit.cover,
      memCacheWidth: isBackdrop ? 720 : 360,
      placeholder: (context, _) => Container(color: AppTheme.surfaceHigh),
      errorWidget: (context, _, _) => Container(
        color: AppTheme.surfaceHigh,
        child: const Icon(
          Icons.broken_image_outlined,
          color: AppTheme.textSecondary,
        ),
      ),
    );
  }
}
