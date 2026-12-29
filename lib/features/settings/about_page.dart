import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'settings_widgets.dart';

/// 关于子页面：品牌标识、版本信息与第三方声明。
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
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
                  const Text(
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
            const SettingsGroupDivider(),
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
    );
  }
}
