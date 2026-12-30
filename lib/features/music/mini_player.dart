import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import 'music_playback_providers.dart';
import 'music_widgets.dart';

/// 底部 / 侧栏迷你播放条：展示当前曲目与进度，点击进入正在播放页。
class MusicMiniPlayer extends ConsumerWidget {
  /// 桌面侧栏模式（非底部悬浮条）。
  final bool sidebar;

  /// 侧栏展开时是否显示标题歌手（折叠侧栏仅显示封面与控制）。
  final bool expanded;

  const MusicMiniPlayer({
    super.key,
    this.sidebar = false,
    this.expanded = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(musicPlaybackProvider);
    final track = ref.watch(musicCurrentTrackProvider);
    if (track == null || !playback.sessionActive) {
      return const SizedBox.shrink();
    }
    final notifier = ref.read(musicPlaybackProvider.notifier);

    void open() => context.push('/music/now');

    if (sidebar) {
      if (!expanded) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: open,
                child: MusicCover(track: track, size: 46, radius: 12, iconSize: 20),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: playback.playing ? '暂停' : '播放',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints(minWidth: 30, minHeight: 30),
                    icon: Icon(
                      playback.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: 24,
                      color: AppTheme.primary,
                    ),
                    onPressed: () => unawaited(notifier.togglePlay()),
                  ),
                  IconButton(
                    tooltip: '下一首',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints(minWidth: 30, minHeight: 30),
                    icon: const Icon(
                      Icons.skip_next_rounded,
                      size: 22,
                      color: AppTheme.textSecondary,
                    ),
                    onPressed: () => unawaited(notifier.skipNext()),
                  ),
                ],
              ),
              IconButton(
                tooltip: '关闭播放条',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints(minWidth: 28, minHeight: 28),
                icon: const Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: AppTheme.textSecondary,
                ),
                onPressed: () => unawaited(notifier.stop()),
              ),
            ],
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: Material(
          color: AppTheme.surfaceHigh,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: open,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.border, width: 0.8),
              ),
              padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
              child: Row(
                children: [
                  MusicCover(track: track, size: 38, radius: 9, iconSize: 17),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          track.displayArtist,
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
                  IconButton(
                    tooltip: playback.playing ? '暂停' : '播放',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                    icon: playback.loading
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            playback.playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 24,
                            color: AppTheme.primary,
                          ),
                    onPressed: () => unawaited(notifier.togglePlay()),
                  ),
                  IconButton(
                    tooltip: '关闭播放条',
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: AppTheme.textSecondary,
                    ),
                    onPressed: () => unawaited(notifier.stop()),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      child: GestureDetector(
        onTap: open,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.48),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xCC121620),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                    width: 0.8,
                  ),
                ),
                foregroundDecoration: BoxDecoration(
                  gradient: AppTheme.glassHighlightGradient,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _MiniProgressLine(
                      position: playback.position,
                      duration: playback.duration > Duration.zero
                          ? playback.duration
                          : (track.duration ?? Duration.zero),
                    ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
                  child: Row(
                    children: [
                      MusicCover(
                        track: track,
                        size: 42,
                        radius: 10,
                        iconSize: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              track.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${track.displayArtist} · ${track.displayAlbum}',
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
                      IconButton(
                        tooltip: playback.playing ? '暂停' : '播放',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 36, minHeight: 36),
                        icon: playback.loading
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2.2),
                              )
                            : Icon(
                                playback.playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 28,
                                color: AppTheme.primary,
                              ),
                        onPressed: () => unawaited(notifier.togglePlay()),
                      ),
                      IconButton(
                        tooltip: '下一首',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 34, minHeight: 34),
                        icon: const Icon(
                          Icons.skip_next_rounded,
                          size: 24,
                          color: AppTheme.textPrimary,
                        ),
                        onPressed: () => unawaited(notifier.skipNext()),
                      ),
                      IconButton(
                        tooltip: '关闭播放条',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 32, minHeight: 32),
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: AppTheme.textSecondary,
                        ),
                        onPressed: () => unawaited(notifier.stop()),
                      ),
                    ],
                  ),
                ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniProgressLine extends StatelessWidget {
  final Duration position;
  final Duration duration;

  const _MiniProgressLine({required this.position, required this.duration});

  @override
  Widget build(BuildContext context) {
    final ratio = duration > Duration.zero
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    return LinearProgressIndicator(
      value: ratio,
      minHeight: 2,
      backgroundColor: Colors.white.withValues(alpha: 0.06),
      color: AppTheme.primary,
    );
  }
}
