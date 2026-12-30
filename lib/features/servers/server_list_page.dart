import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../data/emby/emby_provider.dart';
import '../../domain/models/cloud_library.dart';
import '../../domain/models/server_config.dart';
import '../app_providers.dart';
import '../baidu/baidu_auth_sheet.dart';
import '../baidu/baidu_library_sheet.dart';
import '../baidu/baidu_scan_sheet.dart';
import '../widgets/glass_surface.dart';
import '../widgets/skeleton.dart';

class ServerListPage extends ConsumerWidget {
  const ServerListPage({super.key});

  void _invalidateCatalog(WidgetRef ref) {
    ref.invalidate(mediaServerProvider);
    ref.invalidate(homeFeedProvider);
    ref.invalidate(itemDetailProvider);
    ref.invalidate(seasonsProvider);
    ref.invalidate(episodesProvider);
    ref.invalidate(similarItemsProvider);
  }

  Future<void> _openAddSheet(BuildContext context, WidgetRef ref,
      {ServerConfig? existing}) async {
    if (existing == null) {
      final type = await showModalBottomSheet<ServerType>(
        context: context,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withValues(alpha: 0.62),
        builder: (context) => const _AddSourceSheet(),
      );
      if (type == null || !context.mounted) return;
      if (type == ServerType.baiduPan) {
        await _openBaiduAuthSheet(context, ref);
        return;
      }
    }

    final result = await showModalBottomSheet<ServerConfig>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => _AddEmbyServerSheet(
        existing: existing,
        deviceId: ref.read(deviceIdProvider),
      ),
    );
    if (result == null) return;

    await ref.read(serverListProvider.notifier).upsertServer(result);
    await ref.read(activeServerIdProvider.notifier).selectServer(result.id);
    ref.invalidate(mediaServerProvider);
    ref.invalidate(homeFeedProvider);

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已连接至 ${result.name}')),
      );
      context.go('/');
    }
  }

  Future<void> _openBaiduAuthSheet(
    BuildContext context,
    WidgetRef ref, {
    ServerConfig? existing,
  }) async {
    final result = await showModalBottomSheet<BaiduAuthResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => BaiduAuthSheet(existing: existing),
    );
    if (result == null || !context.mounted) return;

    await ref.read(serverListProvider.notifier).upsertServer(result.config);
    if (existing == null) {
      await ref
          .read(activeServerIdProvider.notifier)
          .selectServer(result.config.id);
    }
    ref.read(cloudLibraryRevisionProvider.notifier).bump();
    _invalidateCatalog(ref);

    if (!context.mounted) return;
    final message = result.warning ??
        (result.scanned
            ? '已连接 ${result.config.name}，共发现 ${result.totalVideos} 个视频、${result.totalBooks} 本电子书'
            : '已连接 ${result.config.name}');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
    if (existing == null && result.scanned) {
      context.go('/');
    }
  }

  Future<void> _openRescan(
    BuildContext context,
    WidgetRef ref,
    ServerConfig server,
  ) async {
    final outcome = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => BaiduRescanSheet(server: server),
    );
    if (!context.mounted) return;
    if (outcome == true) {
      _invalidateCatalog(ref);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('网盘目录已更新')),
      );
    } else if (outcome == 'reauth') {
      await _openBaiduAuthSheet(context, ref, existing: server);
    }
  }

  Future<void> _openConfigureLibraries(
    BuildContext context,
    WidgetRef ref,
    ServerConfig server,
  ) async {
    final rescan = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => BaiduLibrarySheet(server: server),
    );
    if (!context.mounted) return;
    ref.read(cloudLibraryRevisionProvider.notifier).bump();
    if (rescan == true) {
      await _openRescan(context, ref, server);
    } else {
      _invalidateCatalog(ref);
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    ServerConfig server,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除服务器'),
        content: Text('确定要移除“${server.name}”吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(serverListProvider.notifier).removeServer(server.id);
      ref.invalidate(mediaServerProvider);
      ref.invalidate(homeFeedProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(serverListProvider);
    final activeServer = ref.watch(activeServerProvider);
    ref.watch(cloudLibraryRevisionProvider);
    final storage = ref.read(localStorageProvider);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('媒体服务器'),
        actions: [
          GlassIconButton(
            icon: Icons.add_rounded,
            tooltip: '添加媒体源',
            size: 38,
            primary: true,
            onPressed: () => _openAddSheet(context, ref),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: servers.isEmpty
          ? EmptyStateView(
              icon: Icons.dns_outlined,
              title: '还没有添加媒体源',
              message: '连接 Emby 媒体服务器或授权百度网盘\n即可开始浏览与播放你的影视资源',
              actionLabel: '添加媒体源',
              onAction: () => _openAddSheet(context, ref),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 112),
              itemCount: servers.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final server = servers[index];
                final isActive = server.id == activeServer?.id;
                return _ServerCard(
                  server: server,
                  isActive: isActive,
                  libraries: server.type == ServerType.baiduPan
                      ? storage.loadCloudLibraries(server.id)
                      : const [],
                  onTap: () async {
                    await ref
                        .read(activeServerIdProvider.notifier)
                        .selectServer(server.id);
                    _invalidateCatalog(ref);
                    if (context.mounted) {
                      context.go('/');
                    }
                  },
                  onEdit: server.type == ServerType.baiduPan
                      ? null
                      : () => _openAddSheet(context, ref, existing: server),
                  onRescan: server.type == ServerType.baiduPan
                      ? () => _openRescan(context, ref, server)
                      : null,
                  onConfigureLibraries: server.type == ServerType.baiduPan
                      ? () => _openConfigureLibraries(context, ref, server)
                      : null,
                  onReauth: server.type == ServerType.baiduPan
                      ? () =>
                          _openBaiduAuthSheet(context, ref, existing: server)
                      : null,
                  onDelete: () => _confirmDelete(context, ref, server),
                );
              },
            ),
    );
  }
}

