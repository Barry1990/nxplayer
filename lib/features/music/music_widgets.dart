import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/music/music_catalog_store.dart';
import '../../domain/music/music_models.dart';
import 'music_library_providers.dart';
import 'music_playback_providers.dart';
import 'track_sheet.dart';

String formatMusicDuration(Duration? duration) {
  if (duration == null || duration <= Duration.zero) return '--:--';
  return formatDuration(duration);
}

/// 音乐子页面底部留白（移动端需避开底部迷你播放条与标签栏）。
double musicBottomInset(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  if (width >= 720) return 32;
  return MediaQuery.paddingOf(context).bottom + 140;
}

T? findFirstOrNull<T>(Iterable<T> items, bool Function(T item) test) {
  for (final item in items) {
    if (test(item)) return item;
  }
  return null;
}

Duration totalMusicDuration(Iterable<MusicTrack> tracks) {
  return tracks.fold(Duration.zero, (sum, t) => sum + (t.duration ?? Duration.zero));
}

/// 播放一个曲目集合；random 为 true 时开启随机并随机选首曲。
Future<void> playMusicCollection(
  WidgetRef ref,
  List<MusicTrack> tracks, {
  bool random = false,
}) async {
  if (tracks.isEmpty) return;
  final notifier = ref.read(musicPlaybackProvider.notifier);
  if (random) {
    if (!ref.read(musicPlaybackProvider).shuffle) {
      await notifier.toggleShuffle();
    }
    final start = math.Random().nextInt(tracks.length);
    await notifier.playTracks(tracks, startIndex: start);
  } else {
    await notifier.playTracks(tracks, startIndex: 0);
  }
}

/// 元数据 / 歌词 / 封面来源的中文展示名。
String musicSourceLabel(String? source) {
  switch (source) {
    case 'embedded':
      return '内嵌标签';
    case 'sibling':
      return '同目录文件';
    case 'netease':
      return '网易云音乐';
    case 'qq':
      return 'QQ 音乐';
    case 'lrclib':
      return 'LRCLIB';
    case 'manual':
      return '手动编辑';
    case 'local':
      return '本地缓存';
    case null:
    case '':
      return '无';
    default:
      return source;
  }
}

/// 专辑 / 曲目封面：读取本地封面缓存文件，缺失时显示渐变占位。
class MusicCover extends ConsumerWidget {
  final MusicTrack track;
  final double size;
  final double radius;
  final double iconSize;

  const MusicCover({
    super.key,
    required this.track,
    required this.size,
    this.radius = 12,
    this.iconSize = 22,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final store = ref.watch(musicCatalogStoreProvider);
    final path = store.coverPath(
      track.serverId,
      MusicCatalogStore.albumCoverKey(track),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size,
        height: size,
        child: path != null
            ? Image.file(
                File(path),
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => _placeholder(),
              )
            : _placeholder(),
      ),
    );
  }

  Widget _placeholder() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppTheme.surfaceHigh, AppTheme.surfaceHighest],
        ),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        size: iconSize,
        color: AppTheme.primarySoft.withValues(alpha: 0.72),
      ),
    );
  }
}

/// 胶囊标签（音质 / 来源等）。
class MusicBadge extends StatelessWidget {
  final String label;
  final Color? color;
  final Color? background;

  const MusicBadge(
    this.label, {
    super.key,
    this.color,
    this.background,
  });

