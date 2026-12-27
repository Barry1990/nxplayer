import 'dart:async';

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
  PlaybackInfo? _playbackInfo;
  MediaSourceInfo? _activeSource;

  bool _initializing = true;
  String? _error;
  bool _showControls = true;
  bool _showHud = false;
  bool _isDraggingSeek = false;
  double _dragSeekMs = 0;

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
  bool _stoppedReported = false;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(playerSettingsProvider);
    _engine = MpvPlayerEngine(initialSettings: settings);
    _rate = settings.defaultSpeed;
    _serverProvider = ref.read(mediaServerProvider);

    _bindStreams();
    _initPlayback(settings);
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
        if (mounted && !_isDraggingSeek) setState(() => _position = pos);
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

  Future<void> _initPlayback(PlayerSettings settings) async {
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
      final playbackInfo = await provider.getPlaybackInfo(widget.itemId);
      final source = playbackInfo.primarySource;
      if (source == null || source.directPlayUrl.isEmpty) {
        throw StateError('未获取到可用的直连播放地址');
      }

      _playbackInfo = playbackInfo;
      _activeSource = source;

      final startTicks = widget.startPositionTicks ??
          ((widget.initialItem?.shouldResume ?? false)
              ? widget.initialItem!.playbackPositionTicks
              : 0);
      final startPosition =
          startTicks > 0 ? Duration(microseconds: startTicks ~/ 10) : Duration.zero;

      await _engine.open(
        url: source.directPlayUrl,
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
          itemId: widget.itemId,
          mediaSourceId: source.id,
          playSessionId: playbackInfo.playSessionId,
          position: startPosition,
        ),
      );

      _progressReportTimer = Timer.periodic(
        const Duration(seconds: 15),
        (_) => _reportProgress(),
      );
    } catch (e) {
      if (mounted) {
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
        itemId: widget.itemId,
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
        itemId: widget.itemId,
        mediaSourceId: source.id,
        playSessionId: info.playSessionId,
        position: _engine.position,
      ),
    );
  }

  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _isPlaying && !_isDraggingSeek) {
        setState(() => _showControls = false);
      }
    });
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
    final metaDuration = _activeSource?.duration ?? widget.initialItem?.duration;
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

  void _seekRelative(int seconds) {
    final total = _effectiveDuration;
    final target = _position + Duration(seconds: seconds);
    final clamped = target < Duration.zero
        ? Duration.zero
        : (total > Duration.zero && target > total ? total : target);
    _engine.seek(clamped);
    setState(() => _showControls = true);
    _scheduleHideControls();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    switch (event.logicalKey) {
      case LogicalKeyboardKey.space:
        _engine.playOrPause();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
        _seekRelative(-10);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        _seekRelative(10);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        _engine.setVolume((_volume + 5).clamp(0, 100));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        _engine.setVolume((_volume - 5).clamp(0, 100));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyM:
        if (_volume > 0) {
          _previousVolume = _volume;
          _engine.setVolume(0);
        } else {
          _engine.setVolume(_previousVolume > 0 ? _previousVolume : 100);
        }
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

  Future<void> _showAudioSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(
                '音轨切换',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
            if (_audioTracks.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  '未检测到可选音轨',
                  style: TextStyle(color: AppTheme.textSecondary),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _audioTracks.length,
                  itemBuilder: (context, index) {
                    final track = _audioTracks[index];
                    final selected = _activeAudioTrack?.id == track.id;
                    return ListTile(
                      title: Text(track.displayLabel),
                      trailing: selected
                          ? const Icon(Icons.check_rounded,
                              color: AppTheme.primary)
                          : null,
                      onTap: () {
                        _engine.setAudioTrack(track.id);
                        Navigator.of(context).pop();
                      },
                    );
                  },
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _showSubtitleSheet() async {
    final externalSubs = _activeSource?.externalSubtitles ?? const [];

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(
                '字幕切换',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final track in _subtitleTracks)
                    ListTile(
                      title: Text(track.displayLabel),
                      trailing: _activeSubtitleTrack?.id == track.id
                          ? const Icon(Icons.check_rounded,
                              color: AppTheme.primary)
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
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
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
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _reportStoppedOnce();
    _hideControlsTimer?.cancel();
    _progressReportTimer?.cancel();
    _hudTimer?.cancel();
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
    final title = widget.initialItem?.displayTitle ?? '正在播放';
    final effectiveDuration = _effectiveDuration;
    final durationMs = effectiveDuration.inMilliseconds.toDouble();
    final positionMs = (_isDraggingSeek ? _dragSeekMs : _position.inMilliseconds.toDouble())
        .clamp(0.0, durationMs > 0 ? durationMs : 0.0);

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
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleControls,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: Video(
                    controller: _engine.controller,
                    controls: NoVideoControls,
                  ),
                ),
                if (_initializing || (_isBuffering && _error == null))
                  const Center(
                    child: CircularProgressIndicator(color: AppTheme.primary),
                  ),
                if (_error != null)
                  Center(
                    child: Container(
                      margin: const EdgeInsets.all(24),
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: AppTheme.surface.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.error_outline_rounded,
                            color: AppTheme.danger,
                            size: 40,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white),
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: _exitPlayer,
                            child: const Text('返回'),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_showHud)
                  Positioned(
                    top: 72,
                    left: 20,
                    child: _DecoderHudOverlay(
                      stats: _decoderStats,
                      source: _activeSource,
                    ),
                  ),
                AnimatedOpacity(
                  opacity: _showControls ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 220),
                  child: IgnorePointer(
                    ignoring: !_showControls,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // 顶部控制栏
                        Container(
                          padding: const EdgeInsets.fromLTRB(8, 12, 12, 24),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.black87, Colors.transparent],
                            ),
                          ),
                          child: SafeArea(
                            bottom: false,
                            child: Row(
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.arrow_back_rounded,
                                      color: Colors.white),
                                  onPressed: _exitPlayer,
                                ),
                                Expanded(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '解码信息 HUD',
                                  onPressed: _toggleHud,
                                  icon: Icon(
                                    Icons.analytics_outlined,
                                    color: _showHud
                                        ? AppTheme.primary
                                        : Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        // 底部控制栏
                        Container(
                          padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.bottomCenter,
                              end: Alignment.topCenter,
                              colors: [Colors.black87, Colors.transparent],
                            ),
                          ),
                          child: SafeArea(
                            top: false,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      formatDuration(
                                        Duration(
                                          milliseconds: positionMs.round(),
                                        ),
                                      ),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                      ),
                                    ),
                                    Expanded(
                                      child: Slider(
                                        value: positionMs,
                                        min: 0,
                                        max: durationMs > 0 ? durationMs : 1,
                                        secondaryTrackValue:
                                            _buffered.inMilliseconds
                                                .toDouble()
                                                .clamp(
                                                  0.0,
                                                  durationMs > 0
                                                      ? durationMs
                                                      : 1.0,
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
                                          _engine.seek(
                                            Duration(milliseconds: v.round()),
                                          );
                                          setState(() {
                                            _isDraggingSeek = false;
                                            _position = Duration(
                                              milliseconds: v.round(),
                                            );
                                          });
                                          _scheduleHideControls();
                                        },
                                      ),
                                    ),
                                    Text(
                                      formatDuration(effectiveDuration),
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                                Row(
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.replay_10_rounded,
                                          color: Colors.white),
                                      onPressed: () => _seekRelative(-10),
                                    ),
                                    IconButton(
                                      iconSize: 34,
                                      icon: Icon(
                                        _isPlaying
                                            ? Icons.pause_circle_filled_rounded
                                            : Icons.play_circle_fill_rounded,
                                        color: Colors.white,
                                      ),
                                      onPressed: _engine.playOrPause,
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.forward_10_rounded,
                                          color: Colors.white),
                                      onPressed: () => _seekRelative(10),
                                    ),
                                    const SizedBox(width: 4),
                                    IconButton(
                                      icon: Icon(
                                        _volume <= 0
                                            ? Icons.volume_off_rounded
                                            : Icons.volume_up_rounded,
                                        color: Colors.white,
                                        size: 20,
                                      ),
                                      onPressed: () {
                                        if (_volume > 0) {
                                          _previousVolume = _volume;
                                          _engine.setVolume(0);
                                        } else {
                                          _engine.setVolume(
                                            _previousVolume > 0
                                                ? _previousVolume
                                                : 100,
                                          );
                                        }
                                      },
                                    ),
                                    if (MediaQuery.of(context).size.width > 560)
                                      SizedBox(
                                        width: 96,
                                        child: Slider(
                                          value: _volume.clamp(0, 100),
                                          min: 0,
                                          max: 100,
                                          onChanged: _engine.setVolume,
                                        ),
                                      ),
                                    const Spacer(),
                                    PopupMenuButton<double>(
                                      tooltip: '倍速',
                                      initialValue: _rate,
                                      onSelected: _engine.setRate,
                                      itemBuilder: (context) =>
                                          PlayerSettings.availableSpeeds
                                              .map(
                                                (s) => PopupMenuItem(
                                                  value: s,
                                                  child: Text('${s}x'),
                                                ),
                                              )
                                              .toList(),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        child: Text(
                                          '${_rate}x',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                    TextButton.icon(
                                      onPressed: _showAudioSheet,
                                      icon: const Icon(
                                        Icons.audiotrack_rounded,
                                        size: 18,
                                        color: Colors.white,
                                      ),
                                      label: const Text(
                                        '音轨',
                                        style: TextStyle(color: Colors.white),
                                      ),
                                    ),
                                    TextButton.icon(
                                      onPressed: _showSubtitleSheet,
                                      icon: const Icon(
                                        Icons.subtitles_rounded,
                                        size: 18,
                                        color: Colors.white,
                                      ),
                                      label: const Text(
                                        '字幕',
                                        style: TextStyle(color: Colors.white),
                                      ),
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

  const _DecoderHudOverlay({required this.stats, required this.source});

  @override
  Widget build(BuildContext context) {
    final isHw = stats.isHardwareDecoding;
    final bitrate = formatBitrate(source?.bitrate);
    final size = formatBytes(source?.sizeBytes);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isHw
              ? AppTheme.primary.withValues(alpha: 0.6)
              : AppTheme.danger.withValues(alpha: 0.6),
        ),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          height: 1.5,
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
                  color: isHw ? AppTheme.primary : const Color(0xFFFBBF24),
                ),
                const SizedBox(width: 6),
                Text(
                  isHw
                      ? '硬解开启 (${stats.hwdecCurrent})'
                      : '软解模式 (${stats.hwdecCurrent})',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: isHw ? AppTheme.primary : const Color(0xFFFBBF24),
                  ),
                ),
              ],
            ),
            Text('封装格式: ${stats.fileFormat}'),
            if (stats.playlistCount > 1)
              Text(
                '分片播放列表: ${stats.playlistCount} 段',
                style: const TextStyle(color: Color(0xFFFBBF24)),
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
