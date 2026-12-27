import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/player_mpv/hls_manifest_normalizer.dart';
import '../../data/player_mpv/mpv_player_engine.dart';
import '../../domain/models/media_item.dart';
import '../../domain/models/playback_info.dart';
import '../../domain/models/player_settings.dart';
import '../../domain/player/player_engine.dart';
import '../../domain/providers/media_server_provider.dart';
import '../app_providers.dart';
import '../widgets/glass_surface.dart';

enum _VideoAspectMode {
  fit('自适应'),
  fill('铺满屏幕'),
  ratio16x9('16:9'),
  ratio4x3('4:3');

  final String label;
  const _VideoAspectMode(this.label);

  _VideoAspectMode next() {
    final values = _VideoAspectMode.values;
    return values[(index + 1) % values.length];
  }
}

class PlayerPage extends ConsumerStatefulWidget {
  final String itemId;
  final MediaItem? initialItem;
  final int? startPositionTicks;

  const PlayerPage({
    super.key,
    required this.itemId,
    this.initialItem,
    this.startPositionTicks,
  });

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> {
  final FocusNode _focusNode = FocusNode();

  late final MpvPlayerEngine _engine;
  final HlsManifestNormalizer _hlsNormalizer = HlsManifestNormalizer();
  NormalizedHlsResult? _activeHlsResult;
  MediaServerProvider? _serverProvider;

  late String _currentItemId;
  MediaItem? _currentItem;
  PlaybackInfo? _playbackInfo;
  MediaSourceInfo? _activeSource;
  List<MediaItem> _episodes = const [];

  bool _initializing = true;
  String? _error;
  bool _showControls = true;
  bool _showHud = false;
  bool _isDraggingSeek = false;
  double _dragSeekMs = 0;

  // Infuse 手势状态
  _VideoAspectMode _aspectMode = _VideoAspectMode.fit;
  bool _isLongPressSpeeding = false;
  double _rateBeforeLongPress = 1.0;
  bool _isGestureSeeking = false;
  Duration _gestureSeekStartPos = Duration.zero;
  Duration _gestureSeekTargetPos = Duration.zero;
  double _gestureDragAccumX = 0;
  bool _isGestureVolume = false;

  // 中央/侧边临时提示胶囊
  String? _feedbackText;
  IconData? _feedbackIcon;
  Alignment _feedbackAlignment = Alignment.center;
  Timer? _feedbackTimer;

  bool _isPlaying = false;
  bool _isBuffering = true;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffered = Duration.zero;
  double _volume = 100;
  double _previousVolume = 100;
  double _rate = 1.0;

  List<EngineTrack> _audioTracks = const [];
  List<EngineTrack> _subtitleTracks = const [];
  EngineTrack? _activeAudioTrack;
  EngineTrack? _activeSubtitleTrack;
  DecoderStats _decoderStats = const DecoderStats();

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _hideControlsTimer;
  Timer? _progressReportTimer;
  Timer? _hudTimer;
  DateTime? _seekLockUntil;
  bool _stoppedReported = false;

  @override
  void initState() {
    super.initState();
    _currentItemId = widget.itemId;
    _currentItem = widget.initialItem;

    final settings = ref.read(playerSettingsProvider);
    _engine = MpvPlayerEngine(initialSettings: settings);
    _rate = settings.defaultSpeed;
    _serverProvider = ref.read(mediaServerProvider);

    _bindStreams();
    _initPlayback(
      settings: settings,
      itemId: _currentItemId,
      startTicksOverride: widget.startPositionTicks,
    );
    _loadEpisodesIfNeeded(_currentItem);
    WakelockPlus.enable().catchError((_) {});
  }

  void _bindStreams() {
    _subs.addAll([
      _engine.playingStream.listen((playing) {
        if (!mounted) return;
        setState(() => _isPlaying = playing);
        if (playing) {
          _scheduleHideControls();
        } else {
          _hideControlsTimer?.cancel();
          setState(() => _showControls = true);
        }
      }),
      _engine.bufferingStream.listen((buffering) {
        if (mounted) setState(() => _isBuffering = buffering);
      }),
      _engine.positionStream.listen((pos) {
        final locked = _seekLockUntil != null &&
            DateTime.now().isBefore(_seekLockUntil!);
        if (mounted && !_isDraggingSeek && !_isGestureSeeking && !locked) {
          setState(() => _position = pos);
        }
      }),
      _engine.durationStream.listen((dur) {
        if (mounted) setState(() => _duration = dur);
      }),
      _engine.bufferStream.listen((buf) {
        if (mounted) setState(() => _buffered = buf);
      }),
      _engine.volumeStream.listen((vol) {
        if (mounted) setState(() => _volume = vol);
      }),
      _engine.rateStream.listen((rate) {
        if (mounted) setState(() => _rate = rate);
      }),
      _engine.audioTracksStream.listen((tracks) {
        if (mounted) setState(() => _audioTracks = tracks);
      }),
      _engine.subtitleTracksStream.listen((tracks) {
        if (mounted) setState(() => _subtitleTracks = tracks);
      }),
      _engine.activeAudioTrackStream.listen((track) {
        if (mounted) setState(() => _activeAudioTrack = track);
      }),
      _engine.activeSubtitleTrackStream.listen((track) {
        if (mounted) setState(() => _activeSubtitleTrack = track);
      }),
      _engine.errorStream.listen((msg) {
        if (msg.isNotEmpty && mounted) {
          setState(() => _error = '播放错误：$msg');
        }
      }),
    ]);
  }

  Future<void> _loadEpisodesIfNeeded(MediaItem? item) async {
    final provider = _serverProvider;
    if (provider == null || item == null) return;
    final seriesId = item.seriesId;
    if (seriesId == null || seriesId.isEmpty) return;

    try {
      final list = await provider.getEpisodes(
        seriesId: seriesId,
        seasonId: item.seasonId,
      );
      if (mounted && list.isNotEmpty) {
        setState(() => _episodes = list);
      }
    } catch (_) {
      // 忽略分集列表加载失败，不阻塞播放
    }
  }

  int get _currentEpisodeIndex {
    if (_episodes.isEmpty) return -1;
    return _episodes.indexWhere((e) => e.id == _currentItemId);
  }

  MediaItem? get _previousEpisode {
    final idx = _currentEpisodeIndex;
    return idx > 0 ? _episodes[idx - 1] : null;
  }

  MediaItem? get _nextEpisode {
    final idx = _currentEpisodeIndex;
    return (idx >= 0 && idx < _episodes.length - 1) ? _episodes[idx + 1] : null;
  }

  void _cleanupHlsTemp() {
    final prev = _activeHlsResult;
    _activeHlsResult = null;
    if (prev != null) {
      unawaited(prev.cleanup());
    }
  }

  Future<void> _switchToEpisode(MediaItem episode) async {
    _reportStoppedOnce();
    _cleanupHlsTemp();
    _progressReportTimer?.cancel();

    setState(() {
      _currentItemId = episode.id;
      _currentItem = episode;
      _initializing = true;
      _error = null;
      _stoppedReported = false;
      _position = Duration.zero;
      _duration = Duration.zero;
      _buffered = Duration.zero;
      _audioTracks = const [];
      _subtitleTracks = const [];
      _activeAudioTrack = null;
      _activeSubtitleTrack = null;
      _showControls = true;
    });

    final settings = ref.read(playerSettingsProvider);
    await _initPlayback(
      settings: settings,
      itemId: episode.id,
      startTicksOverride: episode.shouldResume ? episode.playbackPositionTicks : 0,
    );
  }

  Future<void> _initPlayback({
    required PlayerSettings settings,
    required String itemId,
    int? startTicksOverride,
  }) async {
    final provider = _serverProvider;
    if (provider == null) {
      setState(() {
        _error = '尚未连接媒体服务器';
        _initializing = false;
      });
      return;
    }

    try {
      await _engine.applySettings(settings);
      final playbackInfo = await provider.getPlaybackInfo(itemId);
      if (!mounted || itemId != _currentItemId) return;

      final source = playbackInfo.primarySource;
      if (source == null || source.directPlayUrl.isEmpty) {
        throw StateError('未获取到可用的直连播放地址');
      }

      _playbackInfo = playbackInfo;
      _activeSource = source;

      final startTicks = startTicksOverride ??
          ((_currentItem?.shouldResume ?? false)
              ? _currentItem!.playbackPositionTicks
              : 0);
      final startPosition = startTicks > 0
          ? Duration(microseconds: startTicks ~/ 10)
          : Duration.zero;

      final hlsResult = await _hlsNormalizer.prepareIfHls(
        url: source.directPlayUrl,
        headers: provider.playbackHeaders,
        container: source.container,
        sizeBytes: source.sizeBytes,
      );
      if (!mounted || itemId != _currentItemId) {
        unawaited(hlsResult?.cleanup());
        return;
      }
      _cleanupHlsTemp();
      _activeHlsResult = hlsResult;

      await _engine.open(
        url: hlsResult?.localFilePath ?? source.directPlayUrl,
        startPosition: startPosition,
        headers: provider.playbackHeaders,
        autoPlay: true,
      );

      if (mounted) {
        setState(() => _initializing = false);
        _scheduleHideControls();
        _focusNode.requestFocus();
      }

      unawaited(
        provider.reportPlaybackStart(
          itemId: itemId,
          mediaSourceId: source.id,
          playSessionId: playbackInfo.playSessionId,
          position: startPosition,
        ),
      );

      _progressReportTimer?.cancel();
      _progressReportTimer = Timer.periodic(
        const Duration(seconds: 15),
        (_) => _reportProgress(),
      );
    } catch (e) {
      if (mounted && itemId == _currentItemId) {
        setState(() {
          _error = '起播失败：$e';
          _initializing = false;
        });
      }
    }
  }

  void _reportProgress() {
    final provider = _serverProvider;
    final info = _playbackInfo;
    final source = _activeSource;
    if (provider == null || info == null || source == null) return;

    unawaited(
      provider.reportPlaybackProgress(
        itemId: _currentItemId,
        mediaSourceId: source.id,
        playSessionId: info.playSessionId,
        position: _engine.position,
        isPaused: !_engine.isPlaying,
      ),
    );
  }

  void _reportStoppedOnce() {
    if (_stoppedReported) return;
    _stoppedReported = true;
    final provider = _serverProvider;
    final info = _playbackInfo;
    final source = _activeSource;
    if (provider == null || info == null || source == null) return;

    unawaited(
      provider.reportPlaybackStopped(
        itemId: _currentItemId,
        mediaSourceId: source.id,
        playSessionId: info.playSessionId,
        position: _engine.position,
      ),
    );
  }

  void _showFeedback(
    String text, {
    IconData? icon,
    Alignment alignment = Alignment.center,
    Duration duration = const Duration(milliseconds: 900),
  }) {
    _feedbackTimer?.cancel();
    setState(() {
      _feedbackText = text;
      _feedbackIcon = icon;
      _feedbackAlignment = alignment;
    });
    _feedbackTimer = Timer(duration, () {
      if (mounted) {
        setState(() => _feedbackText = null);
      }
    });
  }

  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _isPlaying && !_isDraggingSeek && !_isGestureSeeking) {
        setState(() => _showControls = false);
      }
    });
  }

  void _wakeControls() {
    if (!_showControls) {
      setState(() => _showControls = true);
    }
    if (_isPlaying) {
      _scheduleHideControls();
    }
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls && _isPlaying) {
      _scheduleHideControls();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _toggleHud() {
    setState(() => _showHud = !_showHud);
    _hudTimer?.cancel();
    if (_showHud) {
      _refreshStats();
      _hudTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _refreshStats(),
      );
    }
  }

  void _cycleAspectMode() {
    setState(() => _aspectMode = _aspectMode.next());
    _showFeedback(
      '画面比例：${_aspectMode.label}',
      icon: Icons.aspect_ratio_rounded,
    );
  }

  Future<void> _refreshStats() async {
    final stats = await _engine.getDecoderStats();
    if (mounted && _showHud) {
      setState(() => _decoderStats = stats);
    }
  }

  /// 计算有效总时长：
  /// 优先使用 mpv 上报时长，但在 m3u8 / 多 TS 分片出现单片段或缓冲窗口误报时
  /// 自动回退到 Emby 元数据总时长。
  Duration get _effectiveDuration {
    final metaDuration = _activeSource?.duration ?? _currentItem?.duration;
    if (_duration <= Duration.zero) {
      return metaDuration ?? Duration.zero;
    }
    if (metaDuration != null &&
        metaDuration >= const Duration(minutes: 2) &&
        _duration.inMilliseconds < metaDuration.inMilliseconds * 0.5) {
      return metaDuration;
    }
    return _duration;
  }

  Duration _clampPosition(Duration target) {
    final total = _effectiveDuration;
    if (target < Duration.zero) return Duration.zero;
    if (total > Duration.zero && target > total) return total;
    return target;
  }

  void _performSeek(Duration target) {
    _seekLockUntil = DateTime.now().add(const Duration(milliseconds: 450));
    _engine.seek(target);
    setState(() => _position = target);
  }

  void _seekRelative(int seconds, {Alignment? feedbackAlignment}) {
    final clamped = _clampPosition(_position + Duration(seconds: seconds));
    _performSeek(clamped);
    _showFeedback(
      seconds < 0 ? '快退 ${seconds.abs()} 秒' : '快进 $seconds 秒',
      icon: seconds < 0
          ? Icons.fast_rewind_rounded
          : Icons.fast_forward_rounded,
      alignment: feedbackAlignment ??
          (seconds < 0 ? Alignment.centerLeft : Alignment.centerRight),
    );
    _wakeControls();
  }

  void _adjustVolume(double delta) {
    final next = (_volume + delta).clamp(0.0, 100.0);
    _engine.setVolume(next);
    _showFeedback(
      '音量 ${next.round()}%',
      icon: next <= 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
    );
  }

  void _toggleMute() {
    if (_volume > 0) {
      _previousVolume = _volume;
      _engine.setVolume(0);
      _showFeedback('已静音', icon: Icons.volume_off_rounded);
    } else {
      final restored = _previousVolume > 0 ? _previousVolume : 100.0;
      _engine.setVolume(restored);
      _showFeedback('音量 ${restored.round()}%', icon: Icons.volume_up_rounded);
    }
  }

  void _handleDoubleTap(TapDownDetails details, double width) {
    final x = details.localPosition.dx;
    if (x < width * 0.35) {
      _seekRelative(-10, feedbackAlignment: const Alignment(-0.6, 0));
    } else if (x > width * 0.65) {
      _seekRelative(10, feedbackAlignment: const Alignment(0.6, 0));
    } else {
      _engine.playOrPause();
      _showFeedback(
        _isPlaying ? '已暂停' : '继续播放',
        icon: _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
      );
      _wakeControls();
    }
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    if (_initializing || _error != null) return;
    _rateBeforeLongPress = _rate;
    _isLongPressSpeeding = true;
    _engine.setRate(2.0);
    setState(() {});
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    if (!_isLongPressSpeeding) return;
    _isLongPressSpeeding = false;
    _engine.setRate(_rateBeforeLongPress);
    setState(() {});
  }

  void _handleHorizontalDragStart(DragStartDetails details) {
    if (_initializing || _error != null || _effectiveDuration <= Duration.zero) {
      return;
    }
    _hideControlsTimer?.cancel();
    _gestureDragAccumX = 0;
    _gestureSeekStartPos = _position;
    _gestureSeekTargetPos = _position;
    setState(() => _isGestureSeeking = true);
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details, double width) {
    if (!_isGestureSeeking) return;
    _gestureDragAccumX += details.delta.dx;
    // 横跨全屏约对应 120 秒（精细拖拽体验）
    final secondsDelta = (_gestureDragAccumX / width) * 120.0;
    final target = _clampPosition(
      _gestureSeekStartPos + Duration(milliseconds: (secondsDelta * 1000).round()),
    );
    setState(() => _gestureSeekTargetPos = target);
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    if (!_isGestureSeeking) return;
    final target = _gestureSeekTargetPos;
    setState(() => _isGestureSeeking = false);
    _performSeek(target);
    _scheduleHideControls();
  }

  void _handleVerticalDragStart(DragStartDetails details, double width) {
    if (details.localPosition.dx >= width * 0.5) {
      _isGestureVolume = true;
    }
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (!_isGestureVolume) return;
    _adjustVolume(-details.delta.dy * 0.45);
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    _isGestureVolume = false;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final shift = HardwareKeyboard.instance.isShiftPressed;

    switch (event.logicalKey) {
      case LogicalKeyboardKey.space:
      case LogicalKeyboardKey.keyK:
        _engine.playOrPause();
        _showFeedback(
          _isPlaying ? '已暂停' : '继续播放',
          icon: _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
        );
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
        _seekRelative(shift ? -30 : -10);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        _seekRelative(shift ? 30 : 10);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        _adjustVolume(5);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        _adjustVolume(-5);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyM:
        _toggleMute();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyC:
        _cycleAspectMode();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyI:
        _toggleHud();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyA:
        _showAudioSheet();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyS:
        _showSubtitleSheet();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyN:
        final next = _nextEpisode;
        if (next != null) _switchToEpisode(next);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyP:
        final prev = _previousEpisode;
        if (prev != null) _switchToEpisode(prev);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.escape:
        _exitPlayer();
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  void _exitPlayer() {
    _reportStoppedOnce();
    if (mounted) {
      ref.invalidate(homeFeedProvider);
      context.pop();
    }
  }

  Future<void> _showGlassSheet({
    required String title,
    required Widget child,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 520,
              maxHeight: MediaQuery.of(context).size.height * 0.65,
            ),
            child: GlassSurface(
              borderRadius: BorderRadius.circular(22),
              blur: 24,
              color: const Color(0xE612151E),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 20),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Flexible(child: child),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showAudioSheet() async {
    await _showGlassSheet(
      title: '音轨',
      child: _audioTracks.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                '未检测到可选音轨',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            )
          : ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: _audioTracks.length,
              itemBuilder: (context, index) {
                final track = _audioTracks[index];
                final selected = _activeAudioTrack?.id == track.id;
                return ListTile(
                  title: Text(
                    track.displayLabel,
                    style: TextStyle(
                      color: selected ? AppTheme.primary : Colors.white,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                    ),
                  ),
                  trailing: selected
                      ? const Icon(Icons.check_rounded, color: AppTheme.primary)
                      : null,
                  onTap: () {
                    _engine.setAudioTrack(track.id);
                    Navigator.of(context).pop();
                  },
                );
              },
            ),
    );
  }

  Future<void> _showSubtitleSheet() async {
    final externalSubs = _activeSource?.externalSubtitles ?? const [];
    await _showGlassSheet(
      title: '字幕',
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final track in _subtitleTracks)
            ListTile(
              title: Text(
                track.displayLabel,
                style: TextStyle(
                  color: _activeSubtitleTrack?.id == track.id
                      ? AppTheme.primary
                      : Colors.white,
                  fontWeight: _activeSubtitleTrack?.id == track.id
                      ? FontWeight.w700
                      : FontWeight.w400,
                ),
              ),
              trailing: _activeSubtitleTrack?.id == track.id
                  ? const Icon(Icons.check_rounded, color: AppTheme.primary)
                  : null,
              onTap: () {
                _engine.setSubtitleTrack(track.id);
                Navigator.of(context).pop();
              },
            ),
          if (externalSubs.isNotEmpty) ...[
            const Divider(),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Text(
                'Emby 外挂字幕',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
            ),
            for (final sub in externalSubs)
              ListTile(
                leading: const Icon(Icons.subtitles_outlined, size: 20),
                title: Text(sub.displayName),
                onTap: () {
                  _engine.loadExternalSubtitle(
                    url: sub.externalUrl!,
                    title: sub.title,
                    language: sub.language,
                  );
                  Navigator.of(context).pop();
                },
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _showEpisodesSheet() async {
    await _showGlassSheet(
      title: '选集',
      child: ListView.separated(
        shrinkWrap: true,
        padding: const EdgeInsets.all(12),
        itemCount: _episodes.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final ep = _episodes[index];
          final current = ep.id == _currentItemId;
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              Navigator.of(context).pop();
              if (!current) _switchToEpisode(ep);
            },
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: current
                    ? AppTheme.primary.withValues(alpha: 0.16)
                    : AppTheme.surfaceHigh.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: current ? AppTheme.primary : AppTheme.border,
                  width: 0.8,
                ),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 100,
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: (ep.posterUrl ?? ep.backdropUrl) != null
                            ? CachedNetworkImage(
                                imageUrl: ep.posterUrl ?? ep.backdropUrl!,
                                fit: BoxFit.cover,
                                memCacheWidth: 240,
                              )
                            : Container(color: AppTheme.surfaceHigh),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${ep.indexNumber != null ? '${ep.indexNumber}. ' : ''}${ep.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: current ? AppTheme.primary : Colors.white,
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                          ),
                        ),
                        if (ep.duration != null)
                          Text(
                            formatRuntimeMinutes(ep.duration),
                            style: const TextStyle(
                              color: AppTheme.textSecondary,
                              fontSize: 11.5,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (current)
                    const Icon(
                      Icons.graphic_eq_rounded,
                      color: AppTheme.primary,
                      size: 18,
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showSpeedSheet() async {
    await _showGlassSheet(
      title: '播放倍速',
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final s in PlayerSettings.availableSpeeds)
            ListTile(
              title: Text(
                '${s}x',
                style: TextStyle(
                  color: _rate == s ? AppTheme.primary : Colors.white,
                  fontWeight: _rate == s ? FontWeight.w700 : FontWeight.w400,
                ),
              ),
              trailing: _rate == s
                  ? const Icon(Icons.check_rounded, color: AppTheme.primary)
                  : null,
              onTap: () {
                _engine.setRate(s);
                Navigator.of(context).pop();
              },
            ),
        ],
      ),
    );
  }

  Widget _buildVideoSurface() {
    final fit = _aspectMode == _VideoAspectMode.fill ? BoxFit.cover : BoxFit.contain;
    double? aspectRatio;
    if (_aspectMode == _VideoAspectMode.ratio16x9) {
      aspectRatio = 16 / 9;
    } else if (_aspectMode == _VideoAspectMode.ratio4x3) {
      aspectRatio = 4 / 3;
    }

    final video = Video(
      controller: _engine.controller,
      controls: NoVideoControls,
      fit: fit,
    );

    if (aspectRatio != null) {
      return Center(
        child: AspectRatio(
          aspectRatio: aspectRatio,
          child: video,
        ),
      );
    }
    return Positioned.fill(child: video);
  }

  @override
  void dispose() {
    _reportStoppedOnce();
    _cleanupHlsTemp();
    _hideControlsTimer?.cancel();
    _progressReportTimer?.cancel();
    _hudTimer?.cancel();
    _feedbackTimer?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    _focusNode.dispose();
    _engine.dispose();
    WakelockPlus.disable().catchError((_) {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = _currentItem?.displayTitle ?? '正在播放';
    final effectiveDuration = _effectiveDuration;
    final durationMs = effectiveDuration.inMilliseconds.toDouble();
    final activePos = _isGestureSeeking
        ? _gestureSeekTargetPos
        : (_isDraggingSeek
            ? Duration(milliseconds: _dragSeekMs.round())
            : _position);
    final positionMs = activePos.inMilliseconds
        .toDouble()
        .clamp(0.0, durationMs > 0 ? durationMs : 0.0);

    final cursor = (!_showControls && _isPlaying)
        ? SystemMouseCursors.none
        : SystemMouseCursors.basic;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: PopScope(
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) _reportStoppedOnce();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              return Listener(
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    _adjustVolume(event.scrollDelta.dy < 0 ? 5 : -5);
                  }
                },
                child: MouseRegion(
                  cursor: cursor,
                  onHover: (_) => _wakeControls(),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _toggleControls,
                    onDoubleTapDown: (d) => _handleDoubleTap(d, width),
                    onLongPressStart: _handleLongPressStart,
                    onLongPressEnd: _handleLongPressEnd,
                    onHorizontalDragStart: _handleHorizontalDragStart,
                    onHorizontalDragUpdate: (d) =>
                        _handleHorizontalDragUpdate(d, width),
                    onHorizontalDragEnd: _handleHorizontalDragEnd,
                    onVerticalDragStart: (d) =>
                        _handleVerticalDragStart(d, width),
                    onVerticalDragUpdate: _handleVerticalDragUpdate,
                    onVerticalDragEnd: _handleVerticalDragEnd,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _buildVideoSurface(),
                        if (_initializing || (_isBuffering && _error == null))
                          const Center(
                            child: CircularProgressIndicator(
                              color: AppTheme.primary,
                            ),
                          ),
                        if (_error != null)
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: GlassSurface(
                                borderRadius: BorderRadius.circular(18),
                                padding: const EdgeInsets.all(22),
                                color: const Color(0xE612151E),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.error_outline_rounded,
                                      color: AppTheme.danger,
                                      size: 42,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      _error!,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 18),
                                    FilledButton(
                                      onPressed: _exitPlayer,
                                      child: const Text('返回'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        // 长按 2.0x 临时倍速胶囊
                        if (_isLongPressSpeeding)
                          Positioned(
                            top: 40,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: GlassSurface(
                                borderRadius: BorderRadius.circular(999),
                                color: AppTheme.primary.withValues(alpha: 0.9),
                                borderColor: Colors.white38,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 8,
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.fast_forward_rounded,
                                      size: 18,
                                      color: Color(0xFF1A0900),
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      '2.0x 倍速快进中',
                                      style: TextStyle(
                                        color: Color(0xFF1A0900),
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        // 水平拖拽进度预览胶囊
                        if (_isGestureSeeking)
                          Center(
                            child: GlassSurface(
                              borderRadius: BorderRadius.circular(16),
                              color: const Color(0xD912151E),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 22,
                                vertical: 14,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${formatDuration(_gestureSeekTargetPos)} / ${formatDuration(effectiveDuration)}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Builder(
                                    builder: (context) {
                                      final diff = _gestureSeekTargetPos -
                                          _gestureSeekStartPos;
                                      final sign =
                                          diff.isNegative ? '-' : '+';
                                      return Text(
                                        '$sign${formatDuration(diff.abs())}',
                                        style: const TextStyle(
                                          color: AppTheme.primarySoft,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        // 操作反馈提示胶囊
                        if (_feedbackText != null && !_isGestureSeeking)
                          Align(
                            alignment: _feedbackAlignment,
                            child: GlassSurface(
                              borderRadius: BorderRadius.circular(999),
                              color: const Color(0xCC12151E),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 10,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_feedbackIcon != null) ...[
                                    Icon(
                                      _feedbackIcon,
                                      color: AppTheme.primary,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  Text(
                                    _feedbackText!,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (_showHud)
                          Positioned(
                            top: 86,
                            left: 20,
                            child: _DecoderHudOverlay(
                              stats: _decoderStats,
                              source: _activeSource,
                              mpvDuration: _duration,
                              metaDuration: _activeSource?.duration ??
                                  _currentItem?.duration,
                            ),
                          ),
                        // 悬浮毛玻璃控制层
                        AnimatedOpacity(
                          opacity: _showControls ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 220),
                          child: IgnorePointer(
                            ignoring: !_showControls,
                            child: SafeArea(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  12,
                                  16,
                                  16,
                                ),
                                child: Column(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    // 顶部毛玻璃栏
                                    GlassSurface(
                                      borderRadius: BorderRadius.circular(18),
                                      blur: 18,
                                      color: const Color(0x8812151E),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 6,
                                      ),
                                      child: Row(
                                        children: [
                                          IconButton(
                                            tooltip: '返回 (Esc)',
                                            icon: const Icon(
                                              Icons.arrow_back_rounded,
                                              color: Colors.white,
                                            ),
                                            onPressed: _exitPlayer,
                                          ),
                                          const SizedBox(width: 4),
                                          Expanded(
                                            child: Text(
                                              title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 15.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip:
                                                '画面比例：${_aspectMode.label} (C)',
                                            onPressed: _cycleAspectMode,
                                            icon: const Icon(
                                              Icons.aspect_ratio_rounded,
                                              color: Colors.white,
                                              size: 20,
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: '解码信息 HUD (I)',
                                            onPressed: _toggleHud,
                                            icon: Icon(
                                              Icons.analytics_outlined,
                                              color: _showHud
                                                  ? AppTheme.primary
                                                  : Colors.white,
                                              size: 20,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    // 底部毛玻璃控制岛
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 1080,
                                      ),
                                      child: GlassSurface(
                                        borderRadius: BorderRadius.circular(22),
                                        blur: 22,
                                        color: const Color(0x9912151E),
                                        padding: const EdgeInsets.fromLTRB(
                                          16,
                                          10,
                                          16,
                                          8,
                                        ),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Row(
                                              children: [
                                                Text(
                                                  formatDuration(activePos),
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                Expanded(
                                                  child: Slider(
                                                    value: positionMs,
                                                    min: 0,
                                                    max: durationMs > 0
                                                        ? durationMs
                                                        : 1,
                                                    secondaryTrackValue: _buffered
                                                        .inMilliseconds
                                                        .toDouble()
                                                        .clamp(
                                                          0.0,
                                                          durationMs > 0
                                                              ? durationMs
                                                              : 1.0,
                                                        ),
                                                    onChangeStart: (v) {
                                                      _hideControlsTimer
                                                          ?.cancel();
                                                      setState(() {
                                                        _isDraggingSeek = true;
                                                        _dragSeekMs = v;
                                                      });
                                                    },
                                                    onChanged: (v) {
                                                      setState(
                                                        () => _dragSeekMs = v,
                                                      );
                                                    },
                                                    onChangeEnd: (v) {
                                                      final target = Duration(
                                                        milliseconds: v.round(),
                                                      );
                                                      setState(() {
                                                        _isDraggingSeek = false;
                                                      });
                                                      _performSeek(target);
                                                      _scheduleHideControls();
                                                    },
                                                  ),
                                                ),
                                                Text(
                                                  formatDuration(
                                                    effectiveDuration,
                                                  ),
                                                  style: const TextStyle(
                                                    color: Colors.white70,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            Row(
                                              children: [
                                                if (_previousEpisode != null)
                                                  IconButton(
                                                    tooltip: '上一集 (P)',
                                                    icon: const Icon(
                                                      Icons
                                                          .skip_previous_rounded,
                                                      color: Colors.white,
                                                    ),
                                                    onPressed: () =>
                                                        _switchToEpisode(
                                                      _previousEpisode!,
                                                    ),
                                                  ),
                                                IconButton(
                                                  tooltip: '快退 10 秒',
                                                  icon: const Icon(
                                                    Icons.replay_10_rounded,
                                                    color: Colors.white,
                                                  ),
                                                  onPressed: () =>
                                                      _seekRelative(-10),
                                                ),
                                                IconButton(
                                                  iconSize: 38,
                                                  icon: Icon(
                                                    _isPlaying
                                                        ? Icons
                                                            .pause_circle_filled_rounded
                                                        : Icons
                                                            .play_circle_fill_rounded,
                                                    color: AppTheme.primary,
                                                  ),
                                                  onPressed:
                                                      _engine.playOrPause,
                                                ),
                                                IconButton(
                                                  tooltip: '快进 10 秒',
                                                  icon: const Icon(
                                                    Icons.forward_10_rounded,
                                                    color: Colors.white,
                                                  ),
                                                  onPressed: () =>
                                                      _seekRelative(10),
                                                ),
                                                if (_nextEpisode != null)
                                                  IconButton(
                                                    tooltip: '下一集 (N)',
                                                    icon: const Icon(
                                                      Icons.skip_next_rounded,
                                                      color: Colors.white,
                                                    ),
                                                    onPressed: () =>
                                                        _switchToEpisode(
                                                      _nextEpisode!,
                                                    ),
                                                  ),
                                                const SizedBox(width: 4),
                                                IconButton(
                                                  tooltip: '静音 (M)',
                                                  icon: Icon(
                                                    _volume <= 0
                                                        ? Icons
                                                            .volume_off_rounded
                                                        : Icons
                                                            .volume_up_rounded,
                                                    color: Colors.white,
                                                    size: 20,
                                                  ),
                                                  onPressed: _toggleMute,
                                                ),
                                                if (width > 640)
                                                  SizedBox(
                                                    width: 88,
                                                    child: Slider(
                                                      value:
                                                          _volume.clamp(0, 100),
                                                      min: 0,
                                                      max: 100,
                                                      onChanged:
                                                          _engine.setVolume,
                                                    ),
                                                  ),
                                                const Spacer(),
                                                TextButton(
                                                  onPressed: _showSpeedSheet,
                                                  child: Text(
                                                    '${_rate}x',
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                                if (_episodes.length > 1)
                                                  _PlayerActionButton(
                                                    icon: Icons
                                                        .playlist_play_rounded,
                                                    label: '选集',
                                                    showLabel: width > 560,
                                                    onTap: _showEpisodesSheet,
                                                  ),
                                                _PlayerActionButton(
                                                  icon:
                                                      Icons.audiotrack_rounded,
                                                  label: '音轨',
                                                  showLabel: width > 560,
                                                  onTap: _showAudioSheet,
                                                ),
                                                _PlayerActionButton(
                                                  icon: Icons.subtitles_rounded,
                                                  label: '字幕',
                                                  showLabel: width > 560,
                                                  onTap: _showSubtitleSheet,
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _PlayerActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool showLabel;
  final VoidCallback onTap;

  const _PlayerActionButton({
    required this.icon,
    required this.label,
    required this.showLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (!showLabel) {
      return IconButton(
        tooltip: label,
        onPressed: onTap,
        icon: Icon(icon, color: Colors.white, size: 20),
      );
    }
    return TextButton.icon(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
      icon: Icon(icon, size: 18),
      label: Text(label, style: const TextStyle(fontSize: 13)),
    );
  }
}

class _DecoderHudOverlay extends StatelessWidget {
  final DecoderStats stats;
  final MediaSourceInfo? source;
  final Duration mpvDuration;
  final Duration? metaDuration;

  const _DecoderHudOverlay({
    required this.stats,
    required this.source,
    required this.mpvDuration,
    required this.metaDuration,
  });

  @override
  Widget build(BuildContext context) {
    final isHw = stats.isHardwareDecoding;
    final effectiveBitrate =
        stats.videoBitrate > 0 ? stats.videoBitrate : source?.bitrate;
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
