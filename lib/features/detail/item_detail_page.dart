import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../domain/models/media_item.dart';
import '../app_providers.dart';
import '../widgets/glass_surface.dart';

class ItemDetailPage extends ConsumerStatefulWidget {
  final String itemId;

  const ItemDetailPage({super.key, required this.itemId});

  @override
  ConsumerState<ItemDetailPage> createState() => _ItemDetailPageState();
}

class _ItemDetailPageState extends ConsumerState<ItemDetailPage> {
  String? _selectedSeasonId;

  void _playItem(MediaItem item, {bool fromBeginning = false}) {
    context.push(
      '/player/${item.id}',
      extra: {
        'item': item,
        'startTicks':
            (!fromBeginning && item.shouldResume) ? item.playbackPositionTicks : 0,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(itemDetailProvider(widget.itemId));

    return Scaffold(
      body: detailAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Scaffold(
          appBar: AppBar(),
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '加载详情失败：$error',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () =>
                      ref.invalidate(itemDetailProvider(widget.itemId)),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
        data: (item) => CustomScrollView(
          slivers: [
            SliverAppBar(
              expandedHeight: 400,
              pinned: true,
              backgroundColor: AppTheme.background,
              leading: Padding(
                padding: const EdgeInsets.all(8),
                child: GlassIconButton(
                  icon: Icons.arrow_back_rounded,
                  size: 38,
                  onPressed: () => context.pop(),
                ),
              ),
              flexibleSpace: FlexibleSpaceBar(
                background: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (item.backdropUrl != null || item.posterUrl != null)
                      CachedNetworkImage(
                        imageUrl: item.backdropUrl ?? item.posterUrl!,
                        fit: BoxFit.cover,
                        memCacheWidth: 1280,
                        alignment: const Alignment(0, -0.2),
                        errorWidget: (_, _, _) =>
                            Container(color: AppTheme.surfaceHigh),
                      )
                    else
                      Container(color: AppTheme.surfaceHigh),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x55090B10),
                            Color(0x22090B10),
                            Color(0xDC090B10),
                            AppTheme.background,
                          ],
                          stops: [0.0, 0.35, 0.78, 1.0],
                        ),
                      ),
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [
                            Color(0xAA090B10),
                            Colors.transparent,
                          ],
                          stops: [0.0, 0.65],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 24,
                      right: 24,
                      bottom: 24,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (item.posterUrl != null)
                            Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.16),
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.6),
                                    blurRadius: 24,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(13),
                                child: CachedNetworkImage(
                                  imageUrl: item.posterUrl!,
                                  width: 132,
                                  height: 198,
                                  fit: BoxFit.cover,
                                  memCacheWidth: 360,
                                ),
                              ),
                            ),
                          const SizedBox(width: 22),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  item.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 28,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.3,
                                    color: Colors.white,
                                    height: 1.15,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    if (item.productionYear != null)
                                      _MetaTag('${item.productionYear}'),
                                    if (item.communityRating != null &&
                                        item.communityRating! > 0)
                                      _MetaTag(
                                        '★ ${item.communityRating!.toStringAsFixed(1)}',
                                        color: AppTheme.accentGold,
                                      ),
                                    if (item.duration != null)
                                      _MetaTag(
                                        formatRuntimeMinutes(item.duration),
                                      ),
                                    _MetaTag(item.type.displayLabel),
                                  ],
                                ),
                                if (item.genres.isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    item.genres.take(4).join(' · '),
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                                if (item.type.isPlayable) ...[
                                  const SizedBox(height: 16),
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 10,
                                    children: [
                                      GlassPillButton(
                                        highlight: true,
                                        icon: Icons.play_arrow_rounded,
                                        label: item.shouldResume
                                            ? '继续播放 ${formatDuration(item.playbackPosition)}'
                                            : '立即播放',
                                        onPressed: () => _playItem(item),
                                      ),
                                      if (item.shouldResume)
                                        GlassPillButton(
                                          icon: Icons.replay_rounded,
                                          label: '从头播放',
                                          onPressed: () => _playItem(
                                            item,
                                            fromBeginning: true,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 48),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (item.overview != null &&
                        item.overview!.trim().isNotEmpty) ...[
                      const Text(
                        '剧情简介',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 820),
                        child: Text(
                          item.overview!.trim(),
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            height: 1.7,
                            fontSize: 14.5,
                          ),
                        ),
                      ),
                      const SizedBox(height: 28),
                    ],
                    if (item.type == MediaType.series)
                      _SeriesEpisodesSection(
                        seriesId: item.id,
                        selectedSeasonId: _selectedSeasonId,
                        onSelectSeason: (seasonId) {
                          setState(() => _selectedSeasonId = seasonId);
                        },
                        onPlayEpisode: _playItem,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetaTag extends StatelessWidget {
  final String text;
  final Color? color;

  const _MetaTag(this.text, {this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 0.7,
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: color ?? AppTheme.textPrimary,
        ),
      ),
    );
  }
}

class _SeriesEpisodesSection extends ConsumerWidget {
  final String seriesId;
  final String? selectedSeasonId;
  final ValueChanged<String> onSelectSeason;
  final ValueChanged<MediaItem> onPlayEpisode;

  const _SeriesEpisodesSection({
    required this.seriesId,
    required this.selectedSeasonId,
    required this.onSelectSeason,
    required this.onPlayEpisode,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seasonsAsync = ref.watch(seasonsProvider(seriesId));

    return seasonsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Text('加载季列表失败：$e'),
      data: (seasons) {
        final effectiveSeasonId = selectedSeasonId ??
            (seasons.isNotEmpty ? seasons.first.id : null);
        final episodesAsync = ref.watch(
          episodesProvider((seriesId: seriesId, seasonId: effectiveSeasonId)),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '选集',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            if (seasons.length > 1) ...[
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: seasons.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final season = seasons[index];
                    final selected = season.id == effectiveSeasonId;
                    return ChoiceChip(
                      label: Text(season.name),
                      selected: selected,
                      onSelected: (_) => onSelectSeason(season.id),
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
            ],
            episodesAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (e, _) => Text('加载分集失败：$e'),
              data: (episodes) {
                if (episodes.isEmpty) {
                  return const Text(
                    '暂无分集',
                    style: TextStyle(color: AppTheme.textSecondary),
                  );
                }
                return ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: episodes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final ep = episodes[index];
                    return _EpisodeTile(
                      episode: ep,
                      onTap: () => onPlayEpisode(ep),
                    );
                  },
                );
              },
            ),
          ],
        );
      },
    );
  }
}

