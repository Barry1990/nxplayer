import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/player_settings.dart';
import '../app_providers.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  Future<void> _pickCacheSize(
    BuildContext context,
    WidgetRef ref,
    int current,
  ) async {
    final picked = await _showOptionPicker<int>(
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
    final picked = await _showOptionPicker<double>(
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
    final activeServer = ref.watch(activeServerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 112),
            children: [
              const _SectionTitle('播放内核与硬解码'),
              _SettingsGroup(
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
                      const _GroupDivider(indent: 16),
                  ],
                ],
              ),
              const SizedBox(height: 22),
              const _SectionTitle('缓冲与倍速'),
              _SettingsGroup(
                children: [
                  _SettingsTile(
                    icon: Icons.sd_storage_outlined,
                    title: '网络预读缓存大小',
                    subtitle: '公网高码率 4K 建议调至 128 MB 以上',
                    onTap: () =>
                        _pickCacheSize(context, ref, settings.cacheSizeMb),
                    trailing: _ValueTrailing('${settings.cacheSizeMb} MB'),
                  ),
                  const _GroupDivider(indent: 16),
                  _SettingsTile(
                    icon: Icons.speed_rounded,
                    title: '默认播放倍速',
                    subtitle: '新打开的视频将按此倍速播放',
                    onTap: () =>
                        _pickSpeed(context, ref, settings.defaultSpeed),
                    trailing: _ValueTrailing('${settings.defaultSpeed}x'),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              const _SectionTitle('当前媒体服务器'),
              _SettingsGroup(
                children: [
                  _SettingsTile(
                    icon: Icons.dns_rounded,
                    iconColor: AppTheme.primary,
                    title: activeServer?.name ?? '未连接服务器',
                    subtitle: activeServer != null
                        ? '${activeServer.type.displayName} · ${activeServer.url}'
                        : '点击前往添加或切换服务器',
                    onTap: () => context.go('/servers'),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              const _SectionTitle('关于'),
              _SettingsGroup(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                    child: Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            gradient: AppTheme.brandGradient,
                            borderRadius: BorderRadius.circular(13),
                            boxShadow: [
                              BoxShadow(
                                color: AppTheme.primary.withValues(alpha: 0.3),
                                blurRadius: 14,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.play_arrow_rounded,
                            color: Color(0xFF1C0C02),
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 13),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'nxplayer',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.2,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              SizedBox(height: 3),
                              Text(
                                '版本 0.1.0 · Flutter + media_kit (libmpv) 跨平台硬解播放器',
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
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
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;

  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: AppTheme.textTertiary,
        ),
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  final List<Widget> children;

  const _SettingsGroup({required this.children});

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(18);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: radius,
        border: Border.all(color: AppTheme.border, width: 0.8),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Material(
          color: Colors.transparent,
          child: Column(children: children),
        ),
      ),
    );
  }
}

class _GroupDivider extends StatelessWidget {
  final double indent;

  const _GroupDivider({this.indent = 16});

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 0.6,
      indent: indent,
      endIndent: 16,
      color: AppTheme.border,
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData? icon;
  final Color? iconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _SettingsTile({
    this.icon,
    this.iconColor,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = iconColor ?? AppTheme.textSecondary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        child: Row(
          children: [
            if (icon != null) ...[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: accent),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                      height: 1.3,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing!,
            ] else if (onTap != null)
              const Padding(
                padding: EdgeInsets.only(left: 4, right: 2),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 21,
                  color: AppTheme.textTertiary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ValueTrailing extends StatelessWidget {
  final String value;

  const _ValueTrailing(this.value);

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: AppTheme.primarySoft,
          ),
        ),
        const SizedBox(width: 1),
        const Icon(
          Icons.chevron_right_rounded,
          size: 21,
          color: AppTheme.textTertiary,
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
                selected
                    ? Icons.check_circle_rounded
                    : Icons.circle_outlined,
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

typedef _PickerOption<T> = ({T value, String label, String? subtitle});

Future<T?> _showOptionPicker<T>({
  required BuildContext context,
  required String title,
  required T selected,
  required List<_PickerOption<T>> options,
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: Container(
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppTheme.borderStrong, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.5),
                blurRadius: 30,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Material(
              color: Colors.transparent,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: const TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.2,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: AppTheme.border),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final option in options)
                            InkWell(
                              onTap: () =>
                                  Navigator.of(sheetContext).pop(option.value),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 13,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            option.label,
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight:
                                                  option.value == selected
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                              color: option.value == selected
                                                  ? AppTheme.primary
                                                  : AppTheme.textPrimary,
                                            ),
                                          ),
                                          if (option.subtitle != null) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              option.subtitle!,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: AppTheme.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    if (option.value == selected)
                                      const Icon(
                                        Icons.check_rounded,
                                        size: 20,
                                        color: AppTheme.primary,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          const SizedBox(height: 6),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
