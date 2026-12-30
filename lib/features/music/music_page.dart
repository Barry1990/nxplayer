import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../domain/music/music_models.dart';
import '../app_providers.dart';
import '../widgets/skeleton.dart';
import 'music_enrichment_providers.dart';
import 'music_library_providers.dart';
import 'music_playback_providers.dart';
import 'music_widgets.dart';

/// 音乐 Tab：音乐库总览、歌曲 / 专辑 / 歌手浏览、播放全部与扫描/刮削进度。
class MusicPage extends ConsumerStatefulWidget {
  const MusicPage({super.key});

  @override
  ConsumerState<MusicPage> createState() => _MusicPageState();
}

class _MusicPageState extends ConsumerState<MusicPage> {
  int _segment = 0;
  bool _showSearch = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(musicLibraryProvider).tracks.isNotEmpty) {
        unawaited(ref.read(musicEnrichmentProvider.notifier).ensureEnriched());
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _rescan() async {
    try {
      final outcome = await ref.read(musicLibraryProvider.notifier).rescan();
      if (!mounted) return;
      final hint = outcome?.hint;
      final count = ref.read(musicLibraryProvider).tracks.length;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(hint?.message ?? '扫描完成，共 $count 首歌曲')),
        );
      if (hint == null) {
        unawaited(ref.read(musicEnrichmentProvider.notifier).ensureEnriched());
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('扫描失败：$e')));
    }
  }

  void _toggleSearch() {
    setState(() {
      _showSearch = !_showSearch;
      if (!_showSearch) {
        _searchController.clear();
      }
    });
    if (_showSearch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    } else {
      _searchFocus.unfocus();
    }
  }

  Future<void> _playAll(
    List<MusicTrack> tracks, {
    required bool random,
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

  @override
  Widget build(BuildContext context) {
    final server = ref.watch(activeServerProvider);
    final source = ref.watch(activeMusicSourceProvider);
    final library = ref.watch(musicLibraryProvider);
    final enrichment = ref.watch(musicEnrichmentProvider);
    final albums = ref.watch(musicAlbumsProvider);
    final artists = ref.watch(musicArtistsProvider);
    final playback = ref.watch(musicPlaybackProvider);
    final query = _searchController.text.trim().toLowerCase();

    ref.listen<MusicLibraryState>(musicLibraryProvider, (previous, next) {
      final becameNonEmpty =
          (previous?.tracks.isEmpty ?? true) && next.tracks.isNotEmpty;
      final scanFinished =
          (previous?.scanning ?? false) && !next.scanning && next.tracks.isNotEmpty;
      if (becameNonEmpty || scanFinished) {
        Future<void>.microtask(() {
          if (!mounted) return;
          unawaited(ref.read(musicEnrichmentProvider.notifier).ensureEnriched());
        });
      }
    });

    final tracks = library.tracks;
    final scanning = library.scanning;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('音乐'),
        actions: [
          if (source != null) ...[
            IconButton(
              tooltip: _showSearch ? '关闭搜索' : '搜索歌曲 / 专辑 / 歌手',
              icon: Icon(
                _showSearch ? Icons.search_off_rounded : Icons.search_rounded,
                color: _showSearch ? AppTheme.primary : AppTheme.textPrimary,
              ),
              onPressed: _toggleSearch,
            ),
            IconButton(
              tooltip: scanning ? '正在扫描…' : '重新扫描音乐',
              icon: scanning
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
              onPressed: scanning ? null : _rescan,
            ),
          ],
          IconButton(
            tooltip: '音乐设置',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => context.push('/music/settings'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: server == null
          ? EmptyStateView(
              icon: Icons.library_music_outlined,
              title: '还没有连接媒体源',
              message: '连接百度网盘或 Emby 后即可流式播放 MP3 / FLAC / WAV 等音乐\n边听边缓存，自动补全封面与歌词',
              actionLabel: '前往连接',
              onAction: () => context.go('/servers'),
            )
          : source == null
              ? EmptyStateView(
                  icon: Icons.music_off_rounded,
                  title: '当前服务器暂不支持音乐',
                  message: '音乐功能目前已支持百度网盘与 Emby\n更多来源将在后续版本开放',
                  actionLabel: '切换服务器',
                  onAction: () => context.go('/servers'),
                )
              : tracks.isEmpty
                  ? (scanning
                      ? _ScanningMusicPlaceholder(scanned: library.scannedCount)
                      : EmptyStateView(
                          icon: library.scanHint?.needsLibrarySetup == true
                              ? Icons.folder_off_outlined
                              : Icons.library_music_outlined,
                          title: library.scanHint?.needsLibrarySetup == true
                              ? '还没有配置音乐目录'
                              : '音乐库还是空的',
                          message: library.scanError != null
                              ? '扫描失败：${library.scanError}'
                              : (library.scanHint?.message ??
                                  '扫描网盘授权目录下的 MP3 / FLAC / WAV 等音频文件\n扫描完成后会自动解析内嵌标签，并在线补全封面与歌词'),
                          actionLabel:
                              library.scanHint?.needsLibrarySetup == true
                              ? '前往配置媒体库'
                              : '扫描音乐',
                          onAction: library.scanHint?.needsLibrarySetup == true
                              ? () => context.go('/servers')
                              : _rescan,
                        ))
                  : _buildLibrary(
                      context: context,
                      library: library,
                      enrichment: enrichment,
                      albums: albums,
                      artists: artists,
                      playback: playback,
                      query: query,
                      scanning: scanning,
                    ),
    );
  }

  Widget _buildLibrary({
    required BuildContext context,
    required MusicLibraryState library,
    required MusicEnrichmentStatus enrichment,
    required List<MusicAlbum> albums,
    required List<MusicArtist> artists,
    required MusicPlaybackState playback,
    required String query,
    required bool scanning,
  }) {
    final allTracks = library.tracks;
    final filteredTracks = query.isEmpty
        ? allTracks
        : allTracks.where((t) {
            final haystack =
                '${t.displayTitle} ${t.displayArtist} ${t.displayAlbum} ${t.name}'
                    .toLowerCase();
            return haystack.contains(query);
          }).toList();
    final filteredAlbums = query.isEmpty
        ? albums
        : albums.where((a) {
            final haystack = '${a.title} ${a.artist}'.toLowerCase();
            return haystack.contains(query);
          }).toList();
    final filteredArtists = query.isEmpty
        ? artists
        : artists.where((a) => a.name.toLowerCase().contains(query)).toList();

    final totalBytes = allTracks.fold<int>(0, (sum, t) => sum + t.size);
    final favoritesCount = library.userData.favoriteIds.length;
    final recentCount = library.userData.recentIds.length;
    final playlistCount = library.userData.playlists.length;
    final bottomPadding = MediaQuery.paddingOf(context).bottom + 172;

    return RefreshIndicator(
      onRefresh: _rescan,
      color: AppTheme.primary,
      backgroundColor: AppTheme.surfaceHigh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        slivers: [
          SliverToBoxAdapter(
            child: _LibraryStatusCard(
              serverName: ref.watch(activeServerProvider)?.name ?? '百度网盘',
              trackCount: allTracks.length,
              totalBytes: totalBytes,
              scannedAtMs: library.scannedAtMs,
              scanning: scanning,
              scannedCount: library.scannedCount,
              scanError: library.scanError,
              enrichment: enrichment,
              onRescan: _rescan,
            ),
          ),
          if (_showSearch)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: TextField(
                  controller: _searchController,
                  focusNode: _searchFocus,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: '搜索歌曲、专辑或歌手',
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      size: 20,
                      color: AppTheme.textSecondary,
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 42,
                      minHeight: 42,
                    ),
                    suffixIcon: query.isNotEmpty
                        ? IconButton(
                            tooltip: '清除',
                            icon: const Icon(Icons.cancel_rounded, size: 18),
                            color: AppTheme.textTertiary,
                            onPressed: () {
                              _searchController.clear();
                              setState(() {});
                            },
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                  ),
                  style: const TextStyle(
                    fontSize: 14.5,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: _QuickTile(
                      icon: Icons.favorite_rounded,
                      color: AppTheme.primary,
                      label: '我喜欢',
                      value: '$favoritesCount',
                      onTap: () => context.push('/music/favorites'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _QuickTile(
                      icon: Icons.history_rounded,
                      color: AppTheme.primarySoft,
                      label: '最近播放',
                      value: '$recentCount',
                      onTap: () => context.push('/music/recent'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _QuickTile(
                      icon: Icons.queue_music_rounded,
                      color: AppTheme.accentGold,
                      label: '歌单',
                      value: '$playlistCount',
                      onTap: () => context.push('/music/playlists'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SliverToBoxAdapter(child: _CachedEntryTile()),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: FilledButton.icon(
                        onPressed: filteredTracks.isEmpty
                            ? null
                            : () => _playAll(filteredTracks, random: false),
                        icon: const Icon(Icons.play_arrow_rounded, size: 21),
                        label: Text('播放全部 (${filteredTracks.length})'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    height: 44,
                    child: OutlinedButton.icon(
                      onPressed: filteredTracks.isEmpty
                          ? null
                          : () => _playAll(filteredTracks, random: true),
                      icon: Icon(
                        Icons.shuffle_rounded,
                        size: 18,
                        color: playback.shuffle
                            ? AppTheme.primary
                            : AppTheme.textPrimary,
                      ),
                      label: const Text('随机播放'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: _SegmentBar(
                segment: _segment,
                songCount: filteredTracks.length,
                albumCount: filteredAlbums.length,
                artistCount: filteredArtists.length,
                onChanged: (value) => setState(() => _segment = value),
              ),
            ),
          ),
          ..._buildSegmentSlivers(
            tracks: filteredTracks,
            albums: filteredAlbums,
            artists: filteredArtists,
          ),
          SliverToBoxAdapter(child: SizedBox(height: bottomPadding)),
        ],
      ),
    );
  }

  List<Widget> _buildSegmentSlivers({
    required List<MusicTrack> tracks,
    required List<MusicAlbum> albums,
    required List<MusicArtist> artists,
  }) {
    if (_segment == 0) {
      if (tracks.isEmpty) return const [_NoMatchHint()];
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          sliver: SliverList.builder(
            itemCount: tracks.length,
            itemBuilder: (context, index) {
              final track = tracks[index];
              return MusicTrackTile(
                track: track,
                contextTracks: tracks,
                index: index,
              );
            },
          ),
        ),
      ];
    }
    if (_segment == 1) {
      if (albums.isEmpty) return const [_NoMatchHint()];
      return [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 190,
              mainAxisSpacing: 16,
              crossAxisSpacing: 12,
              childAspectRatio: 0.72,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) => _AlbumCard(album: albums[index]),
              childCount: albums.length,
            ),
          ),
        ),
      ];
    }
    if (artists.isEmpty) return const [_NoMatchHint()];
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        sliver: SliverList.builder(
          itemCount: artists.length,
          itemBuilder: (context, index) => _ArtistTile(artist: artists[index]),
        ),
      ),
    ];
  }
}

class _ScanningMusicPlaceholder extends StatelessWidget {
  final int scanned;

  const _ScanningMusicPlaceholder({required this.scanned});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 30,
              height: 30,
              child: CircularProgressIndicator(strokeWidth: 2.6),
            ),
            const SizedBox(height: 18),
            const Text(
              '正在扫描网盘中的音乐…',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '已发现 $scanned 个音频文件\n扫描完成后会缓存音乐目录并自动刮削封面与歌词',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppTheme.textSecondary,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatScannedAt(int ms) {
  if (ms <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}

class _LibraryStatusCard extends StatelessWidget {
  final String serverName;
  final int trackCount;
  final int totalBytes;
  final int scannedAtMs;
  final bool scanning;
  final int scannedCount;
  final String? scanError;
  final MusicEnrichmentStatus enrichment;
  final VoidCallback onRescan;

  const _LibraryStatusCard({
    required this.serverName,
    required this.trackCount,
    required this.totalBytes,
    required this.scannedAtMs,
    required this.scanning,
    required this.scannedCount,
    required this.scanError,
    required this.enrichment,
    required this.onRescan,
  });

  @override
  Widget build(BuildContext context) {
    final parts = <String>['共 $trackCount 首'];
    final bytesLabel = formatBytes(totalBytes);
    if (bytesLabel.isNotEmpty) parts.add(bytesLabel);
    final scannedLabel = _formatScannedAt(scannedAtMs);
    if (scannedLabel.isNotEmpty) parts.add('更新于 $scannedLabel');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 11, 8, 11),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.border, width: 0.8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.cloud_rounded,
                    size: 18,
                    color: AppTheme.primarySoft,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        serverName,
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
                        scanning
                            ? '正在扫描… 已发现 $scannedCount 首'
                            : parts.join(' · '),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppTheme.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: scanning ? null : onRescan,
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.primarySoft,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    scanning ? '扫描中…' : '重新扫描',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (scanning) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: const LinearProgressIndicator(minHeight: 2.4),
              ),
            ],
            if (enrichment.running) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: enrichment.total > 0 ? enrichment.progress : null,
                  minHeight: 2.4,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '正在补全封面与歌词 ${enrichment.done}/${enrichment.total}'
                '${enrichment.matched > 0 ? ' · 已匹配 ${enrichment.matched}' : ''}'
                '${enrichment.currentTitle != null ? '\n${enrichment.currentTitle}' : ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textSecondary,
                  height: 1.4,
                ),
              ),
            ],
            if (scanError != null && !scanning) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppTheme.danger.withValues(alpha: 0.3),
                    width: 0.7,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      size: 16,
                      color: AppTheme.danger,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        scanError!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.danger,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CachedEntryTile extends ConsumerStatefulWidget {
  const _CachedEntryTile();

  @override
  ConsumerState<_CachedEntryTile> createState() => _CachedEntryTileState();
}

class _CachedEntryTileState extends ConsumerState<_CachedEntryTile> {
  int _count = 0;
  int _bytes = 0;
  String? _serverId;
  String? _trackKey;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    if (_loading) return;
    _loading = true;
    try {
      final serverId = ref.read(activeServerProvider)?.id;
      if (serverId == null) {
        if (mounted) {
          setState(() {
            _count = 0;
            _bytes = 0;
          });
        }
        return;
      }
      final entries = await ref
          .read(musicAudioCacheProvider(serverId))
          .allEntries();
      var bytes = 0;
      var count = 0;
      for (final entry in entries) {
        if (entry.downloadedBytes <= 0) continue;
        count++;
        bytes += entry.downloadedBytes;
      }
      if (!mounted) return;
      setState(() {
        _count = count;
        _bytes = bytes;
      });
    } catch (_) {
      // 缓存统计失败不影响展示
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final serverId = ref.watch(activeServerProvider)?.id;
    final playingId = ref.watch(
      musicPlaybackProvider.select((s) => s.currentTrackId),
    );
    if (serverId != _serverId || (playingId != null && playingId != _trackKey)) {
      _serverId = serverId;
      _trackKey = playingId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_refresh());
      });
    }
    final bytesLabel = formatBytes(_bytes);
    final subtitle = _count == 0
        ? '边听边缓存的音频会显示在这里'
        : '$_count 首 · $bytesLabel';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Material(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => context.push('/music/cached'),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.border, width: 0.8),
            ),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: AppTheme.success.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(
                    Icons.offline_pin_rounded,
                    size: 17,
                    color: AppTheme.success,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '已缓存歌曲',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 19,
                  color: AppTheme.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final VoidCallback onTap;

  const _QuickTile({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.border, width: 0.8),
          ),
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, size: 15, color: color),
                  ),
                  const Spacer(),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 17,
                    color: AppTheme.textTertiary,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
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

