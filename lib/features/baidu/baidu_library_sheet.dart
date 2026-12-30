import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/local_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../data/baidupan/baidu_exceptions.dart';
import '../../data/baidupan/baidu_pan_client.dart';
import '../../data/baidupan/baidu_token_manager.dart';
import '../../domain/models/cloud_library.dart';
import '../../domain/models/server_config.dart';
import '../app_providers.dart';

IconData _mediaTypeIcon(CloudMediaType type) {
  switch (type) {
    case CloudMediaType.video:
      return Icons.movie_filter_outlined;
    case CloudMediaType.strm:
      return Icons.link_rounded;
    case CloudMediaType.ebook:
      return Icons.menu_book_rounded;
    case CloudMediaType.music:
      return Icons.music_note_rounded;
    case CloudMediaType.mixed:
      return Icons.folder_copy_outlined;
  }
}

Color _mediaTypeColor(CloudMediaType type) {
  switch (type) {
    case CloudMediaType.video:
      return AppTheme.primarySoft;
    case CloudMediaType.strm:
      return AppTheme.accentGold;
    case CloudMediaType.ebook:
      return AppTheme.accentGold;
    case CloudMediaType.music:
      return AppTheme.success;
    case CloudMediaType.mixed:
      return AppTheme.textSecondary;
  }
}

const List<CloudMediaType> _typeOptions = [
  CloudMediaType.video,
  CloudMediaType.strm,
  CloudMediaType.ebook,
  CloudMediaType.music,
  CloudMediaType.mixed,
];

/// 百度网盘媒体库目录配置：把网盘目录绑定到媒体类型，
/// 扫描时只沿对应目录进行，避免全盘遍历。
///
/// 返回值 `true` 表示用户要求保存后立即重新扫描。
class BaiduLibrarySheet extends ConsumerStatefulWidget {
  final ServerConfig server;

  const BaiduLibrarySheet({super.key, required this.server});

  @override
  ConsumerState<BaiduLibrarySheet> createState() => _BaiduLibrarySheetState();
}

class _BaiduLibrarySheetState extends ConsumerState<BaiduLibrarySheet> {
  static const int _pageLimit = 1000;
  static const int _maxPages = 10;

  late final LocalStorage _storage;
  late final BaiduPanClient _client;

  List<CloudLibrary> _libraries = const [];
  bool _browsing = false;
  bool _saving = false;

  // 目录浏览状态
  late List<String> _roots;
  int _rootIndex = 0;
  String _currentDir = '/';
  List<BaiduCloudFile> _dirs = const [];
  bool _loadingDirs = false;
  String? _browseError;

  @override
  void initState() {
    super.initState();
    _storage = ref.read(localStorageProvider);
    _client = BaiduPanClient(
      tokenManager: BaiduTokenManager(
        serverId: widget.server.id,
        store: ref.read(baiduTokenStoreProvider),
        oauth: ref.read(baiduOAuthProvider),
      ),
    );
    _libraries = _storage.loadCloudLibraries(widget.server.id);
    final roots = normalizeCloudRootPaths(widget.server.authorizedPaths);
    _roots = roots.isEmpty ? const ['/'] : roots;
    _currentDir = _roots.first;
  }

  Future<void> _persist() {
    return _storage.saveCloudLibraries(widget.server.id, _libraries);
  }

  // ---------------------------------------------------------------------------
  // 列表操作
  // ---------------------------------------------------------------------------

  Future<void> _removeLibrary(CloudLibrary library) async {
    setState(() {
      _libraries = [
        for (final lib in _libraries)
          if (lib.path != library.path) lib,
      ];
    });
    await _persist();
  }

  Future<void> _importAuthorized() async {
    final imported = librariesFromAuthorizedPaths(
      widget.server.authorizedPaths,
    );
    if (imported.isEmpty) return;
    final next = normalizeCloudLibraries([..._libraries, ...imported]);
    setState(() => _libraries = next);
    await _persist();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已按目录名从授权目录导入媒体库，可继续调整类型')));
  }

  Future<void> _finish({required bool rescan}) async {
    if (_saving) return;
    setState(() => _saving = true);
    await _persist();
    if (!mounted) return;
    Navigator.of(context).pop(rescan);
  }

  // ---------------------------------------------------------------------------
  // 目录浏览
  // ---------------------------------------------------------------------------

  void _startBrowse() {
    setState(() {
      _browsing = true;
      _rootIndex = 0;
      _currentDir = _roots.first;
      _dirs = const [];
      _browseError = null;
    });
    _loadDirs();
  }

