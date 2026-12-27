import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../domain/models/media_item.dart';
import '../app_providers.dart';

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
              expandedHeight: 320,
              pinned: true,
              backgroundColor: AppTheme.background,
              flexibleSpace: FlexibleSpaceBar(
                background: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (item.backdropUrl != null || item.posterUrl != null)
                      CachedNetworkImage(
                        imageUrl: item.backdropUrl ?? item.posterUrl!,
                        fit: BoxFit.cover,
                        memCacheWidth: 1280,
                        errorWidget: (_, _, _) =>
                            Container(color: AppTheme.surfaceHigh),
                      )
                    else
                      Container(color: AppTheme.surfaceHigh),
                    Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.35),
                            AppTheme.background.withValues(alpha: 0.85),
                            AppTheme.background,
                          ],
                          stops: const [0.0, 0.72, 1.0],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 20,
                      right: 20,
                      bottom: 20,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (item.posterUrl != null)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: CachedNetworkImage(
                                imageUrl: item.posterUrl!,
                                width: 110,
                                height: 165,
                                fit: BoxFit.cover,
                                memCacheWidth: 320,
                              ),
                            ),
                          const SizedBox(width: 18),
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
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 6,
                                  children: [
                                    if (item.productionYear != null)
                                      _MetaTag('${item.productionYear}'),
                                    if (item.communityRating != null &&
                                        item.communityRating! > 0)
                                      _MetaTag(
                                        '★ ${item.communityRating!.toStringAsFixed(1)}',
                                        color: const Color(0xFFFBBF24),
                                      ),
                                    if (item.duration != null)
                                      _MetaTag(
                                        formatRuntimeMinutes(item.duration),
                                      ),
                                    _MetaTag(item.type.displayLabel),
                                  ],
                                ),
                                if (item.genres.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    item.genres.take(4).join(' / '),
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                      fontSize: 12,
                                    ),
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
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (item.type.isPlayable) ...[
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        children: [
                          FilledButton.icon(
                            onPressed: () => _playItem(item),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(
                              item.shouldResume
                                  ? '继续播放 ${formatDuration(item.playbackPosition)}'
                                  : '立即播放',
                            ),
                          ),
                          if (item.shouldResume)
                            OutlinedButton.icon(
                              onPressed: () =>
                                  _playItem(item, fromBeginning: true),
                              icon: const Icon(Icons.replay_rounded),
                              label: const Text('从头播放'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 20),
                    ],
                    if (item.overview != null && item.overview!.trim().isNotEmpty) ...[
                      const Text(
                        '简介',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        item.overview!.trim(),
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          height: 1.6,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 24),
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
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
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            if (seasons.length > 1) ...[
              SizedBox(
                height: 38,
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
              const SizedBox(height: 14),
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
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final ep = episodes[index];
                    return Card(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => onPlayEpisode(ep),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 136,
                                child: AspectRatio(
                                  aspectRatio: 16 / 9,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        if (ep.posterUrl != null ||
                                            ep.backdropUrl != null)
                                          CachedNetworkImage(
                                            imageUrl:
                                                ep.posterUrl ?? ep.backdropUrl!,
                                            fit: BoxFit.cover,
                                            memCacheWidth: 320,
                                          )
                                        else
                                          Container(
                                            color: AppTheme.surfaceHigh,
                                            child: const Icon(
                                              Icons.play_circle_outline,
                                            ),
                                          ),
                                        if (ep.progressFraction > 0 &&
                                            !ep.played)
                                          Positioned(
                                            left: 0,
                                            right: 0,
                                            bottom: 0,
                                            child: LinearProgressIndicator(
                                              value: ep.progressFraction,
                                              minHeight: 3,
                                              backgroundColor: Colors.black54,
                                              valueColor:
                                                  const AlwaysStoppedAnimation(
                                                AppTheme.primary,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${ep.indexNumber != null ? '${ep.indexNumber}. ' : ''}${ep.name}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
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
                                    if (ep.overview != null &&
                                        ep.overview!.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        ep.overview!,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Icon(
                                Icons.play_arrow_rounded,
                                color: AppTheme.primary,
                              ),
                            ],
                          ),
                        ),
                      ),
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
