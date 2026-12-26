import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/domain/reply_content.dart';

const _notice = '''```qingxu
{"type":"notice","level":"important","title":"注意","content":"请先备份。"}
```''';

const _question = '''```qingxu
{"type":"question","questions":[
  {"type":"single","title":"出行方式？","options":["步行","骑行"]},
  {"type":"multiple","title":"偏好？","options":["轻便","省时"]}
]}
```''';

void main() {
  test('独立组件复制时保留时间、数值和折叠正文', () {
    const text = '''```qingxu
{"type":"metrics","items":[["路程",2.5,"公里"],["难度","轻松"]],"caption":"仅供参考"}
```
```qingxu
{"type":"steps","title":"步行计划","items":[["码头","向北走","16:00"],["木桥","休息"],"返回"]}
```
```qingxu
{"type":"details","title":"补充","content":"**穿防滑鞋**"}
```''';
    expect(readableReply(text), '''路程　2.5公里
难度　轻松
仅供参考

步行计划
1. 16:00 码头 向北走
2. 木桥 休息
3. 返回

补充
**穿防滑鞋**''');
  });

  test('旧消息中的未知组件只保留文字和数字，后续问卷位置不变', () {
    const unknown = '''```qingxu
{"type":"unknown","title":"步行计划","items":[{"type":"metrics","items":[["路程",2.5,"公里"]]}]}
```''';
    expect(parseReply('正文\n$unknown\n$_question'), [
      isA<MarkdownBlock>(),
      isA<MarkdownBlock>(),
      isA<QuestionBlock>(),
    ]);
    expect(readableReply(unknown), '步行计划\n\n路程\n\n2.5\n\n公里');
    final partial = unknown.substring(0, unknown.indexOf('公里'));
    expect(parseReply(partial, streaming: true).single, isA<PendingBlock>());
    expect(readableReply(partial), contains('路程'));
    expect(replyForHistory(partial), readableReply(partial));
  });

  test('可省略提醒标题，未知级别回退为普通提示', () {
    const text =
        '```qingxu\n{"type":"notice","level":"other","content":"提示正文"}\n```';
    final block = parseReply(text).single as NoticeBlock;
    expect(block.level, 'info');
    expect(block.title, isEmpty);
    expect(readableReply(text), '提示正文');
  });

  test('保留有效项目，忽略无效数据', () {
    const text = '''```qingxu
{"type":"metrics","items":[[],["负载",0],{},["路程"],["状态",null]]}
```
```qingxu
{"type":"steps","items":[null,[""],["检查"],false]}
```''';
    expect(readableReply(text), '负载　0\n\n1. 检查');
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

  test('复制和续聊只保留内部配图的图注，不修改代码示例', () {
    const example = '![示例](image://1)';
    const text =
        '''![西湖](image://1)

| ![桥](image://2) |

`$example`
```markdown
$example
```
```html-card
<p><img alt="断桥" src="image://2"></p>
```''';
    expect(readableReply(text), '''[图片：西湖]

| [图片：桥] |

`$example`
```markdown
$example
```

<p>[图片：断桥]</p>''');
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
      final text = '正文\n\n$_notice\n补充\n$_question'.replaceAll('\n', '\r\n');
      final blocks = parseReply(text);
      expect(blocks, hasLength(4));
      expect((blocks.first as MarkdownBlock).text, '正文');
      expect((blocks[1] as NoticeBlock).content, '请先备份。');
      expect((blocks[2] as MarkdownBlock).text, '补充');
      final questions = (blocks.last as QuestionBlock).questions;
      expect(questions.first.multiple, isFalse);
      expect(questions.last.multiple, isTrue);
      expect(questions.last.options, ['轻便', '省时']);
      expect(
        readableReply(text),
        '正文\n\n注意\n请先备份。\n\n补充\n\n出行方式？\n- 步行\n- 骑行\n\n偏好？\n- 轻便\n- 省时',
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
      expect(parseReply('```qingxu\n{').single, isA<MarkdownBlock>());
      expect(readableReply('```qingxu\n请先备份。\n```'), '请先备份。');
    },
  );
}
