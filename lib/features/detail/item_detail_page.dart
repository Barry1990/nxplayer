import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../domain/models/media_item.dart';
import '../app_providers.dart';
import '../widgets/glass_surface.dart';
import '../widgets/horizontal_carousel.dart';
import '../widgets/poster_card.dart';

class ItemDetailPage extends ConsumerStatefulWidget {
  final String itemId;

  const ItemDetailPage({super.key, required this.itemId});

  @override
  ConsumerState<ItemDetailPage> createState() => _ItemDetailPageState();
}

class _ItemDetailPageState extends ConsumerState<ItemDetailPage> {
  String? _selectedSeasonId;
  bool _overviewExpanded = false;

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
    final screenWidth = MediaQuery.of(context).size.width;
    final isWide = screenWidth >= 860;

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
        data: (item) {
          final directors = item.people
              .where((p) => p.isDirector)
              .map((p) => p.name)
              .toList();
          final techBadges = item.techInfo?.badges ?? const [];

          return CustomScrollView(
            slivers: [
              // 500px 全宽沉浸式头图
              SliverAppBar(
                expandedHeight: isWide ? 500 : 420,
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
                actions: [
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: GlassIconButton(
                      icon: Icons.refresh_rounded,
                      tooltip: '刷新详情',
                      size: 38,
                      onPressed: () {
                        ref.invalidate(itemDetailProvider(widget.itemId));
                        ref.invalidate(similarItemsProvider(widget.itemId));
                      },
                    ),
                  ),
                ],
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
                      // 顶部与底部多段影院渐变遮罩
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0x66090B10),
                              Color(0x20090B10),
                              Color(0xD6090B10),
                              AppTheme.background,
                            ],
                            stops: [0.0, 0.34, 0.76, 1.0],
                          ),
                        ),
                      ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            colors: [
                              Color(0xCC090B10),
                              Color(0x44090B10),
                              Colors.transparent,
                            ],
                            stops: [0.0, 0.5, 0.85],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 28,
                        right: 28,
                        bottom: 28,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (item.posterUrl != null && screenWidth >= 600) ...[
                              Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.18),
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.65),
                                      blurRadius: 28,
                                      offset: const Offset(0, 12),
                                    ),
                                  ],
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(15),
                                  child: CachedNetworkImage(
                                    imageUrl: item.posterUrl!,
                                    width: isWide ? 168 : 132,
                                    height: isWide ? 252 : 198,
                                    fit: BoxFit.cover,
                                    memCacheWidth: 400,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 28),
                            ],
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (item.logoUrl != null &&
                                      item.logoUrl!.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 10),
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxHeight: 84,
                                          maxWidth: 380,
                                        ),
                                        child: CachedNetworkImage(
                                          imageUrl: item.logoUrl!,
                                          fit: BoxFit.contain,
                                          alignment: Alignment.centerLeft,
                                          memCacheWidth: 640,
                                          errorWidget: (_, _, _) =>
                                              _DetailTitle(item.name),
                                        ),
                                      ),
                                    )
                                  else
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: _DetailTitle(item.name),
                                    ),
                                  if (item.tagline != null &&
                                      item.tagline!.isNotEmpty) ...[
                                    Text(
                                      '“${item.tagline!}”',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontStyle: FontStyle.italic,
                                        color:
                                            Colors.white.withValues(alpha: 0.72),
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                  ],
                                  // 评分、年份、分级、时长
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      if (item.communityRating != null &&
                                          item.communityRating! > 0)
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.star_rounded,
                                              size: 18,
                                              color: AppTheme.accentGold,
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              item.communityRating!
                                                  .toStringAsFixed(1),
                                              style: const TextStyle(
                                                fontSize: 14.5,
                                                fontWeight: FontWeight.w800,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ],
                                        ),
                                      if (item.productionYear != null)
                                        _MetaTag('${item.productionYear}'),
                                      if (item.officialRating != null &&
                                          item.officialRating!.isNotEmpty)
                                        _MetaTag(item.officialRating!),
                                      if (item.duration != null)
                                        _MetaTag(
                                          formatRuntimeMinutes(item.duration),
                                        ),
                                      _MetaTag(item.type.displayLabel),
                                    ],
                                  ),
                                  // Infuse 风格技术规格徽章栏
                                  if (techBadges.isNotEmpty) ...[
                                    const SizedBox(height: 12),
                                    Wrap(
                                      spacing: 7,
                                      runSpacing: 6,
                                      children: [
                                        for (final badge in techBadges)
                                          _SpecBadge(badge),
                                      ],
                                    ),
                                  ],
                                  if (item.type.isPlayable) ...[
                                    const SizedBox(height: 18),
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
                  padding: const EdgeInsets.fromLTRB(28, 16, 28, 56),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 宽屏双栏编辑式信息区
                      _EditorialInfoSection(
                        item: item,
                        directors: directors,
                        isWide: isWide,
                        overviewExpanded: _overviewExpanded,
                        onToggleOverview: () => setState(
                          () => _overviewExpanded = !_overviewExpanded,
                        ),
                      ),
                      // 演职员表
                      if (item.people.isNotEmpty) ...[
                        const SizedBox(height: 32),
                        const _DetailSectionHeader('演职人员'),
                        const SizedBox(height: 14),
                        HorizontalCarousel(
                          height: 148,
                          padding: EdgeInsets.zero,
                          itemCount: item.people.length,
                          itemSpacing: 18,
                          itemBuilder: (context, index) {
                            return _PersonCard(person: item.people[index]);
                          },
                        ),
                      ],
                      // 剧集选季与分集
                      if (item.type == MediaType.series) ...[
                        const SizedBox(height: 32),
                        _SeriesEpisodesSection(
                          seriesId: item.id,
                          selectedSeasonId: _selectedSeasonId,
                          onSelectSeason: (seasonId) {
                            setState(() => _selectedSeasonId = seasonId);
                          },
                          onPlayEpisode: _playItem,
                        ),
                      ],
                      // 相关推荐
                      const SizedBox(height: 36),
                      _SimilarItemsSection(itemId: item.id),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DetailTitle extends StatelessWidget {
  final String text;

  const _DetailTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 34,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.6,
        color: Colors.white,
        height: 1.12,
        shadows: [
          Shadow(
            color: Color(0xAA000000),
            blurRadius: 18,
            offset: Offset(0, 4),
          ),
        ],
      ),
    );
  }
}

