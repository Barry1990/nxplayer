import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../domain/models/media_item.dart';
import '../app_providers.dart';
import '../widgets/ambient_backdrop.dart';
import '../widgets/glass_surface.dart';
import '../widgets/horizontal_carousel.dart';
import '../widgets/poster_card.dart';
import '../widgets/skeleton.dart';

class ItemDetailPage extends ConsumerStatefulWidget {
  final String itemId;

  const ItemDetailPage({super.key, required this.itemId});

  @override
  ConsumerState<ItemDetailPage> createState() => _ItemDetailPageState();
}

class _ItemDetailPageState extends ConsumerState<ItemDetailPage> {
  String? _selectedSeasonId;
  bool _overviewExpanded = false;

  final ScrollController _scrollController = ScrollController();
  bool _collapsed = false;
  double _collapseOffset = 320;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final collapsed = _scrollController.offset > _collapseOffset;
    if (collapsed != _collapsed) {
      setState(() => _collapsed = collapsed);
    }
  }

  void _playItem(MediaItem item, {bool fromBeginning = false}) {
    context.push(
      '/player/${item.id}',
      extra: {
        'item': item,
        'startTicks': (!fromBeginning && item.shouldResume)
            ? item.playbackPositionTicks
            : 0,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(itemDetailProvider(widget.itemId));
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = screenWidth < 720;
    final isWide = screenWidth >= 860;
    final expandedHeight = isMobile ? 452.0 : (isWide ? 500.0 : 440.0);
    _collapseOffset = expandedHeight - kToolbarHeight - 30;

    return Scaffold(
      body: detailAsync.when(
        loading: () => const _DetailSkeleton(),
        error: (error, _) => Scaffold(
          appBar: AppBar(),
          body: EmptyStateView(
            icon: Icons.cloud_off_rounded,
            title: '加载详情失败',
            message: '$error',
            actionLabel: '重试',
            onAction: () => ref.invalidate(itemDetailProvider(widget.itemId)),
          ),
        ),
        data: (item) {
          final directors = item.people
              .where((p) => p.isDirector)
              .map((p) => p.name)
              .toList();
          final techBadges = item.techInfo?.badges ?? const [];

          return Stack(
            children: [
              Positioned.fill(
                child: AmbientBackdrop(
                  imageUrl: item.backdropUrl ?? item.posterUrl,
                ),
              ),
              CustomScrollView(
                controller: _scrollController,
                slivers: [
                  // 全宽沉浸式头图
                  SliverAppBar(
                    expandedHeight: expandedHeight,
                    pinned: true,
                    backgroundColor: const Color(0xCC0D1320),
                    surfaceTintColor: Colors.transparent,
                titleSpacing: 0,
                title: AnimatedOpacity(
                  opacity: _collapsed ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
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
                        ShaderMask(
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (bounds) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.white,
                              Colors.white,
                              Colors.transparent,
                            ],
                            stops: [0.0, 0.56, 1.0],
                          ).createShader(bounds),
                          child: CachedNetworkImage(
                            imageUrl: item.backdropUrl ?? item.posterUrl!,
                            fit: BoxFit.cover,
                            memCacheWidth: 1280,
                            alignment: isMobile
                                ? const Alignment(0, -0.35)
                                : const Alignment(0, -0.2),
                            fadeInDuration: const Duration(milliseconds: 240),
                            placeholder: (_, _) =>
                                Container(color: AppTheme.surfaceHigh),
                            errorWidget: (_, _, _) {
                              final fallback = item.posterUrl;
                              if (item.backdropUrl != null &&
                                  fallback != null &&
                                  fallback.isNotEmpty &&
                                  fallback != item.backdropUrl) {
                                return CachedNetworkImage(
                                  imageUrl: fallback,
                                  fit: BoxFit.cover,
                                  memCacheWidth: 1000,
                                  alignment: const Alignment(0, -0.3),
                                  fadeInDuration: const Duration(
                                    milliseconds: 220,
                                  ),
                                  errorWidget: (_, _, _) =>
                                      Container(color: AppTheme.surfaceHigh),
                                );
                              }
                              return Container(color: AppTheme.surfaceHigh);
                            },
                          ),
                        )
                      else
                        Container(color: AppTheme.surfaceHigh),
                      if (isMobile)
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0x990A0F1A),
                                Color(0x220A0F1A),
                                Color(0x550A0F1A),
                                Color(0xA60A0F1A),
                                Colors.transparent,
                              ],
                              stops: [0.0, 0.18, 0.46, 0.82, 1.0],
                            ),
                          ),
                        )
                      else ...[
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0x660A0F1A),
                                Color(0x180A0F1A),
                                Color(0x880A0F1A),
                                Colors.transparent,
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
                                Color(0xCC07090E),
                                Color(0x4407090E),
                                Colors.transparent,
                              ],
                              stops: [0.0, 0.5, 0.85],
                            ),
                          ),
                        ),
                      ],
                      Positioned(
                        left: isMobile ? 20 : 28,
                        right: isMobile ? 20 : 28,
                        bottom: isMobile ? 20 : 28,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (item.posterUrl != null &&
                                screenWidth >= 600) ...[
                              Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.18),
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.65,
                                      ),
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
                                      padding: EdgeInsets.only(
                                        bottom: isMobile ? 8 : 10,
                                      ),
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxHeight: isMobile ? 56 : 84,
                                          maxWidth: isMobile ? 230 : 380,
                                        ),
                                        child: CachedNetworkImage(
                                          imageUrl: item.logoUrl!,
                                          fit: BoxFit.contain,
                                          alignment: Alignment.centerLeft,
                                          memCacheWidth: 640,
                                          errorWidget: (_, _, _) =>
                                              _DetailTitle(
                                                item.name,
                                                isMobile: isMobile,
                                              ),
                                        ),
                                      ),
                                    )
                                  else
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: _DetailTitle(
                                        item.name,
                                        isMobile: isMobile,
                                      ),
                                    ),
                                  if (item.tagline != null &&
                                      item.tagline!.isNotEmpty) ...[
                                    Text(
                                      '“${item.tagline!}”',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: isMobile ? 12.5 : 13.5,
                                        fontStyle: FontStyle.italic,
                                        color: Colors.white.withValues(
                                          alpha: 0.7,
                                        ),
                                      ),
                                    ),
                                    SizedBox(height: isMobile ? 7 : 10),
                                  ],
                                  // 评分、年份、分级、时长：移动端采用轻量文字行
                                  Wrap(
                                    spacing: isMobile ? 7 : 10,
                                    runSpacing: 5,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (item.communityRating != null &&
                                          item.communityRating! > 0)
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.star_rounded,
                                              size: 17,
                                              color: AppTheme.accentGold,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              item.communityRating!
                                                  .toStringAsFixed(1),
                                              style: const TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w800,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ],
                                        ),
                                      if (item.productionYear != null)
                                        _DetailMeta(
                                          item.productionYear.toString(),
                                          isFirst:
                                              !(item.communityRating != null &&
                                                  item.communityRating! > 0),
                                        ),
                                      if (item.officialRating != null &&
                                          item.officialRating!.isNotEmpty)
                                        _DetailMeta(
                                          item.officialRating!,
                                          isFirst:
                                              item.communityRating == null &&
                                              item.productionYear == null,
                                        ),
                                      if (item.duration != null)
                                        _DetailMeta(
                                          formatRuntimeMinutes(item.duration),
                                          isFirst:
                                              item.communityRating == null &&
                                              item.productionYear == null &&
                                              (item.officialRating == null ||
                                                  item.officialRating!.isEmpty),
                                        ),
                                      _DetailMeta(
                                        item.type.displayLabel,
                                        isFirst:
                                            item.communityRating == null &&
                                            item.productionYear == null &&
                                            (item.officialRating == null ||
                                                item.officialRating!.isEmpty) &&
                                            item.duration == null,
                                      ),
                                    ],
                                  ),
                                  // Infuse 风格技术规格徽章栏
                                  if (techBadges.isNotEmpty) ...[
                                    SizedBox(height: isMobile ? 8 : 12),
                                    Wrap(
                                      spacing: isMobile ? 6 : 7,
                                      runSpacing: 6,
                                      children: [
                                        for (final badge in techBadges)
                                          _SpecBadge(badge, compact: isMobile),
                                      ],
                                    ),
                                  ],
                                  if (item.type.isPlayable) ...[
                                    SizedBox(height: isMobile ? 14 : 18),
                                    if (isMobile)
                                      Row(
                                        children: [
                                          Expanded(
                                            child: GlassPillButton(
                                              expand: true,
                                              highlight: true,
                                              icon: Icons.play_arrow_rounded,
                                              label: item.shouldResume
                                                  ? '继续播放 ${formatDuration(item.playbackPosition)}'
                                                  : '立即播放',
                                              onPressed: () => _playItem(item),
                                            ),
                                          ),
                                          if (item.shouldResume) ...[
                                            const SizedBox(width: 10),
                                            GlassIconButton(
                                              icon: Icons.replay_rounded,
                                              tooltip: '从头播放',
                                              size: 46,
                                              onPressed: () => _playItem(
                                                item,
                                                fromBeginning: true,
                                              ),
                                            ),
                                          ],
                                        ],
                                      )
                                    else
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
                  padding: EdgeInsets.fromLTRB(
                    isMobile ? 20 : 28,
                    isMobile ? 12 : 16,
                    isMobile ? 20 : 28,
                    isMobile ? 48 : 56,
                  ),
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
                        SizedBox(height: isMobile ? 26 : 32),
                        const _DetailSectionHeader('演职人员'),
                        SizedBox(height: isMobile ? 12 : 14),
                        HorizontalCarousel(
                          height: isMobile ? 128 : 148,
                          padding: EdgeInsets.zero,
                          itemCount: item.people.length,
                          itemSpacing: isMobile ? 14 : 18,
                          itemBuilder: (context, index) {
                            return _PersonCard(
                              person: item.people[index],
                              compact: isMobile,
                            );
                          },
                        ),
                      ],
                      // 剧集选季与分集
                      if (item.type == MediaType.series) ...[
                        SizedBox(height: isMobile ? 26 : 32),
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
                      SizedBox(height: isMobile ? 30 : 36),
                      _SimilarItemsSection(itemId: item.id),
                    ],
                  ),
                ),
              ),
            ],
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
  final bool isMobile;

  const _DetailTitle(this.text, {this.isMobile = false});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: isMobile ? 27 : 34,
        fontWeight: FontWeight.w800,
        letterSpacing: isMobile ? -0.4 : -0.6,
        color: Colors.white,
        height: 1.14,
        shadows: const [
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
    return Text(
      title,
      style: const TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w800,
        color: AppTheme.textPrimary,
        letterSpacing: -0.3,
      ),
    );
  }
}

