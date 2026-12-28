/// 百度网盘授权/接口异常。`toString()` 直接输出可读中文，便于 UI 展示。
class BaiduAuthException implements Exception {
  final String message;

  const BaiduAuthException(this.message);

  @override
  String toString() => message;
}

class BaiduApiException implements Exception {
  final int errno;
  final String message;

  const BaiduApiException(this.errno, this.message);

  @override
  String toString() => message;
}
