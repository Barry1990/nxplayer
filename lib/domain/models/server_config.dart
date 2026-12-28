enum ServerType {
  emby,
  jellyfin,
  plex,
  webdav,
  smb,
  baiduPan;

  String get displayName {
    switch (this) {
      case ServerType.emby:
        return 'Emby';
      case ServerType.jellyfin:
        return 'Jellyfin';
      case ServerType.plex:
        return 'Plex';
      case ServerType.webdav:
        return 'WebDAV';
      case ServerType.smb:
        return 'SMB';
      case ServerType.baiduPan:
        return '百度网盘';
    }
  }

  static ServerType fromName(String? value) {
    return ServerType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ServerType.emby,
    );
  }
}

class ServerConfig {
  final String id;
  final String name;
  final ServerType type;
  final String url;
  final String username;
  final String userId;
  final String accessToken;
  final DateTime createdAt;

  /// 百度网盘：用户本次授权的目录范围（目录授权返回的 authorized_paths）
  final List<String> authorizedPaths;

  /// 百度网盘：头像地址
  final String? avatarUrl;

  /// 百度网盘：会员类型（2 = SVIP）
  final int? vipType;

  const ServerConfig({
    required this.id,
    required this.name,
    required this.type,
    required this.url,
    required this.username,
    required this.userId,
    required this.accessToken,
    required this.createdAt,
    this.authorizedPaths = const [],
    this.avatarUrl,
    this.vipType,
  });

  bool get isAuthenticated {
    // 百度网盘使用 OAuth Token，实际 Token 存于安全存储，避免落入普通配置 JSON
    if (type == ServerType.baiduPan) {
      return userId.isNotEmpty;
    }
    return userId.isNotEmpty && accessToken.isNotEmpty;
  }

  bool get isSvip => vipType == 2;

  ServerConfig copyWith({
    String? id,
    String? name,
    ServerType? type,
    String? url,
    String? username,
    String? userId,
    String? accessToken,
    DateTime? createdAt,
    List<String>? authorizedPaths,
    String? avatarUrl,
    int? vipType,
  }) {
    return ServerConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      url: url ?? this.url,
      username: username ?? this.username,
      userId: userId ?? this.userId,
      accessToken: accessToken ?? this.accessToken,
      createdAt: createdAt ?? this.createdAt,
      authorizedPaths: authorizedPaths ?? this.authorizedPaths,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      vipType: vipType ?? this.vipType,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'type': type.name,
      'url': url,
      'username': username,
      'userId': userId,
      'accessToken': accessToken,
      'createdAt': createdAt.toIso8601String(),
      'authorizedPaths': authorizedPaths,
      if (avatarUrl != null) 'avatarUrl': avatarUrl,
      if (vipType != null) 'vipType': vipType,
    };
  }

  factory ServerConfig.fromJson(Map<String, dynamic> json) {
    return ServerConfig(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      type: ServerType.fromName(json['type'] as String?),
      url: json['url'] as String? ?? '',
      username: json['username'] as String? ?? '',
      userId: json['userId'] as String? ?? '',
      accessToken: json['accessToken'] as String? ?? '',
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      authorizedPaths: (json['authorizedPaths'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList(),
      avatarUrl: json['avatarUrl'] as String?,
      vipType: (json['vipType'] as num?)?.toInt(),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ServerConfig &&
            id == other.id &&
            name == other.name &&
            type == other.type &&
            url == other.url &&
            username == other.username &&
            userId == other.userId &&
            accessToken == other.accessToken &&
            createdAt == other.createdAt &&
            _listEquals(authorizedPaths, other.authorizedPaths) &&
            avatarUrl == other.avatarUrl &&
            vipType == other.vipType;
  }

  @override
  int get hashCode => Object.hash(
        id,
        name,
        type,
        url,
        username,
        userId,
        accessToken,
        createdAt,
        Object.hashAll(authorizedPaths),
        avatarUrl,
        vipType,
      );

  static bool _listEquals(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
