enum HwDecMode {
  autoSafe,
  autoCopySafe,
  software;

  String get mpvValue {
    switch (this) {
      case HwDecMode.autoSafe:
        return 'auto-safe';
      case HwDecMode.autoCopySafe:
        return 'auto-copy-safe';
      case HwDecMode.software:
        return 'no';
    }
  }

  String get label {
    switch (this) {
      case HwDecMode.autoSafe:
        return '硬件解码（直出，推荐）';
      case HwDecMode.autoCopySafe:
        return '硬件解码（兼容拷贝）';
      case HwDecMode.software:
        return '软件解码（CPU）';
    }
  }

  String get description {
    switch (this) {
      case HwDecMode.autoSafe:
        return 'D3D11VA / VideoToolbox / MediaCodec 零拷贝，性能最佳';
      case HwDecMode.autoCopySafe:
        return '适合少数花屏/绿屏设备，兼容性更好';
      case HwDecMode.software:
        return '使用 CPU 软解，仅作兜底排错使用';
    }
  }

  static HwDecMode fromName(String? value) {
    return HwDecMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => HwDecMode.autoSafe,
    );
  }
}

class PlayerSettings {
  final HwDecMode hwDecMode;
  final int cacheSizeMb;
  final double defaultSpeed;

  const PlayerSettings({
    this.hwDecMode = HwDecMode.autoSafe,
    this.cacheSizeMb = 64,
    this.defaultSpeed = 1.0,
  });

  static const List<int> availableCacheSizesMb = [32, 64, 128, 256];
  static const List<double> availableSpeeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  PlayerSettings copyWith({
    HwDecMode? hwDecMode,
    int? cacheSizeMb,
    double? defaultSpeed,
  }) {
    return PlayerSettings(
      hwDecMode: hwDecMode ?? this.hwDecMode,
      cacheSizeMb: cacheSizeMb ?? this.cacheSizeMb,
      defaultSpeed: defaultSpeed ?? this.defaultSpeed,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'hwDecMode': hwDecMode.name,
      'cacheSizeMb': cacheSizeMb,
      'defaultSpeed': defaultSpeed,
    };
  }

  factory PlayerSettings.fromJson(Map<String, dynamic> json) {
    final cache = json['cacheSizeMb'] as int? ?? 64;
    final speed = (json['defaultSpeed'] as num?)?.toDouble() ?? 1.0;
    return PlayerSettings(
      hwDecMode: HwDecMode.fromName(json['hwDecMode'] as String?),
      cacheSizeMb: cache.clamp(16, 512),
      defaultSpeed: speed.clamp(0.5, 3.0),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PlayerSettings &&
            hwDecMode == other.hwDecMode &&
            cacheSizeMb == other.cacheSizeMb &&
            defaultSpeed == other.defaultSpeed;
  }

  @override
  int get hashCode => Object.hash(hwDecMode, cacheSizeMb, defaultSpeed);
}