class _ServerCard extends StatelessWidget {
  final ServerConfig server;
  final bool isActive;
  final List<CloudLibrary> libraries;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onRescan;
  final VoidCallback? onReauth;
  final VoidCallback? onConfigureLibraries;
  final VoidCallback onDelete;

  const _ServerCard({
    required this.server,
    required this.isActive,
    this.libraries = const [],
    required this.onTap,
    this.onEdit,
    this.onRescan,
    this.onReauth,
    this.onConfigureLibraries,
    required this.onDelete,
  });

  String _baiduPathSummary() {
    if (libraries.isNotEmpty) {
      final counts = <String, int>{};
      for (final lib in libraries) {
        counts[lib.type.label] = (counts[lib.type.label] ?? 0) + 1;
      }
      final parts = counts.entries.map((e) => '${e.key} ${e.value}').join(' · ');
      return '媒体库：$parts';
    }
    final paths = server.authorizedPaths;
    if (paths.isEmpty) return '未配置媒体库 · 已授权全部目录';
    final shown = paths.take(2).join('、');
    final extra = paths.length > 2 ? ' 等 ${paths.length} 个目录' : '';
    return '未配置媒体库 · 已授权：$shown$extra';
  }

  @override
  Widget build(BuildContext context) {
    final isBaidu = server.type == ServerType.baiduPan;
    final radius = BorderRadius.circular(18);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: isActive
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  AppTheme.primary.withValues(alpha: 0.14),
                  AppTheme.surface,
                ],
              )
            : null,
        color: isActive ? null : AppTheme.surface,
        border: Border.all(
          color: isActive
              ? AppTheme.primary.withValues(alpha: 0.55)
              : AppTheme.border,
          width: isActive ? 1.1 : 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 4, 14),
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      gradient: isActive ? AppTheme.brandGradient : null,
                      color: isActive ? null : AppTheme.surfaceHigh,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      isBaidu
                          ? Icons.cloud_rounded
                          : Icons.movie_filter_rounded,
                      size: 23,
                      color: isActive
                          ? const Color(0xFF1C0C02)
                          : AppTheme.primarySoft,
                    ),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                server.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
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
                                color: AppTheme.surfaceHigh,
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: AppTheme.border,
                                  width: 0.6,
                                ),
                              ),
                              child: Text(
                                server.type.displayName,
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textSecondary,
                                  height: 1.2,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          isBaidu ? _baiduPathSummary() : server.url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            const Icon(
                              Icons.person_outline_rounded,
                              size: 13,
                              color: AppTheme.textTertiary,
                            ),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                server.username,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textTertiary,
                                ),
                              ),
                            ),
                            if (isBaidu && server.isSvip) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.accentGold.withValues(
                                    alpha: 0.16,
                                  ),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: const Text(
                                  'SVIP',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.accentGold,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                            ],
                            if (isActive) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.success.withValues(
                                    alpha: 0.14,
                                  ),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.circle,
                                      size: 6,
                                      color: AppTheme.success,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      '当前连接',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        color: AppTheme.success,
                                        height: 1.2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: '更多操作',
                    color: AppTheme.surfaceHighest,
                    offset: const Offset(0, 40),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: const BorderSide(
                        color: AppTheme.borderStrong,
                        width: 0.8,
                      ),
                    ),
                    icon: const Icon(
                      Icons.more_vert_rounded,
                      size: 20,
                      color: AppTheme.textTertiary,
                    ),
                    onSelected: (value) {
                      if (value == 'rescan') {
                        onRescan?.call();
                      } else if (value == 'libraries') {
                        onConfigureLibraries?.call();
                      } else if (value == 'reauth') {
                        onReauth?.call();
                      } else if (value == 'edit') {
                        onEdit?.call();
                      } else if (value == 'delete') {
                        onDelete();
                      }
                    },
                    itemBuilder: (context) => [
                      if (onRescan != null)
                        const PopupMenuItem(
                          value: 'rescan',
                          height: 42,
                          child: Row(
                            children: [
                              Icon(Icons.refresh_rounded, size: 18),
                              SizedBox(width: 10),
                              Text('重新扫描'),
                            ],
                          ),
                        ),
                      if (onConfigureLibraries != null)
                        const PopupMenuItem(
                          value: 'libraries',
                          height: 42,
                          child: Row(
                            children: [
                              Icon(Icons.folder_copy_outlined, size: 18),
                              SizedBox(width: 10),
                              Text('媒体库目录'),
                            ],
                          ),
                        ),
                      if (onReauth != null)
                        const PopupMenuItem(
                          value: 'reauth',
                          height: 42,
                          child: Row(
                            children: [
                              Icon(Icons.lock_reset_rounded, size: 18),
                              SizedBox(width: 10),
                              Text('重新授权'),
                            ],
                          ),
                        ),
                      if (onEdit != null)
                        const PopupMenuItem(
                          value: 'edit',
                          height: 42,
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined, size: 18),
                              SizedBox(width: 10),
                              Text('重新登录 / 编辑'),
                            ],
                          ),
                        ),
                      const PopupMenuItem(
                        value: 'delete',
                        height: 42,
                        child: Row(
                          children: [
                            Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: AppTheme.danger,
                            ),
                            SizedBox(width: 10),
                            Text(
                              '删除服务器',
                              style: TextStyle(color: AppTheme.danger),
                            ),
                          ],
                        ),
                      ),
                    ],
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

