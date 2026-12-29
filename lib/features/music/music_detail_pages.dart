import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../domain/music/music_models.dart';
import 'music_library_providers.dart';
import 'music_widgets.dart';

/// 专辑详情：封面、发行信息与曲目列表（按碟号 / 曲目号排序）。
class MusicAlbumDetailPage extends ConsumerWidget {
  final String albumKey;

  const MusicAlbumDetailPage({super.key, required this.albumKey});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final albums = ref.watch(musicAlbumsProvider);
    final album = findFirstOrNull(albums, (a) => a.key == albumKey);
    if (album == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('专辑')),
        body: const _MissingHint(text: '专辑不存在或歌曲已从音乐库移除'),
      );
    }
    final tracks = album.tracks;
    final coverTrack = album.coverTrack;
    final width = MediaQuery.sizeOf(context).width;
    final coverSize = (width * 0.42).clamp(140.0, 220.0);
    final parts = <String>[
      album.artist,
      if (album.year != null && album.year! > 0) '${album.year}',
      '${tracks.length} 首',
      if (album.totalDuration > Duration.zero)
        formatDuration(album.totalDuration),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(
          album.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: MusicCollectionHeader(
              center: true,
              leading: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 28,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: coverTrack != null
                    ? MusicCover(
                        track: coverTrack,
                        size: coverSize,
                        radius: 20,
                        iconSize: 46,
                      )
                    : MusicIconCover(
                        icon: Icons.album_rounded,
                        size: coverSize,
                        radius: 20,
                      ),
              ),
              title: album.title,
              subtitle: parts.join(' · '),
              tracks: tracks,
            ),
          ),
          MusicTrackSliver(
            tracks: tracks,
            showIndex: true,
            showCover: false,
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: musicBottomInset(context)),
          ),
        ],
      ),
    );
  }
}

/// 歌手详情：头像、专辑横滑与全部歌曲。
class MusicArtistDetailPage extends ConsumerWidget {
  final String artistName;

  const MusicArtistDetailPage({super.key, required this.artistName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artists = ref.watch(musicArtistsProvider);
    final artist = findFirstOrNull(artists, (a) => a.name == artistName);
    if (artist == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('歌手')),
        body: const _MissingHint(text: '歌手不存在或歌曲已从音乐库移除'),
      );
    }
    final trimmed = artist.name.trim();
    final initial = trimmed.isEmpty ? '?' : trimmed.characters.first;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          artist.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: MusicCollectionHeader(
              center: true,
              leading: MusicIconCover(
                text: initial,
                circle: true,
                size: 112,
                foreground: AppTheme.primarySoft,
                colors: const [Color(0xFF2B2118), AppTheme.surfaceHighest],
              ),
              title: artist.name,
              subtitle:
                  '${artist.tracks.length} 首歌曲 · ${artist.albums.length} 张专辑',
              tracks: artist.tracks,
            ),
          ),
          if (artist.albums.isNotEmpty) ...[
            const SliverToBoxAdapter(child: _SectionHeading('专辑')),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 186,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: artist.albums.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (context, index) =>
                      _ArtistAlbumCard(album: artist.albums[index]),
                ),
              ),
            ),
          ],
          const SliverToBoxAdapter(child: _SectionHeading('歌曲')),
          MusicTrackSliver(tracks: artist.tracks),
          SliverToBoxAdapter(
            child: SizedBox(height: musicBottomInset(context)),
          ),
        ],
      ),
    );
  }
}

class _ArtistAlbumCard extends StatelessWidget {
  final MusicAlbum album;

  const _ArtistAlbumCard({required this.album});

  @override
  Widget build(BuildContext context) {
    final coverTrack = album.coverTrack;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => context.push(
        '/music/album?key=${Uri.encodeQueryComponent(album.key)}',
      ),
      child: SizedBox(
        width: 138,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (coverTrack != null)
              MusicCover(track: coverTrack, size: 138, radius: 14, iconSize: 32)
            else
              const MusicIconCover(
                icon: Icons.album_rounded,
                size: 138,
                radius: 14,
              ),
            const SizedBox(height: 7),
            Text(
              album.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${album.tracks.length} 首',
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
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  final String text;

  const _SectionHeading(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: AppTheme.textPrimary,
        ),
      ),
    );
  }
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
