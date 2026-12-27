import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../data/emby/emby_provider.dart';
import '../../domain/models/server_config.dart';
import '../app_providers.dart';

class ServerListPage extends ConsumerWidget {
  const ServerListPage({super.key});

  Future<void> _openAddDialog(BuildContext context, WidgetRef ref,
      {ServerConfig? existing}) async {
    final result = await showDialog<ServerConfig>(
      context: context,
      builder: (context) => _AddEmbyServerDialog(
        existing: existing,
        deviceId: ref.read(deviceIdProvider),
      ),
    );
    if (result == null) return;

    await ref.read(serverListProvider.notifier).upsertServer(result);
    await ref.read(activeServerIdProvider.notifier).selectServer(result.id);
    ref.invalidate(homeFeedProvider);

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已连接至 ${result.name}')),
      );
      context.go('/');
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
        content: Text('确定要移除 "${server.name}" 吗？'),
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
      ref.invalidate(homeFeedProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(serverListProvider);
    final activeServer = ref.watch(activeServerProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('媒体服务器'),
        actions: [
          FilledButton.icon(
            onPressed: () => _openAddDialog(context, ref),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('添加 Emby'),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: servers.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceHigh,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Icon(
                        Icons.dns_outlined,
                        size: 48,
                        color: AppTheme.primary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      '还没有添加媒体服务器',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '先接入你的 Emby 服务器，后续版本将支持 Jellyfin / Plex / WebDAV / SMB',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: () => _openAddDialog(context, ref),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('添加 Emby 服务器'),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 96),
              itemCount: servers.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final server = servers[index];
                final isActive = server.id == activeServer?.id;

                return Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: isActive ? AppTheme.primary : AppTheme.border,
                      width: isActive ? 1.4 : 0.8,
                    ),
                  ),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    leading: CircleAvatar(
                      backgroundColor: isActive
                          ? AppTheme.primary.withValues(alpha: 0.18)
                          : AppTheme.surfaceHigh,
                      child: Icon(
                        Icons.movie_filter_rounded,
                        color: isActive
                            ? AppTheme.primary
                            : AppTheme.textSecondary,
                      ),
                    ),
                    title: Row(
                      children: [
                        Flexible(
                          child: Text(
                            server.name,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceHigh,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            server.type.displayName,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ),
                        if (isActive) ...[
                          const SizedBox(width: 6),
                          const Icon(
                            Icons.check_circle_rounded,
                            size: 16,
                            color: AppTheme.primary,
                          ),
                        ],
                      ],
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '${server.url}\n用户：${server.username}',
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          height: 1.4,
                        ),
                      ),
                    ),
                    isThreeLine: true,
                    onTap: () async {
                      await ref
                          .read(activeServerIdProvider.notifier)
                          .selectServer(server.id);
                      ref.invalidate(homeFeedProvider);
                      if (context.mounted) {
                        context.go('/');
                      }
                    },
                    trailing: PopupMenuButton<String>(
                      onSelected: (value) {
                        if (value == 'edit') {
                          _openAddDialog(context, ref, existing: server);
                        } else if (value == 'delete') {
                          _confirmDelete(context, ref, server);
                        }
                      },
                      itemBuilder: (context) => const [
                        PopupMenuItem(
                          value: 'edit',
                          child: Text('重新登录 / 编辑'),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text('删除服务器'),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _AddEmbyServerDialog extends StatefulWidget {
  final ServerConfig? existing;
  final String deviceId;

  const _AddEmbyServerDialog({
    this.existing,
    required this.deviceId,
  });

  @override
  State<_AddEmbyServerDialog> createState() => _AddEmbyServerDialogState();
}

class _AddEmbyServerDialogState extends State<_AddEmbyServerDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _urlCtrl;
  late final TextEditingController _userCtrl;
  final TextEditingController _passwordCtrl = TextEditingController();

  bool _loading = false;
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

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? '添加 Emby 服务器' : '编辑 Emby 服务器'),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(
                    labelText: '显示名称（可选）',
                    hintText: '例如：家庭 NAS Emby',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _urlCtrl,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: '服务器地址',
                    hintText: 'http://192.168.1.10:8096',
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
                  decoration: const InputDecoration(
                    labelText: '用户名',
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
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: '密码',
                  ),
                  onFieldSubmitted: (_) => _submit(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.danger.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        color: AppTheme.danger,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _loading ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _loading ? null : _submit,
          child: _loading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('连接并登录'),
        ),
      ],
    );
  }
}
