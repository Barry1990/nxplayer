import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/player_settings.dart';
import '../app_providers.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(playerSettingsProvider);
    final activeServer = ref.watch(activeServerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 96),
            children: [
          const _SectionTitle('播放内核与硬解码'),
          Card(
            child: Column(
              children: [
                for (final mode in HwDecMode.values)
                  ListTile(
                    leading: Icon(
                      settings.hwDecMode == mode
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: settings.hwDecMode == mode
                          ? AppTheme.primary
                          : AppTheme.textSecondary,
                    ),
                    title: Text(mode.label),
                    subtitle: Text(
                      mode.description,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    onTap: () => ref
                        .read(playerSettingsProvider.notifier)
                        .updateHwDecMode(mode),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const _SectionTitle('缓冲与倍速'),
          Card(
            child: Column(
              children: [
                ListTile(
                  title: const Text('网络预读缓存大小'),
                  subtitle: const Text(
                    '公网高码率 4K 建议调至 128 MB 以上',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  trailing: DropdownButton<int>(
                    value: settings.cacheSizeMb,
                    underline: const SizedBox.shrink(),
                    items: PlayerSettings.availableCacheSizesMb
                        .map(
                          (mb) => DropdownMenuItem(
                            value: mb,
                            child: Text('$mb MB'),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        ref
                            .read(playerSettingsProvider.notifier)
                            .updateCacheSizeMb(value);
                      }
                    },
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  title: const Text('默认播放倍速'),
                  trailing: DropdownButton<double>(
                    value: settings.defaultSpeed,
                    underline: const SizedBox.shrink(),
                    items: PlayerSettings.availableSpeeds
                        .map(
                          (speed) => DropdownMenuItem(
                            value: speed,
                            child: Text('${speed}x'),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        ref
                            .read(playerSettingsProvider.notifier)
                            .updateDefaultSpeed(value);
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const _SectionTitle('当前媒体服务器'),
          Card(
            child: ListTile(
              leading: const Icon(Icons.dns_outlined, color: AppTheme.primary),
              title: Text(activeServer?.name ?? '未连接服务器'),
              subtitle: Text(
                activeServer != null
                    ? '${activeServer.type.displayName} · ${activeServer.url}'
                    : '点击前往添加或切换服务器',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.go('/servers'),
            ),
          ),
          const SizedBox(height: 18),
          const _SectionTitle('关于'),
          const Card(
            child: ListTile(
              title: Text('nxplayer'),
              subtitle: Text(
                '版本 0.1.0 · Flutter + media_kit (libmpv) 跨平台硬解播放器',
                style: TextStyle(color: AppTheme.textSecondary),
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

class _SectionTitle extends StatelessWidget {
  final String text;

  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppTheme.textSecondary,
        ),
      ),
    );
  }
}
