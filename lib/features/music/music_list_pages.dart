import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/music/audio_cache_manager.dart';
import '../../domain/music/music_models.dart';
import '../app_providers.dart';
import '../widgets/skeleton.dart';
import 'music_library_providers.dart';
import 'music_widgets.dart';
import 'track_sheet.dart';

/// 我喜欢：收藏的全部歌曲。
class MusicFavoritesPage extends ConsumerWidget {
  const MusicFavoritesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(musicFavoritesProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('我喜欢')),
      body: tracks.isEmpty
          ? const EmptyStateView(
              icon: Icons.favorite_border_rounded,
              title: '还没有喜欢的歌曲',
              message: '在歌曲列表或正在播放页点击爱心\n喜欢的歌曲会集中显示在这里',
            )
          : CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: MusicCollectionHeader(
                    leading: const MusicIconCover(
                      icon: Icons.favorite_rounded,
                      size: 128,
                      radius: 20,
                      foreground: AppTheme.primary,
                      colors: [Color(0xFF2E1B14), AppTheme.surfaceHighest],
                    ),
                    title: '我喜欢',
                    subtitle:
                        '共 ${tracks.length} 首 · ${formatMusicDuration(totalMusicDuration(tracks))}',
                    tracks: tracks,
                  ),
                ),
                MusicTrackSliver(tracks: tracks),
                SliverToBoxAdapter(
                  child: SizedBox(height: musicBottomInset(context)),
                ),
              ],
            ),
    );
  }
}

/// 已缓存：已落地到本地的音频文件（含未完成的边听边缓存）。
class MusicCachedPage extends ConsumerStatefulWidget {
  const MusicCachedPage({super.key});

  @override
  ConsumerState<MusicCachedPage> createState() => _MusicCachedPageState();
}

class _MusicCachedPageState extends ConsumerState<MusicCachedPage> {
  List<AudioCacheEntry>? _entries;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final serverId = ref.read(activeServerProvider)?.id;
      if (serverId == null) {
        if (mounted) setState(() => _entries = const []);
        return;
      }
      final list = await ref
          .read(musicAudioCacheProvider(serverId))
          .allEntries();
      list.sort((a, b) => b.lastAccessAtMs.compareTo(a.lastAccessAtMs));
      if (!mounted) return;
      setState(() => _entries = list);
    } catch (_) {
      if (mounted) setState(() => _entries = const []);
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final lookup = ref.watch(musicTrackLookupProvider);
    final entries = _entries;
    if (entries == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('已缓存')),
        body: const Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.4),
          ),
        ),
      );
    }
    final tracks = <MusicTrack>[];
    for (final entry in entries) {
      final track = lookup[entry.trackId];
      if (track == null) continue;
      tracks.add(track);
    }
    final totalBytes = entries.fold<int>(
      0,
      (sum, e) => sum + e.downloadedBytes,
    );
    final bytesLabel = formatBytes(totalBytes);
    final parts = <String>[
      '${tracks.length} 首',
      if (bytesLabel.isNotEmpty) bytesLabel,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('已缓存'),
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => unawaited(_load()),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: tracks.isEmpty
          ? const EmptyStateView(
              icon: Icons.offline_pin_outlined,
              title: '还没有缓存的歌曲',
              message: '边听边缓存开启后，播放过的歌曲会缓存在本地\n再次播放无需重新下载',
            )
          : RefreshIndicator(
              onRefresh: _load,
              color: AppTheme.primary,
              backgroundColor: AppTheme.surfaceHigh,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                slivers: [
                  SliverToBoxAdapter(
                    child: MusicCollectionHeader(
                      leading: const MusicIconCover(
                        icon: Icons.offline_pin_rounded,
                        size: 128,
                        radius: 20,
                        foreground: AppTheme.success,
                      ),
                      title: '已缓存',
                      subtitle: parts.join(' · '),
                      tracks: tracks,
                    ),
                  ),
                  MusicTrackSliver(tracks: tracks),
                  SliverToBoxAdapter(
                    child: SizedBox(height: musicBottomInset(context)),
                  ),
                ],
              ),
            ),
    );
  }
}

/// 最近播放：按最近播放时间倒序。
class MusicRecentPage extends ConsumerWidget {
  const MusicRecentPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(musicRecentProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('最近播放')),
      body: tracks.isEmpty
          ? const EmptyStateView(
              icon: Icons.history_rounded,
              title: '还没有播放记录',
              message: '播放过的歌曲会按最近顺序出现在这里',
            )
          : CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: MusicCollectionHeader(
                    leading: const MusicIconCover(
                      icon: Icons.history_rounded,
                      size: 128,
                      radius: 20,
                    ),
                    title: '最近播放',
                    subtitle: '最近 ${tracks.length} 首',
                    tracks: tracks,
                  ),
                ),
                MusicTrackSliver(tracks: tracks),
                SliverToBoxAdapter(
                  child: SizedBox(height: musicBottomInset(context)),
                ),
              ],
            ),
    );
  }
}

