import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../domain/models/reader_settings.dart';
import '../ebooks/ebook_providers.dart';
import 'settings_widgets.dart';

/// 阅读设置子页面：文字书排版与漫画阅读方式的全局默认值。
class ReaderSettingsPage extends ConsumerWidget {
  const ReaderSettingsPage({super.key});

  Future<void> _pickComicMode(
    BuildContext context,
    WidgetRef ref,
    ComicReadingMode current,
  ) async {
    final picked = await showSettingsOptionPicker<ComicReadingMode>(
      context: context,
      title: '漫画翻页模式',
      selected: current,
      options: const [
        (
          value: ComicReadingMode.horizontal,
          label: '横向翻页',
          subtitle: '左右滑动或点击翻页，适合单页阅读',
        ),
        (
          value: ComicReadingMode.vertical,
          label: '纵向滚动',
          subtitle: '上下连续滚动，适合条漫与长图',
        ),
        (
          value: ComicReadingMode.doublePage,
          label: '双页',
          subtitle: '并排显示两页，从书脊中线翻页',
        ),
      ],
    );
    if (picked != null && picked != current) {
      await ref
          .read(readerSettingsProvider.notifier)
          .update((s) => s.copyWith(comicMode: picked));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(readerSettingsProvider);
    final notifier = ref.read(readerSettingsProvider.notifier);
    final palette = ReaderThemePalette.byIndex(settings.textThemeIndex);

    return SettingsSubPage(
      title: '阅读设置',
      children: [
        const SettingsSectionTitle('文字排版'),
        SettingsGroup(
          children: [
            _ThemeSelector(
              selectedIndex: settings.textThemeIndex,
              onSelected: (index) => notifier.update(
                (s) => s.copyWith(textThemeIndex: index),
              ),
            ),
            const SettingsGroupDivider(),
            _SliderTile(
              icon: Icons.format_size_rounded,
              title: '字号',
              valueText: '${settings.textFontSize}',
              slider: Slider(
                value: settings.textFontSize.toDouble().clamp(14, 30),
                min: 14,
                max: 30,
                divisions: 16,
                onChanged: (v) =>
                    notifier.update((s) => s.copyWith(textFontSize: v.round())),
              ),
            ),
            const SettingsGroupDivider(),
            _SliderTile(
              icon: Icons.format_line_spacing_rounded,
              title: '行距',
              valueText: settings.textLineHeight.toStringAsFixed(1),
              slider: Slider(
                value: settings.textLineHeight.clamp(1.3, 2.4),
                min: 1.3,
                max: 2.4,
                divisions: 11,
                onChanged: (v) => notifier.update(
                  (s) => s.copyWith(textLineHeight: (v * 10).round() / 10),
                ),
              ),
            ),
            const SettingsGroupDivider(),
            SettingsSwitchTile(
              icon: Icons.text_fields_rounded,
              title: '衬线字体',
              subtitle: '正文使用衬线字形，更接近纸质书排版',
              value: settings.textSerif,
              onChanged: (v) =>
                  notifier.update((s) => s.copyWith(textSerif: v)),
            ),
          ],
        ),
        const SizedBox(height: 22),
        const SettingsSectionTitle('漫画阅读'),
        SettingsGroup(
          children: [
            SettingsTile(
              icon: Icons.menu_book_rounded,
              title: '翻页模式',
              subtitle: '横向翻页 / 纵向滚动 / 双页',
              trailing: SettingsValueTrailing(settings.comicMode.label),
              onTap: () =>
                  _pickComicMode(context, ref, settings.comicMode),
            ),
            const SettingsGroupDivider(),
            SettingsSwitchTile(
              icon: Icons.auto_stories_rounded,
              title: '翻书页动画',
              subtitle: '横向与双页翻页时使用 3D 翻书页效果',
              value: settings.comicPageFlip,
              onChanged: (v) =>
                  notifier.update((s) => s.copyWith(comicPageFlip: v)),
            ),
            const SettingsGroupDivider(),
            SettingsSwitchTile(
              icon: Icons.compare_arrows_rounded,
              title: '日漫右起',
              subtitle: '从右向左翻页，适合日漫 / 港漫阅读顺序',
              value: settings.comicRtl,
              onChanged: (v) => notifier.update((s) => s.copyWith(comicRtl: v)),
            ),
            const SettingsGroupDivider(),
            SettingsSwitchTile(
              icon: Icons.lightbulb_outline_rounded,
              title: '阅读时屏幕常亮',
              subtitle: '进入阅读器后保持屏幕不熄灭',
              value: settings.keepScreenOn,
              onChanged: (v) =>
                  notifier.update((s) => s.copyWith(keepScreenOn: v)),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          '当前主题「${palette.name}」· 此处设置全局生效，也可在阅读器工具栏中随时调整。',
          style: const TextStyle(
            fontSize: 12,
            height: 1.45,
            color: AppTheme.textTertiary,
          ),
        ),
      ],
    );
  }
}

class _ThemeSelector extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  const _ThemeSelector({
    required this.selectedIndex,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppTheme.accentGold.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.palette_outlined,
                  size: 18,
                  color: AppTheme.accentGold,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  '阅读主题',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                    height: 1.3,
                  ),
                ),
              ),
              Text(
                ReaderThemePalette.byIndex(selectedIndex).name,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.primarySoft,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              for (var i = 0; i < ReaderThemePalette.palettes.length; i++)
                Expanded(
                  child: _ThemeSwatch(
                    palette: ReaderThemePalette.palettes[i],
                    selected: selectedIndex == i,
                    onTap: () => onSelected(i),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ThemeSwatch extends StatelessWidget {
  final ReaderThemePalette palette;
  final bool selected;
  final VoidCallback onTap;

  const _ThemeSwatch({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: Color(palette.background),
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? AppTheme.primarySoft
                    : Colors.white.withValues(alpha: 0.18),
                width: selected ? 2.2 : 1,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              '文',
              style: TextStyle(
                color: Color(palette.text),
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            palette.name,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? AppTheme.primarySoft : AppTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _SliderTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String valueText;
  final Widget slider;

  const _SliderTile({
    required this.icon,
    required this.title,
    required this.valueText,
    required this.slider,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppTheme.textSecondary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: AppTheme.textSecondary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                    height: 1.3,
                  ),
                ),
              ),
              Text(
                valueText,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primarySoft,
                ),
              ),
            ],
          ),
          slider,
        ],
      ),
    );
  }
}
