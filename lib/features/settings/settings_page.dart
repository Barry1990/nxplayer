import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../data/baidupan/baidu_pan_provider.dart';
import '../../data/scraping/tmdb_config.dart';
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
    final tmdbConfig = ref.watch(tmdbConfigProvider);
    final tmdbSettings = ref.watch(tmdbSettingsProvider);
    final scrapeStatus = ref.watch(scrapeStatusProvider);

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
              const _SectionTitle('刮削与元数据'),
              _SettingsGroup(
                children: [
                  _SettingsTile(
                    icon: Icons.movie_filter_rounded,
                    iconColor: AppTheme.primary,
                    title: 'TMDB API Key',
                    subtitle: tmdbConfig.isConfigured
                        ? (tmdbSettings.apiKey.trim().isEmpty &&
                                tmdbConfig.apiKeyFromEnv
                            ? '已通过构建配置注入，将自动刮削海报、简介、评分与演员'
                            : '已配置，将自动刮削海报、简介、评分与演员')
                        : '未配置：填写免费的 TMDB API Key 后自动获取海报、简介、评分与演员',
                    trailing: _ValueTrailing(
                      tmdbConfig.isConfigured ? '已配置' : '未配置',
                    ),
                    onTap: () => _editTmdbKey(context, ref, tmdbConfig),
                  ),
                  const _GroupDivider(indent: 16),
                  _SettingsTile(
                    icon: Icons.cloud_sync_rounded,
                    title: '重新刮削全部',
                    subtitle: scrapeStatus.running
                        ? _scrapeProgressText(scrapeStatus)
                        : '按当前配置重新匹配全部影片与剧集（覆盖现有刮削结果）',
                    trailing: scrapeStatus.running
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : null,
                    onTap: () => _rescrapeAll(context, ref),
                  ),
                  const _GroupDivider(indent: 16),
                  _SettingsTile(
                    icon: Icons.tune_rounded,
                    title: 'TMDB 接口与图片域名',
                    subtitle:
                        '${tmdbConfig.normalizedApiBase}\n${tmdbConfig.normalizedImageBase}',
                    onTap: () => _editTmdbEndpoints(context, ref, tmdbConfig),
                  ),
                  const _GroupDivider(indent: 16),
                  _SettingsTile(
                    icon: Icons.delete_outline_rounded,
                    title: '清除刮削缓存',
                    subtitle: '删除已抓取的海报、简介与演员缓存，下次访问时重新刮削',
                    onTap: () => _clearScrapeCache(context, ref),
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
                  const _GroupDivider(indent: 16),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(14, 12, 14, 13),
                    child: Text(
                      '影片元数据与图片由 TMDB（The Movie Database）提供。本产品使用 TMDB API，但未获 TMDB 认可或认证。',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: AppTheme.textTertiary,
                      ),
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

  String _scrapeProgressText(ScrapeStatus status) {
    if (status.total <= 0) return '正在准备刮削…';
    final current = (status.currentTitle ?? '').trim();
    final suffix = current.isEmpty ? '' : ' · $current';
    return '正在刮削 ${status.done}/${status.total}（匹配 ${status.matched}，未识别 ${status.notFound}）$suffix';
  }

  Future<void> _editTmdbKey(
    BuildContext context,
    WidgetRef ref,
    TmdbConfig config,
  ) async {
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => _TmdbKeySheet(
        initialValue: ref.read(tmdbSettingsProvider).apiKey,
        envConfigured: config.apiKeyFromEnv,
      ),
    );
    if (result == null) return;
    await ref.read(tmdbSettingsProvider.notifier).update(apiKey: result);
    if (!context.mounted) return;
    ref.invalidate(homeFeedProvider);
    final enabled = ref.read(tmdbConfigProvider).isConfigured;
    if (enabled) {
      final controller = ref.read(scrapeStatusProvider.notifier);
      Future<void>.microtask(() => unawaited(controller.ensureScraped()));
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          enabled ? 'TMDB API Key 已保存，即将自动开始刮削' : '已清除 TMDB API Key',
        ),
      ),
    );
  }

  Future<void> _editTmdbEndpoints(
    BuildContext context,
    WidgetRef ref,
    TmdbConfig config,
  ) async {
    final result = await showModalBottomSheet<({String apiBase, String imageBase})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (context) => _TmdbEndpointSheet(
        apiBase: config.normalizedApiBase,
        imageBase: config.normalizedImageBase,
      ),
    );
    if (result == null) return;
    await ref.read(tmdbSettingsProvider.notifier).update(
          apiBase: result.apiBase,
          imageBase: result.imageBase,
        );
    if (!context.mounted) return;
    ref.invalidate(homeFeedProvider);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('TMDB 接口域名已更新')),
    );
  }

  Future<void> _rescrapeAll(BuildContext context, WidgetRef ref) async {
    if (!ref.read(tmdbConfigProvider).isConfigured) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先填写 TMDB API Key')),
      );
      return;
    }
    final provider = ref.read(mediaServerProvider);
    if (provider is! BaiduPanProvider) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前媒体源不支持 TMDB 刮削')),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('重新刮削全部？'),
        content: const Text('将重新搜索匹配全部影片与剧集，并覆盖已缓存的刮削结果（手动设置不受影响）。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('开始刮削'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    unawaited(ref.read(scrapeStatusProvider.notifier).ensureScraped(force: true));
  }

  Future<void> _clearScrapeCache(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清除刮削缓存？'),
        content: const Text('将移除已保存的海报、简介、评分与演员信息，已配置 TMDB 时下次访问会重新刮削。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final server = ref.read(activeServerProvider);
    if (server == null) return;
    await ref.read(localStorageProvider).clearScrapeCache(server.id);
    ref.invalidate(mediaServerProvider);
    ref.invalidate(homeFeedProvider);
    ref.invalidate(itemDetailProvider);
    ref.invalidate(seasonsProvider);
    ref.invalidate(episodesProvider);
    ref.invalidate(similarItemsProvider);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已清除刮削缓存')),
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

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 4,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(99),
      ),
    );
  }
}

