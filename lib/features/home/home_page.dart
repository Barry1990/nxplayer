import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/media_item.dart';
import '../app_providers.dart';
import '../widgets/poster_card.dart';

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeServer = ref.watch(activeServerProvider);
    final feedAsync = ref.watch(homeFeedProvider);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Text(
              'nxplayer',
              style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 0.4),
            ),
            if (activeServer != null) ...[
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceHigh,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Text(
                  activeServer.name,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (activeServer != null)
            IconButton(
              tooltip: '刷新',
              onPressed: () => ref.invalidate(homeFeedProvider),
              icon: const Icon(Icons.refresh_rounded),
            ),
          const SizedBox(width: 8),
        ],
      ),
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

                return RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(homeFeedProvider);
                    await ref.read(homeFeedProvider.future);
                  },
                  child: ListView(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    children: [
                      if (feed.resumeItems.isNotEmpty) ...[
                        const _SectionHeader(title: '继续观看'),
                        SizedBox(
                          height: 204,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            itemCount: feed.resumeItems.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 14),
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
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (feed.libraries.isNotEmpty) ...[
                        const _SectionHeader(title: '媒体库'),
                        SizedBox(
                          height: 46,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            itemCount: feed.libraries.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 10),
                            itemBuilder: (context, index) {
                              final lib = feed.libraries[index];
                              return ActionChip(
                                avatar: Icon(
                                  _libraryIcon(lib.collectionType),
                                  size: 18,
                                  color: AppTheme.primary,
                                ),
                                label: Text(lib.name),
                                backgroundColor: AppTheme.surfaceHigh,
                                side: const BorderSide(color: AppTheme.border),
                                onPressed: () {
                                  final encoded =
                                      Uri.encodeQueryComponent(lib.name);
                                  context.push(
                                    '/library/${lib.id}?name=$encoded',
                                  );
                                },
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 20),
                      ],
                      for (final lib in feed.libraries)
                        if ((feed.latestByLibrary[lib.id] ?? const [])
                            .isNotEmpty) ...[
                          _SectionHeader(
                            title: '${lib.name} · 最新添加',
                            actionLabel: '查看全部',
                            onAction: () {
                              final encoded =
                                  Uri.encodeQueryComponent(lib.name);
                              context.push('/library/${lib.id}?name=$encoded');
                            },
                          ),
                          _HorizontalPosterRow(
                            items: feed.latestByLibrary[lib.id]!,
                          ),
                          const SizedBox(height: 18),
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

  IconData _libraryIcon(String collectionType) {
    switch (collectionType.toLowerCase()) {
      case 'movies':
        return Icons.local_movies_outlined;
      case 'tvshows':
        return Icons.tv_rounded;
      case 'music':
        return Icons.music_note_rounded;
      case 'homevideos':
        return Icons.video_library_outlined;
      default:
        return Icons.folder_open_rounded;
    }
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
      padding: const EdgeInsets.fromLTRB(16, 4, 12, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
        ],
      ),
    );
  }
}

class _HorizontalPosterRow extends StatelessWidget {
  final List<MediaItem> items;

  const _HorizontalPosterRow({required this.items});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 264,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, index) {
          final item = items[index];
          return PosterCard(
            width: 138,
            item: item,
            onTap: () => context.push('/item/${item.id}'),
          );
        },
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
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.play_arrow_rounded,
                size: 52,
                color: AppTheme.primary,
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              '欢迎使用 nxplayer',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              '添加你的 Emby 服务器即可开始客户端硬解观影',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 24),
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