  @override
  Widget build(BuildContext context) {
    final fg = color ?? AppTheme.primarySoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.2),
      decoration: BoxDecoration(
        color: background ?? fg.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: fg.withValues(alpha: 0.26), width: 0.6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          height: 1.3,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

/// 歌曲列表行：封面、标题、歌手/专辑、时长、喜欢与更多操作。
class MusicTrackTile extends ConsumerWidget {
  final MusicTrack track;

  /// 播放上下文（点击时以该列表作为播放队列）。
  final List<MusicTrack> contextTracks;
  final int index;
  final String? playlistId;
  final bool showCover;
  final bool showIndex;

  const MusicTrackTile({
    super.key,
    required this.track,
    required this.contextTracks,
    required this.index,
    this.playlistId,
    this.showCover = true,
    this.showIndex = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentTrackId = ref.watch(
      musicPlaybackProvider.select((s) => s.currentTrackId),
    );
    final playing = ref.watch(
      musicPlaybackProvider.select((s) => s.playing),
    );
    final isFavorite = ref.watch(
      musicLibraryProvider.select(
        (l) => l.userData.favoriteIds.contains(track.id),
      ),
    );
    final isCurrent = currentTrackId == track.id;

    return Material(
      color: isCurrent
          ? AppTheme.primary.withValues(alpha: 0.08)
          : Colors.transparent,
      child: InkWell(
        onTap: () {
          unawaited(
            ref.read(musicPlaybackProvider.notifier).playFromList(
              contextTracks,
              index,
            ),
          );
        },
        onLongPress: () => showTrackActions(
          context,
          track,
          playlistId: playlistId,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Row(
            children: [
              if (showIndex)
                SizedBox(
                  width: 26,
                  child: isCurrent && playing
                      ? const Icon(
                          Icons.graphic_eq_rounded,
                          size: 17,
                          color: AppTheme.primary,
                        )
                      : Text(
                          '${index + 1}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.textTertiary,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                ),
              if (showCover) ...[
                MusicCover(track: track, size: 46, radius: 10, iconSize: 20),
                const SizedBox(width: 11),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            track.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              height: 1.3,
                              color: isCurrent
                                  ? AppTheme.primary
                                  : AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        MusicBadge(
                          track.qualityLabel,
                          color: track.format == 'FLAC' ||
                                  track.format == 'WAV' ||
                                  track.format == 'WAVE'
                              ? AppTheme.accentGold
                              : AppTheme.textSecondary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${track.displayArtist} · ${track.displayAlbum}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Text(
                formatMusicDuration(track.duration),
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textTertiary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              IconButton(
                tooltip: isFavorite ? '取消喜欢' : '喜欢',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                icon: Icon(
                  isFavorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: 18,
                  color: isFavorite
                      ? AppTheme.primary
                      : AppTheme.textTertiary,
                ),
                onPressed: () {
                  unawaited(
                    ref
                        .read(musicLibraryProvider.notifier)
                        .toggleFavorite(track.id),
                  );
                },
              ),
              IconButton(
                tooltip: '更多',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                icon: const Icon(
                  Icons.more_vert_rounded,
                  size: 18,
                  color: AppTheme.textSecondary,
                ),
                onPressed: () => showTrackActions(
                  context,
                  track,
                  playlistId: playlistId,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 渐变图标封面（喜欢 / 歌单 / 歌手等无封面或占位场景）。
class MusicIconCover extends StatelessWidget {
  final IconData? icon;
  final String? text;
  final double size;
  final double radius;
  final bool circle;
  final List<Color>? colors;
  final Color? foreground;

  const MusicIconCover({
    super.key,
    this.icon,
    this.text,
    this.size = 120,
    this.radius = 16,
    this.circle = false,
    this.colors,
    this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    final fg = foreground ?? AppTheme.primarySoft;
    final palette =
        colors ?? const [AppTheme.surfaceHigh, AppTheme.surfaceHighest];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle ? null : BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette,
        ),
        border: Border.all(color: AppTheme.border, width: 0.8),
      ),
      child: text != null
          ? Text(
              text!,
              style: TextStyle(
                fontSize: size * 0.4,
                fontWeight: FontWeight.w800,
                color: fg,
              ),
            )
          : Icon(
              icon ?? Icons.music_note_rounded,
              size: size * 0.38,
              color: fg,
            ),
    );
  }
}

/// 集合页顶部头图区：封面/头像 + 标题 + 统计 + 播放全部 / 随机播放。
class MusicCollectionHeader extends ConsumerWidget {
  final Widget leading;
  final String title;
  final String subtitle;
  final List<MusicTrack> tracks;
  final bool center;

  const MusicCollectionHeader({
    super.key,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.tracks,
    this.center = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment:
            center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          leading,
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: center ? TextAlign.center : TextAlign.start,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              height: 1.25,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: center ? TextAlign.center : TextAlign.start,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppTheme.textSecondary,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: center ? WrapAlignment.center : WrapAlignment.start,
            children: [
              SizedBox(
                height: 42,
                child: FilledButton.icon(
                  onPressed: tracks.isEmpty
                      ? null
                      : () => unawaited(playMusicCollection(ref, tracks)),
                  icon: const Icon(Icons.play_arrow_rounded, size: 20),
                  label: Text('播放全部 (${tracks.length})'),
                ),
              ),
              SizedBox(
                height: 42,
                child: OutlinedButton.icon(
                  onPressed: tracks.isEmpty
                      ? null
                      : () => unawaited(
                          playMusicCollection(ref, tracks, random: true),
                        ),
                  icon: const Icon(Icons.shuffle_rounded, size: 17),
                  label: const Text('随机播放'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 歌曲列表 Sliver：供音乐集合 / 详情页复用。
class MusicTrackSliver extends StatelessWidget {
  final List<MusicTrack> tracks;
  final String? playlistId;
  final bool showCover;
  final bool showIndex;
  final EdgeInsetsGeometry padding;

  const MusicTrackSliver({
    super.key,
    required this.tracks,
    this.playlistId,
    this.showCover = true,
    this.showIndex = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 4),
  });

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: padding,
      sliver: SliverList.builder(
        itemCount: tracks.length,
        itemBuilder: (context, index) {
          final track = tracks[index];
          return MusicTrackTile(
            key: ValueKey(track.id),
            track: track,
            contextTracks: tracks,
            index: index,
            playlistId: playlistId,
            showCover: showCover,
            showIndex: showIndex,
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 定时关闭（睡眠定时）
// ---------------------------------------------------------------------------

const _kSleepMinutes = [15, 30, 45, 60, 90];

String formatSleepRemaining(Duration duration) {
  final total = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  if (h > 0) return '$h:${two(m)}:${two(s)}';
  return '${two(m)}:${two(s)}';
}

Future<void> showMusicSleepTimerSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => const _SleepTimerSheet(),
  );
}

class _SleepTimerSheet extends ConsumerWidget {
  const _SleepTimerSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playback = ref.watch(musicPlaybackProvider);
    final notifier = ref.read(musicPlaybackProvider.notifier);
    final remaining = playback.sleepRemaining;
    final afterTrack = playback.sleepAfterTrack;
    final active = remaining != null || afterTrack;
    final status = remaining != null
        ? '剩余 ${formatSleepRemaining(remaining)}'
        : (afterTrack ? '将在当前歌曲播放结束后停止' : '未开启');

    void close() => Navigator.of(context).pop();

    Widget row({
      required IconData icon,
      required String label,
      required bool selected,
      required VoidCallback onTap,
    }) {
      return InkWell(
        onTap: () {
          close();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? AppTheme.primary : AppTheme.textSecondary,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: selected ? AppTheme.primary : AppTheme.textPrimary,
                  ),
                ),
              ),
              if (selected)
                const Icon(
                  Icons.check_rounded,
                  size: 19,
                  color: AppTheme.primary,
                ),
            ],
          ),
        ),
      );
    }

    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(
          top: BorderSide(color: AppTheme.borderStrong, width: 0.8),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                child: Row(
                  children: [
                    const Icon(
                      Icons.bedtime_outlined,
                      size: 20,
                      color: AppTheme.primarySoft,
                    ),
                    const SizedBox(width: 10),
                    const Text(
                      '定时关闭',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      status,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: active
                            ? AppTheme.primarySoft
                            : AppTheme.textTertiary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppTheme.border),
              row(
                icon: Icons.timer_off_outlined,
                label: '关闭定时',
                selected: !active,
                onTap: () => unawaited(notifier.setSleepTimer(null)),
              ),
              for (final minutes in _kSleepMinutes)
                row(
                  icon: Icons.timer_outlined,
                  label: '$minutes 分钟',
                  selected: false,
                  onTap: () => unawaited(
                    notifier.setSleepTimer(Duration(minutes: minutes)),
                  ),
                ),
              row(
                icon: Icons.music_note_outlined,
                label: '播完当前歌曲后停止',
                selected: afterTrack,
                onTap: () => unawaited(notifier.setSleepAfterTrack(true)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