class _SheetFrame extends StatelessWidget {
  const _SheetFrame({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 0, 12, 10 + bottomInset),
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
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 10),
                  const Center(child: _SheetHandle()),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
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
                  const Divider(height: 1, color: AppTheme.border),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
                    child: child,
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

class _TmdbKeySheet extends StatefulWidget {
  const _TmdbKeySheet({
    required this.initialValue,
    required this.envConfigured,
  });

  final String initialValue;
  final bool envConfigured;

  @override
  State<_TmdbKeySheet> createState() => _TmdbKeySheetState();
}

class _TmdbKeySheetState extends State<_TmdbKeySheet> {
  late final TextEditingController _controller;
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetFrame(
      title: 'TMDB API Key',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            obscureText: _obscure,
            style: const TextStyle(
              fontSize: 14.5,
              color: AppTheme.textPrimary,
            ),
            decoration: InputDecoration(
              hintText: '粘贴 v3 API Key 或 v4 Read Access Token',
              hintStyle: const TextStyle(
                fontSize: 14,
                color: AppTheme.textTertiary,
              ),
              filled: true,
              fillColor: AppTheme.surfaceHigh,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 13,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure
                      ? Icons.visibility_off_rounded
                      : Icons.visibility_rounded,
                  size: 20,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            widget.envConfigured
                ? '构建时已注入 TMDB_API_KEY；此处留空则继续使用构建配置。'
                : '在 themoviedb.org 免费申请 API Key 后粘贴到这里，配置完成会自动开始刮削。',
            style: const TextStyle(
              fontSize: 12,
              height: 1.45,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              if (_controller.text.trim().isNotEmpty ||
                  widget.initialValue.trim().isNotEmpty)
                TextButton(
                  onPressed: () => Navigator.of(context).pop(''),
                  child: const Text(
                    '清除',
                    style: TextStyle(color: AppTheme.danger),
                  ),
                ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text(
                  '取消',
                  style: TextStyle(color: AppTheme.textSecondary),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () =>
                    Navigator.of(context).pop(_controller.text.trim()),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                ),
                child: const Text('保存'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TmdbEndpointSheet extends StatefulWidget {
  const _TmdbEndpointSheet({
    required this.apiBase,
    required this.imageBase,
  });

  final String apiBase;
  final String imageBase;

  @override
  State<_TmdbEndpointSheet> createState() => _TmdbEndpointSheetState();
}

class _TmdbEndpointSheetState extends State<_TmdbEndpointSheet> {
  late final TextEditingController _apiController;
  late final TextEditingController _imageController;

  @override
  void initState() {
    super.initState();
    _apiController = TextEditingController(text: widget.apiBase);
    _imageController = TextEditingController(text: widget.imageBase);
  }

  @override
  void dispose() {
    _apiController.dispose();
    _imageController.dispose();
    super.dispose();
  }

  static String _normalized(String value, String defaultBase) {
    var v = value.trim();
    while (v.endsWith('/')) {
      v = v.substring(0, v.length - 1);
    }
    if (v.isEmpty) return '';
    return v == defaultBase ? '' : v;
  }

  void _save() {
    Navigator.of(context).pop((
      apiBase: _normalized(_apiController.text, TmdbConfig.defaultApiBase),
      imageBase: _normalized(
        _imageController.text,
        TmdbConfig.defaultImageBase,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return _SheetFrame(
      title: 'TMDB 接口与图片域名',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _endpointField(
            label: 'API 域名',
            hint: TmdbConfig.defaultApiBase,
            controller: _apiController,
          ),
          const SizedBox(height: 14),
          _endpointField(
            label: '图片域名',
            hint: TmdbConfig.defaultImageBase,
            controller: _imageController,
          ),
          const SizedBox(height: 10),
          const Text(
            '默认直连 api.tmdb.org 与 image.tmdb.org；如需反代可填写自定义域名，留空恢复默认。',
            style: TextStyle(
              fontSize: 12,
              height: 1.45,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(
                  (apiBase: '', imageBase: ''),
                ),
                child: const Text(
                  '恢复默认域名',
                  style: TextStyle(color: AppTheme.textSecondary),
                ),
              ),
              const Spacer(),
              FilledButton(
                onPressed: _save,
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  foregroundColor: Colors.white,
                ),
                child: const Text('保存'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _endpointField({
    required String label,
    required String hint,
    required TextEditingController controller,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 7),
        TextField(
          controller: controller,
          keyboardType: TextInputType.url,
          autocorrect: false,
          style: const TextStyle(fontSize: 14, color: AppTheme.textPrimary),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(
              fontSize: 13,
              color: AppTheme.textTertiary,
            ),
            filled: true,
            fillColor: AppTheme.surfaceHigh,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ],
    );
  }
}
