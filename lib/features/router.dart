import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/device_form.dart';
import 'app_providers.dart';
import 'widgets/ambient_backdrop.dart';
import 'widgets/tv_focusable.dart';
import 'detail/item_detail_page.dart';
import 'ebooks/bookshelf_page.dart';
import 'ebooks/reader_page.dart';
import 'home/home_page.dart';
import 'library/library_page.dart';
import 'music/mini_player.dart';
import 'music/music_detail_pages.dart';
import 'music/music_list_pages.dart';
import 'music/music_page.dart';
import 'music/music_settings_page.dart';
import 'music/now_playing_page.dart';
import 'player/player_page.dart';
import 'search/search_page.dart';
import 'servers/server_list_page.dart';
import 'settings/settings_page.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return AdaptiveScaffold(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => const HomePage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/books',
                builder: (context, state) => const BookshelfPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/music',
                builder: (context, state) => const MusicPage(),
                routes: [
                  GoRoute(
                    path: 'favorites',
                    builder: (context, state) => const MusicFavoritesPage(),
                  ),
                  GoRoute(
                    path: 'cached',
                    builder: (context, state) => const MusicCachedPage(),
                  ),
                  GoRoute(
                    path: 'recent',
                    builder: (context, state) => const MusicRecentPage(),
                  ),
                  GoRoute(
                    path: 'playlists',
                    builder: (context, state) => const MusicPlaylistsPage(),
                  ),
                  GoRoute(
                    path: 'playlist',
                    builder: (context, state) => MusicPlaylistDetailPage(
                      playlistId: state.uri.queryParameters['id'] ?? '',
                    ),
                  ),
                  GoRoute(
                    path: 'album',
                    builder: (context, state) => MusicAlbumDetailPage(
                      albumKey: state.uri.queryParameters['key'] ?? '',
                    ),
                  ),
                  GoRoute(
                    path: 'artist',
                    builder: (context, state) => MusicArtistDetailPage(
                      artistName: state.uri.queryParameters['name'] ?? '',
                    ),
                  ),
                  GoRoute(
                    path: 'now',
                    parentNavigatorKey: rootNavigatorKey,
                    builder: (context, state) => const NowPlayingPage(),
                  ),
                  GoRoute(
                    path: 'settings',
                    parentNavigatorKey: rootNavigatorKey,
                    builder: (context, state) => const MusicSettingsPage(),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/servers',
                builder: (context, state) => const ServerListPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsPage(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/search',
        pageBuilder: (context, state) => _cinemaPushPage(
          key: state.pageKey,
          child: const SearchPage(),
        ),
      ),
      GoRoute(
        path: '/reader/:id',
        pageBuilder: (context, state) {
          final id = state.pathParameters['id']!;
          return _cinemaPushPage(
            key: state.pageKey,
            child: ReaderPage(entryId: id),
          );
        },
      ),
      GoRoute(
        path: '/library/:id',
        pageBuilder: (context, state) {
          final id = state.pathParameters['id']!;
          final name = state.uri.queryParameters['name'] ?? '媒体库';
          return _cinemaPushPage(
            key: state.pageKey,
            child: LibraryPage(libraryId: id, libraryName: name),
          );
        },
      ),
      GoRoute(
        path: '/item/:id',
        pageBuilder: (context, state) {
          final id = state.pathParameters['id']!;
          return _cinemaPushPage(
            key: state.pageKey,
            child: ItemDetailPage(itemId: id),
          );
        },
      ),
      GoRoute(
        path: '/player/:id',
        pageBuilder: (context, state) {
          final id = state.pathParameters['id']!;
          final extra = state.extra;
          final child = extra is Map<String, dynamic>
              ? PlayerPage(
                  itemId: id,
                  initialItem: extra['item'],
                  startPositionTicks: extra['startTicks'] as int?,
                )
              : PlayerPage(itemId: id);
          return _cinemaBlackFadePage(key: state.pageKey, child: child);
        },
      ),
    ],
  );
});

