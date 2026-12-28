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
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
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
        final locked =
            _seekLockUntil != null && DateTime.now().isBefore(_seekLockUntil!);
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
          setState(() => _error = '播放错误：${_friendlyError(msg)}');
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

  Future<void> _switchToEpisode(MediaItem episode) async {
    _reportStoppedOnce();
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
      startTicksOverride: episode.shouldResume
          ? episode.playbackPositionTicks
          : 0,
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

      final startTicks =
          startTicksOverride ??
          ((_currentItem?.shouldResume ?? false)
              ? _currentItem!.playbackPositionTicks
              : 0);
      final startPosition = startTicks > 0
          ? Duration(microseconds: startTicks ~/ 10)
          : Duration.zero;

      await _engine.open(
        url: source.directPlayUrl,
        startPosition: startPosition,
        headers: {
          ...provider.playbackHeaders,
          ...source.httpHeaders,
        },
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
      alignment:
          feedbackAlignment ??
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
    if (_initializing ||
        _error != null ||
        _effectiveDuration <= Duration.zero) {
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
      _gestureSeekStartPos +
          Duration(milliseconds: (secondsDelta * 1000).round()),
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

  /// 将底层播放器错误转为用户可读文案，并隐去 URL 中的鉴权参数
  String _friendlyError(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('failed to open') ||
        lower.contains('failed to recognize file format') ||
        lower.contains('loading failed')) {
      return '无法打开媒体流，请检查服务器连接后重试';
    }
    final sanitized = raw.trim().replaceAll(RegExp(r'\?[^\s]+'), '');
    return sanitized.length > 160
        ? '${sanitized.substring(0, 160)}…'
        : sanitized;
  }

  Future<void> _retryPlayback() async {
    setState(() {
      _error = null;
      _initializing = true;
      _position = Duration.zero;
      _duration = Duration.zero;
      _buffered = Duration.zero;
    });
    final settings = ref.read(playerSettingsProvider);
    await _initPlayback(
      settings: settings,
      itemId: _currentItemId,
      startTicksOverride: (_currentItem?.shouldResume ?? false)
          ? _currentItem!.playbackPositionTicks
          : 0,
    );
  }

  Future<void> _showGlassSheet({
    required String title,
    required Widget child,
  }) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      barrierColor: Colors.black54,
      builder: (context) {
        final bottomInset = MediaQuery.paddingOf(context).bottom;
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.68,
          ),
          decoration: const BoxDecoration(
            color: Color(0xFF141821),
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
            border: Border(
              top: BorderSide(color: Color(0x24FFFFFF), width: 0.8),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 10),
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 10, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 22,
                        color: AppTheme.textSecondary,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Flexible(child: child),
              SizedBox(height: bottomInset + 12),
            ],
          ),
        );
      },
    );
  }

  /// media_kit 在未显式选择时只会上报 'auto'，这里按容器默认标记推断实际生效轨道，
  /// 保证首次打开音轨/字幕面板时有正确的选中高亮。
  EngineTrack? _resolveActiveAudioTrack() {
    final active = _activeAudioTrack;
    if (active != null && active.id != 'auto' && active.id.isNotEmpty) {
      return active;
    }
    for (final t in _audioTracks) {
      if (t.isDefault) return t;
    }
    return _audioTracks.isEmpty ? null : _audioTracks.first;
  }

  EngineTrack _resolveActiveSubtitleTrack() {
    final active = _activeSubtitleTrack;
    if (active != null && active.id != 'auto' && active.id.isNotEmpty) {
      return active;
    }
    for (final t in _subtitleTracks) {
      if (!t.isNone && t.isDefault) return t;
    }
    return const EngineTrack(id: 'no', title: '关闭', isNone: true);
  }

  Future<void> _showAudioSheet() async {
    final resolvedActive = _resolveActiveAudioTrack();
    await _showGlassSheet(
      title: '音轨',
      child: _audioTracks.isEmpty
          ? const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: Text(
                '未检测到可选音轨',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 13.5),
              ),
            )
          : ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
              itemCount: _audioTracks.length,
              itemBuilder: (context, index) {
                final track = _audioTracks[index];
                final active = resolvedActive;
                final selected =
                    active != null &&
                    (active.id == track.id ||
                        (active.title.trim() == track.title.trim() &&
                            (active.language ?? '') == (track.language ?? '')));
                final lang = track.language?.trim() ?? '';
                final detail = lang.isNotEmpty && track.title.trim().isNotEmpty
                    ? lang.toUpperCase()
                    : null;
                return _SheetOption(
                  label: track.displayLabel,
                  detail: detail,
                  leadingIcon: Icons.audiotrack_rounded,
                  selected: selected,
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
    final resolvedActive = _resolveActiveSubtitleTrack();
    await _showGlassSheet(
      title: '字幕',
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
        children: [
          for (final track in _subtitleTracks)
            Builder(
              builder: (context) {
                final active = resolvedActive;
                final selected =
                    (track.isNone && active.isNone) ||
                    (!track.isNone &&
                        !active.isNone &&
                        (active.id == track.id ||
                            (active.title.trim() == track.title.trim() &&
                                (active.language ?? '') ==
                                    (track.language ?? ''))));
                final lang = track.language?.trim() ?? '';
                final detail = lang.isNotEmpty && track.title.trim().isNotEmpty
                    ? lang.toUpperCase()
                    : null;
                return _SheetOption(
                  label: track.displayLabel,
                  detail: detail,
                  leadingIcon: track.isNone
                      ? Icons.subtitles_off_rounded
                      : Icons.subtitles_rounded,
                  selected: selected,
                  onTap: () {
                    _engine.setSubtitleTrack(track.id);
                    Navigator.of(context).pop();
                  },
                );
              },
            ),
          if (externalSubs.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 12, 12, 6),
              child: Text(
                'Emby 外挂字幕',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textTertiary,
                ),
              ),
            ),
            for (final sub in externalSubs)
              _SheetOption(
                label: sub.displayName,
                leadingIcon: Icons.subtitles_outlined,
                selected: false,
                onTap: () {
                  final url = sub.externalUrl;
                  if (url == null) return;
                  _engine.loadExternalSubtitle(
                    url: url,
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
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
        itemCount: _episodes.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          final ep = _episodes[index];
          final current = ep.id == _currentItemId;
          final thumbUrl = ep.posterUrl ?? ep.backdropUrl;
          return InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              Navigator.of(context).pop();
              if (!current) _switchToEpisode(ep);
            },
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: current
                    ? AppTheme.primary.withValues(alpha: 0.14)
                    : AppTheme.surfaceHigh.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: current
                      ? AppTheme.primary.withValues(alpha: 0.6)
                      : AppTheme.border,
                  width: 0.8,
                ),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 104,
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (thumbUrl != null)
                              CachedNetworkImage(
                                imageUrl: thumbUrl,
                                fit: BoxFit.cover,
                                memCacheWidth: 260,
                                errorWidget: (_, _, _) =>
                                    Container(color: AppTheme.surfaceHigh),
                              )
                            else
                              Container(
                                color: AppTheme.surfaceHigh,
                                child: const Icon(
                                  Icons.play_circle_outline,
                                  color: AppTheme.textSecondary,
                                  size: 22,
                                ),
                              ),
                            if (ep.played)
                              Positioned(
                                top: 5,
                                left: 5,
                                child: Container(
                                  padding: const EdgeInsets.all(2.5),
                                  decoration: const BoxDecoration(
                                    color: AppTheme.primary,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.check_rounded,
                                    size: 10,
                                    color: Color(0xFF1A0900),
                                  ),
                                ),
                              ),
                            if (ep.progressFraction > 0 && !ep.played)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: LinearProgressIndicator(
                                  value: ep.progressFraction,
                                  minHeight: 3,
                                  backgroundColor: Colors.black54,
                                  valueColor: const AlwaysStoppedAnimation(
                                    AppTheme.primary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ep.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: current
                                ? AppTheme.primarySoft
                                : Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          [
                            if (ep.indexNumber != null) '第 ${ep.indexNumber} 集',
                            if (ep.duration != null)
                              formatRuntimeMinutes(ep.duration),
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.textTertiary,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (current)
                    const Padding(
                      padding: EdgeInsets.only(left: 8, right: 4),
                      child: Icon(
                        Icons.graphic_eq_rounded,
                        color: AppTheme.primary,
                        size: 18,
                      ),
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
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
        children: [
          for (final s in PlayerSettings.availableSpeeds)
            _SheetOption(
              label: '${s}x',
              detail: s == 1.0 ? '正常速度' : null,
              leadingIcon: Icons.speed_rounded,
              selected: _rate == s,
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
    final fit = _aspectMode == _VideoAspectMode.fill
        ? BoxFit.cover
        : BoxFit.contain;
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
        child: AspectRatio(aspectRatio: aspectRatio, child: video),
      );
    }
    return Positioned.fill(child: video);
  }

  @override
  void dispose() {
    _reportStoppedOnce();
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
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(AppTheme.overlayStyle);
    super.dispose();
  }

  Widget _buildTopBar(String title) {
    return Row(
      children: [
        _ScrimIconButton(
          icon: Icons.arrow_back_rounded,
          tooltip: '返回 (Esc)',
          onTap: _exitPlayer,
        ),
        const SizedBox(width: 2),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
              shadows: [Shadow(color: Color(0x99000000), blurRadius: 12)],
            ),
          ),
        ),
        _ScrimIconButton(
          icon: Icons.aspect_ratio_rounded,
          tooltip: '画面比例：${_aspectMode.label} (C)',
          onTap: _cycleAspectMode,
        ),
        _ScrimIconButton(
          icon: Icons.analytics_outlined,
          tooltip: '解码信息 HUD (I)',
          onTap: _toggleHud,
          active: _showHud,
        ),
      ],
    );
  }

  Widget _buildSeekSlider({
    required double positionMs,
    required double durationMs,
    required bool compact,
  }) {
    return SliderTheme(
      data: SliderThemeData(
        trackHeight: compact ? 2.5 : 3.5,
        activeTrackColor: AppTheme.primary,
        inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
        secondaryActiveTrackColor: Colors.white.withValues(alpha: 0.38),
        thumbColor: Colors.white,
        thumbShape: RoundSliderThumbShape(
          enabledThumbRadius: compact ? 5.5 : 7,
        ),
        overlayShape: RoundSliderOverlayShape(overlayRadius: compact ? 13 : 16),
        overlayColor: AppTheme.primary.withValues(alpha: 0.14),
      ),
      child: Slider(
        value: positionMs,
        min: 0,
        max: durationMs > 0 ? durationMs : 1,
        secondaryTrackValue: _buffered.inMilliseconds.toDouble().clamp(
          0.0,
          durationMs > 0 ? durationMs : 1.0,
        ),
        onChangeStart: (v) {
          _hideControlsTimer?.cancel();
          setState(() {
            _isDraggingSeek = true;
            _dragSeekMs = v;
          });
        },
        onChanged: (v) {
          setState(() => _dragSeekMs = v);
        },
        onChangeEnd: (v) {
          final target = Duration(milliseconds: v.round());
          setState(() => _isDraggingSeek = false);
          _performSeek(target);
          _scheduleHideControls();
        },
      ),
    );
  }

  Widget _buildCompactControls({
    required Duration activePos,
    required Duration effectiveDuration,
    required double positionMs,
    required double durationMs,
  }) {
    final remaining = effectiveDuration > activePos
        ? effectiveDuration - activePos
        : Duration.zero;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            SizedBox(
              width: 50,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  formatDuration(activePos),
                  maxLines: 1,
                  style: _playerTimeStyle,
                ),
              ),
            ),
            Expanded(
              child: _buildSeekSlider(
                positionMs: positionMs,
                durationMs: durationMs,
                compact: true,
              ),
            ),
            SizedBox(
              width: 64,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  '-${formatDuration(remaining)}',
                  maxLines: 1,
                  style: _playerTimeStyle.copyWith(
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
              ),
            ),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (_previousEpisode != null)
              _TransportButton(
                icon: Icons.skip_previous_rounded,
                tooltip: '上一集 (P)',
                onTap: () => _switchToEpisode(_previousEpisode!),
              ),
            const SizedBox(width: 4),
            _TransportButton(
              icon: Icons.replay_10_rounded,
              tooltip: '快退 10 秒',
              onTap: () => _seekRelative(-10),
            ),
            const SizedBox(width: 14),
            _PlayPauseButton(isPlaying: _isPlaying, onTap: _engine.playOrPause),
            const SizedBox(width: 14),
            _TransportButton(
              icon: Icons.forward_10_rounded,
              tooltip: '快进 10 秒',
              onTap: () => _seekRelative(10),
            ),
            const SizedBox(width: 4),
            if (_nextEpisode != null)
              _TransportButton(
                icon: Icons.skip_next_rounded,
                tooltip: '下一集 (N)',
                onTap: () => _switchToEpisode(_nextEpisode!),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            if (_episodes.length > 1)
              Expanded(
                child: _ToolButton(
                  icon: Icons.playlist_play_rounded,
                  label: '选集',
                  onTap: _showEpisodesSheet,
                ),
              ),
            Expanded(
              child: _ToolButton(
                icon: Icons.subtitles_rounded,
                label: '字幕',
                onTap: _showSubtitleSheet,
              ),
            ),
            Expanded(
              child: _ToolButton(
                icon: Icons.audiotrack_rounded,
                label: '音轨',
                onTap: _showAudioSheet,
              ),
            ),
            Expanded(
              child: _ToolButton(
                icon: Icons.speed_rounded,
                label: _rate == 1.0 ? '倍速' : '${_rate}x',
                active: _rate != 1.0,
                onTap: _showSpeedSheet,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildWideControls({
    required double width,
    required Duration activePos,
    required Duration effectiveDuration,
    required double positionMs,
    required double durationMs,
  }) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1080),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(formatDuration(activePos), style: _playerTimeStyle),
              Expanded(
                child: _buildSeekSlider(
                  positionMs: positionMs,
                  durationMs: durationMs,
                  compact: false,
                ),
              ),
              Text(
                formatDuration(effectiveDuration),
                style: _playerTimeStyle.copyWith(
                  color: Colors.white.withValues(alpha: 0.72),
                ),
              ),
            ],
          ),
          Row(
            children: [
              if (_previousEpisode != null)
                _TransportButton(
                  icon: Icons.skip_previous_rounded,
                  tooltip: '上一集 (P)',
                  size: 26,
                  onTap: () => _switchToEpisode(_previousEpisode!),
                ),
              _TransportButton(
                icon: Icons.replay_10_rounded,
                tooltip: '快退 10 秒',
                size: 26,
                onTap: () => _seekRelative(-10),
              ),
              const SizedBox(width: 8),
              _PlayPauseButton(
                isPlaying: _isPlaying,
                onTap: _engine.playOrPause,
              ),
              const SizedBox(width: 8),
              _TransportButton(
                icon: Icons.forward_10_rounded,
                tooltip: '快进 10 秒',
                size: 26,
                onTap: () => _seekRelative(10),
              ),
              if (_nextEpisode != null)
                _TransportButton(
                  icon: Icons.skip_next_rounded,
                  tooltip: '下一集 (N)',
                  size: 26,
                  onTap: () => _switchToEpisode(_nextEpisode!),
                ),
              const SizedBox(width: 14),
              _TransportButton(
                icon: _volume <= 0
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                tooltip: '静音 (M)',
                size: 22,
                onTap: _toggleMute,
              ),
              if (width > 640)
                SizedBox(
                  width: 96,
                  child: SliderTheme(
                    data: SliderThemeData(
                      trackHeight: 2.5,
                      activeTrackColor: Colors.white,
                      inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
                      thumbColor: Colors.white,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 5,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 12,
                      ),
                    ),
                    child: Slider(
                      value: _volume.clamp(0, 100),
                      min: 0,
                      max: 100,
                      onChanged: _engine.setVolume,
                    ),
                  ),
                ),
              const Spacer(),
              TextButton(
                onPressed: _showSpeedSheet,
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                ),
                child: Text(
                  '${_rate}x',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (_episodes.length > 1)
                _WideActionButton(
                  icon: Icons.playlist_play_rounded,
                  label: '选集',
                  onTap: _showEpisodesSheet,
                ),
              _WideActionButton(
                icon: Icons.audiotrack_rounded,
                label: '音轨',
                onTap: _showAudioSheet,
              ),
              _WideActionButton(
                icon: Icons.subtitles_rounded,
                label: '字幕',
                onTap: _showSubtitleSheet,
              ),
            ],
          ),
        ],
      ),
    );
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
    final positionMs = activePos.inMilliseconds.toDouble().clamp(
      0.0,
      durationMs > 0 ? durationMs : 0.0,
    );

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
                          Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xCC0C0E14),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: AppTheme.borderStrong,
                                  width: 0.8,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: AppTheme.primary,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Text(
                                    _initializing ? '正在加载…' : '缓冲中…',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (_error != null)
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 320,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(
                                    22,
                                    24,
                                    22,
                                    20,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xF2141821),
                                    borderRadius: BorderRadius.circular(22),
                                    border: Border.all(
                                      color: AppTheme.borderStrong,
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 56,
                                        height: 56,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: AppTheme.danger.withValues(
                                            alpha: 0.14,
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.error_outline_rounded,
                                          color: AppTheme.danger,
                                          size: 28,
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      const Text(
                                        '无法播放',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 17,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.2,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Text(
                                        _error!,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: AppTheme.textSecondary,
                                          fontSize: 13,
                                          height: 1.5,
                                        ),
                                      ),
                                      const SizedBox(height: 18),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: OutlinedButton(
                                              onPressed: _exitPlayer,
                                              child: const Text('返回'),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: FilledButton(
                                              onPressed: _retryPlayback,
                                              child: const Text('重试'),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        // 长按 2.0x 临时倍速胶囊
                        if (_isLongPressSpeeding)
                          Positioned(
                            top: MediaQuery.paddingOf(context).top + 18,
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
                                      final diff =
                                          _gestureSeekTargetPos -
                                          _gestureSeekStartPos;
                                      final sign = diff.isNegative ? '-' : '+';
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
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 26,
                              ),
                              child: GlassSurface(
                                borderRadius: BorderRadius.circular(999),
                                color: const Color(0xE00C0E14),
                                borderColor: AppTheme.borderStrong,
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
                          ),
                        if (_showHud)
                          Positioned(
                            top: 86,
                            left: 20,
                            child: _DecoderHudOverlay(
                              stats: _decoderStats,
                              source: _activeSource,
                              mpvDuration: _duration,
                              metaDuration:
                                  _activeSource?.duration ??
                                  _currentItem?.duration,
                            ),
                          ),
                        // 悬浮控制层：上下渐变遮罩 + 精简操作条
                        AnimatedOpacity(
                          opacity: _showControls ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 220),
                          child: IgnorePointer(
                            ignoring: !_showControls,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                _ControlScrims(isCompact: width < 600),
                                SafeArea(
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      width < 600 ? 6 : 16,
                                      width < 600 ? 2 : 8,
                                      width < 600 ? 6 : 16,
                                      width < 600 ? 8 : 12,
                                    ),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        _buildTopBar(title),
                                        if (width < 600)
                                          _buildCompactControls(
                                            activePos: activePos,
                                            effectiveDuration:
                                                effectiveDuration,
                                            positionMs: positionMs,
                                            durationMs: durationMs,
                                          )
                                        else
                                          _buildWideControls(
                                            width: width,
                                            activePos: activePos,
                                            effectiveDuration:
                                                effectiveDuration,
                                            positionMs: positionMs,
                                            durationMs: durationMs,
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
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

const TextStyle _playerTimeStyle = TextStyle(
  color: Colors.white,
  fontSize: 12,
  fontWeight: FontWeight.w600,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// 播放器控制层上下渐变遮罩
class _ControlScrims extends StatelessWidget {
  final bool isCompact;

  const _ControlScrims({required this.isCompact});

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

class _ScrimIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  const _ScrimIconButton({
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

class _TransportButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final double size;

  const _TransportButton({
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

class _PlayPauseButton extends StatelessWidget {
  final bool isPlaying;
  final VoidCallback onTap;

  const _PlayPauseButton({required this.isPlaying, required this.onTap});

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

class _ToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  const _ToolButton({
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

class _WideActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _WideActionButton({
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
class _SheetOption extends StatelessWidget {
  final String label;
  final String? detail;
  final IconData? leadingIcon;
  final bool selected;
  final VoidCallback onTap;

  const _SheetOption({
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
