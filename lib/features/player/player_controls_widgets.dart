import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../domain/models/playback_info.dart';
import '../../domain/player/player_engine.dart';
import '../widgets/glass_surface.dart';

const TextStyle playerTimeStyle = TextStyle(
  color: Colors.white,
  fontSize: 12,
  fontWeight: FontWeight.w600,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// 播放器控制层上下渐变遮罩
class PlayerControlScrims extends StatelessWidget {
  final bool isCompact;

  const PlayerControlScrims({super.key, required this.isCompact});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: isCompact ? 118 : 120,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.78),
                    Colors.black.withValues(alpha: 0.3),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 0.55, 1.0],
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: isCompact ? 240 : 190,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.55),
                    Colors.black.withValues(alpha: 0.9),
                  ],
                  stops: const [0.0, 0.5, 1.0],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class PlayerScrimIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  const PlayerScrimIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkResponse(
          onTap: onTap,
          radius: 24,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(
              icon,
              size: 24,
              color: active ? AppTheme.primary : Colors.white,
              shadows: const [Shadow(color: Color(0x99000000), blurRadius: 10)],
            ),
          ),
        ),
      ),
    );
  }
}

class PlayerTransportButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final double size;

  const PlayerTransportButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = 28,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkResponse(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          radius: 26,
          child: SizedBox(
            width: 46,
            height: 46,
            child: Icon(
              icon,
              size: size,
              color: Colors.white,
              shadows: const [Shadow(color: Color(0x99000000), blurRadius: 10)],
            ),
          ),
        ),
      ),
    );
  }
}

class PlayerPlayPauseButton extends StatelessWidget {
  final bool isPlaying;
  final VoidCallback onTap;

  const PlayerPlayPauseButton({
    super.key,
    required this.isPlaying,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: Container(
        width: 58,
        height: 58,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: AppTheme.brandGradient,
          boxShadow: [
            BoxShadow(
              color: AppTheme.primary.withValues(alpha: 0.36),
              blurRadius: 22,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Icon(
          isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
          color: const Color(0xFF1A0900),
          size: 34,
        ),
      ),
    );
  }
}

class PlayerToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  const PlayerToolButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkResponse(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        radius: 36,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 22,
                color: active ? AppTheme.primary : Colors.white,
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: active
                      ? AppTheme.primary
                      : Colors.white.withValues(alpha: 0.86),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PlayerWideActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const PlayerWideActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
      icon: Icon(icon, size: 18),
      label: Text(
        label,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// 底部弹层中的单行选项
class PlayerSheetOption extends StatelessWidget {
  final String label;
  final String? detail;
  final IconData? leadingIcon;
  final bool selected;
  final VoidCallback onTap;

  const PlayerSheetOption({
    super.key,
    required this.label,
    this.detail,
    this.leadingIcon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: selected
                  ? AppTheme.primary.withValues(alpha: 0.12)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected
                    ? AppTheme.primary.withValues(alpha: 0.45)
                    : Colors.transparent,
                width: 0.8,
              ),
            ),
            child: Row(
              children: [
                if (leadingIcon != null) ...[
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      leadingIcon,
                      size: 17,
                      color: selected
                          ? AppTheme.primarySoft
                          : AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected ? AppTheme.primarySoft : Colors.white,
                        ),
                      ),
                      if (detail != null) ...[
                        const SizedBox(height: 1),
                        Text(
                          detail!,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppTheme.textTertiary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (selected)
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 20,
                    color: AppTheme.primary,
                  )
                else
                  const SizedBox(width: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PlayerDecoderHudOverlay extends StatelessWidget {
  final DecoderStats stats;
  final MediaSourceInfo? source;
  final Duration mpvDuration;
  final Duration? metaDuration;

  const PlayerDecoderHudOverlay({
    super.key,
    required this.stats,
    required this.source,
    required this.mpvDuration,
    required this.metaDuration,
  });

  @override
  Widget build(BuildContext context) {
    final isHw = stats.isHardwareDecoding;
    final effectiveBitrate = stats.videoBitrate > 0
        ? stats.videoBitrate
        : source?.bitrate;
    final bitrate = formatBitrate(effectiveBitrate);
    final sizeBytes = source?.sizeBytes ?? 0;
    final size = sizeBytes >= 1024 * 1024 ? formatBytes(sizeBytes) : '';

    return GlassSurface(
      borderRadius: BorderRadius.circular(14),
      color: const Color(0xCC0C0E14),
      borderColor: isHw
          ? AppTheme.primary.withValues(alpha: 0.55)
          : AppTheme.danger.withValues(alpha: 0.55),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: DefaultTextStyle(
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          height: 1.55,
          fontFamily: 'monospace',
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isHw ? Icons.memory_rounded : Icons.warning_amber_rounded,
                  size: 14,
                  color: isHw ? AppTheme.primary : AppTheme.accentGold,
                ),
                const SizedBox(width: 6),
                Text(
                  isHw
                      ? '硬解开启 (${stats.hwdecCurrent})'
                      : '软解模式 (${stats.hwdecCurrent})',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: isHw ? AppTheme.primary : AppTheme.accentGold,
                  ),
                ),
              ],
            ),
            Text('封装格式: ${stats.fileFormat}'),
            Text(
              '可跳转: ${stats.seekable ? '是' : '否'}',
              style: TextStyle(
                color: stats.seekable ? Colors.white : AppTheme.accentGold,
              ),
            ),
            Text('mpv 时长: ${formatDuration(mpvDuration)}'),
            if (metaDuration != null && metaDuration! > Duration.zero)
              Text('Emby 时长: ${formatDuration(metaDuration!)}'),
            if (stats.playlistCount > 1)
              Text(
                '分片播放列表: ${stats.playlistCount} 段',
                style: const TextStyle(color: AppTheme.accentGold),
              ),
            Text('视频编码: ${stats.videoCodec}'),
            Text('音频编码: ${stats.audioCodec}'),
            if (stats.width > 0 && stats.height > 0)
              Text(
                '分辨率: ${stats.width}x${stats.height}'
                '${stats.fps > 0 ? ' @ ${stats.fps.toStringAsFixed(2)} fps' : ''}',
              ),
            if (bitrate.isNotEmpty) Text('码率: $bitrate'),
            if (size.isNotEmpty) Text('文件大小: $size'),
          ],
        ),
      ),
    );
  }
}