class _EpisodeTile extends StatefulWidget {
  final MediaItem episode;
  final VoidCallback onTap;

  const _EpisodeTile({required this.episode, required this.onTap});

  @override
  State<_EpisodeTile> createState() => _EpisodeTileState();
}

class _EpisodeTileState extends State<_EpisodeTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ep = widget.episode;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _hovered ? AppTheme.surfaceHigh : AppTheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _hovered
                  ? AppTheme.primary.withValues(alpha: 0.65)
                  : AppTheme.border,
              width: 0.9,
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 156,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (ep.posterUrl != null || ep.backdropUrl != null)
                          CachedNetworkImage(
                            imageUrl: ep.posterUrl ?? ep.backdropUrl!,
                            fit: BoxFit.cover,
                            memCacheWidth: 360,
                          )
                        else
                          Container(
                            color: AppTheme.surfaceHigh,
                            child: const Icon(Icons.play_circle_outline),
                          ),
                        if (ep.played)
                          Positioned(
                            top: 6,
                            left: 6,
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: const BoxDecoration(
                                color: AppTheme.primary,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.check_rounded,
                                size: 12,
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
                              minHeight: 3.5,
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
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${ep.indexNumber != null ? '第 ${ep.indexNumber} 集 · ' : ''}${ep.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                        color: Colors.white,
                      ),
                    ),
                    if (ep.duration != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        formatRuntimeMinutes(ep.duration),
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                    if (ep.overview != null && ep.overview!.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        ep.overview!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          height: 1.45,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              CircleAvatar(
                radius: 18,
                backgroundColor: _hovered
                    ? AppTheme.primary
                    : AppTheme.surfaceHigh,
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: _hovered
                      ? const Color(0xFF1A0900)
                      : AppTheme.primarySoft,
                  size: 22,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
