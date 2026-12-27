enum ServerType {
  emby,
  jellyfin,
  plex,
  webdav,
  smb;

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

  const ServerConfig({
    required this.id,
    required this.name,
    required this.type,
    required this.url,
    required this.username,
    required this.userId,
    required this.accessToken,
    required this.createdAt,
  });

  bool get isAuthenticated => userId.isNotEmpty && accessToken.isNotEmpty;

  ServerConfig copyWith({
    String? id,
    String? name,
    ServerType? type,
    String? url,
    String? username,
    String? userId,
    String? accessToken,
    DateTime? createdAt,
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
            createdAt == other.createdAt;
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
      );
}
