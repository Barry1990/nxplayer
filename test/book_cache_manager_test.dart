import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/data/ebooks/book_cache_manager.dart';

void main() {
  group('BookCacheManager.sanitizeErrorMessage', () {
    test('映射连接中断异常且不泄露 URL 和签名参数', () {
      final err = HttpException(
        'Connection closed while receiving data',
        uri: Uri.parse(
          'https://example.invalid/file/abc?sign=secretSign&fid=123&vuk=456',
        ),
      );
      final msg = BookCacheManager.sanitizeErrorMessage(err);
      expect(msg, '连接意外中断，请检查网络后重试');
      expect(msg, isNot(contains('example.invalid')));
      expect(msg, isNot(contains('secretSign')));
      expect(msg, isNot(contains('uri')));
    });

    test('剥离未知异常中的链接与过长内容', () {
      final raw =
          'HttpException: unexpected EOF, uri = https://example.invalid/x?token=topSecret';
      final msg = BookCacheManager.sanitizeErrorMessage(raw);
      expect(msg, isNot(contains('https://')));
      expect(msg, isNot(contains('topSecret')));
      expect(msg, isNot(contains('uri =')));
    });

    test('映射超时和网络不可达异常', () {
      expect(
        BookCacheManager.sanitizeErrorMessage('SocketException: Failed host lookup'),
        '网络连接失败，请检查网络设置',
      );
      expect(
        BookCacheManager.sanitizeErrorMessage('TimeoutException after 30s'),
        '网络超时，请检查网络后重试',
      );
    });
  });

  group('BookCacheManager.parseContentRangeTotal', () {
    test('正确解析标准与异常 Content-Range 头', () {
      expect(BookCacheManager.parseContentRangeTotal('bytes 100-999/12345'), 12345);
      expect(BookCacheManager.parseContentRangeTotal('bytes 0-0/*'), isNull);
      expect(BookCacheManager.parseContentRangeTotal(''), isNull);
      expect(BookCacheManager.parseContentRangeTotal(null), isNull);
    });
  });
}
