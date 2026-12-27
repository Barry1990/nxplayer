import '../models/media_item.dart';
import '../models/playback_info.dart';
import '../models/server_config.dart';

/// 媒体服务器统一抽象接口（Phase 1: Emby，后续扩展 Jellyfin / Plex / WebDAV / SMB）
abstract class MediaServerProvider {
  ServerConfig get config;

  /// 播放器拉流时需要携带的请求头（例如 Emby 认证头）
  Map<String, String> get playbackHeaders => const {};

  /// 登录鉴权，返回填充了 userId / accessToken 的 ServerConfig
  Future<ServerConfig> authenticate({
    required String serverUrl,
    required String username,
    required String password,
    String? displayName,
  });

  /// 获取媒体库列表（电影、剧集等）
  Future<List<MediaLibrary>> getLibraries();

  /// 获取继续观看列表
  Future<List<MediaItem>> getResumeItems({int limit = 20});

  /// 获取指定媒体库最新添加
  Future<List<MediaItem>> getLatestItems({
    required String libraryId,
    int limit = 20,
  });

  /// 分页获取媒体库条目
  Future<MediaPage> getItems({
    required String libraryId,
    int startIndex = 0,
    int limit = 30,
    MediaSortOption sort = MediaSortOption.dateCreatedDesc,
  });

  /// 全局搜索
  Future<List<MediaItem>> searchItems({
    required String query,
    int limit = 40,
  });

  /// 获取单个媒体详情
  Future<MediaItem> getItemDetail(String itemId);

  /// 获取剧集的所有季
  Future<List<MediaItem>> getSeasons(String seriesId);

  /// 获取剧集分集列表
  Future<List<MediaItem>> getEpisodes({
    required String seriesId,
    String? seasonId,
  });

  /// 获取相关推荐条目
  Future<List<MediaItem>> getSimilarItems(String itemId, {int limit = 12});

  /// 获取直连播放信息（Direct Play URL、音轨、内封/外挂字幕）
  Future<PlaybackInfo> getPlaybackInfo(String itemId);

  /// 回传起播事件
  Future<void> reportPlaybackStart({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required Duration position,
  });

  /// 回传播放进度
  Future<void> reportPlaybackProgress({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required Duration position,
    required bool isPaused,
  });

  /// 回传停止事件
  Future<void> reportPlaybackStopped({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required Duration position,
  });
}