/// 详情页头部的轻量文字元信息（年份 / 分级 / 时长 / 类型）
class _DetailMeta extends StatelessWidget {
  final String text;
  final bool isFirst;

  const _DetailMeta(this.text, {this.isFirst = false});

  @override
  Widget build(BuildContext context) {
    return Text(
      isFirst ? text : '•  $text',
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: Colors.white.withValues(alpha: 0.84),
        letterSpacing: 0.1,
      ),
    );
  }
}

class _SpecBadge extends StatelessWidget {
  final String label;
  final bool compact;

  const _SpecBadge(this.label, {this.compact = false});

  @override
  Widget build(BuildContext context) {
    final isPremium =
        label == '4K' ||
        label == 'Dolby Vision' ||
        label.startsWith('HDR') ||
        label == 'Atmos';
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6.5 : 8,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: isPremium
            ? AppTheme.primary.withValues(alpha: 0.18)
            : Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(compact ? 5 : 6),
        border: Border.all(
          color: isPremium
              ? AppTheme.primary.withValues(alpha: 0.7)
              : Colors.white.withValues(alpha: 0.22),
          width: 0.8,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: compact ? 9.5 : 11,
          fontWeight: FontWeight.w700,
          letterSpacing: compact ? 0.2 : 0.3,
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
            overflow: overviewExpanded
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFFC9CFDC),
              height: 1.7,
              fontSize: 14,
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
        if (metaCard != null) ...[const SizedBox(height: 20), metaCard],
      ],
    );
  }
}