class _SegmentBar extends StatelessWidget {
  final int segment;
  final int songCount;
  final int albumCount;
  final int artistCount;
  final ValueChanged<int> onChanged;

  const _SegmentBar({
    required this.segment,
    required this.songCount,
    required this.albumCount,
    required this.artistCount,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final items = [
      ('歌曲', songCount),
      ('专辑', albumCount),
      ('歌手', artistCount),
    ];
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border, width: 0.8),
      ),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    color: segment == i
                        ? AppTheme.primary.withValues(alpha: 0.18)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: segment == i
                          ? AppTheme.primary.withValues(alpha: 0.36)
                          : Colors.transparent,
                      width: 0.7,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '${items[i].$1} ${items[i].$2}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight:
                          segment == i ? FontWeight.w700 : FontWeight.w500,
                      color: segment == i
                          ? AppTheme.primary
                          : AppTheme.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NoMatchHint extends StatelessWidget {
  const _NoMatchHint();

  @override
  Widget build(BuildContext context) {
    return const SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: 56),
        child: Center(
          child: Text(
            '没有找到匹配的内容',
            style: TextStyle(fontSize: 13, color: AppTheme.textTertiary),
          ),
        ),
      ),
    );
  }
}

class _AlbumCard extends StatelessWidget {
  final MusicAlbum album;

