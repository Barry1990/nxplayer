import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/utils/app_logger.dart';
import '../../data/music/baidu_music_source.dart';
import '../../data/music/local_audio_proxy.dart';
import '../../data/music/music_audio_handler.dart';
import '../../data/music/music_catalog_store.dart';
import '../../domain/models/server_config.dart';
import '../../domain/music/music_models.dart';
import '../../domain/music/music_source.dart';
import '../app_providers.dart';
import 'music_enrichment_providers.dart';
import 'music_library_providers.dart';

/// 系统媒体会话处理器（在 main() 中通过 override 注入，桌面/测试默认 null）。
final musicAudioHandlerProvider = Provider<MusicAudioHandler?>((ref) => null);

class MusicPlaybackState {
  final List<String> queueIds;
  final int currentIndex;
  final bool playing;
  final bool buffering;
  final bool loading;
  /// 本次会话是否已主动触发过播放（冷启动仅恢复历史队列时为 false，stop 后置回 false）。
  final bool sessionActive;
  final Duration position;
  final Duration duration;
  final bool shuffle;
  final MusicRepeatMode repeat;
  final double volume;
  final String? error;

  /// 定时关闭剩余时间（为空表示未开启倒计时）。
  final Duration? sleepRemaining;

  /// 播完当前曲目后停止播放。
  final bool sleepAfterTrack;

  const MusicPlaybackState({
    this.queueIds = const [],
    this.currentIndex = -1,
    this.playing = false,
    this.buffering = false,
    this.loading = false,
    this.sessionActive = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.shuffle = false,
    this.repeat = MusicRepeatMode.all,
    this.volume = 100,
    this.error,
    this.sleepRemaining,
    this.sleepAfterTrack = false,
  });

  static const empty = MusicPlaybackState();

  String? get currentTrackId {
    if (currentIndex < 0 || currentIndex >= queueIds.length) return null;
    return queueIds[currentIndex];
  }

  bool get hasTrack => currentTrackId != null;

  bool get hasNext {
    if (queueIds.isEmpty || currentIndex < 0) return false;
    if (repeat == MusicRepeatMode.all) return true;
    return currentIndex + 1 < queueIds.length;
  }

  MusicPlaybackState copyWith({
    List<String>? queueIds,
    int? currentIndex,
    bool? playing,
    bool? buffering,
    bool? loading,
    bool? sessionActive,
    Duration? position,
    Duration? duration,
    bool? shuffle,
    MusicRepeatMode? repeat,
    double? volume,
    String? error,
    bool clearError = false,
    Duration? sleepRemaining,
    bool sleepAfterTrack = false,
    bool clearSleep = false,
  }) {
    return MusicPlaybackState(
      queueIds: queueIds ?? this.queueIds,
      currentIndex: currentIndex ?? this.currentIndex,
      playing: playing ?? this.playing,
      buffering: buffering ?? this.buffering,
      loading: loading ?? this.loading,
      sessionActive: sessionActive ?? this.sessionActive,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      shuffle: shuffle ?? this.shuffle,
      repeat: repeat ?? this.repeat,
      volume: volume ?? this.volume,
      error: clearError ? null : (error ?? this.error),
      sleepRemaining:
          clearSleep ? null : (sleepRemaining ?? this.sleepRemaining),
      sleepAfterTrack: clearSleep
          ? false
          : (sleepAfterTrack || this.sleepAfterTrack),
    );
  }
}

