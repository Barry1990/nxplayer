import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../domain/music/lyric_parser.dart';
import '../../domain/music/music_models.dart';
import 'music_library_providers.dart';
import 'music_playback_providers.dart';
import 'music_widgets.dart';
import 'queue_sheet.dart';
import 'track_sheet.dart';

/// 正在播放页：封面 / 同步歌词切换、进度拖动、随机 / 循环、队列与歌曲信息。
class NowPlayingPage extends ConsumerStatefulWidget {
  const NowPlayingPage({super.key});

  @override
  ConsumerState<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends ConsumerState<NowPlayingPage> {
  bool _showLyrics = false;
  double? _dragMs;
  int _lastLineIndex = -1;
  String? _lastLineTrackId;
  final Map<int, GlobalKey> _lineKeys = {};

  void _scrollToLine(int index) {
    if (!mounted || index < 0) return;
    final target = _lineKeys[index]?.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      alignment: 0.42,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final playback = ref.watch(musicPlaybackProvider);
    final track = ref.watch(musicCurrentTrackProvider);
    final settings = ref.watch(musicSettingsProvider);

    ref.listen<MusicPlaybackState>(musicPlaybackProvider, (previous, next) {
      if (next.error != null && previous?.error != next.error) {
        final message = next.error!;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(message)));
          ref.read(musicPlaybackProvider.notifier).clearError();
        });
      }
    });

    if (track == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('正在播放')),
        body: const Center(
          child: Text(
            '当前没有正在播放的歌曲',
            style: TextStyle(color: AppTheme.textSecondary, fontSize: 14),
          ),
        ),
      );
    }

    final isFavorite = ref.watch(
      musicLibraryProvider.select(
        (l) => l.userData.favoriteIds.contains(track.id),
      ),
    );
    final store = ref.watch(musicCatalogStoreProvider);
    final rawLyric = store.loadLyric(track.serverId, track.fsId);
    final lyric = rawLyric?.copyWithOffset(settings.lyricOffsetMs);
    final lineIndex = (lyric != null && lyric.isSynced)
        ? lyric.lineIndexAt(playback.position)
        : -1;

    if (_lastLineTrackId != track.id) {
      _lastLineTrackId = track.id;
      _lastLineIndex = -1;
      _lineKeys.clear();
    }
    if (lineIndex != _lastLineIndex) {
      _lastLineIndex = lineIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToLine(lineIndex));
    }

    final notifier = ref.read(musicPlaybackProvider.notifier);
    final screenWidth = MediaQuery.sizeOf(context).width;

    return Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFF241A15),
                    AppTheme.background,
                    Color(0xFF05070B),
                  ],
                  stops: [0.0, 0.5, 1.0],
                ),
              ),
            ),
          ),
          Positioned(
            top: -140,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Container(
                height: 440,
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: [
                      AppTheme.primary.withValues(alpha: 0.2),
                      Colors.transparent,
                    ],
                    radius: 0.72,
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                _buildTopBar(context, track),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 860 &&
                          constraints.maxHeight >= 420;
                      final maxContentWidth =
                          wide ? 1120.0 : math.min(screenWidth, 620.0);
                      return Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: maxContentWidth),
                          child: wide
                              ? _buildWideBody(
                                  context: context,
                                  constraints: constraints,
                                  track: track,
                                  lyric: lyric,
                                  lineIndex: lineIndex,
                                  fontSize: settings.lyricFontSize,
                                )
                              : _buildNarrowBody(
                                  context: context,
                                  constraints: constraints,
                                  track: track,
                                  lyric: lyric,
                                  lineIndex: lineIndex,
                                  fontSize: settings.lyricFontSize,
                                ),
                        ),
                      );
                    },
                  ),
                ),
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildProgress(playback, track, notifier),
                          const SizedBox(height: 2),
                          _buildControls(playback, notifier),
                          const SizedBox(height: 2),
                          _buildBottomActions(
                            context: context,
                            ref: ref,
                            track: track,
                            isFavorite: isFavorite,
                            playback: playback,
                            notifier: notifier,
                            showLyricsToggle: screenWidth < 860,
                          ),
                          if (screenWidth >= 760) _buildVolumeRow(playback, notifier),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, MusicTrack track) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: '返回',
            icon: const Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 32,
              color: AppTheme.textPrimary,
            ),
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/music');
              }
            },
          ),
          Expanded(
            child: Column(
              children: [
                const Text(
                  '正在播放',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.4,
                    color: AppTheme.textTertiary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  track.displayAlbum,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '更多',
            icon: const Icon(
              Icons.more_horiz_rounded,
              size: 24,
              color: AppTheme.textPrimary,
            ),
            onPressed: () => showTrackActions(context, track),
          ),
        ],
      ),
    );
  }

  Widget _buildWideBody({
    required BuildContext context,
    required BoxConstraints constraints,
    required MusicTrack track,
    required MusicLyric? lyric,
    required int lineIndex,
    required double fontSize,
  }) {
    final coverSize = math
        .min(constraints.maxHeight - 160, 360.0)
        .clamp(200.0, 360.0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Center(
              child: _buildCoverSide(
                track: track,
                coverSize: coverSize,
              ),
            ),
          ),
          const SizedBox(width: 36),
          Expanded(
            flex: 6,
            child: _buildLyricsSide(
              track: track,
              lyric: lyric,
              lineIndex: lineIndex,
              fontSize: fontSize,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNarrowBody({
    required BuildContext context,
    required BoxConstraints constraints,
    required MusicTrack track,
    required MusicLyric? lyric,
    required int lineIndex,
    required double fontSize,
  }) {
    final coverSize = math
        .min(
          math.min(constraints.maxWidth - 84, 340.0),
          math.max(140.0, constraints.maxHeight - 180),
        )
        .clamp(140.0, 340.0);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _showLyrics = !_showLyrics),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 240),
        child: _showLyrics
            ? KeyedSubtree(
                key: ValueKey('lyrics_${track.id}'),
                child: _buildLyricsSide(
                  track: track,
                  lyric: lyric,
                  lineIndex: lineIndex,
                  fontSize: fontSize,
                ),
              )
            : KeyedSubtree(
                key: ValueKey('cover_${track.id}'),
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: _buildCoverSide(
                      track: track,
                      coverSize: coverSize,
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildCoverSide({required MusicTrack track, required double coverSize}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 42,
                offset: const Offset(0, 20),
              ),
              BoxShadow(
                color: AppTheme.primary.withValues(alpha: 0.14),
                blurRadius: 64,
                spreadRadius: 2,
              ),
            ],
          ),
          child: MusicCover(
            track: track,
            size: coverSize,
            radius: 22,
            iconSize: coverSize * 0.26,
          ),
        ),
        const SizedBox(height: 24),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Text(
            track.displayTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              height: 1.25,
              color: AppTheme.textPrimary,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${track.displayArtist} · ${track.displayAlbum}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13.5,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          alignment: WrapAlignment.center,
          children: [
            MusicBadge(track.qualityLabel, color: AppTheme.accentGold),
            MusicBadge(track.format),
            if (track.year != null && track.year! > 0)
              MusicBadge('${track.year}'),
          ],
        ),
      ],
    );
  }

  Widget _buildLyricsSide({
    required MusicTrack track,
    required MusicLyric? lyric,
    required int lineIndex,
    required double fontSize,
  }) {
    if (lyric == null || lyric.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.lyrics_outlined,
                size: 36,
                color: AppTheme.textTertiary,
              ),
              const SizedBox(height: 12),
              const Text(
                '暂无歌词',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                '播放时会自动从网易云 / QQ 音乐 / LRCLIB 匹配歌词\n也可以在“歌曲信息”中手动编辑或导入',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.55,
                  color: AppTheme.textTertiary,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (!lyric.isSynced) {
      final plain = lyric.plainText ?? '';
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 28),
        child: Text(
          plain,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: fontSize,
            height: 1.75,
            color: AppTheme.textPrimary.withValues(alpha: 0.86),
          ),
        ),
      );
    }
    final lines = lyric.lines;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 150),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < lines.length; i++)
            _buildLyricLine(
              index: i,
              line: lines[i],
              active: i == lineIndex,
              fontSize: fontSize,
            ),
        ],
      ),
    );
  }

  Widget _buildLyricLine({
    required int index,
    required LyricLine line,
    required bool active,
    required double fontSize,
  }) {
    final key = _lineKeys.putIfAbsent(index, GlobalKey.new);
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      child: Column(
        children: [
          AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 220),
            style: TextStyle(
              fontSize: active ? fontSize + 3 : fontSize,
              fontWeight: active ? FontWeight.w800 : FontWeight.w500,
              height: 1.35,
              color: active
                  ? AppTheme.textPrimary
                  : AppTheme.textSecondary.withValues(alpha: 0.62),
            ),
            child: Text(
              line.text,
              textAlign: TextAlign.center,
            ),
          ),
          if (line.translation != null &&
              line.translation!.trim().isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              line.translation!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: (fontSize - 4).clamp(11.5, 22.0),
                height: 1.35,
                color: active
                    ? AppTheme.textPrimary.withValues(alpha: 0.78)
                    : AppTheme.textTertiary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProgress(
    MusicPlaybackState playback,
    MusicTrack track,
    MusicPlaybackNotifier notifier,
  ) {
    final durationMs = playback.duration > Duration.zero
        ? playback.duration.inMilliseconds
        : (track.durationMs ?? 0);
    final rawPosition = _dragMs ?? playback.position.inMilliseconds.toDouble();
    final maxMs = durationMs > 0 ? durationMs.toDouble() : 1.0;
    final clamped = rawPosition.clamp(0.0, maxMs);
    final currentLabel = formatDuration(Duration(milliseconds: clamped.round()));
    final totalLabel = durationMs > 0
        ? formatDuration(Duration(milliseconds: durationMs))
        : '--:--';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
          ),
          child: Slider(
            value: clamped,
            max: maxMs,
            onChanged: durationMs > 0
                ? (value) => setState(() => _dragMs = value)
                : null,
            onChangeEnd: durationMs > 0
                ? (value) {
                    setState(() => _dragMs = null);
                    unawaited(
                      notifier.seek(Duration(milliseconds: value.round())),
                    );
                  }
                : null,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              Text(
                currentLabel,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textTertiary,
                ),
              ),
              const Spacer(),
              if (playback.buffering && playback.playing)
                const Text(
                  '缓冲中…',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppTheme.primarySoft,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              const Spacer(),
              Text(
                totalLabel,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textTertiary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildControls(
    MusicPlaybackState playback,
    MusicPlaybackNotifier notifier,
  ) {
    final repeatIcon = playback.repeat == MusicRepeatMode.one
        ? Icons.repeat_one_rounded
        : Icons.repeat_rounded;
    final repeatActive = playback.repeat != MusicRepeatMode.off;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        IconButton(
          tooltip: playback.shuffle ? '关闭随机播放' : '随机播放',
          icon: Icon(
            Icons.shuffle_rounded,
            size: 22,
            color: playback.shuffle
                ? AppTheme.primary
                : AppTheme.textSecondary,
          ),
          onPressed: () => unawaited(notifier.toggleShuffle()),
        ),
        IconButton(
          tooltip: '上一首',
          icon: const Icon(
            Icons.skip_previous_rounded,
            size: 38,
            color: AppTheme.textPrimary,
          ),
          onPressed: () => unawaited(notifier.skipPrevious()),
        ),
        GestureDetector(
          onTap: () => unawaited(notifier.togglePlay()),
          child: Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: AppTheme.brandGradient,
              boxShadow: [
                BoxShadow(
                  color: AppTheme.primary.withValues(alpha: 0.4),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: playback.loading
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.6,
                      color: Color(0xFF1C0C02),
                    ),
                  )
                : Icon(
                    playback.playing
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 38,
                    color: const Color(0xFF1C0C02),
                  ),
          ),
        ),
        IconButton(
          tooltip: '下一首',
          icon: const Icon(
            Icons.skip_next_rounded,
            size: 38,
            color: AppTheme.textPrimary,
          ),
          onPressed: () => unawaited(notifier.skipNext()),
        ),
        IconButton(
          tooltip: '播放模式：${playback.repeat.label}',
          icon: Icon(
            repeatIcon,
            size: 22,
            color: repeatActive ? AppTheme.primary : AppTheme.textTertiary,
          ),
          onPressed: () {
            final next = switch (playback.repeat) {
              MusicRepeatMode.off => MusicRepeatMode.all,
              MusicRepeatMode.all => MusicRepeatMode.one,
              MusicRepeatMode.one => MusicRepeatMode.off,
            };
            unawaited(notifier.setRepeat(next));
          },
        ),
      ],
    );
  }

  Widget _buildBottomActions({
    required BuildContext context,
    required WidgetRef ref,
    required MusicTrack track,
    required bool isFavorite,
    required MusicPlaybackState playback,
    required MusicPlaybackNotifier notifier,
    required bool showLyricsToggle,
  }) {
    final favoriteButton = IconButton(
      tooltip: isFavorite ? '取消喜欢' : '喜欢',
      icon: Icon(
        isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        size: 23,
        color: isFavorite ? AppTheme.primary : AppTheme.textSecondary,
      ),
      onPressed: () {
        unawaited(
          ref.read(musicLibraryProvider.notifier).toggleFavorite(track.id),
        );
      },
    );
    final sleepActive =
        playback.sleepRemaining != null || playback.sleepAfterTrack;
    final sleepTooltip = playback.sleepRemaining != null
        ? '定时关闭 · 剩余 ${formatSleepRemaining(playback.sleepRemaining!)}'
        : (playback.sleepAfterTrack ? '定时关闭 · 播完当前歌曲后停止' : '定时关闭');
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        favoriteButton,
        if (showLyricsToggle)
          IconButton(
            tooltip: _showLyrics ? '显示封面' : '显示歌词',
            icon: Icon(
              _showLyrics ? Icons.album_rounded : Icons.lyrics_rounded,
              size: 23,
              color: _showLyrics ? AppTheme.primary : AppTheme.textSecondary,
            ),
            onPressed: () => setState(() => _showLyrics = !_showLyrics),
          ),
        IconButton(
          tooltip: '播放队列',
          icon: const Icon(
            Icons.queue_music_rounded,
            size: 23,
            color: AppTheme.textSecondary,
          ),
          onPressed: () => showMusicQueueSheet(context),
        ),
        IconButton(
          tooltip: sleepTooltip,
          icon: Icon(
            sleepActive ? Icons.bedtime_rounded : Icons.bedtime_outlined,
            size: 23,
            color: sleepActive ? AppTheme.primary : AppTheme.textSecondary,
          ),
          onPressed: () => showMusicSleepTimerSheet(context),
        ),
        IconButton(
          tooltip: '歌曲信息与纠错',
          icon: const Icon(
            Icons.info_outline_rounded,
            size: 23,
            color: AppTheme.textSecondary,
          ),
          onPressed: () => showTrackInfoSheet(context, track),
        ),
      ],
    );
  }

  Widget _buildVolumeRow(
    MusicPlaybackState playback,
    MusicPlaybackNotifier notifier,
  ) {
    return Row(
      children: [
        const Icon(
          Icons.volume_up_rounded,
          size: 18,
          color: AppTheme.textTertiary,
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
            ),
            child: Slider(
              value: playback.volume.clamp(0.0, 100.0),
              max: 100,
              onChanged: (value) => unawaited(notifier.setVolume(value)),
            ),
          ),
        ),
        SizedBox(
          width: 36,
          child: Text(
            '${playback.volume.round()}%',
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 11.5,
              color: AppTheme.textTertiary,
            ),
          ),
        ),
      ],
    );
  }
}