  const _AlbumCard({required this.album});

  @override
  Widget build(BuildContext context) {
    final coverTrack = album.coverTrack;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => context.push(
        '/music/album?key=${Uri.encodeQueryComponent(album.key)}',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (coverTrack == null) {
                  return Container(
                    decoration: BoxDecoration(
                      color: AppTheme.surfaceHigh,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.album_rounded,
                      size: 34,
                      color: AppTheme.textTertiary,
                    ),
                  );
                }
                return MusicCover(
                  track: coverTrack,
                  size: constraints.maxWidth,
                  radius: 14,
                  iconSize: 34,
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Text(
            album.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${album.artist} · ${album.tracks.length} 首',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.5,
              color: AppTheme.textSecondary,
              height: 1.25,
            ),
          ),
        ],
      ),
    );
  }
}

class _ArtistTile extends StatelessWidget {
  final MusicArtist artist;

  const _ArtistTile({required this.artist});

  @override
  Widget build(BuildContext context) {
    final initial = artist.name.trim().isEmpty
        ? '?'
        : artist.name.trim().characters.first;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => context.push(
        '/music/artist?name=${Uri.encodeQueryComponent(artist.name)}',
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [AppTheme.surfaceHigh, AppTheme.surfaceHighest],
                ),
                border: Border.all(color: AppTheme.border, width: 0.8),
              ),
              alignment: Alignment.center,
              child: Text(
                initial,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primarySoft,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    artist.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${artist.tracks.length} 首歌曲 · ${artist.albums.length} 张专辑',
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
            const Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: AppTheme.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}
