// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/presentation/reading_table.dart';

void main() {
  Widget sample(Widget child, {double width = 300, double scale = 1}) =>
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SingleChildScrollView(
              child: SizedBox(width: width, child: child),
            ),
          ),
        ),
      );

  Widget markdown(String text) => MarkdownBody(
    data: text,
    extensionSet: readingTableExtensions,
    builders: readingTableBuilders,
    selectable: true,
  );

  testWidgets('简短表格保留列对齐，系统大字时自动转为纵向', (tester) async {
    final table = markdown('''
| 模型名称 | 字错误率 |
| --- | ---: |
| A | 7.81% |
| B | 10.18% |
''');
    await tester.pumpWidget(sample(table));
    expect(find.byType(Table), findsOneWidget);
    expect(
      tester.widget<EditableText>(find.text('7.81%')).textAlign,
      TextAlign.right,
    );
    await tester.pumpWidget(sample(table, scale: 2));
    expect(find.byType(Table), findsNothing);
    expect(find.text('7.81%'), findsOneWidget);
    expect(find.text('10.18%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('宽表格按实际可用宽度重排，保留行内样式、转义和图片替代文本', (tester) async {
    final table = markdown(r'''
| **方案** | 方式 | 适用场景 |
| --- | --- | --- |
| A\|B | **直接购买** | 希望一次性补齐大量材料 |
| ![远程](https://example.invalid/1.jpg) | ![本地](file:///x) | |
''');
    await tester.pumpWidget(sample(table));
    expect(find.byType(Table), findsNothing);
    expect(find.text('A|B'), findsOneWidget);
    expect(find.text('直接购买'), findsOneWidget);
    expect(find.text('希望一次性补齐大量材料'), findsOneWidget);
    expect(find.text('[图片：远程]'), findsOneWidget);
    expect(find.text('[图片：本地]'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    await tester.pumpWidget(sample(table, width: 700));
    expect(find.byType(Table), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('纵向对比的标签等宽，长值换行仍留在同一列', (tester) async {
    const longValue = '沿途补水，松林里没有小卖部';
    final table = ReadingTable(
      columns: const ['物品', '什么时候用', '怎么选'],
      rows: const [
        ['水壶', longValue, '装满水再出发'],
        ['薄外套', '起风时', '选轻便款'],
      ],
    );
    for (final scale in [1.0, 1.8]) {
      await tester.pumpWidget(sample(table, width: 280, scale: scale));
      final start = tester.getTopLeft(find.text('水壶')).dx;
      for (final value in [longValue, '装满水再出发', '薄外套', '起风时', '选轻便款']) {
        expect(tester.getTopLeft(find.text(value)).dx, start);
      }
      final labels = find.text('什么时候用');
      if (scale == 1) {
        expect(
          tester.getSize(labels.first).height,
          tester.getSize(find.text('物品').first).height,
        );
      }
      expect(tester.getTopRight(labels.first).dx, start - 14);
      expect(tester.getTopRight(find.text('物品').last).dx, start - 14);
      expect(
        tester.getSize(find.text(longValue)).height,
        greaterThan(tester.getSize(find.text('水壶')).height),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('空表安全忽略，只有表头的宽表格允许自然换行', (tester) async {
    final table = markdown('''
平台 | 功耗 | 启动速度 | 性能表现
--- | --- | --- | ---
''');
    await tester.pumpWidget(sample(table, width: 230));
    expect(find.byType(Table), findsNothing);
    expect(find.text('性能表现'), findsOneWidget);
    await tester.pumpWidget(
      sample(ReadingTable(columns: const [], rows: const [])),
    );
    expect(find.byType(Table), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('表格语法不影响普通正文和围栏代码', (tester) async {
    await tester.pumpWidget(
      sample(
        markdown('''
前文

~~~text
a | b
--- | ---
x | y
~~~

后文
'''),
      ),
    );
    expect(find.byType(ReadingTable), findsNothing);
    expect(find.text('前文'), findsOneWidget);
    expect(find.text('后文'), findsOneWidget);
  });

  testWidgets('结构化对比与 Markdown 共用相同的自适应排版', (tester) async {
    final table = ReadingTable(
      columns: const ['方案', '适用场景', '优点'],
      rows: const [
        ['购买材料', '希望快速补充材料的玩家', '省时省力'],
        ['探索地图', '顺路探索的玩家', '不额外花费资金'],
      ],
    );
    await tester.pumpWidget(sample(table, width: 240));
    expect(find.byType(Table), findsNothing);
    expect(find.text('购买材料'), findsOneWidget);
    expect(find.text('不额外花费资金'), findsOneWidget);
    await tester.pumpWidget(sample(table, width: 700));
    expect(find.byType(Table), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
