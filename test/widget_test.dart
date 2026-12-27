import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/utils/formatters.dart';

void main() {
  test('formatDuration handles minutes and hours', () {
    expect(formatDuration(const Duration(seconds: 65)), '01:05');
    expect(formatDuration(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
  });

  test('formatRuntimeMinutes and bitrate helpers work', () {
    expect(formatRuntimeMinutes(const Duration(minutes: 125)), '2小时 5分钟');
    expect(formatBitrate(45200000), '45.2 Mbps');
    expect(formatBytes(2 * 1024 * 1024 * 1024), '2.00 GB');
  });
}