/// 歌单列表：新建、重命名、删除与进入歌单详情。
class MusicPlaylistsPage extends ConsumerWidget {
  const MusicPlaylistsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(
      musicLibraryProvider.select((s) => s.userData.playlists),
    );
    final lookup = ref.watch(musicTrackLookupProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('歌单'),
        actions: [
          IconButton(
            tooltip: '新建歌单',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => unawaited(promptCreateMusicPlaylist(context, ref)),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: playlists.isEmpty
          ? EmptyStateView(
              icon: Icons.queue_music_rounded,
              title: '还没有歌单',
              message: '把喜欢的歌曲整理成歌单\n也可以从歌曲菜单中添加到歌单',
              actionLabel: '新建歌单',
              onAction: () => unawaited(promptCreateMusicPlaylist(context, ref)),
            )
          : CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                SliverList.builder(
                  itemCount: playlists.length,
                  itemBuilder: (context, index) => _PlaylistTile(
                    playlist: playlists[index],
                    lookup: lookup,
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(height: musicBottomInset(context)),
                ),
              ],
            ),
    );
  }
}

class _PlaylistTile extends ConsumerWidget {
  final MusicPlaylist playlist;
  final Map<String, MusicTrack> lookup;

  const _PlaylistTile({required this.playlist, required this.lookup});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    MusicTrack? coverTrack;
    for (final id in playlist.trackIds) {
      final track = lookup[id];
      if (track != null) {
        coverTrack = track;
        break;
      }
    }
    return InkWell(
      onTap: () => context.push(
        '/music/playlist?id=${Uri.encodeQueryComponent(playlist.id)}',
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 7, 6, 7),
        child: Row(
          children: [
            if (coverTrack != null)
              MusicCover(
                track: coverTrack,
                size: 56,
                radius: 12,
                iconSize: 24,
              )
            else
              const MusicIconCover(
                icon: Icons.queue_music_rounded,
                size: 56,
                radius: 12,
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    playlist.name,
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
                    '${playlist.trackIds.length} 首歌曲',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              tooltip: '歌单操作',
              icon: const Icon(
                Icons.more_vert_rounded,
                size: 20,
                color: AppTheme.textSecondary,
              ),
              onSelected: (value) =>
                  unawaited(_handlePlaylistMenu(context, ref, playlist, value)),
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'rename', child: Text('重命名')),
                PopupMenuItem(value: 'delete', child: Text('删除歌单')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 歌单详情：播放、重命名、删除与移除歌曲。
class MusicPlaylistDetailPage extends ConsumerWidget {
  final String playlistId;

  const MusicPlaylistDetailPage({super.key, required this.playlistId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(musicLibraryProvider);
    final playlist = findFirstOrNull(
      library.userData.playlists,
      (p) => p.id == playlistId,
    );
    if (playlist == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('歌单')),
        body: const _MissingHint(text: '歌单不存在或已删除'),
      );
    }
    final tracks = library.tracksByIds(playlist.trackIds);
    final coverTrack = tracks.isNotEmpty ? tracks.first : null;
    final totalDuration = totalMusicDuration(tracks);
    final subtitleParts = <String>[
      '${tracks.length} 首',
      if (totalDuration > Duration.zero) formatDuration(totalDuration),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(
          playlist.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          PopupMenuButton<String>(
            tooltip: '歌单操作',
            icon: const Icon(
              Icons.more_vert_rounded,
              size: 22,
              color: AppTheme.textPrimary,
            ),
            onSelected: (value) =>
                unawaited(_handlePlaylistMenu(context, ref, playlist, value)),
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'rename', child: Text('重命名')),
              PopupMenuItem(value: 'delete', child: Text('删除歌单')),
            ],
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: MusicCollectionHeader(
              leading: coverTrack != null
                  ? MusicCover(
                      track: coverTrack,
                      size: 128,
                      radius: 20,
                      iconSize: 44,
                    )
                  : const MusicIconCover(
                      icon: Icons.queue_music_rounded,
                      size: 128,
                      radius: 20,
                    ),
              title: playlist.name,
              subtitle: subtitleParts.join(' · '),
              tracks: tracks,
            ),
          ),
          if (tracks.isEmpty)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 48, horizontal: 24),
                child: Center(
                  child: Text(
                    '歌单里还没有歌曲\n在歌曲菜单里选择「加入歌单」即可添加',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppTheme.textTertiary,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
            )
          else
            MusicTrackSliver(tracks: tracks, playlistId: playlist.id),
          SliverToBoxAdapter(
            child: SizedBox(height: musicBottomInset(context)),
          ),
        ],
      ),
    );
  }
}

Future<void> _handlePlaylistMenu(
  BuildContext context,
  WidgetRef ref,
  MusicPlaylist playlist,
  String action,
) async {
  if (action == 'rename') {
    final name = await promptRenameMusicPlaylist(context, initial: playlist.name);
    if (name == null) return;
    await ref
        .read(musicLibraryProvider.notifier)
        .renamePlaylist(playlist.id, name);
    return;
  }
  if (action == 'delete') {
    final confirmed = await _confirmDeletePlaylist(context, playlist);
    if (!confirmed) return;
    await ref.read(musicLibraryProvider.notifier).deletePlaylist(playlist.id);
    if (context.mounted && context.canPop()) context.pop();
  }
}

Future<bool> _confirmDeletePlaylist(
  BuildContext context,
  MusicPlaylist playlist,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('删除歌单'),
      content: Text('确定删除歌单「${playlist.name}」吗？歌曲文件不会被删除。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          style: TextButton.styleFrom(foregroundColor: AppTheme.danger),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  return ok == true;
}

class _MissingHint extends StatelessWidget {
  final String text;

  const _MissingHint({required this.text});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: AppTheme.textSecondary),
        ),
      ),
    );
  }
}
