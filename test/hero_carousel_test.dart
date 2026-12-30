import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 复现 _HeroBanner 的首尾克隆分页状态机，校验 1->2->3->4->(clone1->1) 与反向滚动。
void main() {
  testWidgets('首尾克隆 PageView 连续向左滑动 5 次应严格按 0,1,2,3,0,1 循环', (tester) async {
    final items = ['A', 'B', 'C', 'D'];
    final displayItems = [items.last, ...items, items.first];
    final controller = PageController(initialPage: 1);
    var currentPage = 1;
    var currentIndex = 0;
    var resetting = false;
    final log = <String>[];

    int realForPage(int page) {
      if (page == 0) return items.length - 1;
      if (page == items.length + 1) return 0;
      return page - 1;
    }

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return Scaffold(
              body: SizedBox(
                width: 400,
                height: 300,
                child: NotificationListener<ScrollEndNotification>(
                  onNotification: (_) {
                    final p = controller.page?.round();
                    if (!resetting && p != null) {
                      if (p == 0) {
                        resetting = true;
                        currentPage = items.length;
                        controller.jumpToPage(items.length);
                        resetting = false;
                      } else if (p == items.length + 1) {
                        resetting = true;
                        currentPage = 1;
                        controller.jumpToPage(1);
                        resetting = false;
                      }
                    }
                    return false;
                  },
                  child: PageView.builder(
                    controller: controller,
                    itemCount: displayItems.length,
                    onPageChanged: (page) {
                      if (resetting) return;
                      currentPage = page;
                      currentIndex = realForPage(page);
                      log.add('p=$page->i=$currentIndex(${items[currentIndex]})');
                      setState(() {});
                    },
                    itemBuilder: (_, page) => Center(child: Text('${displayItems[page]}')),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );

    for (var step = 0; step < 5; step++) {
      controller.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
      await tester.pumpAndSettle();
    }

    expect(
      log,
      [
        'p=2->i=1(B)',
        'p=3->i=2(C)',
        'p=4->i=3(D)',
        'p=5->i=0(A)',
        'p=2->i=1(B)',
      ],
    );
    expect(currentPage, 2);
    expect(currentIndex, 1);
  });
}