  Future<void> _loadDirs() async {
    final dir = _currentDir;
    setState(() {
      _loadingDirs = true;
      _browseError = null;
    });
    try {
      final result = <BaiduCloudFile>[];
      var start = 0;
      for (var page = 0; page < _maxPages; page++) {
        final entries = await _client.listDir(
          dir,
          start: start,
          limit: _pageLimit,
        );
        result.addAll(entries.where((f) => f.isDir && !_skipEntryDir(f.name)));
        if (entries.length < _pageLimit) break;
        start += _pageLimit;
      }
      result.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      if (!mounted || _currentDir != dir) return;
      setState(() {
        _dirs = result;
        _loadingDirs = false;
      });
    } catch (e) {
      if (!mounted || _currentDir != dir) return;
      setState(() {
        _dirs = const [];
        _loadingDirs = false;
        _browseError = e is BaiduApiException ? e.message : '读取目录失败：$e';
      });
    }
  }

  bool _skipEntryDir(String name) {
    if (name.isEmpty) return true;
    if (name.startsWith('.')) return true;
    return name == '#recycle' ||
        name == '@eaDir' ||
        name == r'$RECYCLE.BIN' ||
        name == r'$$RECYCLE.BIN';
  }

  void _enterDir(BaiduCloudFile dir) {
    final child = dir.path.isNotEmpty
        ? normalizeCloudPath(dir.path)
        : _joinPath(_currentDir, dir.name);
    setState(() => _currentDir = child);
    _loadDirs();
  }

  bool get _canGoUp {
    final root = _roots[_rootIndex];
    return _currentDir != root;
  }

  void _goUp() {
    if (!_canGoUp) return;
    final idx = _currentDir.lastIndexOf('/');
    final parent = idx <= 0 ? '/' : _currentDir.substring(0, idx);
    if (!cloudPathUnderRoot(parent, _roots[_rootIndex])) return;
    setState(() => _currentDir = parent);
    _loadDirs();
  }

  void _selectRoot(int index) {
    if (index == _rootIndex) return;
    setState(() {
      _rootIndex = index;
      _currentDir = _roots[index];
      _dirs = const [];
      _browseError = null;
    });
    _loadDirs();
  }