/// 影院级子页面转场：轻微缩放 + 柔和淡入，告别生硬切屏。
Page<void> _cinemaPushPage({required LocalKey key, required Widget child}) {
  return CustomTransitionPage<void>(
    key: key,
    child: child,
    transitionDuration: const Duration(milliseconds: 280),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.965, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// 播放器影院黑场转场：直接从纯黑渐显，避免白闪或侧滑割裂感。
Page<void> _cinemaBlackFadePage({
  required LocalKey key,
  required Widget child,
}) {
  return CustomTransitionPage<void>(
    key: key,
    child: child,
    opaque: true,
    transitionDuration: const Duration(milliseconds: 260),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      return ColoredBox(
        color: Colors.black,
        child: FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: Curves.easeOut,
            reverseCurve: Curves.easeIn,
          ),
          child: child,
        ),
      );
    },
  );
}

class AdaptiveScaffold extends ConsumerWidget {
  final StatefulNavigationShell navigationShell;

  const AdaptiveScaffold({super.key, required this.navigationShell});

  static const _destinations = _navDestinations;

  void _onTap(int index) {
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeServer = ref.watch(activeServerProvider);
    // 仅首页使用当前 Hero 影片海报作为动态背景，其他页面保持干净统一的午夜磨砂画布
    final ambientUrl = navigationShell.currentIndex == 0
        ? ref.watch(ambientBackdropUrlProvider)
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final formFactor = resolveDeviceFormFactor(
          size: constraints.biggest,
          isTv: DeviceForm.isTvPlatform,
        );

        // Android TV / 10-foot 客厅模式：Infuse tvOS 同款顶部居中悬浮毛玻璃胶囊导航栏
        if (formFactor == DeviceFormFactor.tv) {
          return Scaffold(
            body: Stack(
              children: [
                Positioned.fill(child: AmbientBackdrop(imageUrl: ambientUrl)),
                Positioned.fill(child: navigationShell),
                Positioned(
                  top: 22,
                  left: 48,
                  right: 48,
                  child: SafeArea(
                    bottom: false,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: _TvTopNavBar(
                        currentIndex: navigationShell.currentIndex,
                        onTap: _onTap,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }

        final isWide = formFactor != DeviceFormFactor.mobilePortrait;
        if (isWide) {
          final showExpanded = constraints.maxWidth >= 1040;
          final compactHeight = formFactor == DeviceFormFactor.mobileLandscape;
          final leftInset = MediaQuery.paddingOf(context).left;
          final sidebarInnerWidth = showExpanded ? 216.0 : 82.0;
          return Scaffold(
            body: Stack(
              children: [
                Positioned.fill(child: AmbientBackdrop(imageUrl: ambientUrl)),
                Row(
                  children: [
                    ClipRect(
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          width: sidebarInnerWidth + leftInset,
                          decoration: const BoxDecoration(
                            color: Color(0x88101624),
                            border: Border(
                              right: BorderSide(
                                color: AppTheme.border,
                                width: 0.8,
                              ),
                            ),
                          ),
                  child: SafeArea(
                    right: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            showExpanded ? 20 : 0,
                            compactHeight ? 10 : 20,
                            showExpanded ? 16 : 0,
                            compactHeight ? 10 : 24,
                          ),
                          child: Row(
                            mainAxisAlignment: showExpanded
                                ? MainAxisAlignment.start
                                : MainAxisAlignment.center,
                            children: [
                              if (showExpanded)
                                Image.asset(
                                  'assets/branding/logo_lockup_transparent.png',
                                  height: compactHeight ? 32 : 40,
                                  fit: BoxFit.contain,
                                )
                              else
                                Container(
                                  width: compactHeight ? 32 : 38,
                                  height: compactHeight ? 32 : 38,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(11),
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppTheme.primary
                                            .withValues(alpha: 0.35),
                                        blurRadius: 14,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(11),
                                    child: Image.asset(
                                      'assets/branding/logo_mark.png',
                                      width: compactHeight ? 32 : 38,
                                      height: compactHeight ? 32 : 38,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: SingleChildScrollView(
                            child: Column(
                              children: [
                                for (var i = 0; i < _destinations.length; i++)
                                  _SidebarItem(
                                    icon: navigationShell.currentIndex == i
                                        ? _destinations[i].selectedIcon
                                        : _destinations[i].icon,
                                    label: _destinations[i].label,
                                    selected: navigationShell.currentIndex == i,
                                    expanded: showExpanded,
                                    onTap: () => _onTap(i),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (!compactHeight)
                          MusicMiniPlayer(
                            sidebar: true,
                            expanded: showExpanded,
                          ),
                        if (activeServer != null)
                          Padding(
                            padding: EdgeInsets.all(compactHeight ? 8 : 12),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _onTap(3),
                              child: Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: showExpanded ? 12 : 0,
                                  vertical: compactHeight ? 8 : 10,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.surfaceHigh,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: AppTheme.border,
                                    width: 0.8,
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: showExpanded
                                      ? MainAxisAlignment.start
                                      : MainAxisAlignment.center,
                                  children: [
                                    Container(
                                      width: 8,
                                      height: 8,
                                      decoration: const BoxDecoration(
                                        color: AppTheme.success,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    if (showExpanded) ...[
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          activeServer.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: AppTheme.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                        ),
                      ),
                    ),
                    Expanded(child: navigationShell),
                  ],
                ),
              ],
            ),
          );
        }

        // 移动端沉浸式毛玻璃底栏（漂浮在动态电影光影画布上）
        return Scaffold(
          extendBody: true,
          body: Stack(
            children: [
              Positioned.fill(child: AmbientBackdrop(imageUrl: ambientUrl)),
              Positioned.fill(child: navigationShell),
            ],
          ),
          bottomNavigationBar: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const MusicMiniPlayer(),
              _MobileTabBar(
                currentIndex: navigationShell.currentIndex,
                onTap: _onTap,
              ),
            ],
          ),
        );
      },
    );
  }
}

const _navDestinations = [
  (
    icon: Icons.home_outlined,
    selectedIcon: Icons.home_rounded,
    label: '首页',
  ),
  (
    icon: Icons.auto_stories_outlined,
    selectedIcon: Icons.auto_stories_rounded,
    label: '书架',
  ),
  (
    icon: Icons.library_music_outlined,
    selectedIcon: Icons.library_music_rounded,
    label: '音乐',
  ),
  (
    icon: Icons.dns_outlined,
    selectedIcon: Icons.dns_rounded,
    label: '服务器',
  ),
  (
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings_rounded,
    label: '设置',
  ),
];

/// Infuse / iOS 风格悬浮毛玻璃胶囊导航岛（Floating Glass Pill）
class _MobileTabBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const _MobileTabBar({required this.currentIndex, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottomMargin = bottomInset > 0 ? bottomInset : 10.0;
    const pillHeight = 58.0;
    const count = 5;

    return Padding(
      padding: EdgeInsets.fromLTRB(14, 0, 14, bottomMargin),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.52),
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
            child: Container(
              height: pillHeight,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: const Color(0xCC0D1017),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.14),
                  width: 0.8,
                ),
              ),
              foregroundDecoration: BoxDecoration(
                gradient: AppTheme.glassHighlightGradient,
                borderRadius: BorderRadius.circular(999),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final itemWidth = constraints.maxWidth / count;
                  return Stack(
                    children: [
                      // 弹性滑动的选中胶囊高光背景
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOutCubic,
                        left: currentIndex * itemWidth,
                        top: 0,
                        bottom: 0,
                        width: itemWidth,
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppTheme.primary.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: AppTheme.primary.withValues(alpha: 0.36),
                              width: 0.7,
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          for (var i = 0; i < _navDestinations.length; i++)
                            Expanded(
                              child: _TabItem(
                                icon: _navDestinations[i].icon,
                                selectedIcon: _navDestinations[i].selectedIcon,
                                label: _navDestinations[i].label,
                                selected: currentIndex == i,
                                onTap: () {
                                  if (currentIndex == i) return;
                                  HapticFeedback.selectionClick();
                                  onTap(i);
                                },
                              ),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TabItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppTheme.primary : AppTheme.textTertiary;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: 34,
        highlightShape: BoxShape.circle,
        splashColor: AppTheme.primary.withValues(alpha: 0.12),
        highlightColor: Colors.transparent,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: selected
                    ? [
                        BoxShadow(
                          color: AppTheme.primary.withValues(alpha: 0.28),
                          blurRadius: 14,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.94, end: selected ? 1.0 : 0.94),
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                builder: (context, scale, child) =>
                    Transform.scale(scale: scale, child: child),
                child: Icon(
                  selected ? selectedIcon : icon,
                  size: 23,
                  color: color,
                ),
              ),
            ),
            const SizedBox(height: 2),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 180),
              style: TextStyle(
                fontSize: 10.5,
                height: 1.15,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: color,
                letterSpacing: 0.1,
              ),
              child: Text(label),
            ),
          ],
        ),
      ),
    );
  }
}

class _TvTopNavBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const _TvTopNavBar({required this.currentIndex, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 28,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xBA0D1017),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.16),
                width: 0.8,
              ),
            ),
            foregroundDecoration: BoxDecoration(
              gradient: AppTheme.glassHighlightGradient,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < _navDestinations.length; i++)
                  _TvNavPillItem(
                    icon: currentIndex == i
                        ? _navDestinations[i].selectedIcon
                        : _navDestinations[i].icon,
                    label: _navDestinations[i].label,
                    selected: currentIndex == i,
                    onTap: () => onTap(i),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TvNavPillItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TvNavPillItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      onActivate: onTap,
      autoScroll: false,
      builder: (context, focused) {
        final fg = selected
            ? (focused ? const Color(0xFF1A0900) : AppTheme.primary)
            : (focused ? Colors.white : AppTheme.textSecondary);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedScale(
            scale: focused ? 1.06 : 1.0,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
              decoration: BoxDecoration(
                gradient: selected && focused ? AppTheme.brandGradient : null,
                color: selected && focused
                    ? null
                    : (selected
                        ? AppTheme.primary.withValues(alpha: 0.2)
                        : (focused
                            ? Colors.white.withValues(alpha: 0.14)
                            : Colors.transparent)),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: focused
                      ? AppTheme.primary
                      : (selected
                          ? AppTheme.primary.withValues(alpha: 0.36)
                          : Colors.transparent),
                  width: focused ? 1.6 : 0.8,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 19, color: fg),
                  const SizedBox(width: 7),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight:
                          selected || focused ? FontWeight.w700 : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SidebarItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool expanded;
  final VoidCallback onTap;

  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.expanded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: expanded ? 12 : 14,
        vertical: 3,
      ),
      child: TvFocusable(
        onActivate: onTap,
        builder: (context, focused) {
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: EdgeInsets.symmetric(
                horizontal: expanded ? 14 : 0,
                vertical: 11,
              ),
              decoration: BoxDecoration(
                color: selected
                    ? AppTheme.primary.withValues(alpha: 0.16)
                    : (focused
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.transparent),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: focused
                      ? AppTheme.primary
                      : (selected
                          ? AppTheme.primary.withValues(alpha: 0.35)
                          : Colors.transparent),
                  width: focused ? 1.6 : 0.8,
                ),
              ),
              child: Row(
                mainAxisAlignment:
                    expanded ? MainAxisAlignment.start : MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 21,
                    color: selected || focused
                        ? AppTheme.primary
                        : AppTheme.textSecondary,
                  ),
                  if (expanded) ...[
                    const SizedBox(width: 12),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: selected || focused
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected || focused
                            ? Colors.white
                            : AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