class _AddEmbyServerSheet extends StatefulWidget {
  final ServerConfig? existing;
  final String deviceId;

  const _AddEmbyServerSheet({
    this.existing,
    required this.deviceId,
  });

  @override
  State<_AddEmbyServerSheet> createState() => _AddEmbyServerSheetState();
}

class _AddEmbyServerSheetState extends State<_AddEmbyServerSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _userCtrl;
  final TextEditingController _passwordCtrl = TextEditingController();

  bool _loading = false;
  bool _obscurePassword = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
    _urlCtrl = TextEditingController(text: widget.existing?.url ?? '');
    _userCtrl = TextEditingController(text: widget.existing?.username ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final seedConfig = widget.existing ??
          ServerConfig(
            id: '',
            name: '',
            type: ServerType.emby,
            url: '',
            username: '',
            userId: '',
            accessToken: '',
            createdAt: DateTime.now(),
          );
      final provider = EmbyProvider(
        config: seedConfig,
        deviceId: widget.deviceId,
      );
      final authenticated = await provider.authenticate(
        serverUrl: _urlCtrl.text,
        username: _userCtrl.text,
        password: _passwordCtrl.text,
        displayName: _nameCtrl.text,
      );
      if (mounted) {
        Navigator.of(context).pop(authenticated);
      }
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      String message;
      if (status == 401) {
        message = '用户名或密码错误 (401)';
      } else if (status != null) {
        message = '服务器返回错误 ($status)';
      } else {
        message = '无法连接到服务器，请检查地址与网络：${e.message ?? e.type.name}';
      }
      if (mounted) {
        setState(() {
          _error = message;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '连接失败：$e';
          _loading = false;
        });
      }
    }
  }

  InputDecoration _fieldDecoration({
    required String label,
    required String hint,
    required IconData icon,
    Widget? suffix,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon, size: 19, color: AppTheme.textSecondary),
      prefixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      suffixIcon: suffix,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final isEditing = widget.existing != null;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: const BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
          border: Border(
            top: BorderSide(color: AppTheme.borderStrong, width: 0.8),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
            child: Form(
              key: _formKey,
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
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          isEditing ? '编辑 Emby 服务器' : '添加 Emby 服务器',
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 21,
                          color: AppTheme.textSecondary,
                        ),
                        onPressed:
                            _loading ? null : () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    isEditing
                        ? '更新连接信息并重新验证登录状态'
                        : '连接局域网或公网的 Emby 服务，立即开始流畅观影',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.textSecondary,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 18),
                  TextFormField(
                    controller: _nameCtrl,
                    textInputAction: TextInputAction.next,
                    decoration: _fieldDecoration(
                      label: '显示名称（可选）',
                      hint: '例如：家庭 NAS Emby',
                      icon: Icons.badge_outlined,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _urlCtrl,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                    decoration: _fieldDecoration(
                      label: '服务器地址',
                      hint: 'http://192.168.1.10:8096',
                      icon: Icons.link_rounded,
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return '请输入 Emby 服务器地址';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _userCtrl,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                    decoration: _fieldDecoration(
                      label: '用户名',
                      hint: 'Emby 账户名',
                      icon: Icons.person_outline_rounded,
                    ),
                    validator: (value) {
                      if (value == null || value.trim().isEmpty) {
                        return '请输入用户名';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _passwordCtrl,
                    obscureText: _obscurePassword,
                    textInputAction: TextInputAction.done,
                    decoration: _fieldDecoration(
                      label: '密码',
                      hint: '账户密码',
                      icon: Icons.lock_outline_rounded,
                      suffix: IconButton(
                        tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 19,
                          color: AppTheme.textSecondary,
                        ),
                        onPressed: () => setState(
                          () => _obscurePassword = !_obscurePassword,
                        ),
                      ),
                    ),
                    onFieldSubmitted: (_) => _submit(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.danger.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.danger.withValues(alpha: 0.3),
                          width: 0.7,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.error_outline_rounded,
                            size: 17,
                            color: AppTheme.danger,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(
                                color: AppTheme.danger,
                                fontSize: 12.5,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 50,
                    child: FilledButton(
                      onPressed: _loading ? null : _submit,
                      child: _loading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: Color(0xFF1C0C02),
                              ),
                            )
                          : const Text(
                              '连接并登录',
                              style: TextStyle(fontSize: 15),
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

class _AddSourceSheet extends StatelessWidget {
  const _AddSourceSheet();

  @override
  Widget build(BuildContext context) {
    return Container(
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
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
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
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '添加媒体源',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 21,
                      color: AppTheme.textSecondary,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              const Text(
                '选择要接入的媒体来源',
                style: TextStyle(
                  fontSize: 13,
                  color: AppTheme.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 18),
              _SourceOption(
                icon: Icons.dns_rounded,
                title: 'Emby 服务器',
                subtitle: '连接局域网或公网的 Emby 服务',
                onTap: () => Navigator.of(context).pop(ServerType.emby),
              ),
              const SizedBox(height: 12),
              _SourceOption(
                icon: Icons.cloud_outlined,
                title: '百度网盘',
                subtitle: '通过 OAuth 授权网盘目录，直接播放其中的视频',
                onTap: () => Navigator.of(context).pop(ServerType.baiduPan),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SourceOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Material(
      color: AppTheme.surfaceHigh,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: AppTheme.border, width: 0.8),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 21, color: AppTheme.primarySoft),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12.5,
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
