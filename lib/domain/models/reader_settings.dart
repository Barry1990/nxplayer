enum ComicReadingMode {
  horizontal('横向翻页'),
  vertical('纵向滚动'),
  doublePage('双页');

  const ComicReadingMode(this.label);

  final String label;

  static ComicReadingMode fromName(String? value) {
    for (final m in ComicReadingMode.values) {
      if (m.name == value) return m;
    }
    return ComicReadingMode.horizontal;
  }
}

/// 阅读器设置（文字书排版 + 漫画阅读方式），全局共享并持久化
class ReaderSettings {
  final int textFontSize;
  final double textLineHeight;
  final int textThemeIndex;
  final bool textSerif;
  final ComicReadingMode comicMode;
  final bool comicRtl;

  /// 横向 / 双页翻页时是否使用“翻书页”3D 翻页效果
  final bool comicPageFlip;
  final bool keepScreenOn;

  const ReaderSettings({
    this.textFontSize = 18,
    this.textLineHeight = 1.8,
    this.textThemeIndex = 0,
    this.textSerif = true,
    this.comicMode = ComicReadingMode.horizontal,
    this.comicRtl = false,
    this.comicPageFlip = true,
    this.keepScreenOn = true,
  });

  static const ReaderSettings defaults = ReaderSettings();

  ReaderSettings copyWith({
    int? textFontSize,
    double? textLineHeight,
    int? textThemeIndex,
    bool? textSerif,
    ComicReadingMode? comicMode,
    bool? comicRtl,
    bool? comicPageFlip,
    bool? keepScreenOn,
  }) {
    return ReaderSettings(
      textFontSize: textFontSize ?? this.textFontSize,
      textLineHeight: textLineHeight ?? this.textLineHeight,
      textThemeIndex: textThemeIndex ?? this.textThemeIndex,
      textSerif: textSerif ?? this.textSerif,
      comicMode: comicMode ?? this.comicMode,
      comicRtl: comicRtl ?? this.comicRtl,
      comicPageFlip: comicPageFlip ?? this.comicPageFlip,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'textFontSize': textFontSize,
      'textLineHeight': textLineHeight,
      'textThemeIndex': textThemeIndex,
      'textSerif': textSerif,
      'comicMode': comicMode.name,
      'comicRtl': comicRtl,
      'comicPageFlip': comicPageFlip,
      'keepScreenOn': keepScreenOn,
    };
  }

  factory ReaderSettings.fromJson(Map<String, dynamic> json) {
    return ReaderSettings(
      textFontSize: (json['textFontSize'] as num?)?.toInt() ?? 18,
      textLineHeight: (json['textLineHeight'] as num?)?.toDouble() ?? 1.8,
      textThemeIndex: (json['textThemeIndex'] as num?)?.toInt() ?? 0,
      textSerif: json['textSerif'] as bool? ?? true,
      comicMode: ComicReadingMode.fromName(json['comicMode'] as String?),
      comicRtl: json['comicRtl'] as bool? ?? false,
      comicPageFlip: json['comicPageFlip'] as bool? ?? true,
      keepScreenOn: json['keepScreenOn'] as bool? ?? true,
    );
  }
}

/// 文字阅读主题（背景 / 正文 / 次要色）
class ReaderThemePalette {
  final String name;
  final int background;
  final int text;
  final int muted;

  const ReaderThemePalette({
    required this.name,
    required this.background,
    required this.text,
    required this.muted,
  });

  static const List<ReaderThemePalette> palettes = [
    ReaderThemePalette(
      name: '夜间',
      background: 0xFF0E0F13,
      text: 0xFFD3D7DF,
      muted: 0xFF7A8191,
    ),
    ReaderThemePalette(
      name: '纸白',
      background: 0xFFF5F0E6,
      text: 0xFF2B2620,
      muted: 0xFF857A69,
    ),
    ReaderThemePalette(
      name: '羊皮',
      background: 0xFFE9DCC3,
      text: 0xFF3B2F1E,
      muted: 0xFF8A7558,
    ),
    ReaderThemePalette(
      name: '护眼',
      background: 0xFFC9E6D2,
      text: 0xFF1F3326,
      muted: 0xFF5E7D69,
    ),
  ];

  static ReaderThemePalette byIndex(int index) {
    if (index < 0 || index >= palettes.length) return palettes.first;
    return palettes[index];
  }
}
