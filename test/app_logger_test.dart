import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/core/utils/app_logger.dart';

void main() {
  setUp(AppLogger.clear);

  test('redact 脱敏常见敏感查询参数与 Bearer 头', () {
    const raw =
        'GET https://d.pcs.baidu.com/file?access_token=secret123&sign=abc999&api_key=k123 '
        'Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig '
        'refresh_token=rt456';
    final masked = AppLogger.redact(raw);

    expect(masked, isNot(contains('secret123')));
    expect(masked, isNot(contains('abc999')));
    expect(masked, isNot(contains('k123')));
    expect(masked, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
    expect(masked, isNot(contains('rt456')));
    expect(masked, contains('access_token=***'));
    expect(masked, contains('sign=***'));
    expect(masked, contains('api_key=***'));
    expect(masked, contains('Bearer ***'));
    expect(masked, contains('refresh_token=***'));
  });

  test('日志环形缓冲限制上限并触发 error 回调', () {
    AppLogEntry? captured;
    AppLogger.onError = (entry, _, _) => captured = entry;
    addTearDown(() => AppLogger.onError = null);

    for (var i = 0; i < 320; i++) {
      AppLogger.d('Test', 'msg $i');
    }
    expect(AppLogger.entries.length, 300);
    expect(AppLogger.entries.first.message, 'msg 20');

    AppLogger.e('Net', 'failed access_token=mySecretTok', StateError('api_key=mySecretKey'));
    expect(captured, isNotNull);
    expect(captured!.message, isNot(contains('mySecretTok')));
    expect(captured!.error, isNot(contains('mySecretKey')));
    expect(AppLogger.exportText(header: 'diag'), contains('diag'));
  });
}
