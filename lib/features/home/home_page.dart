import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../domain/models/media_item.dart';
import '../../domain/models/server_config.dart';
import '../app_providers.dart';
import '../widgets/glass_surface.dart';
import '../widgets/horizontal_carousel.dart';
import '../widgets/poster_card.dart';
import '../widgets/skeleton.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  List<MediaItem> _pickHeroItems(HomeFeedData feed) {
    final seen = <String>{};
    final result = <MediaItem>[];

    void tryAdd(MediaItem item) {
      if (result.length >= 6) return;
      if (seen.contains(item.id)) return;
      if ((item.backdropUrl == null || item.backdropUrl!.isEmpty) &&
          (item.posterUrl == null || item.posterUrl!.isEmpty)) {
        return;
      }
      seen.add(item.id);
      result.add(item);
    }

    for (final item in feed.resumeItems) {
      tryAdd(item);
    }
    for (final items in feed.latestByLibrary.values) {
      for (final item in items) {
        if (item.backdropUrl != null && item.backdropUrl!.isNotEmpty) {
          tryAdd(item);
        }
      }
    }
    if (result.isEmpty) {
      for (final items in feed.latestByLibrary.values) {
        for (final item in items) {
          tryAdd(item);
        }
      }
    }
    return result;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeServer = ref.watch(activeServerProvider);
    final feedAsync = ref.watch(homeFeedProvider);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = screenWidth < 720;

    return Scaffold(
      body: activeServer == null
          ? _EmptyServerState(onAddTap: () => context.go('/servers'))
          : feedAsync.when(
              loading: () => const HomeSkeleton(),
              error: (error, _) => SafeArea(
                child: EmptyStateView(
                  icon: Icons.cloud_off_rounded,
                  title: '无法加载媒体库',
                  message: '$error',
                  actionLabel: '重试',
                  onAction: () => ref.invalidate(homeFeedProvider),
                ),
              ),
              data: (feed) {
                if (feed == null) {
                  return _EmptyServerState(
                    onAddTap: () => context.go('/servers'),
                  );
                }

                final heroItems = _pickHeroItems(feed);
                final hPad = isMobile ? 20.0 : 24.0;
                final posterWidth = isMobile ? 122.0 : 152.0;
                final posterHeight = posterWidth * 1.5 + 50;
                final resumeWidth = isMobile
                    ? (screenWidth * 0.72).clamp(232.0, 300.0)
                    : 308.0;
                final resumeHeight = resumeWidth * 9 / 16 + 56;

                return Stack(
                  children: [
                    RefreshIndicator(
                      color: AppTheme.primary,
                      backgroundColor: AppTheme.surfaceHigh,
                      edgeOffset: 48,
                      onRefresh: () async {
                        ref.invalidate(homeFeedProvider);
                        await ref.read(homeFeedProvider.future);
                      },
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: ClampingScrollPhysics(),
                        ),
                        padding: const EdgeInsets.only(bottom: 116),
                        children: [
                          if (heroItems.isNotEmpty)
                            _HeroBanner(
                              items: heroItems,
                              activeServer: activeServer,
                              isMobile: isMobile,
                              onRefresh: () => ref.invalidate(homeFeedProvider),
                            )
                          else
                            SafeArea(
                              bottom: false,
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 0),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        activeServer.name,
                                        style: const TextStyle(
                                          fontSize: 28,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -0.5,
                                          color: AppTheme.textPrimary,
                                        ),
                                      ),
                                    ),
                                    GlassIconButton(
                                      icon: Icons.refresh_rounded,
                                      tooltip: '刷新',
                                      size: 38,
                                      onPressed: () =>
                                          ref.invalidate(homeFeedProvider),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          if (feed.resumeItems.isNotEmpty) ...[
                            SizedBox(height: isMobile ? 14 : 20),
                            _SectionHeader(
                              title: '接下来观看',
                              subtitle: isMobile ? null : '从上次中断的位置无缝继续',
                              horizontalPadding: hPad,
                            ),
                            const SizedBox(height: 12),
                            HorizontalCarousel(
                              height: resumeHeight,
                              padding: EdgeInsets.symmetric(horizontal: hPad),
                              itemCount: feed.resumeItems.length,
                              itemSpacing: isMobile ? 12 : 16,
                              itemBuilder: (context, index) {
                                final item = feed.resumeItems[index];
                                return ResumeCard(
                                  width: resumeWidth,
                                  item: item,
                                  onTap: () => context.push(
                                    '/player/${item.id}',
                                    extra: {
                                      'item': item,
                                      'startTicks': item.shouldResume
                                          ? item.playbackPositionTicks
                                          : 0,
                                    },
                                  ),
                                );
                              },
                            ),
                          ],
                          if (feed.libraries.isNotEmpty) ...[
                            SizedBox(height: isMobile ? 22 : 28),
                            _SectionHeader(
                              title: '媒体库',
                              horizontalPadding: hPad,
                            ),
                            const SizedBox(height: 12),
                            HorizontalCarousel(
                              height: isMobile ? 108 : 126,
                              padding: EdgeInsets.symmetric(horizontal: hPad),
                              itemCount: feed.libraries.length,
                              itemSpacing: isMobile ? 12 : 16,
                              scrollStep: 400,
                              itemBuilder: (context, index) {
                                final lib = feed.libraries[index];
                                return _LibraryBannerCard(
                                  library: lib,
                                  index: index,
                                  width: isMobile ? 196 : 224,
                                  onTap: () {
                                    final encoded = Uri.encodeQueryComponent(
                                      lib.name,
                                    );
                                    context.push(
                                      '/library/${lib.id}?name=$encoded',
                                    );
                                  },
                                );
                              },
                            ),
                          ],
                          for (final lib in feed.libraries)
                            if ((feed.latestByLibrary[lib.id] ?? const [])
                                .isNotEmpty) ...[
                              SizedBox(height: isMobile ? 24 : 28),
                              _SectionHeader(
                                title: lib.name,
                                subtitle: isMobile ? null : '最近添加',
                                actionLabel: '查看全部',
                                horizontalPadding: hPad,
                                onAction: () {
                                  final encoded = Uri.encodeQueryComponent(
                                    lib.name,
                                  );
                                  context.push(
                                    '/library/${lib.id}?name=$encoded',
                                  );
                                },
                              ),
                              const SizedBox(height: 12),
                              HorizontalCarousel(
                                height: posterHeight,
                                padding: EdgeInsets.symmetric(horizontal: hPad),
                                itemCount: feed.latestByLibrary[lib.id]!.length,
                                itemSpacing: isMobile ? 12 : 16,
                                itemBuilder: (context, index) {
                                  final item =
                                      feed.latestByLibrary[lib.id]![index];
                                  return PosterCard(
                                    width: posterWidth,
                                    item: item,
                                    onTap: () =>
                                        context.push('/item/${item.id}'),
                                  );
                                },
                              ),
                            ],
                          if (feed.libraries.isEmpty &&
                              feed.resumeItems.isEmpty)
                            const Padding(
                              padding: EdgeInsets.only(top: 80),
                              child: EmptyStateView(
                                icon: Icons.video_library_outlined,
                                title: '暂无可浏览的媒体',
                                message: '请检查服务器媒体库权限，或下拉刷新重试',
                              ),
                            ),
                        ],
                      ),
                    ),
                    // 顶部状态栏护目渐隐：内容滚动到状态栏下方时保持图标可读
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: IgnorePointer(
                        child: Container(
                          height: MediaQuery.paddingOf(context).top + 30,
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0xB307090E),
                                Color(0x4D07090E),
                                Color(0x0007090E),
                              ],
                              stops: [0.0, 0.55, 1.0],
                            ),
                          ),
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

