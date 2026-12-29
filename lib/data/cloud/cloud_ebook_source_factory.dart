import '../../domain/ebooks/cloud_ebook_source.dart';
import '../../domain/models/server_config.dart';
import '../baidupan/baidu_ebook_source.dart';
import '../baidupan/baidu_oauth.dart';
import '../baidupan/baidu_pan_client.dart';
import '../baidupan/baidu_token_manager.dart';
import '../baidupan/baidu_token_store.dart';

/// 云盘电子书来源工厂（多网盘扩展点）。
///
/// 未来接入 123 云盘 / 115 网盘 / 阿里云盘时：
/// 1. 实现 [CloudEbookSource]（扫描电子书文件 + 解析下载直链）
/// 2. 在下方 switch 中增加对应 case
/// 3. 在 ServerType / 授权 UI 中注册新网盘
///
/// 书架、下载缓存、MOBI/AZW3 解析与阅读器均无需改动。
CloudEbookSource? createCloudEbookSource({
  required ServerConfig server,
  required BaiduTokenStore tokenStore,
  required BaiduOAuthService oauth,
}) {
  switch (server.type) {
    case ServerType.baiduPan:
      final tokenManager = BaiduTokenManager(
        serverId: server.id,
        store: tokenStore,
        oauth: oauth,
      );
      return BaiduEbookSource(
        config: server,
        tokenManager: tokenManager,
        client: BaiduPanClient(tokenManager: tokenManager),
      );
    case ServerType.emby:
    case ServerType.jellyfin:
    case ServerType.plex:
    case ServerType.webdav:
    case ServerType.smb:
      // 预留：WebDAV / SMB 后续也可实现 CloudEbookSource 获得电子书能力
      return null;
  }
}
