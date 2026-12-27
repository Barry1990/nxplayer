import 'dart:async';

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
                        size: 48,
                        color: AppTheme.textSecondary,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '加载媒体库失败\n$error',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 16),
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
                    padding: const EdgeInsets.only(bottom: 100),
                    children: [
                      if (heroItems.isNotEmpty)
                        _HeroBanner(
                          items: heroItems,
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
                        const SizedBox(height: 18),
                        const _SectionHeader(title: '接下来观看'),
                        HorizontalCarousel(
                          height: 224,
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
                        const SizedBox(height: 22),
                        const _SectionHeader(title: '媒体库'),
                        HorizontalCarousel(
                          height: 104,
                          itemCount: feed.libraries.length,
                          itemSpacing: 14,
                          scrollStep: 360,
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
                          const SizedBox(height: 24),
                          _SectionHeader(
                            title: '${lib.name} · 最新添加',
                            actionLabel: '查看全部',
                            onAction: () {
                              final encoded =
                                  Uri.encodeQueryComponent(lib.name);
                              context.push('/library/${lib.id}?name=$encoded');
                            },
                          ),
                          HorizontalCarousel(
                            height: 278,
                            itemCount: feed.latestByLibrary[lib.id]!.length,
                            itemSpacing: 14,
                            itemBuilder: (context, index) {
                              final item = feed.latestByLibrary[lib.id]![index];
                              return PosterCard(
                                width: 148,
                                item: item,
                                onTap: () => context.push('/item/${item.id}'),
                              );
                            },
                          ),
                        ],
                      if (feed.libraries.isEmpty && feed.resumeItems.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(48),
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
  final VoidCallback onRefresh;

  const _HeroBanner({required this.items, required this.onRefresh});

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
    _autoPlayTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (!mounted || _hovered || !_pageController.hasClients) return;
      final next = (_currentIndex + 1) % widget.items.length;
      _pageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeInOutCubic,
      );
    });
  }

  void _jumpTo(int index) {
    if (!_pageController.hasClients) return;
    final wrapped = (index + widget.items.length) % widget.items.length;
    _pageController.animateToPage(
      wrapped,
      duration: const Duration(milliseconds: 420),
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
    final heroHeight = screenWidth >= 900 ? 440.0 : 340.0;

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
                final item = widget.items[index];
                return _HeroSlide(item: item);
              },
            ),
            // 右上角刷新悬浮按钮
            Positioned(
              top: 16,
              right: 20,
              child: SafeArea(
                bottom: false,
                child: GlassIconButton(
                  icon: Icons.refresh_rounded,
                  tooltip: '刷新首页',
                  size: 38,
                  onPressed: widget.onRefresh,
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
                    size: 42,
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
                    size: 42,
                    onPressed: () => _jumpTo(_currentIndex + 1),
                  ),
                ),
              ),
            ],
            // 底部指示点
            if (widget.items.length > 1)
              Positioned(
                right: 24,
                bottom: 22,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < widget.items.length; i++)
                      GestureDetector(
                        onTap: () => _jumpTo(i),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          width: i == _currentIndex ? 22 : 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: i == _currentIndex
                                ? AppTheme.primary
                                : Colors.white.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(999),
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

  const _HeroSlide({required this.item});

  @override
  Widget build(BuildContext context) {
    final bgUrl = item.backdropUrl ?? item.posterUrl;
    final canPlayDirect = item.type.isPlayable;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (bgUrl != null && bgUrl.isNotEmpty)
          CachedNetworkImage(
            imageUrl: bgUrl,
            fit: BoxFit.cover,
            memCacheWidth: 1280,
            alignment: const Alignment(0, -0.2),
            errorWidget: (_, _, _) => Container(color: AppTheme.surfaceHigh),
          )
        else
          Container(color: AppTheme.surfaceHigh),
        // 底部融入背景的渐变遮罩
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0x44090B10),
                Color(0x22090B10),
                Color(0xD9090B10),
                AppTheme.background,
              ],
              stops: [0.0, 0.32, 0.78, 1.0],
            ),
          ),
        ),
        // 左侧增强文字可读性的渐变遮罩
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                Color(0xCC090B10),
                Color(0x55090B10),
                Colors.transparent,
              ],
              stops: [0.0, 0.45, 0.85],
            ),
          ),
        ),
        Positioned(
          left: 24,
          right: 24,
          bottom: 28,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _HeroBadge(item.type.displayLabel),
                    if (item.productionYear != null)
                      _HeroBadge('${item.productionYear}'),
                    if (item.communityRating != null &&
                        item.communityRating! > 0)
                      _HeroBadge(
                        '★ ${item.communityRating!.toStringAsFixed(1)}',
                        textColor: AppTheme.accentGold,
                      ),
                    if (item.duration != null)
                      _HeroBadge(formatRuntimeMinutes(item.duration)),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  item.displayTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: Colors.white,
                    height: 1.15,
                    shadows: [
                      Shadow(
                        color: Colors.black54,
                        blurRadius: 16,
                      ),
                    ],
                  ),
                ),
                if (item.overview != null && item.overview!.trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Text(
                      item.overview!.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.5,
                        color: Colors.white.withValues(alpha: 0.78),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    GlassPillButton(
                      highlight: true,
                      icon: Icons.play_arrow_rounded,
                      label: canPlayDirect && item.shouldResume
                          ? '继续播放 ${formatDuration(item.playbackPosition)}'
                          : (canPlayDirect ? '立即播放' : '进入选集'),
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
                      label: '详情',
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

class _HeroBadge extends StatelessWidget {
  final String text;
  final Color? textColor;

  const _HeroBadge(this.text, {this.textColor});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.16),
          width: 0.7,
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: textColor ?? Colors.white.withValues(alpha: 0.9),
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
    [Color(0xFF3A1F14), Color(0xFF1A1214)],
    [Color(0xFF16273B), Color(0xFF10151F)],
    [Color(0xFF281A38), Color(0xFF12121D)],
    [Color(0xFF14302A), Color(0xFF101818)],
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

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _hovered ? 1.03 : 1.0,
          duration: const Duration(milliseconds: 180),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 196,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: palette,
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: _hovered
                    ? AppTheme.primary.withValues(alpha: 0.75)
                    : AppTheme.border,
                width: _hovered ? 1.4 : 0.8,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: Stack(
                children: [
                  Positioned(
                    right: -12,
                    bottom: -14,
                    child: Icon(
                      _libraryIcon(widget.library.collectionType),
                      size: 82,
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Icon(
                          _libraryIcon(widget.library.collectionType),
                          color: AppTheme.primarySoft,
                          size: 26,
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                widget.library.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 12,
                              color: Colors.white.withValues(alpha: 0.55),
                            ),
                          ],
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
  final String? actionLabel;
  final VoidCallback? onAction;

  const _SectionHeader({
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 16, 12),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 17,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              gradient: AppTheme.brandGradient,
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
                letterSpacing: -0.2,
              ),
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