  Future<void> _bindCurrentDir() async {
    final dir = _currentDir;
    final guessed = dir == '/'
        ? CloudMediaType.mixed
        : guessCloudMediaType(cloudPathBasename(dir));
    final picked = await showModalBottomSheet<CloudMediaType>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => _TypePickerSheet(path: dir, guessed: guessed),
    );
    if (picked == null || !mounted) return;
    await _addLibrary(dir, picked);
  }

  Future<void> _addLibrary(String path, CloudMediaType type) async {
    final normalized = normalizeCloudPath(path);
    final exists = _libraries.any((lib) => lib.path == normalized);
    if (exists) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('该目录已配置，可删除后重新选择类型')));
        setState(() => _browsing = false);
      }
      return;
    }
    final next = normalizeCloudLibraries([
      ..._libraries,
      CloudLibrary(
        name: cloudPathBasename(normalized),
        path: normalized,
        type: type,
      ),
    ]);
    setState(() {
      _libraries = next;
      _browsing = false;
    });
    await _persist();
  }

  static String _joinPath(String dir, String name) {
    if (dir.endsWith('/')) return '$dir$name';
    return '$dir/$name';
  }

  // ---------------------------------------------------------------------------
  // 界面
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final sheetHeight = MediaQuery.sizeOf(context).height * 0.86;
    return Container(
      height: sheetHeight,
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(
          top: BorderSide(color: AppTheme.borderStrong, width: 0.8),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _browsing ? '选择网盘目录' : '媒体库目录',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: _browsing ? '返回列表' : '关闭',
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            _browsing
                                ? Icons.arrow_back_rounded
                                : Icons.close_rounded,
                            size: 21,
                            color: AppTheme.textSecondary,
                          ),
                          onPressed: () {
                            if (_browsing) {
                              setState(() => _browsing = false);
                            } else {
                              Navigator.of(context).pop(false);
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _browsing
                          ? '进入目标文件夹后点击「绑定当前目录」并选择媒体类型'
                          : '为不同类型指定扫描目录：影视只扫影视/混合库，电子书只扫电子书/混合库',
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppTheme.textSecondary,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                ),
              ),
              Expanded(
                child: _browsing ? _buildBrowser() : _buildLibraryList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLibraryList() {
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            children: [
              if (_libraries.isEmpty) ...[
                _buildEmptyHint(),
                const SizedBox(height: 12),
              ],
              for (final lib in _libraries) ...[
                _LibraryTile(library: lib, onRemove: () => _removeLibrary(lib)),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.server.authorizedPaths.isNotEmpty)
                TextButton.icon(
                  onPressed: _importAuthorized,
                  icon: const Icon(Icons.download_done_rounded, size: 18),
                  label: const Text('按目录名从授权目录导入'),
                ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        onPressed: _startBrowse,
                        icon: const Icon(Icons.add_rounded, size: 19),
                        label: const Text('添加目录'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: FilledButton(
                        onPressed: _saving ? null : () => _finish(rescan: true),
                        child: Text(
                          _saving ? '保存中…' : '保存并扫描',
                          style: const TextStyle(fontSize: 15),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyHint() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border, width: 0.8),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline_rounded,
            size: 20,
            color: AppTheme.primarySoft,
          ),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              '尚未配置媒体库，扫描会遍历全部授权目录。\n添加目录并指定类型后，扫描只沿对应目录进行，可显著减少无效请求与限流；目录名称包含「电影 / 剧集」「漫画 / 电子书」「音乐」时会自动推荐类型。',
              style: TextStyle(
                fontSize: 12.5,
                color: AppTheme.textSecondary,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBrowser() {
    return Column(
      children: [
        if (_roots.length > 1)
          SizedBox(
            height: 42,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: _roots.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final root = _roots[index];
                final selected = index == _rootIndex;
                return ChoiceChip(
                  label: Text(
                    root == '/' ? '根目录' : root,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: selected
                          ? AppTheme.primarySoft
                          : AppTheme.textSecondary,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  selected: selected,
                  onSelected: (_) => _selectRoot(index),
                  backgroundColor: AppTheme.surfaceHigh,
                  selectedColor: AppTheme.primary.withValues(alpha: 0.2),
                  side: BorderSide(
                    color: selected
                        ? AppTheme.primary.withValues(alpha: 0.55)
                        : AppTheme.border,
                    width: 0.8,
                  ),
                  showCheckmark: false,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                );
              },
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 20, 4),
          child: Row(
            children: [
              IconButton(
                tooltip: '上一级',
                onPressed: _canGoUp && !_loadingDirs ? _goUp : null,
                icon: const Icon(Icons.arrow_upward_rounded, size: 20),
              ),
              Expanded(
                child: Text(
                  _currentDir,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(child: _buildDirList()),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton(
                    onPressed: () => setState(() => _browsing = false),
                    child: const Text('返回列表'),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: _loadingDirs ? null : _bindCurrentDir,
                    child: const Text('绑定当前目录', style: TextStyle(fontSize: 15)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDirList() {
    if (_loadingDirs) {
      return const Center(
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(strokeWidth: 2.6),
        ),
      );
    }
    final error = _browseError;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 28,
                color: AppTheme.danger,
              ),
              const SizedBox(height: 10),
              Text(
                error,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.danger,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _loadDirs, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    if (_dirs.isEmpty) {
      return const Center(
        child: Text(
          '当前目录没有子文件夹\n可直接点击「绑定当前目录」',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12.5,
            color: AppTheme.textTertiary,
            height: 1.5,
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
      itemCount: _dirs.length,
      separatorBuilder: (_, _) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        final dir = _dirs[index];
        return ListTile(
          dense: true,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          leading: const Icon(
            Icons.folder_outlined,
            size: 22,
            color: AppTheme.primarySoft,
          ),
          title: Text(
            dir.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
          trailing: const Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: AppTheme.textTertiary,
          ),
          onTap: () => _enterDir(dir),
        );
      },
    );
  }
}

class _LibraryTile extends StatelessWidget {
  final CloudLibrary library;
  final VoidCallback onRemove;

  const _LibraryTile({required this.library, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final color = _mediaTypeColor(library.type);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 6, 11),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border, width: 0.8),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(_mediaTypeIcon(library.type), size: 20, color: color),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        library.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        library.type.label,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: color,
                          height: 1.2,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  library.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textTertiary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '移除',
            onPressed: onRemove,
            icon: const Icon(
              Icons.delete_outline_rounded,
              size: 20,
              color: AppTheme.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

class _TypePickerSheet extends StatelessWidget {
  final String path;
  final CloudMediaType guessed;

  const _TypePickerSheet({required this.path, required this.guessed});

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.82;
    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: const BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(
          top: BorderSide(color: AppTheme.borderStrong, width: 0.8),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                '选择媒体类型',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Column(
                    children: [
                      for (final type in _typeOptions) ...[
                        _TypeOptionTile(
                          type: type,
                          recommended: type == guessed,
                          onTap: () => Navigator.of(context).pop(type),
                        ),
                        const SizedBox(height: 9),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TypeOptionTile extends StatelessWidget {
  final CloudMediaType type;
  final bool recommended;
  final VoidCallback onTap;

  const _TypeOptionTile({
    required this.type,
    required this.recommended,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = _mediaTypeColor(type);
    final radius = BorderRadius.circular(15);
    return Material(
      color: AppTheme.surfaceHigh,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: recommended ? color.withValues(alpha: 0.55) : AppTheme.border,
          width: recommended ? 1.1 : 0.8,
        ),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(_mediaTypeIcon(type), size: 19, color: color),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          type.label,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        if (recommended) ...[
                          const SizedBox(width: 7),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '推荐',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: color,
                                height: 1.2,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      type.description,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppTheme.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