class _HeroBanner extends StatefulWidget {
  final List<MediaItem> items;
  final ServerConfig activeServer;
  final bool isMobile;
  final VoidCallback onRefresh;

  const _HeroBanner({
    required this.items,
    required this.activeServer,
    required this.isMobile,
    required this.onRefresh,
  });

  @override
  State<_HeroBanner> createState() => _HeroBannerState();
}

class _HeroBannerState extends State<_HeroBanner> {
  final PageController _pageController = PageController();
  int _currentIndex = 0;
  Timer? _autoPlayTimer;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _startAutoPlay();
  }

  @override
  void didUpdateWidget(covariant _HeroBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items.length != widget.items.length) {
      _currentIndex = 0;
      _startAutoPlay();
    }
  }

  void _startAutoPlay() {
    _autoPlayTimer?.cancel();
    if (widget.items.length <= 1) return;
    _autoPlayTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (!mounted || _hovered || !_pageController.hasClients) return;
      final next = (_currentIndex + 1) % widget.items.length;
      _pageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 620),
        curve: Curves.easeInOutCubic,
      );
    });
  }

  void _jumpTo(int index) {
    if (!_pageController.hasClients) return;
    final wrapped = (index + widget.items.length) % widget.items.length;
    _pageController.animateToPage(
      wrapped,
      duration: const Duration(milliseconds: 460),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _autoPlayTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = widget.isMobile;
    final heroHeight = isMobile
        ? (screenWidth * 1.22).clamp(436.0, 528.0)
        : (screenWidth >= 960 ? 500.0 : 380.0);
    final hPad = isMobile ? 16.0 : 24.0;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: SizedBox(
        height: heroHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: _pageController,
              itemCount: widget.items.length,
              onPageChanged: (idx) {
                setState(() => _currentIndex = idx);
                _startAutoPlay();
              },
              itemBuilder: (context, index) {
                return _HeroSlide(
                  item: widget.items[index],
                  isActive: index == _currentIndex,
                  isMobile: isMobile,
                );
              },
            ),
            // 顶部悬浮操作条
            Positioned(
              top: isMobile ? 8 : 14,
              left: hPad,
              right: hPad,
              child: SafeArea(
                bottom: false,
                child: Row(
                  children: [
                    Flexible(
                      child: GlassSurface(
                        borderRadius: BorderRadius.circular(999),
                        blur: 16,
                        color: const Color(0x590A0C12),
                        borderColor: Colors.white.withValues(alpha: 0.1),
                        padding: EdgeInsets.symmetric(
                          horizontal: isMobile ? 10 : 12,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6.5,
                              height: 6.5,
                              decoration: const BoxDecoration(
                                color: AppTheme.success,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                widget.activeServer.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: isMobile ? 12 : 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GlassIconButton(
                      icon: Icons.search_rounded,
                      tooltip: '搜索媒体库',
                      size: isMobile ? 36 : 38,
                      onPressed: () => context.go('/search'),
                    ),
                    const SizedBox(width: 8),
                    GlassIconButton(
                      icon: Icons.refresh_rounded,
                      tooltip: '刷新首页',
                      size: isMobile ? 36 : 38,
                      onPressed: widget.onRefresh,
                    ),
                  ],
                ),
              ),
            ),
            // 桌面端左右切换箭头
            if (widget.items.length > 1 && _hovered && !isMobile) ...[
              Positioned(
                left: 16,
                top: 0,
                bottom: 0,
                child: Center(
                  child: GlassIconButton(
                    icon: Icons.chevron_left_rounded,
                    size: 44,
                    onPressed: () => _jumpTo(_currentIndex - 1),
                  ),
                ),
              ),
              Positioned(
                right: 16,
                top: 0,
                bottom: 0,
                child: Center(
                  child: GlassIconButton(
                    icon: Icons.chevron_right_rounded,
                    size: 44,
                    onPressed: () => _jumpTo(_currentIndex + 1),
                  ),
                ),
              ),
            ],
            // 底部居中的分段指示器（放在按钮下方，避免遮挡操作）
            if (widget.items.length > 1)
              Positioned(
                left: 0,
                right: 0,
                bottom: isMobile ? 8 : 14,
                child: Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < widget.items.length; i++)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _jumpTo(i),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 3,
                              vertical: 8,
                            ),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 280),
                              curve: Curves.easeOutCubic,
                              width: i == _currentIndex ? 22 : 7,
                              height: 3.5,
                              decoration: BoxDecoration(
                                color: i == _currentIndex
                                    ? AppTheme.primary
                                    : Colors.white.withValues(alpha: 0.32),
                                borderRadius: BorderRadius.circular(999),
                              ),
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
    );
  }
}

class _HeroSlide extends StatelessWidget {
  final MediaItem item;
  final bool isActive;
  final bool isMobile;

  const _HeroSlide({
    required this.item,
    required this.isActive,
    required this.isMobile,
  });

  @override
  Widget build(BuildContext context) {
    final bgUrl = item.backdropUrl ?? item.posterUrl;
    final canPlayDirect = item.type.isPlayable;
    final allBadges = item.techInfo?.badges ?? const <String>[];
    final techBadges = allBadges.take(isMobile ? 3 : 4).toList(growable: false);

    return Stack(
      fit: StackFit.expand,
      children: [
        // 柔和呼吸缩放背景
        AnimatedScale(
          scale: isActive ? 1.035 : 1.0,
          duration: const Duration(seconds: 7),
          curve: Curves.easeOut,
          child: bgUrl != null && bgUrl.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: bgUrl,
                  fit: BoxFit.cover,
                  memCacheWidth: isMobile ? 900 : 1280,
                  alignment: isMobile
                      ? const Alignment(0, -0.35)
                      : const Alignment(0, -0.2),
                  fadeInDuration: const Duration(milliseconds: 260),
                  placeholder: (_, _) => Container(color: AppTheme.surfaceHigh),
                  errorWidget: (_, _, _) {
                    final poster = item.posterUrl;
                    if (poster != null &&
                        poster.isNotEmpty &&
                        poster != bgUrl) {
                      return CachedNetworkImage(
                        imageUrl: poster,
                        fit: BoxFit.cover,
                        memCacheWidth: isMobile ? 720 : 1000,
                        alignment: const Alignment(0, -0.3),
                        fadeInDuration: const Duration(milliseconds: 220),
                        errorWidget: (_, _, _) =>
                            Container(color: AppTheme.surfaceHigh),
                      );
                    }
                    return Container(color: AppTheme.surfaceHigh);
                  },
                )
              : Container(color: AppTheme.surfaceHigh),
        ),
        if (isMobile)
          // 移动端：顶部压暗 + 底部多段影院渐隐
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x9907090E),
                  Color(0x2207090E),
                  Color(0x5507090E),
                  Color(0xE607090E),
                  AppTheme.background,
                ],
                stops: [0.0, 0.16, 0.46, 0.8, 1.0],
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
                  Color(0x6607090E),
                  Color(0x1807090E),
                  Color(0xB807090E),
                  AppTheme.background,
                ],
                stops: [0.0, 0.34, 0.74, 1.0],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  Color(0xE007090E),
                  Color(0x7707090E),
                  Colors.transparent,
                ],
                stops: [0.0, 0.42, 0.82],
              ),
            ),
          ),
        ],
        Positioned(
          left: isMobile ? 20 : 28,
          right: isMobile ? 20 : 28,
          bottom: isMobile ? 28 : 30,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 660),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // 优先渲染 Emby 透明 Logo PNG
                if (item.logoUrl != null && item.logoUrl!.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(bottom: isMobile ? 8 : 12),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: isMobile ? 54 : 88,
                        maxWidth: isMobile ? 220 : 360,
                      ),
                      child: CachedNetworkImage(
                        imageUrl: item.logoUrl!,
                        fit: BoxFit.contain,
                        alignment: Alignment.centerLeft,
                        memCacheWidth: 640,
                        errorWidget: (_, _, _) => _HeroTitleText(
                          text: item.displayTitle,
                          isMobile: isMobile,
                        ),
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _HeroTitleText(
                      text: item.displayTitle,
                      isMobile: isMobile,
                    ),
                  ),
                // 精炼元信息行 + 技术规格徽章
                Wrap(
                  spacing: isMobile ? 7 : 8,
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
                            size: 15,
                            color: AppTheme.accentGold,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            item.communityRating!.toStringAsFixed(1),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    if (item.productionYear != null)
                      _MetaDotText(
                        '${item.productionYear}',
                        isFirst: item.communityRating == null,
                      ),
                    if (item.duration != null)
                      _MetaDotText(formatRuntimeMinutes(item.duration)),
                    if (!isMobile && item.genres.isNotEmpty)
                      _MetaDotText(item.genres.take(2).join(' / ')),
                    for (final badge in techBadges)
                      _TechSpecBadge(badge, compact: isMobile),
                  ],
                ),
                if (item.overview != null &&
                    item.overview!.trim().isNotEmpty) ...[
                  SizedBox(height: isMobile ? 8 : 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 540),
                    child: Text(
                      item.overview!.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: isMobile ? 13 : 14,
                        height: 1.5,
                        color: Colors.white.withValues(alpha: 0.76),
                      ),
                    ),
                  ),
                ],
                SizedBox(height: isMobile ? 14 : 20),
                if (isMobile)
                  Row(
                    children: [
                      Expanded(
                        child: GlassPillButton(
                          expand: true,
                          highlight: true,
                          icon: Icons.play_arrow_rounded,
                          label: canPlayDirect && item.shouldResume
                              ? '继续播放 ${formatDuration(item.playbackPosition)}'
                              : (canPlayDirect ? '立即播放' : '查看选集'),
                          onPressed: () => _onPlayTap(context, canPlayDirect),
                        ),
                      ),
                      const SizedBox(width: 10),
                      GlassPillButton(
                        icon: Icons.info_outline_rounded,
                        label: canPlayDirect ? '详情' : '更多信息',
                        onPressed: () => context.push('/item/${item.id}'),
                      ),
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
                        label: canPlayDirect && item.shouldResume
                            ? '继续播放 ${formatDuration(item.playbackPosition)}'
                            : (canPlayDirect ? '立即播放' : '查看选集'),
                        onPressed: () => _onPlayTap(context, canPlayDirect),
                      ),
                      GlassPillButton(
                        icon: Icons.info_outline_rounded,
                        label: '更多信息',
                        onPressed: () => context.push('/item/${item.id}'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _onPlayTap(BuildContext context, bool canPlayDirect) {
    if (canPlayDirect) {
      context.push(
        '/player/${item.id}',
        extra: {
          'item': item,
          'startTicks': item.shouldResume ? item.playbackPositionTicks : 0,
        },
      );
    } else {
      context.push('/item/${item.id}');
    }
  }
}

class _HeroTitleText extends StatelessWidget {
  final String text;
  final bool isMobile;

  const _HeroTitleText({required this.text, this.isMobile = false});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: isMobile ? 29 : 34,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.6,
        color: Colors.white,
        height: 1.12,
        shadows: const [
          Shadow(
            color: Color(0xAA000000),
            blurRadius: 20,
            offset: Offset(0, 4),
          ),
        ],
      ),
    );
  }
}

