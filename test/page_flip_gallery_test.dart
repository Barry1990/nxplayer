import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nxplayer/features/ebooks/page_flip_gallery.dart';

void main() {
  Finder flipTransforms() => find.byWidgetPredicate(
    (widget) => widget is Transform && widget.transform.entry(3, 2) != 0,
  );

  List<Matrix4> flipMatrices(WidgetTester tester) => tester
      .widgetList<Transform>(flipTransforms())
      .map((t) => t.transform)
      .toList();

  Finder paperBackStrips() => find.byWidgetPredicate(
    (widget) =>
        widget is ColoredBox && widget.color == const Color(0xFFF2EFE7),
  );

  /// 取出指定 key 所在内容被 _sliceRange 裁切时的横向偏移（即 -裁切起点）
  List<Offset> sliceOffsets(WidgetTester tester, Key key) {
    final result = <Offset>[];
    for (final element in find.byKey(key).evaluate()) {
      element.visitAncestorElements((ancestor) {
        final widget = ancestor.widget;
        if (widget is Transform && widget.transform.entry(3, 2) == 0) {
          final m = widget.transform;
          result.add(Offset(m.entry(0, 3), m.entry(1, 3)));
          return false;
        }
        return true;
      });
    }
    return result;
  }

  Widget buildGallery({
    required PageController controller,
    bool flipEnabled = true,
    bool reverse = false,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: PageFlipGallery(
          itemCount: 3,
          controller: controller,
          flipEnabled: flipEnabled,
          reverse: reverse,
          builder: (context, index) => ColoredBox(
            key: ValueKey('page-$index'),
            color: Colors.blue,
            child: Center(child: Text('page $index')),
          ),
          turningBuilder: (context, index) => ColoredBox(
            key: ValueKey('turn-$index'),
            color: Colors.red,
            child: Center(child: Text('turn $index')),
          ),
        ),
      ),
    );
  }

  testWidgets('翻书页效果：拖动时纸页掀起，越过一半后显示纸背并翻到下一页', (tester) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(buildGallery(controller: controller));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('page-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('turn-0')), findsNothing);

    final gesture = await tester.startGesture(const Offset(650, 300));
    await gesture.moveBy(const Offset(-300, 0));
    await tester.pump();

    // 前半程：平铺的剩余页 + 掀起的折页都取自上一页（turn-0）正面
    expect(find.byKey(const ValueKey('turn-0')), findsWidgets);
    expect(find.byKey(const ValueKey('page-1')), findsOneWidget);
    expect(paperBackStrips(), findsNothing);
    final frontMatrices = flipMatrices(tester);
    expect(frontMatrices, isNotEmpty);
    expect(frontMatrices.any((m) => m.entry(0, 0) > 0.5), isTrue);

    // 越过一半：纸页已翻过 90°，掀起部分显示纸背
    await gesture.moveBy(const Offset(-230, 0));
    await tester.pump();
    expect(paperBackStrips(), findsWidgets);
    final backMatrices = flipMatrices(tester);
    expect(backMatrices.any((m) => m.entry(0, 0) < -0.1), isTrue);

    await gesture.up();
    await tester.pumpAndSettle();

    // 翻页完成：翻动层消失，当前页为 page-1
    expect(flipTransforms(), findsNothing);
    expect(controller.page, closeTo(1, 0.001));
  });

  testWidgets('关闭翻书页效果时退化为普通滑动，不出现翻动层', (tester) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      buildGallery(controller: controller, flipEnabled: false),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(650, 300));
    await gesture.moveBy(const Offset(-500, 0));
    await tester.pump();
    expect(find.byKey(const ValueKey('turn-0')), findsNothing);
    expect(flipTransforms(), findsNothing);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.page, closeTo(1, 0.001));
  });

  testWidgets('右起模式反向滑动同样触发翻页', (tester) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      buildGallery(controller: controller, reverse: true),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(150, 300));
    await gesture.moveBy(const Offset(300, 0));
    await tester.pump();
    expect(find.byKey(const ValueKey('turn-0')), findsWidgets);
    expect(find.byKey(const ValueKey('page-1')), findsOneWidget);
    expect(paperBackStrips(), findsNothing);

    await gesture.moveBy(const Offset(230, 0));
    await tester.pump();
    expect(paperBackStrips(), findsWidgets);
    final backMatrices = flipMatrices(tester);
    expect(backMatrices.any((m) => m.entry(0, 0) < -0.1), isTrue);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(flipTransforms(), findsNothing);
    expect(controller.page, closeTo(1, 0.001));
  });

  Widget spreadContent(String prefix, int index, {required bool reverse}) {
    final first = ColoredBox(
      key: ValueKey('$prefix-$index-a'),
      color: Colors.blue,
      child: Center(child: Text('$prefix $index a')),
    );
    final second = ColoredBox(
      key: ValueKey('$prefix-$index-b'),
      color: Colors.green,
      child: Center(child: Text('$prefix $index b')),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final child in (reverse ? [second, first] : [first, second]))
          Expanded(child: child),
      ],
    );
  }

  Widget buildSpreadGallery({
    required PageController controller,
    bool reverse = false,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: PageFlipGallery(
          itemCount: 3,
          controller: controller,
          reverse: reverse,
          spineFlip: true,
          builder: (context, index) =>
              spreadContent('page', index, reverse: reverse),
          turningBuilder: (context, index) =>
              spreadContent('turn', index, reverse: reverse),
          turningBackBuilder: (context, index) =>
              spreadContent('back', index, reverse: reverse),
        ),
      ),
    );
  }

  testWidgets('双页模式绕书脊翻页：只翻起右半页，纸背显示下一页左半页', (tester) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(buildSpreadGallery(controller: controller));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(650, 300));
    await gesture.moveBy(const Offset(-300, 0));
    await tester.pump();

    // 前半程：翻起的只是右半页，条带都落在画面中线以右，
    // 平铺旧页从左侧（含未翻动的左半页）铺到书脊右侧
    final frontMatrices = flipMatrices(tester);
    expect(frontMatrices, isNotEmpty);
    expect(frontMatrices.every((m) => m.entry(0, 3) >= 400 - 0.001), isTrue);
    expect(find.byKey(const ValueKey('back-1-a')), findsNothing);
    final frontSlices = sliceOffsets(tester, const ValueKey('turn-0-a'));
    expect(frontSlices.any((o) => o.dx.abs() < 0.001), isTrue);
    final stripSlices = frontSlices.where((o) => o.dx.abs() > 0.001).toList();
    expect(stripSlices, isNotEmpty);
    expect(stripSlices.every((o) => o.dx <= -400 + 0.001), isTrue);

    // 越过一半：纸背显示下一跨页靠书脊的左半页，不再出现空白纸背
    await gesture.moveBy(const Offset(-230, 0));
    await tester.pump();
    expect(paperBackStrips(), findsNothing);
    expect(find.byKey(const ValueKey('back-1-a')), findsWidgets);
    final backSlices = sliceOffsets(tester, const ValueKey('back-1-a'));
    expect(backSlices, isNotEmpty);
    // 裁切全部落在画面左半边 [0, 400]
    expect(
      backSlices.every((o) => o.dx <= 0.001 && o.dx >= -400.001),
      isTrue,
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(flipTransforms(), findsNothing);
    expect(controller.page, closeTo(1, 0.001));
  });

  testWidgets('双页右起模式镜像：只翻起左半页，纸背显示下一页右半页', (tester) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      buildSpreadGallery(controller: controller, reverse: true),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(150, 300));
    await gesture.moveBy(const Offset(300, 0));
    await tester.pump();

    // 右起时翻起的是左半页，条带都在画面中线以左
    final frontMatrices = flipMatrices(tester);
    expect(frontMatrices, isNotEmpty);
    expect(frontMatrices.every((m) => m.entry(0, 3) <= 400 + 0.001), isTrue);
    expect(find.byKey(const ValueKey('back-1-a')), findsNothing);

    await gesture.moveBy(const Offset(230, 0));
    await tester.pump();
    expect(paperBackStrips(), findsNothing);
    expect(find.byKey(const ValueKey('back-1-a')), findsWidgets);
    final backSlices = sliceOffsets(tester, const ValueKey('back-1-a'));
    expect(backSlices, isNotEmpty);
    // 右起时纸背取的是下一跨页的右半边 [400, 800]
    expect(
      backSlices.every((o) => o.dx <= -400 + 0.001 && o.dx >= -800.001),
      isTrue,
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(flipTransforms(), findsNothing);
    expect(controller.page, closeTo(1, 0.001));
  });
}
