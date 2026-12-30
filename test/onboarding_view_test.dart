import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/features/home/onboarding_view.dart';

void main() {
  testWidgets('首次使用引导展示三步流程并响应操作按钮', (tester) async {
    var added = false;
    var openedSettings = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OnboardingView(
            onAddSource: () => added = true,
            onOpenSettings: () => openedSettings = true,
          ),
        ),
      ),
    );

    expect(find.text('添加媒体源'), findsNWidgets(2));
    expect(find.text('绑定目录与扫描'), findsOneWidget);
    expect(find.text('自动刮削元数据（可选）'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '添加媒体源'));
    await tester.tap(find.widgetWithText(OutlinedButton, '前往设置'));
    expect(added, isTrue);
    expect(openedSettings, isTrue);
  });
}
