import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/app_theme.dart';
import 'app_providers.dart';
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
        builder: (context, state) => const SearchPage(),
      ),
      GoRoute(
        path: '/reader/:id',
        builder: (context, state) {
          final id = state.pathParameters['id']!;
          return ReaderPage(entryId: id);
        },
      ),
      GoRoute(
        path: '/library/:id',
        builder: (context, state) {
          final id = state.pathParameters['id']!;
          final name = state.uri.queryParameters['name'] ?? '媒体库';
          return LibraryPage(libraryId: id, libraryName: name);
        },
      ),
      GoRoute(
        path: '/item/:id',
        builder: (context, state) {
          final id = state.pathParameters['id']!;
          return ItemDetailPage(itemId: id);
        },
      ),
      GoRoute(
        path: '/player/:id',
        builder: (context, state) {
          final id = state.pathParameters['id']!;
          final extra = state.extra;
          if (extra is Map<String, dynamic>) {
            return PlayerPage(
              itemId: id,
              initialItem: extra['item'],
              startPositionTicks: extra['startTicks'] as int?,
            );
          }
          return PlayerPage(itemId: id);
        },
      ),
    ],
  );
});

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

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 720;
        if (isWide) {
          final showExpanded = constraints.maxWidth >= 1040;
          return Scaffold(
            body: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: showExpanded ? 216 : 82,
                  decoration: const BoxDecoration(
                    color: AppTheme.surface,
                    border: Border(
                      right: BorderSide(color: AppTheme.border, width: 0.8),
                    ),
                  ),
                  child: SafeArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            showExpanded ? 20 : 0,
                            20,
                            showExpanded ? 16 : 0,
                            24,
                          ),
                          child: Row(
                            mainAxisAlignment: showExpanded
                                ? MainAxisAlignment.start
                                : MainAxisAlignment.center,
                            children: [
                              if (showExpanded)
                                Image.asset(
                                  'assets/branding/logo_lockup_transparent.png',
                                  height: 40,
                                  fit: BoxFit.contain,
                                )
                              else
                                Container(
                                  width: 38,
                                  height: 38,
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
                                      width: 38,
                                      height: 38,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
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
                        const Spacer(),
                        MusicMiniPlayer(
                          sidebar: true,
                          expanded: showExpanded,
                        ),
                        if (activeServer != null)
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _onTap(3),
                              child: Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: showExpanded ? 12 : 0,
                                  vertical: 10,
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
                Expanded(child: navigationShell),
              ],
            ),
          );
        }

        // 移动端沉浸式毛玻璃底栏
        return Scaffold(
          extendBody: true,
          body: navigationShell,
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

/// Infuse / VidHub 风格沉浸式底部标签栏
class _MobileTabBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const _MobileTabBar({required this.currentIndex, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xE00A0C12),
            border: Border(
              top: BorderSide(
                color: Colors.white.withValues(alpha: 0.07),
                width: 0.6,
              ),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: SizedBox(
              height: 54,
              child: Row(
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
      child: InkWell(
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
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? AppTheme.primary.withValues(alpha: 0.35)
                  : Colors.transparent,
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisAlignment:
                expanded ? MainAxisAlignment.start : MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 21,
                color: selected ? AppTheme.primary : AppTheme.textSecondary,
              ),
              if (expanded) ...[
                const SizedBox(width: 12),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? Colors.white : AppTheme.textSecondary,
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