class _DetailSectionHeader extends StatelessWidget {
  final String title;

  const _DetailSectionHeader(this.title);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 4,
          height: 18,
          margin: const EdgeInsets.only(right: 10),
          decoration: BoxDecoration(
            gradient: AppTheme.brandGradient,
            borderRadius: BorderRadius.circular(99),
          ),
        ),
        Text(
          title,
          style: const TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            color: AppTheme.textPrimary,
            letterSpacing: -0.2,
          ),
        ),
      ],
    );
  }
}

class _MetaTag extends StatelessWidget {
  final String text;

  const _MetaTag(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.16),
          width: 0.7,
        ),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: AppTheme.textPrimary,
        ),
      ),
    );
  }
}

class _SpecBadge extends StatelessWidget {
  final String label;

  const _SpecBadge(this.label);

  @override
  Widget build(BuildContext context) {
    final isPremium = label == '4K' ||
        label == 'Dolby Vision' ||
        label.startsWith('HDR') ||
        label == 'Atmos';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isPremium
            ? AppTheme.primary.withValues(alpha: 0.18)
            : Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isPremium
              ? AppTheme.primary.withValues(alpha: 0.7)
              : Colors.white.withValues(alpha: 0.25),
          width: 0.8,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: isPremium ? AppTheme.primarySoft : Colors.white,
        ),
      ),
    );
  }
}

class _EditorialInfoSection extends StatelessWidget {
  final MediaItem item;
  final List<String> directors;
  final bool isWide;
  final bool overviewExpanded;
  final VoidCallback onToggleOverview;

  const _EditorialInfoSection({
    required this.item,
    required this.directors,
    required this.isWide,
    required this.overviewExpanded,
    required this.onToggleOverview,
  });

