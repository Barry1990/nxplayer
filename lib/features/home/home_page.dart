import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/device_form.dart';
import '../../core/utils/formatters.dart';
import '../../domain/models/media_item.dart';
import '../../domain/models/server_config.dart';
import '../app_providers.dart';
import '../widgets/ambient_backdrop.dart';
import '../widgets/glass_surface.dart';
import '../widgets/horizontal_carousel.dart';
import '../widgets/poster_card.dart';
import '../widgets/skeleton.dart';
import 'onboarding_view.dart';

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
    final screenSize = MediaQuery.sizeOf(context);
    final screenWidth = screenSize.width;
    final formFactor = context.formFactor;
    final isMobile = formFactor == DeviceFormFactor.mobilePortrait;
    final isLandscapePhone = formFactor == DeviceFormFactor.mobileLandscape;
    final isTv = formFactor == DeviceFormFactor.tv;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: activeServer == null
          ? OnboardingView(
              onAddSource: () => context.go('/servers'),
              onOpenSettings: () => context.go('/settings'),
            )
          : feedAsync.when(
              skipLoadingOnReload: true,
              skipLoadingOnRefresh: true,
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
                  return OnboardingView(
                    onAddSource: () => context.go('/servers'),
                    onOpenSettings: () => context.go('/settings'),
                  );
                }

                final heroItems = _pickHeroItems(feed);
                final hPad = isTv ? 48.0 : (isMobile ? 20.0 : 24.0);
                final posterWidth = isTv
                    ? 168.0
                    : (isMobile ? 122.0 : (isLandscapePhone ? 126.0 : 152.0));
                final posterHeight = posterWidth * 1.5 + 50;
                final resumeWidth = isTv
                    ? 336.0
                    : (isMobile
                        ? (screenWidth * 0.72).clamp(232.0, 300.0)
                        : (isLandscapePhone ? 248.0 : 308.0));
                final resumeHeight = resumeWidth * 9 / 16 + 56;
                final bottomPad = isTv ? 64.0 : (isMobile ? 176.0 : 48.0);

                return Stack(
                  children: [
                    RefreshIndicator(
                      color: AppTheme.primary,
                      backgroundColor: AppTheme.surfaceHigh,
                      edgeOffset: isTv ? 86 : 48,
                      onRefresh: () async {
                        ref.invalidate(homeFeedProvider);
                        await ref.read(homeFeedProvider.future);
                      },
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: ClampingScrollPhysics(),
                        ),
                        padding: EdgeInsets.only(bottom: bottomPad),
                        children: [
                          if (heroItems.isNotEmpty)
                            _HeroBanner(
                              items: heroItems,
                              activeServer: activeServer,
                              formFactor: formFactor,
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

class _HeroBanner extends ConsumerStatefulWidget {
  final List<MediaItem> items;
  final ServerConfig activeServer;
  final DeviceFormFactor formFactor;
  final VoidCallback onRefresh;

  const _HeroBanner({
    required this.items,
    required this.activeServer,
    required this.formFactor,
    required this.onRefresh,
  });

  @override
  ConsumerState<_HeroBanner> createState() => _HeroBannerState();
}

class _HeroBannerState extends ConsumerState<_HeroBanner> {
  late PageController _pageController;
  int _currentPage = 0; // 在带首尾克隆页的虚拟列表中的下标
  int _currentIndex = 0; // 真实业务下标 [0 .. len-1]
  Timer? _autoPlayTimer;
  bool _hovered = false;
  bool _isResetting = false;

  int get _itemCount => widget.items.length;
  bool get _canLoop => _itemCount > 1;

  /// 构建 Web 经典首尾克隆列表：[last, 0, 1, ..., last, 0]
  /// 例如 4 张图会变为 6 个槽位，左右双向滑动都能无缝衔接。
  List<MediaItem> get _displayItems {
    if (!_canLoop) return widget.items;
    return [
      widget.items.last,
      ...widget.items,
      widget.items.first,
    ];
  }

  int _realIndexForPage(int page) {
    final len = _itemCount;
    if (len <= 1) return 0;
    if (page == 0) return len - 1;
    if (page == len + 1) return 0;
    return (page - 1).clamp(0, len - 1);
  }

  void _syncAmbientBackdrop() {
    if (!mounted || widget.items.isEmpty) return;
    final safeIdx = _currentIndex.clamp(0, widget.items.length - 1);
    final item = widget.items[safeIdx];
    final url = item.backdropUrl ?? item.posterUrl;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(ambientBackdropUrlProvider.notifier).setUrl(url);
    });
  }

  @override
  void initState() {
    super.initState();
    _currentPage = _canLoop ? 1 : 0;
    _pageController = PageController(initialPage: _currentPage);
    _syncAmbientBackdrop();
    _startAutoPlay();
  }

  @override
  void didUpdateWidget(covariant _HeroBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items.length != widget.items.length ||
        (widget.items.isNotEmpty &&
            oldWidget.items.isNotEmpty &&
            widget.items.first.id != oldWidget.items.first.id)) {
      _currentIndex = 0;
      _currentPage = _canLoop ? 1 : 0;
      if (_pageController.hasClients) {
        _isResetting = true;
        _pageController.jumpToPage(_currentPage);
        _isResetting = false;
      }
      _syncAmbientBackdrop();
      _startAutoPlay();
    }
  }

  void _startAutoPlay() {
    _autoPlayTimer?.cancel();
    if (!_canLoop) return;
    _autoPlayTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (!mounted || _hovered || !_pageController.hasClients) return;
      // 始终向前滑入下一页；最后一张滑到末尾克隆的第一张，视觉完全连续
      _pageController.nextPage(
        duration: const Duration(milliseconds: 620),
        curve: Curves.easeInOutCubic,
      );
    });
  }

  void _stepPage(int delta) {
    if (!_pageController.hasClients || !_canLoop) return;
    _pageController.animateToPage(
      _currentPage + delta,
      duration: const Duration(milliseconds: 460),
      curve: Curves.easeOutCubic,
    );
  }

  void _jumpTo(int targetIndex) {
    if (!_pageController.hasClients || !_canLoop) return;
    final len = _itemCount;
    final target = ((targetIndex % len) + len) % len;
    if (target == _currentIndex) return;
    // 最后一张点第一张：直接滑向末尾克隆页（len + 1），停稳后再静默归位到 1
    if (_currentIndex == len - 1 && target == 0) {
      _pageController.animateToPage(
        len + 1,
        duration: const Duration(milliseconds: 460),
        curve: Curves.easeOutCubic,
      );
      return;
    }
    // 第一张点最后一张：直接滑向开头克隆页（0），停稳后再静默归位到 len
    if (_currentIndex == 0 && target == len - 1) {
      _pageController.animateToPage(
        0,
        duration: const Duration(milliseconds: 460),
        curve: Curves.easeOutCubic,
      );
      return;
    }
    _pageController.animateToPage(
      target + 1,
      duration: const Duration(milliseconds: 460),
      curve: Curves.easeOutCubic,
    );
  }

  /// 在滚动完全停稳时，若停在克隆哨兵页（0 或 len+1），无动画静默跳回对应的真实页。
  void _handleScrollEnd() {
    if (!_canLoop || _isResetting || !_pageController.hasClients) return;
    final page = _pageController.page?.round();
    if (page == null) return;
    final len = _itemCount;
    int? resetTarget;
    if (page == 0) {
      resetTarget = len;
    } else if (page == len + 1) {
      resetTarget = 1;
    }
    if (resetTarget == null) return;
    _isResetting = true;
    _currentPage = resetTarget;
    _pageController.jumpToPage(resetTarget);
    _isResetting = false;
  }

  @override
  void dispose() {
    _autoPlayTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final screenWidth = size.width;
    final screenHeight = size.height;
    final formFactor = widget.formFactor;
    final isMobile = formFactor == DeviceFormFactor.mobilePortrait;
    final isLandscapePhone = formFactor == DeviceFormFactor.mobileLandscape;
    final isTv = formFactor == DeviceFormFactor.tv;
    final heroHeight = switch (formFactor) {
      DeviceFormFactor.mobilePortrait =>
        (screenWidth * 1.22).clamp(436.0, 528.0),
      DeviceFormFactor.mobileLandscape =>
        (screenHeight * 0.66).clamp(232.0, 310.0),
      DeviceFormFactor.tv => (screenHeight * 0.72).clamp(420.0, 620.0),
      DeviceFormFactor.tabletDesktop => screenWidth >= 960 ? 500.0 : 380.0,
    };
    final hPad = isTv ? 48.0 : (isMobile ? 16.0 : 24.0);
    final displayItems = _displayItems;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: SizedBox(
        height: heroHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            NotificationListener<ScrollEndNotification>(
              onNotification: (_) {
                _handleScrollEnd();
                return false;
              },
              child: PageView.builder(
                controller: _pageController,
                allowImplicitScrolling: true,
                itemCount: displayItems.length,
                onPageChanged: (page) {
                  if (_isResetting) return;
                  final realIndex = _realIndexForPage(page);
                  final indexChanged = realIndex != _currentIndex;
                  setState(() {
                    _currentPage = page;
                    _currentIndex = realIndex;
                  });
                  if (indexChanged) {
                    _syncAmbientBackdrop();
                  }
                  _startAutoPlay();
                },
                itemBuilder: (context, page) {
                  final item = displayItems[page];
                  return _HeroSlide(
                    key: ValueKey<String>('hero_slot_${page}_${item.id}'),
                    item: item,
                    formFactor: formFactor,
                  );
                },
              ),
            ),
            // 顶部悬浮操作条（TV 模式下让位给顶部居中悬浮导航胶囊）
            Positioned(
              top: isTv ? 26 : (isMobile ? 8 : (isLandscapePhone ? 6 : 14)),
              left: hPad,
              right: hPad,
              child: SafeArea(
                bottom: false,
                child: Row(
                  children: [
                    if (isTv)
                      const Spacer()
                    else ...[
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
                    ],
                    GlassIconButton(
                      icon: Icons.search_rounded,
                      tooltip: '搜索媒体库',
                      size: isTv ? 42 : (isMobile ? 36 : 38),
                      onPressed: () => context.push('/search'),
                    ),
                    const SizedBox(width: 8),
                    GlassIconButton(
                      icon: Icons.refresh_rounded,
                      tooltip: '刷新首页',
                      size: isTv ? 42 : (isMobile ? 36 : 38),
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
                    onPressed: () => _stepPage(-1),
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
                    onPressed: () => _stepPage(1),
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
  final DeviceFormFactor formFactor;

  const _HeroSlide({
    super.key,
    required this.item,
    required this.formFactor,
  });

  @override
  Widget build(BuildContext context) {
    final isMobile = formFactor == DeviceFormFactor.mobilePortrait;
    final isLandscapePhone = formFactor == DeviceFormFactor.mobileLandscape;
    final isTv = formFactor == DeviceFormFactor.tv;
    final bgUrl = item.backdropUrl ?? item.posterUrl;
    final canPlayDirect = item.type.isPlayable;
    final allBadges = item.techInfo?.badges ?? const <String>[];
    final techBadges = allBadges
        .take(isMobile || isLandscapePhone ? 3 : 4)
        .toList(growable: false);

    return Stack(
      fit: StackFit.expand,
      children: [
        // 底部 ShaderMask 无缝羽化融入全局动态毛玻璃画布；
        // 首尾克隆页与真实页保持 100% 像素一致，确保静默归位时零闪烁零缩放跳变。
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
          child: bgUrl != null && bgUrl.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: bgUrl,
                  fit: BoxFit.cover,
                  memCacheWidth: isMobile ? 900 : 1280,
                  alignment: isMobile
                      ? const Alignment(0, -0.35)
                      : const Alignment(0, -0.2),
                  useOldImageOnUrlChange: true,
                  fadeInDuration: Duration.zero,
                  fadeOutDuration: Duration.zero,
                  placeholder: (_, _) => const _HeroAmbientFallback(),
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
                        useOldImageOnUrlChange: true,
                        fadeInDuration: Duration.zero,
                        fadeOutDuration: Duration.zero,
                        errorWidget: (_, _, _) => const _HeroAmbientFallback(),
                      );
                    }
                    return const _HeroAmbientFallback();
                  },
                )
              : const _HeroAmbientFallback(),
        ),
        if (isMobile)
          // 移动端：浅色海报下保留柔和压暗层确保白字高对比度，底部彻底透明融合
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x7A0A0F1A),
                  Color(0x140A0F1A),
                  Color(0x7A0A0F1A),
                  Color(0x9E0A0F1A),
                  Colors.transparent,
                ],
                stops: [0.0, 0.2, 0.56, 0.78, 1.0],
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
                  Color(0x5E0A0F1A),
                  Color(0x120A0F1A),
                  Color(0x780A0F1A),
                  Colors.transparent,
                ],
                stops: [0.0, 0.36, 0.74, 1.0],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  Color(0xC20A0F1A),
                  Color(0x660A0F1A),
                  Colors.transparent,
                ],
                stops: [0.0, 0.44, 0.82],
              ),
            ),
          ),
        ],
        Positioned(
          left: isTv ? 48 : (isMobile ? 20 : 28),
          right: isTv ? 48 : (isMobile ? 20 : 28),
          bottom: isLandscapePhone ? 24 : (isMobile ? 28 : 34),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: isTv ? 720 : 660),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // 优先渲染 Emby 透明 Logo PNG
                if (item.logoUrl != null && item.logoUrl!.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: isLandscapePhone ? 6 : (isMobile ? 8 : 12),
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: isTv
                            ? 104
                            : (isLandscapePhone ? 44 : (isMobile ? 54 : 88)),
                        maxWidth: isTv
                            ? 420
                            : (isLandscapePhone ? 190 : (isMobile ? 220 : 360)),
                      ),
                      child: CachedNetworkImage(
                        imageUrl: item.logoUrl!,
                        fit: BoxFit.contain,
                        alignment: Alignment.centerLeft,
                        memCacheWidth: 640,
                        errorWidget: (_, _, _) => _HeroTitleText(
                          text: item.displayTitle,
                          isMobile: isMobile || isLandscapePhone,
                        ),
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: isLandscapePhone ? 6 : 10,
                    ),
                    child: _HeroTitleText(
                      text: item.displayTitle,
                      isMobile: isMobile || isLandscapePhone,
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
                        isFirst: item.communityRating == null ||
                            item.communityRating! <= 0,
                      ),
                    if (item.duration != null)
                      _MetaDotText(
                        formatRuntimeMinutes(item.duration),
                        isFirst: (item.communityRating == null ||
                                item.communityRating! <= 0) &&
                            item.productionYear == null,
                      ),
                    if (!isMobile && !isLandscapePhone && item.genres.isNotEmpty)
                      _MetaDotText(
                        item.genres.take(2).join(' / '),
                        isFirst: (item.communityRating == null ||
                                item.communityRating! <= 0) &&
                            item.productionYear == null &&
                            item.duration == null,
                      ),
                    for (final badge in techBadges)
                      _TechSpecBadge(
                        badge,
                        compact: isMobile || isLandscapePhone,
                      ),
                  ],
                ),
                if (!isLandscapePhone &&
                    item.overview != null &&
                    item.overview!.trim().isNotEmpty) ...[
                  SizedBox(height: isMobile ? 8 : 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 540),
                    child: Text(
                      item.overview!.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: isTv ? 15 : (isMobile ? 13 : 14),
                        height: 1.5,
                        color: Colors.white.withValues(alpha: 0.78),
                      ),
                    ),
                  ),
                ],
                SizedBox(height: isLandscapePhone ? 12 : (isMobile ? 14 : 20)),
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

class _HeroAmbientFallback extends StatelessWidget {
  const _HeroAmbientFallback();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.35, -0.35),
          radius: 1.15,
          colors: [
            Color(0x36FF7A2F),
            Color(0xFF141925),
            AppTheme.background,
          ],
          stops: [0.0, 0.52, 1.0],
        ),
      ),
    );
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
