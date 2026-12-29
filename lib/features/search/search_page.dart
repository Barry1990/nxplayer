import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/media_item.dart';
import '../app_providers.dart';
import '../widgets/poster_card.dart';
import '../widgets/skeleton.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;
  List<MediaItem> _results = [];
  bool _searching = false;
  String? _error;
  String _lastQuery = '';
  List<String> _recentQueries = const [];

  @override
  void initState() {
    super.initState();
    _recentQueries = ref.read(localStorageProvider).loadRecentSearches();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    setState(() {});
    if (trimmed.isEmpty) {
      setState(() {
        _results = [];
        _lastQuery = '';
        _error = null;
        _searching = false;
      });
      return;
    }

    _debounce = Timer(const Duration(milliseconds: 350), () {
      _runSearch(trimmed);
    });
  }

  void _rememberQuery(String query) {
    final updated = [
      query,
      ..._recentQueries.where((q) => q != query),
    ].take(8).toList(growable: false);
    setState(() => _recentQueries = updated);
    ref.read(localStorageProvider).saveRecentSearches(updated);
  }

  void _clearRecent() {
    setState(() => _recentQueries = const []);
    ref.read(localStorageProvider).saveRecentSearches(const []);
  }

  void _submitQuery(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _debounce?.cancel();
    _controller.value = TextEditingValue(
      text: trimmed,
      selection: TextSelection.collapsed(offset: trimmed.length),
    );
    _focusNode.unfocus();
    _runSearch(trimmed);
  }

  Future<void> _runSearch(String query) async {
    final provider = ref.read(mediaServerProvider);
    if (provider == null) return;

    setState(() {
      _searching = true;
      _error = null;
      _lastQuery = query;
    });

    try {
      final items = await provider.searchItems(query: query);
      if (!mounted || query != _lastQuery) return;
      setState(() {
        _results = items;
        _searching = false;
      });
      _rememberQuery(query);
    } catch (e) {
      if (!mounted || query != _lastQuery) return;
      setState(() {
        _error = '$e';
        _searching = false;
      });
    }
  }

  void _openItem(MediaItem item) {
    if (item.type == MediaType.episode) {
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

  @override
  Widget build(BuildContext context) {
    final hasServer = ref.watch(mediaServerProvider) != null;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isMobile = screenWidth < 720;
    final hPad = isMobile ? 20.0 : 24.0;
    final hasQuery = _controller.text.trim().isNotEmpty;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                context.canPop() ? hPad - 14 : hPad,
                10,
                hPad,
                0,
              ),
              child: Row(
                children: [
                  if (context.canPop())
                    IconButton(
                      tooltip: '返回',
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        size: 23,
                        color: AppTheme.textPrimary,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      onPressed: () => context.pop(),
                    ),
                  if (context.canPop()) const SizedBox(width: 4),
                  const Text(
                    '搜索',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 12),
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                enabled: hasServer,
                onChanged: _onQueryChanged,
                onSubmitted: _submitQuery,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: hasServer ? '搜索电影、剧集或单集' : '请先在服务器页连接 Emby',
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    color: AppTheme.textSecondary,
                    size: 21,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  suffixIcon: hasQuery
                      ? IconButton(
                          tooltip: '清除',
                          icon: const Icon(Icons.cancel_rounded, size: 19),
                          color: AppTheme.textTertiary,
                          onPressed: () {
                            _controller.clear();
                            _onQueryChanged('');
                          },
                        )
                      : null,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 13,
                  ),
                ),
                style: const TextStyle(
                  fontSize: 15,
                  color: AppTheme.textPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Expanded(
              child: _buildBody(
                context: context,
                hasServer: hasServer,
                isMobile: isMobile,
                hPad: hPad,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody({
    required BuildContext context,
    required bool hasServer,
    required bool isMobile,
    required double hPad,
  }) {
    if (!hasServer) {
      return const EmptyStateView(
        icon: Icons.dns_outlined,
        title: '尚未连接服务器',
        message: '前往“服务器”标签页添加你的 Emby 服务器后再开始搜索',
      );
    }

    if (_searching) {
      return const Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(strokeWidth: 2.4),
        ),
      );
    }

    if (_error != null) {
      return EmptyStateView(
        icon: Icons.error_outline_rounded,
        title: '搜索失败',
        message: _error,
        actionLabel: '重试',
        onAction: () => _runSearch(_lastQuery),
      );
    }

    if (_lastQuery.isEmpty) {
      if (_recentQueries.isEmpty) {
        return const EmptyStateView(
          icon: Icons.search_rounded,
          title: '搜索你的媒体库',
          message: '输入片名、剧名或演员名称\n即可在整个媒体库中快速定位内容',
        );
      }
      return ListView(
        padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 112),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '最近搜索',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              TextButton(
                onPressed: _clearRecent,
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.textSecondary,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('清空', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 9,
            runSpacing: 9,
            children: [
              for (final query in _recentQueries)
                _RecentChip(
                  label: query,
                  onTap: () => _submitQuery(query),
                  onRemove: () {
                    final updated =
                        _recentQueries.where((q) => q != query).toList();
                    setState(() => _recentQueries = updated);
                    ref.read(localStorageProvider).saveRecentSearches(updated);
                  },
                ),
            ],
          ),
        ],
      );
    }

    if (_results.isEmpty) {
      return EmptyStateView(
        icon: Icons.search_off_rounded,
        title: '没有找到相关内容',
        message: '没有与“$_lastQuery”匹配的结果\n换个关键词试试看',
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 720
            ? (constraints.maxWidth / 150).floor().clamp(4, 8)
            : (constraints.maxWidth >= 520
                ? 4
                : (constraints.maxWidth >= 340 ? 3 : 2));
        final spacing = isMobile ? 12.0 : 16.0;
        final itemWidth =
            (constraints.maxWidth - hPad * 2 - spacing * (cols - 1)) / cols;
        final mainExtent = itemWidth * 1.5 + 44;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(hPad, 2, hPad, 2),
              child: Text(
                '${_results.length} 个结果',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: AppTheme.textTertiary,
                ),
              ),
            ),
            Expanded(
              child: GridView.builder(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 112),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  crossAxisSpacing: spacing,
                  mainAxisSpacing: 16,
                  mainAxisExtent: mainExtent,
                ),
                itemCount: _results.length,
                itemBuilder: (context, index) {
                  final item = _results[index];
                  return PosterCard(
                    item: item,
                    onTap: () => _openItem(item),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RecentChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _RecentChip({
    required this.label,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(13, 8, 6, 8),
        decoration: BoxDecoration(
          color: AppTheme.surfaceHigh,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppTheme.border, width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.history_rounded,
              size: 15,
              color: AppTheme.textTertiary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(width: 2),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onRemove,
              child: const Padding(
                padding: EdgeInsets.all(3),
                child: Icon(
                  Icons.close_rounded,
                  size: 13,
                  color: AppTheme.textTertiary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