class _PersonCard extends StatelessWidget {
  final PersonInfo person;
  final bool compact;

  const _PersonCard({required this.person, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final initial = person.name.trim().isNotEmpty
        ? person.name.trim().characters.first
        : '?';
    final avatarSize = compact ? 66.0 : 78.0;

    return SizedBox(
      width: compact ? 88 : 96,
      child: Column(
        children: [
          Container(
            width: avatarSize,
            height: avatarSize,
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
                          style: TextStyle(
                            fontSize: compact ? 20 : 24,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    )
                  : Center(
                      child: Text(
                        initial,
                        style: TextStyle(
                          fontSize: compact ? 20 : 24,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
            ),
          ),
          SizedBox(height: compact ? 7 : 8),
          Text(
            person.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: compact ? 12 : 12.5,
              height: 1.2,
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
              style: TextStyle(
                fontSize: compact ? 10.5 : 11,
                color: AppTheme.textSecondary,
              ),
            )
          else if (person.isDirector)
            Text(
              '导演',
              style: TextStyle(
                fontSize: compact ? 10.5 : 11,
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
    final isMobile = MediaQuery.sizeOf(context).width < 720;
    final posterWidth = isMobile ? 116.0 : 148.0;

    return similarAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (items) {
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _DetailSectionHeader('相关推荐'),
            SizedBox(height: isMobile ? 12 : 14),
            HorizontalCarousel(
              height: posterWidth * 1.5 + 52,
              padding: EdgeInsets.zero,
              itemCount: items.length,
              itemSpacing: isMobile ? 12 : 16,
              itemBuilder: (context, index) {
                final item = items[index];
                return PosterCard(
                  width: posterWidth,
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
      loading: () => const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _DetailSectionHeader('选集'),
          SizedBox(height: 12),
          _EpisodeListSkeleton(),
        ],
      ),
      error: (e, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _DetailSectionHeader('选集'),
          const SizedBox(height: 12),
          Text(
            '加载季列表失败：$e',
            style: const TextStyle(color: AppTheme.textSecondary),
          ),
        ],
      ),
      data: (seasons) {
        final effectiveSeasonId =
            selectedSeasonId ?? (seasons.isNotEmpty ? seasons.first.id : null);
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
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: seasons.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final season = seasons[index];
                    return _SeasonPill(
                      label: season.name,
                      selected: season.id == effectiveSeasonId,
                      onTap: () => onSelectSeason(season.id),
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),
            ],
            episodesAsync.when(
              loading: () => const _EpisodeListSkeleton(),
              error: (e, _) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '加载分集失败：$e',
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
              ),
              data: (episodes) {
                if (episodes.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      '暂无分集',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  );
                }
                return ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: episodes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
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

class _SeasonPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SeasonPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.primary.withValues(alpha: 0.16)
              : AppTheme.surfaceHigh.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? AppTheme.primary.withValues(alpha: 0.75)
                : AppTheme.border,
            width: selected ? 1 : 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            color: selected ? AppTheme.primarySoft : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _EpisodeListSkeleton extends StatelessWidget {
  const _EpisodeListSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < 3; i++) ...[
          const ShimmerBox(
            height: 82,
            borderRadius: BorderRadius.all(Radius.circular(14)),
          ),
          if (i < 2) const SizedBox(height: 10),
        ],
      ],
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
    final isCompact = MediaQuery.sizeOf(context).width < 520;
    final thumbWidth = isCompact ? 112.0 : 168.0;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.all(isCompact ? 8 : 12),
          decoration: BoxDecoration(
            color: _hovered ? AppTheme.surfaceHigh : AppTheme.surface,
            borderRadius: BorderRadius.circular(isCompact ? 14 : 16),
            border: Border.all(
              color: _hovered
                  ? AppTheme.primary.withValues(alpha: 0.72)
                  : AppTheme.border,
              width: 0.9,
            ),
          ),
          child: Row(
            crossAxisAlignment: isCompact
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: thumbWidth,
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
                            errorWidget: (_, _, _) => Container(
                              color: AppTheme.surfaceHigh,
                              child: const Icon(
                                Icons.play_circle_outline,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          )
                        else
                          Container(
                            color: AppTheme.surfaceHigh,
                            child: const Icon(
                              Icons.play_circle_outline,
                              color: AppTheme.textSecondary,
                            ),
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
              SizedBox(width: isCompact ? 12 : 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isCompact
                          ? ep.name
                          : '${ep.indexNumber != null ? '第 ${ep.indexNumber} 集 · ' : ''}${ep.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: isCompact ? 13.5 : 15,
                        color: Colors.white,
                      ),
                    ),
                    if (isCompact) ...[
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
                          fontSize: 11.5,
                          color: AppTheme.textTertiary,
                        ),
                      ),
                    ] else if (ep.duration != null) ...[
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
                      SizedBox(height: isCompact ? 4 : 6),
                      Text(
                        ep.overview!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: isCompact ? 11.5 : 12.5,
                          height: 1.45,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (!isCompact) ...[
                const SizedBox(width: 12),
                CircleAvatar(
                  radius: 20,
                  backgroundColor: _hovered
                      ? AppTheme.primary
                      : AppTheme.surfaceHigh,
                  child: Icon(
                    Icons.play_arrow_rounded,
                    color: _hovered
                        ? const Color(0xFF1A0900)
                        : AppTheme.primarySoft,
                    size: 24,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailSkeleton extends StatelessWidget {
  const _DetailSkeleton();

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.sizeOf(context).width < 720;
    final hPad = isMobile ? 20.0 : 28.0;
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      children: [
        ShimmerBox(
          height: isMobile ? 452 : 460,
          borderRadius: BorderRadius.zero,
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(hPad, 20, hPad, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ShimmerBox(width: 96, height: 17),
              const SizedBox(height: 14),
              const ShimmerBox(height: 12),
              const SizedBox(height: 8),
              const ShimmerBox(height: 12),
              const SizedBox(height: 8),
              const ShimmerBox(width: 200, height: 12),
              const SizedBox(height: 26),
              const ShimmerBox(width: 80, height: 15),
              const SizedBox(height: 14),
              Row(
                children: [
                  for (var i = 0; i < 4; i++) ...[
                    const ShimmerBox(
                      width: 66,
                      height: 66,
                      borderRadius: BorderRadius.all(Radius.circular(99)),
                    ),
                    if (i < 3) const SizedBox(width: 14),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
