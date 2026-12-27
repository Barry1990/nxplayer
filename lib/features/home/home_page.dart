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

    return Scaffold(
      body: activeServer == null
          ? _EmptyServerState(onAddTap: () => context.go('/servers'))
          : feedAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.cloud_off_rounded,
                        size: 52,
                        color: AppTheme.textSecondary,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        '加载媒体库失败\n$error',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: () => ref.invalidate(homeFeedProvider),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
              data: (feed) {
                if (feed == null) {
                  return _EmptyServerState(
                    onAddTap: () => context.go('/servers'),
                  );
                }

                final heroItems = _pickHeroItems(feed);

                return RefreshIndicator(
                  color: AppTheme.primary,
                  onRefresh: () async {
                    ref.invalidate(homeFeedProvider);
                    await ref.read(homeFeedProvider.future);
                  },
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 108),
                    children: [
                      if (heroItems.isNotEmpty)
                        _HeroBanner(
                          items: heroItems,
                          activeServer: activeServer,
                          onRefresh: () => ref.invalidate(homeFeedProvider),
                        )
                      else
                        AppBar(
                          title: Text(activeServer.name),
                          actions: [
                            IconButton(
                              tooltip: '刷新',
                              onPressed: () => ref.invalidate(homeFeedProvider),
                              icon: const Icon(Icons.refresh_rounded),
                            ),
                            const SizedBox(width: 8),
                          ],
                        ),
                      if (feed.resumeItems.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        const _SectionHeader(
                          title: '接下来观看',
                          subtitle: '从上次中断的位置无缝继续',
                        ),
                        HorizontalCarousel(
                          height: 238,
                          itemCount: feed.resumeItems.length,
                          itemSpacing: 16,
                          itemBuilder: (context, index) {
                            final item = feed.resumeItems[index];
                            return ResumeCard(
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
                        const SizedBox(height: 26),
                        const _SectionHeader(title: '媒体库'),
                        HorizontalCarousel(
                          height: 126,
                          itemCount: feed.libraries.length,
                          itemSpacing: 16,
                          scrollStep: 400,
                          itemBuilder: (context, index) {
                            final lib = feed.libraries[index];
                            return _LibraryBannerCard(
                              library: lib,
                              index: index,
                              onTap: () {
                                final encoded =
                                    Uri.encodeQueryComponent(lib.name);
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
                          const SizedBox(height: 28),
                          _SectionHeader(
                            title: lib.name,
                            subtitle: '最近添加',
                            actionLabel: '查看全部',
                            onAction: () {
                              final encoded =
                                  Uri.encodeQueryComponent(lib.name);
                              context.push('/library/${lib.id}?name=$encoded');
                            },
                          ),
                          HorizontalCarousel(
                            height: 286,
                            itemCount: feed.latestByLibrary[lib.id]!.length,
                            itemSpacing: 16,
                            itemBuilder: (context, index) {
                              final item = feed.latestByLibrary[lib.id]![index];
                              return PosterCard(
                                width: 152,
                                item: item,
                                onTap: () => context.push('/item/${item.id}'),
                              );
                            },
                          ),
                        ],
                      if (feed.libraries.isEmpty && feed.resumeItems.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(56),
                          child: Center(
                            child: Text(
                              '当前服务器暂无可浏览的媒体库',
                              style: TextStyle(color: AppTheme.textSecondary),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _HeroBanner extends StatefulWidget {
  final List<MediaItem> items;
  final ServerConfig activeServer;
  final VoidCallback onRefresh;

  const _HeroBanner({
    required this.items,
    required this.activeServer,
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
    final screenWidth = MediaQuery.of(context).size.width;
    final heroHeight = screenWidth >= 960 ? 500.0 : 380.0;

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
              onPageChanged: (idx) => setState(() => _currentIndex = idx),
              itemBuilder: (context, index) {
                return _HeroSlide(
                  item: widget.items[index],
                  isActive: index == _currentIndex,
                );
              },
            ),
            // 顶部悬浮操作条
            Positioned(
              top: 14,
              left: 24,
              right: 24,
              child: SafeArea(
                bottom: false,
                child: Row(
                  children: [
                    GlassSurface(
                      borderRadius: BorderRadius.circular(999),
                      blur: 16,
                      color: const Color(0x66090B10),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              color: AppTheme.success,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            widget.activeServer.name,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    GlassIconButton(
                      icon: Icons.search_rounded,
                      tooltip: '搜索媒体库',
                      size: 38,
                      onPressed: () => context.go('/search'),
                    ),
                    const SizedBox(width: 10),
                    GlassIconButton(
                      icon: Icons.refresh_rounded,
                      tooltip: '刷新首页',
                      size: 38,
                      onPressed: widget.onRefresh,
                    ),
                  ],
                ),
              ),
            ),
            // 桌面端左右切换箭头
            if (widget.items.length > 1 && _hovered) ...[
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
            // 右下角进度条式指示器
            if (widget.items.length > 1)
              Positioned(
                right: 28,
                bottom: 30,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < widget.items.length; i++)
                      GestureDetector(
                        onTap: () => _jumpTo(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 3,
                            vertical: 6,
                          ),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 280),
                            width: i == _currentIndex ? 28 : 10,
                            height: 3.5,
                            decoration: BoxDecoration(
                              color: i == _currentIndex
                                  ? AppTheme.primary
                                  : Colors.white.withValues(alpha: 0.3),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                      ),
                  ],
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

  const _HeroSlide({required this.item, required this.isActive});

  @override
  Widget build(BuildContext context) {
    final bgUrl = item.backdropUrl ?? item.posterUrl;
    final canPlayDirect = item.type.isPlayable;
    final techBadges = item.techInfo?.badges.take(4).toList() ?? const [];

    return Stack(
      fit: StackFit.expand,
      children: [
        // 柔和呼吸缩放背景
        AnimatedScale(
          scale: isActive ? 1.03 : 1.0,
          duration: const Duration(seconds: 7),
          curve: Curves.easeOut,
          child: bgUrl != null && bgUrl.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: bgUrl,
                  fit: BoxFit.cover,
                  memCacheWidth: 1280,
                  alignment: const Alignment(0, -0.2),
                  errorWidget: (_, _, _) =>
                      Container(color: AppTheme.surfaceHigh),
                )
              : Container(color: AppTheme.surfaceHigh),
        ),
        // 多段影院底部渐隐遮罩
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0x66090B10),
                Color(0x18090B10),
                Color(0xB8090B10),
                AppTheme.background,
              ],
              stops: [0.0, 0.34, 0.74, 1.0],
            ),
          ),
        ),
        // 左侧文字对比度渐隐遮罩
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                Color(0xE0090B10),
                Color(0x77090B10),
                Colors.transparent,
              ],
              stops: [0.0, 0.42, 0.82],
            ),
          ),
        ),
        Positioned(
          left: 28,
          right: 28,
          bottom: 30,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 660),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // 优先渲染 Emby 透明 Logo PNG
                if (item.logoUrl != null && item.logoUrl!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxHeight: 88,
                        maxWidth: 360,
                      ),
                      child: CachedNetworkImage(
                        imageUrl: item.logoUrl!,
                        fit: BoxFit.contain,
                        alignment: Alignment.centerLeft,
                        memCacheWidth: 640,
                        errorWidget: (_, _, _) => _HeroTitleText(
                          text: item.displayTitle,
                        ),
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _HeroTitleText(text: item.displayTitle),
                  ),
                // 精炼元信息行 + 技术规格徽章
                Wrap(
                  spacing: 8,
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
                            size: 16,
                            color: AppTheme.accentGold,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            item.communityRating!.toStringAsFixed(1),
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    if (item.productionYear != null)
                      _MetaDotText('${item.productionYear}'),
                    if (item.duration != null)
                      _MetaDotText(formatRuntimeMinutes(item.duration)),
                    if (item.genres.isNotEmpty)
                      _MetaDotText(item.genres.take(2).join(' / ')),
                    for (final badge in techBadges) _TechSpecBadge(badge),
                  ],
                ),
                if (item.overview != null &&
                    item.overview!.trim().isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 540),
                    child: Text(
                      item.overview!.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.55,
                        color: Colors.white.withValues(alpha: 0.78),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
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
                      onPressed: () {
                        if (canPlayDirect) {
                          context.push(
                            '/player/${item.id}',
                            extra: {
                              'item': item,
                              'startTicks': item.shouldResume
                                  ? item.playbackPositionTicks
                                  : 0,
                            },
                          );
                        } else {
                          context.push('/item/${item.id}');
                        }
                      },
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
}

class _HeroTitleText extends StatelessWidget {
  final String text;

  const _HeroTitleText({required this.text});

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

  const _MetaDotText(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      '•  $text',
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: Colors.white.withValues(alpha: 0.85),
      ),
    );
  }
}

class _TechSpecBadge extends StatelessWidget {
  final String label;

  const _TechSpecBadge(this.label);

  @override
  Widget build(BuildContext context) {
    final isPremium = label == '4K' ||
        label == 'Dolby Vision' ||
        label.startsWith('HDR') ||
        label == 'Atmos';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: isPremium
            ? AppTheme.primary.withValues(alpha: 0.16)
            : Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: isPremium
              ? AppTheme.primary.withValues(alpha: 0.65)
              : Colors.white.withValues(alpha: 0.24),
          width: 0.8,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: isPremium ? AppTheme.primarySoft : Colors.white.withValues(alpha: 0.9),
        ),
      ),
    );
  }
}

class _LibraryBannerCard extends StatefulWidget {
  final MediaLibrary library;
  final int index;
  final VoidCallback onTap;

  const _LibraryBannerCard({
    required this.library,
    required this.index,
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
            width: 224,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: palette,
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: _hovered
                    ? AppTheme.primary.withValues(alpha: 0.85)
                    : AppTheme.border,
                width: _hovered ? 1.5 : 0.8,
              ),
              boxShadow: _hovered
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.5),
                        blurRadius: 18,
                        offset: const Offset(0, 8),
                      ),
                    ]
                  : const [],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(17),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (imageUrl != null && imageUrl.isNotEmpty)
                    CachedNetworkImage(
                      imageUrl: imageUrl,
                      fit: BoxFit.cover,
                      memCacheWidth: 480,
                      errorWidget: (_, _, _) => const SizedBox.shrink(),
                    ),
                  // 柔和渐变遮罩确保文字与图标高可读性
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: imageUrl != null && imageUrl.isNotEmpty
                            ? [
                                const Color(0x33090B10),
                                const Color(0xCC090B10),
                              ]
                            : [
                                Colors.transparent,
                                const Color(0x44000000),
                              ],
                      ),
                    ),
                  ),
                  if (imageUrl == null || imageUrl.isEmpty)
                    Positioned(
                      right: -10,
                      bottom: -14,
                      child: Icon(
                        _libraryIcon(widget.library.collectionType),
                        size: 92,
                        color: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                  Positioned(
                    top: 12,
                    right: 12,
                    child: GlassSurface(
                      borderRadius: BorderRadius.circular(999),
                      blur: 10,
                      color: const Color(0x66090B10),
                      padding: const EdgeInsets.all(6),
                      child: Icon(
                        _libraryIcon(widget.library.collectionType),
                        color: AppTheme.primarySoft,
                        size: 16,
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 14,
                    bottom: 14,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.library.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              shadows: [
                                Shadow(color: Colors.black54, blurRadius: 8),
                              ],
                            ),
                          ),
                        ),
                        Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 12,
                          color: Colors.white.withValues(alpha: 0.7),
                        ),
                      ],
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

  const _SectionHeader({
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 18, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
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
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Text(
                    subtitle!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(actionLabel!),
                  const SizedBox(width: 2),
                  const Icon(Icons.chevron_right_rounded, size: 18),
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
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                gradient: AppTheme.brandGradient,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.primary.withValues(alpha: 0.35),
                    blurRadius: 32,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: const Icon(
                Icons.play_arrow_rounded,
                size: 52,
                color: Color(0xFF1A0900),
              ),
            ),
            const SizedBox(height: 22),
            const Text(
              '欢迎使用 nxplayer',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            const Text(
              '连接你的 Emby 服务器，开启客户端硬解影院体验',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 14),
            ),
            const SizedBox(height: 26),
            FilledButton.icon(
              onPressed: onAddTap,
              icon: const Icon(Icons.add_rounded),
              label: const Text('连接 Emby 服务器'),
            ),
          ],
        ),
      ),
    );
  }
}
