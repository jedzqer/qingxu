import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/domain/reply_content.dart';

const _notice = '''```qingxu
{"type":"notice","level":"important","title":"注意","content":"请先备份。"}
```''';

const _comparison = '''```qingxu
{"type":"comparison","columns":["方案","适用场景"],"rows":[["步行","短途"],["骑行","长途"]]}
```''';

const _question = '''```qingxu
{"type":"question","questions":[
  {"type":"single","title":"出行方式？","options":["步行","骑行"]},
  {"type":"multiple","title":"偏好？","options":["轻便","省时"]}
]}
```''';

void main() {
  test('组合只占一个位置，复制保留顺序、时间、数值和折叠正文', () {
    const group = '''```qingxu
{"type":"group","title":"步行计划","items":[
  {"type":"metrics","items":[["路程",2.5,"公里"],["难度","轻松"]],"caption":"仅供参考"},
  {"type":"steps","items":[["码头","向北走","16:00"],["木桥","休息"],"返回"]},
  {"type":"progress","items":[["步行","75%"],["休息",25]]},
  {"type":"notice","content":"带水"},
  {"type":"details","title":"补充","content":"**穿防滑鞋**"}
]}
```''';
    final text = '正文\n$group\n$_question';
    final blocks = parseReply(text);
    expect(blocks, [
      isA<MarkdownBlock>(),
      isA<GroupBlock>(),
      isA<QuestionBlock>(),
    ]);
    expect((blocks[1] as GroupBlock).items, hasLength(5));
    expect(readableReply(group), '''步行计划

路程　2.5公里
难度　轻松
仅供参考

1. 16:00 码头 向北走
2. 木桥 休息
3. 返回

步行　75%
休息　25%

带水

补充
**穿防滑鞋**''');
    final partial = group.substring(0, group.indexOf('休息'));
    expect(parseReply(partial, streaming: true).single, isA<PendingBlock>());
    expect(readableReply(partial), contains('码头'));
    expect(readableReply(partial), isNot(contains('"type"')));
  });

  test('可省略提醒标题，未知级别回退为普通提示', () {
    const text =
        '```qingxu\n{"type":"notice","level":"other","content":"提示正文"}\n```';
    final block = parseReply(text).single as NoticeBlock;
    expect(block.level, 'info');
    expect(block.title, isEmpty);
    expect(readableReply(text), '提示正文');
  });

  test('保留有效项目，忽略无效数据，不把越界比例画成有效数值', () {
    const text = '''```qingxu
{"type":"metrics","items":[[],["负载",0],{},["路程"],["状态",null]]}
```
```qingxu
{"type":"steps","items":[null,[""],["检查"],false]}
```
```qingxu
{"type":"progress","items":[["甲",-1],["乙",0],["丙",100],["丁",101],["戊","NaN"],["己",1e400]]}
```''';
    expect(readableReply(text), '负载　0\n\n1. 检查\n\n乙　0%\n丙　100%');
  });

  test('不嵌套组合，不在组内生成问卷、图片或 HTML', () {
    for (final type in ['group', 'question', 'image', 'html']) {
      final text =
          '''```qingxu
{"type":"group","title":"行程","items":[{"type":"$type","id":1,"items":[{"type":"notice","content":"出发"}]}]}
```''';
      expect(parseReply(text).single, isA<MarkdownBlock>());
      expect(readableReply(text), contains('行程'));
    }
  });

  test('HTML 只渲染完整的专用代码块', () {
    const part = '```html-card\n<b>摘要</b>';
    expect(parseReply(part, streaming: true).single, isA<PendingBlock>());
    expect(parseReply(part).single, isA<MarkdownBlock>());
    expect(parseReply('$part\n```').single, isA<HtmlBlock>());
    expect(
      (parseReply('```html\n<b>示例</b>\n```').single as HtmlBlock).page,
      isTrue,
    );
  });

  test('图片标记可拆分、混排和复制，错误编号仅保留图注', () {
    const figure = '''```qingxu
{"type":"image","id":2,"caption":"雪后的断桥"}
```''';
    final text = '前文[1]\n$figure\n后文';
    for (var i = 1; i < figure.length; i++) {
      final blocks = parseReply(figure.substring(0, i), streaming: true);
      expect(blocks.whereType<SearchImageBlock>(), isEmpty);
      expect(blocks.whereType<MarkdownBlock>(), isEmpty);
    }
    final blocks = parseReply(text);
    expect(blocks, hasLength(3));
    expect((blocks[1] as SearchImageBlock).id, 2);
    expect(readableReply(text), '前文[1]\n\n[图片：雪后的断桥]\n\n后文');
    for (final id in ['0', '-1', 'null', '"2"']) {
      final invalid = figure.replaceFirst(':2', ':$id');
      expect((parseReply(invalid).single as MarkdownBlock).text, '雪后的断桥');
    }
  });

  test('a fence can be split anywhere without leaking its JSON', () {
    for (var i = 1; i < _notice.length; i++) {
      final fragment = _notice.substring(0, i);
      final blocks = parseReply('正文\n$fragment', streaming: true);
      expect(blocks.whereType<MarkdownBlock>().map((m) => m.text), ['正文']);
      if (fragment.startsWith('```qingxu')) {
        expect(blocks.last, isA<PendingBlock>());
      }
    }
    final ready = parseReply('正文\n$_notice', streaming: true);
    expect((ready.last as NoticeBlock).level, 'important');
  });

  test(
    'mixed blocks preserve order, CRLF, choices, and human-readable copying',
    () {
      final text = '正文\n\n$_notice\n$_comparison\n补充\n$_question'.replaceAll(
        '\n',
        '\r\n',
      );
      final blocks = parseReply(text);
      expect(blocks, hasLength(5));
      expect((blocks.first as MarkdownBlock).text, '正文');
      expect((blocks[1] as NoticeBlock).content, '请先备份。');
      expect((blocks[2] as ComparisonBlock).rows.last, ['骑行', '长途']);
      expect((blocks[3] as MarkdownBlock).text, '补充');
      final questions = (blocks.last as QuestionBlock).questions;
      expect(questions.first.multiple, isFalse);
      expect(questions.last.multiple, isTrue);
      expect(questions.last.options, ['轻便', '省时']);
      expect(
        readableReply(text),
        '正文\n\n注意\n请先备份。\n\n方案\t适用场景\n步行\t短途\n骑行\t长途\n\n补充\n\n出行方式？\n- 步行\n- 骑行\n\n偏好？\n- 轻便\n- 省时',
      );
    },
  );

  test('ordinary Markdown and nested code examples remain intact', () {
    for (final markdown in [
      '````markdown\n$_notice\n````',
      '~~~\n$_question\n~~~',
      '正文 `内联`，```qingxu 不在行首',
      '```json\n{"type":"notice"}\n```',
      '    ```qingxu\n    {}\n    ```',
    ]) {
      expect((parseReply(markdown).single as MarkdownBlock).text, markdown);
      expect(readableReply(markdown), markdown);
    }
  });

  test('comparisons also retain model-generated numeric values', () {
    final text = _comparison
        .replaceFirst('适用场景', '耗时')
        .replaceFirst('"短途"', '2.5');
    expect((parseReply(text).single as ComparisonBlock).rows.first, [
      '步行',
      '2.5',
    ]);
    expect(readableReply(text), contains('2.5'));
  });

  test(
    'malformed or stopped blocks preserve readable text without controls',
    () {
      for (final text in [
        _question.replaceFirst('multiple', 'other'),
        _question.replaceFirst('省时', '轻便'),
        _question.substring(0, _question.indexOf('省时')),
        _question.replaceFirst(']}', '],}'),
        _question.replaceFirst('question', 'unknown'),
      ]) {
        final fallback = (parseReply(text).single as MarkdownBlock).text;
        expect(fallback, contains('出行方式？'));
        expect(fallback, isNot(contains('single')));
        expect(fallback, isNot(contains('{')));
      }
      expect(
        parseReply(_comparison.replaceFirst(',"短途"', '')).single,
        isA<MarkdownBlock>(),
      );
      expect(parseReply('```qingxu\n{').single, isA<MarkdownBlock>());
      expect(readableReply('```qingxu\n请先备份。\n```'), '请先备份。');
    },
  );
}
