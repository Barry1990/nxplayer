import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/app_logger.dart';
import '../app_providers.dart';
import 'settings_widgets.dart';

/// 关于子页面：品牌标识、动态版本、第三方声明、开源许可与脱敏诊断日志。
class AboutPage extends ConsumerWidget {
  const AboutPage({super.key});

  Future<void> _copyDiagnosticLogs(BuildContext context, String version) async {
    final text = AppLogger.exportText(
      header: 'nxplayer 诊断日志 | 版本 $version | 条数 ${AppLogger.entries.length}',
    );
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制脱敏诊断日志到剪贴板')),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = ref.watch(appVersionProvider).value ?? '1.0.0';
    final logCount = AppLogger.entries.length;

    return SettingsSubPage(
      title: '关于',
      children: [
        SettingsGroup(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Image.asset(
                    'assets/branding/logo_lockup_transparent.png',
                    height: 40,
                    fit: BoxFit.contain,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '版本 $version · Flutter + media_kit (libmpv) 跨平台硬解播放器',
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SettingsGroupDivider(),
            const Padding(
              padding: EdgeInsets.fromLTRB(14, 12, 14, 13),
              child: Text(
                '影片元数据与图片由 TMDB（The Movie Database）提供。本产品使用 TMDB API，但未获 TMDB 认可或认证。\n'
                '音乐歌词与封面补全使用在线公开元数据服务（含 LRCLIB 等），相关权利归原作者与对应平台所有。',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.45,
                  color: AppTheme.textTertiary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        const SettingsSectionTitle('合规与诊断'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.description_outlined,
              title: '开源许可',
              subtitle: '查看第三方开源软件许可声明',
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'nxplayer',
                applicationVersion: version,
              ),
            ),
            const SettingsGroupDivider(),
            SettingsTile(
              icon: Icons.bug_report_outlined,
              title: '复制诊断日志',
              subtitle: '已记录 $logCount 条脱敏日志（已自动隐藏凭据与直链）',
              onTap: () => _copyDiagnosticLogs(context, version),
            ),
          ],
        ),
      ],
    );
  }
}
