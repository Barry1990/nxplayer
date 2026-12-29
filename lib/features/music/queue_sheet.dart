import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import 'music_library_providers.dart';
import 'music_playback_providers.dart';
import 'music_widgets.dart';

/// 弹出全屏宽度的播放队列面板。
Future<void> showMusicQueueSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => const MusicQueueSheet(),
  );
}

class MusicQueueSheet extends ConsumerWidget {
  const MusicQueueSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(musicPlaybackProvider);
    final lookup = ref.watch(musicTrackLookupProvider);
    final queueIds = playback.queueIds;
    final notifier = ref.read(musicPlaybackProvider.notifier);
    final height = MediaQuery.sizeOf(context).height * 0.68;

    return Container(
      height: height,
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(
          top: BorderSide(color: AppTheme.borderStrong, width: 0.8),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                children: [
                  const Icon(
                    Icons.queue_music_rounded,
                    size: 21,
                    color: AppTheme.primarySoft,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '播放队列',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${queueIds.length} 首',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textTertiary,
                    ),
                  ),
                  const Spacer(),
                  if (queueIds.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        unawaited(notifier.clearQueue());
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.textSecondary,
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('清空', style: TextStyle(fontSize: 13)),
                    ),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 21,
                      color: AppTheme.textSecondary,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppTheme.border),
            Expanded(
              child: queueIds.isEmpty
                  ? const Center(
                      child: Text(
                        '播放队列是空的\n播放歌曲或添加到队列后会显示在这里',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: AppTheme.textTertiary,
                          height: 1.6,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: queueIds.length,
                      itemBuilder: (context, index) {
                        final id = queueIds[index];
                        final track = lookup[id];
                        if (track == null) return const SizedBox.shrink();
                        final isCurrent = index == playback.currentIndex;
                        return Material(
                          color: isCurrent
                              ? AppTheme.primary.withValues(alpha: 0.08)
                              : Colors.transparent,
                          child: InkWell(
                            onTap: () {
                              unawaited(notifier.playQueueIndex(index));
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 26,
                                    child: isCurrent
                                        ? Icon(
                                            playback.playing
                                                ? Icons.graphic_eq_rounded
                                                : Icons.pause_circle_outline_rounded,
                                            size: 18,
                                            color: AppTheme.primary,
                                          )
                                        : Text(
                                            '${index + 1}',
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              color: AppTheme.textTertiary,
                                            ),
                                          ),
                                  ),
                                  const SizedBox(width: 6),
                                  MusicCover(
                                    track: track,
                                    size: 42,
                                    radius: 9,
                                    iconSize: 18,
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          track.displayTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: isCurrent
                                                ? AppTheme.primary
                                                : AppTheme.textPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          track.displayArtist,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    formatMusicDuration(track.duration),
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: AppTheme.textTertiary,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: '移出队列',
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 17,
                                      color: AppTheme.textTertiary,
                                    ),
                                    onPressed: () {
                                      unawaited(notifier.removeFromQueue(index));
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