class _MetaDotText extends StatelessWidget {
  final String text;
  final bool isFirst;

  const _MetaDotText(this.text, {this.isFirst = false});

  @override
  Widget build(BuildContext context) {
    return Text(
      isFirst ? text : '•  $text',
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        color: Colors.white.withValues(alpha: 0.84),
      ),
    );
  }
}

class _TechSpecBadge extends StatelessWidget {
  final String label;
  final bool compact;

  const _TechSpecBadge(this.label, {this.compact = false});

  @override
  Widget build(BuildContext context) {
    final isPremium =
        label == '4K' ||
        label == 'Dolby Vision' ||
        label.startsWith('HDR') ||
        label == 'Atmos';
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5.5 : 7,
        vertical: compact ? 1.5 : 2,
      ),
      decoration: BoxDecoration(
        color: isPremium
            ? AppTheme.primary.withValues(alpha: 0.18)
            : Colors.white.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: isPremium
              ? AppTheme.primary.withValues(alpha: 0.65)
              : Colors.white.withValues(alpha: 0.22),
          width: 0.7,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: compact ? 9.5 : 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          height: 1.2,
          color: isPremium
              ? AppTheme.primarySoft
              : Colors.white.withValues(alpha: 0.9),
        ),
      ),
    );
  }
}

