import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/reader_settings.dart';
import '../app_providers.dart';
import '../ebooks/ebook_providers.dart';
import '../music/music_enrichment_providers.dart';
import '../music/music_library_providers.dart';
import '../music/music_settings_page.dart';
import 'about_page.dart';
import 'backup_settings_page.dart';
import 'metadata_settings_page.dart';
import 'playback_settings_page.dart';
import 'reader_settings_page.dart';
import 'settings_widgets.dart';

/// 设置主页：按「播放与阅读 / 服务器与媒体 / 元数据与关于」分组，
/// 点击进入对应子页面进行细项配置。
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  void _push(BuildContext context, Widget page) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(playerSettingsProvider);
    final readerSettings = ref.watch(readerSettingsProvider);
    final activeServer = ref.watch(activeServerProvider);
    final tmdbConfig = ref.watch(tmdbConfigProvider);
    final musicSettings = ref.watch(musicSettingsProvider);
    final musicLibrary = ref.watch(musicLibraryProvider);
    final musicEnrichment = ref.watch(musicEnrichmentProvider);
    final version = ref.watch(appVersionProvider).value ?? '1.0.0';
    final palette = ReaderThemePalette.byIndex(readerSettings.textThemeIndex);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('设置')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 112),
            children: [
              const SettingsSectionTitle('播放与阅读'),
              SettingsGroup(
                children: [
                  SettingsTile(
                    icon: Icons.play_circle_outline_rounded,
                    iconColor: AppTheme.primary,
                    title: '播放设置',
                    subtitle:
                        '${hwDecModeShortLabel(settings.hwDecMode)} · 缓存 ${settings.cacheSizeMb} MB · 默认倍速 ${settings.defaultSpeed}x',
                    onTap: () =>
                        _push(context, const PlaybackSettingsPage()),
                  ),
                  const SettingsGroupDivider(),
                  SettingsTile(
                    icon: Icons.auto_stories_rounded,
                    iconColor: AppTheme.accentGold,
                    title: '阅读设置',
                    subtitle:
                        '排版 ${palette.name} · 字号 ${readerSettings.textFontSize} · 漫画 ${readerSettings.comicMode.label}',
                    onTap: () => _push(context, const ReaderSettingsPage()),
                  ),
                  const SettingsGroupDivider(),
                  SettingsTile(
                    icon: Icons.library_music_rounded,
                    iconColor: AppTheme.primarySoft,
                    title: '音乐设置',
                    subtitle: musicEnrichment.running
                        ? '音乐库 ${musicLibrary.tracks.length} 首 · 正在补全封面与歌词'
                        : '音乐库 ${musicLibrary.tracks.length} 首 · 缓存上限 ${_formatMusicCacheCap(musicSettings.cacheMaxBytes)}',
                    onTap: () => _push(context, const MusicSettingsPage()),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              const SettingsSectionTitle('服务器与媒体'),
              SettingsGroup(
                children: [
                  SettingsTile(
                    icon: Icons.dns_rounded,
                    iconColor: AppTheme.primary,
                    title: activeServer?.name ?? '未连接服务器',
                    subtitle: activeServer != null
                        ? '${activeServer.type.displayName} · ${activeServer.url}'
                        : '前往添加或切换媒体服务器',
                    onTap: () => context.go('/servers'),
                  ),
                ],
              ),
              const SizedBox(height: 22),
              const SettingsSectionTitle('元数据与关于'),
              SettingsGroup(
                children: [
                  SettingsTile(
                    icon: Icons.movie_filter_rounded,
                    iconColor: AppTheme.primary,
                    title: '刮削与元数据',
                    subtitle: tmdbConfig.isConfigured
                        ? 'TMDB 已配置，自动刮削海报、简介、评分与演员'
                        : 'TMDB 未配置，填写 API Key 后自动刮削海报与简介',
                    trailing: SettingsValueTrailing(
                      tmdbConfig.isConfigured ? '已配置' : '未配置',
                    ),
                    onTap: () =>
                        _push(context, const MetadataSettingsPage()),
                  ),
                  const SettingsGroupDivider(),
                  SettingsTile(
                    icon: Icons.backup_outlined,
                    iconColor: AppTheme.accentGold,
                    title: '备份与恢复',
                    subtitle: '导出或恢复配置与进度（不含令牌与 Key）',
                    onTap: () =>
                        _push(context, const BackupSettingsPage()),
                  ),
                  const SettingsGroupDivider(),
                  SettingsTile(
                    icon: Icons.info_outline_rounded,
                    title: '关于',
                    subtitle: '版本 $version · 品牌与第三方声明',
                    onTap: () => _push(context, const AboutPage()),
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

String _formatMusicCacheCap(int bytes) {
  const gb = 1024 * 1024 * 1024;
  if (bytes >= gb && bytes % gb == 0) return '${bytes ~/ gb} GB';
  return '${bytes ~/ (1024 * 1024)} MB';
}
