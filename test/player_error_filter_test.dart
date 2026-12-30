import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/features/player/player_page.dart';

void main() {
  group('isNonFatalPlaybackError', () {
    test('已起播后的瞬时 TCP/HTTP 错误不触发弹窗', () {
      expect(
        isNonFatalPlaybackError(
          'tcp: ffurl_read returned 0xffffff99',
          hasPlaybackStarted: true,
        ),
        isTrue,
      );
      expect(
        isNonFatalPlaybackError(
          'Connection reset by peer',
          hasPlaybackStarted: true,
        ),
        isTrue,
      );
    });

    test('尚未起播时的网络错误仍提示弹窗', () {
      expect(
        isNonFatalPlaybackError(
          'tcp: ffurl_read returned 0xffffff99',
          hasPlaybackStarted: false,
        ),
        isFalse,
      );
    });

    test('明确致命错误无论何时都提示弹窗', () {
      expect(
        isNonFatalPlaybackError(
          'Failed to open https://example.invalid/a.mkv',
          hasPlaybackStarted: true,
        ),
        isFalse,
      );
      expect(
        isNonFatalPlaybackError(
          'Failed to recognize file format.',
          hasPlaybackStarted: true,
        ),
        isFalse,
      );
    });
  });
}
