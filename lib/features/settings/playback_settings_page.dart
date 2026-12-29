import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/player_settings.dart';
import '../app_providers.dart';
import 'settings_widgets.dart';

/// 播放设置摘要用的短标签。
String hwDecModeShortLabel(HwDecMode mode) {
  switch (mode) {
    case HwDecMode.autoSafe:
      return '硬解直出';
    case HwDecMode.autoCopySafe:
      return '硬解兼容';
    case HwDecMode.software:
      return '软解';
  }
}

/// 播放设置子页面：播放内核硬解码、网络预读缓存与默认倍速。
class PlaybackSettingsPage extends ConsumerWidget {
  const PlaybackSettingsPage({super.key});

  Future<void> _pickCacheSize(
    BuildContext context,
    WidgetRef ref,
    int current,
  ) async {
    final picked = await showSettingsOptionPicker<int>(
      context: context,
      title: '网络预读缓存大小',
      selected: current,
      options: [
        for (final mb in PlayerSettings.availableCacheSizesMb)
          (
            value: mb,
            label: '$mb MB',
            subtitle: mb >= 128
                ? '适合高码率 4K / 公网串流'
                : (mb >= 64 ? '平衡流畅度与内存占用' : '节省内存，适合低码率'),
          ),
      ],
    );
    if (picked != null && picked != current) {
      await ref.read(playerSettingsProvider.notifier).updateCacheSizeMb(picked);
    }
  }

  Future<void> _pickSpeed(
    BuildContext context,
    WidgetRef ref,
    double current,
  ) async {
    final picked = await showSettingsOptionPicker<double>(
      context: context,
      title: '默认播放倍速',
      selected: current,
      options: [
        for (final speed in PlayerSettings.availableSpeeds)
          (
            value: speed,
            label: '${speed}x',
            subtitle: speed == 1.0 ? '标准速度' : null,
          ),
      ],
    );
    if (picked != null && picked != current) {
      await ref.read(playerSettingsProvider.notifier).updateDefaultSpeed(picked);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(playerSettingsProvider);

    return SettingsSubPage(
      title: '播放设置',
      children: [
        const SettingsSectionTitle('播放内核与硬解码'),
        SettingsGroup(
          children: [
            for (var i = 0; i < HwDecMode.values.length; i++) ...[
              _HwDecTile(
                mode: HwDecMode.values[i],
                selected: settings.hwDecMode == HwDecMode.values[i],
                onTap: () => ref
                    .read(playerSettingsProvider.notifier)
                    .updateHwDecMode(HwDecMode.values[i]),
              ),
              if (i < HwDecMode.values.length - 1)
                const SettingsGroupDivider(),
            ],
          ],
        ),
        const SizedBox(height: 22),
        const SettingsSectionTitle('缓冲与倍速'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.sd_storage_outlined,
              title: '网络预读缓存大小',
              subtitle: '公网高码率 4K 建议调至 128 MB 以上',
              onTap: () => _pickCacheSize(context, ref, settings.cacheSizeMb),
              trailing: SettingsValueTrailing('${settings.cacheSizeMb} MB'),
            ),
            const SettingsGroupDivider(),
            SettingsTile(
              icon: Icons.speed_rounded,
              title: '默认播放倍速',
              subtitle: '新打开的视频将按此倍速播放',
              onTap: () => _pickSpeed(context, ref, settings.defaultSpeed),
              trailing: SettingsValueTrailing('${settings.defaultSpeed}x'),
            ),
          ],
        ),
      ],
    );
  }
}

class _HwDecTile extends StatelessWidget {
  final HwDecMode mode;
  final bool selected;
  final VoidCallback onTap;

  const _HwDecTile({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  IconData _iconFor(HwDecMode mode) {
    switch (mode) {
      case HwDecMode.autoSafe:
        return Icons.memory_rounded;
      case HwDecMode.autoCopySafe:
        return Icons.tune_rounded;
      case HwDecMode.software:
        return Icons.developer_board_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = selected ? AppTheme.primary : AppTheme.textSecondary;
    return InkWell(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        color: selected
            ? AppTheme.primary.withValues(alpha: 0.06)
            : Colors.transparent,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(_iconFor(mode), size: 18, color: accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    mode.label,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: selected ? Colors.white : AppTheme.textPrimary,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    mode.description,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Icon(
                selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                size: 20,
                color: selected ? AppTheme.primary : AppTheme.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