/// 全局音乐播放服务：media_kit 音频引擎 + 本地代理缓存 + audio_service 后台/锁屏控制。
class MusicPlaybackNotifier extends Notifier<MusicPlaybackState>
    implements MusicAudioController {
  Player? _player;
  LocalAudioProxy? _proxy;
  AudioSession? _audioSession;
  MusicAudioHandler? _handler;
  final List<StreamSubscription<dynamic>> _subs = [];
  final Map<String, MusicSource> _sources = {};
  final List<String> _originalQueue = [];
  Map<String, MusicTrack> _trackIndex = {};
  Set<String> _pinnedIds = {};
  String? _serverId;
  bool _initialized = false;
  bool _disposed = false;
  String? _openedTrackId;
  Timer? _persistTimer;
  Timer? _sleepTicker;
  bool _handlerThrottlePending = false;

  MusicCatalogStore get _store => ref.read(musicCatalogStoreProvider);

  @override
  MusicPlaybackState build() {
    _disposed = false;
    ref.onDispose(_onDispose);
    _handler = ref.watch(musicAudioHandlerProvider);
    _handler?.controller = this;

    // 使用 read + listen，避免点赞/记录播放/元数据补全导致播放引擎与代理被重建中断。
    final library = ref.read(musicLibraryProvider);
    _trackIndex = {for (final t in library.tracks) t.id: t};
    _pinnedIds = library.userData.pinnedCacheIds;
    ref.listen<MusicLibraryState>(musicLibraryProvider, (prev, next) {
      if (_disposed) return;
      _trackIndex = {for (final t in next.tracks) t.id: t};
      _pinnedIds = next.userData.pinnedCacheIds;
      if (next.serverId != _serverId) {
        ref.invalidateSelf();
      }
    });

    final serverChanged = _serverId != library.serverId || !_initialized;
    if (!serverChanged) return state;

    _initialized = true;
    final previousServer = _serverId;
    _serverId = library.serverId;
    _originalQueue.clear();
    if (previousServer != null && previousServer != _serverId) {
      _openedTrackId = null;
      final p = _player;
      if (p != null) unawaited(p.stop());
      _sources.clear();
      _proxy?.dispose();
      _proxy = null;
    }
    final serverId = library.serverId;
    if (serverId == null) return MusicPlaybackState.empty;
    final snapshot = _store.loadPlaybackSnapshot(serverId);
    final ids = [
      for (final id in snapshot.queueIds)
        if (_trackIndex.containsKey(id)) id,
    ];
    if (ids.isEmpty && snapshot.queueIds.isEmpty) {
      final fallback = library.userData;
      final fallbackIds = [
        for (final id in fallback.queueIds)
          if (_trackIndex.containsKey(id)) id,
      ];
      return _restoreState(
        queueIds: fallbackIds,
        currentTrackId: fallback.currentTrackId,
        positionMs: fallback.positionMs,
        shuffle: fallback.shuffle,
        repeat: fallback.repeat,
      );
    }
    return _restoreState(
      queueIds: ids,
      currentTrackId: snapshot.currentTrackId,
      positionMs: snapshot.positionMs,
      shuffle: snapshot.shuffle,
      repeat: snapshot.repeat,
    );
  }

  MusicPlaybackState _restoreState({
    required List<String> queueIds,
    required String? currentTrackId,
    required int positionMs,
    required bool shuffle,
    required MusicRepeatMode repeat,
  }) {
    var idx = -1;
    if (currentTrackId != null) idx = queueIds.indexOf(currentTrackId);
    if (idx < 0 && queueIds.isNotEmpty) idx = 0;
    final track = idx >= 0 ? _trackIndex[queueIds[idx]] : null;
    final duration = track?.duration ?? Duration.zero;
    var position = Duration(milliseconds: positionMs > 0 ? positionMs : 0);
    if (duration > Duration.zero && position > duration) position = duration;
    return MusicPlaybackState(
      queueIds: queueIds,
      currentIndex: idx,
      sessionActive: false,
      shuffle: shuffle,
      repeat: repeat,
      position: idx >= 0 ? position : Duration.zero,
      duration: idx >= 0 ? duration : Duration.zero,
      volume: _player?.state.volume ?? 100,
    );
  }

  void _setState(MusicPlaybackState next) {
    if (_disposed) return;
    state = next;
  }

  void _onDispose() {
    _disposed = true;
    _persistTimer?.cancel();
    _persistTimer = null;
    _sleepTicker?.cancel();
    _sleepTicker = null;
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    _sources.clear();
    if (_handler?.controller == this) _handler?.controller = null;
    final p = _player;
    _player = null;
    if (p != null) unawaited(p.dispose());
    final proxy = _proxy;
    _proxy = null;
    if (proxy != null) unawaited(proxy.dispose());
  }

  // -------------------------------------------------------------------------
  // 引擎与代理初始化
  // -------------------------------------------------------------------------

  Future<void> _ensureEngine() async {
    if (_player != null) return;
    AppLogger.d('MusicPlayback', 'creating Player...');
    final player = Player(
      configuration: PlayerConfiguration(
        bufferSize: 32 * 1024 * 1024,
        logLevel: MPVLogLevel.warn,
      ),
    );
    _player = player;
    _subs.add(
      player.stream.playing.listen((playing) {
        if (_disposed) return;
        _setState(state.copyWith(playing: playing));
        _notifyHandler();
      }),
    );
    _subs.add(
      player.stream.buffering.listen((buffering) {
        if (_disposed) return;
        _setState(state.copyWith(buffering: buffering));
        _notifyHandler();
      }),
    );
    _subs.add(
      player.stream.position.listen((pos) {
        if (_disposed) return;
        if (pos != state.position) {
          _setState(state.copyWith(position: pos));
        }
        _schedulePersist();
        _notifyHandlerThrottled();
      }),
    );
    _subs.add(
      player.stream.duration.listen((d) {
        if (_disposed) return;
        if (d <= Duration.zero) return;
        if (d != state.duration) {
          _setState(state.copyWith(duration: d));
          _notifyHandler();
        }
        _maybeUpdateTrackDuration(d);
      }),
    );
    _subs.add(
      player.stream.completed.listen((completed) {
        if (_disposed || !completed) return;
        unawaited(_handleCompletion());
      }),
    );
    _subs.add(
      player.stream.error.listen((message) {
        if (_disposed) return;
        final msg = message.trim();
        if (msg.isEmpty) return;
        AppLogger.e('MusicPlayback', 'player error: $msg');
        _setState(
          state.copyWith(
            loading: false,
            buffering: false,
            playing: false,
            error: '播放出错：$msg',
          ),
        );
        _notifyHandler();
      }),
    );
    await _configureAudioSession();
  }

  Future<void> _configureAudioSession() async {
    AppLogger.d('MusicPlayback', 'configuring AudioSession...');
    try {
      final session = await AudioSession.instance;
      _audioSession = session;
      await session.configure(const AudioSessionConfiguration.music());
      _subs.add(
        session.interruptionEventStream.listen((event) {
          if (_disposed) return;
          if (event.begin) {
            switch (event.type) {
              case AudioInterruptionType.duck:
                unawaited(_player?.setVolume((state.volume * 0.3).clamp(0, 100)));
              case AudioInterruptionType.pause:
              case AudioInterruptionType.unknown:
                unawaited(pause());
            }
          } else {
            switch (event.type) {
              case AudioInterruptionType.duck:
                unawaited(_player?.setVolume(state.volume));
              case AudioInterruptionType.pause:
              case AudioInterruptionType.unknown:
                if (state.playing) unawaited(resume());
            }
          }
        }),
      );
      _subs.add(
        session.becomingNoisyEventStream.listen((_) {
          if (_disposed) return;
          unawaited(pause());
        }),
      );
    } catch (_) {
      // 桌面/测试环境可能无音频会话，忽略
    }
  }

  Future<void> _activateSession() async {
    try {
      await _audioSession?.setActive(true);
    } catch (_) {}
  }

  Future<LocalAudioProxy> _ensureProxy() async {
    final existing = _proxy;
    if (existing != null && existing.isRunning) return existing;
    final proxy = LocalAudioProxy(
      resolveSource: (serverId) async => _sourceFor(serverId),
      resolveTrack: (serverId, trackId) async {
        final cached = _trackIndex[trackId];
        if (cached != null && cached.serverId == serverId) return cached;
        final catalog = _store.loadCatalog(serverId);
        for (final t in catalog.tracks) {
          if (t.id == trackId) return t;
        }
        return null;
      },
      cacheFor: (serverId) => ref.read(musicAudioCacheProvider(serverId)),
      settings: () => ref.read(musicSettingsProvider),
      protectedTrackIds: () {
        final ids = <String>{..._pinnedIds};
        final current = state.currentTrackId;
        if (current != null) ids.add(current);
        return ids;
      },
    );
    await proxy.start();
    if (_disposed) {
      await proxy.dispose();
      return proxy;
    }
    _proxy = proxy;
    return proxy;
  }

  Future<MusicSource?> _sourceFor(String serverId) async {
    final existing = _sources[serverId];
    if (existing != null) return existing;
    ServerConfig? server;
    for (final s in ref.read(serverListProvider)) {
      if (s.id == serverId) {
        server = s;
        break;
      }
    }
    if (server == null || !server.isAuthenticated) return null;
    final source = createMusicSource(
      server: server,
      tokenStore: ref.read(baiduTokenStoreProvider),
      oauth: ref.read(baiduOAuthProvider),
    );
    if (source != null) _sources[serverId] = source;
    return source;
  }

  // -------------------------------------------------------------------------
  // 队列与播放控制
  // -------------------------------------------------------------------------

  Future<void> playTracks(
    List<MusicTrack> tracks, {
    int startIndex = 0,
  }) async {
    AppLogger.d('MusicPlayback', 'playTracks count=${tracks.length} startIndex=$startIndex');
    if (tracks.isEmpty) return;
    for (final t in tracks) {
      _trackIndex[t.id] = t;
    }
    final clamped = startIndex.clamp(0, tracks.length - 1);
    final ids = [for (final t in tracks) t.id];
    var queue = ids;
    var idx = clamped;
    if (state.shuffle) {
      _originalQueue
        ..clear()
        ..addAll(ids);
      final rest = [...ids]..removeAt(clamped);
      rest.shuffle(math.Random());
      queue = [ids[clamped], ...rest];
      idx = 0;
    } else {
      _originalQueue.clear();
    }
    _setState(state.copyWith(queueIds: queue, currentIndex: idx, clearError: true));
    await _playTrackAt(idx, autoPlay: true);
  }

  Future<void> playFromList(List<MusicTrack> tracks, int index) =>
      playTracks(tracks, startIndex: index);

  /// 跳转到当前队列指定下标并播放（队列面板点击）。
  Future<void> playQueueIndex(int index) async {
    if (index < 0 || index >= state.queueIds.length) return;
    await _playTrackAt(index, autoPlay: true);
  }

  Future<void> playNext(MusicTrack track) async {
    _trackIndex[track.id] = track;
    final queue = [...state.queueIds];
    final existingIndex = queue.indexOf(track.id);
    if (existingIndex >= 0) queue.removeAt(existingIndex);
    final insertAt = state.currentIndex < 0
        ? queue.length
        : (state.currentIndex + 1).clamp(0, queue.length);
    queue.insert(insertAt, track.id);
    if (state.currentIndex < 0) {
      _setState(state.copyWith(queueIds: queue, currentIndex: 0));
      await _playTrackAt(0, autoPlay: true);
      return;
    }
    final currentId = state.currentTrackId;
    final newIndex = currentId == null ? state.currentIndex : queue.indexOf(currentId);
    _setState(
      state.copyWith(queueIds: queue, currentIndex: newIndex < 0 ? 0 : newIndex),
    );
    _persistSnapshot(immediate: true);
    _notifyHandler();
  }

  Future<void> addToQueue(MusicTrack track) async {
    _trackIndex[track.id] = track;
    final queue = [...state.queueIds];
    if (queue.contains(track.id)) return;
    queue.add(track.id);
    if (state.currentIndex < 0) {
      _setState(state.copyWith(queueIds: queue, currentIndex: 0, duration: track.duration ?? Duration.zero));
    } else {
      _setState(state.copyWith(queueIds: queue));
    }
    _persistSnapshot(immediate: true);
    _notifyHandler();
  }

  Future<void> removeFromQueue(int index) async {
    final queue = [...state.queueIds];
    if (index < 0 || index >= queue.length) return;
    final removingCurrent = index == state.currentIndex;
    queue.removeAt(index);
    if (queue.isEmpty) {
      await clearQueue();
      return;
    }
    if (removingCurrent) {
      final nextIndex = index >= queue.length ? queue.length - 1 : index;
      _setState(state.copyWith(queueIds: queue, currentIndex: nextIndex));
      await _playTrackAt(nextIndex, autoPlay: state.playing);
    } else {
      var newIndex = state.currentIndex;
      if (index < state.currentIndex) newIndex = state.currentIndex - 1;
      _setState(state.copyWith(queueIds: queue, currentIndex: newIndex));
      _persistSnapshot(immediate: true);
      _notifyHandler();
    }
  }

  Future<void> clearQueue() async {
    _openedTrackId = null;
    final p = _player;
    if (p != null) unawaited(p.stop());
    _setState(
      state.copyWith(
        queueIds: const [],
        currentIndex: -1,
        playing: false,
        buffering: false,
        loading: false,
        sessionActive: false,
        position: Duration.zero,
        duration: Duration.zero,
        clearError: true,
      ),
    );
    _persistSnapshot(immediate: true);
    _notifyHandler();
  }

  Future<void> togglePlay() async {
    if (state.currentIndex < 0) return;
    if (state.playing) {
      await pause();
    } else {
      await resume();
    }
  }

  Future<void> resume() async {
    if (state.queueIds.isEmpty || state.currentIndex < 0) return;
    if (_openedTrackId != state.currentTrackId) {
      final startAt = _openedTrackId == null && state.position > Duration.zero
          ? state.position
          : null;
      await _playTrackAt(state.currentIndex, startAt: startAt, autoPlay: true);
      return;
    }
    _setState(state.copyWith(sessionActive: true));
    await _ensureEngine();
    await _activateSession();
    await _player?.play();
    unawaited(_player?.setVolume(state.volume.clamp(0, 100)));
  }

  Future<void> pause() async {
    await _player?.pause();
    _persistSnapshot(immediate: true);
  }

  Future<void> seek(Duration position) async {
    final clamped = position < Duration.zero ? Duration.zero : position;
    if (_openedTrackId == null || _player == null) {
      _setState(state.copyWith(position: clamped));
      return;
    }
    await _player!.seek(clamped);
    _setState(state.copyWith(position: clamped));
    _notifyHandler();
    _schedulePersist();
  }

  Future<void> skipNext() async {
    if (state.queueIds.isEmpty || state.currentIndex < 0) return;
    final next = _nextIndex(manual: true);
    if (next != null) await _playTrackAt(next, autoPlay: true);
  }

  Future<void> skipPrevious() async {
    if (state.queueIds.isEmpty || state.currentIndex < 0) return;
    if (state.position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }
    final queue = state.queueIds;
    int? prev;
    if (state.currentIndex > 0) {
      prev = state.currentIndex - 1;
    } else if (state.repeat == MusicRepeatMode.all && queue.length > 1) {
      prev = queue.length - 1;
    }
    if (prev != null) await _playTrackAt(prev, autoPlay: true);
  }

  Future<void> setRepeat(MusicRepeatMode mode) async {
    _setState(state.copyWith(repeat: mode));
    _persistSnapshot(immediate: true);
    _notifyHandler();
  }

  Future<void> toggleShuffle() async {
    final enable = !state.shuffle;
    final queue = [...state.queueIds];
    if (enable) {
      _originalQueue
        ..clear()
        ..addAll(queue);
      final currentId = state.currentTrackId;
      if (queue.isEmpty) {
        _setState(state.copyWith(shuffle: true));
      } else {
        final current = currentId ?? queue.first;
        final rest = [...queue]..remove(current);
        rest.shuffle(math.Random());
        _setState(
          state.copyWith(
            shuffle: true,
            queueIds: [current, ...rest],
            currentIndex: 0,
          ),
        );
      }
    } else {
      List<String> restored;
      if (_originalQueue.length == queue.length &&
          queue.every((id) => _originalQueue.contains(id))) {
        restored = [..._originalQueue];
      } else {
        restored = [...queue];
      }
      final currentId = state.currentTrackId;
      if (currentId != null && !restored.contains(currentId)) {
        restored.insert(0, currentId);
      }
      var idx = currentId == null ? -1 : restored.indexOf(currentId);
      if (idx < 0 && restored.isNotEmpty) idx = 0;
      _originalQueue.clear();
      _setState(
        state.copyWith(shuffle: false, queueIds: restored, currentIndex: idx),
      );
    }
    _persistSnapshot(immediate: true);
    _notifyHandler();
  }

  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 100.0);
    _setState(state.copyWith(volume: clamped));
    await _player?.setVolume(clamped);
  }

  /// 开启倒计时定时关闭；传 null 或非正数表示关闭定时。
  Future<void> setSleepTimer(Duration? duration) async {
    _sleepTicker?.cancel();
    _sleepTicker = null;
    if (duration == null || duration <= Duration.zero) {
      _setState(state.copyWith(clearSleep: true));
      return;
    }
    _setState(state.copyWith(clearSleep: true));
    _setState(state.copyWith(sleepRemaining: duration));
    _sleepTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      final remaining = state.sleepRemaining;
      if (remaining == null) {
        _sleepTicker?.cancel();
        _sleepTicker = null;
        return;
      }
      final next = remaining - const Duration(seconds: 1);
      if (next <= Duration.zero) {
        _sleepTicker?.cancel();
        _sleepTicker = null;
        _setState(state.copyWith(clearSleep: true));
        unawaited(pause());
        return;
      }
      _setState(state.copyWith(sleepRemaining: next));
    });
  }

  /// 切换「播完当前歌曲后停止」。
  Future<void> setSleepAfterTrack(bool enabled) async {
    _sleepTicker?.cancel();
    _sleepTicker = null;
    _setState(state.copyWith(clearSleep: true));
    if (enabled) {
      _setState(state.copyWith(sleepAfterTrack: true));
    }
  }

  void clearError() {
    if (state.error == null) return;
    _setState(state.copyWith(clearError: true));
  }

  Future<void> stop() async {
    if (!state.sessionActive && !state.playing && _openedTrackId == null) {
      return;
    }
    await _player?.stop();
    _openedTrackId = null;
    _setState(
      state.copyWith(
        playing: false,
        buffering: false,
        loading: false,
        sessionActive: false,
        position: Duration.zero,
      ),
    );
    _persistSnapshot(immediate: true);
    _notifyHandler();
  }

  Future<void> _playTrackAt(
    int index, {
    Duration? startAt,
    bool autoPlay = true,
  }) async {
    AppLogger.d('MusicPlayback', 'ENTER _playTrackAt index=$index queueLen=${state.queueIds.length}');
    final queue = state.queueIds;
    if (index < 0 || index >= queue.length) return;
    final trackId = queue[index];
    final track = _trackIndex[trackId];
    if (track == null) {
      AppLogger.w('MusicPlayback', 'track not in _trackIndex: $trackId');
      _setState(state.copyWith(error: '曲目不存在或已从音乐库移除', loading: false));
      return;
    }
    _setState(
      state.copyWith(
        currentIndex: index,
        loading: true,
        buffering: false,
        sessionActive: autoPlay ? true : state.sessionActive,
        position: startAt ?? Duration.zero,
        duration: track.duration ?? Duration.zero,
        clearError: true,
      ),
    );
    _notifyHandler();
    try {
      await _ensureEngine();
      final proxy = await _ensureProxy();
      final url = proxy.audioUrl(track.serverId, track.id);
      AppLogger.d('MusicPlayback', '_playTrackAt track=${track.title} url=$url');
      if (url.isEmpty) {
        throw StateError('音频代理未启动');
      }
      if (_disposed) return;
      _openedTrackId = track.id;
      if (autoPlay) await _activateSession();
      await _player!.open(
        Media(
          url,
          start: startAt != null && startAt > Duration.zero ? startAt : null,
        ),
        play: autoPlay,
      );
      AppLogger.d('MusicPlayback', '_player.open returned for ${track.title}');
      _setState(state.copyWith(loading: false));
      _notifyHandler();
      _persistSnapshot(immediate: true);
      unawaited(ref.read(musicLibraryProvider.notifier).recordPlayed(track.id));
      // 边听边补全封面/歌词/元数据
      Future<void>.microtask(() {
        if (_disposed) return;
        unawaited(ref.read(musicEnrichmentProvider.notifier).ensureEnriched());
      });
    } catch (e, st) {
      AppLogger.e('MusicPlayback', '_playTrackAt failed', e, st);
      _setState(
        state.copyWith(
          loading: false,
          buffering: false,
          playing: false,
          error: '无法播放：$e',
        ),
      );
      _notifyHandler();
    }
  }

  int? _nextIndex({required bool manual}) {
    final queue = state.queueIds;
    if (queue.isEmpty || state.currentIndex < 0) return null;
    if (state.currentIndex + 1 < queue.length) return state.currentIndex + 1;
    if (state.repeat == MusicRepeatMode.all) return 0;
    return null;
  }

  Future<void> _handleCompletion() async {
    if (state.queueIds.isEmpty || state.currentIndex < 0) return;
    if (state.sleepAfterTrack) {
      final p = _player;
      if (p != null) await p.pause();
      final end = state.duration > Duration.zero ? state.duration : state.position;
      _setState(
        state.copyWith(playing: false, position: end, clearSleep: true),
      );
      _persistSnapshot(immediate: true);
      _notifyHandler();
      return;
    }
    if (state.repeat == MusicRepeatMode.one) {
      await _playTrackAt(state.currentIndex, autoPlay: true);
      return;
    }
    final next = _nextIndex(manual: false);
    if (next != null) {
      await _playTrackAt(next, autoPlay: true);
    } else {
      // 顺序播放到末尾：停在当前曲目末尾
      final p = _player;
      if (p != null) await p.pause();
      final end = state.duration > Duration.zero ? state.duration : state.position;
      _setState(state.copyWith(playing: false, position: end));
      _persistSnapshot(immediate: true);
      _notifyHandler();
    }
  }

  void _maybeUpdateTrackDuration(Duration d) {
    final currentId = state.currentTrackId;
    if (currentId == null) return;
    final track = _trackIndex[currentId];
    if (track == null) return;
    final ms = d.inMilliseconds;
    if (ms <= 0) return;
    final existing = track.durationMs;
    if (existing != null && (existing - ms).abs() < 1500) return;
    final updated = track.copyWith(durationMs: ms);
    _trackIndex[currentId] = updated;
    ref.read(musicLibraryProvider.notifier).applyTrackUpdate(updated);
  }

  // -------------------------------------------------------------------------
  // 快照持久化
  // -------------------------------------------------------------------------

  void _schedulePersist() {
    _persistTimer ??= Timer(const Duration(milliseconds: 2500), () {
      _persistTimer = null;
      _persistSnapshot();
    });
  }

  void _persistSnapshot({bool immediate = false}) {
    final sid = _serverId;
    if (sid == null) return;
    _persistTimer?.cancel();
    _persistTimer = null;
    final snapshot = MusicPlaybackSnapshot(
      queueIds: state.queueIds,
      currentTrackId: state.currentTrackId,
      positionMs: state.position.inMilliseconds,
      shuffle: state.shuffle,
      repeat: state.repeat,
    );
    final store = _store;
    unawaited(store.savePlaybackSnapshot(sid, snapshot));
    if (immediate) {
      // 同步写入常用用户数据（喜欢/最近播放）以便页面立即持久化
      unawaited(ref.read(musicLibraryProvider.notifier).flushUserData());
    }
  }

  // -------------------------------------------------------------------------
  // 系统媒体会话（通知栏/锁屏/耳机按键）
  // -------------------------------------------------------------------------

  void _notifyHandlerThrottled() {
    if (_handlerThrottlePending) return;
    _handlerThrottlePending = true;
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      _handlerThrottlePending = false;
      if (!_disposed) _notifyHandler();
    });
  }

  void _notifyHandler() {
    final handler = _handler;
    if (handler == null) return;
    try {
      final items = <MediaItem>[];
      for (final id in state.queueIds) {
        final t = _trackIndex[id];
        if (t != null) items.add(_buildMediaItem(t));
      }
      handler.publishQueue(items);
      final currentId = state.currentTrackId;
      final current = currentId == null ? null : _trackIndex[currentId];
      if (current != null) {
        handler.publishMediaItem(_buildMediaItem(current));
      }
      final AudioProcessingState processing;
      if (current == null) {
        processing = AudioProcessingState.idle;
      } else if (state.loading) {
        processing = AudioProcessingState.loading;
      } else if (state.buffering) {
        processing = AudioProcessingState.buffering;
      } else {
        processing = AudioProcessingState.ready;
      }
      handler.publishPlaybackState(
        PlaybackState(
          controls: [
            MediaControl.skipToPrevious,
            if (state.playing) MediaControl.pause else MediaControl.play,
            MediaControl.skipToNext,
          ],
          systemActions: const {
            MediaAction.seek,
            MediaAction.seekForward,
            MediaAction.seekBackward,
          },
          androidCompactActionIndices: const [0, 1, 2],
          processingState: processing,
          playing: state.playing,
          updatePosition: state.position,
          bufferedPosition: state.position,
          speed: 1.0,
          queueIndex: state.currentIndex >= 0 ? state.currentIndex : null,
        ),
      );
    } catch (_) {
      // 系统媒体会话发布失败不影响播放
    }
  }

  MediaItem _buildMediaItem(MusicTrack track) {
    String? coverPath;
    try {
      coverPath = _store.coverPath(
        track.serverId,
        MusicCatalogStore.albumCoverKey(track),
      );
    } catch (_) {
      coverPath = null;
    }
    return MediaItem(
      id: track.id,
      album: track.displayAlbum,
      title: track.displayTitle,
      artist: track.displayArtist,
      duration: track.duration,
      artUri: coverPath != null ? Uri.file(coverPath) : null,
      extras: {'serverId': track.serverId, 'fsId': track.fsId},
    );
  }

  // -------------------------------------------------------------------------
  // MusicAudioController
  // -------------------------------------------------------------------------

  @override
  Future<void> audioPlay() async {
    await resume();
  }

  @override
  Future<void> audioPause() async {
    await pause();
  }

  @override
  Future<void> audioSkipToNext() async {
    await skipNext();
  }

  @override
  Future<void> audioSkipToPrevious() async {
    await skipPrevious();
  }

  @override
  Future<void> audioSeek(Duration position) async {
    await seek(position);
  }

  @override
  Future<void> audioStop() async {
    await stop();
  }
}

final musicPlaybackProvider =
    NotifierProvider<MusicPlaybackNotifier, MusicPlaybackState>(
      MusicPlaybackNotifier.new,
    );

/// 当前播放曲目（结合音乐库最新元数据）。
final musicCurrentTrackProvider = Provider<MusicTrack?>((ref) {
  final playback = ref.watch(musicPlaybackProvider);
  final id = playback.currentTrackId;
  if (id == null) return null;
  final lookup = ref.watch(musicTrackLookupProvider);
  return lookup[id];
});