class _LibraryBannerCard extends StatefulWidget {
  final MediaLibrary library;
  final int index;
  final double width;
  final VoidCallback onTap;

  const _LibraryBannerCard({
    required this.library,
    required this.index,
    required this.width,
    required this.onTap,
  });

  @override
  State<_LibraryBannerCard> createState() => _LibraryBannerCardState();
}

class _LibraryBannerCardState extends State<_LibraryBannerCard> {
  bool _hovered = false;

  static const _palettes = [
    [Color(0xFF422114), Color(0xFF151218)],
    [Color(0xFF162C44), Color(0xFF0E131D)],
    [Color(0xFF2E1B42), Color(0xFF11121D)],
    [Color(0xFF14352E), Color(0xFF0F1718)],
  ];

  IconData _libraryIcon(String collectionType) {
    switch (collectionType.toLowerCase()) {
      case 'movies':
        return Icons.local_movies_rounded;
      case 'tvshows':
        return Icons.tv_rounded;
      case 'music':
        return Icons.music_note_rounded;
      case 'homevideos':
        return Icons.video_library_rounded;
      default:
        return Icons.folder_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = _palettes[widget.index % _palettes.length];
    final imageUrl = widget.library.imageUrl;
    final hasImage = imageUrl != null && imageUrl.isNotEmpty;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _hovered ? 1.035 : 1.0,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: widget.width,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: palette,
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: _hovered
                    ? AppTheme.primary.withValues(alpha: 0.85)
                    : Colors.white.withValues(alpha: 0.08),
                width: _hovered ? 1.4 : 0.8,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: _hovered ? 0.5 : 0.28),
                  blurRadius: _hovered ? 18 : 10,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasImage)
                    CachedNetworkImage(
                      imageUrl: imageUrl,
                      fit: BoxFit.cover,
                      memCacheWidth: 480,
                      fadeInDuration: const Duration(milliseconds: 200),
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: hasImage
                            ? [const Color(0x2207090E), const Color(0xD907090E)]
                            : [Colors.transparent, const Color(0x55000000)],
                      ),
                    ),
                  ),
                  if (!hasImage)
                    Positioned(
                      right: -10,
                      bottom: -14,
                      child: Icon(
                        _libraryIcon(widget.library.collectionType),
                        size: 86,
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      padding: const EdgeInsets.all(5.5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.42),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                          width: 0.6,
                        ),
                      ),
                      child: Icon(
                        _libraryIcon(widget.library.collectionType),
                        color: AppTheme.primarySoft,
                        size: 14,
                      ),
                    ),
                  ),
                  Positioned(
                    left: 14,
                    right: 12,
                    bottom: 12,
                    child: Text(
                      widget.library.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        letterSpacing: -0.2,
                        shadows: [Shadow(color: Colors.black54, blurRadius: 8)],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final double horizontalPadding;

  const _SectionHeader({
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.horizontalPadding = 20,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        0,
        horizontalPadding - 4,
        0,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                      letterSpacing: -0.4,
                      height: 1.2,
                    ),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textTertiary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: AppTheme.primarySoft,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    actionLabel!,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 1),
                  const Icon(Icons.chevron_right_rounded, size: 17),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _EmptyServerState extends StatelessWidget {
  final VoidCallback onAddTap;

  const _EmptyServerState({required this.onAddTap});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  gradient: AppTheme.brandGradient,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.primary.withValues(alpha: 0.35),
                      blurRadius: 36,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  size: 48,
                  color: Color(0xFF1C0C02),
                ),
              ),
              const SizedBox(height: 24),
              const Text(
                '欢迎使用 nxplayer',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                '连接你的 Emby 服务器，开启客户端硬解影院体验',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 14),
              ),
              const SizedBox(height: 28),
              FilledButton.icon(
                onPressed: onAddTap,
                icon: const Icon(Icons.add_rounded),
                label: const Text('连接 Emby 服务器'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