  @override
  Widget build(BuildContext context) {
    final overviewText = item.overview?.trim() ?? '';
    final hasLongOverview = overviewText.length > 140;

    final synopsisWidget = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _DetailSectionHeader('剧情简介'),
        const SizedBox(height: 12),
        if (overviewText.isEmpty)
          const Text(
            '暂无简介',
            style: TextStyle(color: AppTheme.textSecondary, fontSize: 14),
          )
        else ...[
          Text(
            overviewText,
            maxLines: overviewExpanded ? null : 5,
            overflow:
                overviewExpanded ? TextOverflow.visible : TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFFD0D5E0),
              height: 1.75,
              fontSize: 14.5,
            ),
          ),
          if (hasLongOverview)
            TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: onToggleOverview,
              child: Text(overviewExpanded ? '收起' : '展开全部'),
            ),
        ],
      ],
    );

    final sizeBytes = item.techInfo?.sizeBytes ?? 0;
    final sizeLabel = sizeBytes >= 1024 * 1024 ? formatBytes(sizeBytes) : '';
    final bitrateLabel = formatBitrate(item.techInfo?.bitrate);

    final infoRows = <(String, String)>[
      if (directors.isNotEmpty) ('导演', directors.take(3).join(' / ')),
      if (item.genres.isNotEmpty) ('类型', item.genres.take(4).join(' · ')),
      if (item.studios.isNotEmpty) ('制片', item.studios.take(2).join(' · ')),
      if (item.productionYear != null) ('年份', '${item.productionYear}'),
      if (item.techInfo?.container != null) ('容器', item.techInfo!.container!),
      if (bitrateLabel.isNotEmpty) ('码率', bitrateLabel),
      if (sizeLabel.isNotEmpty) ('大小', sizeLabel),
    ];

    final metaCard = infoRows.isEmpty
        ? null
        : GlassSurface(
            borderRadius: BorderRadius.circular(18),
            blur: 14,
            color: const Color(0xAA12151E),
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '媒体信息',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < infoRows.length; i++) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 48,
                        child: Text(
                          infoRows[i].$1,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          infoRows[i].$2,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.textPrimary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (i < infoRows.length - 1) const SizedBox(height: 9),
                ],
              ],
            ),
          );

    if (isWide && metaCard != null) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 3, child: synopsisWidget),
          const SizedBox(width: 28),
          SizedBox(width: 300, child: metaCard),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        synopsisWidget,
        if (metaCard != null) ...[
          const SizedBox(height: 20),
          metaCard,
        ],
      ],
    );
  }
}

class _PersonCard extends StatelessWidget {
  final PersonInfo person;

  const _PersonCard({required this.person});

  @override
  Widget build(BuildContext context) {
    final initial = person.name.trim().isNotEmpty
        ? person.name.trim().characters.first
        : '?';

    return SizedBox(
      width: 92,
      child: Column(
        children: [
          Container(
            width: 78,
            height: 78,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTheme.surfaceHigh,
              border: Border.all(color: AppTheme.border, width: 1),
            ),
            child: ClipOval(
              child: person.imageUrl != null && person.imageUrl!.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: person.imageUrl!,
                      fit: BoxFit.cover,
                      memCacheWidth: 200,
                      errorWidget: (_, _, _) => Center(
                        child: Text(
                          initial,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    )
                  : Center(
                      child: Text(
                        initial,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            person.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
          if (person.role != null && person.role!.trim().isNotEmpty)
            Text(
              person.role!.trim(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11,
                color: AppTheme.textSecondary,
              ),
            )
          else if (person.isDirector)
            const Text(
              '导演',
              style: TextStyle(
                fontSize: 11,
                color: AppTheme.primarySoft,
              ),
            ),
        ],
      ),
    );
  }
}

class _SimilarItemsSection extends ConsumerWidget {
  final String itemId;

  const _SimilarItemsSection({required this.itemId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final similarAsync = ref.watch(similarItemsProvider(itemId));

    return similarAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (items) {
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _DetailSectionHeader('相关推荐'),
            const SizedBox(height: 14),
            HorizontalCarousel(
              height: 278,
              padding: EdgeInsets.zero,
              itemCount: items.length,
              itemSpacing: 16,
              itemBuilder: (context, index) {
                final item = items[index];
                return PosterCard(
                  width: 148,
                  item: item,
                  onTap: () => context.push('/item/${item.id}'),
                );
              },
            ),
          ],
        );
      },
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
            const _DetailSectionHeader('选集'),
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
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _hovered
                  ? AppTheme.primary.withValues(alpha: 0.72)
                  : AppTheme.border,
              width: 0.9,
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 168,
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
              const SizedBox(width: 18),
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
                        fontSize: 15,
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
                          height: 1.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              CircleAvatar(
                radius: 20,
                backgroundColor:
                    _hovered ? AppTheme.primary : AppTheme.surfaceHigh,
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: _hovered
                      ? const Color(0xFF1A0900)
                      : AppTheme.primarySoft,
                  size: 24,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
